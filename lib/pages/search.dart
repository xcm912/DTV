import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/cms_service.dart';
import '../services/video_result_grouping.dart';
import '../services/config_service.dart';
import '../services/hiker_service.dart';
import '../services/catpaw_service.dart';
import '../services/tvbox_service.dart';
import '../services/media_server_service.dart';
import '../services/web_source_discovery.dart';
import '../services/web_source_service.dart';
import '../models/site.dart';
import '../models/movie.dart';
import '../widgets/zen_ui.dart';
import '../widgets/remote_action.dart';
import '../widgets/qr_input_panel.dart';
import '../services/qr_input_service.dart';
import '../providers/android_tv_provider.dart';
import '../widgets/hiker_cover.dart';
import '../providers/settings_provider.dart';
import 'video_detail.dart';
import 'hiker.dart';
import 'media_servers.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'search text field');
  // TV: the search bar itself is the focus stop, not the text field.
  // Focusing the field on page entry popped the system keyboard and
  // trapped D-pad up/down, so the QR button below was unreachable
  // (Jason's screenshot). Confirm on the bar enters editing mode.
  final FocusNode _searchBarFocus = FocusNode(debugLabel: 'search bar');
  final FocusNode _qrFocus = FocusNode(debugLabel: 'qr search button');
  final FocusNode _firstResultFocus = FocusNode(debugLabel: 'first search result');
  bool _pendingFirstResultFocus = false;
  bool _editing = false;
  bool _searchBarFocused = false;
  
  List<VideoDetail> _results = [];
  Map<String, List<VideoDetail>> _aggregatedResults = {};
  List<String> _history = [];
  
  bool _isLoading = false;
  bool _isSearching = false;
  bool _noSitesConfigured = false;
  int _searchRequest = 0;
  String? _activeQuery;
  StreamSubscription<List<VideoDetail>>? _searchSubscription;

  @override
  void initState() {
    super.initState();
    _loadHistory();
    unawaited(ref.read(tvBoxServiceProvider).warmUp());
    unawaited(ref.read(catPawServiceProvider).warmUp());
    _focusNode.addListener(() {
      if (!_focusNode.hasFocus && _editing && mounted) {
        setState(() => _editing = false);
      }
    });
    _focusNode.onKeyEvent = (node, event) {
      if (event is! KeyDownEvent) return KeyEventResult.ignored;
      // While the system keyboard is open it consumes D-pad itself;
      // these only fire once it is dismissed, when focus would
      // otherwise be trapped in the field.
      switch (event.logicalKey) {
        case LogicalKeyboardKey.arrowDown:
          _qrFocus.requestFocus();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.arrowUp:
        case LogicalKeyboardKey.escape:
        case LogicalKeyboardKey.goBack:
          _searchBarFocus.requestFocus();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.select:
          // Keyboard dismissed but still editing: confirm reopens it.
          SystemChannels.textInput.invokeMethod<void>('TextInput.show');
          return KeyEventResult.handled;
        default:
          return KeyEventResult.ignored;
      }
    };
    _controller.addListener(() {
      if (_controller.text.isEmpty && _isSearching) {
        _searchRequest++;
        _activeQuery = null;
        unawaited(_searchSubscription?.cancel());
        _searchSubscription = null;
        setState(() {
          _isSearching = false;
          _isLoading = false;
          _results = [];
          _aggregatedResults = {};
          _noSitesConfigured = false;
        });
      }
    });
  }

  @override
  void dispose() {
    unawaited(_searchSubscription?.cancel());
    _controller.dispose();
    _focusNode.dispose();
    _searchBarFocus.dispose();
    _qrFocus.dispose();
    _firstResultFocus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _history = prefs.getStringList('search_history') ?? [];
    });
  }

  Future<void> _saveHistory(String query) async {
    if (query.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _history.remove(query);
    _history.insert(0, query);
    if (_history.length > 15) _history = _history.sublist(0, 15);
    await prefs.setStringList('search_history', _history);
    if (mounted) setState(() {});
  }

  Future<void> _deleteHistory(String query) async {
    final prefs = await SharedPreferences.getInstance();
    _history.remove(query);
    await prefs.setStringList('search_history', _history);
    setState(() {});
  }

  Future<void> _clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('search_history');
    setState(() => _history = []);
  }

  void _handleSearch([String? query, bool saveHistory = true]) async {
    final searchText = query ?? _controller.text.trim();
    if (searchText.isEmpty) return;
    if (query != null) _controller.text = query;
    _activeQuery = searchText;
    final request = ++_searchRequest;
    unawaited(_searchSubscription?.cancel());
    _searchSubscription = null;
    _focusNode.unfocus();
    // On TV, submitting search should land the remote on the first
    // result, not bounce focus back to the sidebar.
    _pendingFirstResultFocus =
        isTvMode(context, ref.read(androidTvProvider).value ?? false);
    
    setState(() {
      _isLoading = true;
      _isSearching = true;
      _results = [];
      _aggregatedResults = {};
      _noSitesConfigured = false;
    });

    if (saveHistory) _saveHistory(searchText);

    final cmsService = ref.read(cmsServiceProvider);
    final configService = ref.read(configServiceProvider);
    final tvBoxService = ref.read(tvBoxServiceProvider);
    final hikerService = ref.read(hikerServiceProvider);
    final webService = ref.read(webSourceServiceProvider);
    final catPawService = ref.read(catPawServiceProvider);
    final (sites, stations, miniPrograms, web, cats, embyServers) = await (
      configService.getSites().catchError((Object _) => <SiteConfig>[]),
      tvBoxService.sources().catchError((Object _) => <TvBoxSource>[]),
      HikerService.supported ? hikerService.sources().catchError((Object _) => <HikerSource>[]) : Future.value(<HikerSource>[]),
      webService.sources().catchError((Object _) => <WebSource>[]),
      catPawService.sources().catchError((Object _) => <CatPawSource>[]),
      ref.read(embyStoreProvider).servers().catchError((Object _) => <MediaServer>[]),
    ).wait;
    if (!mounted || request != _searchRequest) return;
    final activeSites = sites.where((s) => !s.disabled).toList();
    final tvBoxSources = stations.where((source) => source.enabled).toList();
    final hikerSources = miniPrograms.where((source) => source.enabled).toList();

    final websites = web.where((source) => source.enabled);
    final catSources = cats.where((source) => source.enabled);
    final emby = embyServers.where((server) => server.enabled).toList();
    if (activeSites.isEmpty && tvBoxSources.isEmpty && hikerSources.isEmpty && websites.isEmpty && catSources.isEmpty && emby.isEmpty) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _noSitesConfigured = true;
        });
      }
      return;
    }

    _searchSubscription = cmsService.searchAllStream(
      activeSites, searchText,
      publishTogether: true,
      extraSources: [
        for (final source in tvBoxSources) () => tvBoxService.search(source, searchText),
        // Emby has no in-page search (Jason); front-end search
        // covers every enabled Emby server.
        for (final server in emby)
          () async => [
            for (final item in await EmbyClient(server).search(searchText))
              VideoDetail(
                id: item.id,
                title: item.name,
                poster: item.imageUrl ?? '',
                playGroups: const [],
                source: 'emby:${server.id}',
                sourceName: 'Emby·${server.name}',
                year: item.productionYear?.toString(),
                desc: item.overview,
                typeName: item.type,
              ),
          ],
      ],
      catPawSources: [
        for (final source in catSources) () => catPawService.search(source, searchText),
      ],
      miniProgramSources: [
        for (final source in hikerSources) () => hikerService.search(source, searchText),
      ],
      webSources: [for (final source in websites) () => webService.search(source, searchText)],
    ).listen((allResults) {
      if (!mounted || request != _searchRequest) return;
      final filteredResults = _filterAndSortResults(allResults, searchText).take(1200).toList();
      
      // 聚合逻辑：按标题、年份和类型（集数）分组
      final aggregated = _groupResults(filteredResults);

      setState(() {
        _results = filteredResults;
        _aggregatedResults = aggregated;
        _isLoading = false;
      });
      if (_pendingFirstResultFocus && filteredResults.isNotEmpty) {
        _pendingFirstResultFocus = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            _firstResultFocus.requestFocus();
          }
        });
      }
    }, onDone: () {
      if (!mounted || request != _searchRequest) return;
      _searchSubscription = null;
      if (_isLoading) setState(() => _isLoading = false);
      if (_pendingFirstResultFocus) {
        // No results: put focus back on the search bar (not the text
        // field, which would pop the keyboard again).
        _pendingFirstResultFocus = false;
        _searchBarFocus.requestFocus();
      }
    });
  }

  Map<String, List<VideoDetail>> _groupResults(List<VideoDetail> results) =>
      VideoResultGrouping.byTitle(results);

  List<VideoDetail> _filterAndSortResults(List<VideoDetail> results, String query) {
    final q = query.replaceAll(' ', '').toLowerCase();
    final ranked = <({VideoDetail video, int exact, int year})>[];
    for (final video in results) {
      final title = video.title.replaceAll(' ', '').toLowerCase();
      if (video.needsSourceDetail || title.contains(q)) {
        ranked.add((
          video: video,
          exact: title == q ? 1 : 0,
          year: int.tryParse(video.year ?? '') ?? 0,
        ));
      }
    }
    ranked.sort((a, b) {
      final exact = b.exact.compareTo(a.exact);
      return exact == 0 ? b.year.compareTo(a.year) : exact;
    });
    return ranked.map((result) => result.video).toList();
  }

  @override
  Widget build(BuildContext context) {
    void refresh<T>(AsyncValue<List<T>>? previous, AsyncValue<List<T>> next) {
      final query = _activeQuery;
      if (query != null && previous?.hasValue == true && next is AsyncData &&
          !identical(previous?.value, next.value)) {
        _handleSearch(query, false);
      }
    }
    ref.listen(tvBoxSourcesProvider, refresh<TvBoxSource>);
    ref.listen(catPawSourcesProvider, refresh<CatPawSource>);
    ref.listen(hikerSourcesProvider, refresh<HikerSource>);
    ref.listen(webSourcesProvider, refresh<WebSource>);
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC = screenWidth > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final horizontalPadding = isPC ? 48.0 : 24.0;
    
    // 监听设置状态
    final isAggregate = ref.watch(aggregateSearchProvider);

    final availableWidth = screenWidth - (isPC ? 240 : 0) - (horizontalPadding * 2);
    final crossAxisCount = availableWidth > 800 ? 5 : (availableWidth > 600 ? 4 : (availableWidth > 400 ? 3 : 2));

    return ZenScaffold(
      body: CustomScrollView(
        slivers: [
          const ZenSliverAppBar(
            title: '搜索',
            subtitle: '探索海量影视资源',
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _buildSearchBar(theme),
                  const SizedBox(height: 8),
                  Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (node, event) {
                      // Explicit up: geometric traversal from the
                      // far-right QR button would not reliably land
                      // back on the search bar.
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.arrowUp &&
                          isTvMode(
                            context,
                            ref.read(androidTvProvider).value ?? false,
                          )) {
                        _searchBarFocus.requestFocus();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: QrInputButton(
                    focusNode: _qrFocus,
                    title: '扫码搜索',
                    label: '手机扫码输入关键词',
                    fields: const [QrFormField(key: 'q', label: '搜索关键词', required: true)],
                    onValues: (values) {
                      final q = (values['q'] ?? '').trim();
                      if (q.isEmpty) return;
                      _controller.text = q;
                      _handleSearch(q);
                    },
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 搜索状态栏：显示总数和聚合开关
          if (_isSearching && _results.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontalPadding, 12, horizontalPadding, 8),
                child: Row(
                  children: [
                    Text(
                      '共找到 ${_results.length} 个资源',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.secondary.withValues(alpha: 0.8),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const Spacer(),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '聚合',
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.colorScheme.secondary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Transform.scale(
                          scale: 0.8,
                          child: ZenSwitch(
                            value: isAggregate,
                            onChanged: (val) => ref.read(aggregateSearchProvider.notifier).setEnabled(val),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          if (!_isSearching)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontalPadding, vertical: 16),
                child: _buildHistorySection(theme),
              ),
            )
          else if (_isLoading && _results.isEmpty)
            _buildSkeletonGrid(horizontalPadding, crossAxisCount)
          else if (_isSearching && _results.isEmpty && !_isLoading)
            _buildEmptyState(theme)
          else ...[
            if (isAggregate)
              _buildAggregatedGrid(_aggregatedResults, horizontalPadding, crossAxisCount)
            else
              ..._buildGroupedSlivers(_results, horizontalPadding, crossAxisCount),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    );
  }

  Widget _buildAggregatedGrid(Map<String, List<VideoDetail>> aggregated, double padding, int crossAxisCount) {
    final entries = aggregated.values.toList();
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: padding, vertical: 16),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          childAspectRatio: 0.53,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final group = entries[index];
            final representative = group.first;
            return _buildMovieCard(representative, badge: '${VideoResultGrouping.bySource(group).length} 源', group: group,
                focusNode: index == 0 ? _firstResultFocus : null);
          },
          childCount: entries.length,
        ),
      ),
    );
  }

  List<Widget> _buildGroupedSlivers(List<VideoDetail> results, double padding, int crossAxisCount) {
    final widgets = <Widget>[];
    
    final sources = VideoResultGrouping.bySource(results).values.toList()
      ..sort((a, b) => a.first.sourceName.compareTo(b.first.sourceName));

    var isFirstGroup = true;
    for (final videos in sources) {
      final source = videos.first.sourceName;
      final items = VideoResultGrouping.byTitle(videos).values.toList();
      // 来源标题栏
      widgets.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(padding, 24, padding, 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Theme.of(context).primaryColor.withValues(alpha: 0.1), 
                    borderRadius: BorderRadius.circular(6)
                  ),
                  child: Text(
                    source, 
                    style: TextStyle(
                      color: Theme.of(context).primaryColor, 
                      fontSize: 12, 
                      fontWeight: FontWeight.bold
                    )
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${items.length} 个结果', 
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.secondary, 
                    fontSize: 11
                  )
                ),
              ],
            ),
          ),
        ),
      );
      
      // 该来源下的资源网格
      widgets.add(
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: padding),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 0.53,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) => _buildMovieCard(items[index].first, group: items[index],
                  badge: items[index].length > 1 ? '${items[index].length} 个版本' : null,
                  focusNode: isFirstGroup && index == 0 ? _firstResultFocus : null),
              childCount: items.length,
            ),
          ),
        ),
      );
      isFirstGroup = false;
    }
    return widgets;
  }

  void _startEditing() {
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  Widget _buildSearchBar(ThemeData theme) {
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final bar = Container(
      height: 48,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        // TV focus on the bar is just its own border turning blue —
        // no extra hoop around the whole bar.
        border: Border.all(
          color: isTv && (_searchBarFocused || _editing)
              ? RemoteAction.focusBorderColor
              : theme.dividerColor,
          width: isTv && (_searchBarFocused || _editing) ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(width: 14),
          Icon(LucideIcons.search, size: 18, color: theme.colorScheme.secondary.withValues(alpha: 0.7)),
          const SizedBox(width: 10),
          Expanded(
            // TV: until confirm is pressed the bar shows plain text,
            // so entering the page never focuses a text field (no
            // keyboard pop, D-pad stays free). Non-TV keeps the
            // always-live field for mouse/touch.
            child: isTv && !_editing
                ? GestureDetector(
                    onTap: _startEditing,
                    child: Text(
                      _controller.text.isEmpty
                          ? '搜索电影、剧集、综艺...'
                          : _controller.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: _controller.text.isEmpty ? 14 : 15,
                        color: _controller.text.isEmpty
                            ? theme.colorScheme.secondary.withValues(alpha: 0.5)
                            : null,
                      ),
                    ),
                  )
                : TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (val) => _handleSearch(),
                    style: const TextStyle(fontSize: 15, decoration: TextDecoration.none),
                    decoration: InputDecoration(
                      hintText: '搜索电影、剧集、综艺...',
                      hintStyle: TextStyle(color: theme.colorScheme.secondary.withValues(alpha: 0.5), fontSize: 14),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
          ),
          if (_controller.text.isNotEmpty)
            RemoteAction(
              onActivate: () {
                _controller.clear();
                setState(() => _isSearching = false);
                if (isTv) {
                  _searchBarFocus.requestFocus();
                } else {
                  _focusNode.requestFocus();
                }
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () {
                    _controller.clear();
                    setState(() => _isSearching = false);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Icon(LucideIcons.xCircle, size: 16, color: theme.colorScheme.secondary.withValues(alpha: 0.6)),
                  ),
                ),
              ),
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
    if (!isTv) return bar;
    return TvOwnFocusStyle(
      child: Focus(
      focusNode: _searchBarFocus,
      onFocusChange: (focused) {
        if (focused != _searchBarFocused && mounted) {
          setState(() => _searchBarFocused = focused);
        }
      },
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        switch (event.logicalKey) {
          case LogicalKeyboardKey.select:
          case LogicalKeyboardKey.enter:
          case LogicalKeyboardKey.space:
            _startEditing();
            return KeyEventResult.handled;
          case LogicalKeyboardKey.arrowDown:
            _qrFocus.requestFocus();
            return KeyEventResult.handled;
          default:
            return KeyEventResult.ignored;
        }
      },
        child: bar,
      ),
    );
  }

  Widget _buildHistorySection(ThemeData theme) {
    if (_history.isEmpty) return const SizedBox();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('最近搜索', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: TextButton(
                onPressed: _clearHistory,
                child: Text('清空', style: TextStyle(color: theme.colorScheme.secondary, fontSize: 12)),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _history.map((q) => _buildHistoryChip(theme, q)).toList(),
        ),
      ],
    );
  }

  Widget _buildHistoryChip(ThemeData theme, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RemoteAction(
            onActivate: () => _handleSearch(text),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _handleSearch(text),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(text, style: const TextStyle(fontSize: 13)),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          RemoteAction(
            onActivate: () => _deleteHistory(text),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => _deleteHistory(text),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(LucideIcons.x, size: 12, color: theme.colorScheme.secondary.withValues(alpha: 0.5)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonGrid(double padding, int count) {
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: padding, vertical: 16),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: count,
          mainAxisSpacing: 16,
          crossAxisSpacing: 16,
          childAspectRatio: 0.53,
        ),
        delegate: SliverChildBuilderDelegate((c, i) => _buildSkeletonCard(Theme.of(c)), childCount: 10),
      ),
    );
  }

  Future<void> _openResult(VideoDetail item, List<VideoDetail>? group) async {
    if (item.source.startsWith('emby:')) {
      final servers = await ref.read(embyStoreProvider).servers();
      if (!mounted) return;
      final server = servers
          .where((s) => s.id == item.source.substring(5) && s.enabled)
          .firstOrNull;
      if (server == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('此 Emby 服务器已停用或删除')),
        );
        return;
      }
      await openEmbyItem(
        context,
        server,
        EmbyItem(
          id: item.id,
          name: item.title,
          type: item.typeName ?? 'Movie',
          overview: item.desc,
          productionYear: int.tryParse(item.year ?? ''),
          imageUrl: item.poster.isEmpty ? null : item.poster,
        ),
      );
    } else if (item.isHiker && (group == null || group.length == 1)) {
      final sources = await ref.read(hikerServiceProvider).sources();
      if (!mounted) return;
      final source = sources.where((source) => source.id == item.source && source.enabled).firstOrNull;
      if (source == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('此海阔小程序已停用或删除')));
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => HikerVideoPage(source: source, video: item),
      ));
    } else {
      final subject = DoubanSubject(id: '', title: item.title, rate: '0.0', cover: item.poster, year: item.year);
      final candidates = (group ?? [item]).toList();
      final preferred = VideoResultGrouping.bySource(candidates).length == 1
          ? item : null;
      await openVideoDetailPage(
        context,
        ref,
        subject: subject,
        searchResults: candidates,
        preferredSource: preferred,
      );
    }
  }

  Widget _buildMovieCard(VideoDetail item, {String? badge, List<VideoDetail>? group, FocusNode? focusNode}) {
    final subject = DoubanSubject(id: '', title: item.title, rate: '0.0', cover: item.poster, year: item.year);
    return MovieCard(
      movie: subject,
      badge: badge,
      focusNode: focusNode,
      cover: item.isHiker ? HikerCover(address: item.poster) : null,
      onTap: () => _openResult(item, group),
    );
  }

  Widget _buildEmptyState(ThemeData theme) {
    final teenageMode = ref.watch(teenageModeProvider);
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: 100),
        child: Column(
          children: [
            Icon(
              _noSitesConfigured ? LucideIcons.alertCircle : LucideIcons.searchX, 
              size: 48, 
              color: theme.colorScheme.secondary.withValues(alpha: 0.3)
            ),
            const SizedBox(height: 16),
            Text(
              _noSitesConfigured ? '未配置有效视频源' : '未搜到匹配资源', 
              style: TextStyle(color: theme.colorScheme.secondary)
            ),
            if (!_noSitesConfigured && teenageMode) ...[
              const SizedBox(height: 8),
              const Text('青少年模式已开启，部分结果会被过滤'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSkeletonCard(ThemeData theme) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: -2.0, end: 2.0),
      duration: const Duration(milliseconds: 1500),
      builder: (context, value, child) {
        return ShaderMask(
          shaderCallback: (bounds) {
            return LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
              ],
              stops: [(value - 1).clamp(0.0, 1.0), value.clamp(0.0, 1.0), (value + 1).clamp(0.0, 1.0)],
            ).createShader(bounds);
          },
          child: Container(
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          ),
        );
      },
    );
  }
}
