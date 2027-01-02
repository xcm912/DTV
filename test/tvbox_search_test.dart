import 'dart:async';

import 'package:dio/dio.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/live_playback_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('grouped search shows fast results while a slow source and an extra page are pending', (tester) async {
    final cmsPageTwo = Completer<List<VideoDetail>>();
    final container = ProviderContainer(overrides: [
      cmsServiceProvider.overrideWith((ref) => _PagedCms(ref, cmsPageTwo.future)),
    ]);
    addTearDown(container.dispose);
    final slow = Completer<List<VideoDetail>>();
    final batches = <List<String>>[];
    final done = container.read(cmsServiceProvider).searchAllStream(
      [SiteConfig(key: 'cms', name: 'CMS', api: 'https://fixture.test')],
      'test',
      publishTogether: true,
      extraSources: [() async => [_searchResult('fast')], () => slow.future],
    ).forEach((items) => batches.add(items.map((item) => item.id).toList()));
    await tester.pump();
    expect(batches, isEmpty);
    await tester.pump(const Duration(milliseconds: 1800));
    expect(batches.single, unorderedEquals(['page1', 'fast']));
    slow.complete([_searchResult('slow')]);
    await tester.pump();
    expect(batches, hasLength(1));
    cmsPageTwo.complete([_searchResult('page2', cms: true)]);
    await tester.pump();
    await done;
    expect(batches, hasLength(2));
    expect(batches.last, unorderedEquals(['page1', 'fast', 'slow', 'page2']));
  });

  test('parallel search can publish one combined result', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(tvBoxServiceProvider);
    final started = <String>[];
    final first = Completer<void>();
    final second = Completer<void>();
    final batches = <List<String>>[];
    final search = container.read(cmsServiceProvider).searchAllStream(
      [], 'sample', publishTogether: true,
      extraSources: [
        for (final (name, gate) in [('one', first), ('two', second)])
          () async {
            started.add(name);
            await gate.future;
            return service.videos(TvBoxSource(name, name, 'sample.py', true), {
              'list': [{'vod_id': name, 'vod_name': name}],
            });
          },
      ],
    ).forEach((batch) => batches.add(batch.map((video) => video.id).toList()));
    await Future<void>.delayed(Duration.zero);
    expect(started, ['one', 'two']);
    second.complete();
    await Future<void>.delayed(Duration.zero);
    expect(batches, isEmpty);
    first.complete();
    await search;
    expect(batches.single, unorderedEquals(['one', 'two']));
  });

  testWidgets('a full TVBox pool cannot hold up other sources or discard late replies', (tester) async {
    final catalogPage = Completer<List<VideoDetail>>();
    final container = ProviderContainer(overrides: [
      cmsServiceProvider.overrideWith((ref) => _PagedCms(ref, catalogPage.future)),
    ]);
    addTearDown(container.dispose);
    final slow = Completer<List<VideoDetail>>();
    final batches = <List<String>>[];
    var started = 0;
    final done = container.read(cmsServiceProvider).searchAllStream(
      [SiteConfig(key: 'cms', name: 'CMS', api: 'https://fixture.test')],
      'test',
      publishTogether: true,
      extraSources: List.generate(9, (_) => () {
        started++;
        return slow.future;
      }),
      miniProgramSources: [() async => [_searchResult('mini')]],
    ).forEach((items) => batches.add(items.map((item) => item.id).toList()));

    await tester.pump();
    expect(started, 9);
    await tester.pump(const Duration(milliseconds: 1800));
    expect(batches.single, unorderedEquals(['page1', 'mini']));

    await tester.pump(const Duration(seconds: 11));
    slow.complete([_searchResult('late')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1600));
    expect(started, 9);
    expect(batches.last, unorderedEquals(['page1', 'mini', 'late']));

    catalogPage.complete([]);
    await tester.pump();
    await done;
    expect(batches, hasLength(2));
  });

  test('a failed TVBox URL can be refreshed for a single-quality episode', () async {
    final container = ProviderContainer(overrides: [
      tvBoxServiceProvider.overrideWith(_PlaybackResultSource.new),
    ]);
    addTearDown(container.dispose);
    final service = container.read(tvBoxServiceProvider) as _PlaybackResultSource;
    service.result = {'url': 'https://fixture.test/movie.m3u8?sig=new'};
    final resolved = await service.resolveAlternative(
      const TvBoxSource('fixture', 'sample', 'sample.py', true),
      'main', 'episode', Uri.parse('https://fixture.test/movie.m3u8?sig=old'),
    );
    expect(service.attempts, ['episode']);
    expect(resolved?.url.queryParameters['sig'], 'new');
  });

  test('retries the next advertised resolution when the highest returns no URL', () async {
    final container = ProviderContainer(overrides: [
      tvBoxServiceProvider.overrideWith(_PlaybackResultSource.new),
    ]);
    addTearDown(container.dispose);
    final service = container.read(tvBoxServiceProvider) as _PlaybackResultSource;
    const episode = 'episode=part%2F1&lang=cn';
    service.result = {'parse': 0, 'url': ''};
    service.variants['$episode||1080'] = {
      'parse': 0,
      'url': 'https://fixture.test/media?signature=episode',
      'header': '{"User-Agent":"Lavf/57.83.100","Referer":"https://fixture.test/"}',
    };
    final result = await service.resolve(
      const TvBoxSource('fixture', 'sample', 'sample.py', true),
      'main', '$episode||720@2160@1080',
    );
    expect(service.attempts, ['$episode||720@2160@1080', '$episode||1080']);
    expect(result.url.queryParameters['signature'], 'episode');
    expect(result.headers, {'user-agent': 'Lavf/57.83.100', 'referer': 'https://fixture.test/'});
  });

  test('TVBox distinguishes direct streams, redirects, and playback pages', () async {
    final container = ProviderContainer(overrides: [
      tvBoxServiceProvider.overrideWith(_PlaybackResultSource.new),
      livePlaybackServiceProvider.overrideWithValue(_PlaybackProbe()),
    ]);
    addTearDown(container.dispose);
    final service = container.read(tvBoxServiceProvider) as _PlaybackResultSource;
    const source = TvBoxSource('fixture', '测试站源', 'fixture.py', true);
    service.result = {'parse': 1, 'url': 'https://fixture.test/official.html'};
    await expectLater(service.resolve(source, '正片', 'id'), throwsA(isA<TvBoxWebPlayback>()));
    service.result = {'parse': 1, 'url': ['1080p', 'https://fixture.test/redirect']};
    expect((await service.resolve(source, '正片', 'id')).url.path, '/live.m3u8');
    service.result = {'parse': 0, 'url': '', 'msg': '上游解析失败'};
    expect((await service.resolve(source, '正片', 'https://fixture.test/stream.mp4')).url.path, '/stream.mp4');
    await expectLater(service.resolve(source, '正片', 'id'), throwsA(isA<FormatException>().having((error) => error.message, 'upstream detail', '上游解析失败')));
  });

  test(
    'TVBox search results can be opened when search only returns IDs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(tvBoxServiceProvider);
      const source = TvBoxSource('local', '测试站源', 'source.py', true);
      final results = service.videos(source, {
        'list': [
          {'vod_id': 'opaque', 'vod_name': '演示资源'},
          {'vod_name': '无效结果'},
        ],
      });

      final batches = await container
          .read(cmsServiceProvider)
          .searchAllStream([], '演示', extraSources: [() async => results])
          .toList();
      final video = batches.single.single;
      expect(video.id, 'opaque');
      expect(video.isTvBox, isTrue);
      expect(video.playGroups, isEmpty);
    },
  );

  test('TVBox keeps every playback line and opaque episode identifier', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const source = TvBoxSource('local', '测试站源', 'source.py', true);
    final video = container.read(tvBoxServiceProvider).videos(source, {
      'list': [
        {
          'vod_id': 1,
          'vod_name': '演示资源',
          'vod_play_from': r'列表一$$$列表二',
          'vod_play_url': r'第1集$opaque$token#第2集$id-2$$$正片$id-3',
        },
      ],
    }).single;

    expect(video.playGroups.map((group) => group.name), ['列表一', '列表二']);
    expect(video.playGroups.first.urls, [r'opaque$token', 'id-2']);
    expect(video.playGroups.last.urls, ['id-3']);
  });

  test(
    'passes compound resolution IDs and stringified HTTP headers through to playback',
    () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(
        overrides: [
          tvBoxServiceProvider.overrideWith(_CompoundResolutionSource.new),
        ],
      );
      addTearDown(container.dispose);
      final service = container.read(tvBoxServiceProvider);
      const source = TvBoxSource('compound', '分辨率测试源', 'source.py', true);
      final results = await service.search(source, '演示');
      final video = await service.detail(source, results.single);
      final line = video.playGroups.single;
      final playback = await service.resolve(
        source,
        line.name,
        line.urls.single,
      );
      expect(playback.url.path, '/media');
      expect(playback.url.queryParameters['ticket'], 'abc');
      expect(playback.headers, {
        'user-agent': 'TestPlayer/1.0',
        'referer': 'http://example.test/',
      });
    },
  );
}

