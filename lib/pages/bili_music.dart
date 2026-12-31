import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/bili_music_service.dart';
import '../widgets/bili_audio_player.dart';

/// Bili音乐 (Jason 1.1.73 phase 1, 1.1.75 phase 2): content-first
/// home like bili-music — 私人 FM / 每日推荐 cards and
/// QQ音乐/网易云/Bilibili 热歌榜 charts browse and play signed
/// out; login (QR scan or tap-to-open Bilibili app) only unlocks
/// 我的收藏夹. Search finds resources by keyword, not folder ID
/// (public-folder ID stays as a secondary entry under 我的).
/// Entry points unchanged: sidebar under 收藏 on
/// Windows/tablet/iPad, bili logo beside FM on phones, no TV.
class BiliMusicPage extends StatefulWidget {
  const BiliMusicPage({super.key});

  @override
  State<BiliMusicPage> createState() => _BiliMusicPageState();
}

enum _Section { home, mine }

class _BiliMusicPageState extends State<BiliMusicPage> {
  final _service = BiliMusicService.instance;
  final _publicIdController = TextEditingController();
  final _searchController = TextEditingController();

  _Section _section = _Section.home;
  bool _loading = true;
  String? _error;

  BiliChartSource _chartSource = BiliChartSource.qq;
  final _charts = <BiliChartSource, List<BiliTrack>>{};
  bool _chartLoading = false;
  String? _chartError;

  String _searchKeyword = '';
  List<BiliTrack> _searchTracks = const [];
  int _searchPage = 0;
  bool _searchHasMore = false;
  bool _searching = false;
  String? _searchError;

  List<BiliFolder> _folders = const [];
  BiliFolder? _currentFolder;
  List<BiliTrack> _tracks = const [];
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _folderLoading = false;

