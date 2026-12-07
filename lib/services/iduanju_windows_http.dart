import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'hiker_http.dart';

/// WinHTTP uses Windows' TLS implementation, trust store and automatic proxy.
/// Redirects are processed here so every destination retains plugin permission checks.
class IduanJuWindowsHttp {
  static Future<Map<String, dynamic>> request(
    Uri target, {
    required bool Function(Uri) allowUri,
    String method = 'GET',
    Map<String, String> headers = const {},
    List<int>? body,
    String responseType = '',
    Duration timeout = const Duration(seconds: 15),
    bool followRedirects = true,
    String Function(Uri)? cookieHeader,
    void Function(Uri, List<Cookie>)? onCookies,
    Uri? localOrigin,
  }) async {
    final clock = Stopwatch()..start();
    var uri = target;
    headers = Map.of(headers);
    for (var hop = 0; hop <= 4; hop++) {
      if (HikerHttp.url(uri.toString()) == null || !allowUri(uri)) {
        throw const FormatException('插件未声明该网络域名');
      }
      final remaining = timeout - clock.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('连接超时');
      final addresses = await InternetAddress.lookup(
        uri.host,
      ).timeout(remaining);
      HikerHttp.connectionAddresses(uri, addresses, localOrigin: localOrigin);
      final requestHeaders = Map.of(headers);
      final cookie = cookieHeader?.call(uri) ?? '';
      if (cookie.isNotEmpty) requestHeaders.putIfAbsent('cookie', () => cookie);
      final address = uri.toString();
      final verb = method;
      final payload = body;
      final result = await Isolate.run(
        () => _once(
          address,
          verb,
          requestHeaders,
          payload,
          remaining.inMilliseconds,
        ),
      ).timeout(remaining);
      final status = result['status'] as int;
      final responseHeaders = result['headers'] as Map<String, String>;
      onCookies?.call(uri, [
        for (final raw in result['cookies'] as List<String>)
          if (_cookie(raw) case final c?) c,
      ]);
      final location = responseHeaders['location'];
      if (followRedirects &&
          location != null &&
          {301, 302, 303, 307, 308}.contains(status)) {
        final next = HikerHttp.url(location, uri);
        if (next == null) throw const FormatException('规则跳转地址无效');
        if (uri.origin != next.origin) {
          headers.remove('cookie');
          headers.remove('authorization');
          if (body != null) throw const FormatException('规则请求跳转到其他站点');
        }
        if (status == 303 || method == 'POST' && status <= 302) {
          method = 'GET';
          body = null;
        }
        uri = next;
        continue;
      }
      return HikerHttp.pluginResponse(
        result['bytes'] as Uint8List,
        responseType: responseType,
        status: status,
        headers: responseHeaders,
        uri: uri,
      );
    }
    throw const FormatException('规则地址跳转次数过多');
  }

