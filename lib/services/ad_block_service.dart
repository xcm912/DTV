import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/settings_provider.dart';
import 'config_service.dart';
import 'hls_ad_filter.dart';
import 'live_playback_service.dart' show mediaHeadersFor;

final adBlockServiceProvider = Provider((ref) => AdBlockService(ref));

typedef _PlaybackHeaders = ({Uri origin, Map<String, String> headers});
typedef _CachedPlaylist = ({
  DateTime expires,
  Uri uri,
  List<int> bytes,
  Map<String, List<String>> headers,
});

class AdBlockService {
  AdBlockService(this._ref);

  final Ref _ref;
  HttpServer? _server;
  Future<void>? _binding;
  final _sessions = <String, _PlaybackHeaders>{};
  final _playlists = <String, _CachedPlaylist>{};
  final _playlistInflight =
      <String, Future<(Response<ResponseBody>, List<int>?)>>{};
  bool? _adBlockEnabledCache;
  DateTime? _adBlockEnabledAt;
  int _playlistBytes = 0;
  final _random = Random.secure();
  late final _signer = Hmac(
    sha256,
    List.generate(32, (_) => _random.nextInt(256)),
  );
  // Remote HLS keeps the tight timeouts; a loopback playlist comes from a
  // local spider proxy that may download-then-serve, so it gets far more
  // room. Segments from a loopback playlist bypass this proxy entirely
  // (see _mediaUrl), which breaks the double-proxy timeout chain that
  // froze playback after a few minutes on slow networks.
  static const remoteConnectTimeout = Duration(seconds: 7);
  static const remoteReceiveTimeout = Duration(seconds: 12);
  static const localConnectTimeout = Duration(seconds: 15);
  static const localReceiveTimeout = Duration(seconds: 60);
  static const remotePlaylistDeadline = Duration(seconds: 18);
  static const localPlaylistDeadline = Duration(seconds: 75);

  @visibleForTesting
  static bool isLoopbackUri(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'localhost' ||
        host == '::1' ||
        host.startsWith('127.');
  }

  @visibleForTesting
  static Duration receiveTimeoutFor(Uri uri) =>
      isLoopbackUri(uri) ? localReceiveTimeout : remoteReceiveTimeout;

  @visibleForTesting
  static Duration connectTimeoutFor(Uri uri) =>
      isLoopbackUri(uri) ? localConnectTimeout : remoteConnectTimeout;

  @visibleForTesting
  static Duration playlistDeadlineFor(Uri uri) =>
      isLoopbackUri(uri) ? localPlaylistDeadline : remotePlaylistDeadline;

  static Dio _client(Duration connect, Duration receive) => Dio(
    BaseOptions(
      connectTimeout: connect,
      receiveTimeout: receive,
      validateStatus: (status) => true,
      headers: {
        'user-agent':
            'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36',
      },
    ),
  );

  // Dio only takes connectTimeout at client level, hence two clients.
  final Dio _dio = _client(remoteConnectTimeout, remoteReceiveTimeout);
  final Dio _localDio = _client(localConnectTimeout, localReceiveTimeout);

  Dio _clientFor(Uri uri) => isLoopbackUri(uri) ? _localDio : _dio;

  Future<void> init() {
    if (_server != null) return Future.value();
    return _binding ??= _bind().whenComplete(() => _binding = null);
  }

  Future<void> _bind() async {
    try {
      final server = _server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      // No idle-connection reaping timer: the proxy lives for the
      // whole app session and connections are player-owned.
      server.idleTimeout = null;
      server.listen(
        _handle,
        onError: (Object error) {
          debugPrint('HLS proxy listener: ${error.runtimeType}');
        },
      );
    } catch (error) {
      debugPrint('HLS proxy bind: ${error.runtimeType}');
    }
  }

