import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/movie.dart';
import '../models/site.dart';
import '../services/hiker_rule_import.dart';
import '../services/episode_label.dart';
import '../services/hiker_service.dart';
import '../widgets/hiker_cover.dart';
import '../widgets/playback_line_picker.dart';
import '../widgets/zen_ui.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/favorite_button.dart';
import '../providers/android_tv_provider.dart';
import '../widgets/qr_input_panel.dart';
import '../widgets/tv_file_import.dart';
import '../widgets/remote_action.dart';
import '../services/qr_input_service.dart';
import 'play.dart';

Future<void> _openHiker(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

String _message(Object error) =>
    error is FormatException ? error.message : '小程序暂时无法访问，请检查网络或规则地址';

const _webView2DownloadPage = 'https://developer.microsoft.com/microsoft-edge/webview2/';

bool _needsWebView2(String message) =>
    Platform.isWindows && message.contains('WebView2 Runtime');

Future<void> _openWebView2DownloadPage() async {
  await launchUrl(
    Uri.parse(_webView2DownloadPage),
    mode: LaunchMode.externalApplication,
  );
}

Widget _hikerErrorMessage(String message) => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    Text(message, textAlign: TextAlign.center),
    if (_needsWebView2(message))
      TextButton.icon(
        onPressed: _openWebView2DownloadPage,
        icon: const Icon(LucideIcons.externalLink),
        label: const Text('打开微软 WebView2 下载页'),
      ),
  ],
);

class HikerSourcesPage extends ConsumerStatefulWidget {
  const HikerSourcesPage({super.key});

  @override
  ConsumerState<HikerSourcesPage> createState() => _HikerSourcesPageState();
}

class _HikerSourcesPageState extends ConsumerState<HikerSourcesPage> {
  bool _working = false;

  Future<void> _change(Future<String?> Function(HikerService) action) async {
    setState(() => _working = true);
    try {
      final message = await action(ref.read(hikerServiceProvider));
      if (mounted && message != null) _notify(message);
    } catch (error) {
      if (mounted) _notify(_message(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _notify(String message) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      action: _needsWebView2(message)
          ? SnackBarAction(
              label: '安装说明',
              onPressed: _openWebView2DownloadPage,
            )
          : null,
    ),
  );

  static String _imported(int count) =>
      count == 0 ? '这些小程序已导入' : '已导入 $count 个小程序';

  Future<void> _importText({required bool address}) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _HikerImportDialog(address: address),
    );
    if (value == null || !mounted) return;
    await _change(
      (service) async => _imported(await service.importText(value)),
    );
  }

  Future<void> _importFile() => _change((service) async {
    final files = await pickImportFiles(
      context,
      ref,
      extensions: const ['json', 'txt', 'rule', 'hiker'],
      maxBytes: HikerRuleImport.maxBytes,
      title: '导入海阔规则',
    );
    if (files.isEmpty) return null;
    final file = files.first;
    if (file.bytes.isEmpty) {
      throw const FormatException('请选择非空且不超过 8 MB 的规则文件');
    }
    return _imported(
      await service.importText(utf8.decode(file.bytes), local: true),
    );
  });