VideoDetail _searchResult(String id, {bool cms = false}) => VideoDetail(
  id: id,
  title: id,
  poster: '',
  source: cms ? 'cms' : id,
  sourceName: cms ? 'CMS' : id,
  isTvBox: !cms,
  playGroups: [
    if (cms) PlayGroup(
      name: '线路', urls: ['https://fixture.test/video.mp4'], titles: ['正片'],
    ),
  ],
);

class _PagedCms extends CmsService {
  _PagedCms(super.ref, this.pageTwo);

  final Future<List<VideoDetail>> pageTwo;

  @override
  Future<List<VideoDetail>> search(
    SiteConfig site,
    String query, {
    int page = 1,
    void Function(int)? queueMorePages,
    CancelToken? cancelToken,
    int maxPages = 2,
  }) async {
    if (page == 2) return pageTwo;
    queueMorePages!(2);
    return [_searchResult('page1', cms: true)];
  }
}

class _PlaybackResultSource extends TvBoxService {
  _PlaybackResultSource(super.ref);

  Map<String, dynamic> result = {};
  final variants = <String, Map<String, dynamic>>{};
  final attempts = <String>[];

  @override
  Future<Map<String, dynamic>> browse(TvBoxSource source, String operation, [List<dynamic> args = const []]) async {
    final episode = args[1] as String;
    attempts.add(episode);
    return variants[episode] ?? result;
  }
}

