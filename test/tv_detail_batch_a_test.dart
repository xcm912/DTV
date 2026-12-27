import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/video_quality_service.dart';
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

bool _playFocused() =>
    FocusManager.instance.primaryFocus?.debugLabel == 'tv-detail-play';

bool _inFullscreen() =>
    find.byKey(const ValueKey('tv-detail-play-button')).evaluate().isEmpty;

void main() {
  late _VideoPlatform video;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'DTV',
      packageName: 'com.hoowhoami.echotv',
      version: '1.1.24',
      buildNumber: '54',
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

  Future<void> pumpDetail(
    WidgetTester tester, {
    bool tv = true,
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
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
    final sources = [for (var i = 1; i <= 4; i++) source('源站$i')];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          androidTvProvider.overrideWith((ref) => tv),
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
        ],
        child: MaterialApp(
          theme: ThemeData(
            platform: platform,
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
    if (video.events.isNotEmpty) video.ready(0);
    await tester.pumpAndSettle();
  }

  testWidgets('TV entry: big play button is first focus, 1 confirm '
      'fullscreen, exit returns focus to button', (tester) async {
    await pumpDetail(tester);
    expect(find.byKey(const ValueKey('tv-detail-play-button')), findsOneWidget);
    expect(find.text('播放 第1集'), findsOneWidget);
    expect(_playFocused(), isTrue, reason: '首焦应落大播放按钮');

    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(_inFullscreen(), isTrue, reason: '1 键确认应进全屏');

    // Android TV back is a system pop, not an escape key event.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_inFullscreen(), isFalse, reason: '返回应退全屏回详情');
    expect(_playFocused(), isTrue, reason: '退全屏焦点回大按钮');

    // Menu key is the second fullscreen entry.
    await _press(tester, LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(_inFullscreen(), isTrue, reason: '菜单键应直达全屏');
    // Android TV back is a system pop, not an escape key event.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_playFocused(), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TV zone navigation and media key from source row goes '
      'fullscreen', (tester) async {
    await pumpDetail(tester);
    expect(_playFocused(), isTrue);

    // Right walks the action row 简介/收藏/换源, left returns to play.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tv-detail-desc-btn',
    );
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tv-detail-sources-btn',
    );
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_playFocused(), isTrue, reason: '操作排左键应回大按钮');

    // Down to sources, down again enters episodes at the current
    // episode; left walks sort/autoplay chips, then home to play.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_playFocused(), isFalse);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_playFocused(), isTrue, reason: '选集行左边缘应回大按钮');

    // Down reaches the source row; left edge home.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_playFocused(), isFalse);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_playFocused(), isTrue, reason: '源站行左边缘应回大按钮');

    // Media play key from inside the source row: straight to
    // fullscreen without hunting for the player focus.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.mediaPlayPause);
    await tester.pumpAndSettle();
    expect(_inFullscreen(), isTrue, reason: '源站行内媒体键应直达全屏');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_playFocused(), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TV source switch returns focus to big play button', (
    tester,
  ) async {
    await pumpDetail(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown); // source row
    await _press(tester, LogicalKeyboardKey.arrowRight); // 源站2
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (video.events.length > 1) video.ready(1);
    await tester.pumpAndSettle();
    expect(_playFocused(), isTrue, reason: '换源后焦点回大按钮');
    expect(find.textContaining('站源：源站2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('windows detail unified, no TV big play button', (tester) async {
    await pumpDetail(tester, tv: false, platform: TargetPlatform.windows);
    // Jason 1.1.38: Win 统一平板格局，有大播放按钮但不是 TV 的，
    // 无 TV 预览/遥控提示。
    expect(find.byKey(const ValueKey('tv-detail-play-button')), findsNothing);
    expect(find.byKey(const ValueKey('mobile-detail-play')), findsOneWidget);
    expect(find.text('播放 第1集'), findsOneWidget);
    expect(find.text('预览'), findsNothing);
    expect(find.textContaining('任意位置全屏'), findsNothing);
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
