import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:echotv/services/tvbox_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:serious_python_platform_interface/serious_python_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:serious_python_windows/serious_python_windows.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bundle = Platform.environment['DTV_TVBOX_SMOKE_ROOT'];

  test(
    'packaged Windows TVBox runtime imports and uses a Spider',
    () async {
      final root = bundle!;
      final storage = await Directory.systemTemp.createTemp('dtv-tvbox-');
      addTearDown(() => storage.delete(recursive: true));
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => storage.path,
          );
      final platform = SeriousPythonPlatform.instance;
      addTearDown(() => SeriousPythonPlatform.instance = platform);
      // The Flutter test process runs outside the release bundle. Load the
      // bundled runtime so the Windows loader can resolve the bridge's imports.
      for (final name in ['vcruntime140.dll', 'vcruntime140_1.dll']) {
        DynamicLibrary.open(p.join(root, name));
      }
      final python = Directory(root).listSync().whereType<File>().singleWhere(
        (file) => RegExp(r'^python3\d+\.dll$').hasMatch(p.basename(file.path)),
      );
      DynamicLibrary.open(python.path);
      DynamicLibrary.open(p.join(root, 'python3.dll'));
      DartBridge.open(p.join(root, 'dart_bridge.dll'));
      SeriousPythonPlatform.instance = _PackagedPython(root);

      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(tvBoxServiceProvider);
      const filename = '离线测试源.py';
      await service.add(filename, Uint8List.fromList(utf8.encode(_spider)));
      final source = (await service.sources()).single;
      expect(source.filename, filename);
      expect(source.enabled, isTrue);
      expect(
        (await service.browse(source, 'home', [true]))['class'],
        isNotEmpty,
      );
      expect((await service.search(source, '离线测试')).single.id, 'test');
      final detail = await service.browse(source, 'detail', [
        ['test'],
      ]);
      final episode = service.videos(source, detail).single.playGroups.single;
      final playback = await service.resolve(
        source,
        episode.name,
        episode.urls.single,
      );
      expect(playback.url.toString(), 'https://example.test/test.m3u8');
      expect(playback.headers, {'referer': 'https://example.test/'});

      final provided = Platform.environment['DTV_TVBOX_SAMPLE_FILES'];
      if (provided != null) {
        for (final filename in provided.split(';')) {
          final file = File(filename);
          await service.add(p.basename(file.path), await file.readAsBytes());
        }
        expect(
          await service.sources(),
          hasLength(1 + provided.split(';').length),
        );
      }
    },
    skip: !Platform.isWindows || bundle == null,
  );
}

class _PackagedPython extends SeriousPythonWindows {
  _PackagedPython(this.root);

  final String root;

  @override
  Future<String> prepareApp() async => p.join(root, 'app');

  @override
  Future<String?> run(
    String appPath, {
    String? script,
    List<String>? modulePaths,
    Map<String, String>? environmentVariables,
    bool? sync,
  }) {
    // Flutter's test executable lives outside the Windows release bundle.
    final bundledPaths = [
      p.dirname(appPath),
      p.join(root, 'Lib'),
      p.join(root, 'DLLs'),
      p.join(root, 'site-packages'),
      ...?modulePaths,
    ];
    return super.run(
      appPath,
      script: script,
      modulePaths: bundledPaths,
      environmentVariables: {
        ...?environmentVariables,
        'PYTHONHOME': root,
        'PYTHONPATH': bundledPaths.join(';'),
      },
      sync: sync,
    );
  }
}

const _spider = r'''
from base.spider import Spider as BaseSpider

class Spider(BaseSpider):
    def homeContent(self, filter):
        return {'class': [{'type_id': '1', 'type_name': '本地'}]}

    def categoryContent(self, tid, pg, filter, extend):
        return self.searchContent('', False)

    def searchContent(self, key, quick):
        return {'list': [{'vod_id': 'test', 'vod_name': '离线测试'}]}

    def detailContent(self, ids):
        return {'list': [{'vod_id': ids[0], 'vod_name': '离线测试',
                          'vod_play_from': '直连', 'vod_play_url': '正片$episode'}]}

    def playerContent(self, flag, id, vipFlags):
        return {'url': 'https://example.test/test.m3u8',
                'header': {'Referer': 'https://example.test/'}}
''';
