import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'hiker_rule_import.dart';

typedef _Response = ({
  Uint8List bytes, ContentType? contentType, int status, int total,
  String? contentRange, Map<String, String> headers, Uri uri,
});

class HikerHttp {
  static Uri? url(Object? value, [Uri? base]) {
    if (value is! String || value.isEmpty || value.length > 8192) return null;
    final parsed = Uri.tryParse(value);
    if (parsed == null) return null;
    final uri = base?.resolveUri(parsed) ?? parsed;
    if (!{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  static bool _publicAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 16) {
      return b[0] & 0xe0 == 0x20 &&
          !(b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) &&
          !(b[0] == 0x20 && b[1] == 0x02);
    }
    return b[0] != 0 &&
        b[0] != 10 &&
        b[0] != 127 &&
        b[0] < 224 &&
        !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
        !(b[0] == 169 && b[1] == 254) &&
        !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
        !(b[0] == 192 && (b[1] == 168 || (b[1] == 0 && b[2] <= 2))) &&
        !(b[0] == 198 &&
            (b[1] == 18 || b[1] == 19 || (b[1] == 51 && b[2] == 100))) &&
        !(b[0] == 203 && b[1] == 0 && b[2] == 113);
  }

  static final _headerName = RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$");
  static final _invalidValue = RegExp(r'[\x00-\x1F\x7F]');
  static const _transportHeaders = {
    'connection',
    'content-length',
    'host',
    'proxy-authorization',
    'proxy-connection',
    'transfer-encoding',
    'upgrade',
  };

  static Map<String, String> headers(Object? raw) {
    if (raw is! Map) return {};
    return {
      for (final entry in raw.entries.take(24))
        if (entry.key is String &&
            entry.value is String &&
            _headerName.hasMatch(entry.key as String) &&
            !_transportHeaders.contains((entry.key as String).toLowerCase()) &&
            (entry.value as String).length <= 4096 &&
            !_invalidValue.hasMatch(entry.value as String))
          (entry.key as String).toLowerCase(): entry.value as String,
    };
  }

  static Future<String> read(
    Uri uri, {
    String method = 'GET',
    Map<String, String> headers = const {},
    String? body,
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = HikerRuleImport.maxBytes,
    Uri? localOrigin,
    bool Function(Uri)? allowUri,
  }) async {
    final response = await _load(
      uri,
      method,
      headers,
      body,
      timeout,
      maxBytes,
      localOrigin,
      allowUri: allowUri,
    );
    final contentType = response.contentType;
    final charset = contentType?.charset?.toLowerCase();
    final binary = contentType?.mimeType == 'application/octet-stream' && charset == null;
    if (charset == 'iso-8859-1' || charset == 'latin1' || (binary && method == 'POST')) {
      return latin1.decode(response.bytes);
    }
    try {
      return utf8.decode(response.bytes);
    } on FormatException {
      // Binary endpoints may pass raw bytes to the mini-program's decoder.
      return binary
          ? latin1.decode(response.bytes)
          : utf8.decode(response.bytes, allowMalformed: true);
    }
  }

  static Future<Map<String, dynamic>> request(
    Uri uri, {
    required bool Function(Uri) allowUri,
    String method = 'GET',
    Map<String, String> headers = const {},
    List<int>? body,
    String responseType = '',
    Duration timeout = const Duration(seconds: 9),
    bool followRedirects = true,
  }) async {
    final response = await _load(uri, method, headers, null,
        timeout, 2 * 1024 * 1024, null, requestBytes: body,
        allowUri: allowUri, acceptErrors: true, followRedirects: followRedirects);
    return pluginResponse(response.bytes, responseType: responseType,
        status: response.status, headers: response.headers, uri: response.uri);
  }

  static Map<String, dynamic> pluginResponse(List<int> bytes, {
    required String responseType,
    required int status,
    required Map<String, String> headers,
    required Uri uri,
  }) {
    final text = responseType == 'base64' ? null : utf8.decode(bytes, allowMalformed: true);
    Object? body = text;
    if (responseType == 'base64') {
      body = base64Encode(bytes);
    } else if (responseType == 'json') {
      try {
        body = text!.trim().isEmpty ? null : jsonDecode(text);
      } on FormatException {
        // Keep the real HTTP status available to the plugin for error pages.
        if (status >= 200 && status < 300) {
          throw const FormatException('插件接口返回的内容不是有效 JSON');
        }
        body = null;
      }
    }
    return {
      'status': status,
      'statusCode': status,
      'body': body,
      if (responseType == '') 'bodyBase64': base64Encode(bytes),
      if (responseType == 'base64') 'bodyBase64': body,
      'headers': headers,
      'url': uri.toString(),
      'finalUrl': uri.toString(),
    };
  }

  static Future<Uint8List> readBytes(
    Uri uri, {
    String method = 'GET',
    Map<String, String> headers = const {},
    String? body,
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = HikerRuleImport.maxBytes,
    Uri? localOrigin,
    bool Function(Uri)? allowUri,
  }) async => (await _load(uri, method, headers, body, timeout, maxBytes,
    localOrigin, allowUri: allowUri)).bytes;

  static Future<({Uint8List bytes, int total})> readRange(Uri uri, int start, int end,
      {Map<String, String> requestHeaders = const {}, bool Function(Uri)? allowUri}) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final response = await _load(uri, 'GET', {...requestHeaders, 'range': 'bytes=$start-$end'},
          null, const Duration(seconds: 20), end - start + 1, null,
          allowUri: allowUri);
        if (response.status != 206) throw const FormatException('媒体服务器不支持分段读取');
        final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(response.contentRange ?? '');
        if (range == null || int.parse(range[1]!) != start ||
            int.parse(range[2]!) != (end < response.total ? end : response.total - 1)) {
          throw const FormatException('媒体服务器返回的分段范围无效');
        }
        if (response.bytes.length != int.parse(range[2]!) - start + 1) {
          throw HttpException('媒体分段读取不完整');
        }
        return (bytes: response.bytes, total: response.total);
      } catch (error) {
        final transient = error is SocketException || error is TlsException ||
          error is TimeoutException || error is HttpException &&
          (!error.message.startsWith('HTTP ') || RegExp(r'^HTTP (408|429|5\d\d)$').hasMatch(error.message));
        if (!transient || attempt >= 2) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      }
    }
  }

  static Future<_Response> _load(
    Uri uri,
    String method,
    Map<String, String> headers,
    String? body,
    Duration timeout,
    int maxBytes,
    Uri? localOrigin, {
    bool Function(Uri)? allowUri,
    bool acceptErrors = false,
    List<int>? requestBytes,
    bool followRedirects = true,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (target, _, _) async {
      final addresses = await InternetAddress.lookup(
        target.host,
      ).timeout(timeout);
      final allowed = addresses.where((address) => _publicAddress(address) ||
          localOrigin != null && target.origin == localOrigin.origin).toList();
      if (allowed.isEmpty) throw const FormatException('规则地址须为公网 HTTP(S) 地址');
      return _connect(target, allowed, timeout);
    };
    try {
      return await _read(
        client,
        uri,
        method,
        headers,
        requestBytes ?? (body == null ? null : utf8.encode(body)),
        maxBytes,
        allowUri: allowUri,
        acceptErrors: acceptErrors,
        followRedirects: followRedirects,
      ).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  static ConnectionTask<Socket> _connect(
    Uri target,
    List<InternetAddress> addresses,
    Duration timeout,
  ) {
    // Try the other address family early when only one network route works.
    final alternate = addresses.indexWhere(
      (ip) => ip.type != addresses.first.type,
    );
    if (alternate > 1) addresses.insert(1, addresses.removeAt(alternate));

    ConnectionTask<Socket>? pending;
    Socket? socket;
    var cancelled = false;

    Future<Socket> open(InternetAddress address, Duration limit) async {
      final clock = Stopwatch()..start();
      final task = await Socket.startConnect(address, target.port);
      pending = task;
      if (cancelled) task.cancel();
      var expired = false;
      socket = await task.socket
          .then((connected) {
            if (cancelled || expired) {
              connected.destroy();
              throw const SocketException('连接已关闭');
            }
            return connected;
          })
          .timeout(
            limit - clock.elapsed,
            onTimeout: () {
              expired = true;
              task.cancel();
              throw TimeoutException('连接超时', limit);
            },
          );
      if (target.scheme == 'https') {
        // Keep SNI and certificate validation bound to the original hostname.
        socket = await SecureSocket.secure(socket!, host: target.host)
            .then((secured) {
              if (cancelled || expired) {
                secured.destroy();
                throw const SocketException('连接已关闭');
              }
              return secured;
            })
            .timeout(
              limit - clock.elapsed,
              onTimeout: () {
                expired = true;
                throw TimeoutException('HTTPS 握手超时', limit);
              },
            );
      }
      return socket!;
    }

    Future<Socket> connect() async {
      final clock = Stopwatch()..start();
      for (final (index, address) in addresses.indexed) {
        final remaining = timeout - clock.elapsed;
        if (cancelled || remaining <= Duration.zero) break;
        final limit = index == addresses.length - 1
            ? remaining
            : remaining ~/ 2;
        try {
          return await open(address, limit);
        } catch (error) {
          socket?.destroy();
          socket = null;
          if (index == addresses.length - 1 ||
              error is! SocketException &&
                  error is! TlsException &&
                  error is! TimeoutException) {
            rethrow;
          }
        }
      }
      throw TimeoutException('连接超时', timeout);
    }

    return ConnectionTask.fromSocket(connect(), () {
      cancelled = true;
      pending?.cancel();
      socket?.destroy();
    });
  }

  static Future<_Response> _read(
    HttpClient client,
    Uri target,
    String method,
    Map<String, String> headers,
    List<int>? body,
    int maxBytes, {
    bool Function(Uri)? allowUri,
    bool acceptErrors = false,
    bool followRedirects = true,
  }) async {
    var uri = target;
    for (var hop = 0; hop <= 4; hop++) {
      if (url(uri.toString()) == null) throw const FormatException('规则跳转地址无效');
      if (allowUri?.call(uri) == false) throw const FormatException('插件未声明该网络域名');
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body != null) {
        request.contentLength = body.length;
        if (body.isNotEmpty) request.add(body);
      }
      final response = await request.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (followRedirects && location != null &&
          const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        final next = url(location, uri);
        if (next == null) throw const FormatException('规则跳转地址无效');
        if (uri.origin != next.origin) {
          headers = Map.of(headers)
            ..remove('authorization')
            ..remove('cookie');
          if (body != null) throw const FormatException('规则请求跳转到其他站点');
        }
        if (response.statusCode == 303 ||
            (method == 'POST' && response.statusCode <= 302)) {
          method = 'GET';
          body = null;
        }
        request.abort();
        uri = next;
        continue;
      }
      if (response.statusCode >= 400 && !acceptErrors) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > maxBytes) {
          throw const FormatException('规则服务器返回的内容过大');
        }
        bytes.add(chunk);
      }
      final range = response.headers.value(HttpHeaders.contentRangeHeader);
      final total = int.tryParse(range?.split('/').last ?? '') ?? response.contentLength;
      final responseHeaders = <String, String>{};
      response.headers.forEach((key, values) {
        if (key != 'set-cookie') responseHeaders[key] = values.join(', ');
      });
      return (bytes: bytes.takeBytes(), contentType: response.headers.contentType,
        status: response.statusCode, total: total, contentRange: range,
        headers: responseHeaders, uri: uri);
    }
    throw const FormatException('规则地址跳转次数过多');
  }
}
