import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/models/subscription.dart';
import 'package:echotv/pages/search.dart';
import 'package:echotv/pages/source_browse.dart';
import 'package:echotv/pages/source_manage.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/providers/settings_provider.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _summary = {'vod_id': 7, 'vod_name': '站源影片'};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('aggregates summary results from distinct CMS endpoints', () async {
    final requests = <Uri>[];
    final dio = _fixtureDio(requests, (query) {
      if (query['ac'] == 'videolist') return {'list': []};
      return {
        'list': jsonEncode([
          _summary,
          {'vod_name': '缺少 ID'},
        ]),
      };
    });
    final container = ProviderContainer.test(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
      ],
    );
    final service = container.read(cmsServiceProvider);
    final results = await service.searchAllStream([
      SiteConfig(key: 'shared', name: '甲', api: 'https://one.test/api'),
      SiteConfig(key: 'shared', name: '乙', api: 'https://two.test/api'),
    ], '影片').last;

    expect(
      results.map((video) => video.sourceName),
      unorderedEquals(['甲', '乙']),
    );
    expect(
      results.every((video) => video.id == '7' && video.playGroups.isEmpty),
      isTrue,
    );
    expect(
      requests.map((uri) => uri.queryParameters['wd']),
      everyElement('影片'),
    );
  });

  test('resolves the exact ID with the original endpoint parameters', () async {
    final requests = <Uri>[];
    final dio = _fixtureDio(
      requests,
      (query) => {
        'list': query['ac'] == 'videolist'
            ? [_summary]
            : [
                {
                  'vod_id': 8,
                  'vod_name': '同名影片',
                  'vod_play_url': 'https://other.test/video.mp4',
                },
                {..._summary, 'vod_play_url': '正片\$https://one.test/video.mp4'},
              ],
      },
    );
    final container = ProviderContainer.test(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
      ],
    );
    final service = container.read(cmsServiceProvider);
    final site = SiteConfig(
      key: 'one',
      name: '站源甲',
      api: 'https://one.test/api?token=abc&tab=1&tab=2&wd=stale',
    );
    final video = await service.getDetail(site, '7');

    expect(video?.playGroups.single.urls.single, 'https://one.test/video.mp4');
    expect(requests.map((uri) => uri.queryParameters['ac']), [
      'videolist',
      'detail',
    ]);
    for (final uri in requests) {
      expect(uri.queryParameters, containsPair('ids', '7'));
      expect(uri.queryParameters, containsPair('token', 'abc'));
      expect(uri.queryParametersAll['tab'], ['1', '2']);
      expect(uri.queryParameters, isNot(contains('wd')));
    }
    await container.read(filteredKeywordsProvider.notifier).setKeywords([
      '站源影片',
    ]);
    await container.read(teenageModeProvider.notifier).setEnabled(true);
    expect(await service.getDetail(site, '7'), isNull);
  });

  for (final (shareName, hlsName) in [
    ('feifan', 'ffm3u8'),
    ('liangzi', 'lzm3u8'),
  ]) {
    test(
      'only combines $shareName share pages covered by direct episode links',
      () async {
        var extraShareEpisode = false;
        final dio = _fixtureDio(
          [],
          (_) => {
            'list': [
              {
                ..._summary,
                'vod_play_from': '$shareName\$\$\$$hlsName',
                'vod_play_url':
                    '第01集\$https://fixture.test/share/one'
                    '${extraShareEpisode ? '#第02集\$https://fixture.test/share/two' : ''}'
                    '\$\$\$第01集\$https://fixture.test/stream/index.m3u8',
              },
            ],
          },
        );
        final container = ProviderContainer.test(
          overrides: [
            cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
          ],
        );
        final service = container.read(cmsServiceProvider);
        final site = SiteConfig(
          key: 'source',
          name: '测试源',
          api: 'https://fixture.test/api',
        );
        final video = await service.getDetail(site, '7');
        expect(video?.playGroups.single.name, hlsName);

        extraShareEpisode = true;
        final partial = await service.getDetail(site, '7');
        expect(partial?.playGroups.map((line) => line.name), [
          hlsName,
          shareName,
        ]);
      },
    );
  }

  test('forwards CMS parameters inside the configured relay target', () async {
    final requests = <Uri>[];
    final target = Uri.parse(
      'https://source.test/api?token=keep&tag=a&tag=b&wd=old',
    );
    final proxy = Uri.https('relay.test', '/proxy', {
      'url': target.toString(),
      'format': 'passthrough',
      'pg': 'old',
    });
    final site = SiteConfig(key: 'relay', name: '代理站源', api: proxy.toString());
    final dio = _fixtureDio(requests, (outer) {
      final inner = Uri.parse(outer['url']!).queryParameters;
      return {
        'list': [
          {
            ..._summary,
            if (inner.containsKey('ids'))
              'vod_play_url': 'https://source.test/video.mp4',
          },
        ],
      };
    });
    final container = ProviderContainer.test(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
      ],
    );
    final service = container.read(cmsServiceProvider);
    expect((await service.browse(site, page: 2)).videos.single.id, '7');
    expect((await service.search(site, '站源 影片&集')).single.id, '7');
    final detail = await service.getDetail(site, '7');
    expect(
      detail?.playGroups.single.urls.single,
      'https://source.test/video.mp4',
    );

    expect(requests, hasLength(3));
    final targets = <Uri>[];
    for (final request in requests) {
      expect(request.host, 'relay.test');
      expect(request.path, '/proxy');
      expect(request.queryParameters.keys, unorderedEquals(['url', 'format']));
      expect(request.queryParameters['format'], 'passthrough');
      final target = Uri.parse(request.queryParameters['url']!);
      expect(target.host, 'source.test');
      expect(target.queryParameters['token'], 'keep');
      expect(target.queryParametersAll['tag'], ['a', 'b']);
      expect(target.queryParameters['ac'], 'videolist');
      targets.add(target);
    }
    expect(targets[0].queryParameters['pg'], '2');
    expect(targets[0].queryParameters, isNot(contains('wd')));
    expect(targets[1].queryParameters['wd'], '站源 影片&集');
    expect(targets[2].queryParameters['ids'], '7');
    expect(targets[2].queryParameters, isNot(contains('pg')));
  });

  test('keeps compatibility with relays that read the outer query', () async {
    final requests = <Uri>[];
    final dio = _fixtureDio(
      requests,
      (query) => query['wd'] == '站源影片'
          ? {
              'list': [_summary],
            }
          : {'status': 'missing search'},
    );
    final container = ProviderContainer.test(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
      ],
    );
    final site = SiteConfig(
      key: 'old',
      name: '旧格式代理',
      api: 'https://relay.test/?url=https://source.test/api',
    );
    expect(
      (await container.read(cmsServiceProvider).search(site, '站源影片')).single.id,
      '7',
    );
    expect(requests, hasLength(2));
    expect(requests.map((uri) => uri.host), everyElement('relay.test'));
    expect(requests.last.queryParameters['wd'], '站源影片');
  });

  testWidgets('catalog shows the upstream status and offers retry', (
    tester,
  ) async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.reject(
              DioException.badResponse(
                statusCode: 525,
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: 525),
              ),
            );
          },
        ),
      );
    final site = SiteConfig(
      key: 'relay',
      name: '代理站源',
      api: 'https://relay.test/?url=https://source.test/api',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
        ],
        child: MaterialApp(home: SourceBrowsePage(site: site)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('代理与上游站源的 HTTPS 连接失败（HTTP 525）'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });

  testWidgets(
    'subscription source opens its catalog and plays the selected ID',
    (tester) async {
      final config = ConfigService();
      final site = SiteConfig(
        key: 'one',
        name: '订阅站源甲',
        api: 'https://one.test/api',
        subscriptionId: 'sub',
      );
      await config.saveSubscriptions([
        Subscription(id: 'sub', name: '测试订阅', url: 'https://feed.test/config'),
      ]);
      await config.saveSites([
        site,
        SiteConfig(key: 'two', name: '其他站源', api: 'https://two.test/api'),
      ]);
      final requests = <Uri>[];
      final dio = _fixtureDio(requests, (query) {
        if (query.containsKey('ids')) return {'list': []};
        return {
          'list': [
            query['pg'] == '2' ? {'vod_id': 9, 'vod_name': '第二页影片'} : _summary,
          ],
          'pagecount': 2,
        };
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
          ],
          child: const MaterialApp(home: SourceManagePage()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(site.name));
      await tester.pumpAndSettle();
      expect(find.text('站源影片'), findsOneWidget);
      final more = find.text('加载更多');
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('第二页影片'), findsOneWidget);
      await tester.ensureVisible(find.text('第二页影片'));
      await tester.tap(find.text('第二页影片'));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<VideoDetailPage>(find.byType(VideoDetailPage))
            .preferredSource
            ?.id,
        '9',
      );
      expect(
        requests.where((uri) => uri.queryParameters.containsKey('ids')),
        hasLength(2),
      );
      expect(
        requests.every(
          (uri) =>
              uri.host == 'one.test' && !uri.queryParameters.containsKey('wd'),
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'shows a source hierarchy, filters pages and drops stale results',
    (tester) async {
      final requests = <Map<String, String>>[];
      final oldCategory = Completer<void>();
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              final relay = options.uri.queryParameters['url']!;
              final query = Uri.parse(relay).queryParameters;
              requests.add(query);
              final type = query['t'];
              final page = query['pg'];
              if (type == '6') await oldCategory.future;
              final data = query['ac'] == 'list' && page == null
                  ? {
                      'class': jsonEncode([
                        {'type_id': 1, 'type_pid': 0, 'type_name': '电影片'},
                        {'type_id': '6', 'type_pid': '1', 'type_name': '动作片'},
                        {'type_id': '7', 'type_pid': 1, 'type_name': '喜剧片'},
                        {'type_id': 8, 'type_name': '纪录片'},
                      ]),
                    }
                  : {
                      'pagecount': type == '7' ? 2 : 1,
                      'list': [
                        {
                          'vod_id': '$type-$page',
                          'vod_name': switch (type) {
                            '6' => '动作首部',
                            '7' => page == '2' ? '喜剧第二页' : '喜剧首部',
                            _ => '全部首部',
                          },
                        },
                      ],
                    };
              handler.resolve(Response(requestOptions: options, data: data));
            },
          ),
        );
      final site = SiteConfig(
        key: 'catalog',
        name: '测试站源',
        api: 'https://relay.test/?url=https://source.test/api',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
          ],
          child: MaterialApp(home: SourceBrowsePage(site: site)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('全部首部'), findsOneWidget);
      expect(find.text('纪录片'), findsOneWidget);
      expect(find.text('喜剧片'), findsNothing);
      expect(requests.where((query) => query['ac'] == 'list'), hasLength(1));

      await tester.tap(find.text('电影片'));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '动作片'))
            .selected,
        isTrue,
      );
      expect(requests.last, containsPair('t', '6'));
      await tester.tap(find.text('喜剧片'));
      await tester.pumpAndSettle();
      oldCategory.complete();
      await tester.pumpAndSettle();
      expect(find.text('动作首部'), findsNothing);
      expect(find.text('喜剧首部'), findsOneWidget);
      expect(find.text('全部首部'), findsNothing);

      final more = find.text('加载更多');
      await tester.ensureVisible(more);
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(requests.last, containsPair('t', '7'));
      expect(requests.last, containsPair('pg', '2'));
      expect(find.text('喜剧第二页'), findsOneWidget);

      await tester.ensureVisible(find.text('全部'));
      await tester.tap(find.text('全部'));
      await tester.pumpAndSettle();
      expect(requests.last, isNot(contains('t')));
      expect(find.text('全部首部'), findsOneWidget);
      expect(find.text('喜剧首部'), findsNothing);
    },
  );

  testWidgets(
    'search displays CMS summaries and opens the matched source only',
    (tester) async {
      await ConfigService().saveSites([
        SiteConfig(
          key: 'one',
          name: '站源甲',
          api: 'https://relay.test/?url=https://one.test/api',
        ),
        SiteConfig(key: 'two', name: '站源乙', api: 'https://two.test/api'),
      ]);
      final requests = <Uri>[];
      final dio = _fixtureDio(requests, (outer) {
        final query = outer['url'] == null
            ? outer
            : Uri.parse(outer['url']!).queryParameters;
        return {
          'list': query['wd'] == '站源影片'
              ? [
                  _summary,
                  {'vod_id': 8, 'vod_name': '接口附带的无关结果'},
                ]
              : [],
        };
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
            tvBoxServiceProvider.overrideWith(_EmptyTvBox.new),
          ],
          child: const MaterialApp(home: SearchPage()),
        ),
      );
      await tester.enterText(find.byType(TextField), '站源影片');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      final card = find.widgetWithText(MovieCard, '站源影片');
      expect(card, findsOneWidget);
      expect(find.text('接口附带的无关结果'), findsNothing);
      final searchCount = requests.length;
      expect(searchCount, 2);
      await tester.tap(card);
      await tester.pumpAndSettle();
      final clicked = tester.widget<VideoDetailPage>(
        find.byType(VideoDetailPage),
      );
      expect(clicked.searchResults.map((video) => video.id), ['7', '7']);
      expect(requests.skip(searchCount), isNotEmpty);
      for (final uri in requests.skip(searchCount)) {
        final target = uri.host == 'relay.test'
            ? Uri.parse(uri.queryParameters['url']!)
            : uri;
        expect(target.queryParameters['ids'], '7');
        expect(target.queryParameters, isNot(contains('wd')));
      }
    },
  );
}

class _EmptyTvBox extends TvBoxService {
  _EmptyTvBox(super.ref);

  @override
  Future<List<TvBoxSource>> sources() async => [];
}

Dio _fixtureDio(
  List<Uri> requests,
  Map<String, dynamic> Function(Map<String, String>) respond,
) => Dio()
  ..interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(options.uri);
        handler.resolve(
          Response(
            requestOptions: options,
            data: respond(options.uri.queryParameters),
          ),
        );
      },
    ),
  );
