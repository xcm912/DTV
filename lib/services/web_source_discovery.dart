import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:webview_flutter/webview_flutter.dart' as mobile;
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';
import 'package:webview_windows/webview_windows.dart' as desktop;

import 'web_source_service.dart';

final _webSourceRevisionProvider = StateProvider<int>((ref) => 0);

final webSourceServiceProvider = Provider<WebSourceService>((ref) {
  late final WebSourceService service;
  service = WebSourceService(
    lookup: (source, job) => _discover(service, source, job),
    onChanged: () => ref.read(_webSourceRevisionProvider.notifier).state++,
  );
  return service;
});
final webSourcesProvider = FutureProvider<List<WebSource>>((ref) {
  ref.watch(_webSourceRevisionProvider);
  return ref.watch(webSourceServiceProvider).sources();
});

Future<mobile.WebViewController> createWebSourceController() async {
  final params = Platform.isIOS
      ? WebKitWebViewControllerCreationParams(allowsInlineMediaPlayback: true,
          mediaTypesRequiringUserAction: const <PlaybackMediaTypes>{})
      : const mobile.PlatformWebViewControllerCreationParams();
  final controller = mobile.WebViewController.fromPlatformCreationParams(params);
  if (controller.platform case final AndroidWebViewController android) {
    await android.setMediaPlaybackRequiresUserGesture(false);
  }
  return controller;
}

Future<Object?> _discover(WebSourceService service, WebSource source, Map<String, Object?> job) async {
  if (!Platform.isWindows && !Platform.isAndroid && !Platform.isIOS) return null;
  final input = await (
    source.address == null ? service.document(source) : Future.value(''),
    rootBundle.loadString('assets/web_source_sdk.js'),
    rootBundle.loadString('assets/web_source_discovery.js'),
  ).wait;
  final random = Random.secure();
  final token = base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
  final document = WebSourceService.prepare(input.$1, input.$2, token, const {}, base: source.address);
  final bridge = WebSourceService.bootstrap(input.$2, token, await service.storage(source), online: source.address != null);
  final loaded = Completer<void>();
  final result = Completer<Object?>();
  void Function(String)? runScript;
  Future<void> reply(int id, Map<String, Object?> value) async {
    runScript?.call('window.__dtvWebReply?.($id,${jsonEncode(value)});');
  }

  Future<void> receive(Object? message) async {
    if (result.isCompleted || message is! String || message.length > 2 * 1024 * 1024) return;
    try {
      final value = jsonDecode(message);
      if (value is! Map || value['token'] != token) return;
      if (value['action'] == 'result') {
        result.complete(value['value']);
      } else if (value['action'] == 'req' && value['id'] is int && value['args'] is Map) {
        final args = value['args'] as Map;
        final payload = await WebSourceService.request(args['url'], args['options'], base: source.address);
        await reply(value['id'] as int, {'value': payload});
      }
    } catch (_) {
      try {
        final failure = jsonDecode(message);
        if (failure is Map && failure['token'] == token && failure['id'] is int) {
          await reply(failure['id'] as int, {'error': '网页服务暂时无法访问'});
        }
      } catch (_) {}
    }
  }

  desktop.WebviewController? windows;
  mobile.WebViewController? device;
  StreamSubscription<dynamic>? messages;
  StreamSubscription<desktop.LoadingState>? loading;
  var closed = false;
  void execute(Future<dynamic> call) {
    unawaited(call.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
  }
  try {
    if (Platform.isWindows) {
      final view = desktop.WebviewController();
      windows = view;
      await view.initialize().timeout(const Duration(seconds: 5));
      await view.setPopupWindowPolicy(desktop.WebviewPopupWindowPolicy.deny);
      messages = view.webMessage.listen((value) => unawaited(receive(value)));
      loading = view.loadingState.listen((state) {
        if (!loaded.isCompleted && state == desktop.LoadingState.navigationCompleted) loaded.complete();
      });
      runScript = (code) { if (!closed) execute(view.executeScript(code)); };
      await view.addScriptToExecuteOnDocumentCreated(bridge);
      if (source.address case final address?) {
        await view.loadUrl(address.toString());
      } else {
        await view.loadStringContent(document);
      }
    } else {
      final view = await createWebSourceController();
      device = view;
      await view.setJavaScriptMode(mobile.JavaScriptMode.unrestricted);
      await view.addJavaScriptChannel('DtvWebSource', onMessageReceived: (message) => unawaited(receive(message.message)));
      await view.setNavigationDelegate(mobile.NavigationDelegate(
        onPageStarted: (_) => execute(view.runJavaScript(bridge)),
        onProgress: (_) => execute(view.runJavaScript(bridge)),
        onPageFinished: (_) { execute(view.runJavaScript(bridge)); if (!loaded.isCompleted) loaded.complete(); },
        onNavigationRequest: (request) =>
            !request.isMainFrame || request.url == 'about:blank' || request.url.startsWith('data:text/html') ||
              source.address != null && const {'http', 'https'}.contains(Uri.tryParse(request.url)?.scheme)
              ? mobile.NavigationDecision.navigate : mobile.NavigationDecision.prevent,
      ));
      runScript = (code) { if (!closed) execute(view.runJavaScript(code)); };
      if (source.address case final address?) {
        await view.loadRequest(address);
      } else {
        await view.loadHtmlString(document);
      }
    }
    await loaded.future.timeout(const Duration(seconds: 6));
    runScript('''
      ${input.$3}
      dtvDiscover(${jsonEncode(job)}, value => {
        const out = JSON.stringify({ token: ${jsonEncode(token)}, action:'result', value });
        if (window.DtvWebSource) window.DtvWebSource.postMessage(out);
        else window.chrome?.webview?.postMessage(out);
      });
    ''');
    return await result.future.timeout(const Duration(seconds: 16));
  } finally {
    closed = true;
    await loading?.cancel();
    await messages?.cancel();
    if (windows != null) execute(windows.dispose());
    if (device != null) execute(device.removeJavaScriptChannel('DtvWebSource'));
  }
}
