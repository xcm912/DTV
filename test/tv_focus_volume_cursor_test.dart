import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:echotv/core/theme.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/tv_volume_service.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:echotv/widgets/video_controls.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  group('TV focus is outline-only, transparent inside', () {
    test('theme focus/hover fill is transparent only on TV', () {
      for (final theme in [
        ZenTheme.lightTheme(tvFocus: true),
        ZenTheme.darkTheme(tvFocus: true),
      ]) {
        expect(theme.focusColor, Colors.transparent);
        expect(theme.hoverColor, Colors.transparent);
      }
      // Windows/iOS/phone keep the default (non-transparent) fill.
      expect(ZenTheme.lightTheme().focusColor, isNot(Colors.transparent));
      expect(ZenTheme.darkTheme().focusColor, isNot(Colors.transparent));
    });

    test('TV button focus is a blue border, resting outline preserved', () {
      final theme = ZenTheme.lightTheme(tvFocus: true);
      final textSide = theme.textButtonTheme.style!.side!;
      expect(
        textSide.resolve({WidgetState.focused}),
        const BorderSide(color: ZenTheme.accentBlue, width: 2.5),
      );
      expect(
        textSide.resolve({})!.color,
        Colors.transparent,
      );
      final outlinedSide = theme.outlinedButtonTheme.style!.side!;
      expect(outlinedSide.resolve({})!.color, const Color(0xFFD1D1D6));
      // Non-TV themes carry no button focus override at all.
      expect(ZenTheme.lightTheme().textButtonTheme.style, isNull);
    });

    Future<BoxDecoration> focusedDecoration(
      WidgetTester tester, {
      required bool tv,
      required TargetPlatform platform,
      required Widget child,
    }) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final previous = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = previous);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [androidTvProvider.overrideWith((ref) => tv)],
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: Scaffold(body: child),
          ),
        ),
      );
      await tester.pump();
      return tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .map((box) => box.decoration as BoxDecoration)
          .firstWhere((decoration) => decoration.border != null);
    }

    testWidgets('RemoteAction on TV: blue ring, no fill, no glow shadow', (
      tester,
    ) async {
      final decoration = await focusedDecoration(
        tester,
        tv: true,
        platform: TargetPlatform.android,
        child: RemoteAction(
          autofocus: true,
          onActivate: () {},
          child: Container(width: 160, height: 90, color: Colors.red),
        ),
      );
      final border = decoration.border as Border;
      expect(border.top.color, RemoteAction.focusBorderColor);
      expect(border.top.width, 3.5);
      // The whole-card blue tint came from a glow shadow showing
      // through a transparent decoration; both must stay absent.
      expect(decoration.color, isNull);
      expect(decoration.boxShadow, isNull);
    });

    testWidgets('TvFocusBorder wraps a ListTile row on TV only', (
      tester,
    ) async {
      Widget row() => TvFocusBorder(
        borderRadius: 0,
        child: ListTile(
          autofocus: true,
          title: const Text('设置项'),
          onTap: () {},
        ),
      );
      final tvDecoration = await focusedDecoration(
        tester,
        tv: true,
        platform: TargetPlatform.android,
        child: row(),
      );
      expect(
        (tvDecoration.border as Border).top.color,
        RemoteAction.focusBorderColor,
      );
      expect(tvDecoration.color, isNull);
      expect(tvDecoration.boxShadow, isNull);
    });
  });

  group('TV system volume', () {
    test('remote volume keys map to actions, others ignored', () {
      expect(
        tvVolumeActionForKey(LogicalKeyboardKey.audioVolumeUp),
        TvVolumeAction.up,
      );
      expect(
        tvVolumeActionForKey(LogicalKeyboardKey.audioVolumeDown),
        TvVolumeAction.down,
      );
      expect(
        tvVolumeActionForKey(LogicalKeyboardKey.audioVolumeMute),
        TvVolumeAction.toggleMute,
      );
      expect(tvVolumeActionForKey(LogicalKeyboardKey.arrowUp), isNull);
      expect(tvVolumeActionForKey(LogicalKeyboardKey.select), isNull);
    });

    test('state parsing clamps and mute zeroes the effective volume', () {
      final state = TvVolumeState.fromChannel({'volume': 1.4, 'muted': true})!;
      expect(state.volume, 1.0);
      expect(state.effectiveVolume, 0);
      expect(TvVolumeState.fromChannel(null), isNull);
      expect(TvVolumeState.fromChannel({'muted': false}), isNull);
    });

    test('service sends direction and clamped fraction to native', () async {
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('dtv/android_tv');
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return {'volume': 0.5, 'muted': false};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = TvVolumeService();
      expect((await service.adjust(TvVolumeAction.up))!.volume, 0.5);
      expect(calls.last.method, 'adjustVolume');
      expect(calls.last.arguments, {'direction': 1});
      await service.adjust(TvVolumeAction.toggleMute);
      expect(calls.last.arguments, {'direction': 0});
      await service.setVolume(2);
      expect(calls.last.method, 'setVolume');
      expect(calls.last.arguments, {'volume': 1.0});
    });
  });

  group('Windows cursor auto-hide policy', () {
    test('only Windows, only while playing, never with menu open', () {
      bool policy({
        TargetPlatform platform = TargetPlatform.windows,
        bool playing = true,
        bool settings = false,
      }) => shouldAutoHideCursor(
        platform: platform,
        isPlaying: playing,
        settingsOpen: settings,
      );
      expect(policy(), isTrue);
      expect(policy(playing: false), isFalse);
      expect(policy(settings: true), isFalse);
      expect(policy(platform: TargetPlatform.macOS), isFalse);
      expect(policy(platform: TargetPlatform.linux), isFalse);
      expect(policy(platform: TargetPlatform.iOS), isFalse);
      expect(policy(platform: TargetPlatform.android), isFalse);
      expect(cursorAutoHideDelay, const Duration(seconds: 3));
    });
  });

  group('player integration', () {
    late _VideoPlatform video;
    final volumeCalls = <MethodCall>[];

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
      volumeCalls.clear();
      const channel = MethodChannel('dtv/android_tv');
      messenger.setMockMethodCallHandler(channel, (call) async {
        volumeCalls.add(call);
        return switch (call.method) {
          'isTv' => true,
          'adjustVolume' => {'volume': 0.5, 'muted': false},
          _ => {'volume': 0.4, 'muted': false},
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const deviceChannel = MethodChannel('dtv/iduanju_device');
      messenger.setMockMethodCallHandler(deviceChannel, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(deviceChannel, null),
      );
    });

    Future<ChewieController> showPlayer(
      WidgetTester tester, {
      required bool tv,
      required TargetPlatform platform,
    }) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
            androidTvProvider.overrideWith((ref) => tv),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: Scaffold(
              body: EchoVideoPlayer(
                title: '测试',
                url: 'https://fixture.test/movie.mp4',
                episodeTitles: const ['第1集', '第2集'],
                onEpisodeSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      video.ready(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      return tester
          .widget<ChewieControllerProvider>(
            find.byType(ChewieControllerProvider),
          )
          .controller;
    }

    testWidgets('TV volume key adjusts system volume, player stays full', (
      tester,
    ) async {
      final controller = await showPlayer(
        tester,
        tv: true,
        platform: TargetPlatform.android,
      );
      controller.enterFullScreen();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final adjust = volumeCalls.where((c) => c.method == 'adjustVolume');
      expect(adjust, hasLength(1));
      expect(adjust.single.arguments, {'direction': 1});
      expect(find.text('音量: 50%'), findsOneWidget);
      // Player gain pinned to 1.0 on TV: system volume is the only one.
      expect(video.volumes, isNotEmpty);
      expect(video.volumes.every((v) => v == 1.0), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeMute);
      await tester.pump();
      expect(
        volumeCalls.where((c) => c.method == 'adjustVolume').last.arguments,
        {'direction': 0},
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Windows cursor hides while playing, mouse move shows it', (
      tester,
    ) async {
      await showPlayer(tester, tv: false, platform: TargetPlatform.windows);
      bool cursorHidden() => tester
          .widgetList<MouseRegion>(find.byType(MouseRegion))
          .any((region) => region.cursor == SystemMouseCursors.none);
      expect(cursorHidden(), isFalse);

      final mouse = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: const Offset(640, 360));
      await mouse.moveTo(const Offset(650, 360));
      await tester.pump();
      expect(cursorHidden(), isFalse);

      // Still for the auto-hide delay while playing: cursor hides.
      await tester.pump(cursorAutoHideDelay + const Duration(milliseconds: 100));
      expect(cursorHidden(), isTrue);

      // Moving the mouse brings it (and the control bar) back.
      await mouse.moveTo(const Offset(660, 360));
      await tester.pump();
      expect(cursorHidden(), isFalse);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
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
  final sources = <DataSource>[];
  final volumes = <double>[];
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
  Future<void> setVolume(int playerId, double volume) async {
    volumes.add(volume);
  }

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
