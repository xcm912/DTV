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
