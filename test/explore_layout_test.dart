import 'package:echotv/models/movie.dart';
import 'package:echotv/pages/explore.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/widgets/cover_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('all category grids use homepage poster sizes in the content pane', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    for (final (width, sidebarWidth, posterWidth, columns) in [
      (1280.0, 220.0, 118.0, 7),
      (1536.0, 220.0, 118.0, 9),
      (320.0, 0.0, 104.0, 2),
    ]) {
      tester.view.physicalSize = Size(width, 780);
      for (final (type, title) in [
        ('movie', '电影'), ('tv', '剧集'), ('anime', '动漫'), ('show', '综艺'),
      ]) {
        final page = ExplorePage(key: ValueKey(type), title: title, type: type);
        await tester.pumpWidget(ProviderScope(
          overrides: [doubanServiceProvider.overrideWith(_FixtureCatalog.new)],
          child: MaterialApp(
            home: Row(children: [SizedBox(width: sidebarWidth), Expanded(child: page)]),
          ),
        ));
        await tester.pumpAndSettle();
        final posters = find.byType(CoverImage);
        final first = tester.getRect(posters.first);
        final lastInRow = tester.getRect(posters.at(columns - 1));
        final nextRow = tester.getRect(posters.at(columns));
        expect(first.width, closeTo(posterWidth, .01), reason: '$type at $width');
        expect(first.height, closeTo(posterWidth * 1.5, .01));
        expect(lastInRow.top, first.top);
        expect(nextRow.left, first.left);
        expect(nextRow.top, greaterThan(first.bottom));
        expect(tester.takeException(), isNull);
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
  Future<List<DoubanSubject>> getRexxarList(
    String kind, String category, String type, {int pageStart = 0, int count = 24}
  ) async => _page(pageStart);

  @override
  Future<List<DoubanSubject>> getRecommendList(
    String kind, Map<String, String> filters, {int pageStart = 0}
  ) async => _page(pageStart);
}
