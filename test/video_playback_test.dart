import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:echotv/widgets/windows_fullscreen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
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

  Future<void> showPlayer(
    WidgetTester tester,
    String url, {
    bool windows = false,
  }) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
        ],
        child: MaterialApp(
          builder: windows
              ? (context, child) => WindowsFullscreenFrame(child: child!)
              : null,
          home: Scaffold(
            body: EchoVideoPlayer(
              title: '播放回归测试',
              url: url,
              httpHeaders: const {'Referer': 'https://example.test/player'},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('iOS goes directly to the HLS origin when the proxy fails', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const origin = 'https://example.test/master.m3u8?token=example';
    await showPlayer(tester, origin);

    expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    video.events[0]!.addError(
      PlatformException(code: 'VideoError', message: 'Invalid playlist'),
    );
    await tester.pump();
    expect(video.sources.last.uri, origin);
    expect(
      video.sources.last.httpHeaders['referer'],
      'https://example.test/player',
    );

    video.ready(1);
    await tester.pump();
    expect(find.byType(Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'iOS escapes a stalled HLS proxy without waiting for a platform error',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const origin = 'https://example.test/master.m3u8';
      await showPlayer(tester, origin);
      expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
      await tester.pump(const Duration(seconds: 3));
      expect(video.sources.map((item) => item.uri), [
        'http://127.0.0.1:1234/proxy/index.m3u8',
        origin,
      ]);
      video.ready(1);
      await tester.pump();
      expect(find.byType(Chewie), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'switching source discards the pending player and buffering can recover',
    (tester) async {
      const first = 'https://example.test/first.mp4';
      const second = 'https://example.test/second.mp4';
      await showPlayer(tester, first);
      await showPlayer(tester, second);
      expect(video.sources.map((source) => source.uri), [first, second]);

      video.ready(1);
      await tester.pump();
      video.events[1]!.add(
        VideoEvent(eventType: VideoEventType.bufferingStart),
      );
      await tester.pump(const Duration(seconds: 16));
      expect(find.byType(Chewie), findsOneWidget);
      video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        tester
            .widget<Chewie>(find.byType(Chewie))
            .controller
            .videoPlayerController
            .dataSource,
        second,
      );
    },
  );

  testWidgets(
    'Windows player exits to its previous application fullscreen state',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var fullScreen = false;
      final transitions = <bool>[];
      final captionActions = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (call) async {
          if (call.method == 'isFullScreen') return fullScreen;
          if (call.method == 'setFullScreen') {
            fullScreen = call.arguments['isFullScreen'] as bool;
            transitions.add(fullScreen);
          }
          if (call.method == 'minimize' || call.method == 'close') {
            captionActions.add(call.method);
          }
          return null;
        },
      );
      await showPlayer(
        tester,
        'https://example.test/episode.mp4',
        windows: true,
      );
      video.ready(0);
      await tester.pump();
      final chewie = tester.widget<Chewie>(find.byType(Chewie)).controller;

      Future<void> visitFullscreen() async {
        chewie.enterFullScreen();
        await tester.pumpAndSettle();
        expect(find.byType(WindowsFullscreenVideo), findsOneWidget);
        expect(find.byIcon(LucideIcons.minus), findsNothing);
        expect(find.byIcon(LucideIcons.square), findsNothing);
        expect(fullScreen, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(WindowsFullscreenVideo), findsNothing);
        expect(find.byType(Chewie), findsOneWidget);
      }

      await visitFullscreen();
      expect(transitions, [true, false]);
      await tester.tap(find.byIcon(LucideIcons.square));
      await tester.pumpAndSettle();
      await visitFullscreen();
      expect(transitions, [true, false, true]);
      await tester.tap(find.byIcon(LucideIcons.copy));
      await tester.pumpAndSettle();
      expect(transitions, [true, false, true, false]);
      await tester.tap(find.byIcon(LucideIcons.minus));
      await tester.tap(find.byIcon(LucideIcons.x));
      expect(captionActions, ['minimize', 'close']);
      await tester.tap(find.byIcon(LucideIcons.square));
      await tester.pumpAndSettle();
      expect(fullScreen, isTrue);
      await tester.tap(find.byIcon(LucideIcons.minus));
      await tester.pumpAndSettle();
      expect(fullScreen, isFalse);
      expect(captionActions.last, 'minimize');
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );
}

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);

  @override
  String getProxyUrl(String originalUrl, {String? referer}) =>
      'http://127.0.0.1:1234/proxy/index.m3u8';
}

class _VideoPlatform extends VideoPlayerPlatform {
  final sources = <DataSource>[];
  final events = <int, StreamController<VideoEvent>>{};

  void ready(int id) => events[id]!.add(
    VideoEvent(
      eventType: VideoEventType.initialized,
      size: const Size(640, 360),
      duration: const Duration(minutes: 1),
    ),
  );

  @override
  Future<void> init() async {}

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
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
}
