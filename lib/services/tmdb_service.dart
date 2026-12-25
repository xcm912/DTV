import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final tmdbServiceProvider = Provider((ref) => TmdbService());

/// User-editable TMDB connection settings (设置 → 数据源管理 → TMDB).
///
/// Defaults are built in at the maintainer's request so the TV detail
/// backdrop works out of the box; every field can be replaced in
/// settings when a key or proxy stops working.
class TmdbSettings {
  final String apiKey;
  final String apiBase;
  final String imageBase;

  const TmdbSettings({
    required this.apiKey,
    required this.apiBase,
    required this.imageBase,
  });

  static const defaults = TmdbSettings(
    apiKey: '009f8b725390d8bfb777e3f32223a217',
    apiBase: 'https://api.tmdb.org',
    imageBase: 'https://images.tmdb.org/t/p',
  );

  bool get isUsable => apiKey.trim().isNotEmpty && apiBase.trim().isNotEmpty;

  TmdbSettings copyWith({String? apiKey, String? apiBase, String? imageBase}) {
    return TmdbSettings(
      apiKey: apiKey ?? this.apiKey,
      apiBase: apiBase ?? this.apiBase,
      imageBase: imageBase ?? this.imageBase,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TmdbSettings &&
      other.apiKey == apiKey &&
      other.apiBase == apiBase &&
      other.imageBase == imageBase;

  @override
  int get hashCode => Object.hash(apiKey, apiBase, imageBase);
}

/// Result of a settings-page connectivity probe.
class TmdbProbeResult {
  final bool ok;
  final String message;
  const TmdbProbeResult(this.ok, this.message);
}

/// TMDB backdrop lookup for the TV detail page.
///
/// Matches by title (+ year when known) against search/tv or
/// search/movie depending on the episode-count hint, and returns a
/// ready-to-load backdrop image URL. Any failure — no match, bad
/// key, network error — returns null so the caller silently keeps
/// the existing poster backdrop. Results (including misses) are
/// cached per settings fingerprint for the app session.
class TmdbService {
  TmdbService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 5),
              receiveTimeout: const Duration(seconds: 6),
            ),
          );

  final Dio _dio;
  final _cache = <String, String?>{};
  final _pending = <String, Future<String?>>{};

  /// Sample backdrop path from TMDB's own API docs, used only to
  /// probe whether the configured image host serves images.
  static const _probeImagePath = '/xBHvZcjRiWyobQ9kxBhO6B2dtRI.jpg';

  static String _trimBase(String base) {
    var value = base.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  /// API root with the `/3` version segment appended exactly once,
  /// so users may paste either `https://api.tmdb.org` or a proxy
  /// that already ends in `/3`.
  static String apiRoot(String apiBase) {
    final base = _trimBase(apiBase);
    return base.endsWith('/3') ? base : '$base/3';
  }

  static String imageUrl(
    String imageBase,
    String path, {
    String size = 'w1280',
  }) {
    final base = _trimBase(imageBase);
    final suffix = path.startsWith('/') ? path : '/$path';
    return '$base/$size$suffix';
  }

  /// Strip decorations that hurt TMDB matching: book-title marks,
  /// season suffixes and trailing year/quality tags.
  static String normalizeTitle(String title) {
    var value = title.trim().replaceAll('《', '').replaceAll('》', '');
    value = value.replaceAll(RegExp(r'第[0-9一二三四五六七八九十]+季.*$'), '');
    value = value.replaceAll(RegExp(r'[（(](19|20)\d{2}[）)]\s*$'), '');
    return value.trim();
  }

  static String _fold(String value) => normalizeTitle(
    value,
  ).toLowerCase().replaceAll(RegExp(r'[\s·:：\-—_]+'), '');

  /// Backdrop image URL for [title], or null when TMDB has no
  /// confident match / is unreachable. Never throws.
  Future<String?> findBackdropUrl({
    required TmdbSettings settings,
    required String title,
    String? year,
    required bool isTvHint,
  }) {
    if (!settings.isUsable || title.trim().isEmpty) {
      return Future.value(null);
    }
    final query = normalizeTitle(title);
    final key =
        '${settings.hashCode}|$query|${year ?? ''}|${isTvHint ? 'tv' : 'movie'}';
    if (_cache.containsKey(key)) return Future.value(_cache[key]);
    return _pending.putIfAbsent(key, () async {
      try {
        final url = await _lookup(settings, query, year, isTvHint);
        _cache[key] = url;
        return url;
      } catch (_) {
        // Do not cache transport failures: a later visit may succeed
        // once the network/proxy is back.
        return null;
      } finally {
        _pending.remove(key);
      }
    });
  }

  Future<String?> _lookup(
    TmdbSettings settings,
    String title,
    String? year,
    bool isTvHint,
  ) async {
    // Preferred kind first (episode count is a strong signal), the
    // other kind as fallback for single-episode series / specials.
    final kinds = isTvHint ? const ['tv', 'movie'] : const ['movie', 'tv'];
    for (final kind in kinds) {
      final match = await _searchKind(settings, kind, title, year);
      if (match != null) return match;
    }
    return null;
  }

  Future<String?> _searchKind(
    TmdbSettings settings,
    String kind,
    String title,
    String? year,
  ) async {
    // Year-filtered first for precision; unfiltered retry because
    // catalog years (douban/source) sometimes disagree with TMDB.
    final attempts = <String?>[
      if (year != null && RegExp(r'^(19|20)\d{2}$').hasMatch(year)) year,
      null,
    ];
    for (final attemptYear in attempts) {
      final response = await _dio.get<Object?>(
        '${apiRoot(settings.apiBase)}/search/$kind',
        queryParameters: {
          'api_key': settings.apiKey.trim(),
          'query': title,
          'language': 'zh-CN',
          'include_adult': false,
          if (attemptYear != null)
            (kind == 'tv' ? 'first_air_date_year' : 'primary_release_year'):
                attemptYear,
        },
      );
      final data = response.data;
      if (data is! Map) continue;
      final results = data['results'];
      if (results is! List || results.isEmpty) continue;
      final best = _pickBest(results, kind, title, year);
      if (best != null) {
        return imageUrl(settings.imageBase, best);
      }
    }
    return null;
  }

  /// Score candidates: exact (folded) title match dominates, year
  /// agreement breaks ties, popularity is the last resort. A
  /// candidate without a backdrop is unusable for our purpose.
  String? _pickBest(
    List<dynamic> results,
    String kind,
    String title,
    String? year,
  ) {
    final foldedQuery = _fold(title);
    String? bestPath;
    var bestScore = -1;
    for (final entry in results) {
      if (entry is! Map) continue;
      final backdrop = entry['backdrop_path']?.toString() ?? '';
      if (backdrop.isEmpty) continue;
      final names = [
        entry[kind == 'tv' ? 'name' : 'title']?.toString() ?? '',
        entry[kind == 'tv' ? 'original_name' : 'original_title']?.toString() ??
            '',
      ];
      var titleScore = 0;
      for (final name in names) {
        final folded = _fold(name);
        if (folded.isEmpty) continue;
        if (folded == foldedQuery) {
          titleScore = titleScore < 100 ? 100 : titleScore;
        } else if (folded.contains(foldedQuery) ||
            foldedQuery.contains(folded)) {
          titleScore = titleScore < 40 ? 40 : titleScore;
        }
      }
      // Year/popularity only break ties between title matches; on
      // their own they must never promote an unrelated result.
      if (titleScore == 0) continue;
      var score = titleScore;
      final date =
          (kind == 'tv' ? entry['first_air_date'] : entry['release_date'])
              ?.toString() ??
          '';
      if (year != null && date.startsWith(year)) score += 30;
      final popularity = (entry['popularity'] as num?)?.toDouble() ?? 0;
      score += popularity.clamp(0, 20).round();
      if (score > bestScore) {
        bestScore = score;
        bestPath = backdrop;
      }
    }
    return bestPath;
  }

  /// Settings-page probe: API base + key via /configuration.
  Future<TmdbProbeResult> testApi(TmdbSettings settings) async {
    if (settings.apiKey.trim().isEmpty) {
      return const TmdbProbeResult(false, '请先填写 TMDB Api Key');
    }
    if (settings.apiBase.trim().isEmpty) {
      return const TmdbProbeResult(false, '请先填写 API 代理地址');
    }
    try {
      final response = await _dio.get<Object?>(
        '${apiRoot(settings.apiBase)}/configuration',
        queryParameters: {'api_key': settings.apiKey.trim()},
      );
      final ok = (response.statusCode ?? 0) == 200;
      return TmdbProbeResult(
        ok,
        ok ? 'API 连接正常' : 'API 返回 HTTP ${response.statusCode}',
      );
    } on DioException catch (e) {
      return TmdbProbeResult(false, _describeError(e, 'API'));
    } catch (_) {
      return const TmdbProbeResult(false, 'API 测试失败');
    }
  }

  /// Settings-page probe: image host serves a known sample image.
  Future<TmdbProbeResult> testImage(TmdbSettings settings) async {
    if (settings.imageBase.trim().isEmpty) {
      return const TmdbProbeResult(false, '请先填写图片代理地址');
    }
    try {
      final response = await _dio.get<Object?>(
        imageUrl(settings.imageBase, _probeImagePath, size: 'w92'),
        options: Options(responseType: ResponseType.bytes),
      );
      final ok = (response.statusCode ?? 0) == 200;
      return TmdbProbeResult(
        ok,
        ok ? '图片连接正常' : '图片返回 HTTP ${response.statusCode}',
      );
    } on DioException catch (e) {
      return TmdbProbeResult(false, _describeError(e, '图片'));
    } catch (_) {
      return const TmdbProbeResult(false, '图片测试失败');
    }
  }

  String _describeError(DioException e, String label) {
    final status = e.response?.statusCode;
    if (status == 401 || status == 403) {
      return '$label 认证失败（HTTP $status），检查 Api Key';
    }
    if (status != null) return '$label 返回 HTTP $status';
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout => '$label 连接超时，检查代理地址',
      _ => '$label 连接失败，检查代理地址',
    };
  }
}
