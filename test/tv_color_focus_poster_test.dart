import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/explore.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/ad_block_service.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:echotv/widgets/cover_image.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Count strong focus rings (bright blue, thick) anywhere in tree.
int _strongRings(WidgetTester tester) {
  var count = 0;
  for (final e in find.byType(DecoratedBox).evaluate()) {
    final deco = (e.widget as DecoratedBox).decoration;
    if (deco is BoxDecoration &&
        deco.border != null &&
        deco.border!.top.color == RemoteAction.focusBorderColor &&
        deco.border!.top.width >= 2.5) {
      count++;
    }
  }
  return count;
}

BoxDecoration _chipDeco(WidgetTester tester, Finder text) {
  final container = tester.widget<Container>(
    find.ancestor(of: text, matching: find.byType(Container)).first,
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  late _VideoPlatform video;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'DTV',
      packageName: 'com.hoowhoami.echotv',
      version: '1.1.32',
      buildNumber: '62',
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

  Future<void> pumpDetail(WidgetTester tester) async {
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
          androidTvProvider.overrideWith((ref) => true),
          adBlockServiceProvider.overrideWith(_TestAdBlockService.new),
          videoQualityServiceProvider.overrideWithValue(_FixtureQuality()),
        ],
        child: MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.android,
            splashFactory: NoSplash.splashFactory,
          ),
          home: VideoDetailPage(
            subject: DoubanSubject(
              id: '',
              title: '测试影片',
              rate: '8.8',
              cover: '',
              year: '2026',
              description: '简介。' * 12,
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

  testWidgets('TV detail backdrop scrim is neutral, not blue-tinted',
      (tester) async {
    await pumpDetail(tester);
    final scrim = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('tv-detail-neutral-scrim')),
    );
    final gradient =
        (scrim.decoration as BoxDecoration).gradient! as LinearGradient;
    for (final color in gradient.colors) {
      expect(color.r, color.g, reason: '遮罩颜色中性无蓝偏');
      expect(color.g, color.b, reason: '遮罩颜色中性无蓝偏');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'selected chips are quiet; exactly one strong focus ring shows',
      (tester) async {
    await pumpDetail(tester);
    // Current source / current episode / autoplay-on must not wear
    // the bright focus blue.
    for (final text in [
      find.textContaining('源站1'),
      find.text('第1集'),
      find.textContaining('自动连播'),
    ]) {
      final deco = _chipDeco(tester, text);
      expect(deco.border!.top.color, isNot(RemoteAction.focusBorderColor),
          reason: '选中态不用亮蓝边框');
      expect(deco.border!.top.width, lessThan(2));
    }
    // Move focus down into the source row: one strong ring only.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(_strongRings(tester), 1, reason: '同一时刻只有一个强焦点框');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(_strongRings(tester), 1, reason: '移动后仍只有一个强焦点框');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('RemoteAction ring does not stick when its node changes',
      (tester) async {
    final nodeA = FocusNode();
    final nodeB = FocusNode();
    addTearDown(nodeA.dispose);
    addTearDown(nodeB.dispose);
    Widget app(FocusNode node) => ProviderScope(
          overrides: [androidTvProvider.overrideWith((ref) => true)],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Scaffold(
              body: RemoteAction(
                focusNode: node,
                onActivate: () {},
                child: const SizedBox(width: 120, height: 48),
              ),
            ),
          ),
        );
    await tester.pumpWidget(app(nodeA));
    nodeA.requestFocus();
    await tester.pump();
    expect(_strongRings(tester), 1);
    // Same slot reused for another row (reorder/refilter).
    await tester.pumpWidget(app(nodeB));
    await tester.pump();
    expect(_strongRings(tester), 0, reason: '旧行焦点环不残留');
  });

  for (final (size, sidebar) in [
    (const Size(960, 540), 165.0),
    (const Size(1280, 720), 220.0),
    (const Size(1920, 1080), 220.0),
    (const Size(3840, 2160), 220.0),
  ]) {
    testWidgets(
        'TV poster wall fills the pane at ${size.width.toInt()} wide',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidTvProvider.overrideWith((ref) => true),
            doubanServiceProvider.overrideWith(_FixtureCatalog.new),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            home: Row(children: [
              SizedBox(width: sidebar),
              const Expanded(
                child: ExplorePage(title: '电影', type: 'movie'),
              ),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final posters = find.byType(CoverImage);
      expect(posters, findsWidgets);
      final first = tester.getRect(posters.first);
      // Bigger than the old fixed 118 poster.
      expect(first.width, greaterThan(130), reason: 'TV 海报加大');
      // First row reaches the right gutter: no empty strip.
      var rowRight = first.right;
      for (final e in posters.evaluate()) {
        final rect = tester.getRect(find.byWidget(e.widget));
        if ((rect.top - first.top).abs() < 1 && rect.right > rowRight) {
          rowRight = rect.right;
        }
      }
      expect(rowRight, closeTo(size.width - 24, 1.5),
          reason: '海报墙铺满右侧');
      expect(first.left, closeTo(sidebar + 24, 1.5));
    });
  }
}

class _FixtureCatalog extends DoubanService {
  _FixtureCatalog(super.ref);

  List<DoubanSubject> _page(int start) => start > 0
      ? []
      : [
          for (var i = 0; i < 24; i++)
            DoubanSubject(id: '$i', title: '影片 $i', rate: '8.0', cover: ''),
        ];

  @override
  Future<DoubanCatalogPage> getRexxarPage(
    String kind,
    String category,
    String type, {
    int pageStart = 0,
    int count = 30,
  }) async =>
      (items: _page(pageStart), nextStart: null);

  @override
  Future<DoubanCatalogPage> getRecommendPage(
    String kind,
    Map<String, String> filters, {
    int pageStart = 0,
  }) async =>
      (items: _page(pageStart), nextStart: null);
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
  }) =>
      'http://127.0.0.1:1234/proxy/index.m3u8';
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
