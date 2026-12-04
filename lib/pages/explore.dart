import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:go_router/go_router.dart';
import '../services/douban_service.dart';
import '../widgets/zen_ui.dart';
import '../widgets/douban_selector.dart';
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
  bool isLoading = false;
  bool isLoadingMore = false;
  bool hasMore = true;
  int currentPage = 0;
  int _loadGeneration = 0;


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
    if (_scrollController.position.extentAfter < 900) {
      if (!isLoading && !isLoadingMore && hasMore) {
        _loadMoreData();
      }
    }
  }

  Future<void> _loadData() async {
    final generation = ++_loadGeneration;

    setState(() {
      isLoading = true;
      isLoadingMore = false;
      movies = [];
      currentPage = 0;
      hasMore = true;
    });

    final service = ref.read(doubanServiceProvider);
    final data = await _fetchData(service, 0);

    if (mounted && generation == _loadGeneration) {
      setState(() {
        movies = data;
        isLoading = false;
        hasMore = data.isNotEmpty;
      });
      if (hasMore) _loadMoreData();
    }
  }

  Future<void> _loadMoreData() async {
    if (isLoading || isLoadingMore || !hasMore) return;
    final generation = _loadGeneration;

    setState(() {
      isLoadingMore = true;
    });

    final service = ref.read(doubanServiceProvider);
    final nextPage = currentPage + 1;
    final data = await _fetchData(service, nextPage);

    if (mounted && generation == _loadGeneration) {
      setState(() {
        if (data.isNotEmpty) {
          final known = movies.map((item) => item.id.isEmpty ? item.title : item.id).toSet();
          final added = data.where((item) => known.add(item.id.isEmpty ? item.title : item.id));
          final unique = added.toList();
          movies.addAll(unique);
          currentPage = nextPage;
          hasMore = unique.isNotEmpty;
        } else {
          hasMore = false;
        }
        isLoadingMore = false;
      });
    }
  }

  Future<List<DoubanSubject>> _fetchData(DoubanService service, int page) async {
    final pageStart = page * 24;
    final multiLevel = _encodeMultiLevelFilters();

    // 电影
    if (widget.type == 'movie') {
      if (primarySelection == '全部') {
        final filters = <String, String>{};
        if (multiLevel.isNotEmpty) {
          final filterParts = multiLevel.split(',');
          for (var part in filterParts) {
            final kv = part.split('=');
            if (kv.length == 2 && kv[1] != 'all' && kv[1] != 'T') {
              filters[kv[0]] = kv[1];
            }
          }
        }
        return service.getRecommendList('movie', filters, pageStart: pageStart);
      } else {
        return service.getRexxarList('movie', primarySelection, secondarySelection, pageStart: pageStart);
      }
    }

    // 剧集
    else if (widget.type == 'tv') {
      if (primarySelection == '全部') {
        final filters = <String, String>{'format': '电视剧'};
        if (multiLevel.isNotEmpty) {
          final filterParts = multiLevel.split(',');
          for (var part in filterParts) {
            final kv = part.split('=');
            if (kv.length == 2 && kv[1] != 'all' && kv[1] != 'T') {
              filters[kv[0]] = kv[1];
            }
          }
        }
        return service.getRecommendList('tv', filters, pageStart: pageStart);
      } else {
        return service.getRexxarList('tv', secondarySelection, secondarySelection, pageStart: pageStart);
      }
    }

    // 综艺
    else if (widget.type == 'show') {
      if (primarySelection == '全部') {
        final filters = <String, String>{'format': '综艺'};
        if (multiLevel.isNotEmpty) {
          final filterParts = multiLevel.split(',');
          for (var part in filterParts) {
            final kv = part.split('=');
            if (kv.length == 2 && kv[1] != 'all' && kv[1] != 'T') {
              filters[kv[0]] = kv[1];
            }
          }
        }
        return service.getRecommendList('tv', filters, pageStart: pageStart);
      } else {
        return service.getRexxarList('tv', secondarySelection, secondarySelection, pageStart: pageStart);
      }
    }

    // 动漫
    else if (widget.type == 'anime') {
      final filters = <String, String>{'category': '动画'};
      if (primarySelection == '番剧') {
        filters['format'] = '电视剧';
        return service.getRecommendList('tv', filters, pageStart: pageStart);
      } else {
        return service.getRecommendList('movie', filters, pageStart: pageStart);
      }
    }

    return service.getRexxarList('movie', '热门', '全部', pageStart: pageStart);
  }

  String _encodeMultiLevelFilters() {
    if (multiLevelFilters.isEmpty) return '';
    return multiLevelFilters.entries.map((e) => '${e.key}=${e.value}').join(',');
  }

  void _handleMovieTap(BuildContext context, DoubanSubject movie) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (context) => VideoDetailPage(subject: movie),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final isPC = MediaQuery.sizeOf(context).width > 800;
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
                    multiLevelFilters = values;
                  });
                  _loadData();
                },
              ),
            ),
          ),

          if (isLoading || movies.isNotEmpty)
            _buildPosterGrid(context, horizontalPadding)
          else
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
          if (!isLoading && !isLoadingMore && hasMore && movies.isNotEmpty)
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
