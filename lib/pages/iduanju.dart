import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xml/xml.dart';

import '../models/site.dart';
import '../providers/android_tv_provider.dart';
import '../providers/favorites_provider.dart';
import '../providers/settings_provider.dart';
import '../services/hiker_http.dart';
import '../services/iduanju_service.dart';
import '../services/iduanju_device.dart';
import '../services/live_playback_service.dart';
import '../services/tvbox_service.dart' show TvBoxPlayback;
import '../widgets/qr_input_panel.dart';
import '../widgets/tv_file_import.dart';
import '../services/qr_input_service.dart';
import '../widgets/enhanced_source_ui.dart';
import '../widgets/remote_action.dart';
import '../widgets/iduanju_video.dart';
import 'play.dart';
import 'iduanju_editor.dart';

const _palette = SourcePalette.iduanju;
const _types = {
  'video': '影视', 'shortdrama': '短剧', 'comic': '漫画',
  'live': '直播', 'novel': '小说', 'music': '音乐',
};

String _failure(Object error) {
  final message = error is FormatException ? error.message : '请求失败，请检查网络或重试';
  return message.contains('HTTP 403')
      ? '$message。请在插件编辑中打开验证 / 网页登录页，保存会话后重试'
      : message;
}

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

Future<String?> _input(BuildContext context, String title, {String? seed, bool multiline = false}) {
  var text = seed ?? '';
  return showDialog<String>(
    context: context,
    // TV: no field autofocus (keyboard pop + D-pad trap);
    // TvFirstFocus lands on the QR button instead.
    builder: (context) => Consumer(builder: (context, ref, _) => TvFirstFocus(child: AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextFormField(
        initialValue: seed,
        autofocus: !isTvMode(context, ref.watch(androidTvProvider).value ?? false),
        minLines: multiline ? 4 : 1,
        maxLines: multiline ? 8 : 1,
        onChanged: (value) => text = value,
        decoration: InputDecoration(hintText: multiline ? '粘贴 .idjplugin JSON 或 M3U' : 'https://…'),
      ),
      const SizedBox(height: 12),
      QrInputButton(
        title: '扫码填写$title',
        fields: [QrFormField(key: 'text', label: title, required: true, maxLength: 65536)],
        onValues: (values) => Navigator.pop(context, (values['text'] ?? '').trim()),
      ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, text.trim()), child: const Text('继续')),
      ],
    ))),
  );
}

Future<bool> _approve(BuildContext context, IduanJuPlugin plugin) async {
  final domains = {
    ...?plugin.permissions['http'] as List?,
    ...?plugin.permissions['media'] as List?,
  }.join('、');
  return await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('安装或更新「${plugin.name}」'),
      content: SingleChildScrollView(child: Text(
        '${_types[plugin.type]} · ${plugin.version}\n\n'
        '访问域名：${domains.isEmpty ? '无' : domains}'
        '${plugin.permissions['storage'] == true ? '\n使用插件私有存储' : ''}',
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('安装')),
      ],
    ),
  ) == true;
}

class IduanJuSourcesPage extends ConsumerStatefulWidget {
  const IduanJuSourcesPage({super.key});

  @override
  ConsumerState<IduanJuSourcesPage> createState() => _IduanJuSourcesPageState();
}

class _IduanJuSourcesPageState extends ConsumerState<IduanJuSourcesPage> {
  List<IduanJuPlugin> _plugins = [];
  List<IduanJuSubscription> _subscriptions = [];
  Map<String, String> _books = {};
  List<IduanJuObject> _favorites = [];
  bool _busy = false;
  String? _error;
  String _filter = '';

  IduanJuService get _service => ref.read(iduanjuServiceProvider);

