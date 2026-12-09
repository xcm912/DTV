import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/site.dart';
import 'config_service.dart';

final cmsServiceProvider = Provider((ref) => CmsService(ref));

typedef CmsCategory = ({String id, String name, String? parentId});
typedef _CmsCatalog = ({
  List<VideoDetail> videos,
  int pageCount,
  List<CmsCategory> categories,
});

class CmsService {
  final Ref _ref;
  final Dio _dio;

  CmsService(this._ref, {Dio? dio})
      : _dio = dio ?? Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 20),
          headers: {
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
            'Accept': 'application/json, text/plain, */*',
          },
        ));

  Future<({List<VideoDetail> videos, bool hasMore, List<CmsCategory> categories})> browse(
    SiteConfig site, {
    int page = 1,
    String? categoryId,
    CancelToken? cancelToken,
  }) async {
    final catalog = await _requestCatalog(
      site,
      {'pg': '$page', if (categoryId != null) 't': categoryId},
      cancelToken: cancelToken,
    );
    return (
      videos: catalog.videos,
      hasMore: page < catalog.pageCount,
      categories: catalog.categories,
    );
  }

  Future<List<CmsCategory>> categories(SiteConfig site, {CancelToken? cancelToken}) async {
    final catalog = await _requestVideos(
      site, 'list', const {}, cancelToken: cancelToken, categoriesOnly: true,
    );
    return catalog.categories;
  }

  Future<List<VideoDetail>> search(
    SiteConfig site,
    String query, {
    int page = 1,
    void Function(int)? queueMorePages,
    CancelToken? cancelToken,
  }) async {
    try {
      final catalog = await _requestCatalog(
        site, {'wd': query, 'pg': '$page'}, cancelToken: cancelToken,
      );
      final results = catalog.videos;
      if (page == 1 && catalog.pageCount > 1) {
        final limit = catalog.pageCount.clamp(1, 3);
        if (queueMorePages != null) {
          queueMorePages(limit);
        } else {
          final pages = await Future.wait([
            for (var next = 2; next <= limit; next++)
              search(site, query, page: next, cancelToken: cancelToken),
          ]);
          results.addAll(pages.expand((page) => page));
        }
      }
      return results;
    } catch (_) {
      return [];
    }
  }

  Future<_CmsCatalog> _requestCatalog(
    SiteConfig site,
    Map<String, String> parameters, {
    CancelToken? cancelToken,
  }) async {
    _CmsCatalog? catalog;
    try {
      catalog = await _requestVideos(
        site, 'videolist', parameters, cancelToken: cancelToken,
      );
    } on FormatException {
      // Some CMS servers only implement the list action for their catalog.
    } on DioException catch (error) {
      if (!_unsupportedAction(error)) rethrow;
    }

    if (catalog == null || (catalog.videos.isEmpty && catalog.pageCount <= 1)) {
      try {
        final fallback = await _requestVideos(
          site, 'list', parameters, cancelToken: cancelToken,
        );
        catalog = (
          videos: fallback.videos,
          pageCount: fallback.pageCount,
          categories: fallback.categories.isEmpty
              ? catalog?.categories ?? [] : fallback.categories,
        );
      } on FormatException {
        if (catalog == null) rethrow;
      } on DioException catch (error) {
        if (catalog == null || CancelToken.isCancel(error)) rethrow;
      }
    }
    return (
      videos: await _visibleVideos(site, catalog.videos),
      pageCount: catalog.pageCount,
      categories: catalog.categories,
    );
  }

  bool _unsupportedAction(DioException error) =>
      const {400, 404, 405, 501}.contains(error.response?.statusCode);

  Uri _withCmsQuery(Uri endpoint, Map<String, String> parameters, {required bool clearCategory}) {
    final query = Map<String, dynamic>.of(endpoint.queryParametersAll)
      ..removeWhere((key, _) =>
          const {'ac', 'pg', 'wd', 'ids'}.contains(key) || clearCategory && key == 't')
      ..addAll(parameters);
    return endpoint.replace(queryParameters: query);
  }

  Future<_CmsCatalog> _requestVideos(
    SiteConfig site,
    String action,
    Map<String, String> parameters, {
    CancelToken? cancelToken,
    bool categoriesOnly = false,
  }) async {
    final origin = Uri.parse(site.api.trim());
    final query = {'ac': action, ...parameters};
    final clearCategory = categoriesOnly ||
        (parameters.containsKey('pg') && !parameters.containsKey('wd'));
    final embedded = Uri.tryParse(origin.queryParameters['url'] ?? '');
    if (embedded != null &&
        const {'http', 'https'}.contains(embedded.scheme) &&
        embedded.host.isNotEmpty &&
        embedded.userInfo.isEmpty) {
      final upstream = _withCmsQuery(embedded.removeFragment(), query, clearCategory: clearCategory);
      try {
        return await _fetchVideos(
          site,
          _withCmsQuery(origin, {'url': upstream.toString()}, clearCategory: clearCategory),
          cancelToken,
          categoriesOnly: categoriesOnly,
        );
      } on FormatException {
        // Some relays read CMS parameters from the outer query.
      } on DioException catch (error) {
        if (!_unsupportedAction(error)) rethrow;
      }
    }
    return _fetchVideos(
      site,
      _withCmsQuery(origin, query, clearCategory: clearCategory),
      cancelToken,
      categoriesOnly: categoriesOnly,
    );
  }

  Future<_CmsCatalog> _fetchVideos(
    SiteConfig site,
    Uri endpoint,
    CancelToken? cancelToken, {
    required bool categoriesOnly,
  }) async {
    final response = await _dio.getUri(
      endpoint,
      cancelToken: cancelToken,
      options: Options(responseType: ResponseType.plain),
    );
    final raw = response.data;
    final data = raw is String ? jsonDecode(raw) : raw;
    if (data is! Map) throw const FormatException('站源没有返回有效的 CMS 数据');
    final categories = _parseCategories(data['class']);
    final list = data['list'];
    if (categoriesOnly && (data.containsKey('class') || list is List || list is String)) {
      return (videos: const <VideoDetail>[], pageCount: 1, categories: categories);
    }
    final items = list is String ? jsonDecode(list) : list;
    if (items is! List) throw const FormatException('站源没有返回有效的资源列表');

    final videos = <VideoDetail>[];
    for (final item in items.whereType<Map<String, dynamic>>()) {
      final video = _parseVideoItem(item, site);
      if (video.id.isNotEmpty && video.title.isNotEmpty) videos.add(video);
    }

    final count = int.tryParse(data['pagecount'].toString());
    final total = int.tryParse(data['total'].toString());
    final limit = int.tryParse(data['limit'].toString());
    return (
      videos: videos,
      pageCount: count ?? (total != null && limit != null && limit > 0
          ? (total + limit - 1) ~/ limit
          : 1),
      categories: categories,
    );
  }

  List<CmsCategory> _parseCategories(Object? raw) {
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } on FormatException {
        return [];
      }
    }
    if (raw is! List) return [];
    final seen = <String>{};
    final categories = <CmsCategory>[];
    for (final entry in raw.whereType<Map>()) {
      final id = entry['type_id']?.toString().trim() ?? '';
      final name = entry['type_name']?.toString().trim() ?? '';
      if (id.isEmpty || name.isEmpty || !seen.add(id)) continue;
      final parent = entry['type_pid']?.toString().trim();
      categories.add((
        id: id,
        name: name,
        parentId: parent == null || parent.isEmpty || parent == '0' ? null : parent,
      ));
    }
    return categories;
  }

  Future<List<VideoDetail>> _visibleVideos(SiteConfig site, List<VideoDetail> videos) async {
    final config = _ref.read(configServiceProvider);
    if (!await config.getTeenageMode()) return videos;
    final keywords = (await config.getFilteredKeywords())
        .map((word) => word.toLowerCase()).toList();
    if (keywords.any(site.name.toLowerCase().contains)) return [];
    return videos.where((video) {
      final content = '${video.title}${video.typeName ?? ''}'.toLowerCase();
      return !keywords.any(content.contains);
    }).toList();
  }

  Future<List<VideoDetail>> searchAll(List<SiteConfig> sites, String query) async {
    final activeSites = sites.where((s) => !s.disabled).toList();
    if (activeSites.isEmpty) {
      return [];
    }

    // 真正的全并发搜索所有站点
    final results = await Future.wait(
      activeSites.map((site) async {
        try {
          final siteResults = await search(site, query);
          return siteResults;
        } catch (e) {
          return <VideoDetail>[];
        }
      })
    );

    return results.expand((items) => items).toList();
  }

  /// 并发搜索各站点，返回累积结果。首页搜索会合并短时间内返回的结果。
  Stream<List<VideoDetail>> searchAllStream(
    List<SiteConfig> sites,
    String query, {
    List<Future<List<VideoDetail>> Function()> extraSources = const [],
    List<Future<List<VideoDetail>> Function()> catPawSources = const [],
    List<Future<List<VideoDetail>> Function()> miniProgramSources = const [],
    List<Future<List<VideoDetail>> Function()> webSources = const [],
    bool publishTogether = true,
  }) async* {
    final cancelToken = CancelToken();
    final catalogs = <Future<List<VideoDetail>> Function()>[];
    catalogs.addAll([
      for (final site in sites)
        if (!site.disabled)
          () => search(
            site,
            query,
            cancelToken: publishTogether ? cancelToken : null,
            queueMorePages: publishTogether
                ? (lastPage) {
                    for (var page = 2; page <= lastPage; page++) {
                      final nextPage = page;
                      catalogs.add(() => search(
                        site, query, page: nextPage, cancelToken: cancelToken,
                      ));
                    }
                  }
                : null,
          ),
    ]);
    if (catalogs.isEmpty && extraSources.isEmpty && catPawSources.isEmpty && miniProgramSources.isEmpty && webSources.isEmpty) {
      yield [];
      return;
    }

    final allResults = <VideoDetail>[];
    final seen = <VideoDetail>{};
    final controller = StreamController<List<VideoDetail>>();
    var stopped = false;
    Timer? batch;
    var publishedCount = 0;

    void publish() {
      batch = null;
      publishedCount = allResults.length;
      controller.add(List.of(allResults));
    }

    void finish() {
      if (stopped) return;
      stopped = true;
      batch?.cancel();
      if (publishTogether && (publishedCount == 0 || publishedCount != allResults.length)) {
        publish();
      }
      unawaited(controller.close());
    }

    controller.onCancel = () {
      stopped = true;
      batch?.cancel();
      cancelToken.cancel();
    };

    Future<void> runPool(
      List<Future<List<VideoDetail>> Function()> searches,
      int limit,
    ) async {
      var next = 0;
      Future<void> worker() async {
        while (!stopped && next < searches.length) {
          final source = searches[next++];
          try {
            final results = await source();
            if (stopped) return;
            final before = allResults.length;
            allResults.addAll(results
                .where((video) => video.cmsSite != null || video.needsSourceDetail || video.playGroups.isNotEmpty)
                .take(160)
                .where(seen.add));
            if (before != allResults.length) {
              if (publishTogether) {
                batch ??= Timer(
                  const Duration(milliseconds: 120),
                  publish,
                );
              } else {
                publish();
              }
            }
          } catch (_) {
            // A failed source must not stop results from the other sources.
          }
        }
      }
      await Future.wait(List.generate(searches.length.clamp(0, limit), (_) => worker()));
    }

    unawaited(Future.wait([
      if (publishTogether) ...[
        runPool(catalogs, catalogs.length),
        runPool(extraSources, 16),
        runPool(catPawSources, 6),
        runPool(miniProgramSources, 12),
        runPool(webSources, 6),
      ] else ...[
        runPool(catalogs, catalogs.length),
        runPool(extraSources, 16),
        runPool(catPawSources, 6),
        runPool(miniProgramSources, 12),
        runPool(webSources, 6),
      ],
    ]).then((_) => finish()));
    yield* controller.stream;
  }

  Future<VideoDetail?> getDetail(SiteConfig site, String id) async {
    final token = CancelToken();
    final deadline = Timer(const Duration(seconds: 9), token.cancel);
    try {
      for (final action in const ['videolist', 'detail']) {
        try {
          final result = await _requestVideos(site, action, {'ids': id}, cancelToken: token);
          final video = (await _visibleVideos(site, result.videos)).where(
            (item) => item.id == id && item.playGroups.isNotEmpty,
          ).firstOrNull;
          if (video != null) return video;
        } on FormatException {
          // Try the alternate detail action.
        } on DioException catch (error) {
          if (!_unsupportedAction(error)) return null;
        }
      }
      return null;
    } finally {
      deadline.cancel();
    }
  }

  static bool isFeifanShare(String line, String url) =>
      line.trim().toLowerCase() == 'feifan' &&
      Uri.tryParse(url)?.path.startsWith('/share/') == true;

  static bool isCmsShare(String line, String url) =>
      const {'feifan', 'liangzi'}.contains(line.trim().toLowerCase()) &&
          Uri.tryParse(url)?.path.startsWith('/share/') == true;

  VideoDetail _parseVideoItem(Map<String, dynamic> item, SiteConfig site) {
    List<PlayGroup> playGroups = [];
    final String playFrom = (item['vod_play_from'] ?? '').toString();
    final String playUrl = (item['vod_play_url'] ?? '').toString();

    if (playUrl.isNotEmpty) {
      final froms = playFrom.split('\$\$\$');
      final urlsGroups = playUrl.split('\$\$\$');

      for (int i = 0; i < urlsGroups.length; i++) {
        List<String> urls = [];
        List<String> titles = [];
        for (final episode in urlsGroups[i].split('#')) {
          final separator = episode.indexOf(r'$');
          final url = episode.substring(separator + 1).trim();
          if (url.isEmpty) continue;
          titles.add(separator < 0 ? '正片' : episode.substring(0, separator).trim());
          urls.add(url);
        }
        if (urls.isNotEmpty) {
          final name = i < froms.length && froms[i].isNotEmpty ? froms[i] : '线路 ${i + 1}';
          playGroups.add(PlayGroup(name: name, urls: urls, titles: titles));
        }
      }
    }

    // Non-media share pages cannot serve as a decoder fallback. Keep unique
    // episodes visible, but prefer HLS wherever it covers the same episodes.
    bool isHls(String url) {
      final uri = Uri.tryParse(url);
      return uri != null && const {'http', 'https'}.contains(uri.scheme) &&
          uri.host.isNotEmpty && uri.path.toLowerCase().endsWith('.m3u8');
    }

    final directEpisodes = {
      for (final line in playGroups)
        for (final (index, url) in line.urls.indexed)
          if (isHls(url)) line.titles[index],
    };
    bool isShareLine(PlayGroup line) => line.urls.every((url) => isCmsShare(line.name, url));
    if (directEpisodes.isNotEmpty) {
      playGroups.removeWhere((line) => isShareLine(line) && line.titles.every(directEpisodes.contains));
    }

    // 线路集数一样时，优先使用播放器能直接打开的 HLS 地址。
    if (playGroups.isNotEmpty) {
      int hlsCount(PlayGroup group) => group.urls.where(isHls).length;
      playGroups.sort((a, b) {
        if (directEpisodes.isNotEmpty && isShareLine(a) != isShareLine(b)) {
          return isShareLine(a) ? 1 : -1;
        }
        final byLength = b.urls.length.compareTo(a.urls.length);
        return byLength == 0 ? hlsCount(b).compareTo(hlsCount(a)) : byLength;
      });
    }

    return VideoDetail(
      id: (item['vod_id'] ?? '').toString().trim(),
      title: (item['vod_name'] ?? '').toString().trim(),
      poster: (item['vod_pic'] ?? '').toString(),
      playGroups: playGroups,
      source: site.key,
      sourceName: site.name,
      year: item['vod_year']?.toString(),
      desc: (item['vod_content'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '').trim(),
      typeName: item['type_name']?.toString(),
      cmsSite: site,
    );
  }
}
