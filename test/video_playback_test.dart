import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:echotv/models/live.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/live.dart';
import 'package:echotv/pages/play.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/providers/settings_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/ios_video_backend.dart';
import 'package:echotv/services/playback_tuning.dart';
import 'package:echotv/services/player_kernel.dart';
import 'package:echotv/widgets/video_controls.dart';
import 'package:echotv/services/live_service.dart';
import 'package:echotv/services/live_playback_service.dart';
import 'package:echotv/services/tvbox_service.dart' show TvBoxPlayback;
import 'package:echotv/widgets/video_player.dart';
import 'package:echotv/widgets/iduanju_video.dart';
import 'package:echotv/widgets/windows_fullscreen.dart';
import 'package:echotv/widgets/video_presentation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  late _VideoPlatform video;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlayerKernelStore.resetForTest();
    final previous = VideoPlayerPlatform.instance;
    video = _VideoPlatform();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = previous);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('dtv/iduanju_device');
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<void> showPlayer(
    WidgetTester tester,
    String url, {
    bool windows = false,
    bool androidTv = false,
    bool extensionlessTvBoxHls = false,
    Map<String, String>? sourceHeaders,
    LivePlaybackService? mediaProbe,
    Future<TvBoxPlayback?> Function(Uri)? playbackFallback,
    double? initialPosition,
    bool cms = false,
    bool? adBlocking,
    SkipConfig? skipConfig,
    Function(Duration position, Duration duration, {bool isFinal})? onProgress,
    IduanJuVideoSettings? enhanced,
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
          if (adBlocking != null)
            adBlockEnabledProvider.overrideWith(() => _TestAdBlockEnabled(adBlocking)),
          androidTvProvider.overrideWith((ref) => androidTv),
          if (extensionlessTvBoxHls)
            livePlaybackServiceProvider.overrideWithValue(mediaProbe ?? _TvBoxHlsProbe()),
        ],
        child: MaterialApp(
          builder: windows
              ? (context, child) => WindowsFullscreenFrame(child: child!)
              : null,
          home: Scaffold(
            body: EchoVideoPlayer(
              title: '播放回归测试',
              url: url,
              httpHeaders: sourceHeaders ?? (extensionlessTvBoxHls ? const {} : const {'Referer': 'https://example.test/player'}),
              probeTvBoxMedia: extensionlessTvBoxHls,
              isCms: cms,
              enhancedSettings: enhanced,
              enhancedGestures: enhanced != null,
              resolvePlaybackFallback: playbackFallback,
              initialPosition: initialPosition,
              skipConfig: skipConfig,
              onProgress: onProgress,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('iDuanJu pinch switches fit and fullscreen retains one player', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final settings = IduanJuVideoSettings(prefs);
    await showPlayer(tester, 'https://fixture.test/iduanju.mp4', enhanced: settings);
    video.ready(0);
    await tester.pumpAndSettle();
    final surface = find.byType(IduanJuVideoSurface);
    final center = tester.getCenter(surface);
    final left = await tester.startGesture(center - const Offset(30, 0), pointer: 1);
    final right = await tester.startGesture(center + const Offset(30, 0), pointer: 2);
    await right.moveBy(const Offset(34, 0));
    await left.up();
    await right.up();
    await tester.pump();
    expect(settings.fill, isTrue);
    expect(prefs.getBool('iduanju_fill'), isTrue);
    expect(tester.widget<FittedBox>(find.descendant(of: surface, matching: find.byType(FittedBox))).fit,
      BoxFit.cover);
    final controller = tester.widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider)).controller;
    controller.enterFullScreen();
    await tester.pumpAndSettle();
    expect(surface, findsOneWidget);
    expect(controller.isFullScreen, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.isFullScreen, isFalse);
    expect(video.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  testWidgets('all picture modes affect inline and fullscreen without reopening or seeking', (tester) async {
    await showPlayer(tester, 'https://fixture.test/aspect.mp4');
    video.ready(0);
    await tester.pumpAndSettle();
    final host = find.byWidgetPredicate((widget) => widget is Chewie);
    final chewie = tester.widget<Chewie>(host).controller;
    final controls = tester.widget<ZenVideoControls>(find.byType(ZenVideoControls));
    final display = controls.displaySettings!;
    final seeksBefore = video.seeks.length;
    for (final fullscreen in [false, true]) {
      if (fullscreen) {
        chewie.enterFullScreen();
        await tester.pumpAndSettle();
      }
      for (final mode in VideoAspectMode.values) {
        display.setAspectMode(mode);
        await tester.pump();
        final surface = find.byType(VideoAspectSurface).last;
        final fit = tester.widget<FittedBox>(find.descendant(of: surface, matching: find.byType(FittedBox)));
        expect(fit.fit, mode == VideoAspectMode.crop ? BoxFit.cover
            : mode == VideoAspectMode.stretch ? BoxFit.fill : BoxFit.contain);
        if (mode.ratio != null) {
          expect(tester.getSize(find.byType(VideoPlayer).last).aspectRatio, closeTo(mode.ratio!, .001));
        }
        expect(video.sources, hasLength(1));
        expect(video.seeks.length, seeksBefore);
      }
    }
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(PlaybackDisplaySettings(prefs).aspectMode, VideoAspectMode.ratio239);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('general playback exposes aspect choices and media information in settings', (tester) async {
    await showPlayer(tester, 'https://fixture.test/info.mp4');
    video.ready(0);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(ZenVideoControls)));
    await tester.pump();
    await tester.tap(find.byIcon(LucideIcons.settings));
    await tester.pump();
    await tester.tap(find.text('画面比例'));
    await tester.pump();
    for (final mode in VideoAspectMode.values) {
      expect(find.text(mode.label), findsWidgets);
    }
    await tester.tap(find.text('4:3'));
    await tester.pump();
    expect(tester.widget<VideoAspectSurface>(find.byType(VideoAspectSurface)).mode, VideoAspectMode.ratio4x3);
    await tester.tap(find.text('播放信息'));
    await tester.pump();
    expect(find.textContaining('源帧率'), findsOneWidget);
    expect(find.textContaining('暂不可用'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  for (final inline in [true, false]) {
    testWidgets('portrait video keeps its display ratio (detail page: $inline)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 820);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      const url = 'https://fixture.test/portrait.mp4';
      final source = _cmsFixture([PlayGroup(name: '主线', urls: [url], titles: ['正片'])]);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(home: inline
            ? _cmsDetail(source)
            : const PlayPage(title: '竖屏视频', videoUrl: url, isLive: false)),
      ));
      await tester.pump();
      // Mobile detail mounts the player on entry (1.1.36 regression
      // fix); no play tap needed before the source opens.
      video.ready(0, size: const Size(360, 640));
      await tester.pumpAndSettle();
      final frame = tester.getSize(find.byType(VideoPlayer));
      expect(frame.aspectRatio, closeTo(9 / 16, .01));
      expect(frame.height, greaterThan(500));
      final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
      expect(controller.deviceOrientationsOnEnterFullScreen, [DeviceOrientation.portraitUp]);
      controller.enterFullScreen();
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(VideoPlayer)).aspectRatio, closeTo(9 / 16, .01));
      expect(video.sources, hasLength(1));
      controller.exitFullScreen();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a stalled Windows HLS proxy uses the filtering budget before falling back', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const url = 'https://fixture.test/start.m3u8';
    await showPlayer(tester, url);
    expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    await tester.pump(const Duration(seconds: 14));
    expect(video.sources, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    expect(video.sources.last.uri, url);
    expect(video.sources, hasLength(2));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(video.disposed, contains(0));
    expect(video.sources.last.httpHeaders['referer'], 'https://example.test/player');
    video.ready(1);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    expect(tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .adBlockingStatus, '已回退到原始线路，广告可能保留');
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('slow CMS filtering keeps the filtered route through startup', (tester) async {
    const url = 'https://fixture.test/start.m3u8';
    await showPlayer(tester, url, cms: true);
    await tester.pump(const Duration(seconds: 9));
    expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    video.ready(0);
    await tester.pump();
    expect(video.played, {0});
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('CMS proxy open failure falls back to the origin playlist', (tester) async {
    const url = 'https://fixture.test/cms-fail.m3u8';
    await showPlayer(tester, url, cms: true);
    expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'HTTP 502'));
    await tester.pump();
    await tester.pump();
    expect(video.sources, hasLength(2));
    expect(video.sources.last.uri, url);
    expect(video.sources.last.httpHeaders['referer'], 'https://example.test/player');
    video.ready(1);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('CMS proxy stall falls back to the origin playlist', (tester) async {
    const url = 'https://fixture.test/cms-stall.m3u8';
    await showPlayer(tester, url, cms: true);
    expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    video.ready(0);
    await tester.pump();
    // Playing but position never advances: the 12s CMS startup
    // watchdog must retry the origin instead of declaring failure.
    await tester.pump(const Duration(seconds: 12));
    await tester.pump();
    expect(video.sources, hasLength(2));
    expect(video.sources.last.uri, url);
    video.ready(1);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stalled CMS start tries the same episode on the standby line', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    const stalled = 'https://fixture.test/slow-1.mp4';
    const standby = 'https://fixture.test/standby-1.mp4';
    final source = _cmsFixture([
      PlayGroup(name: '主线路', urls: [stalled, 'https://fixture.test/slow-2.mp4'], titles: ['第1集', '第2集']),
      PlayGroup(name: '备用线路', urls: ['https://fixture.test/standby-2.mp4', standby], titles: ['第2集', '第1集']),
    ]);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: _cmsDetail(source))));
    await tester.pump();
    expect(video.sources.single.uri, stalled);
    video.ready(0);
    await tester.pump();
    await tester.pump(const Duration(seconds: 8));
    await tester.pump();
    expect(video.sources.map((source) => source.uri), [stalled, standby]);
    video.ready(1);
    await tester.pumpAndSettle();
    expect(tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).url, standby);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('CMS failure never sends a Liangzi share page to the decoder', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    final source = _cmsFixture([
      PlayGroup(name: 'lzm3u8', urls: ['https://fixture.test/broken.mp4'], titles: ['第1集']),
      PlayGroup(name: 'liangzi', urls: ['https://fixture.test/share/page'], titles: ['第1集']),
    ]);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: _cmsDetail(source))));
    await tester.pump();
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'HTTP 404'));
    await tester.pump();
    await tester.pump();
    expect(video.sources, hasLength(1));
    expect(find.text('重试'), findsOneWidget);
    // Flush the mobile detail TMDB lookup timer before teardown.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a decoder warning preserves metadata when native playback advances', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.mp4');
    video.ready(0);
    await tester.pump();
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    final duration = controller.value.duration;
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Decoder warning'));
    await tester.pump();
    expect(find.text('播放出错'), findsNothing);
    video.position = const Duration(seconds: 5);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(controller.value.hasError, isFalse);
    expect(controller.value.isInitialized, isTrue);
    expect(controller.value.isPlaying, isTrue);
    expect(controller.value.duration, duration);
    expect(controller.value.position, video.position);
    expect(video.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a stopped decoder shows retry after the recovery window', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.mp4');
    video.ready(0);
    await tester.pump();
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Decoder stopped'));
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('播放出错'), findsOneWidget);
    expect(find.text('点击重试'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a delayed backward seek recovers from a transient decoder error', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.mp4');
    video.ready(0);
    await tester.pump();
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    video.position = const Duration(seconds: 32);
    await tester.pump(const Duration(milliseconds: 500));
    expect(controller.value.position.inSeconds, 32);
    await controller.seekTo(const Duration(seconds: 12));
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Decoder warning after seek'));
    await tester.pump();
    video.position = const Duration(seconds: 12);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(controller.value.position.inSeconds, 12);
    expect(controller.value.isPlaying, isTrue);
    expect(controller.value.hasError, isFalse);
    expect(video.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('dragging the progress bar sends one seek on release', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.mp4');
    video.ready(0);
    await tester.pump();
    final slider = tester.widget<Slider>(find.byWidgetPredicate(
      (widget) => widget is Slider && widget.max == 60000,
    ));
    slider.onChangeStart!(5000);
    slider.onChanged!(10000);
    slider.onChanged!(16000);
    expect(video.seeks, isEmpty);
    slider.onChangeEnd!(16000);
    await tester.pump();
    expect(video.seeks, [const Duration(seconds: 16)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('HLS reopens the filtered stream at the last position after a stall', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.m3u8');
    video.ready(0);
    await tester.pump();
    video.position = const Duration(seconds: 12);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 21));
    expect(video.sources, hasLength(2));
    expect(video.sources.last.uri, video.sources.first.uri);
    video.ready(1);
    await tester.pump();
    expect(video.seeks, [const Duration(seconds: 12)]);
    expect(find.text('播放出错'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('resume seeks after the native player has started', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.mp4', initialPosition: 21);
    video.ready(0);
    await tester.pump();
    expect(video.played, contains(0));
    expect(video.seeksWhilePlaying, [const Duration(seconds: 21)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('slow resume has its own budget after playlist initialization', (tester) async {
    video.pendingSeek = Completer<void>();
    await showPlayer(tester, 'https://fixture.test/slow-resume.m3u8', cms: true, initialPosition: 21);
    await tester.pump(const Duration(seconds: 18));
    video.ready(0);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(video.sources, hasLength(1));
    expect(find.text('播放出错'), findsNothing);
    video.pendingSeek!.complete();
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    expect(video.seeks, [const Duration(seconds: 21)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('intro skip submits one request while a native seek is pending', (tester) async {
    await showPlayer(tester, 'https://fixture.test/intro.mp4',
        skipConfig: SkipConfig(enable: true, introTime: 10));
    video.ready(0);
    await tester.pump();
    video.pendingSeek = Completer<void>();
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    for (var i = 1; i <= 4; i++) {
      controller.value = controller.value.copyWith(position: Duration(seconds: i));
      await tester.pump();
    }
    expect(video.seeks, [const Duration(seconds: 10)]);
    video.pendingSeek!.complete();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('resume target alone does not recover a stalled decoder', (tester) async {
    await showPlayer(tester, 'https://fixture.test/resume.mp4', initialPosition: 12);
    video.ready(0);
    await tester.pump();
    video.position = const Duration(seconds: 12);
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Decoder waiting for seek data'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(video.playCalls, [0]);
    video.position = const Duration(seconds: 13);
    await tester.pump(const Duration(milliseconds: 500));
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    expect(controller.value.hasError, isFalse);
    expect(video.playCalls, [0, 0]);
    expect(video.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('failed resume cannot reopen repeatedly from its optimistic position', (tester) async {
    await showPlayer(tester, 'https://fixture.test/resume-stalled.mp4', initialPosition: 12);
    video.ready(0);
    await tester.pump();
    video.position = const Duration(seconds: 12);
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Decoder stopped'));
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(video.sources, hasLength(1));
    expect(find.text('点击重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 40));
    expect(video.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closing an unstarted resume cannot overwrite history with zero', (tester) async {
    final saved = <Duration>[];
    await showPlayer(tester, 'https://fixture.test/history.mp4', initialPosition: 12,
        onProgress: (position, duration, {isFinal = false}) => saved.add(position));
    video.ready(0);
    await tester.pump();
    video.position = Duration.zero;
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(saved, isEmpty);
  });

  testWidgets('silent VOD stalls show retry while a paused player can wait', (tester) async {
    await showPlayer(tester, 'https://fixture.test/video.mp4');
    video.ready(0);
    await tester.pump();
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    await controller.pause();
    await tester.pump(const Duration(seconds: 21));
    expect(controller.value.hasError, isFalse);

    await controller.play();
    await tester.pump(const Duration(seconds: 21));
    expect(controller.value.position, Duration.zero);
    expect(find.text('点击重试'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('iOS retries the detected redirect after native TVBox startup fails', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const address = 'https://fixture.test/watch?token=sample';
    final probe = _TvBoxHlsProbe(Uri.parse('https://fixture.test/media/index.m3u8'));
    await showPlayer(tester, address, extensionlessTvBoxHls: true, mediaProbe: probe);
    expect(video.sources.single.uri, address);
    expect(probe.requests, isEmpty);
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Media format unknown'));
    await tester.pump();
    expect(probe.requests.single.toString(), address);
    expect(video.sources.last.uri, 'https://fixture.test/media/index.m3u8');
    video.ready(1);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS VOD falls back to the compatible backend with the original URL and headers', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final compatibility = _VideoPlatform();
    VideoPlayerPlatform.instance = IosVideoBackend(video, () => compatibility);
    const address = 'https://fixture.test/video.mp4?sig=a%2Bb&part=1';
    const headers = {'User-Agent': 'FixturePlayer/1.0', 'Referer': 'https://fixture.test/'};
    await showPlayer(tester, address, sourceHeaders: headers);
    expect(compatibility.sources, isEmpty);
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Unsupported codec'));
    await tester.pump();
    expect(compatibility.sources.single.uri, address);
    expect(compatibility.sources.single.httpHeaders, {
      'user-agent': 'FixturePlayer/1.0', 'referer': 'https://fixture.test/',
    });
    compatibility.ready(0);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    expect(tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie))
        .controller.videoPlayerController.value.isPlaying, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final stalled in [false, true]) {
    testWidgets('iOS CMS fallback keeps the authenticated HLS route (stalled: $stalled)', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final compatibility = _VideoPlatform();
      VideoPlayerPlatform.instance = IosVideoBackend(video, () => compatibility);
      const origin = 'https://fixture.test/cms.m3u8';
      const resume = Duration(seconds: 12);
      const cookie = 'session=fixture';
      await showPlayer(tester, origin, cms: true, initialPosition: 12,
        sourceHeaders: const {'Cookie': cookie});

      final service = ProviderScope.containerOf(tester.element(find.byType(EchoVideoPlayer)))
          .read(adBlockServiceProvider) as _TestAdBlockService;
      final proxy = video.sources.single.uri;
      expect(proxy, startsWith('http://127.0.0.1:1234/'));
      expect(video.sources.single.httpHeaders, isEmpty);
      if (stalled) {
        video.position = resume;
        video.ready(0);
        await tester.pump();
        // A resume seek gets a grace period before changing decoders.
        await tester.pump(const Duration(seconds: 20));
      } else {
        video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Unsupported codec'));
      }
      await tester.pump();

      final fallback = compatibility.sources.single;
      expect(fallback.uri, proxy);
      expect(fallback.formatHint, VideoFormat.hls);
      expect(fallback.httpHeaders, isEmpty);
      for (final request in service.requests) {
        expect(request.url, origin);
        expect(request.headers['cookie'], cookie);
      }
      expect(service.requests, hasLength(stalled ? 2 : 1));
      compatibility.ready(0);
      await tester.pump();
      // Resume seek is async since 1.1.62 (must not hold the
      // spinner); let it land before asserting.
      await tester.pump();
      await tester.pump();
      expect(compatibility.seeks, [resume]);
      expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final playing in [true, false]) {
    testWidgets('iOS switches 4K backend retaining fullscreen, position, speed and playing=$playing', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final compatibility = _VideoPlatform();
      VideoPlayerPlatform.instance = IosVideoBackend(video, () => compatibility);
      const address = 'https://fixture.test/4k.mkv?sig=a%2Bb';
      await showPlayer(tester, address, sourceHeaders: {
        'Cookie': 'session=fixture', 'Referer': 'https://fixture.test/watch',
      });
      video.ready(0, size: const Size(3840, 2160));
      await tester.pumpAndSettle();
      final chewie = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
      final old = chewie.videoPlayerController;
      chewie.enterFullScreen();
      await tester.pumpAndSettle();
      await old.setPlaybackSpeed(1.5);
      await old.setVolume(.7);
      old.value = old.value.copyWith(position: const Duration(seconds: 24));
      if (!playing) await old.pause();
      final controls = tester.widget<ZenVideoControls>(find.byType(ZenVideoControls));
      controls.onPlaybackEngineChanged!(IosPlaybackEngine.compatibility);
      await tester.pump();
      expect(compatibility.sources.single.uri, address);
      expect(compatibility.sources.single.httpHeaders['cookie'], 'session=fixture');
      compatibility.ready(0, size: const Size(3840, 2160));
      await tester.pumpAndSettle();
      final next = tester.widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider)).controller;
      expect(next.isFullScreen, isTrue);
      expect(next.videoPlayerController.value.isPlaying, playing);
      expect(next.videoPlayerController.value.playbackSpeed, 1.5);
      // System volume is the single volume on iOS: player
      // gain stays 1.0 across the backend switch (1.1.62).
      expect(next.videoPlayerController.value.volume, 1.0);
      expect(compatibility.seeks, [const Duration(seconds: 24)]);
      expect(compatibility.seeksWhilePlaying, isEmpty);
      expect(compatibility.played.isNotEmpty, playing);
      await tester.pump();
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(video.disposed, contains(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(compatibility.disposed, contains(0));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('failed manual engine replacement keeps the original working player', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final compatibility = _VideoPlatform();
    VideoPlayerPlatform.instance = IosVideoBackend(video, () => compatibility);
    await showPlayer(tester, 'https://fixture.test/supported.mp4');
    video.ready(0);
    await tester.pumpAndSettle();
    final old = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .onPlaybackEngineChanged!(IosPlaybackEngine.compatibility);
    await tester.pump();
    compatibility.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Unsupported codec'));
    await tester.pumpAndSettle();
    final next = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller.videoPlayerController;
    expect(next, same(old));
    expect(next.value.isPlaying, isTrue);
    expect(tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .playbackEngine, IosPlaybackEngine.automatic);
    expect(find.text('切换失败，已返回原播放器'), findsOneWidget);
    expect(video.sources, hasLength(1));
    expect(video.disposed, isEmpty);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    expect(compatibility.disposed, contains(0));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('playback settings opens the engine picker and switches a supported video', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final compatibility = _VideoPlatform();
    VideoPlayerPlatform.instance = IosVideoBackend(video, () => compatibility);
    await showPlayer(tester, 'https://fixture.test/supported.mp4');
    video.ready(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ZenVideoControls));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(LucideIcons.settings));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换播放器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MPV'));
    await tester.pump();
    expect(compatibility.sources, hasLength(1));
    compatibility.ready(0);
    await tester.pumpAndSettle();
    expect(tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .playbackEngine, IosPlaybackEngine.compatibility);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('manual iOS backend selection preserves CMS ad filtering and can return to system', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final compatibility = _VideoPlatform();
    VideoPlayerPlatform.instance = IosVideoBackend(video, () => compatibility);
    await showPlayer(tester, 'https://fixture.test/master.m3u8', cms: true);
    video.ready(0, size: const Size(3840, 2160));
    await tester.pumpAndSettle();
    tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .onPlaybackEngineChanged!(IosPlaybackEngine.compatibility);
    await tester.pump();
    expect(compatibility.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    expect(compatibility.sources.single.formatHint, VideoFormat.hls);
    compatibility.ready(0);
    await tester.pumpAndSettle();
    tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .onPlaybackEngineChanged!(IosPlaybackEngine.system);
    await tester.pump();
    expect(video.sources, hasLength(2));
    expect(video.sources.last.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
    video.ready(1);
    await tester.pumpAndSettle();
    expect(tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
        .playbackEngine, IosPlaybackEngine.system);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows retries the same extensionless TVBox URL with an HLS hint when filtering is disabled', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const address = 'https://fixture.test/watch?token=sample';
    final probe = _TvBoxHlsProbe();
    await showPlayer(tester, address, extensionlessTvBoxHls: true, mediaProbe: probe,
      sourceHeaders: {'Referer': 'https://fixture.test/entry'}, adBlocking: false);
    expect(video.sources.single.formatHint, isNull);
    expect(probe.requests, isEmpty);
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'Media format unknown'));
    await tester.pump();
    expect(probe.requests.single.toString(), address);
    expect(video.sources, hasLength(2));
    expect(video.sources.last.uri, address);
    expect(video.sources.last.formatHint, VideoFormat.hls);
    expect(video.sources.last.httpHeaders['referer'], 'https://fixture.test/entry');
    video.ready(1);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Windows can play an alternate TVBox URL after the first fails', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const original = 'https://fixture.test/uhd.mp4';
    const replacement = 'https://fixture.test/hd.mp4';
    final requests = <Uri>[];
    await showPlayer(tester, original, extensionlessTvBoxHls: true, playbackFallback: (url) async {
      requests.add(url);
      return (url: Uri.parse(replacement), headers: {'Referer': 'https://fixture.test/'});
    });
    video.events[0]!.addError(PlatformException(code: 'VideoError', message: 'HTTP 403'));
    await tester.pump();
    expect(requests.single.toString(), original);
    expect(video.sources.last.uri, replacement);
    expect(video.sources.last.httpHeaders['referer'], 'https://fixture.test/');
    video.ready(1);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS VOD starts when the stored resume position cannot be applied', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    video.failSeek = true;
    await showPlayer(tester, 'https://fixture.test/cms.mp4', initialPosition: 25);
    video.ready(0);
    await tester.pump();
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    expect(video.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS opens signed TVBox streams directly with the spider headers', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const url = 'https://fixture.test/watch?token=one-use';
    await showPlayer(tester, url, extensionlessTvBoxHls: true, sourceHeaders: {
      'User-Agent': 'Lavf/57.83.100',
      'Referer': 'https://fixture.test/',
    });
    final source = video.sources.single;
    expect(source.uri, url);
    expect(source.formatHint, isNull);
    expect(source.httpHeaders, {'user-agent': 'Lavf/57.83.100', 'referer': 'https://fixture.test/'});
    video.ready(0);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('extensionless TVBox HLS opens directly with the discovered format when filtering is disabled', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const url = 'http://127.0.0.1:7000/proxy/token?type=m3u8';
    await showPlayer(tester, url, extensionlessTvBoxHls: true, adBlocking: false);
    final source = video.sources.single;
    expect(source.uri, url);
    expect(source.formatHint, VideoFormat.hls);
    expect(source.httpHeaders, isEmpty);
    video.ready(0);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final redirect in [false, true]) {
      testWidgets('extensionless TVBox HLS is filtered on $platform (redirect: $redirect)', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const url = 'https://fixture.test/watch?token=sample';
        final target = Uri.parse(redirect ? 'https://cdn.test/stream' : url);
        final probe = _TvBoxHlsProbe(target);
        await showPlayer(tester, url, extensionlessTvBoxHls: true,
          mediaProbe: probe, adBlocking: true, sourceHeaders: const {
            'Referer': 'https://fixture.test/entry',
            'User-Agent': 'TVBox fixture',
            'Cookie': 'session=fixture',
            'Authorization': 'Bearer fixture',
          });
        expect(probe.requests.single.toString(), url);
        expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
        expect(video.sources.single.formatHint, VideoFormat.hls);
        expect(video.sources.single.httpHeaders, isEmpty);
        final service = ProviderScope.containerOf(tester.element(find.byType(EchoVideoPlayer)))
            .read(adBlockServiceProvider) as _TestAdBlockService;
        expect(service.requests.single.url, target.toString());
        expect(service.requests.single.headers, {
          'referer': 'https://fixture.test/entry',
          'user-agent': 'TVBox fixture',
          if (!redirect) 'cookie': 'session=fixture',
          if (!redirect) 'authorization': 'Bearer fixture',
        });
        video.ready(0);
        await tester.pump();
        expect(video.played, {0});
        expect(tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
            .adBlockingStatus, '正在使用 HLS 播放代理');
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.iOS]) {
    testWidgets('slow non-CMS HLS filtering keeps the proxy on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await showPlayer(tester, 'https://fixture.test/slow.m3u8', adBlocking: true);
      await tester.pump(const Duration(seconds: 10));
      expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
      video.ready(0);
      await tester.pump();
      expect(video.played, {0});
      expect(tester.widget<ZenVideoControls>(find.byType(ZenVideoControls))
          .adBlockingStatus, '正在使用 HLS 播放代理');
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Android TV OK opens the inline player fullscreen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await showPlayer(tester, 'https://fixture.test/episode.mp4', androidTv: true);
    video.ready(0);
    await tester.pumpAndSettle();
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(controller.isFullScreen, isTrue);
    expect(video.sources, hasLength(1));
    controller.exitFullScreen();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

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
    expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS live fullscreen keeps its controller through rotation', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(650, 1050);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        configServiceProvider.overrideWithValue(_LiveConfig()),
        liveServiceProvider.overrideWith(_FixtureLiveService.new),
      ],
      child: const MaterialApp(home: LivePage()),
    ));
    await tester.pump();
    video.ready(0);
    await tester.pump();
    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
    controller.enterFullScreen();
    await tester.pumpAndSettle();
    expect(Navigator.of(tester.element(find.byWidgetPredicate((widget) => widget is Chewie,
        skipOffstage: false))).canPop(), isTrue);

    tester.view.physicalSize = const Size(1050, 650);
    await tester.pumpAndSettle();
    expect(video.sources, hasLength(1));
    expect(controller.isFullScreen, isTrue);
    expect(controller.videoPlayerController.value.isPlaying, isTrue);

    controller.exitFullScreen();
    await tester.pumpAndSettle();
    expect(tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller, same(controller));
    await tester.pumpWidget(const SizedBox.shrink());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('rapid iOS fullscreen back presses preserve the playback route', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const PlayPage(
                  title: '返回测试',
                  videoUrl: 'https://fixture.test/episode.mp4',
                  isLive: false,
                ),
              )),
              child: const Text('打开播放'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开播放'));
    await tester.pump();
    video.ready(0);
    await tester.pumpAndSettle();

    final controller = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
    controller.enterFullScreen();
    await tester.pumpAndSettle();
    final arrow = find.byIcon(LucideIcons.chevronLeft);
    final back = tester.widget<GestureDetector>(
      find.ancestor(of: arrow, matching: find.byType(GestureDetector)).first,
    ).onTap!;
    back();
    back();
    await tester.pumpAndSettle();
    back();
    await tester.pumpAndSettle();

    expect(controller.isFullScreen, isFalse);
    expect(tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller, same(controller));
    expect(video.sources, hasLength(1));
    await tester.tap(find.byIcon(LucideIcons.chevronLeft));
    await tester.pumpAndSettle();
    expect(find.text('打开播放'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(video.disposed, {0});
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS detail keeps one player through rotation and returns while native pause is pending', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    final source = _cmsFixture([
      PlayGroup(name: '正片', urls: ['https://fixture.test/episode.mp4'], titles: ['第 1 集']),
    ]);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      home: Builder(builder: (context) => Scaffold(body: TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => VideoDetailPage(
            subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: '', description: '测试影片简介'),
            preferredSource: source,
            searchResults: [source],
          ),
        )),
        child: const Text('返回的列表'),
      ))),
    )));
    await tester.tap(find.text('返回的列表'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    for (var attempt = 0; attempt < 6 && video.sources.isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(video.sources, hasLength(1));
    video.ready(0);
    await tester.pumpAndSettle();

    final inlinePlayer = find.byType(EchoVideoPlayer);
    final player = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
    for (final (size, _) in [
      (const Size(390, 844), false),
      (const Size(932, 430), false),
      (const Size(1024, 1366), false),
      (const Size(1366, 1024), true),
      (const Size(1024, 1366), false),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final bounds = tester.getRect(inlinePlayer);
      final episodeTab = tester.getCenter(find.text('选集').last);
      // Mobile layout (1.1.35): player on top / right column top,
      // episode panel always below it, portrait and tablet alike.
      expect(episodeTab.dy, greaterThan(bounds.bottom));
      expect(find.text('测试影片简介'), findsOneWidget);
      expect(tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller, same(player));
      expect(video.sources, hasLength(1));
      expect(tester.takeException(), isNull);
    }

    final pause = Completer<void>();
    video.pendingPause = pause;
    await tester.tap(find.byIcon(LucideIcons.chevronLeft));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.text('返回的列表'), findsOneWidget);
    expect(video.disposed, {0});
    pause.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS back from a directly opened playback page returns home', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    final router = GoRouter(initialLocation: '/play', routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('首页测试'))),
      GoRoute(path: '/play', builder: (_, _) => const PlayPage(
        title: '直达播放', videoUrl: 'https://fixture.test/video.mp4', isLive: false,
      )),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.pump();
    video.ready(0);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(LucideIcons.chevronLeft));
    await tester.pumpAndSettle();
    expect(find.text('首页测试'), findsOneWidget);
    expect(find.byType(PlayPage), findsNothing);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('episode picker changes episode inline and retains fullscreen', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
    final requested = <int>[];
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: PlayPage(
      title: '选集测试', videoUrl: 'https://fixture.test/episode.mp4', isLive: false,
      episodeTitles: const ['第 1 集', '第 2 集', '第 3 集'],
      resolveEpisode: (index) async {
        requested.add(index);
        return (url: Uri.parse('https://fixture.test/episode.mp4'), headers: const <String, String>{});
      },
    ))));
    await tester.pump();
    video.ready(0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('选集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第3集'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    video.ready(1);
    await tester.pumpAndSettle();
    expect(requested, [2]);
    final inline = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;
    inline.enterFullScreen();
    await tester.pumpAndSettle();
    await tester.tap(find.text('选集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第1集'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    video.ready(2);
    await tester.pumpAndSettle();
    final fullscreen = tester.widget<ChewieControllerProvider>(find.byType(ChewieControllerProvider)).controller;
    expect(fullscreen.isFullScreen, isTrue);
    expect(requested, [2, 0]);
    video.complete(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    video.ready(3);
    await tester.pumpAndSettle();
    expect(requested, [2, 0, 1]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows]) {
    testWidgets('source episodes advance once and respect the switch on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.binding.defaultBinaryMessenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      const url = 'https://fixture.test/video.mp4';
      final resolved = <int>[];
      await tester.pumpWidget(ProviderScope(child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: PlayPage(
        videoUrl: url,
        title: '测试影片',
        isLive: false,
        episodeTitles: const ['第 1 集', '第 2 集', '第 3 集'],
        resolveEpisode: (episode) async {
          resolved.add(episode);
          return (url: Uri.parse(url), headers: {'Referer': 'https://fixture.test/episode/$episode'});
        },
      ))));
      await tester.pump();
      video.ready(0);
      await tester.pump();
      video.complete(0);
      video.complete(0);
      await tester.pump();
      await tester.pump();

      expect(resolved, [1]);
      expect(video.sources, hasLength(2));
      expect(video.sources.last.httpHeaders['referer'], 'https://fixture.test/episode/1');
      video.ready(1);
      await tester.pump();
      await tester.tap(find.text('自动连播'));
      await tester.pump();
      video.complete(1);
      await tester.pump();
      expect(resolved, [1]);

      tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).onNextEpisode!();
      await tester.pump();
      await tester.pump();
      expect(resolved, [1, 2]);
      expect(video.sources.last.httpHeaders['referer'], 'https://fixture.test/episode/2');
      video.ready(2);
      await tester.pump();
      await tester.tap(find.text('自动连播'));
      await tester.pump();
      video.complete(2);
      await tester.pump();
      expect(resolved, [1, 2]);
      expect(tester.widget<EchoVideoPlayer>(find.byType(EchoVideoPlayer)).hasNextEpisode, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
    'iOS escapes a stalled HLS proxy after the filtering budget without a platform error',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const origin = 'https://example.test/master.m3u8';
      await showPlayer(tester, origin);
      expect(video.sources.single.uri, 'http://127.0.0.1:1234/proxy/index.m3u8');
      await tester.pump(const Duration(seconds: 14));
      expect(video.sources, hasLength(1));
      await tester.pump(const Duration(seconds: 1));
      expect(video.sources.map((item) => item.uri), [
        'http://127.0.0.1:1234/proxy/index.m3u8',
        origin,
      ]);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(video.disposed, contains(0));
      expect(video.sources.last.httpHeaders['referer'], 'https://example.test/player');
      video.ready(1);
      await tester.pump();
      expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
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
      expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
      video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        tester
            .widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie))
            .controller
            .videoPlayerController
            .dataSource,
        second,
      );
    },
  );

  testWidgets(
    'Windows caption maximizes independently of video fullscreen',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      var fullScreen = false;
      var maximized = false;
      final transitions = <bool>[];
      final captionActions = <String>[];
      Finder caption(String label) => find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == label,
      );
      const channel = MethodChannel('window_manager');
      final messenger = tester.binding.defaultBinaryMessenger;
      Future<void> windowEvent(String event) async {
        await messenger.handlePlatformMessage(channel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall('onEvent', {'eventName': event})),
          (_) {});
      }
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isFullScreen') return fullScreen;
        if (call.method == 'isMaximized') return maximized;
        if (call.method == 'setFullScreen') {
          fullScreen = call.arguments['isFullScreen'] as bool;
          transitions.add(fullScreen);
        }
        if (['maximize', 'unmaximize', 'minimize', 'close'].contains(call.method)) {
          captionActions.add(call.method);
          if (call.method == 'maximize' || call.method == 'unmaximize') {
            maximized = call.method == 'maximize';
            await windowEvent(call.method);
          }
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await showPlayer(
        tester,
        'https://example.test/episode.mp4',
        windows: true,
      );
      video.ready(0);
      await tester.pump();
      final chewie = tester.widget<Chewie>(find.byWidgetPredicate((widget) => widget is Chewie)).controller;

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
        expect(find.byWidgetPredicate((widget) => widget is Chewie), findsOneWidget);
        expect(fullScreen, isFalse);
      }

      await visitFullscreen();
      expect(transitions, [true, false]);
      await tester.tap(caption('最大化'));
      await tester.pumpAndSettle();
      expect(caption('还原窗口'), findsOneWidget);
      expect(fullScreen, isFalse);
      expect(transitions, [true, false]);
      await visitFullscreen();
      expect(maximized, isTrue);
      expect(caption('还原窗口'), findsOneWidget);
      expect(transitions, [true, false, true, false]);
      await tester.tap(caption('还原窗口'));
      await tester.pumpAndSettle();
      expect(maximized, isFalse);
      expect(caption('最大化'), findsOneWidget);
      expect(transitions, [true, false, true, false]);

      maximized = true;
      await windowEvent('maximize');
      await tester.pumpAndSettle();
      expect(caption('还原窗口'), findsOneWidget);
      maximized = false;
      await windowEvent('unmaximize');
      await tester.pumpAndSettle();
      expect(caption('最大化'), findsOneWidget);

      chewie.enterFullScreen();
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(fullScreen, isFalse);
      expect(transitions, [true, false, true, false, true, false]);
      expect(caption('最大化'), findsOneWidget);
      await tester.tap(caption('最小化'));
      await tester.tap(caption('关闭'));
      expect(captionActions, ['maximize', 'unmaximize', 'minimize', 'close']);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    },
  );
}

VideoDetail _cmsFixture(List<PlayGroup> lines) => VideoDetail(
  id: 'fixture', title: '测试影片', poster: '', playGroups: lines,
  source: 'cms', sourceName: 'CMS 测试',
);

VideoDetailPage _cmsDetail(VideoDetail source) => VideoDetailPage(
  subject: DoubanSubject(id: '', title: source.title, rate: '', cover: ''),
  preferredSource: source,
  searchResults: [source],
);

class _TestAdBlockService extends AdBlockService {
  _TestAdBlockService(super.ref);
  final requests = <({String url, Map<String, String> headers})>[];

  @override
  String getProxyUrl(String originalUrl, {String? referer, Map<String, String> headers = const {}}) {
    requests.add((url: originalUrl, headers: headers));
    return 'http://127.0.0.1:1234/proxy/index.m3u8';
  }
}

class _TestAdBlockEnabled extends AdBlockEnabledModel {
  _TestAdBlockEnabled(this.enabled);
  final bool enabled;

  @override
  bool build() => enabled;
}

class _TvBoxHlsProbe extends LivePlaybackService {
  _TvBoxHlsProbe([this.redirect]);

  final Uri? redirect;
  final requests = <Uri>[];

  @override
  Future<({Uri uri, LiveMediaFormat format})> resolve(Uri uri, Map<String, String> headers, {bool refresh = false}) async {
    requests.add(uri);
    return (uri: redirect ?? uri, format: LiveMediaFormat.hls);
  }
}

class _LiveConfig extends ConfigService {
  @override
  Future<List<LiveSource>> getLiveSources() async => [
    LiveSource(key: 'fixture', name: '直播测试', url: 'https://fixture.test/index.m3u'),
  ];
}

class _FixtureLiveService extends LiveService {
  _FixtureLiveService(super.ref);

  @override
  Future<List<LiveChannel>> fetchChannels(LiveSource source) async => [
    LiveChannel(name: '测试频道', url: 'https://fixture.test/channel.m3u8'),
  ];
}

class _VideoPlatform extends VideoPlayerPlatform {
  final sources = <DataSource>[];
  final seeks = <Duration>[];
  final played = <int>{};
  final playCalls = <int>[];
  final seeksWhilePlaying = <Duration>[];
  final events = <int, StreamController<VideoEvent>>{};
  final disposed = <int>{};
  bool failSeek = false;
  Completer<void>? pendingPause;
  Completer<void>? pendingSeek;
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
    disposed.add(playerId);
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
    playCalls.add(playerId);
  }

  @override
  Future<void> pause(int playerId) async {
    await pendingPause?.future;
  }
  @override
  Future<void> seekTo(int playerId, Duration position) async {
    if (failSeek) throw PlatformException(code: 'SeekUnavailable');
    seeks.add(position);
    if (played.contains(playerId)) seeksWhilePlaying.add(position);
    await pendingSeek?.future;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => position;
}