  String getProxyUrl(
    String originalUrl, {
    String? referer,
    Map<String, String> headers = const {},
  }) {
    final origin = _httpUri(originalUrl);
    if (_server == null || origin == null) return originalUrl;
    final forwarded = <String, String>{
      for (final entry in headers.entries)
        if (_headerName.hasMatch(entry.key) &&
            !_hopHeaders.contains(entry.key.toLowerCase()) &&
            !entry.value.contains(RegExp(r'[\r\n]')))
          entry.key.toLowerCase(): entry.value,
    };
    if (referer != null &&
        referer.isNotEmpty &&
        !referer.contains(RegExp(r'[\r\n]'))) {
      forwarded.putIfAbsent('referer', () => referer);
    }
    if (forwarded.isEmpty) return _proxyUrl(originalUrl);
    // Reopening the same source must keep its signed child URLs and cache.
    for (final entry in _sessions.entries.toList()) {
      if (entry.value.origin == origin &&
          mapEquals(entry.value.headers, forwarded)) {
        _sessions.remove(entry.key);
        _sessions[entry.key] = entry.value;
        return _proxyUrl(originalUrl, session: entry.key);
      }
    }
    // Keep source credentials in memory and sign the URLs issued to the player.
    final session = base64Url.encode(
      List.generate(18, (_) => _random.nextInt(256)),
    );
    if (_sessions.length >= 64) _sessions.remove(_sessions.keys.first);
    _sessions[session] = (origin: origin, headers: forwarded);
    return _proxyUrl(originalUrl, session: session);
  }

  static final _headerName = RegExp(r'^[a-zA-Z0-9_-]+$');
  static const _hopHeaders = {
    'host',
    'connection',
    'content-length',
    'transfer-encoding',
    'upgrade',
    'keep-alive',
    'proxy-authorization',
    'range',
    'if-range',
  };
  static const _responseHeaders = {
    'content-type',
    'content-range',
    'accept-ranges',
    'cache-control',
    'etag',
    'last-modified',
    'retry-after',
  };
  static const _playlistPath = '/proxy/index.m3u8';
  static const _mediaPath = '/proxy/media.';
  static const _mediaExtensions = {
    'ts',
    'm2ts',
    'm4s',
    'mp4',
    'm4a',
    'aac',
    'mp3',
    'ac3',
    'ec3',
    'vtt',
    'webvtt',
    'jpg',
    'jpeg',
    'png',
    'key',
    'bin',
  };

  static Uri? _httpUri(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
            const {'http', 'https'}.contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  String _sign(String session, String path, String target, bool keepTimeline) =>
      _signer
          .convert(utf8.encode('$session\n$path\n$keepTimeline\n$target'))
          .toString();

  String _proxyUrl(
    String target, {
    String? referer,
    String? session,
    String? mediaExtension,
    bool keepTimeline = false,
  }) {
    final port = _server?.port;
    if (port == null || target.contains(r'{$') || _httpUri(target) == null) {
      return target;
    }
    final path = mediaExtension == null
        ? _playlistPath
        : '$_mediaPath$mediaExtension';
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: path,
      queryParameters: {
        'url': base64Url.encode(utf8.encode(target)),
        if (referer != null && referer.isNotEmpty)
          'referer': base64Url.encode(utf8.encode(referer)),
        if (keepTimeline) 'timeline': '1',
        if (session != null) ...{
          'session': session,
          'signature': _sign(session, path, target, keepTimeline),
        },
      },
    ).toString();
  }

