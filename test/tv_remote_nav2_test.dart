import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/home.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/providers/history_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// True when primary focus sits on the element containing the finder
/// (its rect contains the finder's centre and is element-sized, not
/// the whole player/page root).
bool _focused(WidgetTester tester, Finder finder) {
  final primary = FocusManager.instance.primaryFocus;
  if (primary == null) return false;
  final rect = primary.rect;
  return rect.width <= 420 &&
      rect.height <= 260 &&
      rect.contains(tester.getCenter(finder.first));
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}


void _focusPanelTab(WidgetTester tester, String label) {
  final elements = find.text(label).evaluate().toList()
    ..sort((a, b) {
      final ra = a.renderObject as RenderBox;
      final rb = b.renderObject as RenderBox;
      return ra.localToGlobal(Offset.zero).dx
          .compareTo(rb.localToGlobal(Offset.zero).dx);
    });
  Focus.of(elements.last).requestFocus();
}

void main() {
  late _VideoPlatform video;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'DTV',
      packageName: 'com.hoowhoami.echotv',
      version: '1.1.17',
      buildNumber: '47',
      buildSignature: '',
    );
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

  void tvViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('home right lands on first history card, not clear', (
    tester,
  ) async {
    tvViewport(tester);
    PlayRecord record(String title) => PlayRecord(
      title: title,
      sourceName: '源站甲',
      cover: '',
      year: '2025',
      index: 0,
      totalEpisodes: 10,
      playTime: 60,
      totalTime: 600,
      saveTime: 1,
      searchTitle: title,
    );
    DoubanSubject movie(String title) =>
        DoubanSubject(id: title, title: title, rate: '8.0', cover: '');
    final router = GoRouter(
      routes: [
        ShellRoute(
          builder: (_, state, child) =>
              MainLayout(currentPath: state.matchedLocation, child: child),
          routes: [
            GoRoute(path: '/', builder: (_, _) => const HomePage()),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          androidTvProvider.overrideWith((ref) => true),
          historyProvider.overrideWith(
            () => _History([record('记录一'), record('记录二')]),
          ),
          hotMoviesProvider.overrideWith(
            (ref) => [movie('热门一'), movie('热门二')],
          ),
          hotTvShowsProvider.overrideWith((ref) => []),
          hotVarietyShowsProvider.overrideWith((ref) => []),
        ],
        child: MaterialApp.router(
          theme: ThemeData(platform: TargetPlatform.android),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_focused(tester, find.text('首页')), isTrue);

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('记录一')), isTrue);
    expect(_focused(tester, find.text('清空')), isFalse);

    // Right reaches the next card, not the delete button inside this one.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('记录二')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_focused(tester, find.text('记录一')), isTrue);

    // Down crosses to the hot row; up returns; up again reaches 清空.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('热门二')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.text('记录一')), isTrue);
    // Up reaches the card's delete button, up again reaches 清空.
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.byIcon(Icons.close).first), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.text('清空')), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('detail tabs enter episode grid and source list freely', (
    tester,
  ) async {
    tvViewport(tester);
    VideoDetail source(String name) => VideoDetail(
      id: name,
      title: '测试影片',
      poster: '',
      source: name,
      sourceName: name,
      playGroups: [
        PlayGroup(
          name: '线路1',
          titles: [for (var i = 1; i <= 12; i++) '第$i集'],
          urls: [
            for (var i = 1; i <= 12; i++) 'https://fixture.test/$name-$i.mp4',
          ],
        ),
      ],
    );
    final sources = [source('源站甲'), source('源站乙'), source('源站丙')];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          androidTvProvider.overrideWith((ref) => true),
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
        ],
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.android,
            splashFactory: NoSplash.splashFactory,
          ),
          home: VideoDetailPage(
            subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: ''),
            searchResults: sources,
            preferredSource: sources.first,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    video.ready(0);
    await tester.pumpAndSettle();
    expect(find.text('第1集'), findsOneWidget);

    // Tab down enters the episode grid instead of 收起选集 below.
    _focusPanelTab(tester, '选集');
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('第1集')), isTrue);
    expect(_focused(tester, find.text('收起选集')), isFalse);

    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('第2集')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('收起选集')), isFalse);
    final row2 = FocusManager.instance.primaryFocus!;
    expect(row2.rect.top, greaterThan(tester.getTopLeft(find.text('第2集')).dy));

    // Back to the tab, switch to 源站 with right, down into the list.
    _focusPanelTab(tester, '选集');
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('源站')), isTrue);
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('源站甲')), isTrue);
    expect(_focused(tester, find.text('收起选集')), isFalse);

    // Every source is reachable and selectable.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('源站乙')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('源站丙')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.text('源站乙')), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).url,
      contains('源站乙'),
    );

    // Up from the first source returns to the tab. (Switching source
    // auto-jumps to the episode tab, so re-activate the source tab.)
    _focusPanelTab(tester, '源站');
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.text('源站')), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('fullscreen bar, settings, episode sheet and confirm pause', (
    tester,
  ) async {
    tvViewport(tester);
    int? chosen;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          androidTvProvider.overrideWith((ref) => true),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: EchoVideoPlayer(
              title: '遥控测试',
              url: 'https://fixture.test/movie.mp4',
              episodeTitles: const ['第一集', '第二集', '第三集'],
              episodeIndex: 0,
              onEpisodeSelected: (index) => chosen = index,
              onNextEpisode: () {},
              hasNextEpisode: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    video.ready(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final controller = tester
        .widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider))
        .controller;
    controller.enterFullScreen();
    await tester.pumpAndSettle();
    expect(controller.isFullScreen, isTrue);

    // Confirm on the player root pauses, confirm again resumes.
    final pauses = video.pauseCalls;
    await _press(tester, LogicalKeyboardKey.select);
    expect(video.pauseCalls, pauses + 1);
    final plays = video.playCalls;
    await _press(tester, LogicalKeyboardKey.select);
    expect(video.playCalls, plays + 1);

    // Down enters the bottom bar on the play button; right walks it.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.byIcon(LucideIcons.pause)), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowRight); // next episode
    await _press(tester, LogicalKeyboardKey.arrowRight); // volume
    expect(_focused(tester, find.byIcon(LucideIcons.volume2)), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowRight); // settings
    expect(_focused(tester, find.byIcon(LucideIcons.settings)), isTrue);

    // Confirm opens settings on its first item; down/up move freely.
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('播放设置'), findsOneWidget);
    expect(_focused(tester, find.text('画面比例')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('播放信息')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused(tester, find.text('画面比例')), isTrue);
    for (var i = 0; i < 3; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(_focused(tester, find.text('播放倍速')), isTrue);

    // Speed submenu opens on its first entry and is selectable.
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(_focused(tester, find.text('0.5x')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused(tester, find.text('0.75x')), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsOneWidget);

    // Back closes settings and returns focus to the settings button.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('播放设置'), findsNothing);
    expect(controller.isFullScreen, isTrue);
    expect(_focused(tester, find.byIcon(LucideIcons.settings)), isTrue);

    // Right to 选集, confirm opens the sheet, arrows pick an episode.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('选集')), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(_focused(tester, find.text('第一集')), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focused(tester, find.text('第二集')), isTrue);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(chosen, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _History extends HistoryNotifier {
  _History(this.records);
  final List<PlayRecord> records;
  @override
  AsyncValue<List<PlayRecord>> build() => AsyncData(records);
}

class _FixtureQuality extends VideoQualityService {
  @override
  Future<VideoQualityInfo> detectQuality(
    String url, {
    Map<String, String> headers = const {},
    bool measureSpeed = true,
    CancelToken? cancelToken,
  }) async => VideoQualityInfo(quality: '未知', loadSpeed: '100 KB/s', pingTime: 50);
}

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);

  @override
  String getProxyUrl(String originalUrl, {String? referer, Map<String, String> headers = const {}}) =>
      'http://127.0.0.1:1234/proxy/index.m3u8';
}

class _VideoPlatform extends VideoPlayerPlatform {
  final events = <int, StreamController<VideoEvent>>{};
  int pauseCalls = 0;
  int playCalls = 0;
  Duration position = Duration.zero;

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
  Future<void> play(int playerId) async => playCalls++;
  @override
  Future<void> pause(int playerId) async => pauseCalls++;
  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      this.position = position;
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async => position;
}