  bool get _inSearch => _searchKeyword.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _publicIdController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _service.loadSession();
      if (_service.isLoggedIn) {
        try {
          await _service.refreshProfile();
        } on BiliException catch (e) {
          if (e.code == -101) {
            if (mounted) setState(() => _folders = const []);
          } else {
            rethrow;
          }
        }
      }
      _folders = _service.isLoggedIn
          ? await _service.fetchMyFolders()
          : await _service.localFolders();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is BiliException
              ? error.message
              : '加载失败，请检查网络后重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    unawaited(_loadChart(_chartSource));
  }

  Future<void> _loadChart(BiliChartSource source, {bool force = false}) async {
    if (!force && _charts.containsKey(source)) {
      setState(() {
        _chartSource = source;
        _chartError = null;
      });
      return;
    }
    setState(() {
      _chartSource = source;
      _chartLoading = true;
      _chartError = null;
    });
    try {
      final tracks = await _service.fetchChart(source);
      if (!mounted) return;
      setState(() => _charts[source] = tracks);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _chartError = error is BiliException
            ? error.message
            : '榜单加载失败，请重试。',
      );
      if (_charts.isEmpty && source != BiliChartSource.bili) {
        unawaited(_loadChart(BiliChartSource.bili));
      }
    } finally {
      if (mounted) setState(() => _chartLoading = false);
    }
  }

  List<BiliTrack> get _homeChart =>
      _charts[_chartSource] ??
      _charts[BiliChartSource.bili] ??
      _charts.values.firstOrNull ??
      const [];

  void _playDaily() {
    final daily = BiliMusicService.dailyTracks(_homeChart);
    if (daily.isEmpty) return;
    unawaited(BiliAudioPlayerController.instance.playQueue(daily, 0));
  }

  void _playFm() {
    final pool = [..._homeChart];
    if (pool.isEmpty) return;
    pool.shuffle(Random());
    unawaited(BiliAudioPlayerController.instance.playQueue(pool, 0));
  }

  Future<void> _search(String keyword, {bool more = false}) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return;
    setState(() {
      _searching = true;
      _searchError = null;
      if (!more) {
        _searchKeyword = kw;
        _searchTracks = const [];
        _searchPage = 0;
        _searchHasMore = false;
      }
    });
    try {
      final result = await _service.searchVideos(
        kw,
        page: more ? _searchPage + 1 : 1,
      );
      if (!mounted) return;
      setState(() {
        _searchTracks = more
            ? [..._searchTracks, ...result.tracks]
            : result.tracks;
        _searchPage = more ? _searchPage + 1 : 1;
        _searchHasMore = result.hasMore;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _searchError = error is BiliException
              ? error.message
              : '搜索失败，请重试。',
        );
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {
      _searchKeyword = '';
      _searchTracks = const [];
      _searchError = null;
    });
  }

  Future<void> _openFolder(BiliFolder folder) async {
    setState(() {
      _currentFolder = folder;
      _tracks = const [];
      _page = 0;
      _hasMore = false;
      _folderLoading = true;
    });
    try {
      if (folder.id.startsWith('local:')) {
        final tracks = await _service.localFolderTracks(folder.id);
        if (!mounted) return;
        setState(() {
          _tracks = tracks;
          _page = 1;
          _hasMore = false;
        });
        return;
      }
      final result = await _service.fetchFolderPage(folder.id, page: 1);
      if (!mounted) return;
      setState(() {
        _currentFolder = result.folder;
        _tracks = result.tracks;
        _page = 1;
        _hasMore = result.hasMore;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BiliException ? error.message : '打开收藏夹失败，请重试。',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _folderLoading = false);
    }
  }

  Future<void> _loadMore() async {
    final folder = _currentFolder;
    if (folder == null || !_hasMore || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final result = await _service.fetchFolderPage(folder.id, page: _page + 1);
      if (!mounted) return;
      setState(() {
        _tracks = [..._tracks, ...result.tracks];
        _page = result.page;
        _hasMore = result.hasMore;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BiliException ? error.message : '加载更多失败，请重试。',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _login() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _BiliLoginDialog(),
    );
    if (ok == true && mounted) {
      setState(() => _section = _Section.mine);
      await _load();
    }
  }

  Future<void> _logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出 B站登录？'),
        content: const Text('退出后我的收藏夹不可用，榜单和搜索仍可正常使用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _service.logout();
    if (!mounted) return;
    setState(() {
      _currentFolder = null;
      _tracks = const [];
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width > 800;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bili音乐'),
        actions: [
          IconButton(
            icon: const Icon(LucideIcons.refreshCw),
            tooltip: '刷新',
            onPressed: _loading
                ? null
                : () {
                    _charts.clear();
                    _load();
                  },
          ),
        ],
      ),
      body: Column(
        children: [
          _searchBar(theme),
          if (_error != null)
            MaterialBanner(
              content: Text(_error!),
              actions: [TextButton(onPressed: _load, child: const Text('重试'))],
            ),
          Expanded(
            child: _inSearch
                ? _searchBody(theme)
                : wide
                ? _wideBody(theme)
                : _narrowBody(theme),
          ),
        ],
      ),
    );
  }

  Widget _searchBar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: TextField(
        controller: _searchController,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索歌曲 / 视频资源',
          prefixIcon: const Icon(LucideIcons.search, size: 20),
          suffixIcon: _inSearch
              ? IconButton(
                  icon: const Icon(LucideIcons.x, size: 18),
                  tooltip: '清除搜索',
                  onPressed: _clearSearch,
                )
              : null,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
          isDense: true,
        ),
        onSubmitted: (v) => unawaited(_search(v)),
      ),
    );
  }

  Widget _wideBody(ThemeData theme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 220,
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              _userCard(theme),
              const SizedBox(height: 12),
              _navTile(
                theme,
                icon: LucideIcons.home,
                label: '推荐',
                selected: _section == _Section.home,
                onTap: () => setState(() => _section = _Section.home),
              ),
              _navTile(
                theme,
                icon: LucideIcons.heart,
                label: '我的收藏',
                selected: _section == _Section.mine,
                onTap: () => setState(() => _section = _Section.mine),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: _section == _Section.home
              ? _homeBody(theme)
              : _mineBody(theme),
        ),
      ],
    );
  }

  Widget _narrowBody(ThemeData theme) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('推荐'),
                selected: _section == _Section.home,
                onSelected: (_) => setState(() => _section = _Section.home),
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('我的'),
                selected: _section == _Section.mine,
                onSelected: (_) => setState(() => _section = _Section.mine),
              ),
              const Spacer(),
              _userChip(theme),
            ],
          ),
        ),
        Expanded(
          child: _section == _Section.home
              ? _homeBody(theme)
              : _mineBody(theme),
        ),
      ],
    );
  }

  Widget _navTile(
    ThemeData theme, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Card(
      color: selected ? theme.colorScheme.primaryContainer : null,
      child: ListTile(
        leading: Icon(icon, size: 20),
        title: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
        onTap: onTap,
      ),
    );
  }

  Widget _userCard(ThemeData theme) {
    final session = _service.session;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _avatar(theme, session, 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    session.isLoggedIn ? (session.uname ?? 'B站用户') : '未登录',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              session.isLoggedIn
                  ? '凭据 ${session.maskedSessData} · 只存本机'
                  : '榜单搜索免登录，登录看我的收藏',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (session.isLoggedIn)
              OutlinedButton(onPressed: _logout, child: const Text('退出登录'))
            else
              FilledButton.icon(
                onPressed: _login,
                icon: const Icon(LucideIcons.logIn, size: 16),
                label: const Text('登录 B站'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _userChip(ThemeData theme) {
    final session = _service.session;
    if (session.isLoggedIn) {
      return ActionChip(
        avatar: _avatar(theme, session, 12),
        label: Text(session.uname ?? 'B站用户'),
        onPressed: _logout,
      );
    }
    return FilledButton.icon(
      onPressed: _login,
      icon: const Icon(LucideIcons.logIn, size: 16),
      label: const Text('登录'),
    );
  }

  Widget _avatar(ThemeData theme, BiliSession session, double radius) {
    return CircleAvatar(
      radius: radius,
      backgroundColor: theme.colorScheme.primaryContainer,
      backgroundImage: session.face != null && session.face!.isNotEmpty
          ? NetworkImage(session.face!, headers: const {'Referer': biliReferer})
          : null,
      child: session.face == null || session.face!.isEmpty
          ? Icon(LucideIcons.music, size: radius)
          : null,
    );
  }

  Widget _homeBody(ThemeData theme) {
    final now = DateTime.now();
    final daily = BiliMusicService.dailyTracks(_homeChart);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Row(
          children: [
            Expanded(
              child: _bigCard(
                theme,
                title: '私人 FM',
                subtitle: _homeChart.isEmpty
                    ? '榜单加载中…'
                    : '随机连播 · ${_homeChart.length} 首池',
                icon: LucideIcons.radio,
                cover: _homeChart.firstOrNull?.cover,
                onTap: _homeChart.isEmpty ? null : _playFm,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _bigCard(
                theme,
                title: '每日推荐',
                subtitle: daily.isEmpty ? '榜单加载中…' : '${daily.length} 首歌曲',
                icon: LucideIcons.calendarDays,
                dateText: '${now.day}',
                dateSub: '${now.month} 月',
                onTap: daily.isEmpty ? null : _playDaily,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            for (final (source, label) in const [
              (BiliChartSource.qq, 'QQ音乐热歌榜'),
              (BiliChartSource.netease, '网易云热歌榜'),
              (BiliChartSource.bili, 'Bilibili热门'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _chartSource == source,
                onSelected: (_) => unawaited(_loadChart(source)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_chartLoading && !_charts.containsKey(_chartSource))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_chartError != null && !_charts.containsKey(_chartSource))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              children: [
                Text(_chartError!, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () =>
                      unawaited(_loadChart(_chartSource, force: true)),
                  child: const Text('重试'),
                ),
              ],
            ),
          )
        else
          ..._trackTiles(theme, _charts[_chartSource] ?? const []),
      ],
    );
  }

  Widget _bigCard(
    ThemeData theme, {
    required String title,
    required String subtitle,
    required IconData icon,
    String? cover,
    String? dateText,
    String? dateSub,
    VoidCallback? onTap,
  }) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 110,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: dateText != null
                    ? Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            dateText,
                            style: TextStyle(
                              fontSize: 44,
                              fontWeight: FontWeight.w900,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                          Text(
                            dateSub ?? '',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ],
                      )
                    : cover != null && cover.isNotEmpty
                    ? Image.network(
                        cover,
                        fit: BoxFit.cover,
                        headers: const {
                          'Referer': biliReferer,
                          'User-Agent': biliUserAgent,
                        },
                        errorBuilder: (_, _, _) => Icon(
                          icon,
                          size: 44,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      )
                    : Icon(
                        icon,
                        size: 44,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  CircleAvatar(
                    radius: 18,
                    backgroundColor: theme.colorScheme.primary,
                    child: Icon(
                      LucideIcons.play,
                      size: 18,
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchBody(ThemeData theme) {
    if (_searching && _searchTracks.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_searchError != null && _searchTracks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_searchError!, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => unawaited(_search(_searchKeyword)),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_searchTracks.isEmpty) {
      return Center(child: Text('没搜到「$_searchKeyword」，换个关键词试试'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          '「$_searchKeyword」的搜索结果',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        ..._trackTiles(theme, _searchTracks),
        if (_searchHasMore)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: _searching
                  ? const CircularProgressIndicator()
                  : OutlinedButton(
                      onPressed: () =>
                          unawaited(_search(_searchKeyword, more: true)),
                      child: const Text('加载更多'),
                    ),
            ),
          ),
      ],
    );
  }

  Widget _mineBody(ThemeData theme) {
    if (!_service.isLoggedIn && _folders.isEmpty && _currentFolder == null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Icon(LucideIcons.heart, size: 48, color: theme.colorScheme.primary),
          const SizedBox(height: 12),
          const Text(
            '登录后看我的收藏夹',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            '榜单和搜索不用登录；登录只是为了收藏和播放自己的歌单。'
            '手机上点「App 登录」直接在哔哩哔哩里确认，不用扫码。',
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          Center(
            child: FilledButton.icon(
              onPressed: _login,
              icon: const Icon(LucideIcons.logIn),
              label: const Text('登录 B站'),
            ),
          ),
          const SizedBox(height: 32),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _publicIdController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '公开收藏夹 ID（次要入口）',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _browsePublic(),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(onPressed: _browsePublic, child: const Text('浏览')),
            ],
          ),
        ],
      );
    }
    final wide = MediaQuery.sizeOf(context).width > 800;
    final folderList = _folderList(theme, wide);
    final trackList = _folderTrackList(theme);
    if (wide && _folders.isNotEmpty) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 280, child: folderList),
          const VerticalDivider(width: 1),
          Expanded(child: trackList),
        ],
      );
    }
    return Column(
      children: [
        if (_folders.isNotEmpty) SizedBox(height: 120, child: folderList),
        Expanded(child: trackList),
      ],
    );
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_service.isLoggedIn ? '新建 B站收藏夹' : '新建本地收藏夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '收藏夹名称'),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || !mounted) return;
    try {
      final folder = _service.isLoggedIn
          ? await _service.createFolder(title)
          : await _service.createLocalFolder(title);
      if (!mounted) return;
      await _load();
      if (mounted) await _openFolder(folder);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is BiliException ? error.message : '创建收藏夹失败，请重试。',
            ),
          ),
        );
      }
    }
  }

  Future<void> _removeFromFolder(BiliTrack track) async {
    final folder = _currentFolder;
    if (folder == null) return;
    try {
      if (folder.id.startsWith('local:')) {
        await _service.removeLocalFavorite(folder.id, track);
      } else {
        await _service.dealFavorite(track: track, removeFolderIds: [folder.id]);
      }
      if (!mounted) return;
      setState(
        () => _tracks = [
          for (final t in _tracks)
            if (t.identity != track.identity) t,
        ],
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已移出收藏夹')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error is BiliException ? error.message : '移出失败，请重试。'),
          ),
        );
      }
    }
  }

  void _browsePublic() {
    final id = _publicIdController.text.trim();
    if (id.isEmpty) return;
    unawaited(_openFolder(BiliFolder(id: id, title: '公开收藏夹 $id')));
  }

  Widget _folderList(ThemeData theme, bool wide) {
    return ListView.builder(
      scrollDirection: wide ? Axis.vertical : Axis.horizontal,
      padding: const EdgeInsets.all(12),
      itemCount: _folders.length + 1,
      itemBuilder: (context, index) {
        if (index == _folders.length) {
          final tile = ListTile(
            leading: const Icon(LucideIcons.plus),
            title: Text(_service.isLoggedIn ? '新建收藏夹' : '新建本地收藏夹'),
            onTap: () => unawaited(_createFolder()),
          );
          return wide
              ? Card(child: tile)
              : SizedBox(width: 240, child: Card(child: tile));
        }
        final folder = _folders[index];
        final tile = ListTile(
          selected: folder.id == _currentFolder?.id,
          leading: BiliCover(url: folder.cover, size: 44),
          title: Text(
            folder.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('${folder.mediaCount} 首'),
          onTap: () => unawaited(_openFolder(folder)),
        );
        return wide
            ? Card(child: tile)
            : SizedBox(width: 240, child: Card(child: tile));
      },
    );
  }

  Widget _folderTrackList(ThemeData theme) {
    if (_folderLoading) return const Center(child: CircularProgressIndicator());
    if (_currentFolder == null) {
      return const Center(child: Text('选择一个收藏夹'));
    }
    if (_tracks.isEmpty) {
      return const Center(child: Text('这个收藏夹里没有可播放的视频'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: [
        ..._trackTiles(theme, _tracks),
        if (_hasMore)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: _loadingMore
                  ? const CircularProgressIndicator()
                  : OutlinedButton(
                      onPressed: _loadMore,
                      child: const Text('加载更多'),
                    ),
            ),
          ),
      ],
    );
  }

  List<Widget> _trackTiles(ThemeData theme, List<BiliTrack> tracks) {
    final player = BiliAudioPlayerController.instance;
    return [
      for (var i = 0; i < tracks.length; i++)
        ListenableBuilder(
          listenable: player,
          builder: (context, _) {
            final track = tracks[i];
            final current = player.isCurrent(track);
            return Card(
              child: ListTile(
                leading: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: i < 3
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurface.withValues(
                                  alpha: 0.55,
                                ),
                        ),
                      ),
                    ),
                    BiliCover(url: track.cover, size: 48),
                  ],
                ),
                title: Text(
                  track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: current ? FontWeight.w800 : FontWeight.w600,
                    color: current ? theme.colorScheme.primary : null,
                  ),
                ),
                subtitle: Text(
                  [
                    track.author,
                    track.durationText,
                    if ((track.durationSeconds ?? 0) >= 3600) '合集 · 点开选集',
                  ].where((s) => s.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(LucideIcons.heart, size: 20),
                      tooltip: '收藏',
                      onPressed: () =>
                          unawaited(showBiliFavoriteSheet(context, track)),
                    ),
                    if (_section == _Section.mine && _currentFolder != null)
                      IconButton(
                        icon: const Icon(LucideIcons.trash2, size: 20),
                        tooltip: '移出收藏夹',
                        onPressed: () => unawaited(_removeFromFolder(track)),
                      ),
                    // Immediate tap feedback (Jason 1.1.78:
                    // 点击没反应): spinner while resolving,
                    // alert when this track failed.
                    if (current && player.loading)
                      const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else if (current && player.error != null)
                      Icon(
                        LucideIcons.alertCircle,
                        color: Theme.of(context).colorScheme.error,
                      )
                    else
                      Icon(
                        current && player.isPlaying
                            ? LucideIcons.pause
                            : LucideIcons.play,
                      ),
                  ],
                ),
                onTap: () {
                  if (current) {
                    unawaited(player.toggle());
                  } else {
                    unawaited(player.playQueue(tracks, i));
                  }
                },
              ),
            );
          },
        ),
    ];
  }
}