  @override
  void initState() {
    super.initState();
    _run(() async {});
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      await action();
      if (!mounted) return;
      final plugins = await _service.plugins();
      final subscriptions = await _service.subscriptions();
      final prefs = await SharedPreferences.getInstance();
      final books = idjObject(jsonDecode(prefs.getString('iduanju_books_v1') ?? '{}'));
      if (mounted) {
        setState(() {
          _plugins = plugins;
          _subscriptions = subscriptions;
          _books = books.map((key, value) => MapEntry(key,idjText(value)));
          _favorites = idjRows(jsonDecode(prefs.getString('iduanju_favorites_v1') ?? '[]'));
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import(Object candidate) async {
    if (candidate is IduanJuSubscription) {
      await _service.saveSubscription(candidate);
    } else if (candidate is IduanJuPlugin && mounted) {
      if (candidate.adult && ref.read(teenageModeProvider)) {
        throw const FormatException('青少年模式已限制该插件');
      }
      if (await _approve(context, candidate) && mounted) await _service.install(candidate);
    }
  }

  Future<void> _link({String? seed}) async {
    final text = await _input(context, '添加订阅或插件链接', seed: seed);
    if (!mounted || text == null || text.isEmpty) return;
    await _run(() async {
      final url = HikerHttp.url(text);
      if (url == null) throw const FormatException('请填写完整的 HTTP(S) 链接');
      await _import(await _service.remote(url));
    });
  }

  Future<void> _paste() async {
    final text = await _input(context, '粘贴插件或频道列表', multiline: true);
    if (!mounted || text == null || text.isEmpty) return;
    await _run(() async => _import(await _service.parse(text)));
  }

  Future<void> _file() => _run(() async {
    final files = await pickImportFiles(
      context,
      ref,
      extensions: const ['idjplugin', 'json', 'm3u', 'm3u8', 'txt', 'epub'],
      maxBytes: 16 * 1024 * 1024,
      title: '导入插件、频道或书籍',
    );
    if (files.isEmpty || !mounted) return;
    final file = files.first;
    final ext = file.name.toLowerCase().split('.').last;
    final bytes = file.bytes;
    if (bytes.isEmpty || bytes.length > (ext == 'epub' ? 16 : 3) * 1024 * 1024) {
      throw const FormatException('文件为空或超出导入大小限制');
    }
    if (ext == 'txt' || ext == 'epub') {
      final sections = _bookSections(bytes, epub: ext == 'epub');
      final id = sha256.convert(bytes).toString();
      await (await _bookFile(id)).writeAsString(jsonEncode(sections));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('iduanju_books_v1', jsonEncode({..._books, id: file.name}));
      if (mounted) await _openBook(id, file.name, sections: sections);
      return;
    }
    await _import(await _service.parse(utf8.decode(bytes), name: file.name));
  });

  Future<void> _catalog(IduanJuSubscription item) async {
    await _open(context, _SubscriptionPage(subscription: item));
    if (mounted) await _run(() async {});
  }

  Future<File> _bookFile(String id) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw const FormatException('书籍编号无效');
    }
    final base = await getApplicationSupportDirectory();
    final directory = await Directory('${base.path}${Platform.pathSeparator}iduanju_books').create(recursive:true);
    return File('${directory.path}${Platform.pathSeparator}$id.json');
  }

  Future<void> _openBook(String id, String name, {List<String>? sections}) async {
    final content = sections ?? (jsonDecode(await (await _bookFile(id)).readAsString()) as List).cast<String>();
    if (!mounted || content.isEmpty) return;
    await _open(context, _Reader(
      title:name,names:[for(var i=1;i<=content.length;i++) '第 $i 节'],
      keyName:'local_$id',
      load:(index) async => (text:content[index],images: const <Future<Uint8List> Function()>[],audio:null),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final teen = ref.watch(teenageModeProvider);
    final shown = _plugins.where((item) => (!teen || !item.adult) &&
        item.name.toLowerCase().contains(_filter.toLowerCase()));
    return SourcePageShell(
      title: 'iDuanJu 源', palette: _palette,
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SourceIntro(
            title: '我的站源', icon: Icons.extension_outlined, palette: _palette,
            description: '选择订阅目录中的插件，或导入本地插件、M3U 和书籍。',
            actions: [
              FilledButton.icon(onPressed: _busy ? null : () => _link(),
                icon: const Icon(Icons.add_link), label: const Text('添加链接')),
              OutlinedButton.icon(onPressed: _busy ? null : _file,
                icon: const Icon(Icons.folder_open), label: const Text('本地导入')),
              OutlinedButton(onPressed: _busy ? null : _paste, child: const Text('粘贴插件')),
              TextButton(onPressed: _busy ? null : () => _link(seed: IduanJuService.official),
                child: const Text('官方插件目录')),
            ],
          ),
          const SizedBox(height: 16),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) _ErrorRow(_error!),
          TextField(onChanged: (value) => setState(() => _filter = value),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '筛选已安装站源')),
          const SizedBox(height: 12),
          if (shown.isEmpty) const ListTile(title: Text('没有匹配的已安装插件')),
          for (final item in shown)
            Card(child: ListTile(
              onTap: item.enabled ? () => _run(() => _open(context, IduanJuPluginPage(plugin: item))) : null,
              leading: const Icon(Icons.extension_outlined),
              title: Text(item.name),
              subtitle: Text('${_types[item.type]} · ${item.version}'),
              trailing: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                Switch(value: item.enabled, onChanged: _busy ? null
                    : (value) => _run(() => _service.manage(item.id, enabled: value))),
                IconButton(tooltip: '编辑${item.name}', icon: const Icon(Icons.edit_outlined),
                  onPressed: _busy ? null : () => _run(() => _open(context,
                    IduanJuEditorPage(plugin: item, service: _service)))),
                IconButton(tooltip: '卸载${item.name}', icon: const Icon(Icons.delete_outline),
                  onPressed: _busy ? null : () => _run(() => _service.manage(item.id))),
              ]),
            )),
          const SizedBox(height: 12),
          if (_favorites.isNotEmpty) ...[
            Text('我的收藏', style: Theme.of(context).textTheme.titleLarge),
            for (final favorite in _favorites)
              for (final plugin in shown.where((item) => item.enabled && item.id == favorite['plugin']))
                Card(child: ListTile(leading: const Icon(Icons.bookmark_outline),
                  title: Text(idjText(favorite['title'])), subtitle: Text(plugin.name),
                  onTap: () => _run(() => _open(context, IduanJuPluginPage(plugin: plugin,
                    detailId: idjText(favorite['id']), detailTitle: idjText(favorite['title'])))))),
          ],
          Text('我的订阅', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          if (_subscriptions.isEmpty) const ListTile(title: Text('还没有订阅')),
          for (final item in _subscriptions)
            Card(child: ListTile(
              onTap: () => _catalog(item), leading: const Icon(Icons.list_alt),
              title: Text(item.name), subtitle: Text('${item.entries.where((e) => !teen || e['adult'] != true).length} 个插件'),
              trailing: PopupMenuButton<String>(
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'refresh', child: Text('刷新目录')),
                  PopupMenuItem(value: 'remove', child: Text('移除订阅')),
                ],
                onSelected: (action) => _run(() async {
                  if (action == 'remove') {
                    await _service.removeSubscription(item.url);
                  } else {
                    final updated = await _service.remote(item.url);
                    if (updated is! IduanJuSubscription) throw const FormatException('链接没有返回订阅目录');
                    await _service.saveSubscription(updated);
                  }
                }),
              ),
            )),
          if (_books.isNotEmpty) ...[
            const SizedBox(height:12),
            Text('本地书架',style:Theme.of(context).textTheme.titleLarge),
            const SizedBox(height:8),
            for (final entry in _books.entries)
              Card(child:ListTile(
                leading:const Icon(Icons.menu_book),title:Text(entry.value),
                onTap: _busy ? null : () => _run(() => _openBook(entry.key,entry.value)),
                trailing:IconButton(tooltip:'移除${entry.value}',icon:const Icon(Icons.delete_outline),
                  onPressed:_busy ? null : ()=>_run(() async {
                    final file = await _bookFile(entry.key);
                    if (await file.exists()) await file.delete();
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('iduanju_books_v1',jsonEncode({..._books}..remove(entry.key)));
                  })),
              )),
          ],
        ],
      ),
    );
  }
}

class _SubscriptionPage extends ConsumerStatefulWidget {
  const _SubscriptionPage({required this.subscription});
  final IduanJuSubscription subscription;
  @override
  ConsumerState<_SubscriptionPage> createState() => _SubscriptionPageState();
}

class _SubscriptionPageState extends ConsumerState<_SubscriptionPage> {
  var _installed = <String, String>{};
  String? _loading;
  String? _error;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final installed = await ref.read(iduanjuServiceProvider).plugins();
    if (mounted) setState(() => _installed = {for (final item in installed) item.id:item.version});
  }

  Future<void> _install(IduanJuObject entry) async {
    final id = idjText(entry['id']);
    setState(() { _loading = id; _error = null; });
    try {
      final service = ref.read(iduanjuServiceProvider);
      final plugin = await service.remote(widget.subscription.pluginUrl(entry));
      if (plugin is! IduanJuPlugin || plugin.id != id) {
        throw const FormatException('插件身份与订阅条目不一致');
      }
      if (!mounted) return;
      if (plugin.adult && ref.read(teenageModeProvider)) throw const FormatException('青少年模式已限制该插件');
      if (await _approve(context, plugin) && mounted) {
        await service.install(plugin);
        await _refresh();
      }
    } catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _loading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final teen = ref.watch(teenageModeProvider);
    final shown = widget.subscription.entries.where((entry) => (!teen || entry['adult'] != true) &&
        idjText(entry['name']).toLowerCase().contains(_filter.toLowerCase())).toList();
    return SourcePageShell(title: widget.subscription.name, palette: _palette,
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(16), child: TextField(
          onChanged: (value) => setState(() => _filter = value),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '筛选插件'),
        )),
        if (_error != null) _ErrorRow(_error!),
        if (shown.isEmpty) const Text('没有匹配的插件'),
        Expanded(child: ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16), itemCount: shown.length,
          itemBuilder: (context, index) {
            final entry = shown[index];
            final id = idjText(entry['id']);
            final version = idjText(entry['version']);
            return Card(child: ListTile(
              title: Text(idjText(entry['name'])),
              subtitle: Text('${_types[idjText(entry['type'])] ?? '插件'} · $version\n${idjText(entry['description'])}',
                maxLines: 3, overflow: TextOverflow.ellipsis),
              trailing: TextButton(onPressed: _loading != null ? null : () => _install(entry),
                child: Text(_loading == id ? '安装中' : _installed[id] == version ? '已安装'
                    : _installed.containsKey(id) ? '更新' : '安装')),
            ));
          },
        )),
      ]),
    );
  }
}

typedef _CatalogRequest = ({String action, String id, int page, String? cursor});

class IduanJuPluginPage extends ConsumerStatefulWidget {
  const IduanJuPluginPage({super.key, required this.plugin, this.detailId, this.detailTitle, this.musicGroup});
  final IduanJuPlugin plugin;
  final String? detailId;
  final String? detailTitle;
  final IduanJuObject? musicGroup;
  @override
  ConsumerState<IduanJuPluginPage> createState() => _IduanJuPluginPageState();
}

