import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';

import 'package:echotv/models/movie.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/pages/search.dart';
import 'package:echotv/pages/video_detail.dart';
import 'package:echotv/pages/web_sources.dart';
import 'package:echotv/services/config_service.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/services/video_quality_service.dart';
import 'package:echotv/services/web_source_discovery.dart';
import 'package:echotv/services/web_source_service.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('imports and deduplicates an HTML source and preserves its isolated cache', () async {
    SharedPreferences.setMockInitialValues({});
    final service = WebSourceService();
    final html = utf8.encode('<html><head><title>聚合听书</title></head><body>音频</body></html>');
    final source = await service.add(html);
    await service.add(html);
    expect((await service.sources()).single.title, '聚合听书');
    await service.store(source, 'chapter', '</script>');
    final storage = await service.storage(source);
    final sdk = await File('assets/web_source_sdk.js').readAsString();
    final page = WebSourceService.prepare(source.content, sdk, 'fixture', storage);
    expect(page, contains(r'{"chapter":"\u003c/script>"}'));
    expect(page.indexOf('window.fm'), lessThan(page.indexOf('<body>')));
    // fm.play forwards fullscreen/episodes/index so a web source's
    // fullscreen button can open the native player truly fullscreen.
    expect(sdk, contains('fullscreen: options.fullscreen === true'));
    expect(sdk, contains('episodes: options.episodes, index: options.index'));
    expect(sdk, contains('position: options.position'));
    await service.remove(source);
    expect(await service.sources(), isEmpty);
    expect(await service.storage(source), isEmpty);
  });

  test('rejects non-HTTP native requests', () async {
    await expectLater(WebSourceService.request('file:///document', null), throwsFormatException);
  });

  test('changing an online address keeps its identity and allows reusing the old address', () async {
    SharedPreferences.setMockInitialValues({});
    final service = WebSourceService();
    final source = await service.addOnline('https://fixture.test/old');
    await service.update(source, title: '测试网页', url: 'https://fixture.test/new', enabled: false);
    final restored = await service.addOnline('https://fixture.test/old');
    expect(restored.id, isNot(source.id));
    final first = (await service.sources()).first;
    expect(first.title, '测试网页');
    expect(first.address?.path, '/new');
    expect(first.enabled, isFalse);
    await expectLater(service.update(first, url: restored.address.toString()), throwsFormatException);
    await service.move(restored, -1);
    expect((await service.sources()).first.id, restored.id);
    await service.remove(restored);
    expect((await service.sources()).single.id, source.id);
  });

  testWidgets('web sources are managed separately and disabled sources are hidden from the entry page', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(webSourceServiceProvider);
    await service.addOnline('https://fixture.test/first', title: '测试网页');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: const WebSourcesPage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('测试网页'), findsOneWidget);
    expect(find.text('添加源'), findsNothing);
    await tester.tap(find.text('管理网页源'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect((await service.sources()).single.enabled, isFalse);
    expect((await container.read(webSourcesProvider.future)).single.enabled, isFalse);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(find.text('批量添加'), findsOneWidget);
    Navigator.of(tester.element(find.byType(Switch))).pop();
    await tester.pumpAndSettle();
    expect(find.text('测试网页'), findsNothing);
  });

  for (final fromHome in [true, false]) {
    testWidgets('enabled web sources join ${fromHome ? 'homepage discovery and speed tests' : 'manual search'}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final calls = <String>[];
      final quality = _WebQuality();
      final web = WebSourceService(lookup: (source, job) async {
        calls.add('${source.title}:${job['method']}');
        return switch (job['method']) {
          'search' => [{'id': 'title', 'title': '网页样片'}],
          'detail' => {'episodes': [{'name': '第一集', 'id': 'episode'}]},
          'play' => {'url': '/stream.mp4', 'headers': {'Referer': 'https://fixture.test/page'}},
          _ => null,
        };
      });
      await web.addOnline('https://fixture.test/page', title: '已启用');
      final disabled = await web.addOnline('https://fixture.test/disabled', title: '已停用');
      await web.update(disabled, enabled: false);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          webSourceServiceProvider.overrideWithValue(web),
          configServiceProvider.overrideWithValue(_EmptyConfig()),
          doubanServiceProvider.overrideWith(_EmptyDouban.new),
          videoQualityServiceProvider.overrideWithValue(quality),
        ],
        child: MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: fromHome
              ? VideoDetailPage(subject: DoubanSubject(id: '', title: '网页样片', rate: '', cover: ''))
              : const SearchPage(),
        ),
      ));
      if (!fromHome) {
        await tester.enterText(find.byType(TextField), '网页样片');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(find.byType(MovieCard), findsOneWidget);
      } else {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
        expect(quality.calls, [(
          url: 'https://fixture.test/stream.mp4',
          referer: 'https://fixture.test/page',
        )]);
        expect(calls, containsAll(['已启用:detail', '已启用:play']));
      }
      expect(calls, contains('已启用:search'));
      expect(calls.where((call) => call.startsWith('已停用:')), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  }
}

class _EmptyConfig extends ConfigService {
  @override
  Future<List<SiteConfig>> getSites() async => [];
}

class _EmptyDouban extends DoubanService {
  _EmptyDouban(super.ref);

  @override
  Future<List<DoubanSubject>> search(String query) async => [];
}

class _WebQuality extends VideoQualityService {
  final calls = <({String url, String? referer})>[];

  @override
  Future<VideoQualityInfo> detectQuality(String url, {Map<String, String> headers = const {}, bool measureSpeed = true, CancelToken? cancelToken}) async {
    expect(measureSpeed, isTrue);
    calls.add((url: url, referer: headers['referer']));
    return VideoQualityInfo(quality: '未知', loadSpeed: '900 KB/s', pingTime: 100);
  }
}
