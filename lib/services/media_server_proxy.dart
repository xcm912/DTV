import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:developer' as developer;
import 'dart:typed_data';

import 'crash_log.dart';
import 'dart:math';

/// Local relay for WebDAV playback (Jason 1.1.46, hardened 1.1.47).
///
/// AList/OpenList WebDAV answers a file GET with a 302 to the cloud
/// drive's signed CDN link. Quark/UC links tolerate whatever the
/// player sends, but 115/123/139/189/Baidu links fail when the
/// player carries the WebDAV Basic Authorization (and its mobile
/// UA) across the redirect to the CDN host, so playback timed out
/// while other players worked.
///
/// The relay keeps the player talking to 127.0.0.1 and does the
/// upstream dance itself: Basic auth only to the WebDAV host,
/// redirects followed manually with cookies kept per host, the
/// Authorization header dropped as soon as the host changes, and
/// the player's Range forwarded so seeking works. Every relay
/// request starts again from the WebDAV URL, so an expired signed
/// link is re-issued instead of reused.
///
/// 1.1.47: China Mobile (139) still would not play and 4K files
/// stalled. 139's CDN is a known non-conformant Range server: it
/// honours the Range header and returns the partial body, but
/// with status 200 instead of 206 (AlistGo/alist#4934), so the
/// player believed it had the stream from byte 0 and broke. The
/// relay now normalises every Range answer to a real 206 —
/// rewriting the 139-style 200+Content-Range, slicing a full-body
/// 200 itself when a drive ignores Range, and retrying without
/// Range on 416. Large reads are fetched in parallel segments
/// (each re-resolving the signed link) so a per-connection drive
/// throttle does not cap 4K bitrates at one connection's speed.
///
/// 1.1.53: Jason's a139 diagnostic body finally showed what 139
/// actually returns — not file bytes and not an error page, but
/// a transcoded HLS master playlist (#EXTM3U, separate audio
/// rendition, 1080p variant) served as 200 text/plain. The
/// 1.1.51 non-media guard rejected it as an anti-leech page.
/// The relay now recognises playlists, rewrites every URI in
/// them (variant, audio rendition, segment, key, map) to relay
/// sub-resources, and fetches those with the learned header
/// strategy, so the player gets a playable master playlist.
class MediaServerProxy {
  static Future<HttpServer>? _server;
  static final _sessions = <String, _Session>{};
  static final _contents =
      <String, ({List<int> bytes, String contentType, DateTime used})>{};
  static final _random = Random.secure();

  /// Segment size / concurrency for parallel upstream reads.
  /// Public so tests can shrink the segment to exercise the path
  /// with a small payload.
  // Segment sizing history: 512 KiB segments (1.1.51) needed
  // ~20 round trips a second at 80 Mbps, each re-resolving
  // the signed link on a fresh HttpClient — that setup cost
  // capped throughput (fixed 1.1.55: resolved-link cache +
  // shared client + 4 MiB segments). Jason's 1.1.56 screenshot
  // then showed a 27.6 GB 4K file whose every 4 MiB segment
  // answered 206 yet playback still timed out: with the link
  // cache in place a segment request is cheap again, and the
  // binding constraint became head-of-line latency — the
  // writer waits on the head segment while later segments sit
  // downloaded, and one slow 4 MiB segment on a throttled
  // per-connection drive stalls the whole stream. 2 MiB
  // segments × 8 in flight halve that latency and balance
  // load across connections better; a session-wide slot
  // budget (below) stops parallel player requests from
  // multiplying upstream connections past the pool.
  // 139 keeps its gentle 512 KiB single-connection policy.
  static int segmentBytes = 2 * 1024 * 1024;
  // 12 in flight (1.1.61, was 8): Baidu/Quark throttle per
  // connection, so aggregate supply is concurrency × the
  // per-connection cap; 8 connections sat right at a 4K
  // remux's bitrate and any throttle wave drained the
  // demuxer cushion minutes in (Jason: 播几分钟卡一下).
  // Transient concurrency refusals now recover through the
  // strategy cycle + extra segment resumes below instead of
  // killing the stream. 139 stays single-connection.
  // Android TV boxes run this relay in the same process/CPU
  // that composites every frame through the Flutter texture;
  // 12 parallel TLS segment downloads + cache copies starved
  // the render thread (Jason 1.1.84: 缓冲36s 仍丢帧458/分钟,
  // 全网盘卡顿). 6 connections still aggregate well past a
  // 1596P/4K bitrate on per-connection-throttled drives.
  static int segmentConcurrency = Platform.isAndroid ? 6 : 12;

  /// Completed-segment cache budget per session (1.1.57,
  /// halved 1.1.59). Players re-request the same windows
  /// constantly while probing a large file (head, moov/tail,
  /// resume point, then the same bytes again to actually
  /// play), and every repeat used to go back upstream.
  /// 48 MiB holds the probe windows plus ~5 s of 80 Mbps 4K
  /// around the playhead; the demuxer packet cache is the
  /// real cushion, this cache must not compete with it for
  /// the iOS jetsam budget. Stored as Uint8List: a growable
  /// list of int costs 8 bytes per byte on 64-bit, so the old
  /// 96 MiB budget silently held ~768 MiB of heap and 4K
  /// playback crashed seconds in as the cache filled
  /// (Jason, 1.1.58).
  static int segmentCacheBytes = 48 * 1024 * 1024;

  /// Last moment upstream bytes actually flowed through any
  /// relay session, and a running byte count. The player
  /// widget uses this to tell "slow but flowing" from "dead"
  /// when judging an open timeout: Jason's 27.6 GB file had
  /// segments landing the whole time and was still declared
  /// 视频连接超时 by a fixed initialize deadline.
  static DateTime? lastActivityAt;
  static int bytesRelayed = 0;

  /// Which drive the current relay session is pulling from
  /// (百度网盘 / 夸克 / 115 / 123 / 天翼189 / UC / 移动139 /
  /// 本地或局域网), for the playback-info 清晰度来源 row:
  /// Jason asked whether drives downgrade clarity. AList /
  /// OpenList Link answers are the drive's signed original
  /// download link for Baidu/Quark/115/123/189/UC (Quark
  /// transcoding is an opt-in driver setting, off by
  /// default; Baidu crack_video likewise opt-in) — only 139
  /// answers a transcoded HLS ladder through WebDAV. The
  /// relay itself never transcodes or scales: bytes pass
  /// through untouched, HLS playlists only get URI rewrites.
  static String? lastDriveLabel;

  static String? driveLabelForHost(String host) {
    final h = host.toLowerCase();
    if (h.contains('baidupcs') || h.endsWith('.baidu.com')) return '百度网盘';
    if (h.contains('quark')) return '夸克网盘';
    if (h.contains('uc.cn') || h.contains('uccdn')) return 'UC网盘';
    if (h.contains('115')) return '115网盘';
    if (h.contains('123pan') || h.contains('123')) return '123云盘';
    if (h.endsWith('.189.cn') || h.contains('189')) return '天翼云盘';
    if (_Session._is139Host(h)) return '移动云盘';
    return null;
  }

  static String? driveLabelForMount(Uri upstream) {
    for (final segment in upstream.pathSegments) {
      final s = segment.toLowerCase();
      if (s.contains('baidu') || s.contains('百度')) return '百度网盘';
      if (s.contains('quark') || s.contains('夸克')) return '夸克网盘';
      if (s == 'uc' || s.contains('uc网盘')) return 'UC网盘';
      if (s.contains('115')) return '115网盘';
      if (s.contains('123')) return '123云盘';
      if (s.contains('189') || s.contains('天翼')) return '天翼云盘';
      if (s.contains('139') || s.contains('移动')) return '移动云盘';
    }
    return null;
  }

  /// Relay supply rate over a rolling window, for the
  /// playback-info panel: screenshot-visible proof whether
  /// the drive is feeding faster than the stream's bitrate.
  static final _supplySamples = <(DateTime, int)>[];
  static double? supplyMbps() {
    final now = DateTime.now();
    _supplySamples.add((now, bytesRelayed));
    _supplySamples.removeWhere(
      (s) => now.difference(s.$1) > const Duration(seconds: 30),
    );
    if (_supplySamples.length < 2) return null;
    final first = _supplySamples.first;
    final seconds = now.difference(first.$1).inMilliseconds / 1000;
    if (seconds < 3) return null;
    return (bytesRelayed - first.$2) * 8 / seconds / 1000000;
  }

  /// Player requests received by the relay since the last
  /// [open], and upstream fetches currently waiting on
  /// response headers. Jason's 1.1.57 screenshots split two
  /// ways: Baidu segments landing yet still timing out, and a
  /// LAN file whose chain showed only the 1-byte probe — with
  /// no way to tell whether the player ever asked the relay
  /// for bytes, or asked and queued behind a slow upstream
  /// header wait that counted as "not flowing".
  static int relayRequests = 0;
  static int _inFlightFetches = 0;

  static void _noteActivity(int bytes) {
    lastActivityAt = DateTime.now();
    bytesRelayed += bytes;
  }

  /// True when [uri] is a live media-server relay URL (as
  /// opposed to the collection ad-filter proxy, also loopback,
  /// whose open timeouts must stay exactly as they were).
  static bool isRelayUrl(Uri uri) {
    // The iOS/Android MPV kernels wrap the address in a
    // dtv-video-compatibility: URI carrying the real URL in
    // ?url= — 1.1.57's activity-aware deadline checked the
    // wrapped form, never matched, and the compatibility
    // kernel kept the fixed 15 s deadline that killed Jason's
    // Baidu 4K open while segments were landing.
    var candidate = uri;
    if (candidate.scheme == 'dtv-video-compatibility') {
      final inner = Uri.tryParse(candidate.queryParameters['url'] ?? '');
      if (inner == null) return false;
      candidate = inner;
    }
    return (candidate.host == '127.0.0.1' ||
            candidate.host == 'localhost') &&
        candidate.pathSegments.isNotEmpty &&
        _sessions.containsKey(candidate.pathSegments.first);
  }

  /// True when relay bytes flowed within [within], or an
  /// upstream fetch is still waiting on response headers (a
  /// throttled drive's time-to-first-byte can exceed the
  /// activity window while the open is perfectly alive; the
  /// fetch itself is bounded by its own 25 s timeout).
  static bool relayFlowing(Duration within) {
    if (_inFlightFetches > 0) return true;
    final at = lastActivityAt;
    return at != null && DateTime.now().difference(at) <= within;
  }

  /// One-line relay state for the failure page: how long the
  /// open ran, which kernel, how many player requests reached
  /// the relay, bytes served, and how stale the last byte is.
  static String relayStats({Duration? openElapsed, String? kernel}) {
    final at = lastActivityAt;
    final ago = at == null
        ? '无'
        : '${DateTime.now().difference(at).inSeconds}秒前';
    final mb = (bytesRelayed / 1048576).toStringAsFixed(1);
    final cacheMb = (_sessions.values.fold<int>(
              0,
              (sum, session) => sum + session._segmentCacheUsed,
            ) /
            1048576)
        .toStringAsFixed(0);
    return '打开${openElapsed?.inSeconds ?? '?'}秒 内核${kernel ?? '?'} '
        '中转请求$relayRequests次 已供${mb}MB 最后活动$ago '
        '在途上游$_inFlightFetches 分段缓存${cacheMb}MB';
  }