class _IduanJuPluginPageState extends ConsumerState<IduanJuPluginPage> {
  List<IduanJuObject> _items = [], _categories = [];
  IduanJuObject _result = {};
  String _keyword = '', _category = '';
  String? _error;
  int _page = 1;
  bool _busy = false, _more = false, _favorite = false;
  int _generation = 0;
  int _chapterPage = 1;
  String? _chapterCursor;
  String? _musicCursor;
  List<_CatalogRequest> _catalogQueue = [];
  bool _retryCatalogPage = false;
  static const _catalogPageSize = 30;
  bool _moreChapters = false, _loadingChapters = false;
  bool get _music => _plugin.type == 'music';
  Map<String, String> get _musicSections => {
    if (_plugin.supports('playlists')) 'playlists': '推荐歌单',
    if (_plugin.supports('charts')) 'charts': '排行榜',
    if (_plugin.supports('daily')) 'daily': '每日推荐',
    if (_plugin.supports('home')) 'home': '推荐',
  };
  late String _musicSection = _musicSections.keys.firstOrNull ?? '';

  IduanJuService get _service => ref.read(iduanjuServiceProvider);
  IduanJuPlugin? _configuredPlugin;
  IduanJuPlugin get _plugin => _configuredPlugin ?? widget.plugin;
  String get _favoriteKey => 'iduanju_favorite_${_plugin.id}_${widget.detailId}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool next = false, bool refresh = false}) async {
    final generation = ++_generation;
    final page = next ? _page + 1 : 1;
    setState(() { _busy = true; _error = null; });
    try {
      if (_music) {
        await _loadMusic(generation, page, next, refresh);
        return;
      }
      if (widget.detailId == null) {
        await _loadCatalog(generation, next: next, refresh: refresh);
        return;
      }
      IduanJuObject result = {};
      if (!_plugin.supports('detail') && _plugin.type == 'live') {
          final title = widget.detailTitle ?? _plugin.name;
          result = {'title':title,'lines':[{'name':title,'episodes':[
            {'id':widget.detailId,'name':title},
          ]}]};
      } else {
        result = await _service.call(_plugin, 'detail', {'id': widget.detailId});
      }
      var favorite = false;
      if (widget.detailId != null) {
        final prefs = await SharedPreferences.getInstance();
        favorite = prefs.getBool(_favoriteKey) ?? false;
        if (_plugin.type == 'novel' && idjRows(result['chapters']).isEmpty) {
          final chapters = await _service.call(_plugin, 'chapters', {'id':widget.detailId,'page':1});
          if (!mounted || generation != _generation) return;
          _chapterPage = 1;
          _chapterCursor = chapters['nextCursor'] is String ? chapters['nextCursor'] as String : null;
          _moreChapters = chapters['hasMore'] == true;
          result = {...result, 'chapters':chapters['chapters']};
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _result = result;
        _favorite = favorite;
      });
    } catch (error) {
      if (mounted && generation == _generation) setState(() => _error = _failure(error));
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  List<IduanJuObject> _uniqueCatalogItems(List<IduanJuObject> existing, Object? rows) {
    final seen = existing.map((item) => idjText(item['id'])).toSet();
    return [
      for (final row in idjRows(rows))
        if (idjText(row['id']) case final id when id.isNotEmpty && seen.add(id)) row,
    ];
  }

  _CatalogRequest? _nextCatalogRequest(_CatalogRequest used, IduanJuObject result, int added,
      {bool infer = true}) {
    if (added == 0 || result['hasMore'] == false) return null;
    final cursor = idjText(result['nextCursor'] ?? result['next_cursor']);
    if (cursor.isNotEmpty && cursor != used.cursor) {
      return (action: used.action, id: used.id, page: used.page + 1, cursor: cursor);
    }
    final page = int.tryParse(idjText(result['nextPage'] ?? result['next_page']));
    if (page != null && page > used.page) {
      return (action: used.action, id: used.id, page: page, cursor: null);
    }
    final pages = int.tryParse(idjText(result['totalPages'] ?? result['pageCount']));
    if (pages != null && used.page >= pages) return null;
    if (result['hasMore'] == true || pages != null || infer && used.cursor == null) {
      return (action: used.action, id: used.id, page: used.page + 1, cursor: null);
    }
    return null;
  }

  Future<void> _loadCatalog(int generation, {required bool next, required bool refresh}) async {
    if (!next) {
      final action = _keyword.isNotEmpty ? 'search' : _category.isNotEmpty ? 'category' : 'home';
      if (!mounted || generation != _generation) return;
      setState(() {
        _items = [];
        _catalogQueue = _plugin.supports(action) ? [(action: action, id: _category, page: 1, cursor: null)] : [];
        _more = false;
        _retryCatalogPage = false;
      });
    }
    final keyword = _keyword;
    final target = next ? _items.length + 1 : _catalogPageSize;
    for (var count = 0; count < 3 && _items.length < target && _catalogQueue.isNotEmpty; count++) {
      if (!mounted || generation != _generation) return;
      final request = _catalogQueue.first;
      final args = {
        'id': request.id, 'keyword': keyword, 'page': request.page,
        'limit': _catalogPageSize, 'pageSize': _catalogPageSize,
        'filters': const <String, String>{},
        if (request.cursor != null) 'cursor': request.cursor,
      };
      _retryCatalogPage = true;
      final result = request.action == 'search'
          ? await _service.call(_plugin, request.action, args)
          : await _service.browse(_plugin, request.action, args, refresh: refresh);
      if (!mounted || generation != _generation) return;
      final categories = idjRows(result['categories']);
      final added = _uniqueCatalogItems(_items, result['items']);
      final initialHome = request.action == 'home' && request.page == 1;
      final following = _nextCatalogRequest(request, result, added.length,
        infer: request.action != 'home' || categories.isEmpty && _categories.isEmpty);
      setState(() {
        _retryCatalogPage = false;
        _catalogQueue.removeAt(0);
        if (following != null) _catalogQueue.insert(0, following);
        if (categories.isNotEmpty) _categories = categories;
        if (initialHome && _plugin.supports('category')) {
          final seen = <String>{};
          _catalogQueue.addAll([
            for (final category in categories)
              if (idjText(category['id']) case final id when id.isNotEmpty && seen.add(id))
                (action: 'category', id: id, page: 1, cursor: null),
          ]);
        }
        _items = [..._items, ...added];
        _more = _catalogQueue.isNotEmpty;
      });
    }
  }

  Future<void> _loadMusic(int generation, int page, bool next, bool refresh) async {
    final group = widget.musicGroup;
    IduanJuObject result;
    if (group != null) {
      var tracks = idjRows(group['tracks']);
      if (tracks.isEmpty && _plugin.supports('playlistDetail')) {
        final detail = await _service.browse(_plugin, 'playlistDetail', {'id': group['id']}, refresh: refresh);
        tracks = idjRows(detail['tracks'] ?? detail['items']);
      }
      result = {'title': group['name'], 'items': tracks};
    } else {
      final action = _keyword.isEmpty ? _musicSection : 'search';
      final args = {'keyword': _keyword, 'page': page, 'limit': _catalogPageSize,
        'pageSize': _catalogPageSize, if (next && _musicCursor != null) 'cursor': _musicCursor};
      result = !_plugin.supports(action) ? const {} :
          action == 'search' ? await _service.call(_plugin, action, args) :
          await _service.browse(_plugin, action, args, refresh: refresh);
    }
    if (!mounted || generation != _generation) return;
    final base = next ? _items : const <IduanJuObject>[];
    final rows = _uniqueCatalogItems(base, result['items'] ?? result['tracks']);
    final follow = group == null ? _nextCatalogRequest(
      (action: _keyword.isEmpty ? _musicSection : 'search', id: '', page: page,
        cursor: next ? _musicCursor : null), result, rows.length, infer: _keyword.isNotEmpty,
    ) : null;
    setState(() {
      _result = result;
      _items = [...base, ...rows];
      _page = (follow?.page ?? page + 1) - 1;
      _musicCursor = follow?.cursor;
      _more = follow != null;
    });
  }

  Future<List<IduanJuObject>> _nextChapters() async {
    if (!_moreChapters || _loadingChapters) return [];
    setState(() => _loadingChapters = true);
    try {
      final more = await _service.call(_plugin, 'chapters', {
        'id': widget.detailId, 'page': _chapterPage + 1,
        if (_chapterCursor case final cursor? when cursor.isNotEmpty) 'cursor': cursor,
      });
      if (!mounted) return [];
      final existing = idjRows(_result['chapters']);
      final ids = existing.map((item) => item['id']).toSet();
      final added = idjRows(more['chapters']).where((item) => ids.add(item['id'])).toList();
      setState(() {
        _chapterPage++;
        _chapterCursor = more['nextCursor'] is String ? more['nextCursor'] as String : null;
        _moreChapters = more['hasMore'] == true && added.isNotEmpty;
        _result = {..._result, 'chapters': [...existing, ...added]};
      });
      return added;
    } finally {
      if (mounted) setState(() => _loadingChapters = false);
    }
  }

  Future<void> _loadMoreChapters() async {
    try { await _nextChapters(); }
    catch (error) { if (mounted) setState(() => _error = _failure(error)); }
  }

  Future<void> _toggleFavorite(String title) async {
    final id = widget.detailId!;
    final prefs = await SharedPreferences.getInstance();
    final value = !(prefs.getBool(_favoriteKey) ?? false);
    final favorites = idjRows(jsonDecode(prefs.getString('iduanju_favorites_v1') ?? '[]'))
        .where((item) => item['plugin'] != _plugin.id || item['id'] != id).toList();
    if (value) {
      favorites.insert(0, {'plugin': _plugin.id, 'id': id,
      'title': title.isEmpty ? widget.detailTitle ?? id : title});
    }
    await prefs.setString('iduanju_favorites_v1', jsonEncode(favorites));
    await prefs.setBool(_favoriteKey, value);
    // Mirror into the unified home favorites (Jason 1.1.63).
    final name = title.isEmpty ? widget.detailTitle ?? id : title;
    await ref
        .read(favoritesProvider.notifier)
        .setFavorite(
          Favorite(
            title: name,
            sourceName: _plugin.name,
            cover: idjText(
              _result['pic'] ?? _result['cover'] ?? _result['poster'],
            ),
            year: '',
            totalEpisodes: 0,
            saveTime: 0,
            searchTitle: name,
            kind: 'iduanju',
            sourceId: _plugin.id,
            itemId: id,
          ),
          value,
        );
    if (mounted) setState(() => _favorite = value);
  }

  Future<void> _read(List<IduanJuObject> chapters, int start) async {
    final book = widget.detailId!;
    final available = [...chapters];
    String chapterName(IduanJuObject row) => idjText(row['name'] ?? row['title']);
    await _open(context, _Reader(
      title: idjText(_result['title']),
      keyName: '${_plugin.id}_$book',
      comic: _plugin.type == 'comic',
      names: available.map(chapterName).toList(),
      loadMore: _moreChapters ? () async {
        final more = await _nextChapters();
        available.addAll(more);
        return (names: more.map(chapterName).toList(), hasMore: _moreChapters);
      } : null,
      start: start,
      load: (index) async {
        final id = idjText(available[index]['id']);
        final args = {'chapterId':id, 'bookId':book, 'id':book};
        if (_plugin.type == 'comic') {
          final content = await _comicPages(book, id, args);
          final rawImages = content['images'] is List ? content['images'] as List : const [];
          final images = <Future<Uint8List> Function()>[
            for (final item in rawImages.take(200))
              if (_plugin.media(item is String ? item : idjObject(item)['url']) case final Uri uri)
                () => _comicImage(uri, HikerHttp.headers({
                  ...idjObject(content['headers']), ...idjObject(idjObject(item)['headers']),
                })),
          ];
          if (images.isEmpty) throw const FormatException('没有可显示的漫画页面');
          return (text:'', images:images, audio:null);
        }
        final content = await _service.call(_plugin, 'content', args);
        final paragraphs = idjRows(content['paragraphs']).map((item) => idjText(item['text'])).join('\n\n');
        final text = paragraphs.isEmpty ? idjText(content['text']) : paragraphs;
        return (text:text, images:const <Future<Uint8List> Function()>[], audio: _plugin.supports('audioPlay') ? () async {
          final audio = await _service.call(_plugin, 'audioPlay', args);
          final selected = _plugin.media(audio['url']);
          if (selected == null) throw const FormatException('没有可播放的听书地址');
          return (url:selected, headers:HikerHttp.headers(audio['headers']));
        } : null);
      },
    ));
  }

  Future<IduanJuObject> _comicPages(String book, String chapter, IduanJuObject args) async {
    final file = await _readerCacheFile(_plugin.id, '$book:$chapter:pages');
    try {
      final pages = await _service.call(_plugin, 'pages', args);
      final data = utf8.encode(jsonEncode(pages));
      if (data.length <= 512 * 1024) await _writeReaderCache(file, data);
      return pages;
    } catch (_) {
      if (await file.exists()) return idjObject(jsonDecode(await file.readAsString()));
      rethrow;
    }
  }

  Future<Uint8List> _comicImage(Uri url, Map<String, String> headers) async {
    final file = await _readerCacheFile(_plugin.id, '$url:${jsonEncode(headers)}');
    if (await file.exists()) return file.readAsBytes();
    final image = await HikerHttp.readBytes(url, headers: headers,
      allowUri: (url) => _plugin.allows(url, media: true), maxBytes: 8 * 1024 * 1024);
    await _writeReaderCache(file, image);
    return image;
  }

  Future<void> _play(IduanJuObject line, List<IduanJuObject> episodes, int index) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    final title = idjText(_result['title']).isNotEmpty ? idjText(_result['title']) : _plugin.name;
    final id = widget.detailId ?? _plugin.id;
    final prefs = await SharedPreferences.getInstance();
    final service = _service;
    final extras = <int, (Future<List<Danmaku>> Function()?, List<IduanJuSubtitle>)>{};
    final mediaFormats = <int, LiveMediaFormat>{};
    final resolved = <int, IduanJuObject>{};
    final upstreams = <Uri, Uri>{};
    final keys = [for (final episode in episodes)
      'iduanju_play_${_plugin.id}_${sha256.convert(utf8.encode('$id:${episode['id']}'))}'];
    Future<TvBoxPlayback> resolve(int i, [Uri? exclude]) async {
      final episode = episodes[i];
      final episodeId = idjText(episode['id']);
      final play = (exclude == null ? null : resolved[i]) ??
          (_music && _plugin.media(episode['url']) != null ? episode :
          await service.call(_plugin, 'play', {
            'id': _music ? episodeId : id,
            if (_music) 'quality': 'standard',
            if (_music && episode['extraHash'] != null) 'extraHash': episode['extraHash'],
            if (!_music) 'line': idjText(line['name']),
            if (!_music) 'episodeId': episodeId,
          }));
      resolved[i] = play;
      final candidates = [...idjRows(play['streams']), play];
      Object? mediaError;
      for (final stream in candidates) {
        final uri = _plugin.media(stream['url']);
        if (uri == null || uri == (upstreams[exclude] ?? exclude)) continue;
        final TvBoxPlayback playback;
        try {
          playback = await service.openMedia(_plugin, uri, stream, {
            ...HikerHttp.headers(episode['headers']),
            ...HikerHttp.headers(play['headers']),
            ...HikerHttp.headers(stream['headers']),
          });
        } catch (error) {
          mediaError = error;
          continue;
        }
        upstreams[playback.url] = uri;
        mediaFormats[i] = _music ? LiveMediaFormat.progressive :
            LivePlaybackService.format(playback.url, idjText(stream['format'] ?? play['format']));
        final raw = stream['danmaku'] ?? play['danmaku'];
        final subtitleRows = idjRows(stream['subtitles'] ?? play['subtitles']);
        extras[i] = (
          raw != null || _plugin.supports('danmaku') ? () async {
            final episode = episodes[i];
            final payload = raw ?? await service.call(_plugin, 'danmaku', {
              'id': id, 'seriesId': id, 'line': idjText(line['name']),
              'episodeKey': idjText(episode['id']), 'episodeId': idjText(episode['id']),
              'title': title, 'episodeName': idjText(episode['name'] ?? episode['title']),
              'ep': i + 1, 'url': uri.toString(), 'from': 0, 'to': 0,
            });
            return _readDanmaku(payload);
          } : null,
          [
            for (final (index, row) in subtitleRows.take(32).indexed)
              if (HikerHttp.url(row['url']) case final Uri source when _allowsSidecar(source))
                (label: idjText(row['name'] ?? row['label'] ?? row['language'] ?? '字幕 ${index + 1}'),
                 load: () async => parseCaptions(await HikerHttp.read(source,
                   headers: HikerHttp.headers(row['headers']), maxBytes: 2 * 1024 * 1024,
                   allowUri: _allowsSidecar))),
          ],
        );
        return playback;
      }
      if (mediaError is FormatException) throw mediaError;
      if (mediaError != null) throw const FormatException('短剧线路暂时无法读取，请重试');
      throw FormatException(_music ? '该歌曲当前没有可用的播放地址，请试试其他歌曲'
          : '插件未返回已声明域名上的媒体');
    }
    try {
      final first = await resolve(index);
      if (!mounted) return;
      await _open(context, PlayPage(
        title:title, videoUrl:first.url.toString(), httpHeaders:first.headers,
        isLive:_plugin.type == 'live', probeTvBoxMedia: !_music,
        episodeFormat: (episode) => mediaFormats[episode] ?? LiveMediaFormat.unknown,
        enhancedGestures:true,
        enhancedPreferences:prefs,
        episodeDanmaku: (episode) async => await extras[episode]?.$1?.call() ?? const [],
        episodeSubtitles: (episode) => extras[episode]?.$2 ?? const [],
        playbackSpeed:prefs.getDouble('iduanju_playback_speed'),
        onPlaybackSpeedChanged:(speed) => prefs.setDouble('iduanju_playback_speed',speed),
        initialEpisode:index,
        episodeTitles:episodes.map((episode) => idjText(episode['name'] ?? episode['title'])).toList(),
        resolveEpisode:resolve,
        resolveEpisodeFallback: (episode, failed) async {
          try { return await resolve(episode, failed); } on FormatException { return null; }
        },
        resumeEpisode: (index) => prefs.getDouble(keys[index]),
        onEpisodeProgress: (index, position) => prefs.setDouble(keys[index], position),
      ));
    } catch (error) {
      if (mounted) setState(() => _error = _failure(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _allowsSidecar(Uri uri) => _plugin.allows(uri) || _plugin.allows(uri, media: true);

  Future<List<Danmaku>> _readDanmaku(Object? payload) async {
    final row = idjObject(payload);
    final address = HikerHttp.url(payload is String ? payload : row['url']);
    if (address != null) {
      if (!_allowsSidecar(address)) return [];
      return parseDanmaku(await HikerHttp.read(address, headers: HikerHttp.headers(row['headers']),
        maxBytes: 3 * 1024 * 1024, allowUri: _allowsSidecar));
    }
    if (row['xml'] case final String xml) return parseDanmaku(xml);
    return parseDanmaku(payload is String ? payload : jsonEncode(payload));
  }

  void _select(IduanJuObject item) {
    final id = idjText(item['id']);
    if (id.isNotEmpty) _open(context, IduanJuPluginPage(plugin:_plugin, detailId:id, detailTitle:idjText(item['title'])));
  }

  Widget _musicResults() {
    final groups = widget.musicGroup == null && _keyword.isEmpty &&
        const {'charts', 'playlists'}.contains(_musicSection);
    final rows = _items;
    return SliverList.builder(itemCount: rows.length, itemBuilder: (context, index) {
      final row = rows[index];
      final id = idjText(row['id']);
      final label = idjText(row['title'] ?? row['name']);
      final subtitle = idjText(row[groups ? 'subtitle' : 'artist']);
      return ListTile(
        leading: Icon(groups ? Icons.queue_music : Icons.music_note_outlined),
        title: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: subtitle.isEmpty ? null : Text(subtitle),
        trailing: Icon(groups ? Icons.chevron_right : Icons.play_arrow_outlined),
        onTap: _busy || id.isEmpty ? null : groups
          ? () => _open(context, IduanJuPluginPage(plugin: _plugin, detailId: id,
              detailTitle: label, musicGroup: row))
          : () => _play(const {}, rows, index),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.detailId != null;
    final chapters = idjRows(_result['chapters']);
    final lines = idjRows(_result['lines']);
    final title = idjText(_result['title']);
    return SourcePageShell(
      title: !detail ? _plugin.name : title.isEmpty ? widget.detailTitle ?? _plugin.name : title,
      palette: _palette,
      actions: [
        IconButton(tooltip: '编辑插件', icon: const Icon(Icons.edit_outlined), onPressed: _busy ? null : () async {
          await _open(context, IduanJuEditorPage(plugin: _plugin, service: _service));
          final plugin = await _service.configured(_plugin);
          if (!mounted) return;
          setState(() => _configuredPlugin = plugin);
          await _load(refresh: true);
        }),
        if (detail && !_music) IconButton(
          tooltip: _favorite ? '取消收藏' : '收藏',
          icon: Icon(_favorite ? Icons.bookmark : Icons.bookmark_border),
          onPressed: () => _toggleFavorite(title),
        ),
      ],
      body: CustomScrollView(slivers: [
        SliverPadding(padding: const EdgeInsets.all(16), sliver: SliverToBoxAdapter(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!detail && _plugin.supports('search')) TextField(
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search),
                hintText: _music ? '搜索歌曲或歌手' : '搜索站源内容'),
              onSubmitted: (text) {
                _keyword = text.trim();
                _category = '';
                if (_music) _items = [];
                _load();
              },
            ),
            if (!detail && _music && _musicSections.isNotEmpty)
              Wrap(spacing: 8, children: [
                for (final section in _musicSections.entries)
                  TvFocusBorder(borderRadius: 20, child: ChoiceChip(label: Text(section.value),
                    selected: _musicSection == section.key && _keyword.isEmpty,
                    onSelected: (_) {
                      _musicSection = section.key;
                      _keyword = '';
                      _items = [];
                      _load();
                    })),
              ]),
            if (!detail && _categories.isNotEmpty)
              SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                for (final category in [{'id':'','name':'推荐'},..._categories])
                  Padding(padding: const EdgeInsets.only(right:8),child: TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                    label:Text(idjText(category['name'])),
                    selected:_category == idjText(category['id']) && _keyword.isEmpty,
                    onSelected: (_) { _category = idjText(category['id']); _keyword = ''; _load(); },
                  ))),
              ])),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) _ErrorRow(_error!,
              retry: () => _load(next: _retryCatalogPage, refresh: true)),
            if (detail && idjText(_result['desc']).isNotEmpty) Text(idjText(_result['desc'])),
            if (chapters.isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical:12), child: FilledButton.icon(
                onPressed: () => _read(chapters,-1), icon: const Icon(Icons.menu_book),
                label: const Text('继续阅读'),
              )),
            for (final line in lines) ...[
              Padding(padding:const EdgeInsets.symmetric(vertical:12),
                child:Text(idjText(line['name']),style:Theme.of(context).textTheme.titleMedium)),
              Wrap(spacing:8,runSpacing:8,children:[
                for (final (index, episode) in idjRows(line['episodes']).take(1000).indexed)
                  OutlinedButton(onPressed:_busy ? null : () => _play(line,idjRows(line['episodes']),index),
                    child:Text(idjText(episode['name'] ?? episode['title']))),
              ]),
            ],
          ],
        ))),
        if (chapters.isNotEmpty)
          SliverList.builder(itemCount: chapters.length, itemBuilder: (context, index) {
            final chapter = chapters[index];
            return ListTile(title: Text(idjText(chapter['name'] ?? chapter['title'])),
              leading: const Icon(Icons.article_outlined), onTap: () => _read(chapters, index));
          }),
        if (_moreChapters)
          SliverToBoxAdapter(child: TextButton(onPressed: _loadingChapters ? null : _loadMoreChapters,
            child: Text(_loadingChapters ? '正在加载章节' : '加载更多章节'))),
        if (_music && _items.isNotEmpty) _musicResults(),
        if (!_music && _items.isNotEmpty)
          SliverPadding(padding: const EdgeInsets.symmetric(horizontal:16),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent:170, mainAxisExtent:215, crossAxisSpacing:10,mainAxisSpacing:10,
              ),
              itemCount:_items.length,
              itemBuilder:(context,index) {
                final item = _items[index];
                final poster = _plugin.media(item['cover']);
                final label = idjText(item['title']);
                return OutlinedButton(
                  onPressed:()=>_select(item),
                  style:OutlinedButton.styleFrom(padding:const EdgeInsets.all(6),
                    shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14))),
                  child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                    Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(10), child:
                      poster == null ? const Icon(Icons.perm_media_outlined)
                      : _MediaImage(poster,plugin:_plugin,headers:HikerHttp.headers(item['coverHeaders']),fit:BoxFit.cover))),
                    const SizedBox(height:8),
                    Text(label,maxLines:2,overflow:TextOverflow.ellipsis),
                    Text(idjText(item['remarks']),maxLines:1,overflow:TextOverflow.ellipsis,
                      style:Theme.of(context).textTheme.bodySmall),
                  ]),
                );
              },
            ),
          ),
        if (_more && !_busy)
          SliverToBoxAdapter(child: Center(child: TextButton(onPressed:()=>_load(next:true),child:const Text('加载更多')))),
        if (!_busy && _error == null && _items.isEmpty && lines.isEmpty && chapters.isEmpty)
          SliverToBoxAdapter(child: ListTile(title: Text(
            _music && !detail && _keyword.isEmpty ? '此栏目暂无歌曲，可搜索歌曲或切换栏目' : '暂无内容',
          ))),
        const SliverPadding(padding:EdgeInsets.only(bottom:20)),
      ]),
    );
  }
}

