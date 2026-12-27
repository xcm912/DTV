import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/search.dart';
import 'package:echotv/pages/tvbox.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> show(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvBoxServiceProvider.overrideWith((ref) => _FixtureTvBox(ref, onResolve: () => 1)),
          doubanServiceProvider.overrideWith(_FixtureDouban.new),
          videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
        ],
        child: MaterialApp(theme: ThemeData(splashFactory: NoSplash.splashFactory), home: page),
      ),
    );
    await tester.pump();
  }

  testWidgets('a homepage detail can discover an enabled TVBox-only result', (
    tester,
  ) async {
    await show(
      tester,
      VideoDetailPage(
        subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: ''),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await tester.tap(find.text('源站'));
    await tester.pumpAndSettle();
    expect(find.text('测试 TVBox 站'), findsOneWidget);
    await tester.tap(find.text('选集'));
    await tester.pumpAndSettle();
    expect(find.text('测试 TVBox 站'), findsNothing);
    expect(find.text('自建线路'), findsOneWidget);
    expect(find.text('备用线路'), findsOneWidget);
    expect(find.text('自建第 1 集'), findsOneWidget);
    expect(find.text('备用第 1 集'), findsNothing);
    await Scrollable.ensureVisible(tester.element(find.text('备用线路')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('备用线路'));
    await tester.pumpAndSettle();
    expect(find.text('备用第 1 集'), findsOneWidget);
    expect(find.text('自建第 1 集'), findsNothing);
  });

  testWidgets('TVBox station entries share a poster row', (tester) async {
    await show(tester, const TvBoxBrowsePage(source: _source));
    await tester.pumpAndSettle();
    expect(find.byType(MovieCard), findsNWidgets(2));
    final first = tester.getTopLeft(find.byType(MovieCard).first);
    final second = tester.getTopLeft(find.byType(MovieCard).last);
    expect(first.dy, second.dy);
    expect(second.dx, greaterThan(first.dx));
  });

  testWidgets('resource numbers wrap while station names stay on the source tab', (tester) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        tvBoxServiceProvider.overrideWith((ref) => _FixtureTvBox(ref, versions: 12, onResolve: () => 1)),
        doubanServiceProvider.overrideWith(_FixtureDouban.new),
        configServiceProvider.overrideWithValue(_EmptyFixtureConfig()),
        videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
      ],
      child: MaterialApp(home: VideoDetailPage(
        subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: ''),
      )),
    ));
    await tester.pumpAndSettle();
    final first = find.text('资源 1');
    final last = find.text('资源 12');
    expect(first, findsOneWidget);
    expect(last, findsOneWidget);
    expect(tester.getTopLeft(last).dy, greaterThan(tester.getTopLeft(first).dy));
    expect(find.text('测试 TVBox 站'), findsNothing);
    expect(find.textContaining(' · 测试影片'), findsNothing);
    await Scrollable.ensureVisible(tester.element(last));
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    // Version picker is a RemoteAction chip now (TV focus ring);
    // selected state is the primary-coloured background.
    final chip = find.ancestor(of: last, matching: find.byType(Container)).first;
    final decoration = tester.widget<Container>(chip).decoration as BoxDecoration;
    expect(decoration.color, Theme.of(tester.element(last)).colorScheme.primary);
  });

  testWidgets('an enabled station joins the current search without reopening it', (tester) async {
    final container = ProviderContainer(overrides: [
      tvBoxServiceProvider.overrideWith((ref) => _FixtureTvBox(ref, enabled: false)),
      configServiceProvider.overrideWithValue(_EmptyFixtureConfig()),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: ThemeData(splashFactory: NoSplash.splashFactory), home: const SearchPage()),
    ));
    await tester.enterText(find.byType(TextField), '测试影片');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(MovieCard), findsNothing);
    (container.read(tvBoxServiceProvider) as _FixtureTvBox).enabled = true;
    container.invalidate(tvBoxSourcesProvider);
    await tester.pumpAndSettle();
    expect(find.byType(MovieCard), findsOneWidget);
  });

  for (final manual in [true, false]) {
    testWidgets('search ${manual ? 'opens the selected TVBox source' : 'starts the fastest measured source'}', (tester) async {
      final quality = _FixtureQuality();
      var resolutions = 0;
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [
          tvBoxServiceProvider.overrideWith((ref) => _FixtureTvBox(ref, onResolve: () => ++resolutions)),
          doubanServiceProvider.overrideWith(_FixtureDouban.new),
          configServiceProvider.overrideWithValue(_FixtureConfig()),
          cmsServiceProvider.overrideWith(_FixtureCms.new),
          videoQualityServiceProvider.overrideWithValue(quality),
        ],
        child: MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: const SearchPage(),
        ),
      ));
      await tester.enterText(find.byType(TextField), '测试影片');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byType(MovieCard), findsOneWidget);
      await tester.tap(find.byType(MovieCard));
      await tester.pumpAndSettle();
      if (manual) {
        await Scrollable.ensureVisible(tester.element(find.text('源站')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('源站'));
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(tester.element(find.text('测试 TVBox 站')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('测试 TVBox 站'));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      // Mobile detail is poster-first: tap play to reveal the player
      // (manual source switch already started it).
      if (find.byKey(const ValueKey('mobile-detail-play')).evaluate().isNotEmpty &&
          find.byType(EchoVideoPlayer).evaluate().isEmpty) {
        await Scrollable.ensureVisible(
          tester.element(find.byKey(const ValueKey('mobile-detail-play'))),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mobile-detail-play')));
        await tester.pumpAndSettle();
      }

      final player = tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer));
      expect(quality.measured, containsAll([
        'https://fixture.test/cms.mp4',
        'https://fixture.test/tvbox.mp4?attempt=1',
        'https://fixture.test/tvbox.mp4?attempt=2',
      ]));
      final playingAttempt = manual ? 3 : 1;
      final probeResolutions = manual ? 3 : 2;
      expect(player.url, 'https://fixture.test/tvbox.mp4?attempt=$playingAttempt');
      expect(player.httpHeaders['referer'], 'https://fixture.test/');
      expect(resolutions, probeResolutions);
      player.onRetry!();
      await tester.pumpAndSettle();
      expect(tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).url,
          'https://fixture.test/tvbox.mp4?attempt=${probeResolutions + 1}');
      final retried = tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer));
      retried.onEnded!();
      retried.onEnded!();
      await tester.pumpAndSettle();
      final next = tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer));
      expect(next.title, endsWith('自建第 2 集'));
      expect(next.url, 'https://fixture.test/tvbox.mp4?attempt=${probeResolutions + 2}');
      expect(next.httpHeaders['referer'], 'https://fixture.test/');
      expect(next.hasNextEpisode, isFalse);
      expect(next.onEnded, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('automatic playback waits for probes and picks the fastest measured source', (tester) async {
    final gate = Completer<void>();
    final quality = _FixtureQuality(waitForTvBox: gate.future);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        tvBoxServiceProvider.overrideWith((ref) => _FixtureTvBox(ref, onResolve: () => 1)),
        configServiceProvider.overrideWithValue(_FixtureConfig()),
        cmsServiceProvider.overrideWith(_FixtureCms.new),
        doubanServiceProvider.overrideWith(_FixtureDouban.new),
        videoQualityServiceProvider.overrideWithValue(quality),
      ],
      child: MaterialApp(home: VideoDetailPage(
        subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: ''),
      )),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    // CMS is ready and measured (120 KB/s) but the TVBox probe is
    // still pending: automatic playback must wait for the speed
    // result instead of starting the merely-ready source.
    expect(find.byType(EchoVideoPlayer), findsNothing);
    expect(gate.isCompleted, isFalse);
    gate.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('mobile-detail-play')));
    await tester.pumpAndSettle();
    // TVBox measured faster (900 KB/s), so it wins.
    expect(tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).url,
      contains('/tvbox.mp4'));
    expect(quality.measured.where((url) => url.contains('/tvbox.mp4')), isNotEmpty);
  });

  testWidgets('manual source selection wins while automatic probes are pending', (tester) async {
    final gate = Completer<void>();
    final quality = _FixtureQuality(waitForTvBox: gate.future);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        tvBoxServiceProvider.overrideWith((ref) => _FixtureTvBox(ref, onResolve: () => 1)),
        configServiceProvider.overrideWithValue(_FixtureConfig()),
        cmsServiceProvider.overrideWith(_FixtureCms.new),
        doubanServiceProvider.overrideWith(_FixtureDouban.new),
        videoQualityServiceProvider.overrideWithValue(quality),
      ],
      child: MaterialApp(home: VideoDetailPage(
        subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: ''),
      )),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(quality.measured, containsAll([
      'https://fixture.test/cms.mp4', 'https://fixture.test/tvbox.mp4?attempt=1',
    ]));
    expect(find.byType(EchoVideoPlayer), findsNothing);

    final tab = find.text('源站');
    await Scrollable.ensureVisible(tester.element(tab));
    await tester.pump();
    await tester.tap(tab);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final cms = find.text('测试 CMS');
    await Scrollable.ensureVisible(tester.element(cms));
    await tester.tap(cms);
    await tester.pump(const Duration(milliseconds: 350));
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).url,
      'https://fixture.test/cms.mp4');
  });
}

