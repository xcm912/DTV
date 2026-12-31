import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Lightweight pass-through relay for Bili音乐 audio.
///
/// Why a relay at all (root cause, verified 2026-12-31 against
/// the real CDN): Bilibili's audio CDN answers a request
/// WITHOUT a Range header with HTTP 567 + an HTML error page,
/// and 403 without Referer. ExoPlayer's first request for a
/// progressive file carries no Range (position 0, open-ended),
/// and mpv's probe may not either — so direct playback got an
/// HTML page instead of audio: 点击无反应 / 出声就卡 (Jason
/// 1.1.77, phone + iPad). The speed probe always sent Range,
/// which masked this in verification. Upstream bili-music
/// plays through media_kit/ffmpeg, which sends Range, so it
/// never hit this.
///
/// This relay therefore ALWAYS sends a Range upstream (the
/// player's own, or `bytes=0-`), forwards the Referer/Cookie
/// headers, validates the upstream answer is really audio
/// (status + content-type) so a dead line fails fast instead
/// of feeding HTML to the decoder, and streams bytes straight
/// back. Separate from MediaServerProxy so Bili changes cannot
/// regress WebDAV/a139 playback.
class BiliAudioRelay {
  BiliAudioRelay._();

  static Future<HttpServer>? _server;
  static final _sessions =
      <String, ({Uri upstream, Map<String, String> headers})>{};
  static final _random = Random.secure();
  static HttpClient? _client;

  static HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 6
    ..autoUncompress = false;

  static Future<Uri> open(Uri upstream, Map<String, String> headers) async {
    final server = await (_server ??= _start());
    if (_sessions.length > 32) _sessions.remove(_sessions.keys.first);
    final token = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _sessions[token] = (upstream: upstream, headers: headers);
    final name = upstream.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return Uri.http(
      '127.0.0.1:${server.port}',
      '/$token/${name ?? 'audio.m4s'}',
    );
  }

  static Future<HttpServer> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(_serve(request)));
    return server;
  }

  static Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    StreamSubscription<List<int>>? subscription;
    try {
      final parts = request.uri.pathSegments;
      final session = parts.isEmpty ? null : _sessions[parts.first];
      if (session == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      // First byte can take >20s on a bad CDN connection
      // (verified 2026-12-31: 24.7s, then 1.8MB/s); a fresh
      // connection is usually fast, so retry once at 6s
      // instead of leaving the player silent.
      HttpClientResponse? upstream;
      for (var attempt = 0; attempt < 2 && upstream == null; attempt++) {
        final upstreamRequest = await _http.getUrl(session.upstream);
        session.headers.forEach(upstreamRequest.headers.set);
        // The CDN 567s a Range-less request (see class doc):
        // never forward one.
        upstreamRequest.headers.set(
          'Range',
          request.headers.value('range') ?? 'bytes=0-',
        );
        try {
          upstream = await upstreamRequest.close().timeout(
            const Duration(seconds: 6),
          );
        } on TimeoutException {
          upstreamRequest.abort();
          if (attempt == 1) rethrow;
        }
      }
      final upstreamResponse = upstream!;
      final contentType = upstreamResponse.headers.contentType?.mimeType ?? '';
      if (upstreamResponse.statusCode >= 400 || contentType.startsWith('text/')) {
        // Dead/expired line: fail fast with 502 so the player
        // falls through to the next line instead of choking
        // on an HTML error page.
        await upstreamResponse.drain<void>().catchError((_) {});
        response.statusCode = HttpStatus.badGateway;
        await response.close();
        return;
      }
      response.statusCode = upstreamResponse.statusCode;
      response.bufferOutput = false;
      response.persistentConnection = true;
      final length = upstreamResponse.headers.contentLength;
      if (length >= 0) response.contentLength = length;
      response.headers.set('accept-ranges', 'bytes');
      for (final name in const ['content-type', 'content-range']) {
        final value = upstreamResponse.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      if (request.method == 'HEAD') {
        await upstreamResponse.drain<void>();
        await response.close();
        return;
      }
      final done = Completer<void>();
      subscription = upstreamResponse.listen(
        response.add,
        onError: (Object _) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );
      // Player hung up (seek/switch/close): stop pulling the
      // CDN immediately instead of draining the whole file
      // into a dead socket, which starved the next track.
      unawaited(
        response.done.catchError((_) => response).then((_) {
          unawaited(subscription?.cancel());
          if (!done.isCompleted) done.complete();
        }),
      );
      await done.future;
      await response.close().catchError((_) => response);
    } catch (_) {
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {
        // Client already gone.
      }
    } finally {
      await subscription?.cancel();
    }
  }
}