  static Cookie? _cookie(String raw) {
    try {
      return Cookie.fromSetCookieValue(raw);
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _once(
    String address,
    String method,
    Map<String, String> headers,
    List<int>? body,
    int timeoutMs,
  ) {
    final dll = DynamicLibrary.open('winhttp.dll');
    final close = dll
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('WinHttpCloseHandle');
    final handles = <Pointer<Void>>[];
    final allocated = <Pointer>[];
    Pointer<Utf16> wide(String s) {
      final p = s.toNativeUtf16(allocator: calloc);
      allocated.add(p);
      return p;
    }

    Never fail() {
      final error = DynamicLibrary.open(
        'kernel32.dll',
      ).lookupFunction<Uint32 Function(), int Function()>('GetLastError')();
      if (error == 12002) throw TimeoutException('Windows 网络连接超时');
      if (error == 12175) throw const TlsException('Windows HTTPS 证书校验失败');
      throw SocketException('Windows 网络请求失败 ($error)');
    }

    Pointer<Void> handle(Pointer<Void> value) {
      if (value == nullptr) fail();
      handles.add(value);
      return value;
    }

    try {
      final open = dll
          .lookupFunction<
            Pointer<Void> Function(
              Pointer<Utf16>,
              Uint32,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Uint32,
            ),
            Pointer<Void> Function(
              Pointer<Utf16>,
              int,
              Pointer<Utf16>,
              Pointer<Utf16>,
              int,
            )
          >('WinHttpOpen');
      final session = handle(
        open(
          wide(
            headers['user-agent'] ??
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          ),
          4,
          nullptr,
          nullptr,
          0,
        ),
      );
      final setTimeouts = dll
          .lookupFunction<
            Int32 Function(Pointer<Void>, Int32, Int32, Int32, Int32),
            int Function(Pointer<Void>, int, int, int, int)
          >('WinHttpSetTimeouts');
      setTimeouts(session, timeoutMs, timeoutMs, timeoutMs, timeoutMs);
      final uri = Uri.parse(address);
      final connect = dll
          .lookupFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Utf16>,
              Uint16,
              Uint32,
            ),
            Pointer<Void> Function(Pointer<Void>, Pointer<Utf16>, int, int)
          >('WinHttpConnect');
      final connection = handle(connect(session, wide(uri.host), uri.port, 0));
      final openRequest = dll
          .lookupFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Pointer<Pointer<Utf16>>,
              Uint32,
            ),
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Pointer<Utf16>,
              Pointer<Pointer<Utf16>>,
              int,
            )
          >('WinHttpOpenRequest');
      final path =
          '${uri.path.isEmpty ? '/' : uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
      final request = handle(
        openRequest(
          connection,
          wide(method),
          wide(path),
          nullptr,
          nullptr,
          nullptr,
          uri.scheme == 'https' ? 0x00800000 : 0,
        ),
      );
      final option = calloc<Uint32>();
      allocated.add(option);
      final setOption = dll
          .lookupFunction<
            Int32 Function(Pointer<Void>, Uint32, Pointer<Void>, Uint32),
            int Function(Pointer<Void>, int, Pointer<Void>, int)
          >('WinHttpSetOption');
      option.value =
          2 | 1; // Disable automatic redirects and native cookie handling.
      if (setOption(request, 63, option.cast(), 4) == 0) fail();
      option.value = 3; // gzip and deflate, bounded after decompression below.
      setOption(request, 118, option.cast(), 4);
      final send = dll
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Pointer<Utf16>,
              Uint32,
              Pointer<Void>,
              Uint32,
              Uint32,
              UintPtr,
            ),
            int Function(
              Pointer<Void>,
              Pointer<Utf16>,
              int,
              Pointer<Void>,
              int,
              int,
              int,
            )
          >('WinHttpSendRequest');
      final payload = calloc<Uint8>((body?.length ?? 0) + 1);
      allocated.add(payload);
      if (body != null) payload.asTypedList(body.length).setAll(0, body);
      final rawHeaders = headers.entries
          .map((e) => '${e.key}: ${e.value}\r\n')
          .join();
      if (send(
            request,
            wide(rawHeaders),
            rawHeaders.length,
            payload.cast(),
            body?.length ?? 0,
            body?.length ?? 0,
            0,
          ) ==
          0) {
        fail();
      }
      final receive = dll
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Void>),
            int Function(Pointer<Void>, Pointer<Void>)
          >('WinHttpReceiveResponse');
      if (receive(request, nullptr) == 0) fail();
      final query = dll
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Uint32,
              Pointer<Utf16>,
              Pointer<Void>,
              Pointer<Uint32>,
              Pointer<Uint32>,
            ),
            int Function(
              Pointer<Void>,
              int,
              Pointer<Utf16>,
              Pointer<Void>,
              Pointer<Uint32>,
              Pointer<Uint32>,
            )
          >('WinHttpQueryHeaders');
      final length = calloc<Uint32>();
      allocated.add(length);
      query(request, 22, nullptr, nullptr, length, nullptr);
      if (length.value == 0 || length.value > 256 * 1024) {
        throw const HttpException('Windows 响应头无效');
      }
      final buffer = calloc<Uint8>(length.value + 2);
      allocated.add(buffer);
      if (query(request, 22, nullptr, buffer.cast(), length, nullptr) == 0) {
        fail();
      }
      final lines = buffer.cast<Utf16>().toDartString().split('\r\n');
      final status = int.parse(lines.first.split(' ')[1]);
      final resultHeaders = <String, String>{};
      final cookies = <String>[];
      for (final line in lines.skip(1)) {
        final split = line.indexOf(':');
        if (split < 1) continue;
        final key = line.substring(0, split).toLowerCase();
        final value = line.substring(split + 1).trim();
        if (key == 'set-cookie') {
          cookies.add(value);
        } else {
          resultHeaders[key] = value;
        }
      }
      final read = dll
          .lookupFunction<
            Int32 Function(
              Pointer<Void>,
              Pointer<Void>,
              Uint32,
              Pointer<Uint32>,
            ),
            int Function(Pointer<Void>, Pointer<Void>, int, Pointer<Uint32>)
          >('WinHttpReadData');
      final chunk = calloc<Uint8>(65536);
      allocated.add(chunk);
      final bytes = BytesBuilder(copy: false);
      final clock = Stopwatch()..start();
      while (true) {
        final left = timeoutMs - clock.elapsedMilliseconds;
        if (left <= 0) throw TimeoutException('Windows 网络读取超时');
        setTimeouts(request, left, left, left, left);
        if (read(request, chunk.cast(), 65536, length) == 0) fail();
        if (length.value == 0) break;
        if (bytes.length + length.value > 12 * 1024 * 1024) {
          throw const FormatException('插件服务器返回的内容超过 12 MB');
        }
        bytes.add(Uint8List.fromList(chunk.asTypedList(length.value)));
      }
      return {
        'status': status,
        'headers': resultHeaders,
        'cookies': cookies,
        'bytes': bytes.takeBytes(),
      };
    } finally {
      for (final value in handles.reversed) {
        close(value);
      }
      for (final p in allocated) {
        calloc.free(p);
      }
    }
  }
}
