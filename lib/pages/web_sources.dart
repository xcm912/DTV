import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart' show getSaveLocation;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:webview_flutter/webview_flutter.dart' as mobile;
import 'package:webview_windows/webview_windows.dart' as desktop;

import '../services/crash_log.dart';
import '../services/hiker_http.dart';
import '../services/media_server_proxy.dart';
import '../services/web_source_discovery.dart';
import '../services/web_source_service.dart';
import '../models/site.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/favorite_button.dart';
import '../widgets/qr_input_panel.dart';
import '../widgets/tv_file_import.dart';
import '../services/qr_input_service.dart';
import 'play.dart';

class WebSourcesPage extends ConsumerStatefulWidget {
  const WebSourcesPage({super.key, this.manage = false});
  final bool manage;

  @override
  ConsumerState<WebSourcesPage> createState() => _WebSourcesPageState();
}

class _WebSourcesPageState extends ConsumerState<WebSourcesPage> {
  WebSourceService get _service => ref.read(webSourceServiceProvider);
  bool _busy = false;

  Future<void> _change(Future<void> Function() action,
      {String? success}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (success != null && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(success)));
      }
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
    final files = await pickImportFiles(
      context,
      ref,
      extensions: const ['html', 'htm', 'json'],
      maxBytes: WebSourceService.maxBundleBytes,
      title: '导入网页源',
    );
    if (files.isEmpty) return;
    final file = files.first;
    final isBundle = file.name.toLowerCase().endsWith('.json');
    if (file.bytes.length >
        (isBundle ? WebSourceService.maxBundleBytes : WebSourceService.maxBytes)) {
      throw FormatException(isBundle ? '网页源清单不能超过 16 MB' : '请选择不超过 2 MB 的 HTML 文件');
    }
    if (isBundle) {
      await _importBundle(utf8.decode(file.bytes));
    } else {
      await _service.add(file.bytes);
    }
  });

  Future<void> _importBundle(String content) async {
    if (utf8.encode(content).length > WebSourceService.maxBundleBytes) {
      throw const FormatException('网页源清单不能超过 16 MB');
    }
    final rows = jsonDecode(content);
    if (rows is! List || rows.length > 100 || rows.any((row) => row is! Map)) {
      throw const FormatException('网页源清单格式无效');
    }
    for (final row in rows.cast<Map>()) {
      final address = row['url'];
      final title = row['title'] is String ? row['title'] as String : null;
      final content = row['html'];
      final WebSource source;
      if (address is String) {
        source = await _service.addOnline(address, title: title);
      } else if (content is String) {
        source = await _service.add(utf8.encode(content));
      } else {
        continue;
      }
      await _service.update(source, title: title, enabled: row['enabled'] != false);
    }
  }

  Future<void> _edit([WebSource? source]) async {
    var title = source?.title ?? '';
    var address = source?.address?.toString() ?? '';
    final editAddress = source == null || source.address != null;
    final selection = await showDialog<(String, String)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(source == null ? '添加网页源' : '编辑网页源'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextFormField(initialValue: title, onChanged: (value) => title = value,
            decoration: const InputDecoration(labelText: '名称')),
          if (editAddress) TextFormField(initialValue: address, onChanged: (value) => address = value, keyboardType: TextInputType.url,
            decoration: const InputDecoration(labelText: '网页地址')),
          const SizedBox(height: 12),
          QrInputButton(
            title: '扫码填写网页源',
            fields: const [QrFormField(key: 'title', label: '名称'), QrFormField(key: 'address', label: '网页地址', required: true)],
            onValues: (values) => Navigator.pop(context, (values['title'] ?? '', values['address'] ?? '')),
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, (title, address)), child: const Text('保存')),
        ],
      ),
    );
    if (selection == null || !mounted) return;
    await _change(() async {
      if (source == null) {
        await _service.addOnline(selection.$2, title: selection.$1);
      } else {
        await _service.update(source, title: selection.$1, url: editAddress ? selection.$2 : null);
      }
    }, success: source == null ? '网页源已添加' : '网页源已保存');
  }

  Future<void> _batch() async {
    var input = '';
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('批量添加'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(onChanged: (value) => input = value, maxLines: 7,
            decoration: const InputDecoration(hintText: '每行一个网址、名称|网址，或粘贴导出的清单')),
          const SizedBox(height: 12),
          QrInputButton(
            title: '扫码批量添加',
            fields: const [QrFormField(key: 'input', label: '网址清单（每行一个）', required: true, maxLength: 65536)],
            onValues: (values) => Navigator.pop(context, values['input'] ?? ''),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, input), child: const Text('添加')),
        ],
      ),
    );
    if (value == null || !mounted) return;
    await _change(() async {
      if (value.trimLeft().startsWith('[')) {
        await _importBundle(value);
        return;
      }
      final lines = const LineSplitter().convert(value).map((line) => line.trim()).where((line) => line.isNotEmpty).take(100);
      for (final line in lines) {
        final separator = line.indexOf('|');
        await _service.addOnline(
          separator < 0 ? line : line.substring(separator + 1),
          title: separator < 0 ? null : line.substring(0, separator),
        );
      }
    });
  }

  Future<void> _export(List<WebSource> sources) => _change(() async {
    if (sources.length > 100) throw const FormatException('清单最多可导出 100 条网页源');
    final data = jsonEncode(sources.map((s) => s.toJson(withContent: true)).toList());
    if (utf8.encode(data).length > WebSourceService.maxBundleBytes) {
      throw const FormatException('网页源清单不能超过 16 MB');
    }
    if (Platform.isAndroid || Platform.isIOS) {
      await Clipboard.setData(ClipboardData(text: data));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('网页源清单已复制')));
      return;
    }
    final file = await getSaveLocation(suggestedName: 'DTV-网页源.json');
    if (file == null) return;
    await File(file.path).writeAsString(data);
  });

  void _open(WebSource source) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => WebSourceViewPage(source, _service)));
  }

  @override
  Widget build(BuildContext context) => SourcePageShell(
    title: widget.manage ? '管理网页源' : '网页源',
    palette: SourcePalette.web,
    body: ref.watch(webSourcesProvider).when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => const Center(child: Text('无法读取网页源')),
      data: (sources) => Column(
          children: [
            Expanded(child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: SourceIntro(title: '常用网页，随手打开', icon: LucideIcons.globe,
                palette: SourcePalette.web,
                description: '连接喜欢的音乐与影视网站。已启用的网页源会参与首页搜索。',
                count: sources.length, enabled: sources.where((s) => s.enabled).length,
                actions: [if (!widget.manage) OutlinedButton.icon(
                  icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const WebSourcesPage(manage: true)),
                  ),
                  label: const Text('管理网页源'),
                )],
              )),
              for (final source in sources.where((s) => widget.manage || s.enabled))
              Card(child: SourceListTile(
                leading: widget.manage ? PopupMenuButton<int>(
                  tooltip: '调整顺序', icon: const Icon(LucideIcons.arrowDownUp),
                  onSelected: (offset) => _change(() => _service.move(source, offset)),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: -1, child: Text('上移')),
                    PopupMenuItem(value: 1, child: Text('下移')),
                  ],
                ) : const SourceIcon(icon: LucideIcons.globe),
                title: Text(source.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(source.location, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: source.enabled ? () => _open(source) : null,
                actions: !widget.manage ? const [Icon(LucideIcons.chevronRight)] : [
                  Switch(value: source.enabled, onChanged: _busy ? null : (value) => _change(() => _service.update(source, enabled: value))),
                  IconButton(tooltip: '编辑', icon: const Icon(LucideIcons.pencil, size: 18), onPressed: _busy ? null : () => _edit(source)),
                  IconButton(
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
                ],
              )),
              ],
            )),
            if (widget.manage) SafeArea(top: false, child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                OutlinedButton(onPressed: _busy ? null : () => _edit(), child: const Text('添加源')),
                OutlinedButton(onPressed: _busy ? null : _import, child: const Text('导入 HTML')),
                OutlinedButton(onPressed: _busy ? null : _batch, child: const Text('批量添加')),
                OutlinedButton(onPressed: _busy || sources.isEmpty ? null : () => _export(sources), child: const Text('导出')),
              ]),
            )),
          ],
      ),
    ),
  );
}

