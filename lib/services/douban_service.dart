import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/movie.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config_service.dart';
import 'douban_explore_filters.dart';

final doubanServiceProvider = Provider((ref) => DoubanService(ref));

typedef DoubanCatalogPage = ({List<DoubanSubject> items, int? nextStart});

class DoubanService {
  final Ref _ref;

  final Dio _dio;

  DoubanService(this._ref, {Dio? dio}) : _dio = dio ?? Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 4),
    receiveTimeout: const Duration(seconds: 5),
    headers: {
      'User-Agent': 'Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1',
      'Referer': 'https://m.douban.com/',
    },
  ));

  final _catalogCache = <String, ({DateTime expires, DoubanCatalogPage page})>{};
  final _catalogRequests = <String, Future<DoubanCatalogPage>>{};

  /// Catalog fetch, tuned for slow/dead CDN mirrors (Jason: 分类卡好几秒,
  /// 换 CDN 都慢). Measured 2026-12-25: the cmlius mirror returned 522
  /// after 11.5s while the old code waited for it serially before
  /// trying the official host. Now:
  ///  * memory cache (10 min) and disk cache (24 h, stale-while-
  ///    revalidate: cached page shows instantly, refresh in background)
  ///  * candidate hosts race concurrently, first good page wins and
  ///    the loser is cancelled; per-host timeout 6s.
  Future<DoubanCatalogPage> _getCatalog(
    String base,
    String path,
    Map<String, Object> parameters,
  ) async {
    final key = '$base$path?${jsonEncode(parameters)}';
    final cached = _catalogCache[key];
    if (cached != null && cached.expires.isAfter(DateTime.now())) {
      return cached.page;
    }
    // Disk cache races the network: a cached page shows instantly
    // while the refresh continues in the background; a fast network
    // answer wins outright. Never block first paint on storage.
    final refresh = _refreshCatalog(key, base, path, parameters);
    final disk = await Future.any<DoubanCatalogPage?>([
      _readDiskCache(key),
      refresh.then<DoubanCatalogPage?>((page) => page, onError: (_) => null),
    ]);
    if (disk != null) {
      _storeMemory(key, disk);
      unawaited(refresh.then((_) {}, onError: (_) {}));
      return disk;
    }
    return refresh;
  }

  void _storeMemory(String key, DoubanCatalogPage page) {
    if (_catalogCache.length >= 48) _catalogCache.remove(_catalogCache.keys.first);
    _catalogCache[key] =
        (expires: DateTime.now().add(const Duration(minutes: 10)), page: page);
  }

  Future<DoubanCatalogPage?> _readDiskCache(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(milliseconds: 300));
      final raw = prefs.getString('douban_catalog:$key');
      if (raw == null) return null;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final savedAt = data['savedAt'] as int? ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - savedAt >
          const Duration(hours: 24).inMilliseconds) {
        return null;
      }
      final items = [
        for (final row in (data['items'] as List).whereType<Map>())
          DoubanSubject.fromJson(Map<String, dynamic>.from(row)),
      ];
      return (
        items: List<DoubanSubject>.unmodifiable(items),
        nextStart: data['nextStart'] as int?,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeDiskCache(String key, DoubanCatalogPage page) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'douban_catalog:$key',
        jsonEncode({
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'nextStart': page.nextStart,
          'items': [for (final item in page.items) item.toJson()],
        }),
      );
    } catch (_) {}
  }

  Future<DoubanCatalogPage> _refreshCatalog(
    String key,
    String base,
    String path,
    Map<String, Object> parameters,
  ) {
    final pending = _catalogRequests.putIfAbsent(key, () async {
      const official = 'https://m.douban.com';
      final candidates = [base, if (base != official) official];
      final start = parameters['start'] as int;
      final tokens = [for (final _ in candidates) CancelToken()];

      Future<DoubanCatalogPage> fetch(int index) async {
        final candidate = candidates[index];
        const timeout = Duration(seconds: 6);
        final response = await _dio
            .get(
              '$candidate$path',
              queryParameters: parameters,
              options: Options(receiveTimeout: timeout),
              cancelToken: tokens[index],
            )
            .timeout(timeout, onTimeout: () {
              tokens[index].cancel();
              throw StateError('豆瓣目录请求超时');
            });
        final data =
            response.data is String ? jsonDecode(response.data as String) : response.data;
        if (data is! Map || data['items'] is! List) {
          throw const FormatException('豆瓣目录响应格式异常');
        }
        final rows = data['items'] as List;
        final responseStart = int.tryParse(data['start'].toString());
        final total = int.tryParse(data['total'].toString());
        if ((responseStart != null && responseStart != start) ||
            (rows.isEmpty && total != null && start < total)) {
          throw const FormatException('豆瓣目录分页响应与请求不符');
        }
        final items = [
          for (final row in rows.whereType<Map<String, dynamic>>())
            if (row['title'] is String &&
                (row['type'] == null || row['type'] == 'movie' || row['type'] == 'tv'))
              DoubanSubject.fromJson(row),
        ];
        final end = start + rows.length;
        final page = (
          items: List<DoubanSubject>.unmodifiable(items),
          nextStart: rows.isNotEmpty && (total == null || end < total) ? end : null,
        );
        // An empty first page from one mirror is not proof the
        // category is empty; let the other host answer.
        if (rows.isEmpty && start == 0 && candidates.length > 1) {
          throw const FormatException('豆瓣目录返回空页');
        }
        return page;
      }

      try {
        // Race the mirrors: first good page wins, loser cancelled.
        final page = await _firstSuccess([
          for (var i = 0; i < candidates.length; i++) fetch(i),
        ]);
        for (final token in tokens) {
          if (!token.isCancelled) token.cancel();
        }
        _storeMemory(key, page);
        unawaited(_writeDiskCache(key, page));
        return page;
      } catch (_) {
        final stale = _catalogCache[key]?.page ?? await _readDiskCache(key);
        if (stale != null) return stale;
        throw StateError('无法加载豆瓣目录');
      }
    });
    return pending.whenComplete(() {
      if (identical(_catalogRequests[key], pending)) {
        _catalogRequests.remove(key);
      }
    });
  }

  static Future<T> _firstSuccess<T>(List<Future<T>> futures) {
    final completer = Completer<T>();
    var remaining = futures.length;
    for (final future in futures) {
      future.then((value) {
        if (!completer.isCompleted) completer.complete(value);
      }, onError: (Object error) {
        if (--remaining == 0 && !completer.isCompleted) {
          completer.completeError(error);
        }
      });
    }
    return completer.future;
  }

  /// Prefetch a catalog page into cache (adjacent categories) so
  /// switching feels instant. Fire-and-forget, errors swallowed.
  void prefetchRecommend(String kind, Map<String, String> filters) {
    unawaited(getRecommendPage(kind, filters).then((_) {}, onError: (_) {}));
  }

  Future<String> getDoubanBase(String subdomain) async {
    final configService = _ref.read(configServiceProvider);
    final proxyType = await configService.getDoubanProxyType();

    switch (proxyType) {
      case 'tencent-cmlius':
        return 'https://$subdomain.douban.cmliussss.net';
      case 'direct':
        return 'https://$subdomain.douban.com';
      default:
        return 'https://$subdomain.douban.cmliussss.net';
    }
  }

  Future<DoubanSubject?> getDetail(String id) async {
    try {
      final baseUrl = await getDoubanBase('m');
      final response = await _dio.get('$baseUrl/rexxar/api/v2/movie/$id');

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

      return DoubanSubject(
        id: data['id'].toString(),
        title: data['title'] ?? '',
        rate: data['rating']?['value']?.toString() ?? '0.0',
        cover: data['pic']?['normal'] ?? data['pic']?['large'] ?? '',
        year: data['year']?.toString(),
        url: data['url'],
        description: data['intro'] ?? data['abstract'] ?? '',
      );
    } catch (e) {
      // Fallback for TV series
      try {
        final baseUrl = await getDoubanBase('m');
        final response = await _dio.get('$baseUrl/rexxar/api/v2/tv/$id');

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

        return DoubanSubject(
          id: data['id'].toString(),
          title: data['title'] ?? '',
          rate: data['rating']?['value']?.toString() ?? '0.0',
          cover: data['pic']?['normal'] ?? data['pic']?['large'] ?? '',
          year: data['year']?.toString(),
          url: data['url'],
          description: data['intro'] ?? data['abstract'] ?? '',
        );
      } catch (e2) {
        return null;
      }
    }
  }

  Future<List<DoubanSubject>> getList(String type, {String tag = '热门', int pageStart = 0}) async {
    try {
      final baseUrl = await getDoubanBase('movie');
      final response = await _dio.get('$baseUrl/j/search_subjects', queryParameters: {
        'type': type,
        'tag': tag,
        'page_limit': 24,
        'page_start': pageStart,
      });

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

      final subjects = data['subjects'] as List;
      return subjects.map((s) => DoubanSubject.fromJson(Map<String, dynamic>.from(s))).toList();
    } catch (e) {
      return [];
    }
  }

  Future<List<DoubanSubject>> getRexxarList(String kind, String category, String type, {int pageStart = 0, int count = DoubanExploreFilters.pageCount}) async {
    try {
      final page = await getRexxarPage(kind, category, type, pageStart: pageStart, count: count);
      return page.items;
    } catch (_) {
      return [];
    }
  }

  Future<DoubanCatalogPage> getRexxarPage(
    String kind, String category, String type, {int pageStart = 0, int count = DoubanExploreFilters.pageCount}
  ) async {
    final baseUrl = await getDoubanBase('m');
    return _getCatalog(baseUrl, '/rexxar/api/v2/subject/recent_hot/$kind', {
      'start': pageStart,
      'count': count,
      'category': category,
      'type': type,
    });
  }

  Future<DoubanCatalogPage> getRecommendPage(
    String kind,
    Map<String, String> filters, {
    int pageStart = 0,
  }) async {
    final baseUrl = await getDoubanBase('m');
    final tags = <String>[];
    final selectedCategories = <String, String>{};

    String? active(String key) {
      final value = filters[key];
      return (value == null || value == 'all' || value.isEmpty) ? null : value;
    }

    final category = active('category');
    final genre = active('type');
    final format = active('format');
    final region = active('region');
    final year = active('year');
    final platform = active('platform');
    final label = active('label');
    final sort = active('sort');

    void addTag(String? tag) {
      if (tag != null && !tags.contains(tag)) tags.add(tag);
    }

    // Format (电视剧/综艺) rides in selected_categories; it only joins the
    // tag list when nothing more specific is selected, matching the
    // long-standing behaviour for anime (动画 + 形式:电视剧).
    if (category == null && genre == null) addTag(format);
    addTag(category);
    addTag(genre);
    addTag(region);
    addTag(label);
    addTag(year);
    addTag(platform);

    final typeCategory = genre ?? category;
    if (typeCategory != null) selectedCategories['类型'] = typeCategory;
    if (format != null) selectedCategories['形式'] = format;
    if (region != null) selectedCategories['地区'] = region;
    if (year != null) selectedCategories['年代'] = year;

    final queryParams = <String, Object>{
      'refresh': '0',
      'start': pageStart,
      'count': DoubanExploreFilters.pageCount,
      'uncollect': 'false',
      'score_range': '0,10',
      'tags': tags.join(','),
      'selected_categories': jsonEncode(selectedCategories),
      if (sort != null) 'sort': sort,
    };

    return _getCatalog(baseUrl, '/rexxar/api/v2/$kind/recommend', queryParams);
  }

  Future<List<DoubanSubject>> search(String query) async {
    try {
      final baseUrl = await getDoubanBase('m');
      final response = await _dio.get('$baseUrl/rexxar/api/v2/search/subjects', queryParameters: {
        'q': query,
        'start': 0,
        'count': 20,
      });

      Map<String, dynamic> data;
      if (response.data is String) {
        data = jsonDecode(response.data);
      } else {
        data = Map<String, dynamic>.from(response.data);
      }

      final items = data['items'] as List;
      return items.where((i) => i['type'] == 'movie' || i['type'] == 'tv').map((s) => DoubanSubject.fromJson(s)).toList();
    } catch (e) {
      return [];
    }
  }
}