  /// Last upstream diagnostic (host + status, never the signed
  /// URL) so a failed drive can be identified from the UI/log
  /// instead of a bare player timeout.
  static String? lastDiagnostic;

  /// Shape of the most recent upstream answer (status, host,
  /// Content-Range presence, length, requested Range). Shown on
  /// the player failure page for relay URLs: Jason's a139 failed
  /// with only 「视频连接超时」 and no diagnostic (1.1.50), because
  /// the one-byte probe had passed and the failure came later.
  static String? lastUpstreamShape;

  /// Chosen transcoded variant of the most recent HLS master
  /// playlist (1.1.56), e.g. `1920x1080 · 3.0 Mbps（共 4 档，
  /// 已选最高档）`. Jason's a139 played at low clarity even for
  /// 4K files: 139's download link answers a transcoded master
  /// playlist, and players' adaptive logic starts on a low
  /// variant and — fed through a relay whose throughput it
  /// underestimates — never climbs. The relay now hands the
  /// player only the highest variant, and this string lets the
  /// playback-info panel show honestly what the transcode
  /// ceiling is (139 caps at its own ladder; the original file
  /// bytes are not reachable through WebDAV).
  static String? lastHlsVariant;

  /// Test hooks: shrink the first chunk / stall timeout. The
  /// small first chunk applies to every drive (1.1.51), not just
  /// 139: the 139 policy keyed on the mount path / CDN host, but
  /// Jason's AList sometimes serves a139 itself from the LAN
  /// (diagnostic host 192.168.31.68, no redirect, no 139策略
  /// marker), so the gentle policy never engaged and the player
  /// waited on a whole 2 MiB first segment.
  static int firstChunkBytes = 256 * 1024;
  static Duration upstreamStallTimeout = const Duration(seconds: 20);

  /// Register [upstream] with its [headers] (WebDAV auth/UA) and
  /// return the loopback URL the player should open. The original
  /// file name is kept as the last path segment so format
  /// detection by extension keeps working.
  static Future<Uri> open(
    Uri upstream,
    Map<String, String> headers, {
    int? knownLength,
  }) async {
    final server = await (_server ??= _start());
    _sessions.removeWhere((_, s) {
      final stale =
          DateTime.now().difference(s.used) > const Duration(hours: 2);
      if (stale) s.dispose();
      return stale;
    });
    while (_sessions.length >= 16) {
      _sessions.remove(_sessions.keys.first)?.dispose();
    }
    // Only the session about to play needs its segment cache;
    // up to 15 idle sessions each holding a full cache is
    // exactly the memory pile-up that jetsams 4K playback.
    for (final session in _sessions.values) {
      session._segmentCache.clear();
      session._segmentCacheUsed = 0;
    }
    lastDiagnostic = null;
    lastUpstreamShape = null;
    lastHlsVariant = null;
    lastDriveLabel = driveLabelForMount(upstream);
    _supplySamples.clear();
    relayRequests = 0;
    bytesRelayed = 0;
    lastActivityAt = null;
    final token = base64UrlEncode(
      List.generate(24, (_) => _random.nextInt(256)),
    ).replaceAll('=', '');
    CrashLog.record(
      'relay open host=${upstream.host} knownLength=$knownLength '
      'segmentCacheBudgetMB=${segmentCacheBytes ~/ 1048576}',
    );
    _sessions[token] = _Session(
      token,
      upstream,
      headers,
      knownLength: knownLength,
    );
    final name = upstream.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return Uri.http('127.0.0.1:${server.port}', '/$token/${name ?? 'media'}');
  }

  /// Host an in-memory manifest (a web source pushed a
  /// data:application/dash+xml MPD or an HLS playlist instead of
  /// an HTTP URL, e.g. bili-1k4.pages.dev) on the loopback server
  /// so the player can open it by URL. Segment/BaseURL entries
  /// inside stay absolute and are fetched by the player itself.
  static Future<Uri> openContent(
    List<int> bytes, {
    required String name,
    required String contentType,
  }) async {
    final server = await (_server ??= _start());
    _contents.removeWhere(
      (_, c) => DateTime.now().difference(c.used) > const Duration(hours: 2),
    );
    while (_contents.length >= 16) {
      _contents.remove(_contents.keys.first);
    }
    final token = base64UrlEncode(
      List.generate(24, (_) => _random.nextInt(256)),
    ).replaceAll('=', '');
    _contents[token] = (
      bytes: bytes,
      contentType: contentType,
      used: DateTime.now(),
    );
    return Uri.http('127.0.0.1:${server.port}', '/$token/$name');
  }

  /// One-byte upstream probe for a relay URL opened by [open].
  /// Returns a readable diagnostic when the drive refuses the
  /// request (status + host), null when it answers normally.
  static Future<String?> probe(Uri relayUrl) async {
    final parts = relayUrl.pathSegments;
    final session = parts.isEmpty ? null : _sessions[parts.first];
    if (session == null) return null;
    try {
      // A non-media answer (139 anti-leech page) advances the
      // header strategy and re-probes on a fresh signed link, so
      // the strategy that works is learned before the player
      // opens the relay URL.
      // Bounded: strategies cycle (1.1.61), so walk at most
      // one full cycle plus the return to the starting one.
      for (var tries = 0; ; tries++) {
        final result = await session
            ._fetch('bytes=0-0')
            .timeout(const Duration(seconds: 20));
        final status = result.response.statusCode;
        final length = result.response.contentLength;
        if (result.isPlaylist) {
          // 139 transcoded HLS master playlist: media, not an
          // error page (1.1.53). Remember it so relay() serves
          // the rewritten playlist instead of byte ranges.
          session._isHls = true;
          result.client.close(force: true);
          return null;
        }
        if (session._isNonMedia(result, session.knownLength) || status >= 400) {
          await session._captureErrorBody(result);
          result.client.close(force: true);
          if (tries <= _Session._strategyCount &&
              session._advanceStrategy()) {
            continue;
          }
          return session._diagnose(
            status >= 400
                ? '上游返回 $status（${session._lastHost}）· ${session._shape}'
                      '${session._errorBodySuffix}'
                : '上游返回的不是媒体数据（${session._lastHost}）· '
                      '${session._shape}${session._errorBodySuffix}',
          );
        }
        result.client.close(force: true);
        if (length == 0) {
          return session._diagnose(
            '上游返回的不是媒体数据（${session._lastHost}）· ${session._shape}',
          );
        }
        session._mediaConfirmed = true;
        return null;
      }
    } catch (error) {
      return session._diagnose(
        '上游连接失败（${session._lastHost}）：$error · ${session._shape}'
        '${session._errorBodySuffix}',
      );
    }
  }

  /// Open + probe + name the relay URL for the player, in that
  /// order. The probe is what proves a 139 upstream is a
  /// transcoded HLS master playlist; checking [isHls] before
  /// probing (the old call-site order) always saw false, so the
  /// player got the original file name (movie.mkv) serving a
  /// playlist, ExoPlayer's progressive extractor rejected it
  /// after one request and never asked for the variant
  /// (Jason's 1.1.82 a139 diagnostic: 列表200/4346, 打开0秒,
  /// 中转请求1次). Returns the player URL (renamed to
  /// playlist.m3u8 for HLS) and the probe diagnostic, if any.
  static Future<({Uri url, String? diagnostic})> openProbed(
    Uri upstream,
    Map<String, String> headers, {
    int? knownLength,
  }) async {
    final url = await open(upstream, headers, knownLength: knownLength);
    final diagnostic = await probe(url);
    return (
      url: isHls(url)
          ? url.replace(
              pathSegments: [...url.pathSegments.take(1), 'playlist.m3u8'],
            )
          : url,
      diagnostic: diagnostic,
    );
  }

  /// True once a probe/relay answer proved this session's
  /// upstream is an HLS playlist (139 transcoding). Callers
  /// rename the relay URL to .m3u8 so players pick their HLS
  /// pipeline instead of sniffing by the file extension.
  static bool isHls(Uri relayUrl) {
    final parts = relayUrl.pathSegments;
    return parts.isNotEmpty && (_sessions[parts.first]?._isHls ?? false);
  }

  static Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_serve(request)));
    return server;
  }

  static Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      final parts = request.uri.pathSegments;
      final content = parts.length == 2 ? _contents[parts.first] : null;
      if (content != null) {
        if (request.method != 'GET' && request.method != 'HEAD') {
          response.statusCode = HttpStatus.methodNotAllowed;
          return;
        }
        response.headers.contentType = ContentType.parse(content.contentType);
        response.headers.contentLength = content.bytes.length;
        if (request.method == 'GET') response.add(content.bytes);
        return;
      }
      final session = parts.isEmpty ? null : _sessions[parts.first];
      final isResource = parts.length == 4 && parts[1] == 'hls';
      if (session == null || (parts.length != 2 && !isResource)) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      session.used = DateTime.now();
      relayRequests++;
      _noteActivity(0);
      // Push every chunk to the player as it lands: with the
      // default output buffering, small streamed chunks sit in
      // the relay until the buffer fills, recreating the
      // head-of-line wait the streaming segments removed.
      response.bufferOutput = false;
      if (isResource) {
        await session.relayResource(request, parts[2]);
      } else {
        await session.relay(request);
      }
    } catch (_) {
      try {
        // Headers may already be sent mid-stream; setting the
        // status then throws and is ignored. Preserve an
        // upstream refusal status when we have one.
        final upstreamStatus = int.tryParse(
          RegExp(r'上游返回 (\d+)').firstMatch(lastDiagnostic ?? '')?.group(1) ??
              '',
        );
        response.statusCode = upstreamStatus ?? HttpStatus.badGateway;
        response.headers.contentType = ContentType.text;
        response.write(
          'DTV 中转失败：${lastDiagnostic ?? lastUpstreamShape ?? '上游无响应'}',
        );
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }
}

/// A parsed single Range: `bytes=start-end`, `bytes=start-` or
/// the suffix form `bytes=-N`.
class _Range {
  const _Range({this.start, this.end, this.suffix});
  final int? start;
  final int? end;
  final int? suffix;

  static _Range? parse(String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(header.trim());
    if (match == null) return null;
    final first = match.group(1)!;
    final second = match.group(2)!;
    if (first.isEmpty && second.isEmpty) return null;
    if (first.isEmpty) return _Range(suffix: int.parse(second));
    return _Range(
      start: int.parse(first),
      end: second.isEmpty ? null : int.parse(second),
    );
  }

  String get header =>
      suffix != null ? 'bytes=-$suffix' : 'bytes=$start-${end ?? ''}';
}

class _Session {
  _Session(this.token, this.upstream, this.headers, {this.knownLength})
    : _is139 = upstream.pathSegments.any((s) {
        final segment = s.toLowerCase();
        return segment.contains('139') ||
            segment.contains('caiyun') ||
            segment.contains('移动云盘') ||
            segment.contains('chinamobile') ||
            segment.contains('china-mobile');
      });
  final String token;
  final Uri upstream;

  /// Upstream proved to be an HLS playlist (139 transcoding):
  /// relay() then serves the rewritten master playlist and
  /// relayResource() the variant/segment/key URIs inside it.
  bool _isHls = false;

