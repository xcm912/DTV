import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Turn any error into a readable Chinese message for the user.
/// Never surfaces PlatformException/Exception raw text (Jason's TV showed
/// `PlatformException(runtime, Node.js 运行库未打包: dlopen failed...)`).
String friendlyError(Object error, {String fallback = '操作失败，请稍后重试'}) {
  if (error is FormatException) {
    final message = error.message.trim();
    return message.isEmpty ? fallback : message;
  }
  if (error is PlatformException) {
    final message = (error.message ?? '').trim();
    // Native side already writes user-facing Chinese; keep it, but never
    // leak dlopen/library internals.
    if (message.isNotEmpty &&
        !message.contains('dlopen') &&
        !message.contains('.so')) {
      return message;
    }
    return '运行库加载失败，请更新 DTV 到最新版后重试';
  }
  if (error is TimeoutException) return '请求超时，请检查网络后重试';
  if (error is SocketException) return '网络连接失败，请检查网络后重试';
  if (error is StateError) {
    final message = error.message.trim();
    if (message.isNotEmpty && !message.contains('Exception')) return message;
  }
  return fallback;
}