  Future<void> _remove(HikerSource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除「${source.name}」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _change((service) async {
      await service.remove(source);
      return null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(hikerSourcesProvider);
    final supported = HikerService.supported;
    final canImport = supported && !_working;
    return SourcePageShell(
      palette: SourcePalette.hiker,
      title: '海阔小程序',
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              SourceIntro(title: '小程序，大世界', icon: LucideIcons.layers,
                palette: SourcePalette.hiker,
                count: sources.value?.length,
                enabled: sources.value?.where((s) => s.enabled).length,
                description: supported ? '影视、短剧和电台都在这里。已启用的小程序会参与首页搜索，请导入你信任的规则。'
                  : '海阔小程序支持 Android、iOS 和 Windows。',
                actions: [
                  FilledButton.icon(
                    onPressed: canImport
                        ? () => _importText(address: false)
                        : null,
                    icon: const Icon(LucideIcons.clipboard),
                    label: const Text('口令导入'),
                  ),
                  OutlinedButton.icon(
                    onPressed: canImport ? _importFile : null,
                    icon: const Icon(LucideIcons.fileUp),
                    label: const Text('本地导入'),
                  ),
                  OutlinedButton.icon(
                    onPressed: canImport
                        ? () => _importText(address: true)
                        : null,
                    icon: const Icon(LucideIcons.link),
                    label: const Text('规则地址'),
                  ),
                ],
              ),
              if (_working) const LinearProgressIndicator(),
              sources.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) => ListTile(
                  title: _hikerErrorMessage(_message(error)),
                ),
                data: (items) => items.isEmpty
                    ? const ListTile(
                        leading: Icon(LucideIcons.layers),
                        title: Text('还没有小程序'),
                        subtitle: Text('导入后可在这里打开或停用'),
                      )
                    : Column(
                        children: [
                          for (final source in items)
                            Card(
                              margin: const EdgeInsets.only(top: 8),
                              clipBehavior: Clip.antiAlias,
                              child: SourceListTile(
                                leading: const SourceIcon(icon: LucideIcons.layers),
                                title: Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: source.rule['author'] is String
                                    ? Text(
                                        source.rule['author'] as String,
                                        maxLines: 1,
                                      )
                                    : null,
                                onTap: supported && source.enabled
                                    ? () => _openHiker(
                                        context,
                                        HikerBrowsePage(source: source),
                                      )
                                    : null,
                                actions: [
                                    Switch(
                                      value: source.enabled,
                                      onChanged: !canImport
                                          ? null
                                          : (enabled) =>
                                                _change((service) async {
                                                  await service.setEnabled(
                                                    source,
                                                    enabled,
                                                  );
                                                  return null;
                                                }),
                                    ),
                                    IconButton(
                                      tooltip: '删除小程序',
                                      onPressed: _working
                                          ? null
                                          : () => _remove(source),
                                      icon: const Icon(LucideIcons.trash2),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HikerImportDialog extends ConsumerStatefulWidget {
  const _HikerImportDialog({required this.address});
  final bool address;

  @override
  ConsumerState<_HikerImportDialog> createState() => _HikerImportDialogState();
}

class _HikerImportDialogState extends ConsumerState<_HikerImportDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isNotEmpty) Navigator.pop(context, text);
  }

  @override
  // TV: no autofocus on the field (keyboard pop + D-pad trap);
  // TvFirstFocus lands on the QR button instead.
  Widget build(BuildContext context) => TvFirstFocus(child: AlertDialog(
    title: Text(widget.address ? '规则地址' : '口令导入'),
    content: SizedBox(
      width: 440,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(
        controller: _controller,
        autofocus: !isTvMode(context, ref.watch(androidTvProvider).value ?? false),
        minLines: widget.address ? 1 : 3,
        maxLines: widget.address ? 1 : 7,
        onSubmitted: widget.address ? (_) => _submit() : null,
        decoration: InputDecoration(
          hintText: widget.address ? 'https://…' : '粘贴完整口令或分享文本',
          border: const OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      QrInputButton(
        title: widget.address ? '扫码填写规则地址' : '扫码填写口令',
        fields: [QrFormField(key: 'text', label: widget.address ? '规则地址' : '口令/分享文本', required: true, maxLength: 65536)],
        onValues: (values) {
          _controller.text = values['text'] ?? '';
          _submit();
        },
      ),
      ]),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('导入')),
    ],
  ));
}

class HikerBrowsePage extends ConsumerStatefulWidget {
  const HikerBrowsePage({super.key, required this.source, this.target});
  final HikerSource source;
  final String? target;

  @override
  ConsumerState<HikerBrowsePage> createState() => _HikerBrowsePageState();
}

class _HikerBrowsePageState extends ConsumerState<HikerBrowsePage> {
  final _query = TextEditingController();
  List<VideoDetail> _videos = [];
  List<HikerLink> _controls = [];
  String _keyword = '';
  String? _messageText;
  bool _loading = true;
  bool _more = false;
  int _page = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _load({bool next = false}) async {
    final page = next ? _page + 1 : 1;
    setState(() {
      _loading = true;
      _messageText = null;
      if (!next) {
        _videos = [];
        _controls = [];
        _more = false;
      }
    });
    try {
      final service = ref.read(hikerServiceProvider);
      final data = _keyword.isEmpty
          ? await service.browse(
              widget.source,
              page: page,
              target: widget.target,
            )
          : await service.searchPage(widget.source, _keyword, page: page);
      if (!mounted) return;
      final ids = _videos.map((item) => item.id).toSet();
      final added = data.videos.where((item) => ids.add(item.id)).toList();
      setState(() {
        _videos = [..._videos, ...added];
        if (!next) _controls = data.controls;
        _more = added.isNotEmpty;
        _page = page;
        _messageText = data.message;
      });
    } catch (error) {
      if (mounted) setState(() => _messageText = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _control(HikerLink link) async {
    setState(() => _loading = true);
    try {
      final target = await ref
          .read(hikerServiceProvider)
          .browseAction(widget.source, link.url);
      if (!mounted) return;
      if (target != null) {
        await _openHiker(
          context,
          HikerBrowsePage(source: widget.source, target: target),
        );
      } else {
        await _load();
      }
    } catch (error) {
      if (mounted) setState(() => _messageText = _message(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => SourcePageShell(
    title: widget.source.name,
    palette: SourcePalette.hiker,
    maxWidth: double.infinity,
    actions: [
        IconButton(
          tooltip: '刷新',
          onPressed: _loading ? null : _load,
          icon: const Icon(LucideIcons.refreshCw),
        ),
    ],
    body: CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          sliver: SliverToBoxAdapter(
            child: TextField(
              controller: _query,
              enabled: !_loading,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '在此小程序中搜索',
                prefixIcon: const Icon(LucideIcons.search),
                suffixIcon: _keyword.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '返回推荐',
                        icon: const Icon(LucideIcons.x),
                        onPressed: () {
                          _query.clear();
                          _keyword = '';
                          _load();
                        },
                      ),
              ),
              onSubmitted: (value) {
                _keyword = value.trim();
                _load();
              },
            ),
          ),
        ),
        if (_controls.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final link in _controls)
                    ActionChip(
                        label: Text(link.title),
                        onPressed: _loading ? null : () => _control(link),
                    ),
                ],
              ),
            ),
          ),
        if (_loading && _videos.isEmpty)
          const SliverToBoxAdapter(
            child: Center(child: CircularProgressIndicator()),
          ),
        if (!_loading && _videos.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: _messageText == null
                    ? Text(_keyword.isEmpty ? '暂无可显示的资源，试试站内搜索' : '未搜到相关资源')
                    : _hikerErrorMessage(_messageText!),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid.builder(
            itemCount: _videos.length,
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 160,
              mainAxisSpacing: 14,
              crossAxisSpacing: 12,
              childAspectRatio: 0.53,
            ),
            itemBuilder: (context, index) {
              final item = _videos[index];
              return MovieCard(
                movie: DoubanSubject(
                  id: '',
                  title: item.title,
                  cover: item.poster,
                  rate: '',
                ),
                subtitle: item.desc,
                cover: HikerCover(address: item.poster),
                onTap: () => _openHiker(
                  context,
                  HikerVideoPage(source: widget.source, video: item),
                ),
              );
            },
          ),
        ),
        if (_videos.isNotEmpty && (_loading || _more || _messageText != null))
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: _loading
                    ? const CircularProgressIndicator()
                    : _messageText != null
                    ? Text(_messageText!)
                    : TextButton(
                        onPressed: () => _load(next: true),
                        child: const Text('加载更多'),
                      ),
              ),
            ),
          ),
      ],
    ),
  );
}

