import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:echotv/services/tmdb_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeTmdbAdapter implements HttpClientAdapter {
  _FakeTmdbAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);

  @override
  String getProxyUrl(
    String originalUrl, {
    String? referer,
    Map<String, String> headers = const {},
  }) => 'http://127.0.0.1:1234/proxy/index.m3u8';
}

class _FixtureQuality extends VideoQualityService {
  @override
  Future<VideoQualityInfo> detectQuality(
    String url, {
    Map<String, String> headers = const {},
    bool measureSpeed = true,
    CancelToken? cancelToken,
  }) async =>
      VideoQualityInfo(quality: '1080p', loadSpeed: '900 KB/s', pingTime: 40);
}

_FakeTmdbAdapter _tmdbAdapter({bool withCast = true}) {
  return _FakeTmdbAdapter((options) {
    if (options.path.contains('/search/')) {
      return _json({
        'results': [
          {
            'id': 42,
            'title': '复仇者联盟5',
            'original_title': 'Avengers Doomsday',
            'release_date': '2026-12-16',
            'backdrop_path': '/backdrop.jpg',
            'poster_path': '/poster.jpg',
            'overview': '来自三个宇宙的英雄。',
            'popularity': 90,
          },
        ],
      });
    }
    return _json({
      'id': 42,
      'backdrop_path': '/backdrop.jpg',
      'poster_path': '/poster.jpg',
      'overview': '来自三个宇宙的英雄。',
      'runtime': 165,
      'genres': [
        {'name': '科幻'},
        {'name': '动作'},
      ],
      'credits': {
        'cast': withCast
            ? [
                {
                  'name': '小罗伯特·唐尼',
                  'character': '毁灭博士',
                  'profile_path': '/rdj.jpg',
                },
                {'name': '克里斯·埃文斯', 'character': '史蒂夫', 'profile_path': null},
              ]
            : [],
      },
    });
  });
}

class _FakeCmsService extends CmsService {
  _FakeCmsService(super.ref);
  int detailCalls = 0;

  @override
  Future<VideoDetail?> getDetail(SiteConfig site, String id) async {
    detailCalls++;
    // First call is the background full-detail fetch on entry; keep
    // the stale URL so the retry path is what swaps in the fresh one.
    if (detailCalls == 1) return null;
    return VideoDetail(
      id: id,
      title: '复仇者联盟5',
      poster: '',
      source: site.key,
      sourceName: site.name,
      cmsSite: site,
      playGroups: [
        PlayGroup(
          name: '高清',
          titles: ['TC中字'],
          urls: ['https://fixture.test/fresh.mp4'],
        ),
      ],
    );
  }
}

List<VideoDetail> _sources() => [
  for (var i = 1; i <= 3; i++)
    VideoDetail(
      id: '源站$i',
      title: '复仇者联盟5',
      poster: '',
      source: '源站$i',
      sourceName: '源站$i',
      playGroups: [
        PlayGroup(
          name: '高清',
          titles: ['TC中字'],
          urls: ['https://fixture.test/$i.mp4'],
        ),
      ],
    ),
];