class _PlaybackProbe extends LivePlaybackService {
  @override
  Future<({Uri uri, LiveMediaFormat format})> resolve(Uri uri, Map<String, String> headers, {bool refresh = false}) async =>
      uri.path == '/redirect' ? (uri: uri.resolve('/live.m3u8'), format: LiveMediaFormat.hls) : (uri: uri, format: LiveMediaFormat.unknown);
}

class _CompoundResolutionSource extends TvBoxService {
  _CompoundResolutionSource(super.ref);

  @override
  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) async {
    const identifier = 'episode=example%2F1&language=cn||720@1080';
    switch (operation) {
      case 'search':
        return {
          'list': [
            {'vod_id': '123/0', 'vod_name': '演示资源'},
          ],
        };
      case 'detail':
        expect(args.single, ['123/0']);
        return {
          'list': [
            {
              'vod_id': '123',
              'vod_name': '演示资源',
              'vod_play_from': '线路',
              'vod_play_url': r'正片$' + identifier,
            },
          ],
        };
      case 'player':
        expect(args[1], identifier);
        return {
          'parse': 0,
          'playUrl': '',
          'url': 'https://example.test/media?ticket=abc',
          'header':
              '{"User-Agent":"TestPlayer/1.0","Referer":"http://example.test/"}',
        };
    }
    throw StateError(operation);
  }
}