  /// Probe proved the upstream answers file bytes (not a
  /// playlist), so a segmented relay may send its 206 headers
  /// to the player before the first upstream segment lands.
  bool _mediaConfirmed = false;

  /// Playlist sub-resources by id, plus reverse dedupe so a
  /// re-fetched master playlist reuses ids for unchanged URIs.
  final _resources = <String, Uri>{};
  final _resourceIds = <String, String>{};
  int _resourceSeq = 0;

  /// China Mobile (139) drive, recognised from the AList mount
  /// path (Jason's `a139`) up front and from the redirect host
  /// (caiyun/139.com/10086.cn) once seen. 139 gets a gentler
  /// policy (1.1.50): its signed links are short-lived and its
  /// CDN answers Range non-conformantly, so six parallel segment
  /// connections re-resolving the link can be refused or stall
  /// past the player's first-byte timeout while a single
  /// connection plays (other players use one connection).
  bool _is139;

  /// Shape of the last upstream answer, for diagnostics.
  String _shape = '尚未请求上游';

  /// Recent upstream answers in order (master → variant →
  /// segment …), for the failure page: Jason's 1.1.53 a139
  /// screenshot showed only the last hop (a 595396-byte
  /// octet-stream segment answer), so which step of the HLS
  /// chain the player died on was unknowable. Kind + status +
  /// length + requested Range only, never a signed URL.
  final _chain = <String>[];

  void _noteChain(
    Uri uri,
    HttpClientResponse response,
    String? range,
    bool isPlaylist,
  ) {
    final path = uri.path.toLowerCase();
    final kind = isPlaylist || path.endsWith('.m3u8')
        ? '列表'
        : path.endsWith('.ts') ||
              path.endsWith('.m4s') ||
              path.endsWith('.aac') ||
              path.endsWith('.mp4')
        ? '分片'
        : path.contains('key')
        ? '密钥'
        : _isHls
        ? '分片'
        : '资源';
    final entry =
        '$kind${response.statusCode}/${response.contentLength}'
        '${range == null ? '' : '($range)'}';
    // Consecutive identical segment answers collapse: the chain
    // should show the path taken, not fifty segment fetches.
    if (_chain.isEmpty || _chain.last != entry) _chain.add(entry);
    while (_chain.length > 8) {
      _chain.removeAt(0);
    }
    _shape = '${_shape.split(' 链:').first} 链:${_chain.join('→')}';
    MediaServerProxy.lastUpstreamShape = _shape;
  }

  int get _segmentSize => _is139
      ? min(MediaServerProxy.segmentBytes, 512 * 1024)
      : MediaServerProxy.segmentBytes;

  /// One HttpClient per session, shared by every segment and
  /// sub-resource fetch so TCP/TLS connections to the drive CDN
  /// are reused (keep-alive) instead of rebuilt per segment.
  HttpClient? _httpClient;
  HttpClient get _client => _httpClient ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    // Idle connections must survive a demuxer-full pause:
    // at 30 s Dart closed them while MPV drained its cache,
    // and the resume paid fresh TLS + segment latency right
    // when the cushion was thinnest.
    ..idleTimeout = const Duration(seconds: 120)
    ..maxConnectionsPerHost = 16
    // Never let Dart negotiate gzip: a decompressed body no
    // longer matches the upstream Content-Length we relay, and
    // video bytes do not compress anyway.
    ..autoUncompress = false;

  void dispose() {
    _httpClient?.close(force: true);
    _httpClient = null;
    _segmentCache.clear();
    _segmentCacheUsed = 0;
  }

  /// Final CDN URI after the WebDAV redirect, cached so segment
  /// fetches go straight to the drive instead of re-resolving
  /// through AList (API call + 302) twenty times a second at 4K
  /// bitrates. Cleared whenever the drive refuses (expired
  /// signature / strategy change), so the next fetch re-resolves
  /// a fresh signed link exactly as before.
  Uri? _resolvedUri;
  int get _concurrency => _is139 ? 1 : MediaServerProxy.segmentConcurrency;

  /// Completed segments by `start-end` window, LRU-evicted to
  /// [MediaServerProxy.segmentCacheBytes]. A repeat request
  /// for the same window (probe → play, retry, seek back)
  /// is served from memory instead of the drive.
  final _segmentCache = <String, Uint8List>{};
  int _segmentCacheUsed = 0;

  /// Segments currently downloading, by window: a second
  /// relay request needing the same window waits for the
  /// first download instead of opening a duplicate upstream
  /// connection for identical bytes.
  final _segmentInflight = <String, Completer<Uint8List?>>{};

  Uint8List? _cachedSegment(String key) {
    final bytes = _segmentCache.remove(key);
    if (bytes == null) return null;
    _segmentCache[key] = bytes; // refresh LRU position
    return bytes;
  }

  void _storeSegment(String key, Uint8List bytes) {
    if (bytes.length > MediaServerProxy.segmentCacheBytes) return;
    final replaced = _segmentCache.remove(key);
    if (replaced != null) _segmentCacheUsed -= replaced.length;
    _segmentCache[key] = bytes;
    _segmentCacheUsed += bytes.length;
    while (_segmentCacheUsed > MediaServerProxy.segmentCacheBytes &&
        _segmentCache.length > 1) {
      final oldest = _segmentCache.keys.first;
      _segmentCacheUsed -= _segmentCache.remove(oldest)!.length;
    }
  }

  /// Session-wide upstream slot budget (1.1.57). Before this,
  /// every player Range request spawned its own
  /// [_concurrency] segment downloads: AVPlayer/ExoPlayer
  /// probing a 27 GB file with several concurrent requests
  /// multiplied into 18–24 upstream connections against a
  /// 12-connection pool, so later requests (often the very
  /// probe the player was waiting on) queued inside
  /// HttpClient behind prefetch segments whose writer was
  /// blocked on the player not reading — data flowing
  /// everywhere except where it was needed, then a timeout.
  /// Now all relay requests of a session share [_concurrency]
  /// slots; the first segment of a request (the probe/play
  /// head) queues ahead of prefetch segments. Small single
  /// reads and playlist fetches bypass the budget — the pool
  /// headroom (12 vs 8) is theirs.
  int _slotsUsed = 0;
  final _slotWaitersHigh = <Completer<void>>[];
  final _slotWaitersLow = <Completer<void>>[];

  Future<bool> _acquireSlot(
    bool highPriority,
    bool Function() cancelled,
  ) async {
    if (_slotsUsed < _concurrency &&
        _slotWaitersHigh.isEmpty &&
        _slotWaitersLow.isEmpty) {
      _slotsUsed++;
      return true;
    }
    final waiter = Completer<void>();
    final queue = highPriority ? _slotWaitersHigh : _slotWaitersLow;
    queue.add(waiter);
    // A cancelled feed must leave the queue promptly: zombie
    // waiters from a superseded open attempt otherwise hold
    // their place ahead of the live attempt's head segment.
    while (!waiter.isCompleted) {
      await Future.any([
        waiter.future,
        Future<void>.delayed(const Duration(milliseconds: 200)),
      ]);
      if (cancelled() && !waiter.isCompleted) {
        queue.remove(waiter);
        return false;
      }
    }
    if (cancelled()) {
      _releaseSlot();
      return false;
    }
    return true;
  }

  void _releaseSlot() {
    final queue = _slotWaitersHigh.isNotEmpty
        ? _slotWaitersHigh
        : _slotWaitersLow;
    if (queue.isNotEmpty) {
      // Slot transfers to the waiter; count unchanged.
      queue.removeAt(0).complete();
    } else if (_slotsUsed > 0) {
      _slotsUsed--;
    }
  }

  static bool _is139Host(String host) {
    final h = host.toLowerCase();
    return h.endsWith('.139.com') ||
        h.contains('caiyun') ||
        h.endsWith('.10086.cn') ||
        h.contains('cmcc') ||
        h.contains('chinamobile');
  }

  /// File size from the WebDAV listing, when known. 139's CDN
  /// answers a Range request with 200 and only the partial
  /// Content-Length (no Content-Range at all), so without the
  /// known total the first segment looks like the whole file.
  final int? knownLength;
  String _lastHost = '';

  /// Total file length once any upstream answer reveals it;
  /// distinguishes a short segment at true EOF from one the
  /// drive closed early (which must resume, not truncate).
  int? _total;

  /// Header strategy for the drive CDN hop (1.1.51). Jason's
  /// a139 diagnostic: mcloud.139.com answered the first segment
  /// with 200 text/plain, 5732 bytes, no Content-Range — an
  /// anti-leech / expired-signature page, not media. Which
  /// Referer/Origin/UA combination 139 accepts is not knowable
  /// from here, and the Referer/Origin we added may itself be
  /// the refusal cause, so a non-media answer advances through
  /// strategies (drive referer+origin, none, CDN-host referer,
  /// mobile UA, …) re-resolving a fresh signed link each time.
  /// The strategy that returns media sticks for the session.
  int _strategy = 0;
  static const _strategyCount = 5;

  /// Sanitised head of the last non-media upstream body, so the
  /// failure page shows what the drive actually said.
  String? _errorBody;
  String get _errorBodySuffix => _errorBody == null ? '' : ' 响应体：$_errorBody';

  /// Authority (host:port) of the final hop, to tell a CDN
  /// redirect from the WebDAV server proxying the file itself.
  String _lastAuthority = '';

  /// Cycle to the next header strategy and force a fresh
  /// signed link. Before 1.1.61 this was monotonic with a
  /// lifetime cap of 4 advances: every mid-play refusal
  /// (Baidu signed link expiring minutes in, a concurrency
  /// 403, a throttle wave) burned one strategy forever, and
  /// once the cap was hit the next refusal was fed to the
  /// player as a hard error — Jason: 百度播放几分钟后播放
  /// 失败. Cycling means a transient refusal walks the
  /// strategies and lands back on the one that works, within
  /// the same segment fetch; callers bound their retry loop
  /// so a genuinely dead upstream still fails diagnosed.
  bool _advanceStrategy() {
    if (_lastAuthority == upstream.authority) return false;
    _strategy = (_strategy + 1) % _strategyCount;
    _resolvedUri = null;
    return true;
  }

  /// True when the answer is an error page dressed as success:
  /// a text/JSON type far smaller than the file or the requested
  /// window (139: text/plain 5732 bytes for a 256 KiB segment).
  /// A full-length segment merely mislabelled text/plain is
  /// media and passes.
  bool _isNonMedia(_FetchResult result, int? wanted) {
    // An HLS playlist is media however it is labelled (139
    // serves its master playlist as 200 text/plain).
    if (result.isPlaylist) return false;
    final response = result.response;
    final type = response.headers.contentType?.mimeType.toLowerCase() ?? '';
    if (!type.startsWith('text/') && type != 'application/json') {
      return false;
    }
    // A Content-Range answer is a real segment whatever the
    // label; Jason's error page had none.
    if (response.headers.value(HttpHeaders.contentRangeHeader) != null) {
      return false;
    }
    final length = response.contentLength;
    if (length < 0 || length >= 128 * 1024) return false;
    if (knownLength != null && length >= knownLength!) return false;
    if (wanted != null && length >= wanted) return false;
    return true;
  }

