import 'dart:async';
import 'dart:convert';

import 'package:echotv/models/live.dart';
import 'package:echotv/pages/live.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/live_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _FakeLiveService extends LiveService {
  _FakeLiveService(super.ref);

  static final fetched = <String>[];

  @override
  Future<List<LiveChannel>> fetchChannels(LiveSource source) async {
    fetched.add(source.key);
    if (source.key == 'good') {
      lastError = null;
      return [
        LiveChannel(name: 'CCTV-1', url: 'https://x/1.m3u8', group: '央视'),
      ];
    }
    lastError = '没有识别出频道';
    return [];
  }
}

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);

  @override
  String getProxyUrl(
    String originalUrl, {
    String? referer,
    Map<String, String> headers = const {},
  }) => originalUrl;
}

class _VideoPlatform extends VideoPlayerPlatform {
  final events = <int, StreamController<VideoEvent>>{};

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
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
}

void main() {
  setUp(() {
    _FakeLiveService.fetched.clear();
    final previous = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _VideoPlatform();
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

  Future<void> showLive(
    WidgetTester tester,
    List<LiveSource> sources,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'live_sources': sources.map((s) => jsonEncode(s.toJson())).toList(),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          androidTvProvider.overrideWith((ref) => true),
          liveServiceProvider.overrideWith(_FakeLiveService.new),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: const LivePage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
  }

  final bad = LiveSource(key: 'bad', name: '坏源', url: 'https://x/bad.txt');
  final good = LiveSource(key: 'good', name: '好源', url: 'https://x/good.txt');
  final bad2 = LiveSource(key: 'bad2', name: '坏源二', url: 'https://x/b2.txt');

  testWidgets('首个直播源无效时自动切换到下一个并提示', (tester) async {
    await showLive(tester, [bad, good]);
    expect(_FakeLiveService.fetched, ['bad', 'good']);
    expect(find.textContaining('已自动切换到「好源」'), findsOneWidget);
    // Player mounted for the good source's first channel.
    expect(find.textContaining('暂无频道'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('全部源无效时空状态可聚焦，菜单键打开换源列表', (tester) async {
    await showLive(tester, [bad, bad2]);
    expect(_FakeLiveService.fetched, ['bad', 'bad2']);
    expect(find.textContaining('所有直播源都没有返回频道'), findsOneWidget);
    expect(find.textContaining('按菜单键或确定键切换直播源'), findsOneWidget);
    // The placeholder holds remote focus (the 1.1.66 trap: nothing
    // focusable in content, sidebar arrow-right swallowed).
    final primary = FocusManager.instance.primaryFocus;
    expect(primary, isNotNull);
    expect(primary, isNot(isA<FocusScopeNode>()));
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('切换直播源'), findsOneWidget);
    expect(find.text('坏源二'), findsWidgets);
    // Picking a source manually loads exactly that source.
    _FakeLiveService.fetched.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_FakeLiveService.fetched, ['bad2']);
    await tester.pump(const Duration(seconds: 5));
  });
}