class _ErrorRow extends StatelessWidget {
  const _ErrorRow(this.message, {this.retry});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(Icons.error_outline,color:Theme.of(context).colorScheme.error),title:Text(message),
    trailing: retry == null ? null : TextButton(onPressed:retry,child:const Text('重试')),
  );
}

class _MediaImage extends StatefulWidget {
  const _MediaImage(this.url, {required this.plugin, required this.headers, required this.fit});
  final Uri url;
  final IduanJuPlugin plugin;
  final Map<String,String> headers;
  final BoxFit fit;
  @override
  State<_MediaImage> createState() => _MediaImageState();
}

class _MediaImageState extends State<_MediaImage> {
  late Future<Uint8List> _image = _fetch();
  Future<Uint8List> _fetch() => HikerHttp.readBytes(widget.url,
    allowUri:(url)=>widget.plugin.allows(url,media:true),headers:widget.headers,maxBytes:3*1024*1024);
  @override
  void didUpdateWidget(covariant _MediaImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) _image = _fetch();
  }
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future:_image,builder:(context,snapshot)=>snapshot.hasData
        ? Image.memory(snapshot.data!,fit:widget.fit,width:double.infinity,
          errorBuilder:(_, _, _) => const Icon(Icons.broken_image_outlined))
        : const Icon(Icons.image_outlined),
  );
}