  /// Read and sanitise the head of a non-media body for the
  /// diagnostic: whitespace collapsed, URLs and long token-like
  /// runs removed (signed links must never reach the UI/log).
  Future<void> _captureErrorBody(_FetchResult result) async {
    try {
      final bytes = <int>[];
      if (result.bufferedBody != null) {
        bytes.addAll(result.bufferedBody!.take(8192));
      } else {
        await for (final chunk in result.response.timeout(
          const Duration(seconds: 5),
        )) {
          bytes.addAll(chunk);
          if (bytes.length >= 8192) break;
        }
      }
      var text = utf8.decode(bytes.take(8192).toList(), allowMalformed: true);
      text = text
          .replaceAll(RegExp(r'https?://\S+'), '[链接]')
          .replaceAll(RegExp(r'[A-Za-z0-9+/=_-]{24,}'), '[已脱敏]')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (text.length > 160) text = '${text.substring(0, 160)}…';
      _errorBody = text.isEmpty ? null : text;
    } catch (_) {
      // Body unreadable; the shape alone still diagnoses.
    }
  }

  String _diagnose(String message) {
    MediaServerProxy.lastDiagnostic = message;
    developer.log(message, name: 'DTV.MediaServerProxy');
    return message;
  }

  /// Headers for the WebDAV host (Authorization / User-Agent).
  final Map<String, String> headers;
  DateTime used = DateTime.now();

  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  Future<void> relay(HttpRequest request) async {
    if (_isHls) {
      await _relayPlaylist(request);
      return;
    }
    final range = _Range.parse(request.headers.value(HttpHeaders.rangeHeader));
    if (request.method == 'HEAD') {
      await _relayHead(request);
      return;
    }
    // Resolve a suffix range to an absolute start when the total
    // length is knowable; players use it for tail metadata (mkv
    // cues) and some drive CDNs mishandle the suffix form.
    var start = range?.start ?? 0;
    int? endCap = range?.end;
    if (range?.suffix != null) {
      final total = await _probeTotal();
      if (total == null) {
        await _relaySingle(request, range);
        return;
      }
      start = max(0, total - range!.suffix!);
      endCap = total - 1;
    }
    final wanted = endCap == null ? null : endCap - start + 1;
    if (wanted != null && wanted <= _segmentSize) {
      await _relaySingle(request, _Range(start: start, end: endCap));
      return;
    }
    await _relaySegmented(request, start, endCap, ranged: range != null);
  }

  Future<void> _relayHead(HttpRequest request) async {
    // Some drive CDNs reject HEAD; probe with a 1-byte ranged GET
    // and answer with the total length instead.
    var result = await _fetch('bytes=0-0');
    if (result.isPlaylist) {
      try {
        await _servePlaylist(request, result);
      } finally {
        result.client.close(force: true);
      }
      return;
    }
    if (result.response.statusCode >= 400) {
      result.client.close(force: true);
      result = await _fetch(null);
    }
    final upstreamResponse = result.response;
    final response = request.response;
    try {
      _copyHeaders(upstreamResponse.headers, response);
      final total = _totalLength(upstreamResponse);
      if (total != null && upstreamResponse.statusCode < 400) {
        response.statusCode = HttpStatus.ok;
        response.headers.removeAll(HttpHeaders.contentRangeHeader);
        response.contentLength = total;
      } else {
        response.statusCode = upstreamResponse.statusCode;
        if (upstreamResponse.contentLength >= 0) {
          response.contentLength = upstreamResponse.contentLength;
        }
      }
    } finally {
      result.client.close(force: true);
    }
  }

  Future<int?> _probeTotal() async {
    try {
      final result = await _fetch('bytes=0-0');
      try {
        if (result.response.statusCode >= 400) return null;
        return _totalLength(result.response);
      } finally {
        result.client.close(force: true);
      }
    } catch (_) {
      return null;
    }
  }