class HikerVideoPage extends ConsumerStatefulWidget {
  const HikerVideoPage({super.key, required this.source, required this.video});
  final HikerSource source;
  final VideoDetail video;

  @override
  ConsumerState<HikerVideoPage> createState() => _HikerVideoPageState();
}

class _HikerVideoPageState extends ConsumerState<HikerVideoPage> {
  late Future<HikerDetail> _detail;
  int _selected = 0;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _detail = ref
        .read(hikerServiceProvider)
        .detail(widget.source, widget.video);
  }

  Future<void> _play(
    PlayGroup line,
    int index,
    Map<String, Map<String, String>> headers,
  ) async {
    setState(() => _opening = true);
    try {
      final service = ref.read(hikerServiceProvider);
      Future<HikerPlayback> resolve(int episode, {Uri? exclude}) {
        final target = line.urls[episode];
        return service.playback(
          widget.source, target, headers: headers[target] ?? const {}, exclude: exclude,
        );
      }
      final playback = await resolve(index);
      if (mounted) {
        await _openHiker(
          context,
          PlayPage(
            videoUrl: playback.url.toString(),
            title: widget.video.title,
            isLive: false,
            probeTvBoxMedia: true,
            httpHeaders: playback.headers,
            episodeTitles: line.titles,
            initialEpisode: index,
            resolveEpisode: resolve,
            resolveEpisodeFallback: (episode, failed) => resolve(episode, exclude: failed),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(
          content: _hikerErrorMessage(_message(error)),
        ));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => ZenScaffold(
    appBar: AppBar(
      title: Text(widget.video.title),
      actions: [
        FavoriteButton(
          favorite: Favorite(
            title: widget.video.title,
            sourceName: widget.source.name,
            cover: widget.video.poster,
            year: widget.video.year ?? '',
            totalEpisodes: 0,
            saveTime: 0,
            searchTitle: widget.video.title,
            kind: 'hiker',
            sourceId: widget.source.id,
            itemId: widget.video.id,
          ),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _detail,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _hikerErrorMessage(_message(snapshot.error!)),
                TextButton(
                  onPressed: () => setState(() {
                    _detail = ref
                        .read(hikerServiceProvider)
                        .detail(widget.source, widget.video);
                  }),
                  child: const Text('重试'),
                ),
              ],
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final detail = snapshot.data!;
        final selected = _selected < detail.lines.length ? _selected : 0;
        final line = detail.lines.isEmpty ? null : detail.lines[selected];
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.video.poster.isNotEmpty)
                  SizedBox(
                    width: 88,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: HikerCover(address: widget.video.poster),
                    ),
                  ),
                if (widget.video.poster.isNotEmpty) const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.video.title,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(widget.source.name),
                      if (detail.description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(detail.description),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (line == null && detail.content.isEmpty)
              const Text('此小程序暂未提供可播放的选集')
            else if (line != null) ...[
              PlaybackLinePicker(
                lines: detail.lines,
                selected: selected,
                onSelected: (index) => setState(() => _selected = index),
              ),
              const SizedBox(height: 14),
              if (_opening) const LinearProgressIndicator(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var index = 0; index < line.urls.length; index++)
                    OutlinedButton(
                      onPressed: _opening
                          ? null
                          : () => _play(line, index, detail.headers),
                      child: Text(episodeLabel(line.titles[index], index)),
                    ),
                ],
              ),
            ],
            for (final entry in detail.content)
              if (entry.target case final String target)
                ListTile(
                  title: Text(entry.text),
                  trailing: const Icon(LucideIcons.chevronRight),
                  onTap: () => _openHiker(context, HikerVideoPage(
                    source: widget.source,
                    video: VideoDetail(
                      id: target,
                      title: entry.text,
                      poster: '',
                      playGroups: const [],
                      source: widget.source.id,
                      sourceName: widget.source.name,
                      isHiker: true,
                    ),
                  )),
                )
              else if (entry.image.isNotEmpty)
                HikerCover(address: entry.image, reader: true)
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SelectableText(entry.text),
                ),
          ],
        );
      },
    ),
  );
}
