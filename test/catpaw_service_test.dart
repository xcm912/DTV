import 'dart:convert';
import 'dart:io';
import 'package:echotv/models/site.dart';
import 'package:echotv/services/catpaw_service.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'CatPaw videos have a separate identity and retain lines and opaque episode IDs',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(catPawServiceProvider);
      const source = CatPawSource('same', '猫爪测试源', 'source.js', true);
      final result = service.videos(source, {
        'list': [
          {
            'vod_id': 'same',
            'vod_name': '测试影片',
            'vod_play_from': r'高清$$$备用',
            'vod_play_url': r'第1集$opaque:123#第2集$opaque:456$$$正片$alt',
          },
        ],
      }).single;
      expect(result.isCatPaw, isTrue);
      expect(result.isTvBox, isFalse);
      expect(result.needsSourceDetail, isTrue);
      expect(result.playGroups.first.urls, ['opaque:123', 'opaque:456']);
      expect(result.playGroups.last.titles, ['正片']);
      final python = VideoDetail(
        id: 'same',
        title: '测试影片',
        poster: '',
        playGroups: [],
        source: 'same',
        sourceName: 'Python',
        isTvBox: true,
      );
      expect(result, isNot(python));
      expect({result, python}, hasLength(2));
    },
  );

  test(
    'CatPaw settings persist rename, configuration and enabled state',
    () async {
      const source = CatPawSource('same', '测试源', 'source.js', true);
      SharedPreferences.setMockInitialValues({
        'catpaw_js_sources_v1': [jsonEncode(source.toJson())],
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(catPawServiceProvider);
      await service.update(
        source.copyWith(
          name: '新名称',
          enabled: false,
          config: {'site': 'https://fixture.test/'},
        ),
      );
      final saved = (await service.sources()).single;
      expect(saved.name, '新名称');
      expect(saved.enabled, isFalse);
      expect(saved.config['site'], 'https://fixture.test/');
    },
  );

  test(
    'packaged Node runtime imports, searches, resolves and removes a source through Dart',
    () async {
      final storage = await Directory.systemTemp.createTemp('dtv-catpaw-dart-');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => storage.path,
          );
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      final container = ProviderContainer();
      final service = container.read(catPawServiceProvider);
      addTearDown(() async {
        await service.shutdown();
        container.dispose();
        HttpOverrides.global = previous;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
        if (await storage.exists()) await storage.delete(recursive: true);
      });
      await service.add('离线验证.js', Uint8List.fromList(utf8.encode(_fixture)));
      final source = (await service.sources()).single;
      expect(source.name, '猫爪离线验证');
      await expectLater(
        service.add('重复.js', Uint8List.fromList(utf8.encode(_fixture))),
        throwsFormatException,
      );
      final search = await service.search(source, '测试影片');
      expect(search.single.title, '测试影片');
      expect(search.single.isCatPaw, isTrue);
      final frontendResults = await container
          .read(cmsServiceProvider)
          .searchAllStream(
            [],
            '测试影片',
            catPawSources: [() => service.search(source, '测试影片')],
          )
          .toList();
      expect(frontendResults.last.single, search.single);
      final detail = await service.detail(source, search.single);
      final group = detail.playGroups.single;
      final playback = await service.resolve(
        source,
        group.name,
        group.urls.single,
      );
      expect(playback.url.toString(), 'https://fixture.test/video.m3u8');
      expect(playback.headers, {'referer': 'https://fixture.test/'});
      await service.remove(source);
      expect(await service.sources(), isEmpty);
    },
    skip: Platform.environment['DTV_CATPAW_NODE'] == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'closing CatPaw during first extraction releases its temporary storage',
    () async {
      final storage = await Directory.systemTemp.createTemp(
        'dtv-catpaw-close-',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => storage.path,
      );
      final container = ProviderContainer();
      final service = container.read(catPawServiceProvider);
      addTearDown(() async {
        await service.shutdown();
        container.dispose();
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await storage.exists()) await storage.delete(recursive: true);
      });
      final pending = service.add(
        '离线验证.js',
        Uint8List.fromList(utf8.encode(_fixture)),
      );
      final cancelled = expectLater(pending, throwsStateError);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await service.shutdown();
      await cancelled;
      await storage.delete(recursive: true);
      expect(await storage.exists(), isFalse);
    },
    skip: Platform.environment['DTV_CATPAW_NODE'] == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'the six supplied JS sources import and join the frontend search stream',
    () async {
      final storage = await Directory.systemTemp.createTemp(
        'dtv-catpaw-live-dart-',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => storage.path,
      );
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      final container = ProviderContainer();
      final service = container.read(catPawServiceProvider);
      addTearDown(() async {
        await service.shutdown();
        container.dispose();
        HttpOverrides.global = previous;
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await storage.exists()) await storage.delete(recursive: true);
      });
      final directory = Directory(Platform.environment['DTV_CATPAW_LIVE_DIR']!);
      final files = await directory
          .list()
          .where((file) => file is File && file.path.endsWith('.js'))
          .cast<File>()
          .toList();
      expect(files, hasLength(6));
      for (final file in files) {
        await service.add(file.uri.pathSegments.last, await file.readAsBytes());
      }
      final sources = await service.sources();
      expect(sources, hasLength(6));
      final report = <Map<String, dynamic>>[];
      final batches = await container
          .read(cmsServiceProvider)
          .searchAllStream(
            [],
            '斗罗大陆',
            catPawSources: [
              for (final source in sources)
                () async {
                  final record = <String, dynamic>{
                    'file': source.filename,
                    'source': source.name,
                    'import': 'passed',
                    'query': '斗罗大陆',
                  };
                  report.add(record);
                  try {
                    final results = await service.search(source, '斗罗大陆');
                    record['results'] = results.length;
                    record['titles'] = results
                        .take(3)
                        .map((video) => video.title)
                        .toList();
                    return results;
                  } catch (error) {
                    record['error'] = error.toString();
                    return <VideoDetail>[];
                  }
                },
            ],
          )
          .toList();
      final output = File('build/catpaw-dart-live-search.json');
      await output.writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
      );
      for (final item in report) {
        debugPrint(jsonEncode(item));
      }
      expect(batches.last, isNotEmpty);
      expect(
        batches.last.every(
          (video) => video.isCatPaw && video.needsSourceDetail,
        ),
        isTrue,
      );
      debugPrint(
        'Frontend search stream: ${batches.last.length} resources across ${batches.last.map((video) => video.source).toSet().length} CatPaw sources',
      );
    },
    skip:
        Platform.environment['DTV_CATPAW_LIVE_DIR'] == null ||
        Platform.environment['DTV_CATPAW_NODE'] == null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

const _fixture = r'''
module.exports={meta:{key:'offline',name:'猫爪离线验证',type:3},api:async app=>{
 app.post('/init',async()=>({}));
 app.post('/home',async()=>({class:[{type_id:'1',type_name:'电影'}]}));
 app.post('/category',async()=>({list:[]}));
 app.post('/search',async req=>({list:[{vod_id:'v1',vod_name:req.body.wd}]}));
 app.post('/detail',async req=>({list:[{vod_id:req.body.id,vod_name:'测试影片',vod_play_from:'高清',vod_play_url:'正片$opaque-id'}]}));
 app.post('/play',async()=>({parse:0,url:'https://fixture.test/video.m3u8',header:{Referer:'https://fixture.test/'}}));
}};
''';
