import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/site.dart';
import '../models/movie.dart';
import '../services/tvbox_service.dart';
import '../providers/android_tv_provider.dart';
import '../services/catpaw_service.dart';
import '../services/episode_label.dart';
import '../services/qr_input_service.dart';
import '../services/windows_file_picker.dart';
import '../widgets/qr_input_panel.dart';
import '../widgets/playback_line_picker.dart';
import '../widgets/zen_ui.dart';
import '../widgets/remote_action.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/favorite_button.dart';
import '../widgets/friendly_error.dart';
import '../widgets/tv_file_import.dart';
import 'hiker.dart';
import 'iduanju.dart';
import 'play.dart';
import 'web_sources.dart';
import 'catpaw.dart';
import 'media_servers.dart';

class EnhancedSourcesPage extends StatelessWidget {
  const EnhancedSourcesPage({super.key});

  @override
  Widget build(BuildContext context) => SourcePageShell(
    title: '增强功能',
    palette: SourcePalette.overview,
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const SourceIntro(
          title: '更多内容，一个入口',
          description: '连接你喜欢的站点和小程序，在首页一起搜索、发现和播放。',
          icon: LucideIcons.sparkles,
          palette: SourcePalette.overview,
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.fileCode,
              palette: SourcePalette.tvBox,
            ),
            title: const Text('TVBox 站源'),
            subtitle: const Text('导入 Python 站源，扩展影视资源'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const TvBoxSourcesPage()),
          ),
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.layers,
              palette: SourcePalette.hiker,
            ),
            title: const Text('海阔小程序'),
            subtitle: const Text('影视、短剧与电台，随时探索'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const HikerSourcesPage()),
          ),
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.fileCode,
              palette: SourcePalette.tvBox,
            ),
            title: const Text('猫爪js源'),
            subtitle: const Text('导入 JS 影视源，搜索、分类与播放'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const CatPawSourcesPage()),
          ),
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.package,
              palette: SourcePalette.iduanju,
            ),
            title: const Text('iDuanJu 源'),
            subtitle: const Text('安装插件、订阅目录与阅读'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const IduanJuSourcesPage()),
          ),
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.folderOpen,
              palette: SourcePalette.webdav,
            ),
            title: const Text('WebDAV'),
            subtitle: const Text('登录服务器 WebDAV，看影视、照片和音乐'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const WebDavSourcesPage()),
          ),
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.clapperboard,
              palette: SourcePalette.emby,
            ),
            title: const Text('Emby 影音库'),
            subtitle: const Text('登录 Emby 服务器，浏览并播放影音库'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const EmbySourcesPage()),
          ),
        ),
        Card(
          child: ListTile(
            leading: const SourceIcon(
              icon: LucideIcons.globe,
              palette: SourcePalette.web,
            ),
            title: const Text('网页源'),
            subtitle: const Text('收藏常用网站，连接音乐和视频'),
            trailing: const Icon(LucideIcons.chevronRight),
            onTap: () => _open(context, const WebSourcesPage()),
          ),
        ),
      ],
    ),
  );
}

class TvBoxSourcesPage extends ConsumerStatefulWidget {
  const TvBoxSourcesPage({super.key});

  @override
  ConsumerState<TvBoxSourcesPage> createState() => _TvBoxSourcesPageState();
}

class _TvBoxSourcesPageState extends ConsumerState<TvBoxSourcesPage> {
  bool _saving = false;
  String? _error;
  String? _progress;