const _source = TvBoxSource('local', '测试 TVBox 站', 'fixture.py', true);

class _FixtureDouban extends DoubanService {
  _FixtureDouban(super.ref);

  @override
  Future<List<DoubanSubject>> search(String query) async => [];
}

class _FixtureTvBox extends TvBoxService {
  _FixtureTvBox(super.ref, {this.onResolve, this.enabled = true, this.versions = 1});

  final int Function()? onResolve;
  bool enabled;
  final int versions;

  @override
  Future<List<TvBoxSource>> sources() async => enabled ? [_source] : [];

  @override
  Future<TvBoxPlayback> resolve(
    TvBoxSource source,
    String flag,
    String id,
  ) async {
    if (onResolve != null) {
      final attempt = onResolve!();
      return (
        url: Uri.parse('https://fixture.test/tvbox.mp4?attempt=$attempt'),
        headers: {'referer': 'https://fixture.test/'},
      );
    }
    throw const FormatException('离线测试');
  }

  @override
  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) async {
    return switch (operation) {
      'home' => {
        'class': [
          {'type_id': '1', 'type_name': '剧集'},
        ],
      },
      'search' => {
        'list': [
          for (var i = 0; i < versions; i++)
            {'vod_id': i == 0 ? 'show' : 'show-$i', 'vod_name': '测试影片'},
        ],
      },
      'recommend' => {
        'list': [
          {'vod_id': 'show', 'vod_name': '测试影片'},
          {'vod_id': 'other', 'vod_name': '另一部影片'},
        ],
      },
      'detail' => {
        'list': [
          {
            'vod_id': 'detail-${(args.first as List).first}',
            'vod_name': '测试影片',
            'vod_play_from': r'自建线路$$$备用线路',
            'vod_play_url': r'自建第 1 集$a#自建第 2 集$b$$$备用第 1 集$c',
          },
        ],
      },
      _ => {},
    };
  }
}

