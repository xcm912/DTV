import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:echotv/services/hiker_http.dart';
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

  test('playback media checks declared domains before using plugin metadata', () async {
    final service = IduanJuService();
    final plugin = await service.parse(_bundle('export default {};')) as IduanJuPlugin;
    final uri = Uri.parse('https://cdn.example.test/video.mp4');
    final media = await service.openMedia(plugin, uri, const {'format': 'mp4'}, const {'referer': 'fixture'});
    expect(media.url, uri);
    expect(media.headers, {'referer': 'fixture'});
    await expectLater(service.openMedia(plugin, Uri.parse('https://outside.test/video.mp4'),
      const {'format': 'mp4'}, const {}), throwsFormatException);
    await expectLater(service.openMedia(plugin, uri,
      const {'format': 'mp4', 'key': 'invalid'}, const {}), throwsFormatException);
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

  test('official HTTP contract passes typed JSON, binary payloads and request deadlines', () async {
    final requested = <String>[];
    final service = IduanJuService(evaluate: _evaluate, request: (uri, {
      required allowUri, method = 'GET', headers = const {}, body, responseType = '',
      timeout = const Duration(seconds: 9), followRedirects = true,
    }) async {
      requested.add(uri.path);
      expect(allowUri(uri), isTrue);
      if (uri.path == '/chapters') {
        expect(method, 'GET');
        expect(timeout, const Duration(milliseconds: 3500));
        return HikerHttp.pluginResponse(utf8.encode('{"data":{"chapters":["第一章"]}}'),
          responseType: responseType, status: 200, headers: const {}, uri: uri);
      }
      if (uri.path == '/binary') {
        expect(method, 'POST');
        expect(body, [0, 255, 128]);
        expect(followRedirects, isFalse);
        return HikerHttp.pluginResponse([0, 255, 128],
          responseType: responseType, status: 200, headers: const {}, uri: uri);
      }
      throw StateError('unexpected request: ${uri.path}');
    });
    final plugin = await service.parse(_bundle('''
export default {
  async detail() {
    try {
      const r = await host.http.get("https://example.test/chapters", {responseType:"json",timeout:3500});
      return {chapters:r.body.data.chapters};
    } catch (_) {
      await host.http.get("https://example.test/mirror");
      return {};
    }
  },
  async play() {
    const r = await host.http.request({url:"https://example.test/binary",method:"POST",
      body:"AP+A",bodyType:"base64",responseType:"base64",redirect:"manual"});
    return {hex:host.codec.base64Decode(r.body,{to:"hex"})};
  }
};
''')) as IduanJuPlugin;
    expect((await service.call(plugin, 'detail'))['chapters'], ['第一章']);
    expect((await service.call(plugin, 'play'))['hex'], '00ff80');
    expect(requested, ['/chapters', '/binary']);
  }, skip: !_hasEngine());

  test('plugin fallbacks run after a real failure and parallel calls are not duplicated', () async {
    final calls = <String>[];
    final service = IduanJuService(evaluate: _evaluate, request: (uri, {
      required allowUri, method = 'GET', headers = const {}, body, responseType = '',
      timeout = const Duration(seconds: 9), followRedirects = true,
    }) async {
      calls.add(uri.path);
      if (uri.path == '/unavailable') throw const SocketException('fixture failure');
      return HikerHttp.pluginResponse(utf8.encode(uri.path),
        responseType: responseType, status: 200, headers: const {}, uri: uri);
    });
    final plugin = await service.parse(_bundle('''
export default {
  async home() {
    let primary;
    try { primary = await host.http.get("https://example.test/unavailable"); }
    catch (_) { primary = await host.http.get("https://example.test/secondary"); }
    const digest = host.crypto.md5(primary.body);
    const results = await Promise.all(["/a", "/b"].map(path =>
      host.http.get("https://example.test" + path, {responseType:"text"})));
    return {digest, results:results.map(r => r.body)};
  }
};
''')) as IduanJuPlugin;
    final data = await service.call(plugin, 'home');
    expect(data['digest'], md5.convert(utf8.encode('/secondary')).toString());
    expect(data['results'], ['/a', '/b']);
    expect(calls, ['/unavailable', '/secondary', '/a', '/b']);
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
