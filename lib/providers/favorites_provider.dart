import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/site.dart';
import '../services/config_service.dart';

/// Home favorites (Jason 1.1.63): one store for every source —
/// aggregated VOD detail, WebDAV folders, Emby, TVBox/py, CatPaw,
/// Hiker, web sources and iDuanJu. Persisted through the existing
/// ConfigService favorites list, so pre-1.1.63 detail-page
/// favorites appear on the home row unchanged.
final favoritesProvider =
    NotifierProvider<FavoritesNotifier, AsyncValue<List<Favorite>>>(
      FavoritesNotifier.new,
    );

class FavoritesNotifier extends Notifier<AsyncValue<List<Favorite>>> {
  @override
  AsyncValue<List<Favorite>> build() {
    _load();
    return const AsyncLoading();
  }

  Future<void> _load() async {
    try {
      final favorites = await ref.read(configServiceProvider).getFavorites();
      if (!ref.mounted) return;
      state = AsyncData(_sorted(favorites));
    } catch (error, stack) {
      if (ref.mounted) state = AsyncError(error, stack);
    }
  }

  /// Most recently favorited first; de-duplicated by identity
  /// (a legacy title favorite and a re-favorited same title merge).
  static List<Favorite> _sorted(List<Favorite> favorites) {
    final seen = <String>{};
    final unique = [
      for (final favorite in favorites)
        if (seen.add(favorite.identity)) favorite,
    ];
    unique.sort((a, b) => b.saveTime.compareTo(a.saveTime));
    return unique;
  }

  bool isFavorite(Favorite favorite) =>
      (state.value ?? const []).any((f) => f.identity == favorite.identity);

  /// Toggle [favorite]; returns true when it is now favorited.
  /// Re-favoriting refreshes cover/episode count and moves the
  /// entry to the front of the home row.
  Future<bool> toggle(Favorite favorite) async {
    final current = state.value ?? await _ensureLoaded();
    if (current.any((f) => f.identity == favorite.identity)) {
      await _save([
        for (final f in current)
          if (f.identity != favorite.identity) f,
      ]);
      await _syncIduanJu(favorite, false);
      return false;
    }
    final stamped = favorite.copyWith(
      saveTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    await _save([stamped, ...current]);
    await _syncIduanJu(favorite, true);
    return true;
  }

  /// Set an explicit state (iDuanJu's own bookmark toggle drives
  /// this so both stores stay in agreement).
  Future<void> setFavorite(Favorite favorite, bool added) async {
    final current = state.value ?? await _ensureLoaded();
    final exists = current.any((f) => f.identity == favorite.identity);
    if (exists == added) return;
    if (added) {
      await _save([
        favorite.copyWith(
          saveTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
        ...current,
      ]);
    } else {
      await _save([
        for (final f in current)
          if (f.identity != favorite.identity) f,
      ]);
    }
  }

  Future<void> remove(Favorite favorite) async {
    final current = state.value ?? await _ensureLoaded();
    await _save([
      for (final f in current)
        if (f.identity != favorite.identity) f,
    ]);
    await _syncIduanJu(favorite, false);
  }

  Future<List<Favorite>> _ensureLoaded() async {
    final favorites = await ref.read(configServiceProvider).getFavorites();
    final sorted = _sorted(favorites);
    if (ref.mounted) state = AsyncData(sorted);
    return sorted;
  }

  Future<void> _save(List<Favorite> favorites) async {
    final sorted = _sorted(favorites);
    // UI first (home row reacts immediately), then persist.
    if (ref.mounted) state = AsyncData(sorted);
    await ref.read(configServiceProvider).saveFavorites(sorted);
  }

  /// iDuanJu keeps its own favorite flags/list inside the plugin
  /// pages; mirror unified changes there so its bookmark state
  /// never disagrees with the home row.
  Future<void> _syncIduanJu(Favorite favorite, bool added) async {
    if (favorite.kind != 'iduanju') return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(
        'iduanju_favorite_${favorite.sourceId}_${favorite.itemId}',
        added,
      );
      final raw = prefs.getString('iduanju_favorites_v1');
      final rows = raw == null
          ? <Map<String, dynamic>>[]
          : [
              for (final row in jsonDecode(raw) as List)
                if (row is Map) Map<String, dynamic>.from(row),
            ];
      rows.removeWhere(
        (row) =>
            row['plugin']?.toString() == favorite.sourceId &&
            row['id']?.toString() == favorite.itemId,
      );
      if (added) {
        rows.insert(0, {
          'plugin': favorite.sourceId,
          'id': favorite.itemId,
          'title': favorite.title,
        });
      }
      await prefs.setString('iduanju_favorites_v1', jsonEncode(rows));
    } catch (_) {
      // The unified store already saved; the plugin page will
      // re-sync on its next toggle.
    }
  }
}
