import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/pages/explore.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/widgets/cover_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (type, title) in [
    ('movie', '电影'), ('tv', '剧集'), ('anime', '动漫'), ('show', '综艺'),
  ]) {
    testWidgets('$title loads each page at the actual returned offset', (tester) async {
      final requests = <int>[];
      final dio = _catalogTransport(requests);
      await _showCatalog(tester, type, title, dio);
      expect(requests, [0, 20]);

      _scrollToEnd(tester);
      await tester.pumpAndSettle();
      expect(requests, [0, 20, 40]);

      _scrollToEnd(tester);
      await tester.pumpAndSettle();
      expect(find.text('影片 46'), findsOneWidget);
      expect(find.text('已加载全部内容'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(requests, [0, 20, 40]);
    });
  }

  testWidgets('a failed page leaves the existing list and retries the same offset', (tester) async {
    final requests = <int>[];
    await _showCatalog(tester, 'movie', '电影', _catalogTransport(requests, failNext: true));
    expect(find.text('影片 0'), findsOneWidget);
    _scrollToEnd(tester);
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.text('加载下一页失败，点击重试'));
    await tester.pumpAndSettle();
    expect(requests, [0, 20, 20]);
  });

  testWidgets('one repeated page does not stop later unique results', (tester) async {
    final requests = <int>[];
    await _showCatalog(tester, 'tv', '剧集', _catalogTransport(requests, repeatSecond: true));
    expect(requests, [0, 20, 40]);
    _scrollToEnd(tester);
    await tester.pumpAndSettle();
    expect(find.text('影片 46'), findsOneWidget);
    expect(find.text('已加载全部内容'), findsOneWidget);
  });

  testWidgets('all category grids use homepage poster sizes in the content pane', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    for (final (platform, viewport, sidebarWidth, posterWidth, columns) in [
      (TargetPlatform.windows, const Size(1280, 720), 220.0, 118.0, 7),
      (TargetPlatform.macOS, const Size(1536, 780), 220.0, 118.0, 9),
      (TargetPlatform.iOS, const Size(320, 420), 0.0, 104.0, 2),
    ]) {
      tester.view.physicalSize = viewport;
      for (final (type, title) in [
        ('movie', '电影'), ('tv', '剧集'), ('anime', '动漫'), ('show', '综艺'),
      ]) {
        final page = ExplorePage(key: ValueKey(type), title: title, type: type);
        await tester.pumpWidget(ProviderScope(
          overrides: [doubanServiceProvider.overrideWith(_FixtureCatalog.new)],
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: Row(children: [SizedBox(width: sidebarWidth), Expanded(child: page)]),
          ),
        ));
        await tester.pumpAndSettle();
        final scenario = '$title on $platform at $viewport';
        expect(tester.takeException(), isNull, reason: scenario);

        final grid = find.descendant(
          of: find.byWidget(page),
          matching: find.byType(SliverGrid),
        );
        expect(grid, findsOneWidget, reason: scenario);
        final renderGrid = tester.renderObject<RenderSliverGrid>(grid);
        final layout = renderGrid.gridDelegate.getLayout(renderGrid.constraints);
        final firstCell = layout.getGeometryForChildIndex(0);
        final lastInRow = layout.getGeometryForChildIndex(columns - 1);
        final nextRow = layout.getGeometryForChildIndex(columns);
        // The next row can be outside the sliver's viewport and cache.
        expect(lastInRow.scrollOffset, closeTo(firstCell.scrollOffset, .01), reason: scenario);
        expect(nextRow.crossAxisOffset, closeTo(firstCell.crossAxisOffset, .01), reason: scenario);
        expect(nextRow.scrollOffset, greaterThan(firstCell.scrollOffset + firstCell.mainAxisExtent), reason: scenario);

        final firstPoster = find.descendant(of: grid, matching: find.byType(CoverImage)).first;
        expect(firstPoster, findsOneWidget, reason: scenario);
        final first = tester.getSize(firstPoster);
        expect(first.width, closeTo(posterWidth, .01), reason: scenario);
        expect(first.height, closeTo(posterWidth * 1.5, .01), reason: scenario);
      }
    }
  });
}

class _FixtureCatalog extends DoubanService {
  _FixtureCatalog(super.ref);

  List<DoubanSubject> _page(int start) => start > 0 ? [] : [
    for (var i = 0; i < 24; i++)
      DoubanSubject(id: '$i', title: '影片 $i', rate: '8.0', cover: ''),
  ];

  @override
  Future<DoubanCatalogPage> getRexxarPage(
    String kind, String category, String type, {int pageStart = 0, int count = 24}
  ) async => (items: _page(pageStart), nextStart: null);

  @override
  Future<DoubanCatalogPage> getRecommendPage(
    String kind, Map<String, String> filters, {int pageStart = 0}
  ) async => (items: _page(pageStart), nextStart: null);
}

class _DirectCatalog extends DoubanService {
  _DirectCatalog(super.ref, {required super.dio});

  @override
  Future<String> getDoubanBase(String subdomain) async => 'https://m.douban.com';
}

Future<void> _showCatalog(WidgetTester tester, String type, String title, Dio dio) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [doubanServiceProvider.overrideWith((ref) => _DirectCatalog(ref, dio: dio))],
    child: MaterialApp(home: ExplorePage(title: title, type: type)),
  ));
  await tester.pumpAndSettle();
}

void _scrollToEnd(WidgetTester tester) {
  final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
  scroll.jumpTo(scroll.position.maxScrollExtent);
}

Dio _catalogTransport(List<int> requested, {
  bool failNext = false,
  bool repeatSecond = false,
}) {
  return Dio()..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    final start = options.queryParameters['start'] as int;
    requested.add(start);
    if (start == 20 && failNext) {
      failNext = false;
      handler.reject(DioException.connectionError(
        requestOptions: options, reason: 'Temporary connection failure',
      ));
      return;
    }
    final first = start == 20 && repeatSecond ? 0 : start;
    handler.resolve(Response(
      requestOptions: options,
      data: {
        'total': 47,
        'items': [
          for (var i = first; i < first + 20 && i < 47; i++)
            {'id': '$i', 'title': '影片 $i', 'type': 'movie'},
        ],
      },
    ));
  }));
}
