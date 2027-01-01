import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// On-device crash / breadcrumb log (1.1.59).
///
/// Jason's 4K playback crashed seconds in with nothing to
/// inspect afterwards: a native crash or an iOS jetsam kill
/// leaves no Dart stack in the UI. This log persists
/// uncaught Dart errors plus playback breadcrumbs (open,
/// kernel, relay stats) to the app support directory, so
/// after a crash the next launch can show the last lines
/// under 设置 → 高级设置 → 崩溃日志 and Jason can screenshot
/// them. A jetsam kill itself cannot write, but the last
/// breadcrumb before it (with cache sizes) survives.
class CrashLog {
  static File? _file;
  static Future<void> _queue = Future.value();

  static Future<File?> _logFile() async {
    if (_file != null) return _file;
    try {
      final dir = await getApplicationSupportDirectory();
      return _file = File('${dir.path}${Platform.pathSeparator}crash.log');
    } catch (_) {
      return null;
    }
  }

  /// Append one timestamped line; never throws, never blocks
  /// playback. The file is trimmed to the last ~64 KiB.
  static void record(String message) {
    _queue = _queue.then((_) async {
      try {
        final file = await _logFile();
        if (file == null) return;
        final line = '${DateTime.now().toIso8601String()} $message\n';
        await file.writeAsString(line, mode: FileMode.append, flush: true);
        final length = await file.length();
        if (length > 128 * 1024) {
          final text = await file.readAsString();
          await file.writeAsString(text.substring(text.length - 64 * 1024));
        }
      } catch (_) {}
    });
    unawaited(_queue);
  }

  /// Synchronous breadcrumb for the last step before a risky
  /// native call: if the process dies inside it, this line is
  /// already on disk for the next launch's screenshot. Only
  /// works once the log file is resolved; never throws.
  static void recordSync(String message) {
    try {
      final file = _file;
      if (file == null) return;
      file.writeAsStringSync(
        '${DateTime.now().toIso8601String()} $message\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }

  static Future<String> read() async {
    await _queue;
    try {
      final file = await _logFile();
      if (file == null || !await file.exists()) return '暂无崩溃日志';
      final text = await file.readAsString();
      return text.trim().isEmpty ? '暂无崩溃日志' : text;
    } catch (_) {
      return '崩溃日志读取失败';
    }
  }

  /// Install global Dart error handlers. Native crashes and
  /// jetsam kills bypass these; breadcrumbs cover those.
  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      record('FlutterError: ${details.exceptionAsString()}');
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record('Uncaught: $error');
      return true;
    };
    record('app start');
    // Resolve the file early so recordSync breadcrumbs work
    // before the first async record lands.
    unawaited(_logFile());
  }
}
