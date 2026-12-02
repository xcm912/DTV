import 'dart:async';

import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/live_playback_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('parallel search can publish one combined result', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final service = container.read(tvBoxServiceProvider);
    final started = <String>[];
    final first = Completer<void>();
    final second = Completer<void>();
    final batches = <List<String>>[];
    final search = container
        .read(cmsServiceProvider)
        .searchAllStream(
          [],
          'sample',
          publishTogether: true,
          extraSources: [
            for (final (name, gate) in [('one', first), ('two', second)])
              () async {
                started.add(name);
                await gate.future;
                return service.videos(
                  TvBoxSource(name, name, 'sample.py', true),
                  {
                    'list': [
                      {'vod_id': name, 'vod_name': name},
                    ],
                  },
                );
              },
          ],
        )
        .forEach(
          (batch) => batches.add(batch.map((video) => video.id).toList()),
        );
    await Future<void>.delayed(Duration.zero);
    expect(started, ['one', 'two']);
    second.complete();
    await Future<void>.delayed(Duration.zero);
    expect(batches, isEmpty);
    first.complete();
    await search;
    expect(batches.single, unorderedEquals(['one', 'two']));
  });

  test(
    'retries the next advertised resolution when the highest returns no URL',
    () async {
      final container = ProviderContainer(
        overrides: [
          tvBoxServiceProvider.overrideWith(_PlaybackResultSource.new),
        ],
      );
      addTearDown(container.dispose);
      final service =
          container.read(tvBoxServiceProvider) as _PlaybackResultSource;
      const episode = 'episode=part%2F1&lang=cn';
      service.result = {'parse': 0, 'url': ''};
      service.variants['$episode||1080'] = {
        'parse': 0,
        'url': 'https://fixture.test/media?signature=episode',
        'header':
            '{"User-Agent":"Lavf/57.83.100","Referer":"https://fixture.test/"}',
      };
      final result = await service.resolve(
        const TvBoxSource('fixture', 'sample', 'sample.py', true),
        'main',
        '$episode||720@2160@1080',
      );
      expect(service.attempts, ['$episode||720@2160@1080', '$episode||1080']);
      expect(result.url.queryParameters['signature'], 'episode');
      expect(result.headers, {
        'user-agent': 'Lavf/57.83.100',
        'referer': 'https://fixture.test/',
      });
    },
  );

  test(
    'TVBox distinguishes direct streams, redirects, and playback pages',
    () async {
      final container = ProviderContainer(
        overrides: [
          tvBoxServiceProvider.overrideWith(_PlaybackResultSource.new),
          livePlaybackServiceProvider.overrideWithValue(_PlaybackProbe()),
        ],
      );
      addTearDown(container.dispose);
      final service =
          container.read(tvBoxServiceProvider) as _PlaybackResultSource;
      const source = TvBoxSource('fixture', '测试站源', 'fixture.py', true);
      service.result = {
        'parse': 1,
        'url': 'https://fixture.test/official.html',
      };
      await expectLater(
        service.resolve(source, '正片', 'id'),
        throwsA(isA<TvBoxWebPlayback>()),
      );
      service.result = {
        'parse': 1,
        'url': ['1080p', 'https://fixture.test/redirect'],
      };
      expect(
        (await service.resolve(source, '正片', 'id')).url.path,
        '/live.m3u8',
      );
      service.result = {'parse': 0, 'url': '', 'msg': '上游解析失败'};
      expect(
        (await service.resolve(
          source,
          '正片',
          'https://fixture.test/stream.mp4',
        )).url.path,
        '/stream.mp4',
      );
      await expectLater(
        service.resolve(source, '正片', 'id'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'upstream detail',
            '上游解析失败',
          ),
        ),
      );
    },
  );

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

class _PlaybackResultSource extends TvBoxService {
  _PlaybackResultSource(super.ref);

  Map<String, dynamic> result = {};
  final variants = <String, Map<String, dynamic>>{};
  final attempts = <String>[];

  @override
  Future<Map<String, dynamic>> browse(
    TvBoxSource source,
    String operation, [
    List<dynamic> args = const [],
  ]) async {
    final episode = args[1] as String;
    attempts.add(episode);
    return variants[episode] ?? result;
  }
}

class _PlaybackProbe extends LivePlaybackService {
  @override
  Future<({Uri uri, LiveMediaFormat format})> resolve(
    Uri uri,
    Map<String, String> headers, {
    bool refresh = false,
  }) async => uri.path == '/redirect'
      ? (uri: uri.resolve('/live.m3u8'), format: LiveMediaFormat.hls)
      : (uri: uri, format: LiveMediaFormat.unknown);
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
