import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:echotv/core/theme.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/widgets/edit_dialog.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  group('resolveTvMode', () {
    bool resolve({
      bool native = false,
      TargetPlatform platform = TargetPlatform.android,
      Size viewport = const Size(1280, 720),
    }) => resolveTvMode(
      nativeDetected: native,
      platform: platform,
      viewport: viewport,
    );

    test('native detection always wins', () {
      expect(resolve(native: true, viewport: const Size(640, 360)), isTrue);
    });

    test('undetected 16:9 Android box falls back to TV', () {
      expect(resolve(), isTrue);
      expect(resolve(viewport: const Size(1920, 1080)), isTrue);
    });

    test('phone landscape and tablets are not TVs', () {
      expect(resolve(viewport: const Size(800, 360)), isFalse);
      expect(resolve(viewport: const Size(1280, 800)), isFalse);
      expect(resolve(viewport: const Size(1024, 768)), isFalse);
    });

    test('desktop is never reclassified', () {
      expect(resolve(platform: TargetPlatform.windows), isFalse);
      expect(resolve(platform: TargetPlatform.iOS), isFalse);
    });
  });

  testWidgets('remote focus ring contrasts with monochrome selection', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    // Programmatic focus only shows the ring in traditional highlight
    // mode, which is what a remote D-pad produces.
    final previousStrategy = FocusManager.instance.highlightStrategy;
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy = previousStrategy,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp(
        theme: ZenTheme.darkTheme(tvFocus: true)
            .copyWith(platform: TargetPlatform.android),
        home: Scaffold(
          body: RemoteAction(
            focusNode: node,
            onActivate: () {},
            child: Container(
              width: 120,
              height: 40,
              color: Colors.white, // selected sidebar item background
              child: const Text('首页'),
            ),
          ),
        ),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    // The child Container adds its own borderless DecoratedBox; pick
    // the RemoteAction ring (the one carrying a border).
    final box = tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byType(RemoteAction),
            matching: find.byType(DecoratedBox),
          ),
        )
        .firstWhere(
          (box) => (box.decoration as BoxDecoration).border != null,
        );
    final border = (box.decoration as BoxDecoration).border as Border;
    expect(border.top.color, RemoteAction.focusBorderColor);
    expect(border.top.color, isNot(Colors.white));
    expect(border.top.color, isNot(Colors.black));
    expect(ZenTheme.darkTheme().focusColor, isNot(Colors.transparent));
    expect(ZenTheme.lightTheme().focusColor, isNot(Colors.transparent));
  });

  group('player remote', () {
    late _VideoPlatform video;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      final previous = VideoPlayerPlatform.instance;
      video = _VideoPlatform();
      VideoPlayerPlatform.instance = video;
      addTearDown(() => VideoPlayerPlatform.instance = previous);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('dtv/iduanju_device');
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });

    Future<ChewieController> showFullscreenPlayer(
      WidgetTester tester, {
      bool isLive = false,
      String? Function(int delta)? onChannelChange,
    }) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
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
                title: isLive ? 'CCTV-1' : '遥控测试',
                url: 'https://fixture.test/movie.mp4',
                isLive: isLive,
                onChannelChange: onChannelChange,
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
          .widget<ChewieControllerProvider>(
            find.byType(ChewieControllerProvider),
          )
          .controller;
      controller.enterFullScreen();
      await tester.pumpAndSettle();
      expect(controller.isFullScreen, isTrue);
      return controller;
    }

    testWidgets('TV fullscreen arrows seek, hold accelerates, media keys work', (
      tester,
    ) async {
      final controller = await showFullscreenPlayer(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(video.seeks, [const Duration(seconds: 10)]);

      // Holding right: repeats grow the step beyond 10s.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(video.seeks.last, greaterThan(const Duration(seconds: 80)));
      expect(find.text('+30s'), findsOneWidget);

      // Position is 120s after the hold (10 + 10 + 10*4 + 30*2);
      // one left press steps back exactly 10s.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(video.seeks.last, const Duration(seconds: 110));
      expect(find.text('-10s'), findsOneWidget);

      final pausesBefore = video.pauseCalls;
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump();
      expect(video.pauseCalls, pausesBefore + 1);

      await tester.sendKeyEvent(LogicalKeyboardKey.mediaFastForward);
      await tester.pump();
      expect(find.text('+10s'), findsOneWidget);

      expect(controller.isFullScreen, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('hidden controls are out of the focus tree, seek still works', (
      tester,
    ) async {
      await showFullscreenPlayer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(video.seeks, hasLength(1));

      // Let the control bar auto-hide.
      await tester.pump(const Duration(seconds: 4));
      final excluded = tester
          .widgetList<ExcludeFocus>(find.byType(ExcludeFocus))
          .where((widget) => widget.excluding);
      expect(excluded, isNotEmpty);
      // Focus is parked on the player root, not an invisible button.
      final primary = FocusManager.instance.primaryFocus;
      expect(primary, isNotNull);
      expect(primary!.rect.width, greaterThan(1000));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(video.seeks, hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('menu opens settings, back closes overlay before fullscreen', (
      tester,
    ) async {
      final controller = await showFullscreenPlayer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('播放设置'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('播放设置'), findsNothing);
      expect(controller.isFullScreen, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(controller.isFullScreen, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('player settings offer kernel switch, remote reachable', (
      tester,
    ) async {
      await showFullscreenPlayer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('播放设置'), findsOneWidget);
      expect(find.text('切换播放器'), findsOneWidget);
      // Down the settings list to 切换播放器 (after 画面比例 /
      // 播放信息 / 显示信息栏), open its submenu by remote.
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('ExoPlayer'), findsWidgets);
      expect(find.text('MPV'), findsOneWidget);
      // Back returns to the main settings layer, not fullscreen exit.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('播放设置'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('ordinary video settings also offer kernel switch', (
      tester,
    ) async {
      // Jason: every video playback scene gets 切换播放器 in the
      // player settings, not only WebDAV.
      await showFullscreenPlayer(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('播放设置'), findsOneWidget);
      expect(find.text('切换播放器'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('fullscreen live up/down and channel keys change channel', (
      tester,
    ) async {
      final deltas = <int>[];
      await showFullscreenPlayer(
        tester,
        isLive: true,
        onChannelChange: (delta) {
          deltas.add(delta);
          return delta > 0 ? 'CCTV-2' : 'CCTV-1';
        },
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(deltas, [1]);
      expect(find.text('CCTV-2'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(deltas, [1, -1]);

      await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
      await tester.pump();
      expect(deltas, [1, -1, 1]);

      await tester.sendKeyEvent(LogicalKeyboardKey.channelDown);
      await tester.pump();
      expect(deltas, [1, -1, 1, -1]);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('shell back returns home, then needs a second press to exit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      initialLocation: '/movies',
      routes: [
        ShellRoute(
          builder: (_, state, child) =>
              MainLayout(currentPath: state.matchedLocation, child: child),
          routes: [
            GoRoute(path: '/', builder: (_, _) => const Text('home-page')),
            GoRoute(
              path: '/movies',
              builder: (_, _) => const Text('movies-page'),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp.router(
          theme: ThemeData(platform: TargetPlatform.android),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('movies-page'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('home-page'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('再按一次返回退出 DTV'), findsOneWidget);
    expect(find.text('home-page'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('edit dialog first focus skips the text field on TV', (
    tester,
  ) async {
    final fieldFocus = FocusNode();
    addTearDown(fieldFocus.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => EditDialog(
                  title: const Text('编辑'),
                  content: TextField(focusNode: fieldFocus),
                  actions: [
                    ZenButton(onPressed: () {}, child: const Text('确定')),
                  ],
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(fieldFocus.hasFocus, isFalse,
        reason: 'field first focus pops keyboard and traps D-pad');
    expect(Focus.of(tester.element(find.text('确定'))).hasPrimaryFocus,
        isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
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
  final seeks = <Duration>[];
  final events = <int, StreamController<VideoEvent>>{};
  int pauseCalls = 0;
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
  Future<void> pause(int playerId) async {
    pauseCalls++;
  }

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    this.position = position;
  }

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<Duration> getPosition(int playerId) async => position;
}
