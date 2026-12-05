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
  String? _failure;

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  Future<void> _loadPage() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _failure = null;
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
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failure = _failureMessage(error);
        });
      }
    }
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
