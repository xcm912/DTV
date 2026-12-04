import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/site.dart';
import '../providers/settings_provider.dart';

final cmsServiceProvider = Provider((ref) => CmsService(ref));

class CmsService {
  final Ref _ref;
  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 12),
    receiveTimeout: const Duration(seconds: 20),
    headers: {
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
      'Accept': 'application/json, text/plain, */*',
    },
  ));

  CmsService(this._ref);

  Future<List<VideoDetail>> search(
    SiteConfig site,
    String query, {
    int page = 1,
    void Function(int)? queueMorePages,
    CancelToken? cancelToken,
  }) async {
    try {
      final origin = Uri.parse(site.api);
      final url = origin.replace(queryParameters: {
        ...origin.queryParametersAll, 'ac': 'videolist', 'wd': query, 'pg': '$page',
      });
      final response = await _dio.getUri(url, cancelToken: cancelToken);

      if (response.data == null) {
        return [];
      }

      // Web 平台兼容：确保 data 是 Map
      Map<String, dynamic> data;
      if (response.data is String) {
        try {
          data = jsonDecode(response.data);
        } catch (e) {
          return [];
        }
      } else if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data);
      } else {
        return [];
      }

      // 兼容性处理：list 字段可能是数组或字符串
      final listData = data['list'];
      if (listData == null) {
        return [];
      }

      // 如果 list 是字符串，尝试解析为 JSON
      List list;
      if (listData is String) {
        try {
          final decoded = jsonDecode(listData);
          if (decoded is List) {
            list = decoded;
          } else {
            return [];
          }
        } catch (e) {
          return [];
        }
      } else if (listData is List) {
        list = listData;
      } else {
        return [];
      }

      final List<VideoDetail> results = [];
      final isTeenageMode = _ref.read(teenageModeProvider);
      final filteredKeywords = _ref.read(filteredKeywordsProvider);

      for (var item in list) {
        try {
          final detail = _parseVideoItem(item, site);
          if (detail.playGroups.isNotEmpty) {
            bool shouldFilter = false;
            if (isTeenageMode) {
              final content = '${detail.title}${detail.typeName ?? ''}${detail.sourceName}'.toLowerCase();
              if (filteredKeywords.any((kw) => content.contains(kw.toLowerCase()))) {
                shouldFilter = true;
              }
            }
            if (!shouldFilter) {
              results.add(detail);
            }
          }
        } catch (e) {
          // Skip invalid items
        }
      }

      // 第一页请求成功后，如果是搜索且有多页，全并发抓取后续页
      if (page == 1) {
        try {
          final pageCountData = data['pagecount'];
          if (pageCountData != null) {
            int pageCount = 1;
            if (pageCountData is int) {
              pageCount = pageCountData;
            } else if (pageCountData is String) {
              pageCount = int.tryParse(pageCountData) ?? 1;
            }

            if (pageCount > 1) {
              final limit = pageCount.clamp(1, 3);
              if (queueMorePages != null) {
                queueMorePages(limit);
                return results;
              }
              final futures = <Future<List<VideoDetail>>>[];
              for (int i = 2; i <= limit; i++) {
                futures.add(search(site, query, page: i));
              }
              final moreResults = await Future.wait(futures);
              for (var extra in moreResults) {
                results.addAll(extra);
              }
            }
          }
        } catch (e) {
          // Ignore pagination errors
        }
      }
      return results;
    } catch (e) {
      return [];
    }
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

    // 过滤掉没有任何集数的无效资源
    final allResults = results.expand((x) => x).where((res) => res.playGroups.isNotEmpty).toList();

    return allResults;
  }

  /// 并发搜索各站点，返回累积结果。首页搜索会合并短时间内返回的结果。
  Stream<List<VideoDetail>> searchAllStream(
    List<SiteConfig> sites,
    String query, {
    List<Future<List<VideoDetail>> Function()> extraSources = const [],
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
    if (catalogs.isEmpty && extraSources.isEmpty && miniProgramSources.isEmpty && webSources.isEmpty) {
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
                .where((video) => video.needsSourceDetail || video.playGroups.isNotEmpty)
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
        runPool(miniProgramSources, 12),
        runPool(webSources, 6),
      ] else ...[
        runPool(catalogs, catalogs.length),
        runPool(extraSources, 16),
        runPool(miniProgramSources, 12),
        runPool(webSources, 6),
      ],
    ]).then((_) => finish()));
    yield* controller.stream;
  }

  Future<VideoDetail?> getDetail(SiteConfig site, String id) async {
    try {
      final url = '${site.api}?ac=videolist&ids=$id';
      final response = await _dio.get(url);

      if (response.data == null) return null;

      // Web 平台兼容：确保 data 是 Map
      Map<String, dynamic> data;
      if (response.data is String) {
        try {
          data = jsonDecode(response.data);
        } catch (e) {
          return null;
        }
      } else if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data);
      } else {
        return null;
      }

      // 兼容性处理：list 字段可能是数组或字符串
      final listData = data['list'];
      if (listData == null) return null;

      List list;
      if (listData is String) {
        try {
          list = jsonDecode(listData) as List;
        } catch (e) {
          return null;
        }
      } else if (listData is List) {
        list = listData;
      } else {
        return null;
      }

      if (list.isEmpty) return null;

      return _parseVideoItem(list[0], site);
    } catch (e) {
      return null;
    }
  }

  VideoDetail _parseVideoItem(Map<String, dynamic> item, SiteConfig site) {
    List<PlayGroup> playGroups = [];
    final String playFrom = (item['vod_play_from'] ?? '').toString();
    final String playUrl = (item['vod_play_url'] ?? '').toString();

    if (playFrom.isNotEmpty && playUrl.isNotEmpty) {
      final froms = playFrom.split('\$\$\$');
      final urlsGroups = playUrl.split('\$\$\$');

      for (int i = 0; i < froms.length; i++) {
        if (i >= urlsGroups.length) break;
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
          playGroups.add(PlayGroup(name: froms[i], urls: urls, titles: titles));
        }
      }
    }

    // 线路集数一样时，优先使用播放器能直接打开的 HLS 地址。
    if (playGroups.isNotEmpty) {
      int hlsCount(PlayGroup group) => group.urls.where(
        (url) => Uri.tryParse(url)?.path.toLowerCase().endsWith('.m3u8') ?? false,
      ).length;
      playGroups.sort((a, b) {
        final byLength = b.urls.length.compareTo(a.urls.length);
        return byLength == 0 ? hlsCount(b).compareTo(hlsCount(a)) : byLength;
      });
    }

    return VideoDetail(
      id: item['vod_id'].toString(),
      title: (item['vod_name'] ?? '').toString().trim(),
      poster: item['vod_pic'] ?? '',
      playGroups: playGroups,
      source: site.key,
      sourceName: site.name,
      year: item['vod_year']?.toString(),
      desc: (item['vod_content'] ?? '').toString().replaceAll(RegExp(r'<[^>]*>'), '').trim(),
      typeName: item['type_name'],
    );
  }
}