Future<void> _pumpDetail(
  WidgetTester tester, {
  required Size size,
  required TargetPlatform platform,
  bool tv = false,
  _FakeTmdbAdapter? adapter,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final dio = Dio()..httpClientAdapter = adapter ?? _tmdbAdapter();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        androidTvProvider.overrideWith((ref) => tv),
        adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
        videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
        tmdbServiceProvider.overrideWithValue(TmdbService(dio: dio)),
      ],
      child: MaterialApp(
        theme: ThemeData(
          platform: platform,
          splashFactory: NoSplash.splashFactory,
        ),
        home: VideoDetailPage(
          subject: DoubanSubject(
            id: '',
            title: '复仇者联盟5',
            rate: '8.5',
            cover: '',
            year: '2026',
            description: '源站简介。',
          ),
          searchResults: _sources(),
          preferredSource: _sources().first,
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('TmdbService.findDetails', () {
    test('search + credits hop returns art, meta and cast, cached', () async {
      final adapter = _tmdbAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final service = TmdbService(dio: dio);
      final details = await service.findDetails(
        settings: TmdbSettings.defaults,
        title: '复仇者联盟5',
        year: '2026',
        isTvHint: false,
      );
      expect(details, isNotNull);
      expect(details!.posterUrl, 'https://images.tmdb.org/t/p/w780/poster.jpg');
      expect(
        details.backdropUrl,
        'https://images.tmdb.org/t/p/w1280/backdrop.jpg',
      );
      expect(details.releaseDate, '2026-12-16');
      expect(details.genres, ['科幻', '动作']);
      expect(details.runtimeMinutes, 165);
      expect(details.cast, hasLength(2));
      expect(details.cast.first.name, '小罗伯特·唐尼');
      expect(
        details.cast.first.profileUrl,
        'https://images.tmdb.org/t/p/w185/rdj.jpg',
      );
      expect(details.cast.last.profileUrl, isNull);
      final requestCount = adapter.requests.length;
      final again = await service.findDetails(
        settings: TmdbSettings.defaults,
        title: '复仇者联盟5',
        year: '2026',
        isTvHint: false,
      );
      expect(identical(details, again), isTrue);
      expect(adapter.requests, hasLength(requestCount), reason: '走缓存');
    });

    test('no match returns null, never throws', () async {
      final adapter = _FakeTmdbAdapter((_) => _json({'results': []}));
      final dio = Dio()..httpClientAdapter = adapter;
      final service = TmdbService(dio: dio);
      expect(
        await service.findDetails(
          settings: TmdbSettings.defaults,
          title: '不存在的片子',
          isTvHint: false,
        ),
        isNull,
      );
    });
  });

  testWidgets(
    'phone portrait: header, meta, player, play, actions, sources, cast '
    'in screenshot order',
    (tester) async {
      await _pumpDetail(
        tester,
        size: const Size(390, 844),
        platform: TargetPlatform.iOS,
      );
      expect(tester.takeException(), isNull);
      for (final key in [
        'mobile-detail-header',
        'mobile-detail-meta',
        'mobile-detail-player',
        'mobile-detail-play',
        'mobile-detail-actions',
        'mobile-detail-description',
        'mobile-detail-sources',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      double dy(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      expect(dy('mobile-detail-header'), lessThan(dy('mobile-detail-meta')));
      expect(dy('mobile-detail-meta'), lessThan(dy('mobile-detail-player')));
      expect(dy('mobile-detail-player'), lessThan(dy('mobile-detail-play')));
      // Regression (1.1.35): the player must be mounted on entry so
      // autoplay uses the fresh URL, not after a later play tap.
      expect(find.byType(EchoVideoPlayer), findsOneWidget);
      expect(dy('mobile-detail-play'), lessThan(dy('mobile-detail-actions')));
      expect(
        dy('mobile-detail-actions'),
        lessThan(dy('mobile-detail-description')),
      );
      expect(
        dy('mobile-detail-description'),
        lessThan(dy('mobile-detail-sources')),
      );
      // Meta line carries TMDB date/genres/runtime.
      expect(find.textContaining('2026-12-16'), findsOneWidget);
      expect(find.textContaining('165 分钟'), findsOneWidget);
      // Play button shows current source underneath.
      expect(find.textContaining('源站1'), findsWidgets);
      // Phone also splits episodes/sources side by side (Jason
      // 1.1.37 supplement), no tab switch; cast stays below.
      expect(find.byType(TabBarView), findsNothing);
      final phoneEpisodes = tester.getRect(
        find.byKey(const ValueKey('mobile-detail-episodes')),
      );
      final phoneSources = tester.getRect(
        find.byKey(const ValueKey('mobile-detail-source-column')),
      );
      expect(phoneEpisodes.right, lessThanOrEqualTo(phoneSources.left + 1));
      expect(phoneEpisodes.top, closeTo(phoneSources.top, 1));
      expect(find.text('选集'), findsOneWidget);
      expect(find.text('源站'), findsOneWidget);
      expect(find.text('重新测速'), findsOneWidget);
      // Regression (Jason真机：页面黑，字也是黑）: the dark source
      // panel must carry a full dark theme even under a light app
      // theme, or primary/text colors stay black on the dark card.
      final panelTheme = Theme.of(tester.element(find.text('选集')));
      expect(panelTheme.brightness, Brightness.dark);
      expect(panelTheme.colorScheme.primary, Colors.white);
      expect(panelTheme.textTheme.bodyMedium?.color, Colors.white);
      expect(
        tester.widget<Text>(find.text('选集')).style?.color,
        Colors.white,
      );
      expect(
        tester.widget<Text>(find.text('重新测速')).style?.color,
        Colors.white,
      );
      expect(tester.takeException(), isNull);
      // Cast is below the source section; scroll it into view.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('mobile-detail-cast')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('演职人员'), findsOneWidget);
      expect(find.text('小罗伯特·唐尼'), findsOneWidget);
      expect(find.text('毁灭博士'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('cast section hidden when TMDB has no cast', (tester) async {
    await _pumpDetail(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
      adapter: _tmdbAdapter(withCast: false),
    );
    expect(find.byKey(const ValueKey('mobile-detail-play')), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-detail-cast')), findsNothing);
    expect(find.text('演职人员'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tablet landscape: cast below split episodes/sources, no tabs', (
    tester,
  ) async {
    await _pumpDetail(
      tester,
      size: const Size(1180, 820),
      platform: TargetPlatform.iOS,
    );
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('mobile-detail-tablet-left')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mobile-detail-tablet-right')),
      findsOneWidget,
    );
    final left = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-tablet-left')),
    );
    final right = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-tablet-right')),
    );
    expect(left.right, lessThanOrEqualTo(right.left + 1));
    expect(find.byKey(const ValueKey('mobile-detail-play')), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-detail-sources')), findsOneWidget);
    // Player window is in the right column, mounted on entry;
    // episodes/sources sit below it across the full width.
    expect(find.byType(EchoVideoPlayer), findsOneWidget);
    final player = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-player')),
    );
    expect(player.left, greaterThan(left.right - 1));
    final sources = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-sources')),
    );
    expect(sources.top, greaterThan(player.bottom - 1));
    expect(sources.width, greaterThan(player.width));
    // Jason 1.1.38: cast row back below the source section, and
    // episodes/sources are side by side instead of tab-switched.
    final cast = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-cast')),
    );
    expect(cast.top, greaterThanOrEqualTo(sources.bottom - 1));
    expect(find.text('演职人员'), findsOneWidget);
    expect(find.byType(TabBarView), findsNothing);
    final episodes = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-episodes')),
    );
    final sourceColumn = tester.getRect(
      find.byKey(const ValueKey('mobile-detail-source-column')),
    );
    expect(episodes.right, lessThanOrEqualTo(sourceColumn.left + 1));
    expect(episodes.top, closeTo(sourceColumn.top, 1));
    expect(find.text('选集'), findsOneWidget);
    expect(find.text('源站'), findsOneWidget);
    // Both contents are live at once: episode title and source cards
    // with speed info / re-probe.
    expect(find.text('TC中字'), findsWidgets);
    expect(find.text('重新测速'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('retry refetches fresh CMS playback URL', (tester) async {
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final site = SiteConfig(
      key: 'cms1',
      name: '量子',
      api: 'https://fixture.test/api',
    );
    final stale = VideoDetail(
      id: '42',
      title: '复仇者联盟5',
      poster: '',
      source: 'cms1',
      sourceName: '量子',
      cmsSite: site,
      playGroups: [
        PlayGroup(
          name: '高清',
          titles: ['TC中字'],
          urls: ['https://fixture.test/stale.mp4'],
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          androidTvProvider.overrideWith((ref) => false),
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
          cmsServiceProvider.overrideWith(_FakeCmsService.new),
        ],
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.iOS,
            splashFactory: NoSplash.splashFactory,
          ),
          home: VideoDetailPage(
            subject: DoubanSubject(
              id: '',
              title: '复仇者联盟5',
              rate: '8.5',
              cover: '',
              year: '2026',
            ),
            searchResults: [stale],
            preferredSource: stale,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    EchoVideoPlayer player() =>
        tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer));
    expect(player().url, 'https://fixture.test/stale.mp4');
    final revision = player().playbackRevision;
    player().onRetry!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(player().url, 'https://fixture.test/fresh.mp4');
    expect(player().playbackRevision, isNot(revision));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tablet detail opens immersive: shell sidebar covered', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          androidTvProvider.overrideWith((ref) => false),
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
        ],
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.iOS,
            splashFactory: NoSplash.splashFactory,
          ),
          home: Row(
            children: [
              const SizedBox(width: 220, child: Text('侧栏分类')),
              Expanded(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (context) => Consumer(
                      builder: (context, ref, _) => Center(
                        child: FilledButton(
                          onPressed: () => openVideoDetailPage(
                            context,
                            ref,
                            subject: DoubanSubject(
                              id: '',
                              title: '复仇者联盟5',
                              rate: '8.5',
                              cover: '',
                              year: '2026',
                            ),
                            searchResults: _sources(),
                            preferredSource: _sources().first,
                          ),
                          child: const Text('打开详情'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('mobile-detail-player')), findsOneWidget);
    expect(find.text('侧栏分类').hitTestable(), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('windows detail unchanged: no mobile layout', (tester) async {
    await _pumpDetail(
      tester,
      size: const Size(1280, 800),
      platform: TargetPlatform.windows,
    );
    // Jason 1.1.40: Win 详情恢复 1.1.37 以前旧格局（平板格局
    // 字太小眼睛花，暂时不改），不走移动布局。
    expect(find.byKey(const ValueKey('mobile-detail-play')), findsNothing);
    expect(find.byKey(const ValueKey('mobile-detail-header')), findsNothing);
    expect(find.text('选集'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('android TV detail unchanged: no mobile layout', (tester) async {
    await _pumpDetail(
      tester,
      size: const Size(1280, 720),
      platform: TargetPlatform.android,
      tv: true,
    );
    expect(find.byKey(const ValueKey('mobile-detail-play')), findsNothing);
    expect(find.byKey(const ValueKey('tv-detail-play-button')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
