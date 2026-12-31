import 'dart:async';

import 'package:chewie/chewie.dart';
import 'package:echotv/models/live.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/live_service.dart';
import 'package:echotv/services/player_kernel.dart';
import 'package:echotv/services/resilient_video_controller.dart';
import 'package:echotv/widgets/tv_live_overlay.dart';
import 'package:echotv/widgets/video_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  final channels = [
    LiveChannel(name: 'CCTV-1综合', url: 'https://x/1.m3u8', group: '央视频道'),
    LiveChannel(name: 'CCTV-1综合', url: 'https://x/1b.m3u8', group: '央视频道'),
    LiveChannel(name: 'CCTV-2财经', url: 'https://x/2.m3u8', group: '央视频道'),
    LiveChannel(name: '湖南卫视', url: 'https://x/3.m3u8', group: '卫视频道'),
    LiveChannel(name: '无分组台', url: 'https://x/4.m3u8'),
  ];

  group('tv live grouping', () {
    test('duplicate names are lines, numbering is per unique channel', () {
      expect(uniqueLiveChannels(channels).map((c) => c.name), [
        'CCTV-1综合',
        'CCTV-2财经',
        '湖南卫视',
        '无分组台',
      ]);
      expect(liveLineIndices(channels, channels.first), [0, 1]);
    });

    test('groups: favourites, all, then source groups with programme', () {
      final now = DateTime(2026, 12, 31, 12);
      final groups = buildTvLiveGroups(
        channels: channels,
        current: channels[2],
        guide: {
          'CCTV-2财经': [
            LiveProgramme(
              '正点财经',
              now.subtract(const Duration(minutes: 10)),
              now.add(const Duration(minutes: 20)),
            ),
          ],
        },
        favoriteNames: {'湖南卫视'},
        now: now,
      );
      expect(groups.map((g) => g.name), ['收藏频道', '全部频道', '央视频道', '卫视频道']);
      final all = groups[1].channels;
      expect(all.map((c) => c.numberLabel), ['0001', '0002', '0003', '0004']);
      expect(all[1].selected, isTrue);
      expect(all[1].programme, '正点财经');
      expect(groups[0].channels.single.favorite, isTrue);
      // Ungrouped channel only under 全部.
      expect(groups[2].channels.map((c) => c.name), ['CCTV-1综合', 'CCTV-2财经']);
    });
  });

  group('tv live remote', () {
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

    Future<({List<int> zaps, List<int> picks, List<String> menu})> showLive(
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]),
      );
      final zaps = <int>[];
      final picks = <int>[];
      final menu = <String>[];
      var current = 0;
      var favorite = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
            androidTvProvider.overrideWith((ref) => true),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => EchoVideoPlayer(
                  title: channels[current].name,
                  url: channels[current].url,
                  isLive: true,
                  onChannelChange: (delta) {
                    zaps.add(delta);
                    final unique = uniqueLiveChannels(channels);
                    final index = unique.indexWhere(
                      (c) => c.name == channels[current].name,
                    );
                    final next = unique[(index + delta) % unique.length];
                    setState(() => current = channels.indexOf(next));
                    return next.name;
                  },
                  tvLiveConfig: () => TvLiveConfig(
                    groups: buildTvLiveGroups(
                      channels: channels,
                      current: channels[current],
                      guide: const {},
                      favoriteNames: favorite ? {channels[current].name} : {},
                    ),
                    currentLabel: channels[current].name,
                    onChannelSelected: (index) {
                      picks.add(index);
                      setState(() => current = index);
                    },
                    sourceNames: const ['源A', '源B'],
                    onSourceSelected: (i) => menu.add('source$i'),
                    lineCount: liveLineIndices(
                      channels,
                      channels[current],
                    ).length,
                    onLineSelected: (i) => menu.add('line$i'),
                    kernelLabels: const ['ExoPlayer', 'MPV'],
                    onKernelSelected: (i) => menu.add('kernel$i'),
                    currentFavorite: favorite,
                    onToggleFavorite: () =>
                        setState(() => favorite = !favorite),
                    onToggleZapDirection: () => menu.add('zapdir'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      video.ready(0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      return (zaps: zaps, picks: picks, menu: menu);
    }

    Future<void> readyNewStream(WidgetTester tester) async {
      await tester.pump();
      final id = video.sources.length - 1;
      if (id >= 0 && !video.events[id]!.isClosed) video.ready(id);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('preview: up/down zaps, right opens list, pick switches', (
      tester,
    ) async {
      final log = await showLive(tester);
      // Preview hint strip, no control bar over the picture.
      expect(find.textContaining('上下换台'), findsOneWidget);
      // No whole-picture focus frame on the immersive live page.
      expect(find.byKey(const ValueKey('tv-player-focus-frame')), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);
      await readyNewStream(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(log.zaps, [1, -1]);
      await readyNewStream(tester);

      // Right opens the Migu-style overlay on the playing channel.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('全部频道'), findsOneWidget);
      expect(find.text('央视频道'), findsOneWidget);
      expect(find.text('0001'), findsWidgets);

      // Down + confirm switches channel and closes the overlay.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(log.picks, [2]); // CCTV-2财经 flat index
      expect(find.text('全部频道'), findsNothing);
      await readyNewStream(tester);

      // Confirm on the picture opens the list too (immersive).
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('全部频道'), findsOneWidget);
      // Left moves the strong highlight to the 一级分类 column;
      // up/down there switches category, right returns to channels.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      // Back closes without switching.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('全部频道'), findsNothing);
      expect(log.picks, [2]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('menu key opens live settings with source/line/kernel', (
      tester,
    ) async {
      final log = await showLive(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('直播设置'), findsOneWidget);
      expect(find.text('直播源'), findsOneWidget);
      expect(find.text('线路'), findsOneWidget);
      expect(find.text('画面反转'), findsOneWidget);
      expect(find.text('播放器内核'), findsOneWidget);
      expect(find.text('收藏当前频道'), findsOneWidget);
      expect(find.text('上下换台方向'), findsOneWidget);

      // First item （直播源） is focused; confirm opens its submenu.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('源B'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(log.menu, ['source1']);
      expect(find.text('直播设置'), findsOneWidget);

      // Back closes the menu, picture keeps the remote.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('直播设置'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('left opens channel list, back returns keys to picture', (
      tester,
    ) async {
      final log = await showLive(tester);
      // Entering 直播 lands on the picture: down zaps immediately.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);
      await readyNewStream(tester);

      // Left on the picture opens the channel list (immersive:
      // no sidebar beside the picture any more); down there moves
      // the list cursor, it must not zap.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('全部频道'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);

      // Back closes the list; the picture keeps the remote.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('全部频道'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1, 1]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('fullscreen: confirm opens list, up/down zaps', (tester) async {
      final log = await showLive(tester);
      final controller = tester
          .widget<ChewieControllerProvider>(
            find.byType(ChewieControllerProvider),
          )
          .controller;
      controller.enterFullScreen();
      await tester.pumpAndSettle();
      expect(controller.isFullScreen, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);
      await readyNewStream(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('全部频道'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('全部频道'), findsNothing);
      expect(controller.isFullScreen, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('back asks before leaving live, cancel keeps watching', (
      tester,
    ) async {
      final log = await showLive(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('退出直播？'), findsOneWidget);
      expect(find.text('继续看'), findsOneWidget);
      // Default focus is 继续看: confirm stays.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('退出直播？'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('dead channel error state: zap/menu/confirm still work', (
      tester,
    ) async {
      final log = await showLive(tester);
      Future<void> failUntilError() async {
        // Live HLS first falls back from the ad-filter proxy to a
        // direct reopen; only the second failure surfaces.
        for (var round = 0; round < 4; round++) {
          video.fail(video.sources.length - 1);
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 500));
            if (find.text('播放出错').evaluate().isNotEmpty) return;
          }
          await readyNewStream(tester);
        }
      }

      await failUntilError();
      expect(find.text('播放出错'), findsOneWidget);
      // Up/down zaps away from the dead channel.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(log.zaps, [1]);
      await readyNewStream(tester);
      // Menu still opens live settings from the error picture.
      await failUntilError();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('直播设置'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('直播设置'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('builtin live subscription', () {
    test('shortcut code recognition', () {
      expect(isBuiltinLiveUrl('3333'), isTrue);
      expect(isBuiltinLiveUrl(' 3333 '), isTrue);
      expect(isBuiltinLiveUrl(builtinLiveUrl), isTrue);
      expect(isBuiltinLiveUrl('https://example.com/live.m3u'), isFalse);
    });

    test('tv live kernel defaults to MPV, manual choice wins', () {
      expect(
        effectiveTvLiveKernel(
          current: PlayerKernel.exoplayer,
          hasManualChoice: false,
        ),
        PlayerKernel.mpv,
      );
      expect(
        effectiveTvLiveKernel(
          current: PlayerKernel.exoplayer,
          hasManualChoice: true,
        ),
        PlayerKernel.exoplayer,
      );
    });

    test('bundled channel list parses offline with groups', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final content = await rootBundle.loadString(builtinLiveAsset);
      final channels = LiveService.parseLiveChannels(
        content,
        Uri.parse('https://live.fanmingming.com/tv/m3u/itv.m3u'),
      );
      expect(channels.length, greaterThan(100));
      expect(channels.map((c) => c.group), contains('央视'));
      expect(channels.map((c) => c.group), contains('卫视'));
      expect(channels.every((c) => c.url.startsWith('http')), isTrue);
      // Carrier IPTV lines answer 403 off their own network, so
      // the first line of the first channel must be a general
      // public line (verified playable), with carrier lines kept
      // as alternates further down the same channel.
      expect(channels.first.name, 'CCTV 1');
      expect(channels.first.url, isNot(contains('cmvideo.cn')));
      expect(
        channels.where((c) => c.name == 'CCTV 1').length,
        greaterThan(2),
      );
    });

    test('playback error names the HTTP status for screenshots', () {
      expect(
        describePlaybackError('Failed to open stream: HTTP 403 Forbidden'),
        contains('403'),
      );
      expect(
        describePlaybackError('mpv error: status code 503'),
        contains('503'),
      );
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
  final events = <int, StreamController<VideoEvent>>{};

  void ready(int id) {
    if (id < 0 || id >= sources.length) return;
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
      PlatformException(code: 'VideoError', message: 'dead stream'),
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
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
}