  /// One upstream request, with the answer normalised so the
  /// player always sees a standards-shaped Range reply.
  Future<void> _relaySingle(HttpRequest request, _Range? range) async {
    final wanted = range == null
        ? knownLength
        : range.suffix ??
              (range.end == null ? null : range.end! - (range.start ?? 0) + 1);
    var result = await _fetch(range?.header);
    var upstreamResponse = result.response;
    // Non-media error page or anti-leech refusal from the CDN:
    // never feed it to the player; change header strategy and
    // re-resolve a fresh signed link instead.
    var strategyTries = 0;
    while (_isNonMedia(result, wanted) ||
        (upstreamResponse.statusCode >= 400 &&
            upstreamResponse.statusCode !=
                HttpStatus.requestedRangeNotSatisfiable)) {
      await _captureErrorBody(result);
      result.client.close(force: true);
      if (++strategyTries > _strategyCount + 1 || !_advanceStrategy()) {
        break;
      }
      result = await _fetch(range?.header);
      upstreamResponse = result.response;
    }
    if (range != null &&
        upstreamResponse.statusCode ==
            HttpStatus.requestedRangeNotSatisfiable) {
      // Drive rejects the Range form; fetch the whole file and
      // slice it here instead of failing playback.
      result.client.close(force: true);
      result = await _fetch(null);
      upstreamResponse = result.response;
    }
    final response = request.response;
    try {
      if (result.isPlaylist) {
        await _servePlaylist(request, result);
        return;
      }
      if (_isNonMedia(result, wanted)) {
        _diagnose('上游返回非媒体数据（$_lastHost）· $_shape$_errorBodySuffix');
        response.statusCode = HttpStatus.badGateway;
        response.headers.contentType = ContentType.text;
        response.write('DTV 中转：${MediaServerProxy.lastDiagnostic}');
        return;
      }
      if (upstreamResponse.statusCode >= 400) {
        _diagnose(
          '上游返回 ${upstreamResponse.statusCode}（$_lastHost）· '
          '$_shape$_errorBodySuffix',
        );
        response.statusCode = upstreamResponse.statusCode;
        response.headers.contentType = ContentType.text;
        response.write('DTV 中转：${MediaServerProxy.lastDiagnostic}');
        return;
      }
      _copyHeaders(upstreamResponse.headers, response);
      final total = _totalLength(upstreamResponse);
      if (range != null && upstreamResponse.statusCode == HttpStatus.ok) {
        if (_isPartialBody(upstreamResponse, range)) {
          // 139-style: partial body, wrong status, often no
          // Content-Range either. Rewrite to a real 206 and
          // synthesise the range from the known total.
          response.statusCode = HttpStatus.partialContent;
          final start = range.suffix != null
              ? (total == null ? 0 : max(0, total - range.suffix!))
              : (range.start ?? 0);
          final length = upstreamResponse.contentLength;
          if (length > 0) {
            // A 206 must carry Content-Range even when the
            // total is unknown (1.1.54: players stall on a
            // range-less 206).
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${start + length - 1}/${total ?? '*'}',
            );
          }
          if (length >= 0) response.contentLength = length;
          await response.addStream(result.bodyStream);
          return;
        }
        // Range ignored: full body. Slice the requested window.
        final start = range.suffix != null
            ? (total == null ? 0 : max(0, total - range.suffix!))
            : (range.start ?? 0);
        final end = range.end ?? (total == null ? null : total - 1);
        response.statusCode = HttpStatus.partialContent;
        if (end != null) {
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${total ?? '*'}',
          );
          response.contentLength = end - start + 1;
        }
        await _writeSliced(response, result.bodyStream, start, end);
        return;
      }
      response.statusCode = upstreamResponse.statusCode;
      if (upstreamResponse.contentLength >= 0) {
        response.contentLength = upstreamResponse.contentLength;
      }
      await response.addStream(result.bodyStream);
    } finally {
      result.client.close(force: true);
    }
  }

  /// Large/open-ended read: fetch [segmentBytes] windows with a
  /// few connections in flight and write them in order, chunk by
  /// chunk as they land (1.1.51). Each segment re-resolves the
  /// signed link from the WebDAV URL, so an expiring link or a
  /// dropped connection only costs one segment resume, and
  /// per-connection drive throttles (the 4K stall) are spread
  /// across connections.
  ///
  /// Before 1.1.51 a segment was buffered whole before any of it
  /// reached the player, and a segment the drive closed early
  /// silently truncated the stream while the relay had promised
  /// the player a longer Content-Length — the player then waited
  /// and reported 视频连接超时 even though the diagnostic showed a
  /// standard 206 segment answer (Jason's a139 screenshot).
  Future<void> _relaySegmented(
    HttpRequest request,
    int start,
    int? endCap, {
    required bool ranged,
  }) async {
    final segment = _segmentSize;
    // Small first chunk for every drive: headers plus the first
    // bytes reach the player quickly even on a throttled link,
    // instead of after a whole segment downloads.
    final firstSize = min(segment, MediaServerProxy.firstChunkBytes);
    var firstEnd = endCap == null
        ? start + firstSize - 1
        : min(endCap, start + firstSize - 1);
    // Repeat request for a window already downloaded (probe →
    // play, retry): serve the head from the segment cache
    // without touching upstream at all. Needs a known total
    // to answer Content-Range/Content-Length honestly.
    final knownTotal = _total ?? knownLength;
    final cachedFirst = knownTotal == null
        ? null
        : _cachedSegment('$start-$firstEnd');
    _OpenedSegment? first;
    var slotHeld = false;
    // Headers first (1.1.58): when the probe already proved
    // file bytes and the listing gave the total, the 206
    // headers go to the player immediately instead of after
    // the first upstream segment's header wait. AVPlayer /
    // ExoPlayer / MPV all run their own read timeouts that
    // DTV's activity-aware deadline cannot extend; a Baidu
    // time-to-first-byte past those killed the open while
    // the relay was working. Dart only sends headers with
    // the first body byte, so the writer below detaches the
    // socket with headers written, then streams raw bytes
    // (Content-Length is exact, no chunked framing needed).
    final headersFirst =
        cachedFirst == null && _mediaConfirmed && knownTotal != null;
    if (cachedFirst == null && !headersFirst) {
      // The head segment takes a session slot at high
      // priority; the feed it is handed to releases it.
      slotHeld = await _acquireSlot(true, () => false);
      try {
        first = await _openSegment(start, firstEnd);
      } catch (error) {
        if (error is HttpException && !error.message.contains('416')) {
          // A refusal (403/404) will not heal by clamping.
          _releaseSlot();
          rethrow;
        }
        // Some CDNs 416 a segment whose end runs past EOF instead
        // of clamping it. Probe the total and retry clamped.
        final total = await _probeTotal();
        if (total == null || total <= start) {
          _releaseSlot();
          rethrow;
        }
        endCap = total - 1;
        firstEnd = min(endCap, start + firstSize - 1);
        try {
          first = await _openSegment(start, firstEnd);
        } catch (_) {
          _releaseSlot();
          rethrow;
        }
      }
    }
    final response = request.response;
    if (first?.playlist != null) {
      final result = first!.playlist!;
      try {
        await _servePlaylist(request, result);
      } finally {
        result.client.close(force: true);
        if (slotHeld) _releaseSlot();
      }
      return;
    }
    if (first?.fullBody != null) {
      // Upstream ignores Range: stream-slice the full body.
      final result = first!.fullBody!;
      try {
        _copyHeaders(result.response.headers, response);
        final total = _totalLength(result.response);
        final end = endCap ?? (total == null ? null : total - 1);
        if (ranged) {
          response.statusCode = HttpStatus.partialContent;
          if (total != null && end != null) {
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/$total',
            );
            response.contentLength = end - start + 1;
          }
        } else {
          response.statusCode = HttpStatus.ok;
          if (result.response.contentLength >= 0) {
            response.contentLength = result.response.contentLength;
          }
        }
        await _writeSliced(response, result.bodyStream, start, end);
      } finally {
        result.client.close(force: true);
        if (slotHeld) _releaseSlot();
      }
      return;
    }
    final total = first?.total ?? _total ?? knownTotal;
    final lastByte = endCap ?? (total == null ? null : total - 1);
    if (first != null) {
      _copyHeaders(first.headers, response);
    } else {
      // Cached head: no upstream headers to copy; label by
      // extension exactly as _copyHeaders would.
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final mime = _mimeForExtension(upstream.path);
      if (mime != null) {
        response.headers.set(HttpHeaders.contentTypeHeader, mime);
      }
    }
    response.statusCode = ranged ? HttpStatus.partialContent : HttpStatus.ok;
    if (ranged && lastByte != null) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$lastByte/${total ?? '*'}',
      );
    }
    if (lastByte != null) response.contentLength = lastByte - start + 1;
    Socket? socket;
    if (headersFirst) {
      socket = await response.detachSocket(writeHeaders: true);
    }

    final feeds = <_SegmentFeed>[
      _SegmentFeed(
        this,
        start,
        firstEnd,
        opened: first,
        highPriority: true,
        slotHeld: slotHeld,
      ),
    ];
    var nextFetch = firstEnd + 1;
    var index = 0;
    void fillPending() {
      // Keep up to _concurrency segments downloading ahead of the
      // writer. With an unknown total, only queue the next
      // segment once the current one arrived in full — a short
      // segment then means EOF, not a gap to jump over.
      while (feeds.length - index < _concurrency &&
          (lastByte == null || nextFetch <= lastByte)) {
        if (lastByte == null && feeds.isNotEmpty && !feeds.last.arrivedInFull) {
          return;
        }
        final segStart = nextFetch;
        final segEnd = lastByte == null
            ? segStart + segment - 1
            : min(lastByte, segStart + segment - 1);
        feeds.add(_SegmentFeed(this, segStart, segEnd)..startFetch());
        nextFetch = segEnd + 1;
        if (lastByte == null) return;
      }
    }

    var unflushed = 0;
    var sentFirst = false;
    try {
      feeds.first.startFetch();
      fillPending();
      // No empty flush here: it does not send headers until data
      // is added and would deadlock the writer before it reads
      // the first chunk. The first add+flush below sends both.
      while (index < feeds.length) {
        final feed = feeds[index];
        final chunk = await feed.next();
        if (chunk == null) {
          index++;
          // A two-hour film is thousands of feeds; drop the
          // completed ones so the list (and each feed's
          // buffers) does not grow for the whole session.
          if (index > 64) {
            feeds.removeRange(0, index);
            index = 0;
          }
          fillPending();
          continue;
        }
        // Flush the first chunk immediately (headers + first
        // bytes), then batch: a flush per network chunk made
        // the relay isolate compete with decode/render.
        if (socket != null) {
          socket.add(chunk);
        } else {
          response.add(chunk);
        }
        unflushed += chunk.length;
        if (!sentFirst || unflushed >= 256 * 1024) {
          sentFirst = true;
          unflushed = 0;
          if (socket != null) {
            await socket.flush();
          } else {
            await response.flush();
          }
        }
      }
    } catch (_) {
      // Player went away (seek/close) or a segment failed after
      // its resumes: stop upstream work instead of downloading
      // into a dead response.
      for (final feed in feeds) {
        feed.cancel();
      }
      socket?.destroy();
      rethrow;
    } finally {
      for (final feed in feeds) {
        feed.cancel();
      }
      if (socket != null) {
        try {
          await socket.close();
        } catch (_) {}
      }
    }
  }

  /// Open one segment request and classify the answer without
  /// consuming the body: a partial stream to relay, or the
  /// untouched full-body response when the upstream ignores
  /// Range. Throws a diagnosed [HttpException] on refusal.
  Future<_OpenedSegment> _openSegment(int start, int end) async {
    // Bounded strategy cycle: a transient refusal (expired
    // Baidu link, concurrency 403) walks the strategies and
    // returns to the working one on a fresh signed link,
    // inside this segment fetch — the player never sees it.
    // Two full cycles with a pause between: a throttle wave
    // outlasting one cycle must not fail the head segment
    // (feed resumes never get a chance if the open throws).
    for (var tries = 0; ; tries++) {
      if (tries == _strategyCount + 2) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        _resolvedUri = null;
      }
      final result = await _fetch('bytes=$start-$end');
      final upstreamResponse = result.response;
      final total = _totalLength(upstreamResponse);
      if (total != null) _total = total;
      // Error page instead of media (139 text/plain), or an
      // anti-leech refusal: capture what the drive said, change
      // header strategy, and re-resolve a fresh signed link.
      // Only when every strategy fails does the player see a
      // diagnosed error — never the error page as media.
      if (result.isPlaylist) {
        return _OpenedSegment(
          headers: upstreamResponse.headers,
          total: null,
          playlist: result,
        );
      }
      if (_isNonMedia(result, end - start + 1) ||
          upstreamResponse.statusCode >= 400) {
        final status = upstreamResponse.statusCode;
        await _captureErrorBody(result);
        result.client.close(force: true);
        if (status != HttpStatus.requestedRangeNotSatisfiable &&
            tries <= _strategyCount * 2 + 1 &&
            _advanceStrategy()) {
          continue;
        }
        throw HttpException(
          _diagnose(
            status >= 400
                ? '上游返回 $status（$_lastHost）· $_shape$_errorBodySuffix'
                : '上游返回非媒体数据（$_lastHost）· $_shape$_errorBodySuffix',
          ),
        );
      }
      final contentRange = _parseContentRange(
        upstreamResponse.headers.value(HttpHeaders.contentRangeHeader),
      );
      final partial =
          upstreamResponse.statusCode == HttpStatus.partialContent ||
          (upstreamResponse.statusCode == HttpStatus.ok &&
              (contentRange != null ||
                  _isPartialBody(
                    upstreamResponse,
                    _Range(start: start, end: end),
                  )));
      if (!partial) {
        // Range ignored: hand the full body back for slicing
        // rather than buffering a whole 4K file.
        return _OpenedSegment(
          headers: upstreamResponse.headers,
          total: total,
          fullBody: result,
        );
      }
      return _OpenedSegment(
        headers: upstreamResponse.headers,
        total: total,
        stream: result.bodyStream,
        client: result.client,
      );
    }
  }

  /// Fetch the master playlist fresh (signed variant URIs
  /// expire) and serve it rewritten. A Range request gets the
  /// whole playlist with 200: playlists are small and players
  /// re-request segments, not playlist byte ranges.
  Future<void> _relayPlaylist(HttpRequest request) async {
    var result = await _fetch(null);
    var strategyTries = 0;
    while (!result.isPlaylist &&
        (_isNonMedia(result, null) || result.response.statusCode >= 400)) {
      await _captureErrorBody(result);
      result.client.close(force: true);
      if (++strategyTries > _strategyCount + 1 || !_advanceStrategy()) {
        break;
      }
      result = await _fetch(null);
    }
    try {
      if (!result.isPlaylist) {
        _diagnose('上游返回非媒体数据（$_lastHost）· $_shape$_errorBodySuffix');
        final response = request.response;
        response.statusCode = HttpStatus.badGateway;
        response.headers.contentType = ContentType.text;
        response.write('DTV 中转：${MediaServerProxy.lastDiagnostic}');
        return;
      }
      await _servePlaylist(request, result);
    } finally {
      result.client.close(force: true);
    }
  }

  Future<void> _servePlaylist(HttpRequest request, _FetchResult result) async {
    _isHls = true;
    final text = utf8.decode(result.bufferedBody!, allowMalformed: true);
    final rewritten = _rewritePlaylist(text, result.finalUri);
    final bytes = utf8.encode(rewritten);
    final response = request.response;
    response.statusCode = HttpStatus.ok;
    response.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/vnd.apple.mpegurl',
    );
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    response.headers.removeAll(HttpHeaders.contentRangeHeader);
    response.contentLength = bytes.length;
    if (request.method != 'HEAD') {
      response.add(bytes);
      // Count playlist bytes as supplied: the failure page
      // showed 已供0.0MB for a master playlist that had in
      // fact been served, hiding which hop the player died on.
      MediaServerProxy.bytesRelayed += bytes.length;
      MediaServerProxy._noteActivity(bytes.length);
    }
  }

  /// Rewrite every URI in a playlist (variant/audio rendition
  /// lines, segment lines, and URI="…" attributes on
  /// EXT-X-MEDIA/KEY/MAP/I-FRAME-STREAM-INF/PART/…) to a relay
  /// sub-resource, resolved against the playlist's final URL
  /// with its signed query preserved untouched.
  String _rewritePlaylist(String text, Uri base) {
    String register(String uri) {
      if (uri.isEmpty || uri.startsWith('data:')) return uri;
      final resolved = base.resolve(uri);
      final key = resolved.toString();
      var id = _resourceIds[key];
      if (id == null) {
        id = '${_resourceSeq++}';
        _resourceIds[key] = id;
        _resources[id] = resolved;
        // A long film registers hundreds of segments up front;
        // keep far more than one playlist needs, evict oldest.
        while (_resources.length > 32768) {
          final oldest = _resources.keys.first;
          _resourceIds.remove(_resources.remove(oldest).toString());
        }
      }
      final name = resolved.pathSegments.where((e) => e.isNotEmpty).lastOrNull;
      return '/$token/hls/$id/${Uri.encodeComponent(name ?? 'resource')}';
    }

    final uriAttr = RegExp(r'URI="([^"]*)"');
    return _selectHighestVariant(text)
        .split('\n')
        .map((line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) return line;
          if (trimmed.startsWith('#')) {
            return line.replaceAllMapped(
              uriAttr,
              (m) => 'URI="${register(m.group(1)!)}"',
            );
          }
          return register(trimmed);
        })
        .join('\n');
  }

  /// Master playlist → keep only the highest variant (1.1.56).
  ///
  /// 139's transcoded master lists several rungs; handed the
  /// whole ladder, ExoPlayer/AVPlayer/MPV adaptive logic starts
  /// low and, misjudging relay throughput, stays low — Jason's
  /// 4K file played blurry. Ranking is by pixel count first
  /// (clarity is what he asked for), then BANDWIDTH; a variant
  /// without RESOLUTION ranks by BANDWIDTH alone. The kept
  /// variant's referenced rendition groups (AUDIO / SUBTITLES /
  /// VIDEO / CLOSED-CAPTIONS) stay paired; other variants,
  /// unreferenced renditions and I-frame trick-play entries go.
  /// Media playlists (no EXT-X-STREAM-INF) pass through
  /// untouched, so segment/key/map rewriting is unaffected.
  /// This only ever runs on the WebDAV relay path — collection
  /// sources and their ad filtering never see it.
  String _selectHighestVariant(String text) {
    final lines = text.split('\n');
    // Variant = tag line index + following URI line index.
    final variants = <(int, int, int, int)>[]; // tag, uri, pixels, bandwidth
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].trim().startsWith('#EXT-X-STREAM-INF')) continue;
      var uri = i + 1;
      while (uri < lines.length &&
          (lines[uri].trim().isEmpty || lines[uri].trim().startsWith('#'))) {
        uri++;
      }
      if (uri >= lines.length) continue;
      final attrs = _playlistAttrs(lines[i]);
      final res = RegExp(
        r'^(\d+)x(\d+)$',
      ).firstMatch(attrs['RESOLUTION'] ?? '');
      final pixels = res == null
          ? 0
          : int.parse(res.group(1)!) * int.parse(res.group(2)!);
      final bandwidth =
          int.tryParse(attrs['AVERAGE-BANDWIDTH'] ?? '') ??
          int.tryParse(attrs['BANDWIDTH'] ?? '') ??
          0;
      variants.add((i, uri, pixels, bandwidth));
    }
    if (variants.isEmpty) return text;
    variants.sort((a, b) {
      final byPixels = b.$3.compareTo(a.$3);
      return byPixels != 0 ? byPixels : b.$4.compareTo(a.$4);
    });
    final best = variants.first;
    final bestAttrs = _playlistAttrs(lines[best.$1]);
    final keepGroups = {
      for (final key in ['AUDIO', 'SUBTITLES', 'VIDEO', 'CLOSED-CAPTIONS'])
        if (bestAttrs[key] != null) bestAttrs[key]!,
    };
    final resolution = bestAttrs['RESOLUTION'];
    final mbps = best.$4 > 0
        ? ' · ${(best.$4 / 1000000).toStringAsFixed(1)} Mbps'
        : '';
    MediaServerProxy.lastHlsVariant =
        '${resolution ?? '未知分辨率'}$mbps'
        '（转码共 ${variants.length} 档，已选最高档）';
    if (variants.length == 1) return text;
    final drop = <int>{};
    for (final v in variants.skip(1)) {
      drop.add(v.$1);
      drop.add(v.$2);
    }
    final kept = <String>[];
    for (var i = 0; i < lines.length; i++) {
      if (drop.contains(i)) continue;
      final trimmed = lines[i].trim();
      if (trimmed.startsWith('#EXT-X-I-FRAME-STREAM-INF')) continue;
      if (trimmed.startsWith('#EXT-X-MEDIA:')) {
        final group = _playlistAttrs(lines[i])['GROUP-ID'];
        if (group != null && !keepGroups.contains(group)) continue;
      }
      kept.add(lines[i]);
    }
    return kept.join('\n');
  }

  /// Attribute list of an HLS tag line, honouring quoted values
  /// that contain commas (CODECS="avc1…,mp4a…").
  Map<String, String> _playlistAttrs(String line) {
    final attrs = <String, String>{};
    final body = line.substring(line.indexOf(':') + 1);
    for (final m in RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)').allMatches(body)) {
      var value = m.group(2)!;
      if (value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      attrs[m.group(1)!] = value;
    }
    return attrs;
  }

  /// Serve one playlist sub-resource (variant playlist, audio
  /// rendition, segment, key, init map): fetched with the
  /// session's learned header strategy, redirects followed,
  /// signed query untouched. Nested playlists are rewritten
  /// again; segments stream through with Range honoured.
  Future<void> relayResource(HttpRequest request, String id) async {
    final target = _resources[id];
    final response = request.response;
    if (target == null) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final range = request.headers.value(HttpHeaders.rangeHeader);
    var result = await _fetch(range, target: target);
    var strategyTries = 0;
    while (!result.isPlaylist &&
        (_isNonMedia(result, null) || result.response.statusCode >= 400)) {
      await _captureErrorBody(result);
      result.client.close(force: true);
      if (++strategyTries > _strategyCount + 1 || !_advanceStrategy()) {
        break;
      }
      result = await _fetch(range, target: target);
    }
    try {
      if (result.isPlaylist) {
        await _servePlaylist(request, result);
        return;
      }
      final upstreamResponse = result.response;
      if (_isNonMedia(result, null) || upstreamResponse.statusCode >= 400) {
        _diagnose('上游返回非媒体数据（$_lastHost）· $_shape$_errorBodySuffix');
        response.statusCode = upstreamResponse.statusCode >= 400
            ? upstreamResponse.statusCode
            : HttpStatus.badGateway;
        response.headers.contentType = ContentType.text;
        response.write('DTV 中转：${MediaServerProxy.lastDiagnostic}');
        return;
      }
      _copyHeaders(upstreamResponse.headers, response, path: target.path);
      // A segment the CDN labels octet-stream with an
      // extensionless URI gives the player nothing to sniff by
      // name; peek at the first bytes (TS sync / ftyp / ADTS)
      // and label it correctly before headers go out.
      var body = result.bodyStream.timeout(
        MediaServerProxy.upstreamStallTimeout,
      );
      if (request.method != 'HEAD') {
        body = await _sniffSegmentType(body, response, target);
      }
      final parsed = _Range.parse(range);
      final length = upstreamResponse.contentLength;
      if (parsed != null && upstreamResponse.statusCode == HttpStatus.ok) {
        // Jason's 1.1.53 a139 diagnostic: the player asked the
        // segment with an open range (bytes=0-), 139 answered
        // 200, no Content-Range, 595396 octet-stream bytes —
        // and the relay answered 206 with neither Content-Range
        // nor Content-Length (chunked), a shape ExoPlayer/MPV/
        // AVPlayer stall or refuse on. Every answer below is
        // standards-shaped: 200 + length for a whole segment,
        // 206 + synthesised Content-Range + length for a window.
        final hasRangeHeader =
            upstreamResponse.headers.value(HttpHeaders.contentRangeHeader) !=
            null;
        final wanted =
            parsed.suffix ??
            (parsed.end == null ? null : parsed.end! - (parsed.start ?? 0) + 1);
        if (hasRangeHeader || (wanted != null && length == wanted)) {
          // 139-style partial body (wrong status, maybe no
          // Content-Range): rewrite to a real 206.
          final start = parsed.suffix != null
              ? max(0, length - parsed.suffix!)
              : (parsed.start ?? 0);
          response.statusCode = HttpStatus.partialContent;
          if (!hasRangeHeader && length > 0) {
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${start + length - 1}/'
              '${start == 0 ? length : '*'}',
            );
          }
          if (length >= 0) response.contentLength = length;
          if (request.method != 'HEAD') await response.addStream(body);
          return;
        }
        final start = parsed.suffix != null
            ? (length > 0 ? max(0, length - parsed.suffix!) : 0)
            : (parsed.start ?? 0);
        if (start == 0 && parsed.end == null && parsed.suffix == null) {
          // Open range from 0 answered with the whole segment:
          // a plain 200 is the honest, playable answer.
          response.statusCode = HttpStatus.ok;
          response.headers.removeAll(HttpHeaders.contentRangeHeader);
          if (length >= 0) response.contentLength = length;
          if (request.method != 'HEAD') await response.addStream(body);
          return;
        }
        // Range ignored upstream: slice the window here and say
        // exactly which bytes these are.
        final end = parsed.end == null
            ? (length > 0 ? length - 1 : null)
            : (length > 0 ? min(parsed.end!, length - 1) : parsed.end);
        response.statusCode = HttpStatus.partialContent;
        if (end != null && end >= start) {
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${length > 0 ? length : '*'}',
          );
          response.contentLength = end - start + 1;
        }
        if (request.method != 'HEAD') {
          await _writeSliced(response, body, start, end);
        }
        return;
      }
      response.statusCode = upstreamResponse.statusCode;
      // A 206 without Content-Range (139) gets one synthesised
      // from the request window + answer length.
      if (upstreamResponse.statusCode == HttpStatus.partialContent &&
          upstreamResponse.headers.value(HttpHeaders.contentRangeHeader) ==
              null &&
          parsed != null &&
          length > 0) {
        final start = parsed.suffix != null
            ? max(0, length - parsed.suffix!)
            : (parsed.start ?? 0);
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${start + length - 1}/*',
        );
      }
      if (length >= 0) response.contentLength = length;
      if (request.method != 'HEAD') await response.addStream(body);
    } finally {
      result.client.close(force: true);
    }
  }

  /// Label an octet-stream/extensionless HLS segment by its
  /// first bytes (TS sync byte every 188, fMP4 ftyp box, ADTS
  /// sync, ID3) so players that sniff Content-Type accept it.
  /// Peeks one chunk and replays it; a labelled answer or a
  /// known extension passes through untouched.
  Future<Stream<List<int>>> _sniffSegmentType(
    Stream<List<int>> body,
    HttpResponse response,
    Uri target,
  ) async {
    final type =
        response.headers.value(HttpHeaders.contentTypeHeader)?.toLowerCase() ??
        '';
    if (type.isNotEmpty && !type.contains('octet-stream')) return body;
    if (_mimeForExtension(target.path) != null) return body;
    final iterator = StreamIterator(body);
    if (!await iterator.moveNext()) return const Stream.empty();
    final first = iterator.current;
    String? mime;
    if (first.length > 188 && first[0] == 0x47 && first[188] == 0x47) {
      mime = 'video/mp2t';
    } else if (first.length > 8 &&
        String.fromCharCodes(first.sublist(4, 8)) == 'ftyp') {
      mime = target.path.toLowerCase().contains('audio')
          ? 'audio/mp4'
          : 'video/mp4';
    } else if (first.length > 2 &&
        first[0] == 0xFF &&
        (first[1] & 0xF6) == 0xF0) {
      mime = 'audio/aac';
    } else if (first.length > 3 &&
        String.fromCharCodes(first.sublist(0, 3)) == 'ID3') {
      mime = 'audio/mpeg';
    }
    if (mime != null) {
      response.headers.set(HttpHeaders.contentTypeHeader, mime);
    }
    return () async* {
      yield first;
      while (await iterator.moveNext()) {
        yield iterator.current;
      }
    }();
  }

  Future<void> _writeSliced(
    HttpResponse response,
    Stream<List<int>> body,
    int start,
    int? end,
  ) async {
    var skipped = 0;
    var written = 0;
    final take = end == null ? null : end - start + 1;
    await for (final chunk in body) {
      var data = chunk;
      if (skipped < start) {
        final skip = min(start - skipped, data.length);
        skipped += skip;
        data = data.sublist(skip);
      }
      if (data.isEmpty) continue;
      if (take != null && written + data.length > take) {
        data = data.sublist(0, take - written);
      }
      if (data.isEmpty) break;
      response.add(data);
      written += data.length;
      if (take != null && written >= take) break;
    }
  }

  void _copyHeaders(HttpHeaders from, HttpResponse response, {String? path}) {
    for (final name in const [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
      HttpHeaders.etagHeader,
      HttpHeaders.lastModifiedHeader,
    ]) {
      final value = from.value(name);
      if (value != null) response.headers.set(name, value);
    }
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    // Some drive CDNs label video as octet-stream (or an HTML
    // error type); players that sniff Content-Type then refuse
    // a stream that is actually fine. Trust the extension —
    // including when the major type contradicts it (1.1.51:
    // Jason's a139 answer was labelled audio/flac on a stream
    // opened in the video player; the extension is what routed
    // the file, so it is what the player should be told).
    final upstreamType =
        from.value(HttpHeaders.contentTypeHeader)?.toLowerCase() ?? '';
    final mime = _mimeForExtension(path ?? upstream.path);
    if (mime != null &&
        (upstreamType.isEmpty ||
            upstreamType.contains('octet-stream') ||
            upstreamType.contains('text/html') ||
            !upstreamType.startsWith(mime.split('/').first))) {
      response.headers.set(HttpHeaders.contentTypeHeader, mime);
    }
  }

  static String? _mimeForExtension(String path) {
    final cleaned = path.trim().replaceAll(RegExp(r'[\s.]+$'), '');
    final ext = cleaned.contains('.')
        ? cleaned.split('.').last.trim().toLowerCase()
        : '';
    return const {
      'mp4': 'video/mp4',
      'm4v': 'video/mp4',
      'mkv': 'video/x-matroska',
      'webm': 'video/webm',
      'mov': 'video/quicktime',
      'avi': 'video/x-msvideo',
      'ts': 'video/mp2t',
      'flv': 'video/x-flv',
      'mp3': 'audio/mpeg',
      'flac': 'audio/flac',
      'm4a': 'audio/mp4',
      'aac': 'audio/aac',
      'm4s': 'video/iso.segment',
      'm3u8': 'application/vnd.apple.mpegurl',
      'ogg': 'audio/ogg',
      'wav': 'audio/wav',
      'm2ts': 'video/mp2t',
      'mts': 'video/mp2t',
      'wmv': 'video/x-ms-wmv',
      'mpg': 'video/mpeg',
      'mpeg': 'video/mpeg',
      '3gp': 'video/3gpp',
    }[ext];
  }

  ({int start, int end, int? total})? _parseContentRange(String? header) {
    if (header == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(header);
    if (match == null) return null;
    return (
      start: int.parse(match.group(1)!),
      end: int.parse(match.group(2)!),
      total: match.group(3) == '*' ? null : int.parse(match.group(3)!),
    );
  }

  int? _totalLength(HttpClientResponse response) {
    final contentRange = _parseContentRange(
      response.headers.value(HttpHeaders.contentRangeHeader),
    );
    if (contentRange?.total != null) return contentRange!.total;
    // A partial body without Content-Range (139) reports only
    // the segment length; the listing size is the real total.
    if (knownLength != null && knownLength! > 0) return knownLength;
    if (response.statusCode == HttpStatus.partialContent) return null;
    return response.contentLength >= 0 ? response.contentLength : null;
  }

  /// True when a 200 answer to a Range request actually carries
  /// only the requested window: its Content-Length equals the
  /// window size and is smaller than the known file size (or
  /// the window starts mid-file, where a full body would be
  /// longer than the window). A range-ignoring upstream returns
  /// the whole file, whose length differs from the window.
  bool _isPartialBody(HttpClientResponse response, _Range range) {
    final length = response.contentLength;
    if (length <= 0) return false;
    final wanted =
        range.suffix ??
        (range.end == null
            ? (knownLength == null ? null : knownLength! - (range.start ?? 0))
            : range.end! - (range.start ?? 0) + 1);
    if (wanted == null || length != wanted) return false;
    if (knownLength != null) return length < knownLength!;
    return (range.start ?? 0) > 0 || range.suffix != null;
  }

  /// GET [upstream] following redirects manually. Authorization is
  /// only sent while the host is still the WebDAV host; cookies
  /// are kept per host across hops.
  Future<_FetchResult> _fetch(String? range, {Uri? target}) async {
    // Start from the cached CDN link when we have one; if the
    // drive refuses it (expired signature), clear it and retry
    // once from the WebDAV URL for a fresh signed link.
    var startUri = target ?? _resolvedUri ?? upstream;
    for (var attempt = 0; attempt < 2; attempt++) {
      final usedResolved = target == null && startUri != upstream;
      final result = await _fetchFrom(startUri, range, target: target);
      if (usedResolved && result.response.statusCode >= 400) {
        _resolvedUri = null;
        result.client.close(force: true);
        startUri = upstream;
        continue;
      }
      return result;
    }
    throw const HttpException('上游重定向失败');
  }

  Future<_FetchResult> _fetchFrom(
    Uri startUri,
    String? range, {
    Uri? target,
  }) async {
    final client = _client;
    HttpClientRequest? lastRequest;
    MediaServerProxy._inFlightFetches++;
    try {
      var uri = startUri;
      final cookies = <String, List<Cookie>>{};
      for (var hop = 0; hop <= 10; hop++) {
        final request = await client.getUrl(uri);
        lastRequest = request;
        request.followRedirects = false;
        final sameHost = uri.host == upstream.host && uri.port == upstream.port;
        headers.forEach((name, value) {
          if (name.toLowerCase() == 'authorization' && !sameHost) return;
          request.headers.set(name, value);
        });
        if (request.headers.value(HttpHeaders.userAgentHeader) == null) {
          request.headers.set(HttpHeaders.userAgentHeader, _desktopUa);
        }
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        request.headers.set(HttpHeaders.acceptHeader, '*/*');
        if (!sameHost) _applyDriveHeaders(request, uri, _strategy, _is139);
        final jar = cookies[uri.host];
        if (jar != null && jar.isNotEmpty) {
          request.cookies.addAll(jar);
        }
        if (range != null) {
          request.headers.set(HttpHeaders.rangeHeader, range);
        }
        _lastHost = uri.host;
        _lastAuthority = uri.authority;
        if (_is139Host(uri.host)) _is139 = true;
        final response = await request.close().timeout(
          const Duration(seconds: 25),
          onTimeout: () => throw HttpException(
            _diagnose('上游响应超时（${uri.host}，25秒无响应，Range ${range ?? '无'}）'),
          ),
        );
        if (!_isRedirect(response.statusCode)) {
          // Host is the final hop's: a LAN host here means the
          // AList/OpenList server proxied the file itself instead
          // of redirecting to the drive CDN (Jason's a139
          // diagnostic), which the 跳转 count makes explicit.
          _shape =
              '状态${response.statusCode} 主机${uri.host} '
              '${hop == 0 ? '直连上游' : '跳转$hop次'} '
              'Content-Range${response.headers.value(HttpHeaders.contentRangeHeader) ?? '无'} '
              '长度${response.contentLength} '
              '类型${response.headers.contentType?.mimeType ?? '无'} '
              '请求Range ${range ?? '无'}${_is139 ? ' 139策略' : ''}';
          MediaServerProxy.lastUpstreamShape = _shape;
          // The CDN host identifies the drive more reliably
          // than the mount name Jason chose.
          MediaServerProxy.lastDriveLabel =
              MediaServerProxy.driveLabelForHost(uri.host) ??
              MediaServerProxy.lastDriveLabel;
        }
        final setCookies = response.cookies;
        if (setCookies.isNotEmpty) {
          cookies.putIfAbsent(uri.host, () => []).addAll(setCookies);
        }
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (_isRedirect(response.statusCode) && location != null) {
          await response.drain<void>();
          uri = uri.resolve(location);
          continue;
        }
        // Cache the resolved CDN link for the next segment.
        // Only for the file itself (target == null), never for
        // HLS sub-resources, and only once it answered media.
        if (target == null && uri != upstream && response.statusCode < 400) {
          _resolvedUri = uri;
        }
        // Small text answer: read it whole so an HLS playlist
        // (139 serves its master playlist as text/plain) is
        // recognised instead of rejected as an error page, and
        // an error page body is on hand for the diagnostic.
        List<int>? buffered;
        var isPlaylist = false;
        final mime = response.headers.contentType?.mimeType.toLowerCase() ?? '';
        if (response.statusCode == HttpStatus.ok &&
            response.headers.value(HttpHeaders.contentRangeHeader) == null &&
            response.contentLength > 0 &&
            response.contentLength <= 2 * 1024 * 1024 &&
            (mime.startsWith('text/') ||
                mime.contains('mpegurl') ||
                mime == 'application/json')) {
          buffered = await response
              .fold<List<int>>([], (all, c) => all..addAll(c))
              .timeout(const Duration(seconds: 20));
          final head = utf8
              .decode(buffered.take(64).toList(), allowMalformed: true)
              .replaceFirst('\uFEFF', '')
              .trimLeft();
          isPlaylist = head.startsWith('#EXTM3U');
        }
        _noteChain(uri, response, range, isPlaylist);
        return _FetchResult(
          client: _ClientHandle(lastRequest),
          response: response,
          finalUri: uri,
          bufferedBody: buffered,
          isPlaylist: isPlaylist,
        );
      }
      throw const HttpException('重定向次数过多');
    } catch (_) {
      // Abort only this request; the shared client and its
      // other in-flight segments keep their connections.
      try {
        lastRequest?.abort();
      } catch (_) {}
      rethrow;
    } finally {
      MediaServerProxy._inFlightFetches--;
    }
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  /// Drive CDNs that validate Referer/UA on the signed link.
  /// Only applied on the CDN host itself, never on the WebDAV
  /// host. [strategy] cycles the combinations a refusing CDN
  /// might accept (see _strategy): the drive referer we added
  /// may itself be what 139 rejects, so later strategies drop
  /// Referer/Origin or change UA entirely.
  static void _applyDriveHeaders(
    HttpClientRequest request,
    Uri uri,
    int strategy,
    bool is139Drive,
  ) {
    final host = uri.host.toLowerCase();
    String? driveReferer;
    if (host.endsWith('.123pan.com') ||
        host.endsWith('.123pan.cn') ||
        host.contains('123pan')) {
      driveReferer = 'https://www.123pan.com/';
    } else if (host.endsWith('.115.com') || host.contains('115cdn')) {
      driveReferer = 'https://115.com/';
    } else if (host.endsWith('.189.cn')) {
      driveReferer = 'https://cloud.189.cn/';
    } else if (_is139Host(host) || is139Drive) {
      // China Mobile download hosts are not all under 139.com
      // (caiyun / mcloud.139.com / 10086.cn CDN names appear);
      // a session recognised as 139 from its mount path gets
      // the 139 referer on whatever CDN host it lands on.
      driveReferer = 'https://yun.139.com/';
    } else if (host.endsWith('.baidu.com') || host.contains('baidupcs')) {
      driveReferer = 'https://pan.baidu.com/';
    }
    const mobileUa =
        'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36';
    // Start clean: a Referer/Origin carried from the WebDAV
    // request headers must not leak into a strategy that drops it.
    request.headers.removeAll(HttpHeaders.refererHeader);
    request.headers.removeAll('Origin');
    switch (strategy) {
      case 0:
        if (driveReferer != null) {
          request.headers.set(HttpHeaders.refererHeader, driveReferer);
          if (_is139Host(host) || is139Drive) {
            request.headers.set('Origin', 'https://yun.139.com');
          }
        }
        if (host.endsWith('.baidu.com') || host.contains('baidupcs')) {
          // Baidu PCS links are issued for the netdisk client UA
          // and reject browser UAs on some accounts.
          request.headers.set(HttpHeaders.userAgentHeader, 'pan.baidu.com');
        }
      case 1:
        // No Referer/Origin at all, desktop UA.
        request.headers.set(HttpHeaders.userAgentHeader, _desktopUa);
      case 2:
        // CDN host's own referer, no Origin.
        request.headers.set(HttpHeaders.refererHeader, 'https://${uri.host}/');
        request.headers.set(HttpHeaders.userAgentHeader, _desktopUa);
      case 3:
        // No Referer/Origin, mobile UA.
        request.headers.set(HttpHeaders.userAgentHeader, mobileUa);
      default:
        // Drive referer without Origin, mobile UA.
        if (driveReferer != null) {
          request.headers.set(HttpHeaders.refererHeader, driveReferer);
        }
        request.headers.set(HttpHeaders.userAgentHeader, mobileUa);
    }
  }
}