  Future<void> _handle(HttpRequest request) async {
    final downstream = request.response;
    final path = request.uri.path;
    final media = path.startsWith(_mediaPath);
    final head = request.method == 'HEAD';
    if (!media && path != _playlistPath && path != '/proxy') {
      downstream.statusCode = HttpStatus.notFound;
      await downstream.close();
      return;
    }
    if (!head && request.method != 'GET') {
      downstream.statusCode = HttpStatus.methodNotAllowed;
      await downstream.close();
      return;
    }

    final token = CancelToken();
    unawaited(
      downstream.done.then<void>(
        (_) {
          if (!token.isCancelled) token.cancel('Player connection closed');
        },
        onError: (Object _, StackTrace _) {
          if (!token.isCancelled) token.cancel('Player connection closed');
        },
      ),
    );
    Timer? deadline;
    try {
      final parameters = request.uri.queryParameters;
      final target = utf8.decode(base64Url.decode(parameters['url'] ?? ''));
      final uri = _httpUri(target);
      if (uri == null) throw const FormatException('Invalid HLS URL');
      if (!media) deadline = Timer(playlistDeadlineFor(uri), token.cancel);
      final keepTimeline = parameters['timeline'] == '1';
      final sessionId = parameters['session'];
      final session = _sessions[sessionId];
      if ((media || sessionId != null) &&
          (session == null ||
              parameters['signature'] !=
                  _sign(sessionId!, path, target, keepTimeline))) {
        downstream.statusCode = HttpStatus.forbidden;
        return;
      }
      if (session != null) {
        _sessions.remove(sessionId);
        _sessions[sessionId!] = session;
      }
      final encodedReferer = parameters['referer'];
      final referer = session == null && encodedReferer != null
          ? utf8.decode(base64Url.decode(encodedReferer))
          : null;
      final (upstream, playlistBytes) = await _fetchWithRetry(
        () => _fetch(
          uri,
          origin: session?.origin ?? uri,
          headers: {
            ...?session?.headers,
            if (referer != null) 'referer': referer,
          },
          range: media ? request.headers.value(HttpHeaders.rangeHeader) : null,
          ifRange: media ? request.headers.value('if-range') : null,
          head: media && head,
          token: token,
        ),
        readPlaylist: !media,
        token: token,
        cacheKey: media ? null : jsonEncode([target, sessionId, referer]),
      );
      downstream.statusCode = upstream.statusCode ?? HttpStatus.badGateway;
      for (final name in _responseHeaders) {
        for (final value in upstream.headers[name] ?? const <String>[]) {
          downstream.headers.add(name, value);
        }
      }
      if (session == null) {
        downstream.headers.set('Access-Control-Allow-Origin', '*');
      }
      final body = upstream.data?.stream;
      if (body == null) return;
      if (media) {
        final length = int.tryParse(
          upstream.headers.value('content-length') ?? '',
        );
        if (length != null &&
            upstream.headers.value('content-encoding') == null) {
          downstream.contentLength = length;
        }
        if (head) {
          await body.listen(null).cancel();
        } else {
          await downstream.addStream(body);
        }
        return;
      }
      final data = playlistBytes!;
      final content = utf8.decode(data, allowMalformed: true);
      if (downstream.statusCode < 200 ||
          downstream.statusCode >= 300 ||
          !content.trimLeft().startsWith('#EXTM3U')) {
        downstream.contentLength = data.length;
        if (!head) downstream.add(data);
        return;
      }
      final baseUri = upstream.requestOptions.uri;
      // Prefetch the variant playlist(s) while the player is
      // still parsing the master: master->variant was two
      // serial round trips before first segment. Filtering
      // still happens on serve from the raw cached bytes, so
      // ad removal is unchanged.
      if (content.contains('#EXT-X-STREAM-INF')) {
        unawaited(
          _prefetchVariants(
            content,
            baseUri,
            sessionId: sessionId,
            session: session,
            referer: referer,
          ),
        );
      }
      final playlist = await _rewrite(
        content,
        baseUri,
        uri,
        keepTimeline: keepTimeline,
        referer: referer,
        session: sessionId,
      );
      downstream.headers.contentType = ContentType(
        'application',
        'vnd.apple.mpegurl',
        charset: 'utf-8',
      );
      downstream.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final output = utf8.encode(playlist);
      downstream.contentLength = output.length;
      if (!head) downstream.add(output);
    } on FormatException catch (error) {
      debugPrint('HLS proxy format: ${error.message}');
      downstream.statusCode = HttpStatus.badRequest;
    } catch (error) {
      debugPrint('HLS proxy fetch: ${error.runtimeType}');
      try {
        downstream.statusCode = HttpStatus.badGateway;
      } catch (_) {
        // A partial resource response has already sent its status.
      }
    } finally {
      deadline?.cancel();
      try {
        await downstream.close();
      } catch (_) {}
    }
  }

