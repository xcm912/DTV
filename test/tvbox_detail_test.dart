import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/tvbox.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> show(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tvBoxServiceProvider.overrideWith(_FixtureTvBox.new),
          doubanServiceProvider.overrideWith(_FixtureDouban.new),
        ],
        child: MaterialApp(theme: ThemeData(splashFactory: NoSplash.splashFactory), home: page),
      ),
    );
    await tester.pump();
  }

  testWidgets('a homepage detail can discover an enabled TVBox-only result', (
    tester,
  ) async {
    await show(
      tester,
      VideoDetailPage(
        subject: DoubanSubject(id: '', title: '测试影片', rate: '', cover: ''),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await tester.tap(find.text('源站'));
    await tester.pumpAndSettle();
    expect(find.text('测试 TVBox 站'), findsWidgets);
    await tester.tap(find.text('选集'));
    await tester.pumpAndSettle();
    expect(find.text('自建线路'), findsOneWidget);
    expect(find.text('备用线路'), findsOneWidget);
    expect(find.text('自建第 1 集'), findsOneWidget);
    expect(find.text('备用第 1 集'), findsNothing);
    await tester.tap(find.text('备用线路'));
    await tester.pumpAndSettle();
    expect(find.text('备用第 1 集'), findsOneWidget);
    expect(find.text('自建第 1 集'), findsNothing);
  });

  testWidgets('TVBox station entries share a poster row', (tester) async {
    await show(tester, const TvBoxBrowsePage(source: _source));
    await tester.pumpAndSettle();
    expect(find.byType(MovieCard), findsNWidgets(2));
    final first = tester.getTopLeft(find.byType(MovieCard).first);
    final second = tester.getTopLeft(find.byType(MovieCard).last);
    expect(first.dy, second.dy);
    expect(second.dx, greaterThan(first.dx));
  });
}

const _source = TvBoxSource('local', '测试 TVBox 站', 'fixture.py', true);

class _FixtureDouban extends DoubanService {
  _FixtureDouban(super.ref);

  @override
  Future<List<DoubanSubject>> search(String query) async => [];
}

class _FixtureTvBox extends TvBoxService {
  _FixtureTvBox(super.ref);

  @override
  Future<List<TvBoxSource>> sources() async => [_source];

  @override
  Future<TvBoxPlayback> resolve(
    TvBoxSource source,
    String flag,
    String id,
  ) async {
    throw const FormatException('离线测试');
  }

  @override
  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) async {
    return switch (operation) {
      'home' => {
        'class': [
          {'type_id': '1', 'type_name': '剧集'},
        ],
      },
      'search' => {
        'list': [
          {'vod_id': 'show', 'vod_name': '测试影片'},
        ],
      },
      'recommend' => {
        'list': [
          {'vod_id': 'show', 'vod_name': '测试影片'},
          {'vod_id': 'other', 'vod_name': '另一部影片'},
        ],
      },
      'detail' => {
        'list': [
          {
            'vod_id': 'show',
            'vod_name': '测试影片',
            'vod_play_from': r'自建线路$$$备用线路',
            'vod_play_url': r'自建第 1 集$a#自建第 2 集$b$$$备用第 1 集$c',
          },
        ],
      },
      _ => {},
    };
  }
}