/// Release handle for one upstream fetch on the session's
/// shared HttpClient. close(force: true) aborts just this
/// request (probe/error/cancel paths); a fully drained response
/// returns its connection to the pool for the next segment.
class _ClientHandle {
  _ClientHandle(this._request);
  final HttpClientRequest? _request;
  bool _done = false;

  /// The body was fully drained: its connection returns to the
  /// shared pool, so a later close(force: true) must not abort
  /// and throw that connection away.
  void markDone() => _done = true;

  void close({bool force = false}) {
    if (!force || _done) return;
    try {
      _request?.abort();
    } catch (_) {}
  }
}

/// One upstream fetch: final-hop URI (playlist URIs resolve
/// against it), plus the body buffered whole when it was a
/// small text answer worth inspecting for #EXTM3U.
class _FetchResult {
  const _FetchResult({
    required this.client,
    required this.response,
    required this.finalUri,
    this.bufferedBody,
    this.isPlaylist = false,
  });
  final _ClientHandle client;
  final HttpClientResponse response;
  final Uri finalUri;
  final List<int>? bufferedBody;
  final bool isPlaylist;

  /// Body bytes tapped for relay activity: every relay path
  /// (single reads and playlist resources included, which
  /// 1.1.57 never noted) now counts as flowing for the
  /// player's activity-aware open deadline.
  Stream<List<int>> get bodyStream =>
      (bufferedBody != null ? Stream.value(bufferedBody!) : response).map((
        chunk,
      ) {
        MediaServerProxy._noteActivity(chunk.length);
        return chunk;
      });
}

