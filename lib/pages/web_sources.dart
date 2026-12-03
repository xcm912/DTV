import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:webview_flutter/webview_flutter.dart' as mobile;
import 'package:webview_windows/webview_windows.dart' as desktop;

import '../services/hiker_http.dart';
import '../services/web_source_service.dart';
import '../widgets/zen_ui.dart';
import 'play.dart';

class WebSourcesPage extends StatefulWidget {
  const WebSourcesPage({super.key});

  @override
  State<WebSourcesPage> createState() => _WebSourcesPageState();
}

class _WebSourcesPageState extends State<WebSourcesPage> {
  final _service = WebSourceService();
  late Future<List<WebSource>> _sources = _service.sources();
  bool _busy = false;

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) setState(() => _sources = _service.sources());
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(error is FormatException ? error.message : '网页源保存失败'),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() => _change(() async {
    final file = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'HTML', extensions: ['html', 'htm'],
        uniformTypeIdentifiers: ['public.html'], mimeTypes: ['text/html']),
    ]);
    if (file == null) return;
    if (await file.length() > WebSourceService.maxBytes) {
      throw const FormatException('请选择不超过 2 MB 的 HTML 文件');
    }
    await _service.add(await file.readAsBytes());
  });

  @override
  Widget build(BuildContext context) => ZenScaffold(
    appBar: AppBar(title: const Text('网页源'), actions: [
      IconButton(onPressed: _busy ? null : _import, icon: const Icon(LucideIcons.filePlus), tooltip: '导入 HTML'),
    ]),
    body: FutureBuilder(
      future: _sources,
      builder: (context, snapshot) {
        final sources = snapshot.data;
        if (snapshot.hasError) return const Center(child: Text('无法读取网页源'));
        if (sources == null) return const Center(child: CircularProgressIndicator());
        if (sources.isEmpty) {
          return Center(child: TextButton.icon(
            onPressed: _busy ? null : _import,
            icon: const Icon(LucideIcons.filePlus), label: const Text('导入 HTML'),
          ));
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final source in sources)
              ListTile(
                leading: const Icon(LucideIcons.globe),
                title: Text(source.title),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(builder: (_) => _WebSourceView(source, _service)),
                ),
                trailing: IconButton(
                  tooltip: '删除网页源', icon: const Icon(LucideIcons.trash2),
                  onPressed: _busy ? null : () => _change(() async {
                    final remove = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: Text('删除 ${source.title}？'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
                          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
                        ],
                      ),
                    );
                    if (remove == true) await _service.remove(source);
                  }),
                ),
              ),
          ],
        );
      },
    ),
  );
}

class _WebSourceView extends StatefulWidget {
  const _WebSourceView(this.source, this.service);
  final WebSource source;
  final WebSourceService service;

  @override
  State<_WebSourceView> createState() => _WebSourceViewState();
}

class _WebSourceViewState extends State<_WebSourceView> {
  late final String _token;
  mobile.WebViewController? _mobile;
  desktop.WebviewController? _desktop;
  StreamSubscription<dynamic>? _messages;
  Future<void> _storageWrites = Future.value();
  Widget? _view;
  String? _error;
  int _inFlight = 0;

  @override
  void initState() {
    super.initState();
    final random = Random.secure();
    _token = base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final sdk = await rootBundle.loadString('assets/web_source_sdk.js');
      final storage = await widget.service.storage(widget.source);
      if (!mounted) return;
      final document = WebSourceService.prepare(widget.source.content, sdk, _token, storage);
      if (Platform.isAndroid || Platform.isIOS) {
        final controller = mobile.WebViewController();
        _mobile = controller;
        await controller.setJavaScriptMode(mobile.JavaScriptMode.unrestricted);
        await controller.addJavaScriptChannel('DtvWebSource', onMessageReceived: (message) {
          unawaited(_receive(message.message));
        });
        await controller.setNavigationDelegate(mobile.NavigationDelegate(
          onNavigationRequest: (request) =>
              !request.isMainFrame || request.url == 'about:blank' || request.url.startsWith('data:text/html')
              ? mobile.NavigationDecision.navigate : mobile.NavigationDecision.prevent,
        ));
        if (!mounted) return;
        await controller.loadHtmlString(document);
        if (mounted) setState(() => _view = mobile.WebViewWidget(controller: controller));
      } else if (Platform.isWindows) {
        final controller = desktop.WebviewController();
        _desktop = controller;
        await controller.initialize();
        if (!mounted) return;
        _messages = controller.webMessage.listen((message) => unawaited(_receive(message)));
        await controller.setPopupWindowPolicy(desktop.WebviewPopupWindowPolicy.deny);
        await controller.loadStringContent(document);
        if (mounted) setState(() => _view = desktop.Webview(controller));
      } else if (mounted) {
        setState(() => _error = '当前平台无法打开网页源');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '网页源运行组件启动失败');
    }
  }

  Future<void> _receive(Object? message) async {
    if (message is! String || message.length > 256 * 1024 || !mounted) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(message);
    } on FormatException {
      return;
    }
    if (decoded is! Map || decoded['token'] != _token ||
        decoded['id'] is! int || decoded['args'] is! Map) {
      return;
    }
    final id = decoded['id'] as int;
    final args = decoded['args'] as Map;
    final reply = <String, Object?>{};
    if (_inFlight >= 32) {
      reply['error'] = '网页请求过多';
    } else {
      _inFlight++;
      try {
        switch (decoded['action']) {
          case 'req':
            reply['value'] = await WebSourceService.request(args['url'], args['options']);
          case 'store':
            final job = _storageWrites.then((_) => widget.service.store(widget.source, args['key'], args['value']));
            _storageWrites = job.then<void>((_) {}, onError: (Object _, StackTrace _) {});
            await job;
          case 'play':
            final uri = HikerHttp.url(args['url']);
            if (uri == null) throw const FormatException('网页未返回可播放的 HTTP(S) 地址');
            if (!mounted) return;
            final title = args['title'];
            unawaited(Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => PlayPage(
              videoUrl: uri.toString(),
              title: title is String && title.isNotEmpty ? title : widget.source.title,
              isLive: false, httpHeaders: HikerHttp.headers(args['headers']),
            ))));
          default:
            reply['error'] = '网页源接口暂不支持';
        }
      } catch (error) {
        reply['error'] = error is FormatException ? error.message : '网页请求失败';
      } finally {
        _inFlight--;
      }
    }
    if (!mounted) return;
    final script = 'window.__dtvWebReply?.($id,${jsonEncode(reply)});';
    try {
      if (_mobile case final controller?) await controller.runJavaScript(script);
      if (_desktop case final controller?) await controller.executeScript(script);
    } catch (_) {
      // The source may have closed before the network reply arrived.
    }
  }

  @override
  void dispose() {
    unawaited(_messages?.cancel());
    unawaited(_desktop?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.source.title)),
    body: _view ?? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)),
  );
}
