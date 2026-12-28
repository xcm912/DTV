import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Local relay for WebDAV playback (Jason 1.1.46).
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
class MediaServerProxy {
  static Future<HttpServer>? _server;
  static final _sessions = <String, _Session>{};
  static final _random = Random.secure();

  /// Register [upstream] with its [headers] (WebDAV auth/UA) and
  /// return the loopback URL the player should open. The original
  /// file name is kept as the last path segment so format
  /// detection by extension keeps working.
  static Future<Uri> open(Uri upstream, Map<String, String> headers) async {
    final server = await (_server ??= _start());
    _sessions.removeWhere(
      (_, s) => DateTime.now().difference(s.used) > const Duration(hours: 2),
    );
    while (_sessions.length >= 16) {
      _sessions.remove(_sessions.keys.first);
    }
    final token = base64UrlEncode(
      List.generate(24, (_) => _random.nextInt(256)),
    ).replaceAll('=', '');
    _sessions[token] = _Session(upstream, headers);
    final name = upstream.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    return Uri.http('127.0.0.1:${server.port}', '/$token/${name ?? 'media'}');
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
      final session = parts.length == 2 ? _sessions[parts.first] : null;
      if (session == null) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        return;
      }
      session.used = DateTime.now();
      await session.relay(request);
    } catch (_) {
      try {
        if (!response.headers.chunkedTransferEncoding &&
            response.contentLength < 0) {
          response.statusCode = HttpStatus.badGateway;
        }
      } catch (_) {}
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }
}

class _Session {
  _Session(this.upstream, this.headers);
  final Uri upstream;

  /// Headers for the WebDAV host (Authorization / User-Agent).
  final Map<String, String> headers;
  DateTime used = DateTime.now();

  static const _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  Future<void> relay(HttpRequest request) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final headOnly = request.method == 'HEAD';
    // Some drive CDNs reject HEAD; probe with a 1-byte ranged GET
    // and answer with the total length instead.
    final upstreamRange = range ?? (headOnly ? 'bytes=0-0' : null);
    final result = await _fetch(upstreamRange);
    final upstreamResponse = result.response;
    final response = request.response;
    try {
      response.statusCode = upstreamResponse.statusCode;
      for (final name in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.etagHeader,
        HttpHeaders.lastModifiedHeader,
      ]) {
        final value = upstreamResponse.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final total = _totalLength(upstreamResponse);
      if (headOnly) {
        if (total != null) {
          response.statusCode = HttpStatus.ok;
          response.headers.removeAll(HttpHeaders.contentRangeHeader);
          response.contentLength = total;
        } else if (upstreamResponse.contentLength >= 0) {
          response.contentLength = upstreamResponse.contentLength;
        }
        return;
      }
      if (upstreamResponse.contentLength >= 0) {
        response.contentLength = upstreamResponse.contentLength;
      }
      await response.addStream(upstreamResponse);
    } finally {
      result.client.close(force: true);
    }
  }

  int? _totalLength(HttpClientResponse response) {
    final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = contentRange == null
        ? null
        : RegExp(r'/(\d+)\s*$').firstMatch(contentRange);
    if (match != null) return int.tryParse(match.group(1)!);
    return response.contentLength >= 0 ? response.contentLength : null;
  }

  /// GET [upstream] following redirects manually. Authorization is
  /// only sent while the host is still the WebDAV host; cookies
  /// are kept per host across hops.
  Future<({HttpClient client, HttpClientResponse response})> _fetch(
    String? range,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(seconds: 30);
    try {
      var uri = upstream;
      final cookies = <String, List<Cookie>>{};
      for (var hop = 0; hop <= 10; hop++) {
        final request = await client.getUrl(uri);
        request.followRedirects = false;
        final sameHost = uri.host == upstream.host && uri.port == upstream.port;
        headers.forEach((name, value) {
          if (name.toLowerCase() == 'authorization' && !sameHost) return;
          request.headers.set(name, value);
        });
        if (request.headers.value(HttpHeaders.userAgentHeader) == null) {
          request.headers.set(HttpHeaders.userAgentHeader, _desktopUa);
        }
        if (!sameHost) _applyDriveHeaders(request, uri);
        final jar = cookies[uri.host];
        if (jar != null && jar.isNotEmpty) {
          request.cookies.addAll(jar);
        }
        if (range != null) {
          request.headers.set(HttpHeaders.rangeHeader, range);
        }
        final response = await request.close();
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
        return (client: client, response: response);
      }
      throw const HttpException('重定向次数过多');
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  /// Drive CDNs that validate Referer/UA on the signed link. Only
  /// applied on the CDN host itself, never on the WebDAV host.
  static void _applyDriveHeaders(HttpClientRequest request, Uri uri) {
    final host = uri.host.toLowerCase();
    String? referer;
    if (host.endsWith('.123pan.com') ||
        host.endsWith('.123pan.cn') ||
        host.contains('123pan')) {
      referer = 'https://www.123pan.com/';
    } else if (host.endsWith('.115.com') || host.contains('115cdn')) {
      referer = 'https://115.com/';
    } else if (host.endsWith('.189.cn')) {
      referer = 'https://cloud.189.cn/';
    } else if (host.endsWith('.139.com')) {
      referer = 'https://yun.139.com/';
    } else if (host.endsWith('.baidu.com') || host.contains('baidupcs')) {
      referer = 'https://pan.baidu.com/';
      // Baidu PCS links are issued for the netdisk client UA and
      // reject browser UAs on some accounts.
      request.headers.set(HttpHeaders.userAgentHeader, 'pan.baidu.com');
    }
    if (referer != null &&
        request.headers.value(HttpHeaders.refererHeader) == null) {
      request.headers.set(HttpHeaders.refererHeader, referer);
    }
  }
}
