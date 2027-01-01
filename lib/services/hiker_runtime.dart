import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart' as mobile;
import 'package:webview_windows/webview_windows.dart';

import 'crash_log.dart';
import 'hiker_codec.dart';
import 'hiker_dom.dart';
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
    HikerRead? readHeaders,
  }) : _evaluate = evaluate ?? _evaluateNative,
       _loadBootstrap = loadBootstrap ?? _loadAsset,
       _read = read,
       _readHeaders = readHeaders ?? _metadata;

  final Future<String> Function(String) _evaluate;
  final Future<String> Function() _loadBootstrap;
  final HikerRead _read;
  final HikerRead _readHeaders;
  static Future<String> _metadata(Uri uri, {String method = 'GET',
    Map<String, String> headers = const {}, String? body,
    Duration timeout = const Duration(seconds: 12), int maxBytes = 2 * 1024 * 1024}) async {
    final response = await HikerHttp.request(uri, allowUri: (_) => true,
        method: method, headers: headers, body: body == null ? null : utf8.encode(body),
        timeout: timeout, maxBytes: maxBytes);
    return jsonEncode({'url':response['finalUrl'], 'statusCode':response['statusCode'],
      'headers':response['headers']});
  }
  Future<String>? _bootstrap;
  static const _maxRequests = 32;
  static const _maxCodecCalls = 96;
  static const _maxResponseChars = 6 * 1024 * 1024;
  static Future<String> _loadAsset() =>
      rootBundle.loadString('assets/hiker_runtime.js');

  Future<Map<String, dynamic>> run({
    required Map<String, dynamic> rule,
    required String code,
    required String url,
    required String action,
    required Map<String, dynamic> state,
    void Function(Uri, String)? onRead,
    String keyword = '',
    int page = 1,
    Duration limit = const Duration(seconds: 22),
    Duration requestLimit = const Duration(seconds: 12),
  }) async {
    if (code.trim().isEmpty) return const {};
    final bootstrap = await (_bootstrap ??= _loadBootstrap());
    final base = HikerHttp.url(url) ?? HikerHttp.url(rule['url']);
    final responses = <String, String>{};
    final networkFailures = <String, String>{};
    var successfulRequests = 0;
    var networkRequests = 0;
    var codecCalls = 0;
    var domCalls = 0;
    final spec = {
      'code': code,
      'rule': rule,
      'url': url,
      'action': action,
      'keyword': keyword,
      'page': page,
      'host': base?.origin ?? '',
      'state': {
        ...state,
        if (keyword.isNotEmpty) ...{
          'keyword': keyword,
          for (final key in state.keys)
            if (RegExp(r'(?:^|_)kw$').hasMatch(key)) key: keyword,
        },
      },
      'now': DateTime.now().millisecondsSinceEpoch,
      'seed': Random.secure().nextInt(1 << 30),
      'responses': responses,
    };
    final clock = Stopwatch()..start();
    var responseChars = 0;
    while (clock.elapsed < limit) {
      final script = '$bootstrap\nhikerRun(${jsonEncode(spec)});';
      final output = await _evaluate(script).timeout(
        limit - clock.elapsed,
        onTimeout: () => throw FormatException(_timeoutMessage(networkFailures)),
      );
      if (output.length > 8 * 1024 * 1024) {
        throw const FormatException('规则结果过大');
      }
      final data = jsonDecode(output) as Map<String, dynamic>;
      if (data['error'] case final String error) {
        if (networkFailures.isEmpty) throw FormatException(error);
        final failure = networkFailures.entries.first;
        throw FormatException('站点 ${failure.key} ${failure.value}（规则执行中断）');
      }
      if (data['pending'] case final List pending) {
        final requests = <String, Map>{};
        for (final request in pending.whereType<Map>().take(24)) {
          final keyLimit = request['kind'] == 'dom' ? 1024 * 1024 :
              request['kind'] == 'codec' ? HikerCodec.maxRequestKeyChars : 32768;
          if (request['key'] case final String key
              when key.length <= keyLimit && !responses.containsKey(key)) {
            requests[key] = request;
          }
        }
        final codecs = requests.values.where((request) => request['kind'] == 'codec').length;
        final doms = requests.values.where((request) => request['kind'] == 'dom').length;
        codecCalls += codecs;
        domCalls += doms;
        networkRequests += requests.length - codecs - doms;
        if (requests.isEmpty || networkRequests > _maxRequests || codecCalls > _maxCodecCalls || domCalls > 512) {
          throw const FormatException('规则请求次数过多');
        }
        final remaining = limit - clock.elapsed;
        if (remaining <= Duration.zero) break;
        final contents = await Future.wait([
          for (final request in requests.values)
            request['kind'] == 'dom' ? Future.value(HikerDom.run(request)) :
            request['kind'] == 'codec' ? Future.value(HikerCodec.run(request)) : _request(
              request,
              base,
              remaining < requestLimit ? remaining : requestLimit,
              onRead: onRead,
              onFailure: (host, message) {
                networkFailures[host] = message;
              },
            ),
        ]);
        var index = 0;
        for (final entry in requests.entries) {
          final value = contents[index++];
          if (!const {'codec', 'dom'}.contains(entry.value['kind']) && value != 'error') successfulRequests++;
          responseChars += entry.key.length + value.length;
          if (responseChars > _maxResponseChars) {
            throw const FormatException('规则网络响应过大');
          }
          responses[entry.key] = value;
          if (entry.value['kind'] == 'dom') {
            for (final cached in HikerDom.prefetch(entry.value, value, rule).entries) {
              if (responses.containsKey(cached.key)) continue;
              responseChars += cached.key.length + cached.value.length;
              if (responseChars > _maxResponseChars) {
                throw const FormatException('规则网络响应过大');
              }
              responses[cached.key] = cached.value;
            }
          }
        }
        continue;
      }
      final items = data['items'];
      final useful =
          items is List &&
          items.whereType<Map>().any((item) {
            final kind = item['col_type']?.toString() ?? '';
            final target = item['url']?.toString() ?? '';
            return kind.startsWith('movie') && target.isNotEmpty;
          });
      if (networkFailures.isNotEmpty && (action == 'home' || action == 'search') && !useful) {
        final failure = networkFailures.entries.first;
        final message = '站点 ${failure.key} ${failure.value}';
        final hasControls = items is List && items.whereType<Map>().any(
          (item) => const {'scroll_button', 'flex_button'}.contains(item['col_type']),
        );
        if (successfulRequests == 0 && !hasControls) {
          throw FormatException(message);
        }
        return {...data, 'networkMessage': message};
      }
      return data;
    }
    throw FormatException(_timeoutMessage(networkFailures));
  }

  static String _timeoutMessage(Map<String, String> failures) {
    if (failures.isEmpty) return '规则执行超时';
    final failure = failures.entries.first;
    return '站点 ${failure.key} ${failure.value}';
  }

  Future<String> _request(
    Map request,
    Uri? base,
    Duration remaining, {
    void Function(Uri, String)? onRead,
    required void Function(String host, String message) onFailure,
  }) async {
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
      final headers = HikerHttp.headers(request['headers']);
      final timeout = Duration(
        milliseconds: min(millis, remaining.inMilliseconds),
      );
      if (request['onlyHeaders'] == true) {
        return await _readHeaders(uri.removeFragment(), method: method as String,
          headers: headers, timeout: timeout, maxBytes: 2 * 1024 * 1024);
      }
      if (request['toHex'] == true) {
        final bytes = await HikerHttp.readBytes(
          uri.removeFragment(),
          method: method as String,
          body: body as String?,
          headers: headers,
          timeout: timeout,
          maxBytes: 512 * 1024,
        );
        final hex = StringBuffer();
        for (final byte in bytes) {
          hex.write(byte.toRadixString(16).padLeft(2, '0'));
        }
        return hex.toString();
      }
      final text = await _read(
        uri.removeFragment(),
        method: method as String,
        body: body as String?,
        headers: headers,
        timeout: timeout,
        maxBytes: 2 * 1024 * 1024,
      );
      if (method == 'GET') onRead?.call(uri, text);
      return request['withStatus'] == true
          ? jsonEncode({'statusCode': 200, 'body': text})
          : text;
    } catch (error) {
      final status = RegExp(r'^HTTP \d{3}$');
      final reason = switch (error) {
        TimeoutException() => '连接或响应超时',
        TlsException(:final message) when message.contains('CERTIFICATE_VERIFY_FAILED') =>
          'HTTPS 证书验证失败',
        TlsException() => 'HTTPS 握手中断',
        SocketException() => '无法连接',
        HttpException(:final message) when status.hasMatch(message) =>
          '返回 $message',
        HttpException() => 'HTTP 连接异常或响应不完整',
        FormatException(:final message) when message.startsWith('规则') => message,
        _ => '请求失败',
      };
      onFailure(uri.host, reason);
      if (request['withStatus'] == true && error is HttpException && status.hasMatch(error.message)) {
        return jsonEncode({'statusCode': int.parse(error.message.substring(5)), 'body': ''});
      }
      return 'error';
    }
  }

  static Future<void> _nativeQueue = Future.value();
  static Future<String>? _webRunner;
  static final _windowsRunners = List<WebviewController?>.filled(4, null);
  static final _windowsQueues = List<Future<void>>.generate(4, (_) => Future.value());
  static final _windowsPending = List<int>.filled(4, 0);
  static final _windows = HikerWindowsEvaluator(_runWorker, _runWindowsWebView);
  static const _iosChannel = MethodChannel('dtv/hiker');
  static Future<String> _loadWebRunner() =>
      _webRunner ??= rootBundle.loadString('assets/hiker_evaluator.html');

  /// Native QuickJS evaluations run one at a time. Detail-page
  /// aggregated search fires every enabled mini-program at once;
  /// concurrent native evaluations (each dlclosing the shared
  /// library while another thread still executed inside it)
  /// segfaulted the whole app on TV boxes — entering a title
  /// from home and opening a mini-program both crashed (Jason
  /// 1.1.80). Serialising also caps native memory on low-RAM
  /// boxes. The queue survives individual failures.
  static Future<String> serializeNative(Future<String> Function() task) {
    final evaluation = _nativeQueue.then((_) => task());
    _nativeQueue = evaluation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return evaluation;
  }

  static Future<String> evaluateQuickJs(String source) => Platform.isWindows
      ? _runWorker(source)
      : Platform.isAndroid
      ? serializeNative(() => _runAndroidIsolated(source))
      : serializeNative(() => Isolate.run(() => _runNative(source)));

  static Future<String> _evaluateNative(String source) async {
    // Module rules (pages) used to be forced into a detached
    // WebView on Android/Windows; on TV boxes that WebView never
    // finishes loading or never delivers the JS channel message,
    // so every such mini-program died with 运行组件响应超时
    // (Jason, 独播库/七味影视). The native QuickJS component runs
    // the same rules in milliseconds, so it goes first everywhere
    // and the WebView is only a fallback.
    if (Platform.isWindows) return _windows(source);
    if (Platform.isAndroid) {
      // Process-isolated evaluation (see _runAndroidIsolated):
      // never fall back to in-process native code, and only use
      // the WebView when the isolated component is missing
      // entirely — a crashed rule must not hang the TV box in a
      // detached WebView for ten seconds either.
      try {
        return await serializeNative(() => _runAndroidIsolated(source));
      } on MissingPluginException {
        return _runAndroidWebView(source);
      }
    }
    return serializeNative(() => _runIos(source));
  }

  static const _androidEvalChannel = MethodChannel('dtv/hiker_eval');
  static var _androidEvalCounter = 0;

  /// Android evaluation in the `:hiker` process.
  ///
  /// 1.1.80 moved module rules from the detached WebView to the
  /// in-process native QuickJS component and Jason's TV box
  /// started segfaulting to the launcher — entering a title
  /// (detail aggregated search runs every enabled mini-program)
  /// and opening a mini-program both crashed. 1.1.81 serialised
  /// evaluations and stopped dlclosing the library; it still
  /// crashed, so the fault is inside a single native evaluation
  /// on that box, not concurrency. Untrusted rule code now runs
  /// in a separate process (HikerEvalService): a native crash
  /// kills only that process, this call fails with a readable
  /// message, and the next evaluation rebinds a fresh process.
  /// Scripts/results go through cache files (Binder caps near
  /// 1 MB, scripts run to several MB). Breadcrumbs bracket the
  /// call so the crash log shows the last step either way.
  static Future<String> _runAndroidIsolated(
    String source, {
    MethodChannel channel = _androidEvalChannel,
    Future<Directory> Function() tempDirectory = getTemporaryDirectory,
    bool retried = false,
  }) async {
    final directory = await tempDirectory();
    final stamp = '${DateTime.now().microsecondsSinceEpoch}-${_androidEvalCounter++}';
    final input = File('${directory.path}/dtv-hiker-$stamp.in.js');
    final output = File('${directory.path}/dtv-hiker-$stamp.out.json');
    CrashLog.recordSync('hiker eval start bytes=${source.length}');
    try {
      await input.writeAsString(source, flush: true);
      await channel
          .invokeMethod<bool>('evaluate', {
            'input': input.path,
            'output': output.path,
          })
          .timeout(const Duration(seconds: 15));
      final result = await output.readAsString();
      CrashLog.recordSync('hiker eval ok bytes=${result.length}');
      return result;
    } on PlatformException catch (error) {
      CrashLog.recordSync('hiker eval failed ${error.code}');
      // One automatic retry on a fresh isolated process: a
      // process killed while idle (low-memory killer on TV
      // boxes) or a one-off native fault must not surface as
      // 异常退出请重试 for the user to tap through (Jason
      // 1.1.82: tapping a title always showed it). A rule that
      // deterministically crashes still fails, with the same
      // readable message, after the second attempt.
      if (error.code == 'hiker_eval_crashed' && !retried) {
        return _runAndroidIsolated(
          source,
          channel: channel,
          tempDirectory: tempDirectory,
          retried: true,
        );
      }
      throw FormatException(error.message ?? '海阔规则运行失败');
    } on TimeoutException {
      CrashLog.recordSync('hiker eval timeout');
      throw const FormatException('海阔规则运行组件响应超时，请重试');
    } finally {
      unawaited(input.delete().catchError((Object _) => input));
      unawaited(output.delete().catchError((Object _) => output));
    }
  }

  /// Test seam for the isolated Android evaluator.
  static Future<String> runAndroidIsolatedForTest(
    String source, {
    required MethodChannel channel,
    required Future<Directory> Function() tempDirectory,
  }) => _runAndroidIsolated(
    source,
    channel: channel,
    tempDirectory: tempDirectory,
  );

  static Future<String> _runAndroidWebView(String source) async {
    final loaded = Completer<void>();
    final result = Completer<String>();
    final controller = mobile.WebViewController();
    await controller.setJavaScriptMode(mobile.JavaScriptMode.unrestricted);
    await controller.addJavaScriptChannel('DtvHikerResult', onMessageReceived: (message) {
      if (!result.isCompleted) result.complete(message.message);
    });
    try {
      await controller.setNavigationDelegate(mobile.NavigationDelegate(
        onPageFinished: (_) {
          if (!loaded.isCompleted) loaded.complete();
        },
        onNavigationRequest: (request) =>
            !request.isMainFrame || request.url == 'about:blank' || request.url.startsWith('data:text/html')
            ? mobile.NavigationDecision.navigate : mobile.NavigationDecision.prevent,
      ));
      await controller.loadHtmlString(await _loadWebRunner());
      await loaded.future.timeout(const Duration(seconds: 5));
      await controller.runJavaScript('''
        globalThis.dtvEvaluate(${jsonEncode(source)}).then(
          value => DtvHikerResult.postMessage(value),
          error => DtvHikerResult.postMessage(JSON.stringify({error:String(error).slice(0, 500)}))
        );
      ''');
      return await result.future.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      throw const FormatException('Android 海阔网页运行组件响应超时');
    } finally {
      await controller.removeJavaScriptChannel('DtvHikerResult');
    }
  }

  static Future<String> _runIos(String source) async {
    final runner = await _loadWebRunner();
    try {
      final result = await _iosChannel.invokeMethod<String>('evaluate', {
        'source': source,
        'runner': runner,
      });
      if (result == null) throw const FormatException('规则没有返回结果');
      return result;
    } on MissingPluginException {
      throw const FormatException('安装包缺少 iOS 海阔运行组件');
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? '规则进程运行失败');
    }
  }

  static Future<String> _runWindowsWebView(String source) async {
    var slot = 0;
    for (var i = 1; i < _windowsPending.length; i++) {
      if (_windowsPending[i] < _windowsPending[slot]) slot = i;
    }
    _windowsPending[slot]++;
    final index = slot;
    final evaluation = _windowsQueues[index].then((_) => _runWindowsWebViewAt(source, index));
    _windowsQueues[index] = evaluation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    try { return await evaluation; } finally { _windowsPending[index]--; }
  }

  static Future<String> _runWindowsWebViewAt(String source, int slot) async {
    final controller = _windowsRunners[slot] ?? WebviewController();
    var keep = false;
    try {
      if (_windowsRunners[slot] == null) {
        await controller.initialize().timeout(const Duration(seconds: 6));
        final loaded = Completer<void>();
        final loading = controller.loadingState.listen((state) {
          if (state == LoadingState.navigationCompleted && !loaded.isCompleted) loaded.complete();
        });
        try {
          await controller.loadStringContent(await _loadWebRunner());
          await loaded.future.timeout(const Duration(seconds: 4));
        } finally {
          await loading.cancel();
        }
      }
      final evaluated = Completer<String>();
      final messages = controller.webMessage.listen(
        (message) {
          if (evaluated.isCompleted || message is! Map) return;
          if (message['value'] case final String value) {
            evaluated.complete(value);
          } else if (message['error'] case final String message) {
            evaluated.completeError(FormatException(message));
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!evaluated.isCompleted) {
            evaluated.completeError(
              const HikerWindowsTransportError('Windows 海阔备用组件返回的数据无效'),
              stack,
            );
          }
        },
      );
      // Attach error handling before WebView can reply to the script.
      unawaited(evaluated.future.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
      try {
        await controller.executeScript('''
          globalThis.dtvEvaluate(${jsonEncode(source)}, 4000, 3000).then(
            value => chrome.webview.postMessage({value}),
            error => chrome.webview.postMessage({error: String(error).slice(0, 500)})
          );
        ''').timeout(const Duration(seconds: 4));
        final output = await evaluated.future.timeout(const Duration(seconds: 8));
        _windowsRunners[slot] = controller;
        keep = true;
        return output;
      } finally {
        await messages.cancel();
      }
    } on MissingPluginException {
      throw const HikerWindowsTransportError('安装包缺少 Windows 海阔备用运行组件');
    } on PlatformException {
      throw const HikerWindowsTransportError('Windows 海阔规则进程异常，请确认 Microsoft Edge WebView2 Runtime 可用');
    } on TimeoutException {
      throw const HikerWindowsTransportError('Windows 海阔备用运行组件响应超时');
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const HikerWindowsTransportError('Windows 海阔备用运行组件初始化失败，请重试或安装 Microsoft Edge WebView2 Runtime');
    } finally {
      if (!keep) {
        _windowsRunners[slot] = null;
        unawaited(controller.dispose().then<void>((_) {}, onError: (Object _, StackTrace _) {}));
      }
    }
  }

  static Future<String> _runWorker(String source) async {
    final directory = File(Platform.resolvedExecutable).parent;
    final executable = File('${directory.path}\\dtv_hiker_worker.exe');
    if (!await executable.exists()) {
      throw const HikerWindowsTransportError('安装包缺少海阔规则运行组件');
    }
    const timeout = Duration(seconds: 5);
    final clock = Stopwatch()..start();
    Process process;
    try {
      final started = Process.start(
        executable.path,
        const [],
        workingDirectory: directory.path,
      );
      process = await started.timeout(timeout, onTimeout: () {
        unawaited(started.then<void>((lateProcess) => lateProcess.kill(), onError: (Object _, StackTrace _) {}));
        throw const HikerWindowsTransportError.timeout();
      });
    } on ProcessException catch (error) {
      throw HikerWindowsTransportError('无法启动海阔运行组件（Windows 错误 ${error.errorCode}）');
    }
    int? status;
    var output = '';
    try {
      await Future.wait<void>([
        process.exitCode.then((value) => status = value),
        process.stdout.transform(utf8.decoder).join().then((value) => output = value),
        process.stderr.drain<void>(),
        () async {
          process.stdin.add(utf8.encode(source));
          await process.stdin.flush();
          await process.stdin.close();
        }(),
      ]).timeout(timeout - clock.elapsed);
    } on Object catch (error) {
      if (status == null && error is TimeoutException) {
        throw const HikerWindowsTransportError.timeout();
      }
      // A crashed worker can close stdin before it reports an exit status.
      // Keep the status available for the WebView fallback in that case.
      if (status == null || status == 0) {
        throw const HikerWindowsTransportError('Windows 海阔运行组件通信失败');
      }
    } finally {
      process.kill();
    }
    final code = status!;
    if ((code & 0xC0000000) == 0xC0000000) {
      throw HikerWindowsTransportError('海阔规则运行组件异常退出（退出代码 $code）');
    }
    if (code != 0 || output.isEmpty) {
      throw FormatException('海阔规则运行失败（退出代码 $code）');
    }
    return output;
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
      // Never dlclose: another isolate may still be executing
      // inside this library, and unloading it under a running
      // thread segfaults the process (Jason 1.1.80 闪退). The
      // library stays resident for the app's lifetime.
    }
  }
}

