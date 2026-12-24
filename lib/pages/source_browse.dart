import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/movie.dart';
import '../models/site.dart';
import '../services/cms_service.dart';
import '../widgets/zen_ui.dart';
import '../widgets/remote_action.dart';
import 'video_detail.dart';

class SourceBrowsePage extends ConsumerStatefulWidget {
  const SourceBrowsePage({super.key, required this.site});

  final SiteConfig site;

  @override
  ConsumerState<SourceBrowsePage> createState() => _SourceBrowsePageState();
}

class _SourceBrowsePageState extends ConsumerState<SourceBrowsePage> {
  final _items = <VideoDetail>[];
  final _seen = <VideoDetail>{};
  final _scroll = ScrollController();
  final _categoryCancel = CancelToken();
  var _cancel = CancelToken();
  List<CmsCategory> _categories = [];
  String? _categoryId;
  bool _loadingCategories = false;
  bool _categoryFailure = false;
  var _page = 1;
  var _hasMore = true;
  var _loading = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  Future<void> _loadPage() async {
    if (_loading || !_hasMore) return;
    final cancel = _cancel;
    final firstPage = _page == 1 && _categoryId == null;
    setState(() {
      _loading = true;
      _failure = null;
    });
    try {
      final result = await ref.read(cmsServiceProvider).browse(
        widget.site,
        page: _page,
        categoryId: _categoryId,
        cancelToken: cancel,
      );
      if (!mounted || !identical(cancel, _cancel)) return;
      setState(() {
        if (firstPage && result.categories.isNotEmpty) {
          _categories = result.categories;
          _categoryFailure = false;
        }
        _items.addAll(result.videos.where(_seen.add));
        _page++;
        _hasMore = result.hasMore;
        _loading = false;
      });
      if (firstPage && _categories.isEmpty) unawaited(_loadCategories());
    } catch (error) {
      if (mounted && identical(cancel, _cancel)) {
        setState(() {
          _loading = false;
          _failure = _failureMessage(error);
        });
        if (firstPage && _categories.isEmpty && error is FormatException) {
          unawaited(_loadCategories());
        }
      }
    }
  }

  Future<void> _loadCategories() async {
    if (_loadingCategories) return;
    setState(() {
      _loadingCategories = true;
      _categoryFailure = false;
    });
    try {
      final categories = await ref.read(cmsServiceProvider).categories(
        widget.site, cancelToken: _categoryCancel,
      );
      if (!mounted) return;
      setState(() {
        if (_categories.isEmpty) _categories = categories;
        _loadingCategories = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingCategories = false;
        _categoryFailure = _categories.isEmpty;
      });
    }
  }

  void _selectCategory(String? id) {
    if (id == _categoryId) return;
    _cancel.cancel();
    _cancel = CancelToken();
    setState(() {
      _categoryId = id;
      _items.clear();
      _seen.clear();
      _page = 1;
      _hasMore = true;
      _loading = false;
      _failure = null;
    });
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    unawaited(_loadPage());
  }

  Widget _buildCategories() {
    final byId = {for (final category in _categories) category.id: category};
    final groups = <CmsCategory, List<CmsCategory>>{};
    for (final category in _categories) {
      var root = category;
      final parents = {root.id};
      for (var parent = byId[root.parentId]; parent != null; parent = byId[root.parentId]) {
        if (!parents.add(parent.id)) {
          root = category;
          break;
        }
        root = parent;
      }
      final children = groups.putIfAbsent(root, () => []);
      if (root != category) children.add(category);
    }
    final current = groups.entries.where((group) =>
        group.key.id == _categoryId || group.value.any((item) => item.id == _categoryId),
    ).firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                label: const Text('全部'),
                selected: _categoryId == null,
                onSelected: (_) => _selectCategory(null),
              )),
              for (final group in groups.entries)
                TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                  label: Text(group.key.name),
                  selected: group.key == current?.key,
                  onSelected: (_) {
                    if (group.key == current?.key) return;
                    // AppleCMS sources can return no titles for a parent type.
                    final parentIds = group.value.map((category) => category.parentId).toSet();
                    final first = group.value.where((item) => !parentIds.contains(item.id)).firstOrNull;
                    _selectCategory(first?.id ?? group.key.id);
                  },
                )),
            ],
          ),
          if (current != null && current.value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final category in current.value)
                    TvFocusBorder(borderRadius: 20, child: ChoiceChip(
                      label: Text(category.name),
                      selected: _categoryId == category.id,
                      onSelected: (_) => _selectCategory(category.id),
                    )),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _failureMessage(Object error) {
    if (error is FormatException) return '站源返回的数据格式无法识别';
    if (error is DioException) {
      final status = error.response?.statusCode;
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '连接站源超时',
        DioExceptionType.badCertificate => '站源 HTTPS 证书验证失败',
        DioExceptionType.connectionError => '无法连接站源，请检查域名或网络',
        DioExceptionType.badResponse when status == 525 || status == 526 =>
          '代理与上游站源的 HTTPS 连接失败（HTTP $status）',
        DioExceptionType.badResponse when status == 530 =>
          '代理无法访问上游站源（HTTP 530）',
        DioExceptionType.badResponse when status != null =>
          '站源返回 HTTP $status',
        _ => '站源加载失败',
      };
    }
    return '站源加载失败';
  }

  void _openVideo(VideoDetail video) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => VideoDetailPage(
        subject: _subject(video),
        searchResults: [video],
        preferredSource: video,
      ),
    ));
  }

  DoubanSubject _subject(VideoDetail video) => DoubanSubject(
    id: '',
    title: video.title,
    rate: '',
    cover: video.poster,
    year: video.year,
    description: video.desc,
  );

  @override
  void dispose() {
    _cancel.cancel();
    _categoryCancel.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = (width / 150).floor().clamp(2, 8);
    return ZenScaffold(
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          ZenSliverAppBar(title: widget.site.name, subtitle: '站源资源'),
          if (_categories.isNotEmpty)
            SliverToBoxAdapter(child: _buildCategories())
          else if (_categoryFailure)
            SliverToBoxAdapter(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: _loadCategories, child: const Text('分类加载失败，点击重试')),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            sliver: SliverGrid.builder(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                crossAxisSpacing: 14,
                mainAxisSpacing: 12,
                childAspectRatio: 0.55,
              ),
              itemCount: _items.length,
              itemBuilder: (context, index) {
                final video = _items[index];
                return MovieCard(
                  movie: _subject(video),
                  subtitle: video.year ?? video.typeName,
                  onTap: () => _openVideo(video),
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: Center(
                child: _loading
                    ? const CircularProgressIndicator()
                    : _failure != null
                    ? Column(
                        children: [
                          Text(_failure!, textAlign: TextAlign.center),
                          TextButton(onPressed: _loadPage, child: const Text('重试')),
                        ],
                      )
                    : _hasMore
                    ? TextButton(onPressed: _loadPage, child: const Text('加载更多'))
                    : _items.isEmpty
                    ? Text(_categoryId == null ? '此站源暂无可浏览资源' : '此分类暂无资源')
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