  Future<void> _prefetchVariants(
    String master,
    Uri baseUri, {
    required String? sessionId,
    required _PlaybackHeaders? session,
    required String? referer,
  }) async {
    try {
      final variants = <(int, String)>[];
      var bandwidth = 0;
      for (final raw in master.split('\n')) {
        final line = raw.trim();
        if (line.startsWith('#EXT-X-STREAM-INF')) {
          bandwidth =
              int.tryParse(
                RegExp(r'BANDWIDTH=(\d+)').firstMatch(line)?.group(1) ?? '',
              ) ??
              0;
        } else if (line.isNotEmpty && !line.startsWith('#')) {
          variants.add((bandwidth, resolveHlsUrl(baseUri, line)));
          bandwidth = 0;
        }
      }
      if (variants.isEmpty) return;
      final targets = <String>{
        variants.first.$2,
        (variants.toList()..sort((a, b) => b.$1.compareTo(a.$1))).first.$2,
      };
      for (final target in targets) {
        final uri = _httpUri(target);
        if (uri == null) continue;
        final token = CancelToken();
        final deadline = Timer(playlistDeadlineFor(uri), token.cancel);
        try {
          await _fetchWithRetry(
            () => _fetch(
              uri,
              origin: session?.origin ?? uri,
              headers: {
                ...?session?.headers,
                if (referer != null) 'referer': referer,
              },
              range: null,
              ifRange: null,
              head: false,
              token: token,
            ),
            readPlaylist: true,
            token: token,
            cacheKey: jsonEncode([target, sessionId, referer]),
          );
        } catch (_) {
          // Prefetch is best-effort; the player's own request
          // retries through the normal path.
        } finally {
          deadline.cancel();
        }
      }
    } catch (_) {}
  }

  Future<(Response<ResponseBody>, List<int>?)> _fetchWithRetry(
    Future<Response<ResponseBody>> Function() request, {
    required bool readPlaylist,
    required CancelToken token,
    String? cacheKey,
  }) async {
    // In-flight dedupe: the variant prefetch and the player's
    // own request for the same playlist share one upstream
    // fetch instead of racing two.
    if (readPlaylist && cacheKey != null) {
      final pending = _playlistInflight[cacheKey];
      if (pending != null) {
        try {
          return await pending;
        } catch (_) {
          // Prefetch failed/cancelled: fall through to our own.
        }
      }
      final future = _fetchWithRetryOnce(
        request,
        readPlaylist: readPlaylist,
        token: token,
        cacheKey: cacheKey,
      );
      _playlistInflight[cacheKey] = future;
      try {
        return await future;
      } finally {
        if (identical(_playlistInflight[cacheKey], future)) {
          _playlistInflight.remove(cacheKey);
        }
      }
    }
    return _fetchWithRetryOnce(
      request,
      readPlaylist: readPlaylist,
      token: token,
      cacheKey: cacheKey,
    );
  }