/// One opened segment request: either a partial body stream to
/// relay, or the untouched full-body response when the upstream
/// ignores Range.
class _OpenedSegment {
  const _OpenedSegment({
    required this.headers,
    required this.total,
    this.stream,
    this.client,
    this.fullBody,
    this.playlist,
  });
  final HttpHeaders headers;
  final int? total;
  final Stream<List<int>>? stream;
  final _ClientHandle? client;
  final _FetchResult? fullBody;

  /// Upstream answered an HLS playlist instead of file bytes.
  final _FetchResult? playlist;
}

/// Downloads one segment in the background and hands its chunks
/// to the relay writer as they land, so the player is fed
/// continuously instead of after each whole segment (1.1.51).
/// A segment the drive closes early, stalls, or refuses is
/// resumed from the byte it reached on a fresh signed link;
/// only exhausting the attempts surfaces an error. A short
/// segment at true EOF (known total reached, or total unknown)
/// simply ends the feed.
class _SegmentFeed {
  _SegmentFeed(
    this._session,
    this.start,
    this.end, {
    _OpenedSegment? opened,
    this.highPriority = false,
    bool slotHeld = false,
  }) : _opened = opened,
       _slotHeld = slotHeld;

  final _Session _session;
  final int start;
  final int end;
  _OpenedSegment? _opened;