  Future<void> _change(Future<void> Function() action) async {
    if (_saving) return; //防重入：添加进行中忽略重复点击
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _progress = null;
        });
      }
    }
  }

  Future<void> _import() => _change(() async {
    // Windows: isolated STA subprocess dialog (see WindowsFilePicker);
    // the in-process IFileDialog could hide behind the window or
    // deadlock after repeated calls, freezing the app. Other
    // platforms keep file_selector. Both paths multi-select so a
    // batch of sources needs one dialog, not one per file.
    final picked = <({String filename, List<int> bytes})>[];
    if (Platform.isWindows) {
      final paths = await WindowsFilePicker.pickFiles(
        extensions: const ['py'],
        title: '导入 TVBox Python 站源（可多选）',
      );
      if (paths == null || !mounted) return;
      for (final path in paths) {
        final file = File(path);
        picked.add((
          filename: path.split(RegExp(r'[/\\]')).last,
          bytes: await file.readAsBytes(),
        ));
      }
    } else {
      // TV: in-app file browser — the system document picker crashes
      // boxes without a file manager. Other platforms keep the system
      // picker with readable failures.
      final files = await pickImportFiles(
        context,
        ref,
        extensions: const ['py'],
        maxBytes: TvBoxService.maxScriptSize,
        multiple: true,
        title: '导入 TVBox Python 站源',
      );
      if (files.isEmpty || !mounted) return;
      for (final file in files) {
        picked.add((filename: file.name, bytes: file.bytes));
      }
    }
    if (!mounted || picked.isEmpty) return;
    final result = await ref
        .read(tvBoxServiceProvider)
        .addMany(
          [
            for (final entry in picked)
              (
                filename: entry.filename,
                bytes: Uint8List.fromList(entry.bytes),
              ),
          ],
          onProgress: (done, total) {
            if (mounted) {
              setState(() => _progress = '正在导入 $done/$total…');
            }
          },
        );
    if (!mounted) return;
    if (result.errors.isNotEmpty) {
      setState(
        () => _error =
            '已导入 ${result.added} 个，${result.errors.length} 个失败：\n${result.errors.join('\n')}',
      );
    } else if (result.added > 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已导入 ${result.added} 个站源'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  });

  void _addOnline() {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    String? error;
    var saving = false;

    Future<String?> submit(String name, String url) async {
      try {
        await ref
            .read(tvBoxServiceProvider)
            .addOnline(url, name: name.isEmpty ? null : name);
        return null;
      } catch (failure) {
        return _message(failure);
      }
    }

    showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('在线添加站源'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: urlController,
                  decoration: InputDecoration(
                    labelText: 'py 在线源链接',
                    hintText: 'https://…/source.py',
                    errorText: error,
                  ),
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: '名称（可选）'),
                  maxLength: 80,
                ),
                const SizedBox(height: 4),
                Text(
                  '只导入你信任的源：在线 py 文件会在本机运行。',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QrInputPanel(
                      title: '在线添加站源',
                      fields: const [
                        QrFormField(
                          key: 'url',
                          label: 'py 在线源链接',
                          hint: 'https://…/source.py',
                          required: true,
                        ),
                        QrFormField(
                          key: 'name',
                          label: '名称（可选）',
                          maxLength: 80,
                        ),
                      ],
                      onSubmit: (values) async {
                        final failure = await submit(
                          values['name'] ?? '',
                          values['url'] ?? '',
                        );
                        if (failure == null && mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text('已通过手机扫码添加在线站源'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                          Future<void>.delayed(
                            const Duration(milliseconds: 400),
                            () {
                              if (context.mounted) Navigator.pop(context);
                            },
                          );
                        }
                        return failure;
                      },
                      onSuccess: () {},
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '遥控器输入不方便？\n用手机扫左侧二维码，在手机上粘贴在线源链接，点添加后这里会自动下载并导入。',
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.6,
                            color: Theme.of(context).colorScheme.secondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      final failure = await submit(
                        nameController.text.trim(),
                        urlController.text.trim(),
                      );
                      if (!context.mounted) return;
                      if (failure == null) {
                        Navigator.pop(context);
                      } else {
                        setDialogState(() {
                          saving = false;
                          error = failure;
                        });
                      }
                    },
              child: Text(saving ? '下载中…' : '添加'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(TvBoxSource source) async {
    var name = source.name;
    final edited = await showDialog<String>(
      context: context,
      // TV: no field autofocus (keyboard pop + D-pad trap);
      // TvFirstFocus lands on the QR button instead.
      builder: (context) => TvFirstFocus(child: AlertDialog(
        title: const Text('重命名站源'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(
            initialValue: name,
            autofocus: !isTvMode(context, ref.read(androidTvProvider).value ?? false),
            maxLength: 80,
            onChanged: (value) => name = value,
          ),
          const SizedBox(height: 12),
          QrInputButton(
            title: '扫码填写名称',
            fields: const [QrFormField(key: 'name', label: '名称', required: true, maxLength: 80)],
            onValues: (values) => Navigator.pop(context, values['name'] ?? ''),
          ),
        ]),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, name),
            child: const Text('保存'),
          ),
        ],
      )),
    );
    if (edited != null && mounted) {
      await _change(
        () => ref
            .read(tvBoxServiceProvider)
            .update(source.copyWith(name: edited)),
      );
    }
  }

  Future<void> _delete(TvBoxSource source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除 ${source.name}？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _change(() => ref.read(tvBoxServiceProvider).remove(source));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(tvBoxSourcesProvider);
    return SourcePageShell(
      palette: SourcePalette.tvBox,
      title: 'TVBox 站源',
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SourceIntro(
            title: '你的影视站源',
            icon: LucideIcons.fileCode,
            palette: SourcePalette.tvBox,
            count: sources.value?.length,
            enabled: sources.value?.where((s) => s.enabled).length,
            description: TvBoxService.supported
                ? '已启用的站源会参与首页搜索。导入你信任的 Python 站源，开始探索。'
                : 'TVBox Python 站源支持 Android、iOS 和 Windows。',
            actions: [
              FilledButton.icon(
                onPressed: _saving || !TvBoxService.supported ? null : _import,
                icon: const Icon(LucideIcons.plus),
                label: const Text('导入 .py 文件（可多选）'),
              ),
              OutlinedButton.icon(
                onPressed: _saving || !TvBoxService.supported
                    ? null
                    : _addOnline,
                icon: const Icon(LucideIcons.link),
                label: const Text('在线添加'),
              ),
            ],
          ),
          if (_saving) const LinearProgressIndicator(),
          if (_progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_progress!),
            ),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ...sources.when(
            loading: () => [const Center(child: CircularProgressIndicator())],
            error: (error, _) => [Text(_message(error))],
            data: (items) => items.isEmpty
                ? [const ListTile(title: Text('还没有 TVBox 站源'))]
                : [
                    for (final source in items)
                      Card(
                        child: SourceListTile(
                          leading: const SourceIcon(icon: LucideIcons.fileCode),
                          title: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            source.filename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: _saving || !source.enabled
                              ? null
                              : () => _open(
                                  context,
                                  TvBoxBrowsePage(source: source),
                                ),
                          actions: [
                            OutlinedButton(
                              onPressed: _saving || !source.enabled
                                  ? null
                                  : () => _open(
                                      context,
                                      TvBoxBrowsePage(source: source),
                                    ),
                              child: const Text('进入'),
                            ),
                            PopupMenuButton<String>(
                              enabled: !_saving,
                              onSelected: (action) => switch (action) {
                                'rename' => _rename(source),
                                'delete' => _delete(source),
                                _ => _change(
                                  () => ref
                                      .read(tvBoxServiceProvider)
                                      .update(
                                        source.copyWith(
                                          enabled: !source.enabled,
                                        ),
                                      ),
                                ),
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: 'toggle',
                                  child: Text(source.enabled ? '停用' : '启用'),
                                ),
                                const PopupMenuItem(
                                  value: 'rename',
                                  child: Text('重命名'),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
          ),
        ],
      ),
    );
  }
}

class TvBoxBrowsePage extends ConsumerStatefulWidget {
  const TvBoxBrowsePage({super.key, required this.source, this.catPaw = false});
  final TvBoxSource source;
  final bool catPaw;

  @override
  ConsumerState<TvBoxBrowsePage> createState() => _TvBoxBrowsePageState();
}

class _TvBoxBrowsePageState extends ConsumerState<TvBoxBrowsePage> {
  TvBoxService get _service => widget.catPaw
      ? ref.read(catPawServiceProvider)
      : ref.read(tvBoxServiceProvider);
  final _query = TextEditingController();
  final _filters = <String, String>{};
  Map<String, dynamic>? _home;
  List<VideoDetail> _videos = [];
  String? _category;
  String _search = '';
  String? _error;
  String? _emptyMessage;
  int _page = 1;
  bool _hasMore = false;
  bool _loading = true;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load(1);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _load(int page, {bool refreshCatalog = false}) async {
    final request = ++_request;
    final service = _service;
    final source = widget.source;
    final query = _search;
    final category = _category;
    final recommended = query.isEmpty && category == null;
    setState(() {
      _loading = true;
      _error = null;
      _videos = [];
      _page = page;
    });
    try {
      late final Map<String, dynamic> data;
      if (query.isNotEmpty) {
        data = await service.browse(source, 'search', [query, false, '$page']);
      } else if (category != null) {
        data = await service.browse(source, 'category', [
          category,
          '$page',
          true,
          Map.of(_filters),
        ]);
      } else {
        final home =
            (refreshCatalog ? null : _home) ??
            await service.browse(source, 'home', [true]);
        if (!mounted || request != _request) return;
        if (!identical(_home, home)) setState(() => _home = home);
        data = widget.catPaw && service.videos(source, home).isNotEmpty
            ? home
            : await service.browse(source, 'recommend');
      }
      if (!mounted || request != _request) return;
      final items = service.videos(source, data);
      _emptyMessage = items.isEmpty
          ? (data['msg']?.toString().trim().isNotEmpty == true
              ? data['msg'].toString().trim()
              : null)
          : null;
      final count = int.tryParse(data['pagecount']?.toString() ?? '');
      setState(() {
        _videos = recommended && items.isEmpty && _home != null
            ? service.videos(source, _home!)
            : items;
        _hasMore =
            !recommended && items.isNotEmpty && (count == null || page < count);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _error = _message(error);
      });
    }
  }

  void _selectCategory(String? id) {
    _query.clear();
    _category = id;
    _search = '';
    _filters.clear();
    _load(1);
  }

  @override
  Widget build(BuildContext context) {
    final categories = _rows(_home?['class']);
    final warning = widget.catPaw && _category == null && _search.isEmpty
        ? (_home?['warning'])?.toString()
        : null;
    final filters = _home?['filters'];
    final activeFilters = filters is Map
        ? _rows(filters[_category])
        : const <Map>[];
    return SourcePageShell(
      title: widget.source.name,
      palette: SourcePalette.tvBox,
      maxWidth: double.infinity,
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            sliver: SliverList.list(
              children: [
                TextField(
                  controller: _query,
                  decoration: const InputDecoration(
                    labelText: '搜索此站源',
                    prefixIcon: Icon(LucideIcons.search),
                  ),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (text) {
                    _search = text.trim();
                    _load(1);
                  },
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                      label: const Text('推荐'),
                      selected: _category == null && _search.isEmpty,
                      onSelected: (_) => _selectCategory(null),
                    )),
                    for (final category in categories)
                      if (category['type_id'] != null)
                        TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                          label: Text(category['type_name']?.toString() ?? ''),
                          selected:
                              _search.isEmpty &&
                              _category == category['type_id'].toString(),
                          onSelected: (_) =>
                              _selectCategory(category['type_id'].toString()),
                        )),
                  ],
                ),
                if (_search.isEmpty)
                  for (final filter in activeFilters)
                    if (filter['key'] != null)
                      Wrap(
                        spacing: 8,
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(filter['name']?.toString() ?? ''),
                          ),
                          for (final value in _rows(filter['value']))
                            TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                              label: Text(value['n']?.toString() ?? ''),
                              selected:
                                  (_filters[filter['key'].toString()] ?? '') ==
                                  (value['v']?.toString() ?? ''),
                              onSelected: (_) {
                                _filters[filter['key'].toString()] =
                                    value['v']?.toString() ?? '';
                                _load(1);
                              },
                            )),
                        ],
                      ),
                if (_loading) const LinearProgressIndicator(),
                if (_error != null)
                  ListTile(
                    title: Text(_error!),
                    trailing: TextButton(
                      onPressed: () => _load(_page),
                      child: const Text('重试'),
                    ),
                  ),
                if (!_loading && _error == null && warning?.isNotEmpty == true)
                  ListTile(
                    title: Text(warning!),
                    trailing: TextButton(
                      onPressed: () => _load(1, refreshCatalog: true),
                      child: const Text('重试'),
                    ),
                  ),
                if (!_loading && _error == null && _videos.isEmpty)
                  ListTile(
                    title: Text(
                      _emptyMessage ??
                          (widget.catPaw &&
                                  _category == null &&
                                  _search.isEmpty &&
                                  categories.isNotEmpty
                              ? '请选择分类或搜索'
                              : '此页面没有资源，可能是源站暂时无法访问'),
                    ),
                    trailing: TextButton(
                      onPressed: () => _load(_page),
                      child: const Text('重试'),
                    ),
                  ),
              ],
            ),
          ),
          SliverLayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.crossAxisExtent;
              final padding = width >= 900 ? 28.0 : 16.0;
              final tileWidth = width >= 720 ? 126.0 : 108.0;
              final columns = ((width - 2 * padding + 14) / (tileWidth + 14))
                  .floor()
                  .clamp(2, 14);
              final cardWidth =
                  (width - 2 * padding - (columns - 1) * 14) / columns;
              return SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: padding),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                    mainAxisExtent: cardWidth * 1.5 + 50,
                  ),
                  itemCount: _videos.length,
                  itemBuilder: (context, index) {
                    final item = _videos[index];
                    return MovieCard(
                      movie: DoubanSubject(
                        id: item.id,
                        title: item.title,
                        rate: '',
                        cover: item.poster,
                      ),
                      subtitle: item.year ?? '',
                      onTap: () => _open(
                        context,
                        TvBoxVideoPage(
                          source: widget.source,
                          video: item,
                          catPaw: widget.catPaw,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
          if (!_loading && (_page > 1 || _hasMore))
            SliverToBoxAdapter(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: _page > 1 ? () => _load(_page - 1) : null,
                    child: const Text('上一页'),
                  ),
                  Text('第 $_page 页'),
                  TextButton(
                    onPressed: _hasMore ? () => _load(_page + 1) : null,
                    child: const Text('下一页'),
                  ),
                ],
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

class TvBoxVideoPage extends ConsumerStatefulWidget {
  const TvBoxVideoPage({
    super.key,
    required this.source,
    required this.video,
    this.catPaw = false,
  });
  final TvBoxSource source;
  final VideoDetail video;
  final bool catPaw;

  @override
  ConsumerState<TvBoxVideoPage> createState() => _TvBoxVideoPageState();
}

class _TvBoxVideoPageState extends ConsumerState<TvBoxVideoPage> {
  TvBoxService get _service => widget.catPaw
      ? ref.read(catPawServiceProvider)
      : ref.read(tvBoxServiceProvider);
  late Future<VideoDetail> _detail;
  int _lineIndex = 0;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    _detail = _loadDetail();
  }

  Future<VideoDetail> _loadDetail() =>
      _service.detail(widget.source, widget.video);

  Future<void> _play(PlayGroup group, int index) async {
    setState(() => _resolving = true);
    try {
      final service = _service;
      Future<TvBoxPlayback> resolve(int episode) =>
          service.resolve(widget.source, group.name, group.urls[episode]);
      final playback = await resolve(index);
      if (!mounted) return;
      await _open(
        context,
        PlayPage(
          videoUrl: playback.url.toString(),
          title: widget.video.title,
          isLive: false,
          httpHeaders: playback.headers,
          probeTvBoxMedia: true,
          episodeTitles: group.titles,
          initialEpisode: index,
          resolveEpisode: resolve,
          resolveEpisodeFallback: (episode, url) => service.resolveAlternative(
            widget.source,
            group.name,
            group.urls[episode],
            url,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_message(error)),
            action: error is TvBoxWebPlayback
                ? SnackBarAction(
                    label: '打开播放网页',
                    onPressed: () => openTvBoxPlaybackPage(context, error.url),
                  )
                : null,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  @override
  Widget build(BuildContext context) => ZenScaffold(
    appBar: AppBar(
      title: Text(widget.video.title),
      actions: [
        // Favorite this title from this source (Jason 1.1.63);
        // home tap reopens here with all episodes.
        FavoriteButton(
          favorite: Favorite(
            title: widget.video.title,
            sourceName: widget.source.name,
            cover: widget.video.poster,
            year: widget.video.year ?? '',
            totalEpisodes: widget.video.playGroups.firstOrNull?.urls.length ?? 0,
            saveTime: 0,
            searchTitle: widget.video.title,
            kind: widget.catPaw ? 'catpaw' : 'tvbox',
            sourceId: widget.source.id,
            itemId: widget.video.id,
          ),
        ),
      ],
    ),
    body: FutureBuilder(
      future: _detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final video = snapshot.data ?? widget.video;
        final lines = video.playGroups;
        final selected = _lineIndex < lines.length ? _lineIndex : 0;
        final group = lines.isEmpty ? null : lines[selected];
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              video.sourceName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (video.desc?.isNotEmpty == true) ...[
              const SizedBox(height: 10),
              Text(video.desc!),
            ],
            if (snapshot.hasError)
              ListTile(
                title: Text(_message(snapshot.error!)),
                trailing: TextButton(
                  onPressed: () => setState(() => _detail = _loadDetail()),
                  child: const Text('重试'),
                ),
              ),
            if (_resolving) const LinearProgressIndicator(),
            if (group == null) const ListTile(title: Text('没有可用的播放线路')),
            if (group != null) ...[
              const SizedBox(height: 20),
              PlaybackLinePicker(
                lines: lines,
                selected: selected,
                onSelected: (index) => setState(() => _lineIndex = index),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var index = 0; index < group.urls.length; index++)
                    ActionChip(
                      label: Text(episodeLabel(group.titles[index], index)),
                      onPressed: _resolving ? null : () => _play(group, index),
                    ),
                ],
              ),
            ],
          ],
        );
      },
    ),
  );
}

List<Map> _rows(Object? value) =>
    value is List ? value.whereType<Map>().toList() : [];

String _message(Object error) => friendlyError(error, fallback: '站源操作失败，请稍后重试');

Future<void> openTvBoxPlaybackPage(BuildContext context, Uri url) async {
  try {
    if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
  } catch (_) {
    // Some TV devices have no handler for web addresses.
  }
  if (context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('设备无法打开播放网页')));
  }
}

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
