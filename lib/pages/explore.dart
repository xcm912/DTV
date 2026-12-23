import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:go_router/go_router.dart';
import '../services/douban_service.dart';
import '../widgets/zen_ui.dart';
import '../widgets/douban_selector.dart';
import '../providers/android_tv_provider.dart';
import '../models/movie.dart';
import 'video_detail.dart';

class ExplorePage extends ConsumerStatefulWidget {
  final String title;
  final String type;

  const ExplorePage({super.key, required this.title, required this.type});

  @override
  ConsumerState<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends ConsumerState<ExplorePage> {
  late String primarySelection;
  late String secondarySelection;
  Map<String, String> multiLevelFilters = {};

  List<DoubanSubject> movies = [];
  bool _loading = false;
  bool _loadFailed = false;
  int? _nextStart = 0;
  int _loadGeneration = 0;
  bool get isLoading => _loading && movies.isEmpty;
  bool get isLoadingMore => _loading && movies.isNotEmpty;
  bool get hasMore => _nextStart != null;


  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    // 根据类型设置默认选择
    if (widget.type == 'movie') {
      primarySelection = '热门';
      secondarySelection = '全部';
    } else if (widget.type == 'tv') {
      primarySelection = '最近热门';
      secondarySelection = 'tv';
    } else if (widget.type == 'show') {
      primarySelection = '最近热门';
      secondarySelection = 'show';
    } else if (widget.type == 'anime') {
      primarySelection = '番剧';
      secondarySelection = '';
    } else {
      primarySelection = '热门';
      secondarySelection = '全部';
    }

    _scrollController.addListener(_onScroll);
    _loadData();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients &&
        _scrollController.position.extentAfter < 650 &&
        !_loadFailed) {
      _loadMoreData();
    }
  }

  Future<void> _loadData() async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = false;
      _loadFailed = false;
      movies = [];
      _nextStart = 0;
    });

    await _loadMoreData();
    if (mounted && generation == _loadGeneration && movies.isNotEmpty && !_loadFailed) {
      _loadMoreData();
    }
  }

  Future<void> _loadMoreData() async {
    final start = _nextStart;
    if (_loading || start == null) return;
    final generation = _loadGeneration;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });

    final service = ref.read(doubanServiceProvider);
    final existing = movies.map((item) => item.id.isEmpty ? item.title : item.id).toSet();
    var offset = start;
    try {
      for (var skipped = 0; skipped < 3; skipped++) {
        final page = await _fetchData(service, offset);
        if (!mounted || generation != _loadGeneration) return;
        final next = page.nextStart;
        if (next != null && next <= offset) {
          throw StateError('豆瓣没有推进分页位置');
        }
        final unique = page.items.where((item) =>
            existing.add(item.id.isEmpty ? item.title : item.id)).toList();
        if (unique.isNotEmpty || next == null) {
          setState(() {
            movies.addAll(unique);
            _nextStart = next;
            _loading = false;
          });
          return;
        }
        // Overlapping or non-movie rows can leave a page with no new posters.
        _nextStart = next;
        offset = next;
      }
      throw StateError('豆瓣连续返回重复内容');
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _loading = false;
          _loadFailed = true;
        });
      }
    }
  }

  Future<DoubanCatalogPage> _fetchData(DoubanService service, int pageStart) {
    final type = widget.type;
    if (type == 'anime') {
      final isSeries = primarySelection == '番剧';
      return service.getRecommendPage(
        isSeries ? 'tv' : 'movie',
        {'category': '动画', if (isSeries) 'format': '电视剧'},
        pageStart: pageStart,
      );
    }
    final kind = type == 'movie' ? 'movie' : 'tv';
    if (primarySelection == '全部') {
      final format = switch (type) { 'tv' => '电视剧', 'show' => '综艺', _ => null };
      return service.getRecommendPage(
        kind,
        {
          if (format != null) 'format': format,
          for (final filter in multiLevelFilters.entries)
            if (filter.value != 'all') filter.key: filter.value,
        },
        pageStart: pageStart,
      );
    }
    return service.getRexxarPage(
      kind,
      type == 'movie' ? primarySelection : secondarySelection,
      secondarySelection,
      pageStart: pageStart,
    );
  }

  void _handleMovieTap(BuildContext context, DoubanSubject movie) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (context) => VideoDetailPage(subject: movie),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final isPC = MediaQuery.sizeOf(context).width > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    const horizontalPadding = 24.0;

    return ZenScaffold(
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          ZenSliverAppBar(
            title: widget.title,
            subtitle: '来自豆瓣的精选内容',
            actions: [
              if (!isPC) ...[
                IconButton(
                  onPressed: () => context.push('/search'),
                  icon: const Icon(LucideIcons.search, size: 20),
                ),
                IconButton(
                  onPressed: () => context.push('/settings'),
                  icon: const Icon(LucideIcons.settings, size: 20),
                ),
              ],
            ],
          ),

          // 筛选器
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(horizontalPadding, 4, horizontalPadding, 16),
              child: DoubanSelector(
                type: widget.type,
                primarySelection: primarySelection,
                secondarySelection: secondarySelection,
                onPrimaryChange: (value) {
                  setState(() {
                    primarySelection = value;
                    multiLevelFilters = {};
                    // 重置二级选择
                    if (widget.type == 'movie') {
                      secondarySelection = '全部';
                    } else if (widget.type == 'tv') {
                      secondarySelection = 'tv';
                    } else if (widget.type == 'show') {
                      secondarySelection = 'show';
                    }
                  });
                  _loadData();
                },
                onSecondaryChange: (value) {
                  setState(() {
                    secondarySelection = value;
                  });
                  _loadData();
                },
                onMultiLevelChange: (values) {
                  setState(() {
                    multiLevelFilters = Map.of(values);
                  });
                  _loadData();
                },
              ),
            ),
          ),

          if (isLoading || movies.isNotEmpty)
            _buildPosterGrid(context, horizontalPadding)
          else if (!_loadFailed)
            SliverToBoxAdapter(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(48),
                  child: Text(
                    '暂无内容',
                    style: TextStyle(color: Theme.of(context).colorScheme.secondary),
                  ),
                ),
              ),
            ),

          if (isLoadingMore)
            const SliverToBoxAdapter(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(24.0),
                  child: CircularProgressIndicator(),
                ),
              ),
            ),
          if (_loadFailed)
            SliverToBoxAdapter(
              child: Center(
                child: TextButton.icon(
                  onPressed: _loadMoreData,
                  icon: const Icon(LucideIcons.refreshCw, size: 16),
                  label: Text(movies.isEmpty ? '加载失败，点击重试' : '加载下一页失败，点击重试'),
                ),
              ),
            )
          else if (!_loading && hasMore && movies.isNotEmpty)
            SliverToBoxAdapter(
              child: Center(child: TextButton(onPressed: _loadMoreData, child: const Text('加载更多'))),
            ),

          if (!hasMore && movies.isNotEmpty)
            SliverToBoxAdapter(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Text('已加载全部内容', style: TextStyle(color: Theme.of(context).colorScheme.secondary)),
                ),
              ),
            ),

          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    );
  }

  Widget _buildPosterGrid(BuildContext context, double horizontalPadding) {
    final targetWidth = MovieCard.posterWidth(context);
    final captionHeight = MovieCard.captionHeight * MediaQuery.textScalerOf(context).scale(1);
    final placeholderColor = Theme.of(context).colorScheme.surfaceContainerHighest;
    const spacing = MovieCard.posterSpacing;

    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final gutter = constraints.crossAxisExtent < 240 ? 12.0 : horizontalPadding;
        final contentWidth = constraints.crossAxisExtent - 2 * gutter;
        if (contentWidth <= 0) return const SliverToBoxAdapter();

        final count = ((contentWidth + spacing) / (targetWidth + spacing)).floor();
        final columns = count < 1 ? 1 : count;
        final width = contentWidth < targetWidth ? contentWidth : targetWidth;
        final unused = contentWidth - columns * width - (columns - 1) * spacing;
        return SliverPadding(
          padding: EdgeInsetsDirectional.fromSTEB(gutter, 16, gutter + unused, 16),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: spacing,
              mainAxisSpacing: 20,
              mainAxisExtent: width / MovieCard.posterAspectRatio + captionHeight,
            ),
            itemCount: isLoading ? 12 : movies.length,
            itemBuilder: (context, index) {
              if (isLoading) {
                return Align(
                  alignment: Alignment.topCenter,
                  child: AspectRatio(
                    aspectRatio: MovieCard.posterAspectRatio,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: placeholderColor,
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                );
              }

              final movie = movies[index];
              return MovieCard(movie: movie, onTap: () => _handleMovieTap(context, movie));
            },
          ),
        );
      },
    );
  }
}