class _FixtureConfig extends ConfigService {
  @override
  Future<List<SiteConfig>> getSites() async => [
    SiteConfig(key: 'fixture-cms', name: '测试 CMS', api: 'https://fixture.test'),
  ];
}

class _EmptyFixtureConfig extends ConfigService {
  @override
  Future<List<SiteConfig>> getSites() async => [];
}

class _FixtureCms extends CmsService {
  _FixtureCms(super.ref);

  @override
  Future<List<VideoDetail>> search(SiteConfig site, String query, {int page = 1, void Function(int)? queueMorePages, CancelToken? cancelToken}) async => [
    VideoDetail(
      id: 'cms-video', title: '测试影片', year: '2025', poster: '',
      source: site.key, sourceName: site.name,
      playGroups: [PlayGroup(
        name: 'CMS', urls: ['https://fixture.test/cms.mp4', 'https://fixture.test/episode2.mp4'],
        titles: ['第 1 集', '第 2 集'],
      )],
    ),
  ];
}

class _FixtureQuality extends VideoQualityService {
  _FixtureQuality({this.waitForTvBox});

  final Future<void>? waitForTvBox;
  final measured = <String>[];
  final tokens = <CancelToken>[];

  @override
  Future<VideoQualityInfo> detectQuality(String url, {Map<String, String> headers = const {}, bool measureSpeed = true, CancelToken? cancelToken}) async {
    measured.add(url);
    if (cancelToken != null) tokens.add(cancelToken);
    expect(measureSpeed, isTrue);
    final tvbox = Uri.parse(url).path.endsWith('/tvbox.mp4');
    if (tvbox) {
      expect(headers['referer'], 'https://fixture.test/');
      await waitForTvBox;
    }
    return VideoQualityInfo(quality: '未知', loadSpeed: tvbox ? '900 KB/s' : '120 KB/s', pingTime: 100);
  }
}
