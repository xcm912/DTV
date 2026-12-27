import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/tmdb_settings.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/tmdb_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Fake TMDB HTTP layer: records requests, answers from [handler].
class _FakeTmdbAdapter implements HttpClientAdapter {
  _FakeTmdbAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

TmdbService _service(_FakeTmdbAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  return TmdbService(dio: dio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TmdbService matching', () {
    test('tv hint searches tv first, exact title + year wins, '
        'backdrop URL uses image base', () async {
      final adapter = _FakeTmdbAdapter((options) {
        expect(options.path, contains('/3/search/tv'));
        expect(options.queryParameters['first_air_date_year'], '2016');
        return _json({
          'results': [
            {
              'name': '信号发射器',
              'first_air_date': '2016-01-01',
              'backdrop_path': '/wrong.jpg',
              'popularity': 99,
            },
            {
              'name': '信号',
              'original_name': 'Signal',
              'first_air_date': '2016-01-22',
              'backdrop_path': '/signal.jpg',
              'popularity': 50,
            },
            {
              'name': '信号',
              'first_air_date': '2016-01-22',
              'backdrop_path': null,
              'popularity': 100,
            },
          ],
        });
      });
      final url = await _service(adapter).findBackdropUrl(
        settings: TmdbSettings.defaults,
        title: '信号',
        year: '2016',
        isTvHint: true,
      );
      expect(url, 'https://images.tmdb.org/t/p/w1280/signal.jpg');
      expect(adapter.requests, hasLength(1));
    });

    test('year-filtered miss retries unfiltered, then other kind', () async {
      final adapter = _FakeTmdbAdapter((options) {
        final year =
            options.queryParameters['primary_release_year'] ??
            options.queryParameters['first_air_date_year'];
        if (options.path.contains('/search/movie') && year == null) {
          return _json({
            'results': [
              {
                'title': '测试电影',
                'release_date': '2024-05-01',
                'backdrop_path': '/movie.jpg',
                'popularity': 10,
              },
            ],
          });
        }
        return _json({'results': []});
      });
      final url = await _service(adapter).findBackdropUrl(
        settings: TmdbSettings.defaults,
        title: '测试电影',
        year: '2025',
        isTvHint: false,
      );
      expect(url, endsWith('/w1280/movie.jpg'));
      // movie+year, movie, tv+year would only run if movie missed.
      expect(adapter.requests, hasLength(2));
    });

    test('no confident match and HTTP failure both return null', () async {
      final noMatch = _FakeTmdbAdapter(
        (_) => _json({
          'results': [
            {
              'name': '完全无关的剧',
              'first_air_date': '2020-01-01',
              'backdrop_path': '/x.jpg',
              'popularity': 100,
            },
          ],
        }),
      );
      expect(
        await _service(noMatch).findBackdropUrl(
          settings: TmdbSettings.defaults,
          title: '信号',
          year: '2016',
          isTvHint: true,
        ),
        isNull,
      );

      final failing = _FakeTmdbAdapter(
        (_) => _json({'status_message': 'bad key'}, 401),
      );
      expect(
        await _service(failing).findBackdropUrl(
          settings: TmdbSettings.defaults,
          title: '信号',
          year: '2016',
          isTvHint: true,
        ),
        isNull,
      );
    });

    test('results are cached per title/settings; empty key disables', () async {
      final adapter = _FakeTmdbAdapter(
        (_) => _json({
          'results': [
            {
              'name': '信号',
              'first_air_date': '2016-01-22',
              'backdrop_path': '/signal.jpg',
              'popularity': 1,
            },
          ],
        }),
      );
      final service = _service(adapter);
      final first = await service.findBackdropUrl(
        settings: TmdbSettings.defaults,
        title: '信号 第1季',
        year: '2016',
        isTvHint: true,
      );
      final second = await service.findBackdropUrl(
        settings: TmdbSettings.defaults,
        title: '信号',
        year: '2016',
        isTvHint: true,
      );
      expect(first, second);
      expect(adapter.requests, hasLength(1), reason: '第二次走缓存');

      expect(
        await service.findBackdropUrl(
          settings: TmdbSettings.defaults.copyWith(apiKey: '  '),
          title: '信号',
          year: '2016',
          isTvHint: true,
        ),
        isNull,
      );
      expect(adapter.requests, hasLength(1), reason: '空 Key 不发请求');
    });

    test('probes report api/image health and auth failure', () async {
      final adapter = _FakeTmdbAdapter((options) {
        if (options.path.contains('/configuration')) {
          return options.queryParameters['api_key'] == 'bad'
              ? _json({'status_message': 'Invalid API key'}, 401)
              : _json({'images': {}});
        }
        return ResponseBody.fromBytes([1, 2, 3], 200);
      });
      final service = _service(adapter);
      expect((await service.testApi(TmdbSettings.defaults)).ok, isTrue);
      expect((await service.testImage(TmdbSettings.defaults)).ok, isTrue);
      final bad = await service.testApi(
        TmdbSettings.defaults.copyWith(apiKey: 'bad'),
      );
      expect(bad.ok, isFalse);
      expect(bad.message, contains('认证失败'));
    });
  });

