import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/movie.dart';
import '../models/site.dart';
import '../services/cms_service.dart';
import '../widgets/zen_ui.dart';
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
  final _cancel = CancelToken();
  var _page = 1;
  var _hasMore = true;
  var _loading = false;
  var _failed = false;

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  Future<void> _loadPage() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final result = await ref.read(cmsServiceProvider).browse(
        widget.site,
        page: _page,
        cancelToken: _cancel,
      );
      if (!mounted) return;
      setState(() {
        _items.addAll(result.videos.where(_seen.add));
        _page++;
        _hasMore = result.hasMore;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = (width / 150).floor().clamp(2, 8);
    return ZenScaffold(
      body: CustomScrollView(
        slivers: [
          ZenSliverAppBar(title: widget.site.name, subtitle: '站源资源'),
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
                    : _failed
                    ? TextButton(onPressed: _loadPage, child: const Text('加载失败，点击重试'))
                    : _hasMore
                    ? TextButton(onPressed: _loadPage, child: const Text('加载更多'))
                    : _items.isEmpty
                    ? const Text('此站源暂无可浏览资源')
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