typedef _ReadingContent = ({
  String text,
  List<Future<Uint8List> Function()> images,
  Future<TvBoxPlayback> Function()? audio,
});

Future<File> _readerCacheFile(String plugin, String key) async {
  final support = await getApplicationSupportDirectory();
  final folder = await Directory('${support.path}/iduanju-reader-cache').create(recursive: true);
  return File('${folder.path}/${sha256.convert(utf8.encode('$plugin:$key'))}');
}

Future<void> _cacheWrites = Future.value();
Future<void> _writeReaderCache(File file, List<int> bytes) {
  return _cacheWrites = _cacheWrites.then((_) async {
    try {
      final staging = File('${file.path}.tmp');
      await staging.writeAsBytes(bytes, flush: true);
      await staging.rename(file.path);
      final files = <(File, FileStat)>[];
      await for (final entry in file.parent.list()) {
        if (entry is File) files.add((entry, await entry.stat()));
      }
      files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var total = 0;
      for (final (entry, stat) in files) {
        total += stat.size;
        if (total > 128 * 1024 * 1024) await entry.delete();
      }
    } on FileSystemException {
      // An unavailable cache must allow online reading to continue.
    }
  });
}

enum _ReadingMode { scroll, smooth, flip }

class _Reader extends StatefulWidget {
  const _Reader({required this.title, required this.keyName, required this.names,
    required this.load, this.start = -1, this.comic = false, this.loadMore});
  final String title;
  final String keyName;
  final List<String> names;
  final Future<_ReadingContent> Function(int) load;
  final int start;
  final bool comic;
  final Future<({List<String> names, bool hasMore})> Function()? loadMore;
  @override
  State<_Reader> createState() => _ReaderState();
}

