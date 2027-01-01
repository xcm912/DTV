import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/widgets/video_player.dart';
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
      version: '1.1.25',
      buildNumber: '55',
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
    Size size = const Size(1280, 720),
  }) async {
    tester.view.physicalSize = size;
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
            subject: DoubanSubject(
              id: '',
              title: '测试影片',
              rate: '8.8',
              cover: '',
              year: '2026',
              description: '这是一段很长的剧情简介。' * 12,
            ),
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

  testWidgets('TV layout: zone path play -> sources -> episodes -> fullscreen -> '
      'sources -> switch -> back to play', (tester) async {
    await pumpDetail(tester);
    // Approved mockup elements.
    expect(find.text('预览'), findsOneWidget);
    expect(find.textContaining('⭐ 8.8'), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-detail-poster')), findsNothing,
        reason: '左长方形海报已去掉');
    expect(find.text('演职人员'), findsWidgets);
    expect(find.text('剧情简介'), findsNothing, reason: '下方重复简介已去掉');
    expect(find.textContaining('站源：源站1'), findsOneWidget);
    expect(find.text('选集'), findsWidgets);
    expect(find.text('换源'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.textContaining('任意位置全屏'), findsNothing);
    expect(_playFocused(), isTrue, reason: '首焦大播放按钮');
    // Preview is bigger and lowered, not hugging the top edge;
    // source cards are single-row name + episode count.
    final previewRect = tester.getRect(
      find.byKey(const ValueKey('tv-detail-preview')),
    );
    expect(previewRect.width, greaterThanOrEqualTo(1280 * 0.39));
    expect(previewRect.top, greaterThanOrEqualTo(60),
        reason: '预览下移不贴顶');
    // Chips are compact light-translucent, not deep-blue blocks.
    final epChip = tester.widget<Container>(
      find
          .ancestor(of: find.text('第1集'), matching: find.byType(Container))
          .first,
    );
    expect((epChip.constraints?.minHeight ?? 0), lessThanOrEqualTo(38));
    final epDeco = epChip.decoration! as BoxDecoration;
    expect(epDeco.color!.a, lessThan(0.3), reason: '选集 chip 浅色半透明');
    expect(find.textContaining('源站2  12 集'), findsOneWidget);

    // Action row right reaches 演职人员; down lands on the source row,
    // down again on episodes; right to episode 2, confirm goes
    // fullscreen playing episode 2.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tv-detail-desc-btn',
      reason: '操作排右键到演职人员',
    );
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await _press(tester, LogicalKeyboardKey.arrowDown); // sources
    await _press(tester, LogicalKeyboardKey.arrowDown); // episodes
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (video.events.length > 1) video.ready(1);
    await tester.pumpAndSettle();
    expect(_inFullscreen(), isTrue, reason: '选集确认应直达全屏');

    // Exit fullscreen: focus returns to play button, label updated.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_playFocused(), isTrue, reason: '退全屏焦点回大按钮');
    expect(find.text('播放 第2集'), findsOneWidget);

    // Down to the source row, switch to source 2.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (video.events.length > 2) video.ready(2);
    await tester.pumpAndSettle();
    expect(_playFocused(), isTrue, reason: '换源后焦点回大按钮');
    expect(find.textContaining('站源：源站2'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TV preview is ExcludeFocus and never takes D-pad focus', (
    tester,
  ) async {
    await pumpDetail(tester);
    expect(
      find.ancestor(
        of: find.byType(EchoVideoPlayer),
        matching: find.byType(ExcludeFocus),
      ),
      findsWidgets,
    );
    // Tour every zone; focus must always be on a known zone node,
    // never inside the preview player.
    final playerElement = tester.element(find.byType(EchoVideoPlayer));
    bool focusInsidePreview() {
      var inside = false;
      FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
        element,
      ) {
        if (element == playerElement) inside = true;
        return !inside;
      });
      return inside;
    }

    for (final key in [
      LogicalKeyboardKey.arrowRight, // 演职人员 in action row
      LogicalKeyboardKey.arrowDown, // sources
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown, // episodes
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown, // cast
      LogicalKeyboardKey.arrowUp, // episodes
      LogicalKeyboardKey.arrowUp, // sources
      LogicalKeyboardKey.arrowUp, // action row
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowUp, // back
    ]) {
      await _press(tester, key);
      expect(focusInsidePreview(), isFalse, reason: '预览小窗不应获得焦点');
    }
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tv-detail-back',
      reason: '一路向上经大按钮到返回键',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TV favorite toggles and cast zone reachable', (tester) async {
    await pumpDetail(tester);
    await _press(tester, LogicalKeyboardKey.arrowRight); // 演职人员
    await _press(tester, LogicalKeyboardKey.arrowRight); // 收藏
    await _press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('已收藏'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('favorites'), isNotEmpty);

    // Down through sources/episodes to the cast zone (TMDB miss
    // in tests shows the quiet empty row, still remote-reachable).
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('暂无演职人员'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'tv-detail-cast-empty',
    );
    // Left from cast goes straight home.
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_playFocused(), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [
    const Size(960, 540),
    const Size(1280, 720),
    const Size(1920, 1080),
    const Size(3840, 2160),
  ]) {
    testWidgets('TV layout fits ${size.width.toInt()}x${size.height.toInt()}', (
      tester,
    ) async {
      await pumpDetail(tester, size: size);
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('tv-detail-play-button')),
        findsOneWidget,
      );
      expect(_playFocused(), isTrue);
      expect(find.textContaining('任意位置全屏'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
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
