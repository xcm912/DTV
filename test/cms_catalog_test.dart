import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/models/subscription.dart';
import 'package:echotv/pages/search.dart';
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
      return {'list': jsonEncode([_summary, {'vod_name': '缺少 ID'}])};
    });
    final container = ProviderContainer.test(overrides: [
      cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
    ]);
    final service = container.read(cmsServiceProvider);
    final results = await service.searchAllStream([
      SiteConfig(key: 'shared', name: '甲', api: 'https://one.test/api'),
      SiteConfig(key: 'shared', name: '乙', api: 'https://two.test/api'),
    ], '影片').last;

    expect(results.map((video) => video.sourceName), unorderedEquals(['甲', '乙']));
    expect(results.every((video) => video.id == '7' && video.playGroups.isEmpty), isTrue);
    expect(requests.map((uri) => uri.queryParameters['wd']), everyElement('影片'));
  });

  test('resolves the exact ID with the original endpoint parameters', () async {
    final requests = <Uri>[];
    final dio = _fixtureDio(requests, (query) => {
      'list': query['ac'] == 'videolist' ? [_summary] : [
        {'vod_id': 8, 'vod_name': '同名影片', 'vod_play_url': 'https://other.test/video.mp4'},
        {..._summary, 'vod_play_url': '正片\$https://one.test/video.mp4'},
      ],
    });
    final container = ProviderContainer.test(overrides: [
      cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
    ]);
    final service = container.read(cmsServiceProvider);
    final site = SiteConfig(
      key: 'one',
      name: '站源甲',
      api: 'https://one.test/api?token=abc&tab=1&tab=2&wd=stale',
    );
    final video = await service.getDetail(site, '7');

    expect(video?.playGroups.single.urls.single, 'https://one.test/video.mp4');
    expect(requests.map((uri) => uri.queryParameters['ac']), ['videolist', 'detail']);
    for (final uri in requests) {
      expect(uri.queryParameters, containsPair('ids', '7'));
      expect(uri.queryParameters, containsPair('token', 'abc'));
      expect(uri.queryParametersAll['tab'], ['1', '2']);
      expect(uri.queryParameters, isNot(contains('wd')));
    }
    await container.read(filteredKeywordsProvider.notifier).setKeywords(['站源影片']);
    await container.read(teenageModeProvider.notifier).setEnabled(true);
    expect(await service.getDetail(site, '7'), isNull);
  });

  testWidgets('subscription source opens its catalog and plays the selected ID', (tester) async {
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
        'list': [query['pg'] == '2' ? {'vod_id': 9, 'vod_name': '第二页影片'} : _summary],
        'pagecount': 2,
      };
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
      ],
      child: const MaterialApp(home: SourceManagePage()),
    ));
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

    expect(tester.widget<VideoDetailPage>(find.byType(VideoDetailPage))
        .preferredSource?.id, '9');
    expect(requests.where((uri) => uri.queryParameters.containsKey('ids')), hasLength(2));
    expect(requests.every((uri) => uri.host == 'one.test' &&
        !uri.queryParameters.containsKey('wd')), isTrue);
  });

  testWidgets('search displays CMS summaries and opens the matched source only', (tester) async {
    await ConfigService().saveSites([
      SiteConfig(key: 'one', name: '站源甲', api: 'https://one.test/api'),
      SiteConfig(key: 'two', name: '站源乙', api: 'https://two.test/api'),
    ]);
    final requests = <Uri>[];
    final dio = _fixtureDio(requests, (query) => {
      'list': query.containsKey('ids') ? [] : [
        _summary,
        {'vod_id': 8, 'vod_name': '接口附带的无关结果'},
      ],
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
        tvBoxServiceProvider.overrideWith(_EmptyTvBox.new),
      ],
      child: const MaterialApp(home: SearchPage()),
    ));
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
    final clicked = tester.widget<VideoDetailPage>(find.byType(VideoDetailPage));
    expect(clicked.searchResults.map((video) => video.id), ['7', '7']);
    expect(requests.skip(searchCount), isNotEmpty);
    expect(requests.skip(searchCount).every((uri) =>
        uri.queryParameters['ids'] == '7' &&
        !uri.queryParameters.containsKey('wd')), isTrue);
  });
}

class _EmptyTvBox extends TvBoxService {
  _EmptyTvBox(super.ref);

  @override
  Future<List<TvBoxSource>> sources() async => [];
}

Dio _fixtureDio(
  List<Uri> requests,
  Map<String, dynamic> Function(Map<String, String>) respond,
) => Dio()..interceptors.add(InterceptorsWrapper(
  onRequest: (options, handler) {
    requests.add(options.uri);
    handler.resolve(Response(
      requestOptions: options,
      data: respond(options.uri.queryParameters),
    ));
  },
));
