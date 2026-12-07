import 'dart:async';

import 'package:echotv/core/theme.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/search.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/providers/settings_provider.dart';
import 'package:echotv/services/catpaw_service.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/services/web_source_discovery.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_SearchCatPaw> showSearch(
    WidgetTester tester, {
    bool brokenPython = false,
  }) async {
    late _SearchCatPaw service;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          androidTvProvider.overrideWith((ref) async => false),
          configServiceProvider.overrideWithValue(_EmptyConfig()),
          tvBoxServiceProvider.overrideWith(
            (ref) => _EmptyPython(ref, brokenPython),
          ),
          hikerSourcesProvider.overrideWith((ref) async => []),
          webSourcesProvider.overrideWith((ref) async => []),
          catPawServiceProvider.overrideWith(
            (ref) => service = _SearchCatPaw(ref),
          ),
        ],
        child: MaterialApp(
          theme: ZenTheme.lightTheme(),
          home: const SearchPage(),
        ),
      ),
    );
    await tester.pump();
    return service;
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets(
    'CatPaw-only frontend search displays ID-only results and opens CatPaw details',
    (tester) async {
      final service = await showSearch(tester);
      await search(tester, '猫爪电影');
      expect(find.byType(MovieCard), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(MovieCard),
          matching: find.text('猫爪电影'),
        ),
        findsOneWidget,
      );
      expect(find.text('未配置有效视频源'), findsNothing);
      expect(service.calls, ['fast:猫爪电影', 'slow:猫爪电影', 'failed:猫爪电影']);
      expect(
        service.calls.any((call) => call.startsWith('disabled:')),
        isFalse,
      );

      service.slow.complete({'list': []});
      await tester.pump();
      await tester.tap(find.byType(MovieCard));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final page = tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
      expect(page.preferredSource?.isCatPaw, isTrue);
      expect(page.searchResults.single.id, 'opaque-search-id');
      expect(service.details, ['fast:opaque-search-id']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a broken Python source list does not prevent CatPaw results', (
    tester,
  ) async {
    final service = await showSearch(tester, brokenPython: true);
    await search(tester, '猫爪电影');
    expect(find.byType(MovieCard), findsOneWidget);
    expect(tester.takeException(), isNull);
    service.slow.complete({'list': []});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'changing and clearing the query discards replies from the old search',
    (tester) async {
      final service = await showSearch(tester);
      await search(tester, '旧电影');
      await search(tester, '新电影');
      service.slow.complete({
        'list': [
          {'vod_id': 'late', 'vod_name': '旧电影迟到结果'},
        ],
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('旧电影'), findsNothing);
      expect(find.text('旧电影迟到结果'), findsNothing);
      expect(
        find.descendant(of: find.byType(MovieCard), matching: find.text('新电影')),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(find.byType(MovieCard), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('grouped frontend results retain the CatPaw source name', (
    tester,
  ) async {
    final service = await showSearch(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SearchPage)),
    );
    container.read(aggregateSearchProvider.notifier).setEnabled(false);
    await search(tester, '电影');
    expect(find.text('猫爪验证源'), findsOneWidget);
    expect(find.text('1 个结果'), findsOneWidget);
    service.slow.complete({'list': []});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'a full Python queue cannot hold CatPaw searches or discard late CatPaw replies',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final python = Completer<List<VideoDetail>>();
      final late = Completer<List<VideoDetail>>();
      final batches = <List<VideoDetail>>[];
      final done = container
          .read(cmsServiceProvider)
          .searchAllStream(
            [],
            '电影',
            extraSources: List.generate(
              20,
              (_) =>
                  () => python.future,
            ),
            catPawSources: [
              () async => [_video('fast')],
              () => late.future,
              () async => throw const FormatException('上游暂不可用'),
            ],
          )
          .forEach(batches.add);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(batches.single.single.id, 'fast');
      await tester.pump(const Duration(seconds: 15));
      late.complete([_video('late')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(batches.last.map((video) => video.id), ['fast', 'late']);
      python.complete([]);
      await tester.pump();
      await done;
    },
  );
}

VideoDetail _video(String id) => VideoDetail(
  id: id,
  title: '电影',
  poster: '',
  source: id,
  sourceName: '猫爪验证源',
  playGroups: [],
  isCatPaw: true,
);

class _EmptyConfig extends ConfigService {
  @override
  Future<List<SiteConfig>> getSites() async => [];
}

class _EmptyPython extends TvBoxService {
  _EmptyPython(super.ref, this.broken);
  final bool broken;
  @override
  Future<List<TvBoxSource>> sources() async {
    if (broken) throw const FormatException('无效的 Python 源配置');
    return [];
  }

  @override
  Future<void> warmUp() async {}
}

class _SearchCatPaw extends CatPawService {
  _SearchCatPaw(super.ref);
  final calls = <String>[];
  final details = <String>[];
  final slow = Completer<Map<String, dynamic>>();
  @override
  Future<List<CatPawSource>> sources() async => const [
    CatPawSource('fast', '猫爪验证源', 'fast.js', true),
    CatPawSource('slow', '慢源', 'slow.js', true),
    CatPawSource('failed', '失败源', 'failed.js', true),
    CatPawSource('disabled', '停用源', 'disabled.js', false),
  ];
  @override
  Future<void> warmUp() async {}
  @override
  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) async {
    if (operation == 'detail') {
      details.add('${source.id}:${(args.single as List).single}');
      return {'list': []};
    }
    calls.add('${source.id}:${args.first}');
    if (source.id == 'slow') {
      final result = await slow.future;
      return args.first == '旧电影' ? result : {'list': []};
    }
    if (source.id == 'failed') throw const FormatException('上游请求失败');
    return {
      'list': [
        {'vod_id': 'opaque-search-id', 'vod_name': args.first},
      ],
    };
  }
}
