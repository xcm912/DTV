import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/hiker_runtime.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<String> _evaluate(String source) async {
  final process = await Process.start('node', [
    '-e',
    'const fs = require("node:fs"), vm = require("node:vm");'
        'process.stdout.write(vm.runInNewContext(fs.readFileSync(0, "utf8"), {}, {timeout: 900}));',
  ]);
  final stdout = process.stdout.transform(utf8.decoder).join();
  final stderr = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(utf8.encode(source));
  await process.stdin.close();
  final exit = await process.exitCode;
  if (exit != 0) throw FormatException(await stderr);
  return stdout;
}

bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'supports isolated module exports and links between reading pages',
    () async {
      const source = HikerSource('reader', {
        'title': '阅读测试',
        'url': 'hiker://empty',
        'find_rule': r'js:$.require("catalog").home()',
        'pages': [
          {
            'path': 'catalog',
            'rule': r'''
          $.exports = { home() { $.require('ui').show(); } };
        ''',
          },
          {
            'path': 'ui',
            'rule': r'''
          $.exports = { show() { setResult([
            { title: '阅读第一章', col_type: 'text_2', url: 'hiker://page/read?chapter=1' }
          ]); } };
        ''',
          },
          {
            'path': 'read',
            'rule': r'''
          setResult([
            { title: '正文 ' + getParam('chapter'), col_type: 'rich_text' },
            { pic_url: 'https://fixture.test/chapter.png', col_type: 'pic_1_full' },
            { title: '下一章', url: 'hiker://page/read?chapter=2', col_type: 'text_2' }
          ]);
        ''',
          },
        ],
      });
      final service = HikerService(
        runtime: HikerRuntime(
          evaluate: _evaluate,
          loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
        ),
      );
      final item = (await service.browse(source)).videos.single;
      final detail = await service.detail(source, item);
      expect(detail.lines, isEmpty);
      expect(detail.content.first.text, '正文 1');
      expect(detail.content[1].image, 'https://fixture.test/chapter.png');
      expect(detail.content.last.target, 'hiker://page/read?chapter=2');
    },
    skip: !_hasNode(),
  );

  test(
    'uses published free episode addresses and omits locked episodes',
    () async {
      final requests = <String>[];
      Future<String> read(
        Uri uri, {
        String method = 'GET',
        Map<String, String> headers = const {},
        String? body,
        Duration timeout = const Duration(seconds: 5),
        int maxBytes = 1000000,
      }) async {
        expect(method, 'GET');
        requests.add(uri.path);
        return jsonEncode({
          'id': 'fixture',
          'episodes': [
            {
              'indexNo': 1,
              'locked': false,
              'seoContentUrl': 'https://fixture.test/01.m3u8',
            },
            {
              'indexNo': 2,
              'locked': false,
              'seoContentUrl': 'https://fixture.test/02.m3u8',
            },
            {'indexNo': 3, 'locked': true},
          ],
        });
      }

      const source = HikerSource('drama', {
        'title': '短剧测试',
        'url': 'hiker://empty',
        'find_rule':
            r'''js:setResult([{ title: '短剧', col_type: 'movie_3', url: 'hiker://empty?id=fixture@rule=js:$.require("detail")' }])''',
        'pages': [
          {
            'path': 'detail',
            'rule': r'''
          const data = JSON.parse(fetch('https://above.pirelto.cc/api/toc/v1/dramas/' + getParam('id')));
          setResult(data.episodes.map(episode => ({
            title: '第' + episode.indexNo + '集',
            url: $('hiker://empty').lazyRule(function () { throw Error('No direct address'); }),
            col_type: 'text_2'
          })));
        ''',
          },
        ],
      });
      final service = HikerService(
        runtime: HikerRuntime(
          evaluate: _evaluate,
          read: read,
          loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
        ),
      );
      final movie = (await service.browse(source)).videos.single;
      final line = (await service.detail(source, movie)).lines.single;
      expect(line.titles, ['第1集', '第2集']);
      final first = await service.playback(source, line.urls.first);
      final second = await service.playback(source, line.urls.last);
      expect([first.url.path, second.url.path], ['/01.m3u8', '/02.m3u8']);
      expect(requests, ['/api/toc/v1/dramas/fixture']);
    },
    skip: !_hasNode(),
  );

  test(
    'imports, browses, searches globally, opens details and resolves episodes',
    () async {
      SharedPreferences.setMockInitialValues({});
      const base = 'https://example.com';
      final requests = <Uri>[];
      final rule = jsonEncode({
        'title': '海阔测试站',
        'url': '$base/home',
        'search_url': '$base/search?kw=**',
        'find_rule': r'js:$.require("catalog").load()',
        'searchFind': r'js:$.require("catalog").load()',
        'pages': [
          {
            'path': 'catalog',
            'rule': r'''
            module.exports.load = function () {
              const items = JSON.parse(fetch(MY_URL));
              setResult(items.map(item => ({
                title: item.title, img: item.image, col_type: "movie_3",
                url: "hiker://empty?id=" + item.id + '@rule=js:$.require("hiker://page/episodes")'
              })));
            };
          ''',
          },
          {
            'path': 'episodes',
            'rule': r'''
            setResult([
              { title: "线路一", col_type: "text_1" },
              { title: "第1集", col_type: "text_2", url: $("hiker://empty").lazyRule(function (id) {
                return JSON.parse(fetch("https://example.com/play/" + id));
              }, getParam("id")) },
              { title: "线路二", col_type: "text_1" },
              { title: "第1集", col_type: "text_2", url: "https://example.com/backup.m3u8#isVideo=true#" }
            ]);
          ''',
          },
        ],
      });
      Future<String> read(
        Uri url, {
        String method = 'GET',
        Map<String, String> headers = const {},
        String? body,
        Duration timeout = const Duration(seconds: 5),
        int maxBytes = 1000000,
      }) async {
        requests.add(url);
        final data = switch (url.path) {
          '/rule' => rule,
          '/home' || '/search' => jsonEncode([
            {'id': 'vod1', 'title': '测试片', 'image': '$base/poster.jpg'},
          ]),
          '/play/vod1' => jsonEncode({
            'url': '$base/main.m3u8',
            'headers': {'Referer': '$base/'},
          }),
          _ => throw StateError('Unexpected request to ${url.path}'),
        };
        return data;
      }

      final service = HikerService(
        read: read,
        runtime: HikerRuntime(
          read: read,
          evaluate: _evaluate,
          loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
        ),
      );
      expect(await service.importText('$base/rule'), 1);
      expect(await service.importText(rule, local: true), 0);
      final source = (await service.sources()).single;
      expect((await service.browse(source)).videos.single.title, '测试片');

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final results = await container
          .read(cmsServiceProvider)
          .searchAllStream(
            [],
            '测试',
            extraSources: [() => service.search(source, '测试')],
          )
          .last;
      final movie = results.single;
      expect(movie.isHiker, isTrue);
      expect(movie.source, source.id);
      expect(
        requests
            .singleWhere((url) => url.path == '/search')
            .queryParameters['kw'],
        '测试',
      );

      final detail = await service.detail(source, movie);
      expect(detail.lines.map((line) => line.name), ['线路一', '线路二']);
      final playback = await service.playback(
        source,
        detail.lines.first.urls.single,
      );
      expect(playback.url.toString(), '$base/main.m3u8');
      expect(playback.headers, {'referer': '$base/'});

      await service.setEnabled(source, false);
      expect((await service.sources()).single.enabled, isFalse);
      await service.remove(source);
      expect(await service.sources(), isEmpty);
    },
    skip: !_hasNode(),
  );
}