  Future<(Response<ResponseBody>, List<int>?)> _fetchWithRetryOnce(
    Future<Response<ResponseBody>> Function() request, {
    required bool readPlaylist,
    required CancelToken token,
    String? cacheKey,
  }) async {
    final cached = _playlists[cacheKey];
    if (cached != null) {
      if (cached.expires.isAfter(DateTime.now())) {
        _playlists.remove(cacheKey);
        _playlists[cacheKey!] = cached;
        return (
          Response<ResponseBody>(
            requestOptions: RequestOptions(path: cached.uri.toString()),
            statusCode: HttpStatus.ok,
            headers: Headers.fromMap(cached.headers),
            data: ResponseBody.fromBytes(cached.bytes, HttpStatus.ok),
          ),
          cached.bytes,
        );
      }
      _playlists.remove(cacheKey);
      _playlistBytes -= cached.bytes.length;
    }
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await request();
        final stream = response.data?.stream;
        if (attempt == 0 &&
            !token.isCancelled &&
            const {408, 500, 502, 503, 504}.contains(response.statusCode)) {
          await stream?.listen(null).cancel();
          continue;
        }
        if (!readPlaylist || stream == null) return (response, null);

        final bytes = BytesBuilder(copy: false);
        await for (final chunk in stream) {
          bytes.add(chunk);
          if (bytes.length > 4 * 1024 * 1024) {
            throw const FormatException('HLS playlist is too large');
          }
        }
        final data = bytes.takeBytes();
        // Only completed VOD playlists are stable. Never cache live updates,
        // errors, keys, or segments, and reapply the current filtering rules.
        if (cacheKey != null && response.statusCode == HttpStatus.ok) {
          final text = utf8.decode(data, allowMalformed: true);
          if (text.trimLeft().startsWith('#EXTM3U') &&
              text.split('\n').any((line) => line.trim() == '#EXT-X-ENDLIST')) {
            final previous = _playlists.remove(cacheKey);
            if (previous != null) _playlistBytes -= previous.bytes.length;
            while (_playlists.isNotEmpty &&
                (_playlists.length >= 32 ||
                    _playlistBytes + data.length > 8 * 1024 * 1024)) {
              _playlistBytes -= _playlists
                  .remove(_playlists.keys.first)!
                  .bytes
                  .length;
            }
            _playlists[cacheKey] = (
              // Signed segment URLs inside a cached playlist can
            // expire well under two minutes on collection CDNs;
            // a stale cache then fails every segment. 30s
            // still absorbs reopen bursts.
            expires: DateTime.now().add(const Duration(seconds: 30)),
              uri: response.requestOptions.uri,
              bytes: data,
              headers: response.headers.map,
            );
            _playlistBytes += data.length;
          }
        }
        return (response, data);
      } catch (error) {
        if (attempt != 0 || token.isCancelled || !_canRetry(error)) rethrow;
      }
    }
  }

  bool _canRetry(Object error) => switch (error) {
    SocketException() || HttpException() || TimeoutException() => true,
    DioException(
      type: DioExceptionType.connectionError ||
          DioExceptionType.connectionTimeout ||
          DioExceptionType.receiveTimeout,
    ) =>
      true,
    DioException(type: DioExceptionType.unknown, error: final cause?) =>
      cause is SocketException || cause is HttpException,
    _ => false,
  };

  Future<Response<ResponseBody>> _fetch(
    Uri initial, {
    required Uri origin,
    required Map<String, String> headers,
    required String? range,
    required String? ifRange,
    required bool head,
    required CancelToken token,
  }) async {
    var uri = initial;
    for (var redirect = 0; redirect <= 5; redirect++) {
      final response = await _clientFor(uri).requestUri<ResponseBody>(
        uri,
        cancelToken: token,
        options: Options(
          method: head ? 'HEAD' : 'GET',
          responseType: ResponseType.stream,
          followRedirects: false,
          receiveTimeout: receiveTimeoutFor(uri),
          headers: {
            ...mediaHeadersFor(origin, uri, headers),
            if (range != null) 'range': range,
            if (range != null && ifRange != null) 'if-range': ifRange,
          },
        ),
      );
      final location = response.headers.value('location');
      if (location == null ||
          !const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      await response.data?.stream.listen(null).cancel();
      final next = _httpUri(uri.resolve(location).toString());
      if (next == null) throw const FormatException('Invalid HLS redirect');
      uri = next;
    }
    throw const FormatException('Too many HLS redirects');
  }

  String _mediaUrl(String url, String? session, String fallbackExtension) {
    if (session == null) return url;
    // Loopback media (segments/keys/maps served by a local spider proxy)
    // goes straight to that proxy: only playlists pass through here for
    // ad filtering. Relaying segments added a second proxy hop whose
    // 12s receive timeout cancelled slow segment downloads and retried
    // them, starving playback. Remote media keeps the relay so session
    // headers still reach the CDN.
    final uri = Uri.tryParse(url);
    if (uri != null && isLoopbackUri(uri)) return url;
    final path = Uri.tryParse(url)?.path.toLowerCase();
    final suffix = path?.split('.').last;
    final extension = _mediaExtensions.contains(suffix)
        ? suffix!
        : fallbackExtension;
    return _proxyUrl(url, session: session, mediaExtension: extension);
  }

  Future<String> _rewrite(
    String content,
    Uri baseUri,
    Uri originalUri, {
    required bool keepTimeline,
    required String? referer,
    required String? session,
  }) async {
    final lines = content.split('\n').map((line) => line.trim());
    final master =
        content.contains('#EXT-X-STREAM-INF') ||
        content.contains('#EXT-X-I-FRAME-STREAM-INF');
    if (master) {
      final preserve =
          keepTimeline ||
          lines.any(
            (line) =>
                line.startsWith('#EXT-X-MEDIA:') &&
                RegExp(r'[:,]TYPE=AUDIO(?:,|$)').hasMatch(line) &&
                line.contains('URI="'),
          );
      String wrap(String url) => _proxyUrl(
        url,
        referer: referer,
        session: session,
        keepTimeline: preserve,
      );
      return [
        for (final line in lines)
          if (line.isNotEmpty)
            if (line.startsWith('#EXT-X-MEDIA:') ||
                line.startsWith('#EXT-X-I-FRAME-STREAM-INF:'))
              rewriteHlsUris(line, baseUri, wrap: wrap)
            else if (line.startsWith('#EXT-X-SESSION-KEY:'))
              rewriteHlsUris(
                line,
                baseUri,
                wrap: (url) => _mediaUrl(url, session, 'key'),
              )
            else if (line.startsWith('#'))
              rewriteHlsUris(line, baseUri)
            else
              wrap(resolveHlsUrl(baseUri, line)),
      ].join('\n');
    }
    // 5s memory cache: every media playlist used to await a
    // prefs read before filtering could start.
    final now = DateTime.now();
    if (_adBlockEnabledCache == null ||
        _adBlockEnabledAt == null ||
        now.difference(_adBlockEnabledAt!) > const Duration(seconds: 5)) {
      _adBlockEnabledCache = await _ref
          .read(configServiceProvider)
          .getAdBlockEnabled();
      _adBlockEnabledAt = now;
    }
    final enabled = !keepTimeline && (_adBlockEnabledCache ?? true);
    // No ENDLIST and no VOD playlist type: sliding-window live.
    // filterHlsAds restricts itself to explicit markers/rules there.
    final live =
        !content.split('\n').any((line) => line.trim() == '#EXT-X-ENDLIST') &&
        !content.contains('#EXT-X-PLAYLIST-TYPE:VOD');
    final playlist = content.contains('#EXTINF') && enabled
        ? filterHlsAds(
            content,
            baseUri,
            originalUri: originalUri,
            live: live,
            adKeywords: _ref.read(adBlockKeywordsProvider),
            whitelist: _ref.read(adBlockWhitelistProvider),
            sourceRules: await _ref.read(hlsAdRulesProvider.future),
          )
        : content;
    final segmentExtension = playlist.contains('#EXT-X-MAP:') ? 'mp4' : 'ts';
    String mediaUrl(String url) => _mediaUrl(url, session, segmentExtension);
    return [
      for (final line in playlist.split('\n').map((line) => line.trim()))
        if (line.startsWith('#EXT-X-RENDITION-REPORT:'))
          rewriteHlsUris(
            line,
            baseUri,
            wrap: (url) => _proxyUrl(
              url,
              referer: referer,
              session: session,
              keepTimeline: keepTimeline,
            ),
          )
        else if (line.startsWith('#EXT-X-KEY:'))
          rewriteHlsUris(
            line,
            baseUri,
            wrap: (url) => _mediaUrl(url, session, 'key'),
          )
        else if (line.startsWith('#'))
          rewriteHlsUris(line, baseUri, wrap: mediaUrl)
        else if (line.isNotEmpty)
          mediaUrl(resolveHlsUrl(baseUri, line)),
    ].join('\n');
  }

  Future<void> dispose() async {
    await _binding;
    await _server?.close(force: true);
    _server = null;
    _sessions.clear();
    _playlists.clear();
    _playlistBytes = 0;
  }
}
