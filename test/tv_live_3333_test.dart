import 'dart:async';
import 'dart:convert';

import 'package:echotv/models/live.dart';
import 'package:echotv/pages/live.dart';
import 'package:echotv/pages/subscription_manage.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/live_service.dart';
import 'package:echotv/widgets/video_player.dart';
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
    rootBundle.clear();
    final previous = VideoPlayerPlatform.instance;
    video = _VideoPlatform();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('dtv/iduanju_device');
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
  });

  Widget app(Widget home) => ProviderScope(
    overrides: [
      adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
      androidTvProvider.overrideWith((ref) => true),
    ],
    child: MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: home,
    ),
  );

  void tvSize(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> settle(WidgetTester tester) async {
    // Asset loading is real async IO; give it real time too.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets(
    'Jason steps: subscription name 1 link 3333, back home, enter live shows channels',
    (tester) async {
      tvSize(tester);
      // He already had other live sources set up and selected.
      final old = LiveSource(
        key: 'old',
        name: '旧源',
        url: 'https://invalid.example/old.m3u',
      );
      SharedPreferences.setMockInitialValues({
        'live_sources': [jsonEncode(old.toJson())],
        'live_selected_source_key': 'old',
      });

      await tester.pumpWidget(app(const SubscriptionManagePage()));
      await settle(tester);
      await tester.tap(find.byIcon(LucideIcons.plusCircle));
      await settle(tester);
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.first, '1');
      await tester.enterText(fields.last, '3333');
      await tester.tap(find.text('添加'));
      await settle(tester);

      // Back home, enter 直播.
      await tester.pumpWidget(app(const LivePage()));
      await settle(tester);

      // Channel list is non-empty and the first channel entered the
      // playback flow: confirm opens the list with real channels.
      expect(find.textContaining('暂无频道'), findsNothing);
      expect(find.textContaining('还没有直播源'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(tester);
      expect(find.text('全部频道'), findsOneWidget);
      expect(find.textContaining('CCTV'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('loading channel: up/down/confirm/menu/back all stay usable', (
    tester,
  ) async {
    tvSize(tester);
    final builtin = LiveSource(
      key: 'b',
      name: '1',
      url: builtinLiveUrl,
      epg: builtinLiveEpg,
    );
    SharedPreferences.setMockInitialValues({
      'live_sources': [jsonEncode(builtin.toJson())],
      'live_selected_source_key': 'b',
    });
    await tester.pumpWidget(app(const LivePage()));
    // Wait until channels are in (source loading done) while the
    // first stream itself never becomes ready.
    for (var i = 0; i < 20; i++) {
      await settle(tester);
      if (find.textContaining('正在加载直播频道').evaluate().isEmpty) break;
    }
    expect(find.textContaining('正在加载直播频道'), findsNothing);
    // First stream still loading (never ready): zap down twice,
    // then confirm must open the channel list.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.text('全部频道'), findsOneWidget);
    // Back closes list; menu opens settings while still loading.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(tester);
    expect(find.text('直播设置'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    // Back asks before leaving.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.text('退出直播？'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('live stream error after start reconnects (Huya)', (
    tester,
  ) async {
    tvSize(tester);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      app(
        const Scaffold(
          body: EchoVideoPlayer(
            url: 'https://tx.hls.huya.com/live/123.m3u8',
            title: '虎牙',
            isLive: true,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(video.sources, hasLength(1));
    // Anti-leech referer filled for Huya hosts.
    expect(_TestAdBlockService.lastHeaders['referer'], 'https://www.huya.com/');
    video.ready(0);
    await tester.pump(const Duration(seconds: 2));
    // Plays a few seconds, then the stream dies: must reopen
    // automatically instead of sitting on the error picture.
    video.fail(0);
    // Resilient controller confirms the stall (~3.2s), then the
    // live reconnect backoff (1s) reopens the stream.
    await tester.pump(const Duration(seconds: 6));
    expect(video.sources.length, greaterThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('zap direction inverted: up key goes to next channel', (
    tester,
  ) async {
    tvSize(tester);
    final builtin = LiveSource(
      key: 'b',
      name: '1',
      url: builtinLiveUrl,
      epg: builtinLiveEpg,
    );
    SharedPreferences.setMockInitialValues({
      'live_sources': [jsonEncode(builtin.toJson())],
      'live_selected_source_key': 'b',
      'live_zap_inverted': true,
    });
    await tester.pumpWidget(app(const LivePage()));
    for (var i = 0; i < 20; i++) {
      await settle(tester);
      if (find.textContaining('正在加载直播频道').evaluate().isEmpty) break;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump(const Duration(milliseconds: 400));
    // Inverted: up = next channel (0002), hint shows it.
    expect(find.textContaining('0002'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);

  static Map<String, String> lastHeaders = const {};

  @override
  String getProxyUrl(
    String originalUrl, {
    String? referer,
    Map<String, String> headers = const {},
  }) {
    lastHeaders = headers;
    return 'http://127.0.0.1:1234/proxy/index.m3u8';
  }
}

class _VideoPlatform extends VideoPlayerPlatform {
  final sources = <DataSource>[];
  final events = <int, StreamController<VideoEvent>>{};

  void ready(int id) {
    events[id]!.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: const Size(640, 360),
        duration: const Duration(minutes: 10),
      ),
    );
  }

  void fail(int id) {
    events[id]!.addError(
      PlatformException(code: 'VideoError', message: 'segment 403'),
    );
  }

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
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async =>
      const Duration(seconds: 5);

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
}