class _ReaderState extends State<_Reader> {
  final _cache = <int, Future<_ReadingContent>>{};
  final _imageCache = <String, Future<Uint8List>>{};
  final _speech = IduanJuDevice();
  late final _names = [...widget.names];
  late bool _hasMore = widget.loadMore != null;
  bool _loadingMore = false;
  int _chapter = 0;
  double _font = 19;
  double _progress = 0;
  _ReadingMode _mode = _ReadingMode.scroll;
  int _theme = 0;
  bool _ready = false, _speaking = false;
  late final Future<SharedPreferences> _prefs = SharedPreferences.getInstance();
  String get _position => 'iduanju_read_${widget.keyName}';

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final prefs = await _prefs;
    if (!mounted) return;
    final saved = prefs.getInt(_position) ?? 0;
    _font = (prefs.getDouble('iduanju_reader_font') ?? 19).clamp(15, 31);
    _theme = (prefs.getInt('iduanju_reader_theme') ?? 0).clamp(0, 2);
    _mode = _ReadingMode.values[(prefs.getInt(widget.comic
        ? 'iduanju_comic_mode' : 'iduanju_reader_mode') ?? 0).clamp(0, 2)];
    _ready = true;
    final chapter = widget.start < 0 ? saved : widget.start;
    if (chapter >= _names.length && _hasMore) await _extendChapters(chapter);
    if (!mounted) return;
    _move(chapter, progress: chapter == saved ? (prefs.getDouble('${_position}_offset') ?? 0) : 0);
  }

  Future<void> _extendChapters(int index) async {
    final load = widget.loadMore;
    if (load == null || _loadingMore) return;
    _loadingMore = true;
    try {
      while (_hasMore && _names.length <= index) {
        final page = await load();
        if (!mounted) return;
        _names.addAll(page.names);
        _hasMore = page.hasMore && page.names.isNotEmpty;
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_failure(error))));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _advance() async {
    final next = _chapter + 1;
    if (next >= _names.length) await _extendChapters(next);
    if (mounted && next < _names.length && next == _chapter + 1) _move(next);
  }

  void _move(int index, {double progress = 0}) {
    index = index.clamp(0,_names.length-1);
    _stopSpeech();
    _cache.removeWhere((key, _) => (key - index).abs() > 1);
    _imageCache.removeWhere((key, _) => !key.startsWith('$index/'));
    setState(() {
      _chapter = index;
      _progress = progress.clamp(0, 1);
    });
    unawaited(_prefs.then((prefs) {
      prefs.setInt(_position, index);
      prefs.setDouble('${_position}_offset', _progress);
    }));
  }

  void _remember(double progress) {
    _progress = progress.clamp(0, 1);
    unawaited(_prefs.then((prefs) => prefs.setDouble('${_position}_offset', _progress)));
  }

  void _stopSpeech() {
    if (!_speaking) return;
    _speaking = false;
    unawaited(_speech.stopSpeech().catchError((Object _) {}));
  }

  Future<void> _speak(String text) async {
    if (_speaking) {
      setState(_stopSpeech);
      return;
    }
    setState(() => _speaking = true);
    try {
      await _speech.speak(text);
    } catch (error) {
      if (!mounted) return;
      setState(() => _speaking = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('系统朗读不可用')));
    }
  }

  @override
  void dispose() {
    _stopSpeech();
    super.dispose();
  }

  Future<_ReadingContent> _readChapter(int chapter) async {
    final prefs = await _prefs;
    final key = '${_position}_cache';
    IduanJuObject previous = {};
    try { previous = idjObject(jsonDecode(prefs.getString(key) ?? '{}')); }
    on FormatException { /* Discard the unreadable cache. */ }
    final id = '$chapter:${_names[chapter]}';
    try {
      final content = await widget.load(chapter);
      if (!widget.keyName.startsWith('local_') && content.text.isNotEmpty &&
          utf8.encode(content.text).length <= 96*1024) {
        previous.remove(id);
        previous[id] = content.text;
        while (previous.length > 12) { previous.remove(previous.keys.first); }
        await prefs.setString(key,jsonEncode(previous));
      }
      return content;
    } catch (_) {
      if (previous[id] case final String cached) {
        return (text:cached,images:const <Future<Uint8List> Function()>[],audio:null);
      }
      rethrow;
    }
  }

  Future<void> _audio(Future<TvBoxPlayback> Function() resolve) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      setState(_stopSpeech);
      final audio = await resolve();
      if (mounted) {
        final prefs = await _prefs;
        if (!mounted) return;
        await _open(context,PlayPage(videoUrl:audio.url.toString(),
          title:widget.title,httpHeaders:audio.headers,isLive:false,
          enhancedGestures:true, enhancedPreferences:prefs));
      }
    } catch (error) {
      if (mounted) messenger.showSnackBar(SnackBar(content:Text(_failure(error))));
    }
  }

  Widget _image(int chapter, int index, Future<Uint8List> Function() load) {
    final key = '$chapter/$index';
    if (_imageCache.length >= 18 && !_imageCache.containsKey(key)) {
      _imageCache.remove(_imageCache.keys.first);
    }
    return FutureBuilder(
    future:_imageCache.putIfAbsent(key, load),
    builder:(context,snapshot)=>snapshot.hasData
        ? Image.memory(snapshot.data!,width:double.infinity,fit:BoxFit.contain,
          errorBuilder:(_, _, _) => const Icon(Icons.broken_image_outlined))
        : SizedBox(height:180,child:Center(child:snapshot.hasError
            ? TextButton.icon(onPressed: () => setState(() => _imageCache.remove(key)),
                icon: const Icon(Icons.broken_image_outlined), label: const Text('重试'))
            : const CircularProgressIndicator())),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final chapter = _chapter;
    final current = _cache.putIfAbsent(chapter,()=>_readChapter(chapter));
    final foreground = switch (_theme) { 1 => const Color(0xFF342719), 2 => Colors.white70, _ => null };
    final background = switch (_theme) { 1 => const Color(0xFFF4E6CC), 2 => const Color(0xFF151515), _ => null };
    final next = chapter + 1 < _names.length || _hasMore ? _advance : null;
    return Scaffold(
      backgroundColor:background,
      appBar:AppBar(title:Text(_names[chapter].isEmpty ? widget.title : _names[chapter]),
        actions:[
          FutureBuilder(future: current, builder: (context, snapshot) {
            final contents = snapshot.data;
            if (contents == null || contents.images.isNotEmpty) return const SizedBox.shrink();
            return Row(mainAxisSize: MainAxisSize.min, children: [
              if (contents.audio case final audio?)
                IconButton(tooltip: '有声书', icon: const Icon(Icons.headphones), onPressed: () => _audio(audio)),
              if (IduanJuDevice.supportsSpeech && contents.text.trim().isNotEmpty)
                IconButton(tooltip: _speaking ? '停止朗读' : '系统朗读',
                  icon: Icon(_speaking ? Icons.stop_circle_outlined : Icons.record_voice_over_outlined),
                  onPressed: () => _speak(contents.text)),
            ]);
          }),
          if (!widget.comic)
          IconButton(tooltip:'字号',icon:const Icon(Icons.text_fields),
            onPressed: () {
              setState(() => _font = _font >= 29 ? 15 : _font + 2);
              _prefs.then((prefs) => prefs.setDouble('iduanju_reader_font', _font));
            }),
          PopupMenuButton<_ReadingMode>(tooltip: '阅读方式', icon: const Icon(Icons.auto_stories_outlined),
            onSelected: (mode) {
              setState(() => _mode = mode);
              _prefs.then((prefs) => prefs.setInt(widget.comic
                ? 'iduanju_comic_mode' : 'iduanju_reader_mode', mode.index));
            },
            itemBuilder: (context) => [
              for (final mode in _ReadingMode.values)
                CheckedPopupMenuItem(value: mode, checked: _mode == mode,
                  child: Text(['滚动阅读', '平滑翻页', '仿真翻页'][mode.index])),
            ]),
          IconButton(tooltip:'切换阅读主题',icon:const Icon(Icons.palette_outlined),
            onPressed: () {
              setState(() => _theme = (_theme + 1) % 3);
              _prefs.then((prefs) => prefs.setInt('iduanju_reader_theme', _theme));
            }),
        ],
      ),
      body:FutureBuilder(future:current,builder:(context,snapshot) {
        if (snapshot.hasError) return _ErrorRow(_failure(snapshot.error!),retry:()=>setState(()=>_cache.remove(chapter)));
        if (!snapshot.hasData) return const Center(child:CircularProgressIndicator());
        final contents = snapshot.data!;
        final images = contents.images;
        final text = contents.text;
        final style = TextStyle(fontSize:_font,height:1.7,color:foreground);
        if (text.isEmpty && images.isEmpty) return const Center(child: Text('本章没有可读内容'));
        if (chapter + 1 < _names.length && !_cache.containsKey(chapter + 1)) {
          final prefetch = _readChapter(chapter + 1);
          // The error remains available for the reader to display when opened.
          unawaited(prefetch.then<void>((_) {}, onError: (Object _) {}));
          _cache[chapter + 1] = prefetch;
        }
        return LayoutBuilder(builder: (context, constraints) {
          final lines = math.max(1, ((constraints.maxHeight - 48) / (_font * 1.7)).floor());
          final columns = math.max(1, ((constraints.maxWidth - 48) / _font).floor());
          final chunks = images.isNotEmpty ? const <String>[] :
              _mode == _ReadingMode.scroll ? _chunks(text, 2400) : _chunks(text, lines * columns);
          final count = images.isEmpty ? chunks.length : images.length;
          return _ReadingViewport(
            key: ValueKey((chapter, _mode, count)), mode: _mode, count: count,
            progress: _progress, background: background ?? Theme.of(context).scaffoldBackgroundColor,
            onProgress: _remember, next: next,
            item: (index) => images.isNotEmpty ? _image(chapter,index,images[index]) :
              Padding(padding: const EdgeInsets.all(22), child: SelectableText(chunks[index], style: style)),
          );
        });
      }),
      bottomNavigationBar:SafeArea(child:Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[
        TextButton(onPressed:chapter == 0 ? null : ()=>_move(chapter-1),child:const Text('上一章')),
        Text('${chapter+1} / ${_names.length}'),
        TextButton(onPressed: _loadingMore ? null : next, child: const Text('下一章')),
      ])),
    );
  }
}