class HikerWindowsTransportError extends FormatException {
  const HikerWindowsTransportError(super.message) : retryWorker = false;
  const HikerWindowsTransportError.timeout()
    : retryWorker = true, super('Windows 海阔运行组件响应超时');

  final bool retryWorker;
}

class HikerWindowsEvaluator {
  HikerWindowsEvaluator(this._worker, this._webView);

  final Future<String> Function(String) _worker;
  final Future<String> Function(String) _webView;
  bool _preferWebView = false;

  Future<String> call(String source, {bool preferWebView = false}) async {
    if (_preferWebView || preferWebView) {
      try {
        return await _webView(source);
      } on HikerWindowsTransportError {
        _preferWebView = false;
        try {
          return await _worker(source);
        } on HikerWindowsTransportError {
          throw const HikerWindowsTransportError('Windows 小程序运行组件不可用，请安装 Microsoft Edge WebView2 Runtime 后重试');
        }
      }
    }
    try {
      return await _worker(source);
    } on HikerWindowsTransportError catch (error) {
      // The Dart network bridge only acts after a successful evaluation.
      if (error.retryWorker) {
        try {
          return await _worker(source);
        } on HikerWindowsTransportError {
          // Use the browser worker if a fresh process also fails.
        }
      }
      final result = await _webView(source);
      _preferWebView = true;
      return result;
    }
  }
}
