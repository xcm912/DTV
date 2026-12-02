import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import 'hiker_http.dart';

typedef HikerRead =
    Future<String> Function(
      Uri uri, {
      String method,
      Map<String, String> headers,
      String? body,
      Duration timeout,
      int maxBytes,
    });

class HikerRuntime {
  HikerRuntime({
    Future<String> Function(String)? evaluate,
    Future<String> Function()? loadBootstrap,
    HikerRead read = HikerHttp.read,
  }) : _evaluate = evaluate ?? _evaluateNative,
       _loadBootstrap = loadBootstrap ?? _loadAsset,
       _read = read;

  final Future<String> Function(String) _evaluate;
  final Future<String> Function() _loadBootstrap;
  final HikerRead _read;
  Future<String>? _bootstrap;
  static const _maxRequests = 32;
  static const _maxResponseChars = 6 * 1024 * 1024;
  static Future<String> _loadAsset() =>
      rootBundle.loadString('assets/hiker_runtime.js');

  Future<Map<String, dynamic>> run({
    required Map<String, dynamic> rule,
    required String code,
    required String url,
    required String action,
    required Map<String, dynamic> state,
    String keyword = '',
    int page = 1,
  }) async {
    if (code.trim().isEmpty) return const {};
    final bootstrap = await (_bootstrap ??= _loadBootstrap());
    final base = HikerHttp.url(url) ?? HikerHttp.url(rule['url']);
    final responses = <String, String>{};
    final spec = {
      'code': code,
      'rule': rule,
      'url': url,
      'action': action,
      'keyword': keyword,
      'page': page,
      'host': base?.origin ?? '',
      'state': {...state, if (keyword.isNotEmpty) 'keyword': keyword},
      'now': DateTime.now().millisecondsSinceEpoch,
      'seed': Random.secure().nextInt(1 << 30),
      'responses': responses,
    };
    final clock = Stopwatch()..start();
    const limit = Duration(seconds: 22);
    var responseChars = 0;
    while (clock.elapsed < limit) {
      final script = '$bootstrap\nhikerRun(${jsonEncode(spec)});';
      final output = await _evaluate(script).timeout(limit - clock.elapsed);
      if (output.length > 8 * 1024 * 1024) {
        throw const FormatException('规则结果过大');
      }
      final data = jsonDecode(output) as Map<String, dynamic>;
      if (data['error'] case final String error) throw FormatException(error);
      if (data['pending'] case final List pending) {
        final requests = <String, Map>{};
        for (final request in pending.whereType<Map>().take(24)) {
          if (request['key'] case final String key
              when key.length <= 32768 && !responses.containsKey(key)) {
            requests[key] = request;
          }
        }
        if (requests.isEmpty ||
            requests.length + responses.length > _maxRequests) {
          throw const FormatException('规则网络请求次数过多');
        }
        final remaining = limit - clock.elapsed;
        if (remaining <= Duration.zero) break;
        final contents = await Future.wait([
          for (final request in requests.values)
            _request(request, base, remaining),
        ]);
        var index = 0;
        for (final key in requests.keys) {
          final value = contents[index++];
          responseChars += value.length;
          if (responseChars > _maxResponseChars) {
            throw const FormatException('规则网络响应过大');
          }
          responses[key] = value;
        }
        continue;
      }
      return data;
    }
    throw const FormatException('规则执行超时');
  }

  Future<String> _request(Map request, Uri? base, Duration remaining) async {
    final uri = HikerHttp.url(request['url'], base);
    final method = request['method'];
    final body = request['body'];
    if (uri == null ||
        !const {'GET', 'POST', 'HEAD'}.contains(method) ||
        (body != null && (body is! String || body.length > 16384))) {
      return 'error';
    }
    final time = request['timeout'];
    final millis = time is num && time.isFinite
        ? time.toInt().clamp(500, 12000)
        : 12000;
    try {
      return await _read(
        uri.removeFragment(),
        method: method as String,
        body: body as String?,
        headers: HikerHttp.headers(request['headers']),
        timeout: Duration(milliseconds: min(millis, remaining.inMilliseconds)),
        maxBytes: 2 * 1024 * 1024,
      );
    } catch (_) {
      return 'error';
    }
  }

  static Future<void> _nativeQueue = Future.value();

  static Future<String> _evaluateNative(String source) {
    final evaluation = _nativeQueue.then(
      (_) => Platform.isWindows
          ? _runWorker(source)
          : Isolate.run(() => _runNative(source)),
    );
    _nativeQueue = evaluation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return evaluation;
  }

  static Future<String> _runWorker(String source) async {
    final directory = File(Platform.resolvedExecutable).parent;
    final executable = File('${directory.path}\\dtv_hiker_worker.exe');
    if (!await executable.exists()) {
      throw const FormatException('安装包缺少海阔规则运行组件');
    }
    final process = await Process.start(executable.path, const []);
    try {
      final output = process.stdout.transform(utf8.decoder).join();
      final errors = process.stderr.drain<void>();
      final exit = process.exitCode;
      process.stdin.add(utf8.encode(source));
      await process.stdin.close();
      final result = await output.timeout(const Duration(seconds: 3));
      await errors;
      if (await exit != 0 || result.isEmpty) {
        throw const FormatException('规则运行失败或超过资源限制');
      }
      return result;
    } finally {
      process.kill();
    }
  }

  static String _runNative(String source) {
    final library = switch (Platform.operatingSystem) {
      'android' => DynamicLibrary.open('libdtv_hiker_js.so'),
      'ios' => DynamicLibrary.process(),
      _ => throw UnsupportedError('当前平台不支持海阔小程序'),
    };
    final evaluate = library
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>, IntPtr),
          Pointer<Utf8> Function(Pointer<Utf8>, int)
        >('dtv_hiker_eval');
    final release = library
        .lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)
        >('dtv_hiker_free');
    final input = source.toNativeUtf8();
    try {
      final output = evaluate(input, input.length);
      if (output == nullptr) throw const FormatException('规则执行失败或超过资源限制');
      try {
        return output.toDartString();
      } finally {
        release(output);
      }
    } finally {
      malloc.free(input);
      if (Platform.isAndroid) library.close();
    }
  }
}