  /// Head segment of a relay request: queues ahead of
  /// prefetch segments for a session upstream slot.
  final bool highPriority;
  bool _slotHeld;

  String get _key => '$start-$end';

  /// Bytes collected for the segment cache; only kept when
  /// the window fits the cache budget. BytesBuilder keeps
  /// the chunks as-is and materialises one Uint8List — a
  /// growable List of int here cost 8x the segment size.
  final _collected = BytesBuilder(copy: false);
  bool get _collectable =>
      end - start + 1 <= MediaServerProxy.segmentCacheBytes;

  int received = 0;
  bool get arrivedInFull => start + received > end;

  final _queue = Queue<List<int>>();
  Completer<void>? _wake;
  _ClientHandle? _client;
  bool _started = false;
  bool _done = false;
  bool _cancelled = false;
  Object? _error;

  void startFetch() {
    if (_started) return;
    _started = true;
    unawaited(_run());
  }

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
    _opened?.client?.close(force: true);
    _opened?.fullBody?.client.close(force: true);
    _notify();
  }

  void _notify() {
    final wake = _wake;
    _wake = null;
    wake?.complete();
  }

  void _push(List<int> chunk) {
    _queue.add(chunk);
    if (_collectable) _collected.add(chunk);
    _notify();
  }

  /// Next chunk in order, null at segment end. Throws the
  /// diagnosed upstream error once resumes are exhausted.
  Future<List<int>?> next() async {
    while (_queue.isEmpty && !_done && !_cancelled) {
      _wake = Completer<void>();
      await _wake!.future;
    }
    if (_queue.isNotEmpty) return _queue.removeFirst();
    final error = _error;
    if (error != null) throw error;
    return null;
  }

  Future<void> _run() async {
    // Resumes re-resolve the signed link from the WebDAV URL.
    // A Baidu link expiring minutes into a film (Jason
    // 1.1.60: 播放几分钟后播放失败) must cost a segment
    // resume, never the whole stream: four attempts with
    // growing backoff ride out expiry + a throttle wave.
    final attempts = _session._is139 ? 3 : 4;
    var failures = 0;
    Completer<Uint8List?>? inflight;
    try {
      // Cache / in-flight sharing first (1.1.57): a window
      // already downloaded, or downloading for another relay
      // request, never goes upstream twice. Only when this
      // feed has no pre-opened upstream answer.
      if (_opened == null) {
        final cached = _session._cachedSegment(_key);
        if (cached != null) {
          received = cached.length;
          MediaServerProxy._noteActivity(cached.length);
          _push(cached);
          return;
        }
        final shared = _session._segmentInflight[_key];
        if (shared != null) {
          Uint8List? bytes;
          while (!shared.isCompleted) {
            await Future.any([
              shared.future,
              Future<void>.delayed(const Duration(milliseconds: 200)),
            ]);
            if (_cancelled) return;
          }
          bytes = await shared.future;
          if (_cancelled) return;
          if (bytes != null) {
            received = bytes.length;
            _push(bytes);
            return;
          }
          // The other download failed; fetch it ourselves.
        }
      }
      inflight = Completer<Uint8List?>();
      _session._segmentInflight[_key] = inflight;
      if (!_slotHeld) {
        _slotHeld = await _session._acquireSlot(highPriority, () => _cancelled);
        if (!_slotHeld) return;
      }
      while (!_cancelled && start + received <= end) {
        try {
          final opened =
              _opened ?? await _session._openSegment(start + received, end);
          _opened = null;
          final Stream<List<int>> stream;
          if (opened.fullBody != null) {
            // Range ignored mid-file: slice this segment out of
            // the full body instead of failing the relay.
            _client = opened.fullBody!.client;
            stream = _sliced(
              opened.fullBody!.bodyStream,
              start + received,
              end,
            );
          } else {
            _client = opened.client;
            stream = opened.stream!;
          }
          // A throttled/stalled drive must fail with a diagnosis,
          // not hang until the player reports a bare timeout.
          // Head-of-line segment: the writer (and player)
          // waits on this one while later segments queue
          // behind it, so a stall here must resume on a
          // fresh link in seconds, not after the 20s
          // prefetch budget — that gap emptied the buffer
          // and burst-dropped frames on recovery.
          await for (final chunk in stream.timeout(
            highPriority
                ? const Duration(seconds: 6)
                : MediaServerProxy.upstreamStallTimeout,
          )) {
            if (_cancelled) break;
            var data = chunk;
            final remaining = end - (start + received) + 1;
            if (data.length > remaining) data = data.sublist(0, remaining);
            if (data.isEmpty) continue;
            received += data.length;
            _push(data);
            if (start + received > end) break;
          }
          _client?.markDone();
          _client?.close(force: true);
          _client = null;
          if (_cancelled || arrivedInFull) break;
          // Short segment: the drive closed early. At true EOF
          // that is the end of the file; with bytes still owed
          // it must resume, never silently truncate the stream
          // the player was promised by Content-Length.
          final total = _session._total;
          if (total == null || start + received >= total) break;
          failures++;
          if (failures >= attempts) {
            _error = HttpException(
              _session._diagnose(
                '上游分段提前结束（${_session._lastHost}，'
                '已收 $received/${end - start + 1} 字节）· ${_session._shape}',
              ),
            );
            break;
          }
          await Future<void>.delayed(Duration(milliseconds: 400 * failures));
        } on TimeoutException {
          _client?.close(force: true);
          _client = null;
          failures++;
          if (failures >= attempts) {
            _error = HttpException(
              _session._diagnose(
                '上游传输停滞（${_session._lastHost}，'
                '${highPriority ? 6 : MediaServerProxy.upstreamStallTimeout.inSeconds}秒无数据）'
                '· ${_session._shape}',
              ),
            );
            break;
          }
          await Future<void>.delayed(Duration(milliseconds: 400 * failures));
        } catch (error) {
          _client?.close(force: true);
          _client = null;
          if (_cancelled) break;
          // Header strategies already exhausted inside
          // _openSegment; retrying the same refusal only delays
          // the diagnosed failure.
          if (error is HttpException && error.message.contains('非媒体数据')) {
            _error = error;
            break;
          }
          failures++;
          if (failures >= attempts) {
            _error = error;
            break;
          }
          await Future<void>.delayed(Duration(milliseconds: 400 * failures));
        }
      }
    } finally {
      // Publish to the cache / waiting feeds only a complete
      // window; a partial one must never be served as whole.
      Uint8List? complete;
      if (arrivedInFull && _collectable && _collected.length == received) {
        complete = _collected.toBytes();
        _session._storeSegment(_key, complete);
      }
      if (inflight != null) {
        if (identical(_session._segmentInflight[_key], inflight)) {
          _session._segmentInflight.remove(_key);
        }
        if (!inflight.isCompleted) inflight.complete(complete);
      }
      if (_slotHeld) {
        _slotHeld = false;
        _session._releaseSlot();
      }
      _done = true;
      _notify();
    }
  }

  /// [start]..[end] window of a full-body stream.
  Stream<List<int>> _sliced(Stream<List<int>> body, int start, int end) async* {
    var skipped = 0;
    var taken = 0;
    final take = end - start + 1;
    await for (final chunk in body) {
      var data = chunk;
      if (skipped < start) {
        final skip = min(start - skipped, data.length);
        skipped += skip;
        data = data.sublist(skip);
      }
      if (data.isEmpty) continue;
      if (taken + data.length > take) data = data.sublist(0, take - taken);
      if (data.isEmpty) break;
      taken += data.length;
      yield data;
      if (taken >= take) break;
    }
  }
}