/// Login dialog: QR scan (other device) or App login (same phone:
/// opens the Bilibili app on the confirm page, polling continues
/// here and completes when the user returns).
class _BiliLoginDialog extends StatefulWidget {
  const _BiliLoginDialog();

  @override
  State<_BiliLoginDialog> createState() => _BiliLoginDialogState();
}

class _BiliLoginDialogState extends State<_BiliLoginDialog> {
  final _service = BiliMusicService.instance;
  Timer? _timer;
  String? _qrUrl;
  String? _key;
  String _status = '正在生成二维码…';
  bool _expired = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    unawaited(_generate());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _generate() async {
    _timer?.cancel();
    setState(() {
      _qrUrl = null;
      _expired = false;
      _status = '正在生成二维码…';
    });
    try {
      final qr = await _service.generateQrCode();
      if (!mounted) return;
      setState(() {
        _qrUrl = qr.url;
        _key = qr.key;
        _status = '用哔哩哔哩 App 扫码，或点下方 App 登录';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _status = error is BiliException ? error.message : '生成二维码失败，请重试。',
        );
      }
    }
  }

  Future<void> _appLogin() async {
    final qrUrl = _qrUrl;
    if (qrUrl == null) return;
    // Jason 1.1.77: 点击不跳转. Try the bilibili:// route, then
    // the passport https app-link; canLaunchUrl first so a
    // missing app reports honestly instead of silently failing.
    var launched = false;
    for (final candidate in biliAppLoginCandidates(qrUrl)) {
      try {
        if (!await canLaunchUrl(candidate)) continue;
        launched = await launchUrl(
          candidate,
          mode: LaunchMode.externalNonBrowserApplication,
        );
      } catch (_) {
        launched = false;
      }
      if (launched) break;
    }
    if (!mounted) return;
    setState(
      () => _status = launched
          ? '已打开哔哩哔哩，请在 App 里确认登录，确认后回到这里'
          : '没能打开哔哩哔哩 App（可能没安装），请改用扫码登录',
    );
  }