class _ReadingViewport extends StatefulWidget {
  const _ReadingViewport({super.key, required this.mode, required this.count,
    required this.progress, required this.background, required this.onProgress,
    required this.next, required this.item});

  final _ReadingMode mode;
  final int count;
  final double progress;
  final Color background;
  final ValueChanged<double> onProgress;
  final VoidCallback? next;
  final Widget Function(int) item;

  @override
  State<_ReadingViewport> createState() => _ReadingViewportState();
}

class _ReadingViewportState extends State<_ReadingViewport> {
  late final _page = PageController(initialPage:
      (widget.progress * math.max(0, widget.count - 1)).round(), keepPage: false);
  final _scroll = ScrollController(keepScrollOffset: false);
  double _overscroll = 0;
  bool _advancing = false;

  @override
  void initState() {
    super.initState();
    if (widget.mode == _ReadingMode.scroll && widget.progress > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent * widget.progress);
        }
      });
    }
  }

  @override
  void dispose() {
    _page.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _trackScroll(ScrollNotification notification) {
    if (notification.depth != 0 || _advancing) return false;
    if (notification is ScrollStartNotification) _overscroll = 0;
    if (notification is ScrollUpdateNotification && widget.mode == _ReadingMode.scroll) {
      final metrics = notification.metrics;
      if (metrics.maxScrollExtent > 0) widget.onProgress(metrics.pixels / metrics.maxScrollExtent);
    }
    if (notification is OverscrollNotification && notification.dragDetails != null &&
        notification.metrics.extentAfter <= 1 && notification.overscroll > 0) {
      _overscroll += notification.overscroll;
      final next = widget.next;
      if (_overscroll >= 45 && next != null) {
        _advancing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            next();
            _advancing = false;
          }
        });
      }
    }
    return false;
  }

  Widget _item(int index) => index == widget.count
      ? Center(child: TextButton(onPressed: widget.next,
          child: Text(widget.next == null ? '已读完' : '下一章')))
      : widget.item(index);

  @override
  Widget build(BuildContext context) {
    final viewport = widget.mode == _ReadingMode.scroll
        ? ListView.builder(controller: _scroll, itemCount: widget.count + 1,
            physics: const ClampingScrollPhysics(), itemBuilder: (_, index) => _item(index))
        : PageView.builder(controller: _page, itemCount: widget.count + 1,
            physics: const ClampingScrollPhysics(),
            onPageChanged: (index) => widget.onProgress(index / math.max(1, widget.count - 1)),
            itemBuilder: (context, index) {
              final page = SingleChildScrollView(child: _item(index));
              if (widget.mode != _ReadingMode.flip) return page;
              return AnimatedBuilder(animation: _page, child: page, builder: (context, child) {
                final offset = (index - (_page.hasClients ? _page.page ?? _page.initialPage : _page.initialPage))
                    .clamp(-1.0, 1.0);
                return Transform(alignment: offset < 0 ? Alignment.centerRight : Alignment.centerLeft,
                  transform: Matrix4.identity()..setEntry(3, 2, .001)..rotateY(offset * .9),
                  child: DecoratedBox(decoration: BoxDecoration(color: widget.background,
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: offset.abs() * .25),
                      blurRadius: 16)]), child: child),
                );
              });
            });
    return NotificationListener<ScrollNotification>(onNotification: _trackScroll, child: viewport);
  }
}

