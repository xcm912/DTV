import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:echotv/services/iduanju_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<String> _evaluate(String script) async {
  final native = Platform.environment['DTV_IDUANJU_WORKER'];
  final process = await Process.start(native ?? 'node', [
    if (native == null) ...[
      '-e',
      'const fs=require("node:fs"),vm=require("node:vm");'
          'Promise.resolve(vm.runInNewContext(fs.readFileSync(0,"utf8"),{},'
          '{timeout:1000})).then(s=>process.stdout.write(s));',
    ],
  ]);
  final result = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(utf8.encode(script));
  await process.stdin.close();
  final code = await process.exitCode;
  if (code != 0) throw StateError('JS exited with $code: ${await errors}');
  return result;
}

bool _hasEngine() {
  if (Platform.environment.containsKey('DTV_IDUANJU_WORKER')) return true;
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

String _bundle(String script, {String version = '1.0.0', String? digest}) => jsonEncode({
  'manifest': {
    'schema': 1, 'type': 'video', 'id': 'com.test.publicvideo', 'adult': false,
    'name': '测试站源', 'version': version, 'entry': 'main.js',
    'permissions': {'http': ['example.test'], 'media': ['*.example.test'], 'storage': true},
    'capabilities': ['home', 'search', 'detail', 'play'],
    'integrity': {'files': {'main.js': digest ?? 'sha256-${base64Encode(sha256.convert(utf8.encode(script)).bytes)}'}},
  },
  'files': {'main.js': script},
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('subscription resolves its real package layout and persists separately from installs', () async {
    final service = IduanJuService();
    final url = Uri.parse(IduanJuService.official);
    final catalog = await service.parse(
      '{"name":"公开目录","plugins":[{"id":"org.example.fixture","manifest":"packages/sample.idjplugin"}]}',
      origin: url,
    ) as IduanJuSubscription;
    expect(catalog.pluginUrl(catalog.entries.single).path, '/idj-plugins/packages/sample.idjplugin');
    await service.saveSubscription(catalog);
    expect((await service.subscriptions()).single.name, '公开目录');
    expect(await service.plugins(), isEmpty);
    await service.removeSubscription(url);
    expect(await service.subscriptions(), isEmpty);
  });

  test('plugin IDs, checksums, media domains and updates are enforced', () async {
    final service = IduanJuService();
    const script = 'export default {home(){return {items:[]}}};';
    final plugin = await service.parse(_bundle(script, version:'1.3.0')) as IduanJuPlugin;
    expect(plugin.media('https://cdn.example.test/path.m3u8'), isNotNull);
    expect(plugin.media('https://example.test/path.m3u8'), isNull);
    expect(plugin.media('https://cdn.example.test.evil.test/video'), isNull);
    expect(plugin.media('https://cdn.example.test:8080/video'), isNull);
    expect(service.parse(_bundle(script,digest:'invalid')), throwsFormatException);
    await service.install(plugin);
    await service.manage(plugin.id, enabled:false);
    final updated = await service.parse(_bundle(script,version:'1.6.0')) as IduanJuPlugin;
    await service.install(updated);
    expect((await service.plugins()).single.enabled,isFalse);
    expect(service.install(plugin),throwsFormatException);
  });

  test('async plugin stores state and sandbox denies undeclared HTTP', () async {
    final service = IduanJuService(evaluate:_evaluate);
    final plugin = await service.parse(_bundle('''
export default {
  async home() {
    const count = (host.storage.get('runs') || 0) + 1;
    host.storage.set('runs', count);
    const hash = host.crypto.md5('DTV');
    let failure;
    try { await host.http.get('https://elsewhere.test/'); }
    catch (e) { failure = e.message; }
    return { count, hash, failure, globals: [typeof fetch, typeof eval, typeof Function,
      typeof ((async () => {}).constructor)] };
  }
};
''')) as IduanJuPlugin;
    final home = await service.call(plugin,'home');
    expect(home['count'],1);
    expect(home['hash'],md5.convert(utf8.encode('DTV')).toString());
    expect(home['failure'],contains('未声明'));
    expect(home['globals'],List.filled(4,'undefined'));
    expect((await service.call(plugin,'home'))['count'],2);
  }, skip: !_hasEngine());

  test('M3U converts into a searchable, playable live plugin', () async {
    final service = IduanJuService(evaluate:_evaluate);
    final plugin = await service.parse('''
#EXTM3U
#EXTINF:-1 group-title="公开频道",动画频道
#EXTVLCOPT:http-referrer=https://media.example.test/player
https://media.example.test/live/index.m3u8
''') as IduanJuPlugin;
    expect(plugin.type,'live');
    expect(idjRows((await service.call(plugin,'home'))['categories']).single['name'],'公开频道');
    final result = await service.call(plugin,'search',{'keyword':'动画','page':1});
    final item = idjRows(result['items']).single;
    final detail = await service.call(plugin,'detail',{'id':item['id']});
    expect(idjRows(detail['lines']).single['name'],'公开频道');
    final playback = await service.call(plugin,'play',{'episodeId':item['id']});
    final stream = idjRows(playback['streams']).single;
    expect(plugin.media(stream['url'])!.path,'/live/index.m3u8');
    expect(idjObject(stream['headers'])['referer'],'https://media.example.test/player');
  }, skip: !_hasEngine());
}
