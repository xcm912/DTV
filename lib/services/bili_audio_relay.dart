import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Lightweight pass-through relay for Bili音乐 audio.
///
/// The WebDAV media relay segments downloads for 4K video; for a
/// ~200kbps audio stream that machinery (probe + segment windows
/// + slot budget) only adds start latency and jitter (Jason
/// 1.1.77: 起播慢/卡顿). This relay does one thing: forward the
/// player's Range request upstream with the Referer headers the
/// Bilibili CDN requires (403 without, verified 2026-12-31) and
/// stream bytes straight back, keep-alive connection reused.
/// It is deliberately separate from MediaServerProxy so Bili
/// changes cannot regress WebDAV/a139 playback.
class BiliAudioRelay {
  BiliAudioRelay._();

  static Future<HttpServer>? _server;
  static final _sessions =
      <String, ({Uri upstream, Map<String, String> headers})>{};
  static final _random = Random.secure();
  static HttpClient? _client;

  static HttpClient get _http => _client ??= HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 60)
    ..maxConnectionsPerHost = 4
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
    try {
      final parts = request.uri.pathSegments;
      final session = parts.isEmpty ? null : _sessions[parts.first];
      if (session == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final upstreamRequest = await _http.getUrl(session.upstream);
      session.headers.forEach(upstreamRequest.headers.set);
      final range = request.headers.value('range');
      if (range != null) upstreamRequest.headers.set('Range', range);
      final upstream = await upstreamRequest.close();
      response.statusCode = upstream.statusCode;
      response.bufferOutput = false;
      for (final name in const [
        'content-type',
        'content-length',
        'content-range',
        'accept-ranges',
      ]) {
        final value = upstream.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      if (request.method == 'HEAD') {
        await upstream.drain<void>();
        await response.close();
        return;
      }
      await response.addStream(upstream);
      await response.close();
    } catch (_) {
      try {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
      } catch (_) {
        // Client already gone.
      }
    }
  }
}