  Future<void> _poll() async {
    final key = _key;
    if (key == null || _done) return;
    try {
      final result = await _service.pollQrCode(key);
      if (!mounted || _done) return;
      switch (result.state) {
        case BiliQrState.waitingScan:
          break;
        case BiliQrState.scanned:
          setState(() => _status = '已扫码，请在哔哩哔哩里确认登录');
        case BiliQrState.expired:
          _timer?.cancel();
          setState(() {
            _expired = true;
            _status = '二维码已过期，请刷新';
          });
        case BiliQrState.success:
          _done = true;
          _timer?.cancel();
          Navigator.pop(context, true);
        case BiliQrState.unknown:
          if (result.message.isNotEmpty) {
            setState(() => _status = result.message);
          }
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _status = error is BiliException
              ? error.message
              : '轮询登录状态失败，请重试。',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('登录 B站'),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 220,
              height: 220,
              child: _qrUrl == null
                  ? const Center(child: CircularProgressIndicator())
                  : QrImageView(
                      data: _qrUrl!,
                      size: 220,
                      backgroundColor: Colors.white,
                    ),
            ),
            const SizedBox(height: 16),
            Text(_status, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _qrUrl == null || _expired ? null : _appLogin,
              icon: const Icon(LucideIcons.smartphone, size: 18),
              label: const Text('App 登录（本机确认）'),
            ),
            const SizedBox(height: 8),
            const Text(
              '手机上点 App 登录直接在哔哩哔哩里确认，不用扫码。'
              '登录凭据只保存在本机，不会上传。',
              style: TextStyle(fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      actions: [
        if (_expired || _qrUrl == null)
          TextButton(onPressed: _generate, child: const Text('刷新二维码')),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