List<String> _chunks(String text, int limit) {
  final result = <String>[];
  var start = 0;
  while (start < text.length) {
    var end = (start+limit).clamp(0,text.length);
    if (end < text.length && text.codeUnitAt(end) >= 0xDC00 && text.codeUnitAt(end) <= 0xDFFF) {
      end++;
    }
    result.add(text.substring(start,end));
    start = end;
  }
  return result;
}

List<String> _bookSections(Uint8List bytes, {required bool epub}) {
  if (!epub) {
    final text = utf8.decode(bytes,allowMalformed:true).replaceFirst('\uFEFF','');
    final sections = _chunks(text,4500);
    if (sections.isEmpty) throw const FormatException('TXT 没有可读内容');
    return sections;
  }
  final archive = ZipDecoder().decodeBytes(bytes);
  if (archive.files.length > 3000) throw const FormatException('EPUB 文件条目过多');
  String read(String name) {
    final entry = archive.findFile(name);
    if (entry == null || entry.size > 1024*1024) throw const FormatException('EPUB 章节缺失或过大');
    return utf8.decode(entry.content,allowMalformed:true);
  }
  final container = XmlDocument.parse(read('META-INF/container.xml'));
  final path = container.descendants.whereType<XmlElement>()
      .firstWhere((e)=>e.name.local=='rootfile').getAttribute('full-path')!;
  final package = XmlDocument.parse(read(path));
  final files = {
    for (final element in package.descendants.whereType<XmlElement>())
      if (element.name.local == 'item' && element.getAttribute('id') != null)
        element.getAttribute('id')!:element.getAttribute('href'),
  };
  final result = <String>[];
  var total = 0;
  for (final element in package.descendants.whereType<XmlElement>().where((e)=>e.name.local=='itemref')) {
    final href = files[element.getAttribute('idref')];
    if (href == null) continue;
    final address = Uri.parse(path).resolve(href);
    if (address.hasScheme || address.hasAuthority) continue;
    final doc = html.parse(read(Uri.decodeComponent(address.path)));
    for (final block in doc.querySelectorAll('p, h1, h2, h3, br')) { block.append(html.parseFragment('\n')); }
    final text = doc.body?.text.trim() ?? '';
    total += text.length;
    if (total > 12*1024*1024) throw const FormatException('EPUB 正文过大');
    if (text.isNotEmpty) result.add(text);
  }
  if (result.isEmpty) throw const FormatException('EPUB 没有可读章节');
  return result;
}