  group('TMDB settings persistence', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test(
      'defaults when unset, saved values round-trip, clear restores',
      () async {
        final config = ConfigService();
        expect(await config.getTmdbSettings(), TmdbSettings.defaults);
        expect(TmdbSettings.defaults.apiBase, 'https://api.tmdb.org');
        expect(TmdbSettings.defaults.imageBase, 'https://images.tmdb.org/t/p');
        expect(TmdbSettings.defaults.apiKey, isNotEmpty);

        const custom = TmdbSettings(
          apiKey: 'my-key',
          apiBase: 'https://proxy.example.com',
          imageBase: 'https://img.example.com/t/p',
        );
        await config.saveTmdbSettings(custom);
        expect(await config.getTmdbSettings(), custom);

        await config.clearTmdbSettings();
        expect(await config.getTmdbSettings(), TmdbSettings.defaults);
      },
    );
  });

  group('TV detail revamp', () {
    late _VideoPlatform video;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      final previous = VideoPlayerPlatform.instance;
      video = _VideoPlatform();
      VideoPlayerPlatform.instance = video;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      addTearDown(
        () => messenger.setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          null,
        ),
      );
    });

    List<VideoDetail> sources() => [
      for (var i = 1; i <= 6; i++)
        VideoDetail(
          id: '源站$i',
          title: '信号',
          poster: '',
          source: '源站$i',
          sourceName: '源站$i',
          playGroups: [
            PlayGroup(
              name: '线路1',
              titles: [
                for (var e = 1; e <= 16; e++)
                  '第${e.toString().padLeft(2, '0')}集',
              ],
              urls: [
                for (var e = 1; e <= 16; e++) 'https://fixture.test/$i-$e.mp4',
              ],
            ),
          ],
        ),
    ];

    Future<void> pumpShell(WidgetTester tester, {required bool tv}) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final adapter = _FakeTmdbAdapter(
        (_) => _json({
          'results': [
            {
              'name': '信号',
              'first_air_date': '2016-01-22',
              'backdrop_path': '/signal.jpg',
              'popularity': 50,
            },
          ],
        }),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidTvProvider.overrideWith((ref) => tv),
            adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
            videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
            tmdbServiceProvider.overrideWithValue(_service(adapter)),
          ],
          child: MaterialApp(
            theme: ThemeData(
              platform: tv ? TargetPlatform.android : TargetPlatform.windows,
              splashFactory: NoSplash.splashFactory,
            ),
            // ShellRoute shape: MainLayout (sidebar) outside, nested
            // navigator in the content area. In-shell pushes keep
            // the sidebar; root pushes (TV detail) cover it.
            home: MainLayout(
              currentPath: '/series',
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => Builder(
                    builder: (context) => Consumer(
                      builder: (context, ref, _) => Center(
                        child: ElevatedButton(
                          autofocus: true,
                          onPressed: () => openVideoDetailPage(
                            context,
                            ref,
                            subject: DoubanSubject(
                              id: '',
                              title: '信号',
                              rate: '9.1',
                              cover: '',
                              year: '2016',
                              description: '谜案搜查队。',
                            ),
                            searchResults: sources(),
                            preferredSource: sources().first,
                          ),
                          child: const Text('打开详情'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openDetail(WidgetTester tester) async {
      await tester.tap(find.text('打开详情'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      if (video.events.isNotEmpty) video.ready(0);
      await tester.pumpAndSettle();
    }

    testWidgets('TV detail is immersive: no sidebar, TMDB backdrop, '
        'compact chips, focus path intact, back restores shell', (
      tester,
    ) async {
      await pumpShell(tester, tv: true);
      expect(find.byKey(const ValueKey('pc_sidebar')), findsOneWidget);
      await openDetail(tester);

      // No sidebar over the detail page; backdrop comes from TMDB.
      expect(find.byKey(const ValueKey('pc_sidebar')), findsNothing);
      expect(find.text('剧集'), findsNothing);
      expect(
        find.byKey(const ValueKey('tv-detail-tmdb-backdrop')),
        findsOneWidget,
      );
      final backdrop = tester.widget<Image>(
        find.byKey(const ValueKey('tv-detail-tmdb-backdrop')),
      );
      expect(
        (backdrop.image as NetworkImage).url,
        'https://images.tmdb.org/t/p/w1280/signal.jpg',
      );

      // Compact light chips / source cards: 38 high, more per row.
      expect(find.byKey(const ValueKey('tv-detail-poster')), findsNothing);
      final episodeChip = tester.getRect(find.text('第01集'));
      final chipBox = tester.getRect(
        find
            .ancestor(of: find.text('第01集'), matching: find.byType(Container))
            .first,
      );
      expect(chipBox.height, 38);
      expect(episodeChip.height, lessThan(38));
      // At 1280 wide the first row now shows at least 8 episode chips.
      final visibleEpisodes = [
        for (var e = 1; e <= 16; e++)
          if (find
              .text('第${e.toString().padLeft(2, '0')}集')
              .evaluate()
              .isNotEmpty)
            e,
      ];
      expect(visibleEpisodes.length, greaterThanOrEqualTo(8));
      final sourceCard = tester.getRect(
        find
            .ancestor(
              of: find.textContaining('源站2'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(sourceCard.height, 38);
      expect(sourceCard.width, lessThanOrEqualTo(230));

      // Focus: play first, down enters the source row.
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-detail-play');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('tv-detail-play'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv-detail-play');

      // Back returns to the shell with its sidebar.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pc_sidebar')), findsOneWidget);
      expect(find.text('打开详情'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('windows detail immersive like tablet, no sidebar', (tester) async {
      await pumpShell(tester, tv: false);
      await openDetail(tester);
      // Jason 1.1.38: Win 详情统一平板格局全屏沉浸，侧栏去掉；
      // 仍不是 TV 布局（无 TMDB TV 背景层）。
      expect(find.byKey(const ValueKey('pc_sidebar')), findsNothing);
      expect(find.byKey(const ValueKey('mobile-detail-play')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('tv-detail-tmdb-backdrop')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final size in [
      const Size(960, 540),
      const Size(1280, 720),
      const Size(1920, 1080),
      const Size(3840, 2160),
    ]) {
      testWidgets(
        'TV detail fits ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final adapter = _FakeTmdbAdapter((_) => _json({'results': []}));
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                androidTvProvider.overrideWith((ref) => true),
                adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
                videoQualityServiceProvider.overrideWithValue(
                  _FixtureQuality(),
                ),
                tmdbServiceProvider.overrideWithValue(_service(adapter)),
              ],
              child: MaterialApp(
                theme: ThemeData(
                  platform: TargetPlatform.android,
                  splashFactory: NoSplash.splashFactory,
                ),
                home: VideoDetailPage(
                  subject: DoubanSubject(
                    id: '',
                    title: '信号',
                    rate: '9.1',
                    cover: '',
                    year: '2016',
                    description: '谜案搜查队。' * 8,
                  ),
                  searchResults: sources(),
                  preferredSource: sources().first,
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          if (video.events.isNotEmpty) video.ready(0);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('tv-detail-play-button')),
            findsOneWidget,
          );
          // TMDB miss falls back to poster backdrop, page still fine.
          expect(
            find.byKey(const ValueKey('tv-detail-tmdb-backdrop')),
            findsNothing,
          );
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  });

  testWidgets('TMDB settings page loads defaults, tests, saves, clears', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final adapter = _FakeTmdbAdapter((options) {
      if (options.path.contains('/configuration')) {
        return _json({'images': {}});
      }
      return ResponseBody.fromBytes([1], 200);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [tmdbServiceProvider.overrideWithValue(_service(adapter))],
        child: const MaterialApp(home: TmdbSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('TMDB 设置'), findsWidgets);
    expect(find.text('https://api.tmdb.org'), findsWidgets);
    expect(find.text('https://images.tmdb.org/t/p'), findsWidgets);
    expect(find.text('测试'), findsNWidgets(2));

    await tester.tap(find.text('测试').first);
    await tester.pumpAndSettle();
    expect(find.text('API 连接正常'), findsOneWidget);
    await tester.tap(find.text('测试').last);
    await tester.pumpAndSettle();
    expect(find.text('图片连接正常'), findsOneWidget);

    // Built-in key is masked; tap 更换 to enter a custom key, save,
    // verify persistence; clear restores defaults (masked again).
    expect(find.text('****************'), findsOneWidget);
    await tester.tap(find.text('更换'));
    await tester.pumpAndSettle();
    final keyField = find.byType(TextField).first;
    await tester.enterText(keyField, 'custom-key');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('TMDB 设置已保存'), findsOneWidget);
    expect((await ConfigService().getTmdbSettings()).apiKey, 'custom-key');

    await tester.tap(find.text('清除'));
    await tester.pumpAndSettle();
    expect(
      (await ConfigService().getTmdbSettings()).apiKey,
      TmdbSettings.defaults.apiKey,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _FixtureQuality extends VideoQualityService {
  @override
  Future<VideoQualityInfo> detectQuality(
    String url, {
    Map<String, String> headers = const {},
    bool measureSpeed = true,
    CancelToken? cancelToken,
  }) async =>
      VideoQualityInfo(quality: '未知', loadSpeed: '100 KB/s', pingTime: 50);
}

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);

  @override
  String getProxyUrl(
    String originalUrl, {
    String? referer,
    Map<String, String> headers = const {},
  }) => 'http://127.0.0.1:1234/proxy/index.m3u8';
}

class _VideoPlatform extends VideoPlayerPlatform {
  final events = <int, StreamController<VideoEvent>>{};

  void ready(int id) => events[id]!.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      size: const Size(640, 360),
      duration: const Duration(minutes: 10),
    ),
  );

  @override
  Future<void> init() async {}
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    final id = events.length;
    events[id] = StreamController<VideoEvent>.broadcast(sync: true);
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async => events[playerId]!.close();
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}
