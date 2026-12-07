import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class _IeProxyConfig extends Struct {
  @Int32()
  external int autoDetect;
  external Pointer<Utf16> autoConfigUrl;
  external Pointer<Utf16> proxy;
  external Pointer<Utf16> bypass;
}

/// Reads the user's manual Windows proxy without changing their network settings.
class HikerProxy {
  static String Function(Uri) current() {
    if (Platform.isWindows) {
      final config = calloc<_IeProxyConfig>();
      try {
        final read = DynamicLibrary.open('winhttp.dll')
            .lookupFunction<
              Int32 Function(Pointer<_IeProxyConfig>),
              int Function(Pointer<_IeProxyConfig>)
            >('WinHttpGetIEProxyConfigForCurrentUser');
        if (read(config) != 0 && config.ref.proxy != nullptr) {
          final server = config.ref.proxy.toDartString();
          final bypass = config.ref.bypass == nullptr
              ? ''
              : config.ref.bypass.toDartString();
          return (uri) => resolve(uri, server, bypass: bypass);
        }
      } finally {
        final free = DynamicLibrary.open('kernel32.dll')
            .lookupFunction<
              Pointer<Void> Function(Pointer<Void>),
              Pointer<Void> Function(Pointer<Void>)
            >('GlobalFree');
        for (final pointer in [
          config.ref.autoConfigUrl,
          config.ref.proxy,
          config.ref.bypass,
        ]) {
          if (pointer != nullptr) free(pointer.cast<Void>());
        }
        calloc.free(config);
      }
    }
    return (uri) => HttpClient.findProxyFromEnvironment(uri);
  }

  static String resolve(Uri uri, String server, {String bypass = ''}) {
    final host = uri.host.toLowerCase();
    for (final entry in bypass.toLowerCase().split(';')) {
      final pattern = entry.trim();
      if (pattern.isEmpty) continue;
      if (pattern == '<local>' && !host.contains('.') && !host.contains(':')) {
        return 'DIRECT';
      }
      final expression = RegExp(
        '^${RegExp.escape(pattern).replaceAll(r'\*', '.*').replaceAll(r'\?', '.')}'
        r'$',
      );
      if (expression.hasMatch(host) ||
          expression.hasMatch('${uri.host}:${uri.port}')) {
        return 'DIRECT';
      }
    }
    String? address;
    if (server.contains('=')) {
      for (final entry in server.split(';')) {
        final split = entry.indexOf('=');
        if (split > 0 &&
            entry.substring(0, split).trim().toLowerCase() == uri.scheme) {
          address = entry.substring(split + 1).trim();
          break;
        }
      }
    } else {
      address = server.trim();
    }
    if (address == null || address.isEmpty) return 'DIRECT';
    final proxy = Uri.tryParse(
      address.contains('://') ? address : 'http://$address',
    );
    if (proxy == null ||
        proxy.scheme != 'http' ||
        proxy.host.isEmpty ||
        proxy.userInfo.isNotEmpty ||
        proxy.path.isNotEmpty && proxy.path != '/' ||
        proxy.hasQuery ||
        proxy.hasFragment ||
        proxy.port < 1 ||
        proxy.port > 65535) {
      return 'DIRECT';
    }
    final proxyHost = proxy.host.contains(':') ? '[${proxy.host}]' : proxy.host;
    return 'PROXY $proxyHost:${proxy.port}';
  }
}
