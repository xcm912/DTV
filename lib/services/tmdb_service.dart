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

/// One cast member for the mobile detail 演职人员 row.
class TmdbCastMember {
  final String name;
  final String character;
  final String? profileUrl;
  const TmdbCastMember({
    required this.name,
    this.character = '',
    this.profileUrl,
  });
}

/// Rich TMDB metadata for the mobile (phone/tablet) detail page:
/// artwork, meta line and cast. Every field is optional — callers
/// fall back to source data per field, and a null result (no match
/// / offline / bad key) keeps the page exactly as before.
class TmdbDetails {
  final String? backdropUrl;
  final String? posterUrl;
  final String? overview;
  final String? releaseDate;
  final List<String> genres;
  final int? runtimeMinutes;
  final List<TmdbCastMember> cast;

  const TmdbDetails({
    this.backdropUrl,
    this.posterUrl,
    this.overview,
    this.releaseDate,
    this.genres = const [],
    this.runtimeMinutes,
    this.cast = const [],
  });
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
  final _detailsCache = <String, TmdbDetails?>{};
  final _detailsPending = <String, Future<TmdbDetails?>>{};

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

  /// Rich details (artwork + meta + cast) for the mobile detail
  /// page, or null on no match / unreachable. Never throws and
  /// never blocks playback: callers render source data first and
  /// upgrade in place when this lands. Cached per settings
  /// fingerprint for the session, misses included; transport
  /// failures are not cached.
  Future<TmdbDetails?> findDetails({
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
        'details|${settings.hashCode}|$query|${year ?? ''}|'
        '${isTvHint ? 'tv' : 'movie'}';
    if (_detailsCache.containsKey(key)) {
      return Future.value(_detailsCache[key]);
    }
    return _detailsPending.putIfAbsent(key, () async {
      try {
        final details = await _lookupDetails(settings, query, year, isTvHint);
        _detailsCache[key] = details;
        return details;
      } catch (_) {
        return null;
      } finally {
        _detailsPending.remove(key);
      }
    });
  }

  Future<TmdbDetails?> _lookupDetails(
    TmdbSettings settings,
    String title,
    String? year,
    bool isTvHint,
  ) async {
    final match = await _searchBest(settings, title, year, isTvHint);
    if (match == null) return null;
    final entry = match.entry;
    String? art(String field, String size) {
      final path = entry[field]?.toString() ?? '';
      return path.isEmpty
          ? null
          : imageUrl(settings.imageBase, path, size: size);
    }

    var details = TmdbDetails(
      backdropUrl: art('backdrop_path', 'w1280'),
      posterUrl: art('poster_path', 'w780'),
      overview: (entry['overview']?.toString() ?? '').trim().isEmpty
          ? null
          : entry['overview'].toString().trim(),
      releaseDate:
          (entry[match.kind == 'tv' ? 'first_air_date' : 'release_date']
                      ?.toString() ??
                  '')
              .trim()
              .isEmpty
          ? null
          : entry[match.kind == 'tv' ? 'first_air_date' : 'release_date']
                .toString(),
    );
    // Second hop for genres / runtime / cast. Failure here keeps
    // the search-level artwork instead of dropping everything.
    final id = entry['id'];
    if (id == null) return details;
    try {
      final response = await _dio.get<Object?>(
        '${apiRoot(settings.apiBase)}/${match.kind}/$id',
        queryParameters: {
          'api_key': settings.apiKey.trim(),
          'language': 'zh-CN',
          'append_to_response': 'credits',
        },
      );
      final data = response.data;
      if (data is! Map) return details;
      String? detailArt(String field, String size) {
        final path = data[field]?.toString() ?? '';
        return path.isEmpty
            ? null
            : imageUrl(settings.imageBase, path, size: size);
      }

      final genres = <String>[
        if (data['genres'] is List)
          for (final genre in data['genres'] as List)
            if (genre is Map && (genre['name']?.toString() ?? '').isNotEmpty)
              genre['name'].toString(),
      ];
      int? runtime;
      if (data['runtime'] is num) {
        runtime = (data['runtime'] as num).toInt();
      } else if (data['episode_run_time'] is List &&
          (data['episode_run_time'] as List).isNotEmpty &&
          (data['episode_run_time'] as List).first is num) {
        runtime = ((data['episode_run_time'] as List).first as num).toInt();
      }
      final cast = <TmdbCastMember>[];
      final credits = data['credits'];
      if (credits is Map && credits['cast'] is List) {
        for (final member in credits['cast'] as List) {
          if (member is! Map) continue;
          final name = member['name']?.toString().trim() ?? '';
          if (name.isEmpty) continue;
          final profile = member['profile_path']?.toString() ?? '';
          cast.add(
            TmdbCastMember(
              name: name,
              character: member['character']?.toString() ?? '',
              profileUrl: profile.isEmpty
                  ? null
                  : imageUrl(settings.imageBase, profile, size: 'w185'),
            ),
          );
          if (cast.length >= 20) break;
        }
      }
      final overview = data['overview']?.toString().trim() ?? '';
      details = TmdbDetails(
        backdropUrl: detailArt('backdrop_path', 'w1280') ?? details.backdropUrl,
        posterUrl: detailArt('poster_path', 'w780') ?? details.posterUrl,
        overview: overview.isEmpty ? details.overview : overview,
        releaseDate: details.releaseDate,
        genres: genres,
        runtimeMinutes: runtime != null && runtime > 0 ? runtime : null,
        cast: cast,
      );
    } catch (_) {
      // Keep search-level details; cast row simply stays hidden.
    }
    return details;
  }

  Future<String?> _lookup(
    TmdbSettings settings,
    String title,
    String? year,
    bool isTvHint,
  ) async {
    final match = await _searchBest(
      settings,
      title,
      year,
      isTvHint,
      requireBackdrop: true,
    );
    if (match == null) return null;
    final backdrop = match.entry['backdrop_path']?.toString() ?? '';
    if (backdrop.isEmpty) return null;
    return imageUrl(settings.imageBase, backdrop);
  }

  /// Best search hit across kinds: preferred kind first (episode
  /// count is a strong signal), the other kind as fallback for
  /// single-episode series / specials.
  Future<({String kind, Map<dynamic, dynamic> entry})?> _searchBest(
    TmdbSettings settings,
    String title,
    String? year,
    bool isTvHint, {
    bool requireBackdrop = false,
  }) async {
    final kinds = isTvHint ? const ['tv', 'movie'] : const ['movie', 'tv'];
    for (final kind in kinds) {
      final match = await _searchKind(
        settings,
        kind,
        title,
        year,
        requireBackdrop: requireBackdrop,
      );
      if (match != null) return (kind: kind, entry: match);
    }
    return null;
  }

  Future<Map<dynamic, dynamic>?> _searchKind(
    TmdbSettings settings,
    String kind,
    String title,
    String? year, {
    bool requireBackdrop = false,
  }) async {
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
      final best = _pickBest(
        results,
        kind,
        title,
        year,
        requireBackdrop: requireBackdrop,
      );
      if (best != null) return best;
    }
    return null;
  }

  /// Score candidates: exact (folded) title match dominates, year
  /// agreement breaks ties, popularity is the last resort. The TV
  /// backdrop lookup additionally requires backdrop art; the
  /// mobile details lookup accepts poster-only / art-less hits
  /// because credits and meta are still useful there.
  Map<dynamic, dynamic>? _pickBest(
    List<dynamic> results,
    String kind,
    String title,
    String? year, {
    bool requireBackdrop = false,
  }) {
    final foldedQuery = _fold(title);
    Map<dynamic, dynamic>? bestEntry;
    var bestScore = -1;
    for (final entry in results) {
      if (entry is! Map) continue;
      final backdrop = entry['backdrop_path']?.toString() ?? '';
      if (requireBackdrop && backdrop.isEmpty) continue;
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
        bestEntry = entry;
      }
    }
    return bestEntry;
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
