import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'hiker_rule_import.dart';

typedef _Response = ({Uint8List bytes, ContentType? contentType});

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
  }) async {
    final response = await _load(
      uri,
      method,
      headers,
      body,
      timeout,
      maxBytes,
      localOrigin,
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

  static Future<Uint8List> readBytes(
    Uri uri, {
    String method = 'GET',
    Map<String, String> headers = const {},
    String? body,
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = HikerRuleImport.maxBytes,
    Uri? localOrigin,
  }) async => (await _load(uri, method, headers, body, timeout, maxBytes, localOrigin)).bytes;

  static Future<_Response> _load(
    Uri uri,
    String method,
    Map<String, String> headers,
    String? body,
    Duration timeout,
    int maxBytes,
    Uri? localOrigin,
  ) async {
    final client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (target, _, _) async {
      final addresses = await InternetAddress.lookup(
        target.host,
      ).timeout(timeout);
      final allowed = addresses.where((address) => _publicAddress(address) ||
          localOrigin != null && target.origin == localOrigin.origin);
      if (allowed.isEmpty) throw const FormatException('规则地址须为公网 HTTP(S) 地址');
      final connection = await Socket.startConnect(allowed.first, target.port);
      if (target.scheme != 'https') return connection;
      // A custom connection factory must supply the TLS socket itself.
      // Connect to the checked IP while retaining the site's SNI and certificate name.
      Socket? connected;
      final secureSocket = connection.socket.then((socket) {
        connected = socket;
        return SecureSocket.secure(socket, host: target.host);
      });
      return ConnectionTask.fromSocket<Socket>(secureSocket, () {
        connection.cancel();
        connected?.destroy();
      });
    };
    try {
      return await _read(
        client,
        uri,
        method,
        headers,
        body,
        maxBytes,
      ).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  static Future<_Response> _read(
    HttpClient client,
    Uri target,
    String method,
    Map<String, String> headers,
    String? body,
    int maxBytes,
  ) async {
    var uri = target;
    for (var hop = 0; hop <= 4; hop++) {
      if (url(uri.toString()) == null) throw const FormatException('规则跳转地址无效');
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body != null) {
        final encoded = utf8.encode(body);
        request.contentLength = encoded.length;
        if (encoded.isNotEmpty) request.add(encoded);
      }
      final response = await request.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location != null &&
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
      if (response.statusCode >= 400) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > maxBytes) {
          throw const FormatException('规则服务器返回的内容过大');
        }
        bytes.add(chunk);
      }
      return (bytes: bytes.takeBytes(), contentType: response.headers.contentType);
    }
    throw const FormatException('规则地址跳转次数过多');
  }
}
