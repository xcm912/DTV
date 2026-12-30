import 'dart:convert';

import 'package:echotv/models/site.dart';
import 'package:echotv/pages/favorites.dart';
import 'package:echotv/pages/home.dart';
import 'package:echotv/pages/media_servers.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/providers/favorites_provider.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/media_server_service.dart';
import 'package:echotv/widgets/favorite_button.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Favorite _fav({
  String title = '测试剧',
  String kind = 'webdav',
  String sourceId = 'srv1',
  String itemId = 'http://nas/dav/剧集/',
  int saveTime = 0,
}) => Favorite(
  title: title,
  sourceName: '家里NAS',
  cover: '',
  year: '',
  totalEpisodes: 12,
  saveTime: saveTime,
  searchTitle: title,
  kind: kind,
  sourceId: sourceId,
  itemId: itemId,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Favorite model', () {
    test('legacy pre-1.1.63 entry loads and keys by title', () {
      final favorite = Favorite.fromJson({
        'title': '老剧',
        'source_name': '某采集',
        'cover': 'http://img/x.jpg',
        'year': '2020',
        'total_episodes': 30,
        'save_time': 1700000000,
        'search_title': '老剧',
        'origin': 'vod',
      });
      expect(favorite.kind, 'vod');
      expect(favorite.identity, 'vod||老剧');
      expect(favorite.totalEpisodes, 30);
    });

    test('same title on two drives stays two favorites', () {
      final a = _fav(sourceId: 'a');
      final b = _fav(sourceId: 'b');
      expect(a.identity, isNot(b.identity));
      final roundTrip = Favorite.fromJson(
        jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>,
      );
      expect(roundTrip.identity, a.identity);
      expect(roundTrip.kind, 'webdav');
    });

    test('corrupt stored entry does not wipe the list', () async {
      SharedPreferences.setMockInitialValues({
        'favorites': [
          jsonEncode(_fav().toJson()),
          'not json at all',
          '{"title": 42}',
        ],
      });
      final favorites = await ConfigService().getFavorites();
      expect(favorites, hasLength(2));
      expect(favorites.first.title, '测试剧');
    });
  });

  group('favorites provider', () {
    test('toggle persists, orders recent first, removes', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(favoritesProvider.notifier);
      // Let the initial load land.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(await notifier.toggle(_fav(title: '甲剧')), isTrue);
      expect(
        await notifier.toggle(_fav(title: '乙剧', itemId: 'http://nas/dav/乙剧/')),
        isTrue,
      );
      var state = container.read(favoritesProvider).value!;
      expect(state.map((f) => f.title), ['乙剧', '甲剧']);

      // Persisted through the existing config store.
      final stored = await ConfigService().getFavorites();
      expect(stored.map((f) => f.title), containsAll(['甲剧', '乙剧']));

      expect(await notifier.toggle(_fav(title: '甲剧')), isFalse);
      state = container.read(favoritesProvider).value!;
      expect(state.map((f) => f.title), ['乙剧']);
    });

    test('setFavorite is idempotent for iDuanJu mirroring', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(favoritesProvider.notifier);
      final favorite = _fav(kind: 'iduanju', sourceId: 'plugin1', itemId: '42');
      await notifier.setFavorite(favorite, true);
      await notifier.setFavorite(favorite, true);
      expect(container.read(favoritesProvider).value, hasLength(1));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('iduanju_favorite_plugin1_42'), isNull);
      await notifier.remove(favorite);
      expect(container.read(favoritesProvider).value, isEmpty);
      expect(prefs.getBool('iduanju_favorite_plugin1_42'), isFalse);
    });
  });

  group('favorite constructors', () {
    const server = MediaServer(
      id: 'srv1',
      name: '家里NAS',
      baseUrl: 'http://nas:5244/dav',
      username: 'u',
      password: 'p',
    );

    test('webdav folder counts videos and picks poster', () {
      final favorite = webDavFolderFavorite(
        server,
        'http://nas/dav/剧集/',
        '剧集',
        entries: const [
          DavEntry(
            name: '第2集.mkv',
            href: 'http://nas/dav/剧集/2.mkv',
            isDirectory: false,
          ),
          DavEntry(
            name: '第10集.mkv',
            href: 'http://nas/dav/剧集/10.mkv',
            isDirectory: false,
          ),
          DavEntry(
            name: 'poster.jpg',
            href: 'http://nas/dav/剧集/poster.jpg',
            isDirectory: false,
          ),
        ],
      );
      expect(favorite.totalEpisodes, 2);
      expect(favorite.cover, endsWith('poster.jpg'));
      expect(favorite.kind, 'webdav');
    });

    test('webdav favorite queue is videos only, natural order', () {
      final videos = davFavoriteVideos(const [
        DavEntry(name: '第10集.mkv', href: 'http://n/10.mkv', isDirectory: false),
        DavEntry(
          name: 'poster.jpg',
          href: 'http://n/p.jpg',
          isDirectory: false,
        ),
        DavEntry(name: '第2集.mkv', href: 'http://n/2.mkv', isDirectory: false),
        DavEntry(name: '花絮', href: 'http://n/extra/', isDirectory: true),
        DavEntry(name: '第1集.mp4', href: 'http://n/1.mp4', isDirectory: false),
        DavEntry(name: '主题曲.flac', href: 'http://n/t.flac', isDirectory: false),
      ]);
      expect(videos.map((e) => e.name), ['第1集.mp4', '第2集.mkv', '第10集.mkv']);
    });

    test('emby favorite strips the api_key token from the cover', () {
      final favorite = embyItemFavorite(
        server,
        const EmbyItem(
          id: 'item1',
          name: '电影',
          type: 'Movie',
          imageUrl: 'http://nas/Items/item1/Images/Primary?api_key=secret',
        ),
      );
      expect(favorite.cover, isNot(contains('secret')));
      expect(favorite.cover, isNot(contains('api_key')));
      expect(favorite.payload['type'], 'Movie');
    });
  });

  group('favorites page (sidebar under live)', () {
    Future<void> pumpPage(
      WidgetTester tester, {
      required List<Favorite> favorites,
      bool tv = false,
    }) async {
      SharedPreferences.setMockInitialValues({
        'favorites': [for (final f in favorites) jsonEncode(f.toJson())],
      });
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidTvProvider.overrideWith((ref) async => tv),
            hotMoviesProvider.overrideWith((ref) async => []),
            hotTvShowsProvider.overrideWith((ref) async => []),
            hotVarietyShowsProvider.overrideWith((ref) async => []),
          ],
          child: const MaterialApp(home: FavoritesPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('empty state explains where favorites come from', (
      tester,
    ) async {
      await pumpPage(tester, favorites: []);
      expect(find.text('还没有收藏'), findsOneWidget);
    });

    testWidgets('poster wall shows favorites with source subtitle', (
      tester,
    ) async {
      await pumpPage(tester, favorites: [_fav(saveTime: 10)]);
      expect(find.text('我的收藏'), findsOneWidget);
      expect(find.text('测试剧'), findsWidgets);
      expect(find.textContaining('家里NAS'), findsOneWidget);
    });

    testWidgets('long press menu removes the favorite', (tester) async {
      await pumpPage(tester, favorites: [_fav(saveTime: 10)]);
      await tester.longPress(find.text('测试剧').first);
      await tester.pumpAndSettle();
      expect(find.text('取消收藏'), findsOneWidget);
      await tester.tap(find.text('取消收藏'));
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏'), findsOneWidget);
      final stored = await ConfigService().getFavorites();
      expect(stored, isEmpty);
    });

    testWidgets('deleted source prompts with a remove option', (tester) async {
      await pumpPage(tester, favorites: [_fav(saveTime: 10)]);
      await tester.tap(find.text('测试剧').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('已被删除或停用'), findsOneWidget);
      await tester.tap(find.text('移除收藏'));
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏'), findsOneWidget);
    });

    testWidgets('TV menu button skips traversal, card stays reachable', (
      tester,
    ) async {
      await pumpPage(tester, favorites: [_fav(saveTime: 10)], tv: true);
      final menu = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.more_vert),
      );
      expect(menu.focusNode, isNotNull);
      expect(menu.focusNode!.skipTraversal, isTrue);
      expect(menu.focusNode!.canRequestFocus, isTrue);
    });
  });

  group('navigation entry under live', () {
    Future<void> pumpLayout(
      WidgetTester tester, {
      required Size size,
      required bool tv,
    }) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [androidTvProvider.overrideWith((ref) async => tv)],
          child: const MaterialApp(
            home: MainLayout(currentPath: '/favorites', child: SizedBox()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('sidebar: favorites directly below live', (tester) async {
      await pumpLayout(tester, size: const Size(1280, 800), tv: true);
      expect(find.text('收藏'), findsOneWidget);
      final liveY = tester.getTopLeft(find.text('直播')).dy;
      final favoritesY = tester.getTopLeft(find.text('收藏')).dy;
      final settingsY = tester.getTopLeft(find.text('系统设置')).dy;
      expect(favoritesY, greaterThan(liveY));
      expect(favoritesY, lessThan(settingsY));
    });

    testWidgets('phone bottom nav: favorites after live', (tester) async {
      await pumpLayout(tester, size: const Size(390, 800), tv: false);
      expect(find.text('收藏'), findsOneWidget);
      final liveX = tester.getTopLeft(find.text('直播')).dx;
      final favoritesX = tester.getTopLeft(find.text('收藏')).dx;
      expect(favoritesX, greaterThan(liveX));
    });
  });

  testWidgets('FavoriteButton toggles heart state', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: FavoriteButton(favorite: _fav())),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.favorite), findsNothing);
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.text('已收藏到首页'), findsOneWidget);
  });
}
