import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

/// The strong TV focus ring (3.5px blue border) around the element
/// containing [finder], or null when it is not focus-highlighted.
Border? _focusRing(WidgetTester tester, Finder finder) {
  final center = tester.getCenter(finder.first);
  for (final element in find.byType(DecoratedBox).evaluate()) {
    final box = element.renderObject as RenderBox;
    if (!box.hasSize ||
        !box
            .localToGlobal(Offset.zero)
            .translate(box.size.width, box.size.height)
            .let(
              (corner) => Rect.fromPoints(
                box.localToGlobal(Offset.zero),
                corner,
              ).contains(center),
            )) {
      continue;
    }
    final decoration = (element.widget as DecoratedBox).decoration;
    if (decoration is BoxDecoration && decoration.border != null) {
      final border = decoration.border! as Border;
      if (border.top.width == 3.5 &&
          border.top.color == RemoteAction.focusBorderColor) {
        return border;
      }
    }
  }
  return null;
}

extension<T> on T {
  R let<R>(R Function(T) transform) => transform(this);
}

void main() {
  late _VideoPlatform video;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'DTV',
      packageName: 'com.hoowhoami.echotv',
      version: '1.1.20',
      buildNumber: '50',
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

  testWidgets('TV RemoteAction focus ring is thick blue with scale', (
    tester,
  ) async {
    tvViewport(tester);
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: Center(
              child: RemoteAction(
                focusNode: node,
                autofocus: true,
                onActivate: () {},
                child: const SizedBox(
                  width: 160,
                  height: 56,
                  child: Center(child: Text('源站卡片')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // A D-pad press switches focus highlight mode on, like the remote.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(node.hasPrimaryFocus, isTrue);
    expect(_focusRing(tester, find.text('源站卡片')), isNotNull);
    final scale = tester.widget<AnimatedScale>(find.byType(AnimatedScale));
    expect(scale.scale, greaterThan(1));
  });

  testWidgets('detail player frame and source list focus stay visible', (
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
    final sources = [for (var i = 1; i <= 8; i++) source('源站$i')];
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

    // Batch A: the explicit big play button owns entry focus, not
    // the preview player (which no longer claims it on detail).
    expect(
      find.byKey(const ValueKey('tv-detail-play-button')),
      findsOneWidget,
    );
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tv-detail-play',
    );

    // Into the source tab, then walk down the whole list: every
    // focused card carries the strong ring and stays on screen.
    final tabElements = find.text('源站').evaluate().toList()
      ..sort((a, b) {
        final ra = a.renderObject as RenderBox;
        final rb = b.renderObject as RenderBox;
        return ra
            .localToGlobal(Offset.zero)
            .dx
            .compareTo(rb.localToGlobal(Offset.zero).dx);
      });
    Focus.of(tabElements.last).requestFocus();
    await tester.pump();
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.arrowDown);
    for (var i = 1; i <= 8; i++) {
      final finder = find.text('源站$i');
      expect(finder, findsWidgets, reason: '源站$i should be built');
      expect(
        _focusRing(tester, finder),
        isNotNull,
        reason: '源站$i focused card must show the TV ring',
      );
      final rect = tester.getRect(finder.first);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(720));
      if (i < 8) await _press(tester, LogicalKeyboardKey.arrowDown);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('episode sheet switches playback source at the top', (
    tester,
  ) async {
    tvViewport(tester);
    int? chosenEpisode;
    int? chosenSource;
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
              title: '换源测试',
              url: 'https://fixture.test/movie.mp4',
              episodeTitles: const ['第一集', '第二集', '第三集'],
              episodeIndex: 0,
              onEpisodeSelected: (index) => chosenEpisode = index,
              sourceOptions: const [
                PlaybackSourceOption(label: '源站甲', selected: true),
                PlaybackSourceOption(label: '源站乙'),
                PlaybackSourceOption(label: '源站丙'),
              ],
              onSourceSelected: (index) => chosenSource = index,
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

    // Open the episode sheet from the control bar.
    await tester.tap(find.text('选集').last);
    await tester.pumpAndSettle();
    expect(find.text('播放源'), findsOneWidget);
    expect(find.text('源站甲'), findsOneWidget);
    expect(find.text('源站乙'), findsOneWidget);

    // D-pad up from the current episode reaches the source row,
    // right + confirm switches source without leaving the player.
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focusRing(tester, find.text('源站甲')), isNotNull);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_focusRing(tester, find.text('源站乙')), isNotNull);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(chosenSource, 1);
    expect(chosenEpisode, isNull);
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