class WebSourceViewPage extends StatefulWidget {
  const WebSourceViewPage(this.source, this.service, {super.key});
  final WebSource source;
  final WebSourceService service;

  @override
  State<WebSourceViewPage> createState() => _WebSourceViewPageState();
}

class _WebSourceViewPageState extends State<WebSourceViewPage> {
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
      final bridge = WebSourceService.bootstrap(sdk, _token, storage, online: widget.source.address != null);
      String? document;
      if (widget.source.address == null) {
        final content = await widget.service.document(widget.source);
        document = WebSourceService.prepare(content, sdk, _token, storage, base: widget.source.address);
      }
      if (!mounted) return;
      if (Platform.isAndroid || Platform.isIOS) {
        final controller = await createWebSourceController();
        _mobile = controller;
        await controller.setJavaScriptMode(mobile.JavaScriptMode.unrestricted);
        await controller.addJavaScriptChannel('DtvWebSource', onMessageReceived: (message) {
          unawaited(_receive(message.message));
        });
        await controller.setNavigationDelegate(mobile.NavigationDelegate(
          onPageStarted: (_) => unawaited(controller.runJavaScript(bridge).catchError((Object _) {})),
          onProgress: (_) => unawaited(controller.runJavaScript(bridge).catchError((Object _) {})),
          onPageFinished: (_) => unawaited(controller.runJavaScript(bridge).catchError((Object _) {})),
          onNavigationRequest: (request) =>
              !request.isMainFrame ||
                  request.url == 'about:blank' ||
                  request.url.startsWith('data:text/html') ||
                  widget.source.address != null && HikerHttp.url(request.url) != null
              ? mobile.NavigationDecision.navigate : mobile.NavigationDecision.prevent,
        ));
        if (!mounted) return;
        if (document != null) {
          await controller.loadHtmlString(document);
        } else {
          await controller.loadRequest(widget.source.address!);
        }
        if (mounted) setState(() => _view = mobile.WebViewWidget(controller: controller));
      } else if (Platform.isWindows) {
        final controller = desktop.WebviewController();
        _desktop = controller;
        await controller.initialize();
        if (!mounted) return;
        _messages = controller.webMessage.listen((message) => unawaited(_receive(message)));
        await controller.setPopupWindowPolicy(desktop.WebviewPopupWindowPolicy.deny);
        await controller.addScriptToExecuteOnDocumentCreated(bridge);
        if (document != null) {
          await controller.loadStringContent(document);
        } else {
          await controller.loadUrl(widget.source.address.toString());
        }
        if (mounted) setState(() => _view = desktop.Webview(controller));
      } else if (mounted) {
        setState(() => _error = '当前平台无法打开网页源');
      }
    } catch (_) {
      if (mounted) setState(() => _error = '网页源运行组件启动失败');
    }
  }

  /// A playable HTTP(S) URI for a fm.play address. Some web
  /// sources push a data: DASH MPD / HLS playlist instead of a
  /// URL (bili-1k4.pages.dev builds the MPD in-page); host that
  /// manifest on the loopback relay so the native player can
  /// open it. blob:/other data: cannot leave the page.
  Future<Uri?> _playableUri(Object? value) async {
    final http = HikerHttp.url(value, widget.source.address);
    if (http != null) return http;
    if (value is! String || value.length > 3 * 1024 * 1024) return null;
    final match = RegExp(
      r'^data:(application/dash\+xml|application/vnd\.apple\.mpegurl|application/x-mpegurl)(;charset=[^;,]+)?(;base64)?,(.*)$',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(value.trim());
    if (match == null) return null;
    final isDash = match.group(1)!.toLowerCase().contains('dash');
    final List<int> bytes;
    try {
      bytes = match.group(3) != null
          ? base64Decode(match.group(4)!.replaceAll(RegExp(r'\s'), ''))
          : utf8.encode(Uri.decodeComponent(match.group(4)!));
    } on FormatException {
      return null;
    }
    if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) return null;
    final text = utf8.decode(bytes, allowMalformed: true);
    if (isDash ? !text.contains('<MPD') : !text.contains('#EXTM3U')) {
      return null;
    }
    return MediaServerProxy.openContent(
      bytes,
      name: isDash ? 'manifest.mpd' : 'playlist.m3u8',
      contentType: isDash
          ? 'application/dash+xml'
          : 'application/vnd.apple.mpegurl',
    );
  }

  Future<void> _receive(Object? message) async {
    // data: DASH manifests plus an episode list exceed
    // 256KB easily; the old cap silently dropped the play
    // push (phone/iPad: no playable address, then the page
    // fell back to its unsupported-multi-episode toast).
    if (message is! String || message.length > 8 * 1024 * 1024 || !mounted) return;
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
            reply['value'] = await WebSourceService.request(args['url'], args['options'], base: widget.source.address);
          case 'store':
            final job = _storageWrites.then((_) => widget.service.store(widget.source, args['key'], args['value']));
            _storageWrites = job.then<void>((_) {}, onError: (Object _, StackTrace _) {});
            await job;
          case 'play':
            final uri = await _playableUri(args['url']);
            if (uri == null) {
              final raw = args['url'];
              final scheme = raw is String
                  ? Uri.tryParse(raw.trim())?.scheme ?? ''
                  : '';
              throw FormatException(scheme.isEmpty || scheme == 'http' || scheme == 'https'
                  ? '网页未返回可播放的 HTTP(S) 地址'
                  : '网页推给播放器的是 $scheme: 地址，软件播放器无法直接打开（需 HTTP 直链或 DASH/HLS 清单）');
            }
            if (!mounted) return;
            final title = args['title'];
            // Optional episode list from the page script:
            // episodes: [{url, title, headers}], index: n.
            // With it, finishing one auto-plays the next like
            // every other source; without it, single play.
            final rawEpisodes = args['episodes'];
            final episodes = <({Uri url, String title, Map<String, String> headers})>[];
            if (rawEpisodes is List) {
              for (final raw in rawEpisodes.take(2000)) {
                if (raw is! Map) continue;
                final episodeUrl = await _playableUri(raw['url']);
                if (episodeUrl == null) continue;
                final episodeTitle = raw['title'];
                episodes.add((
                  url: episodeUrl,
                  title: episodeTitle is String && episodeTitle.isNotEmpty
                      ? episodeTitle
                      : '第${episodes.length + 1}集',
                  headers: HikerHttp.headers(raw['headers']),
                ));
              }
            }
            final rawIndex = args['index'];
            var initial = rawIndex is int ? rawIndex : 0;
            if (initial < 0 || initial >= episodes.length) {
              initial = episodes.indexWhere((e) => e.url == uri);
              if (initial < 0) initial = 0;
            }
            if (!mounted) return;
            // Breadcrumb before the native player opens a
            // relay-hosted DASH manifest: Win spun then
            // crashed (Jason 2027-01-02) with nothing logged.
            CrashLog.recordSync(
              'web play open ${uri.path} episodes=${episodes.length} index=$initial',
            );
            unawaited(Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => PlayPage(
              videoUrl: uri.toString(),
              title: title is String && title.isNotEmpty ? title : widget.source.title,
              isLive: false, httpHeaders: HikerHttp.headers(args['headers']),
              episodeTitles: episodes.map((e) => e.title).toList(),
              initialEpisode: initial,
              autoFullscreen: args['fullscreen'] == true,
              initialPosition: args['position'] is num &&
                      (args['position'] as num) > 0
                  ? (args['position'] as num).toDouble()
                  : null,
              resolveEpisode: episodes.length > 1
                  ? (index) async => (url: episodes[index].url, headers: episodes[index].headers)
                  : null,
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
    appBar: AppBar(
      title: Text(widget.source.title),
      actions: [
        FavoriteButton(
          favorite: Favorite(
            title: widget.source.title,
            sourceName: '网页源',
            cover: '',
            year: '',
            totalEpisodes: 0,
            saveTime: 0,
            searchTitle: widget.source.title,
            kind: 'web',
            sourceId: widget.source.id,
            itemId: widget.source.id,
          ),
        ),
      ],
    ),
    body: _view ?? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!)),
  );
}
