import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/tvbox_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _spider(int index) => Uint8List.fromList(
  utf8.encode('''
# fixture source $index
class Spider:
    def homeContent(self, filter):
        return {"class": [], "list": []}
'''),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory storage;
  late ProviderContainer container;
  late TvBoxService service;

  setUp(() async {
    storage = await Directory.systemTemp.createTemp('dtv-tvbox-stress-');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => storage.path,
        );
    TvBoxService.debugForceSupported = true;
    container = ProviderContainer();
    service = container.read(tvBoxServiceProvider);
  });

  tearDown(() async {
    container.dispose();
    TvBoxService.debugForceSupported = false;
    if (await storage.exists()) await storage.delete(recursive: true);
  });

  test('adding 20 sources one by one stays fast and complete', () async {
    final watch = Stopwatch()..start();
    final perAdd = <int>[];
    for (var i = 0; i < 20; i++) {
      final single = Stopwatch()..start();
      await service.add('源$i.py', _spider(i));
      perAdd.add(single.elapsedMilliseconds);
    }
    watch.stop();
    expect((await service.sources()).length, 20);
    // No accumulation: the last adds must not be dramatically slower
    // than the first ones (the Windows freeze report was add N hanging).
    final first = perAdd.take(5).reduce((a, b) => a + b) / 5;
    final last = perAdd.skip(15).reduce((a, b) => a + b) / 5;
    expect(last, lessThan(first * 5 + 250));
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });

  test('batch addMany imports 20, skips duplicates and bad files', () async {
    final result = await service.addMany([
      for (var i = 0; i < 20; i++) (filename: '批量$i.py', bytes: _spider(i)),
      (filename: '重复.py', bytes: _spider(0)),
      (
        filename: '坏文件.py',
        bytes: Uint8List.fromList(utf8.encode('print(1)')),
      ),
      (filename: '不是py.txt', bytes: _spider(99)),
    ]);
    expect(result.added, 20);
    expect(result.errors.length, 3);
    expect((await service.sources()).length, 20);
    // No half-written files for rejected entries: exactly 20 .py files.
    final dir = Directory('${storage.path}/tvbox-sources');
    final files = await dir
        .list()
        .where((e) => e.path.endsWith('.py'))
        .length;
    expect(files, 20);
  });

  test('concurrent adds are serialized, none lost', () async {
    await Future.wait([
      for (var i = 0; i < 10; i++) service.add('并发$i.py', _spider(100 + i)),
    ]);
    expect((await service.sources()).length, 10);
  });

  test('validateScriptBytes rejects binary and non-spider content', () {
    expect(
      () => TvBoxService.validateScriptBytes(Uint8List.fromList([0, 1, 2])),
      throwsFormatException,
    );
    expect(
      () => TvBoxService.validateScriptBytes(
        Uint8List.fromList(utf8.encode('x = 1')),
      ),
      throwsFormatException,
    );
    TvBoxService.validateScriptBytes(_spider(1)); // must not throw
  });
}
