import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:echotv/pages/play.dart';
import 'package:echotv/services/tvbox_service.dart' show TvBoxPlayback;
import 'package:echotv/widgets/video_player.dart';
import 'package:echotv/widgets/windows_fullscreen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  late _VideoPlatform video;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final previous = VideoPlayerPlatform.instance;
    video = _VideoPlatform();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
  });

for (final auto in [true, false]) {
    testWidgets('PlayPage autoFullscreen=$auto ${auto ? 'enters real Windows fullscreen by itself' : 'stays embedded by default'}', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      var windowFullscreen = false;
      messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
        if (call.method == 'isFullScreen') return windowFullscreen;
        if (call.method == 'setFullScreen') {
          windowFullscreen = call.arguments['isFullScreen'] as bool;
        }
        return null;
      });
      await tester.pumpWidget(ProviderScope(child: MaterialApp(
        home: PlayPage(title: '网页源全屏', videoUrl: 'https://fixture.test/0.mp4',
          isLive: false, autoFullscreen: auto, initialPosition: 42),
      )));
      await tester.pump();
      video.ready(0);
      // The 300ms retry timer drives enterFullscreen once ready;
      // pumpAndSettle alone would stop before its next tick.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      await tester.pumpAndSettle();
      // Window fullscreen applies through an async pending chain.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      final chewie = tester
          .widgetList<ChewieControllerProvider>(find.byType(ChewieControllerProvider, skipOffstage: false))
          .first
          .controller;
      expect(chewie.isFullScreen, auto);
      if (auto) {
        expect(video.seeks, contains(const Duration(seconds: 42)),
            reason: 'fm.play position resumes where the web player left off');
      }
      expect(find.byType(WindowsFullscreenVideo, skipOffstage: false),
          auto ? findsOneWidget : findsNothing);
      expect(windowFullscreen, auto,
          reason: 'Windows window fullscreen (taskbar hidden) only when autoFullscreen');
      if (auto) {
        chewie.exitFullScreen();
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
        expect(windowFullscreen, isFalse);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows]) {
    testWidgets('fullscreen next, automatic advance and failed resolution keep one route on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      var windowFullscreen = false;
      final windowChanges = <bool>[];
      messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
        if (call.method == 'isFullScreen') return windowFullscreen;
        if (call.method == 'setFullScreen') {
          windowFullscreen = call.arguments['isFullScreen'] as bool;
          windowChanges.add(windowFullscreen);
        }
        return null;
      });
      final log = _PlaybackNavigationLog();
      final requests = <int>[];
      Completer<TvBoxPlayback>? pending;
      await tester.pumpWidget(ProviderScope(child: MaterialApp(
        navigatorObservers: [log],
        home: PlayPage(title: '全屏连播', videoUrl: 'https://fixture.test/0.mp4',
          isLive: false, enhancedGestures: true,
          enhancedPreferences: await SharedPreferences.getInstance(),
          episodeTitles: const ['第一集', '第二集', '第三集', '第四集'],
          resolveEpisode: (index) {
            requests.add(index);
            pending = Completer<TvBoxPlayback>();
            return pending!.future;
          },
        ),
      )));
      await tester.pump();
      video.ready(0);
      await tester.pumpAndSettle();
      final before = tester.widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider)).controller;
      before.enterFullScreen();
      await tester.pumpAndSettle();
      final route = log.routes.last;
      final eventCount = log.events.length;
      final windowEventCount = windowChanges.length;

      void expectSameFullscreen() {
        expect(log.routes.last, same(route));
        expect(log.events, hasLength(eventCount));
        expect(windowChanges, hasLength(windowEventCount));
      }

      tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer, skipOffstage: false)).onNextEpisode!();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expectSameFullscreen();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      pending!.complete((url: Uri.parse('https://fixture.test/1.mp4'), headers: const <String, String>{}));
      await tester.pump();
      await tester.pump();
      expectSameFullscreen();
      video.ready(1);
      await tester.pumpAndSettle();
      expectSameFullscreen();
      expect(tester.widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider)).controller.isFullScreen, isTrue);

      video.complete(1);
      await tester.pump();
      await tester.pump();
      expectSameFullscreen();
      pending!.completeError(const FormatException('测试解析失败'));
      await tester.pump();
      await tester.pump();
      expectSameFullscreen();
      expect(find.text('测试解析失败'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(requests, [1, 2, 2]);
      pending!.complete((url: Uri.parse('https://fixture.test/2.mp4'), headers: const <String, String>{}));
      await tester.pump();
      await tester.pump();
      video.ready(2);
      await tester.pumpAndSettle();
      expectSameFullscreen();
      expect(video.sources, hasLength(3));
      expect(tester.takeException(), isNull);
      tester.widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider)).controller.exitFullScreen();
      await tester.pumpAndSettle();
      expect(log.routes, hasLength(1));
      tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).onNextEpisode!();
      await tester.pump();
      pending!.complete((url: Uri.parse('https://fixture.test/3.mp4'), headers: const <String, String>{}));
      await tester.pump();
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect({for (final entry in video.events.entries) entry.key: entry.value.isClosed},
        {0: true, 1: true, 2: true, 3: true});
      debugDefaultTargetPlatformOverride = null;
    });
  }

}

class _PlaybackNavigationLog extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  final events = <String>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.add(route);
    events.add('push');
  }
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.remove(route);
    events.add('pop');
  }
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    routes.remove(route);
    events.add('remove');
  }
}

class _VideoPlatform extends VideoPlayerPlatform {
  final sources = <DataSource>[];
  final seeks = <Duration>[];
  final played = <int>{};
  final seeksWhilePlaying = <Duration>[];
  final events = <int, StreamController<VideoEvent>>{};
  bool failSeek = false;
  Duration position = Duration.zero;

  void ready(int id, {Size size = const Size(640, 360)}) => events[id]!.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      size: size,
      duration: const Duration(minutes: 1),
    ),
  );

  void complete(int id) => events[id]!.add(
    VideoEvent(eventType: VideoEventType.completed),
  );

  @override
  Future<void> init() async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    final id = sources.length;
    sources.add(options.dataSource);
    events[id] = StreamController<VideoEvent>.broadcast(sync: true);
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {
    await events[playerId]!.close();
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> play(int playerId) async {
    played.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {
    if (failSeek) throw PlatformException(code: 'SeekUnavailable');
    seeks.add(position);
    if (played.contains(playerId)) seeksWhilePlaying.add(position);
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => position;
}
