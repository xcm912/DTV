import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:echotv/models/movie.dart';
import 'package:echotv/services/douban_explore_filters.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/widgets/douban_selector.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('filter options', () {
    test('genres, regions and sorts are complete', () {
      for (final genre in [
        '喜剧',
        '爱情',
        '动作',
        '科幻',
        '悬疑',
        '犯罪',
        '惊悚',
        '恐怖',
        '剧情',
        '战争',
        '动画',
        '奇幻',
        '冒险',
        '灾难',
        '武侠',
        '西部',
        '历史',
        '传记',
        '歌舞',
        '家庭',
        '儿童',
        '纪录片',
        '短片',
      ]) {
        expect(DoubanExploreFilters.genres, contains(genre), reason: genre);
      }
      for (final region in [
        '华语',
        '欧美',
        '韩国',
        '日本',
        '中国大陆',
        '中国香港',
        '中国台湾',
        '美国',
        '英国',
        '法国',
        '德国',
        '意大利',
        '西班牙',
        '印度',
        '泰国',
        '俄罗斯',
        '加拿大',
        '澳大利亚',
      ]) {
        expect(DoubanExploreFilters.regions, contains(region), reason: region);
      }
      expect(DoubanExploreFilters.sortOptions, {
        'T': '综合',
        'U': '热度',
        'S': '评分',
        'R': '最新',
      });
    });

    test('years run from the current year to 2000 plus decade buckets', () {
      final years = DoubanExploreFilters.yearValues(currentYear: 2026);
      expect(years.first, '2026');
      expect(years, containsAll(['2025', '2010', '2000']));
      expect(years.sublist(years.length - 5), [
        '90年代',
        '80年代',
        '70年代',
        '60年代',
        '更早',
      ]);
      expect(DoubanExploreFilters.yearValues().first, '${DateTime.now().year}');
    });

    test('every category has presets beyond a single hot list', () {
      expect(DoubanExploreFilters.primaryOptions('movie').length, 5);
      for (final type in ['tv', 'show']) {
        final labels = DoubanExploreFilters.primaryOptions(
          type,
        ).map((o) => o.$1);
        expect(labels, containsAll(['全部', '热门', '最新', '高分']));
      }
      expect(DoubanExploreFilters.primaryOptions('anime').map((o) => o.$1), [
        '番剧',
        '剧场版',
      ]);
    });
  });

  group('preset + filter composition', () {
    Map<String, String> multi({
      String type = 'all',
      String region = 'all',
      String year = 'all',
      String sort = 'T',
    }) => {'type': type, 'region': region, 'year': year, 'sort': sort};

    test('movie hot composes with genre, region and year', () {
      final request = DoubanExploreFilters.recommendRequest(
        type: 'movie',
        primary: '热门',
        multi: multi(type: '喜剧', region: '华语', year: '2024'),
      );
      expect(request.kind, 'movie');
      expect(request.filters, {
        'type': '喜剧',
        'region': '华语',
        'year': '2024',
        'sort': 'U',
      });
    });

    test('explicit sort overrides the preset sort', () {
      final request = DoubanExploreFilters.recommendRequest(
        type: 'movie',
        primary: '热门',
        multi: multi(sort: 'S'),
      );
      expect(request.filters['sort'], 'S');
    });

    test('latest maps to sort R for tv and show with their format', () {
      final tv = DoubanExploreFilters.recommendRequest(
        type: 'tv',
        primary: '最新',
        multi: multi(region: '韩国'),
      );
      expect(tv.kind, 'tv');
      expect(tv.filters, {'format': '电视剧', 'region': '韩国', 'sort': 'R'});

      final show = DoubanExploreFilters.recommendRequest(
        type: 'show',
        primary: '高分',
        multi: multi(),
      );
      expect(show.filters, {'format': '综艺', 'sort': 'S'});
    });

    test('label presets degrade to sort when tag filters are active', () {
      final plain = DoubanExploreFilters.recommendRequest(
        type: 'movie',
        primary: '豆瓣高分',
        multi: multi(),
      );
      expect(plain.filters, {'label': '豆瓣高分', 'sort': 'S'});

      final filtered = DoubanExploreFilters.recommendRequest(
        type: 'movie',
        primary: '豆瓣高分',
        multi: multi(type: '科幻', year: '90年代'),
      );
      expect(filtered.filters.containsKey('label'), isFalse);
      expect(filtered.filters['sort'], 'S');
      expect(filtered.filters['year'], '90年代');
    });

    test('anime keeps series/movie split and accepts filters', () {
      final series = DoubanExploreFilters.recommendRequest(
        type: 'anime',
        primary: '番剧',
        multi: multi(region: '日本', sort: 'R'),
      );
      expect(series.kind, 'tv');
      expect(series.filters, {
        'category': '动画',
        'format': '电视剧',
        'region': '日本',
        'sort': 'R',
      });

      final film = DoubanExploreFilters.recommendRequest(
        type: 'anime',
        primary: '剧场版',
        multi: multi(),
      );
      expect(film.kind, 'movie');
      expect(film.filters, {'category': '动画', 'sort': 'T'});
    });
  });

  group('recommend request parameters', () {
    test('tags, selected_categories, sort and count are assembled', () async {
      Map<String, dynamic>? captured;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              captured = options.queryParameters;
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'start': 0,
                    'total': 1,
                    'items': [
                      {
                        'id': '1',
                        'title': '测试片',
                        'type': 'movie',
                        'card_subtitle': '2024 / 中国大陆 / 喜剧',
                        'rating': {'value': 8.4},
                      },
                    ],
                  },
                ),
              );
            },
          ),
        );
      final container = ProviderContainer(
        overrides: [
          doubanServiceProvider.overrideWith(
            (ref) => _DirectCatalog(ref, dio: dio),
          ),
        ],
      );
      addTearDown(container.dispose);

      final page = await container.read(doubanServiceProvider).getRecommendPage(
        'movie',
        {'type': '喜剧', 'region': '华语', 'year': '2024', 'sort': 'U'},
      );

      expect(captured?['count'], 30);
      expect(captured?['sort'], 'U');
      expect(
        (captured?['tags'] as String).split(','),
        containsAll(['喜剧', '华语', '2024']),
      );
      expect(jsonDecode(captured?['selected_categories'] as String), {
        '类型': '喜剧',
        '地区': '华语',
        '年代': '2024',
      });
      expect(page.items.single.year, '2024');
      expect(page.items.single.rate, '8.4');
    });
  });

  group('year parsing and card caption', () {
    test('year comes from year, card_subtitle or pubdates', () {
      expect(DoubanSubject.fromJson({'year': 2025}).year, '2025');
      expect(
        DoubanSubject.fromJson({'card_subtitle': '2023 / 美国 / 科幻 / 动作'}).year,
        '2023',
      );
      expect(
        DoubanSubject.fromJson({
          'pubdates': ['2022-05-20(戛纳电影节)'],
        }).year,
        '2022',
      );
      expect(DoubanSubject.fromJson({'title': '无年份'}).year, isNull);
    });

    testWidgets('card shows year and rating, or rating alone', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 118,
                    child: MovieCard(
                      movie: DoubanSubject(
                        id: '1',
                        title: '有年份',
                        rate: '8.4',
                        cover: '',
                        year: '2025',
                      ),
                      onTap: () {},
                    ),
                  ),
                  SizedBox(
                    width: 118,
                    child: MovieCard(
                      movie: DoubanSubject(
                        id: '2',
                        title: '无年份',
                        rate: '7.0',
                        cover: '',
                      ),
                      onTap: () {},
                    ),
                  ),
                  SizedBox(
                    width: 118,
                    child: MovieCard(
                      movie: DoubanSubject(
                        id: '3',
                        title: '未评分',
                        rate: '0.0',
                        cover: '',
                        year: '2026',
                      ),
                      onTap: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('2025 · ⭐ 8.4'), findsOneWidget);
      expect(find.text('⭐ 7.0'), findsOneWidget);
      expect(find.text('2026 · 暂无评分'), findsOneWidget);
    });
  });

  group('selector visibility', () {
    for (final type in ['movie', 'tv', 'show', 'anime']) {
      testWidgets('$type shows all four filters on PC under a preset', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DoubanSelector(
                  type: type,
                  primarySelection: DoubanExploreFilters.defaultPrimary(type),
                  multiSelections: Map.of(
                    DoubanExploreFilters.defaultSelections,
                  ),
                  onPrimaryChange: (_) {},
                  onMultiLevelChange: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        for (final label in ['类型', '地区', '年代', '排序']) {
          expect(find.text(label), findsOneWidget, reason: '$type $label');
        }
      });

      testWidgets('$type shows the filter button on mobile', (tester) async {
        tester.view.physicalSize = const Size(390, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: DoubanSelector(
                  type: type,
                  primarySelection: DoubanExploreFilters.defaultPrimary(type),
                  multiSelections: Map.of(
                    DoubanExploreFilters.defaultSelections,
                  ),
                  onPrimaryChange: (_) {},
                  onMultiLevelChange: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('筛选'), findsOneWidget);
      });
    }
  });
}

class _DirectCatalog extends DoubanService {
  _DirectCatalog(super.ref, {required super.dio});

  @override
  Future<String> getDoubanBase(String subdomain) async =>
      'https://m.douban.com';
}
