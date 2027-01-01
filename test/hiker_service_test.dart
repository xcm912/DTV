import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:echotv/services/hiker_http.dart';
import 'package:echotv/services/hiker_runtime.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:flutter/services.dart';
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

  test('native evaluations serialise and survive failures (1.1.81 crash)', () async {
    // Detail aggregated search fires every mini-program at once;
    // concurrent native evaluations crashed the app on TV boxes.
    var running = 0;
    var peak = 0;
    Future<String> task(String name, {bool fail = false}) async {
      running++;
      peak = running > peak ? running : peak;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      running--;
      if (fail) throw const FormatException('boom');
      return name;
    }

    final results = await Future.wait([
      HikerRuntime.serializeNative(() => task('a')),
      HikerRuntime.serializeNative(() => task('b', fail: true))
          .then((_) => 'no-throw', onError: (Object _) => 'caught'),
      HikerRuntime.serializeNative(() => task('c')),
    ]);
    expect(results, ['a', 'caught', 'c']);
    expect(peak, 1);
  });

  test('android isolated evaluator round-trips via files and surfaces process death (1.1.82 crash)', () async {
    // 1.1.81 serialisation did not stop the TV-box segfault, so
    // Android rule evaluation moved to a separate :hiker
    // process. A native crash there must surface as a readable
    // FormatException, never take the app down.
    final directory = await Directory.systemTemp.createTemp('dtv-hiker-test');
    addTearDown(() => directory.delete(recursive: true));
    const channel = MethodChannel('dtv/hiker_eval_test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      final source = await File(args['input'] as String).readAsString();
      await File(args['output'] as String)
          .writeAsString('{"echo":${jsonEncode(source)}}');
      return true;
    });
    final ok = await HikerRuntime.runAndroidIsolatedForTest(
      'rule-code',
      channel: channel,
      tempDirectory: () async => directory,
    );
    expect(jsonDecode(ok), {'echo': 'rule-code'});

    // A single process death retries once on a fresh process
    // and succeeds without surfacing 异常退出 (Jason 1.1.82:
    // tapping a title always showed it).
    var attempts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      attempts++;
      if (attempts == 1) {
        throw PlatformException(
          code: 'hiker_eval_crashed',
          message: '海阔规则运行组件异常退出，已隔离重启，请重试',
        );
      }
      final args = call.arguments as Map;
      await File(args['output'] as String).writeAsString('{"retried":true}');
      return true;
    });
    final retried = await HikerRuntime.runAndroidIsolatedForTest(
      'rule-code',
      channel: channel,
      tempDirectory: () async => directory,
    );
    expect(jsonDecode(retried), {'retried': true});
    expect(attempts, 2);

    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'hiker_eval_crashed',
        message: '海阔规则运行组件异常退出，已隔离重启，请重试',
      );
    });
    await expectLater(
      HikerRuntime.runAndroidIsolatedForTest(
        'rule-code',
        channel: channel,
        tempDirectory: () async => directory,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('异常退出'),
        ),
      ),
    );
  });

  test('Java Base64 and gzip roundtrip UTF-8 bytes for drama rules', () async {
    final result = await HikerRuntime(evaluate: _evaluate).run(rule: const {},state:const {},
      url:'hiker://empty',action:'lazy',code: '''
      var bytes = new java.lang.String('红果+/短剧').getBytes('UTF-8');
      var encoded = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
      var decoded = java.util.Base64.getUrlDecoder().decode(new java.lang.String(encoded));
      var output = new java.io.ByteArrayOutputStream();
      var gz = new java.util.zip.GZIPOutputStream(output); gz.write(decoded); gz.close();
      var gzipInput = new java.util.zip.GZIPInputStream(new java.io.ByteArrayInputStream(output.toByteArray()));
      var buffer = java.lang.reflect.Array.newInstance(java.lang.Byte.TYPE,8192);
      var plain = new java.io.ByteArrayOutputStream(), n;
      while((n=gzipInput.read(buffer))>0) plain.write(buffer,0,n);
      String(new java.lang.String(plain.toByteArray(),'UTF-8'));
    ''');
    expect(result['result'],'红果+/短剧');
  },skip:!_hasNode());

  test('music markers yield a clean playable audio address', () async {
    const source = HikerSource('fm',{'title':'电台','url':'hiker://empty',
      'find_rule':"setResult([{title:'电台',col_type:'movie_3',url:'https://fixture.test/live/64k.mp3?sign=abc#isMusic=true#'}]);"});
    final service=HikerService(runtime:HikerRuntime(evaluate:_evaluate));
    final item=(await service.browse(source)).videos.single;
    final detail=await service.detail(source,item);
    expect(detail.lines.single.urls.length,1);
    final playback=await service.playback(source,detail.lines.single.urls.single);
    expect(playback.url.toString(),'https://fixture.test/live/64k.mp3?sign=abc');
  },skip:!_hasNode());

  test('search replaces a cached rule keyword and supplies input as the new keyword', () async {
    const source = HikerSource('keyword', {
      'title': '关键词规则', 'col_type': 'movie_3', 'url': 'hiker://empty',
      'search_url': 'hiker://empty##/search/**/fypage',
      'find_rule': "putMyVar('aigo_kw','旧关键词'); setResult([]);",
      'searchFind': "setResult([{title:getVar('aigo_kw') || input,url:'https://fixture.test/film',pic_url:'https://fixture.test/poster'}]);",
    });
    final service = HikerService(runtime: HikerRuntime(evaluate: _evaluate));
    await service.browse(source);
    expect((await service.search(source, '新关键词')).single.title, '新关键词');
    expect((await service.search(source, '另一个关键词')).single.title, '另一个关键词');
    final result = await HikerRuntime(evaluate: _evaluate).run(
      rule: const {}, state:const {}, code: 'setResult([{title:input}]);', url:'hiker://empty', action:'search', keyword:'首页查询',
    );
    expect((result['items'] as List).single['title'], '首页查询');
  }, skip: !_hasNode());

  for (final explicitPage in [false, true]) {
    test('bundled search with no searchFind (separate page: $explicitPage)', () async {
      final program = HikerSource('library', {
      'title': '测试小程序',
      'url': 'hiker://empty',
      'search_url': 'hiker://empty?kw=**',
      'find_rule': r'js:$.require("catalog").home()',
      'col_type': 'movie_3',
      'pages': [{
        'path': 'catalog',
        'rule': r'''$.exports = {
          home: () => setResult([{title:'首页', url:'https://fixture.test/home'}]),
          search: () => setResult([{title:getParam('kw') + ':' + MY_PAGE,
            url:'https://fixture.test/result'}]),
        };''',
      }, if (explicitPage) {
        'path': 'hiker://empty',
        'rule': r'''js:$.require("catalog").search();''',
      }],
      });
      final service = HikerService(runtime: HikerRuntime(evaluate: _evaluate));
      expect((await service.browse(program)).videos.single.title, '首页');
      expect((await service.searchPage(program, '绘画 课', page: 2)).videos.single.title, '绘画 课:2');
    }, skip: !_hasNode());
  }

  test('batch requests keep shared headers and honor a per-entry override', () async {
    final requests = <String, Map<String, String>>{};
    final runtime = HikerRuntime(evaluate: _evaluate, read: (
      url, {method = 'GET', headers = const {}, body,
      timeout = const Duration(seconds: 12), maxBytes = 1000}
    ) async {
      requests[url.path] = headers;
      return url.path;
    });
    final result = await runtime.run(
      rule: const {}, url: 'https://fixture.test/', action: 'lazy', state: const {},
      code: '''JSON.stringify(batchFetch([
        '/one', {url: '/two', options: {headers: {'X-Line': 'second'}}}
      ], {headers: {'Referer': 'https://fixture.test/', 'X-Line': 'first'}}))''',
    );
    expect(jsonDecode(result['result'] as String), ['/one', '/two']);
    expect(requests, {
      '/one': {'referer': 'https://fixture.test/', 'x-line': 'first'},
      '/two': {'referer': 'https://fixture.test/', 'x-line': 'second'},
    });
  }, skip: !_hasNode());

  test('HTTP bridge sends fixed-length POST bodies and preserves binary replies', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = _LoopbackClient(_FixtureHttpOverrides().createHttpClient(null));
    addTearDown(() => server.close(force: true));
    final requests = <({int length, List<int> bytes, String? type})>[];
    const raw = [0xc3, 0xa9, 0, 0xff];
    server.listen((request) async {
      final bytes = await request.expand((chunk) => chunk).toList();
      requests.add((length: request.contentLength, bytes: bytes, type: request.headers.value('content-type')));
      request.response.headers.contentType = ContentType.binary;
      request.response.add(requests.length == 1 ? raw : const [0xc3, 0xa9]);
      await request.response.close();
    });
    final address = Uri.http('127.0.0.1:${server.port}', '/bootstrap');
    final binary = await HttpOverrides.runZoned(
      () => HikerHttp.read(address, method: 'POST', body: ''),
      createHttpClient: (_) => client,
    );
    expect(binary.codeUnits, raw);
    const body = '{"text":"短剧"}';
    final secondClient = _LoopbackClient(_FixtureHttpOverrides().createHttpClient(null));
    final second = await HttpOverrides.runZoned(
      () => HikerHttp.read(address, method: 'POST', body: body, headers: {'content-type': 'application/json'}),
      createHttpClient: (_) => secondClient,
    );
    expect(second.codeUnits, [0xc3, 0xa9]);
    expect(requests.map((request) => request.length), [0, utf8.encode(body).length]);
    expect(requests.first.bytes, isEmpty);
    expect(utf8.decode(requests.last.bytes), body);
    expect(requests.last.type, 'application/json');
  });

  test('retries a cold Windows rule worker without leaving the page', () async {
    var workerCalls = 0;
    final evaluate = HikerWindowsEvaluator((source) async {
      if (++workerCalls == 1) throw const HikerWindowsTransportError.timeout();
      return source;
    }, (_) async => fail('A fresh worker responded'));
    expect(await evaluate('page'), 'page');
    expect(workerCalls, 2);
  });

  test('HTTP bridge can connect through the second resolved address', () async {
    final addresses = await InternetAddress.lookup('localhost');
    if (addresses.map((address) => address.type).toSet().length < 2) {
      markTestSkipped('localhost resolves to one address family');
      return;
    }
    final alternate = addresses.firstWhere(
      (address) => address.type != addresses.first.type,
    );
    final server = await HttpServer.bind(alternate, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.write('ok');
      await request.response.close();
    });
    final uri = Uri.http('localhost:${server.port}', '/');
    await HttpOverrides.runZoned(() async {
      await expectLater(HikerHttp.read(uri), throwsFormatException);
      expect(await HikerHttp.read(uri, localOrigin: uri), 'ok');
    }, createHttpClient: _FixtureHttpOverrides().createHttpClient);
  });

  test('falls back after repeated worker timeouts and recovers from browser startup errors', () async {
    var workerCalls = 0;
    var webViewCalls = 0;
    final evaluate = HikerWindowsEvaluator((_) async {
      if (++workerCalls <= 2) {
        throw const HikerWindowsTransportError.timeout();
      }
      return 'worker';
    }, (_) async {
      if (++webViewCalls == 2) {
        throw const HikerWindowsTransportError('WebView unavailable');
      }
      return 'webview';
    });
    expect(await evaluate('page'), 'webview');
    expect(await evaluate('page'), 'worker');
    expect(await evaluate('page'), 'worker');
    expect(workerCalls, 4);
    expect(webViewCalls, 2);
  });

  test('Windows bundled rules use WebView and report both missing engines clearly', () async {
    var workerCalls = 0;
    final working = HikerWindowsEvaluator((_) async {
      workerCalls++;
      throw const HikerWindowsTransportError('native process crashed');
    }, (_) async => 'webview-result');
    expect(await working('bundled rule', preferWebView: true), 'webview-result');
    expect(workerCalls, 0);
    final unavailable = HikerWindowsEvaluator((_) async {
      throw const HikerWindowsTransportError('native process crashed');
    }, (_) async {
      throw const HikerWindowsTransportError('webview unavailable');
    });
    await expectLater(unavailable('bundled rule', preferWebView: true),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('WebView2 Runtime'))));
    var fallbackCalls = 0;
    final scriptError = HikerWindowsEvaluator((_) async {fallbackCalls++; return 'native';},
      (_) async => throw const FormatException('invalid rule syntax'));
    await expectLater(scriptError('bundled rule', preferWebView: true), throwsFormatException);
    expect(fallbackCalls, 0);
  });

  test('pre-rule declarations coexist with page declarations and state', () async {
    const source = HikerSource('legacy', {
      'title': '分阶段短剧',
      'col_type': 'movie_3',
      'url': 'https://fixture.test/home?class=fyclass&page=fypage',
      'search_url': 'https://fixture.test/search',
      'class_url': '1&2',
      'preRule': r'''js:
        let html = post('https://fixture.test/session', { body: '' });
        putVar('headers', { authorization: JSON.parse(html).session });
        function displayName(value) { return value.title; }
      ''',
      'find_rule': r'''js:
        let html = request(MY_URL, { headers: JSON.parse(getVar('headers')) });
        setResult(JSON.parse(html).map(value => ({ title: displayName(value), url: value.url })));
      ''',
      'searchFind': r'''js:
        let html = post(MY_URL, { headers: JSON.parse(getVar('headers')), body: { text: KEY } });
        setResult(JSON.parse(html));
      ''',
      'detail_find_rule': r'''js:
        let html = request(MY_URL, { headers: JSON.parse(getVar('headers')) });
        setResult(JSON.parse(html));
      ''',
    });
    final requests = <String>[];
    Future<String> read(
      Uri uri, {
      String method = 'GET',
      Map<String, String> headers = const {},
      String? body,
      Duration timeout = const Duration(seconds: 5),
      int maxBytes = 1000000,
    }) async {
      requests.add(uri.path);
      if (uri.path == '/session') {
        expect(method, 'POST');
        expect(body, '');
        return '{"session":"fixture"}';
      }
      expect(headers['authorization'], 'fixture');
      if (uri.path == '/detail') {
        return '[{"title":1,"col_type":"text_4","url":"https://fixture.test/stream"}]';
      }
      if (uri.path == '/home') {
        expect(uri.queryParameters, {'class': '1', 'page': '2'});
      } else {
        expect(method, 'POST');
        expect(headers['content-type'], 'application/json');
        expect(jsonDecode(body!), {'text': '短剧'});
      }
      return '[{"title":"短剧样本","url":"https://fixture.test/detail"}]';
    }

    final service = HikerService(runtime: HikerRuntime(
      evaluate: _evaluate, read: read,
      loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
    ));
    final item = (await service.browse(source, page: 2)).videos.single;
    expect(item.title, '短剧样本');
    expect((await service.search(source, '短剧')).single.id, item.id);
    final line = (await service.detail(source, item)).lines.single;
    expect(line.titles, ['1']);
    expect(line.urls, ['https://fixture.test/stream']);
    expect(requests, ['/session', '/home', '/session', '/search', '/session', '/detail']);
  }, skip: !_hasNode());

  test('keeps navigation and reports an upstream error for an empty catalogue', () async {
    const source = HikerSource('navigation', {
      'title': '分类测试',
      'url': 'hiker://empty',
      'find_rule': r'''js:
        try { fetch('https://fixture.test/catalog'); } catch (_) {}
        setResult([
          {title:'分类', col_type:'scroll_button', url:$('hiker://empty').lazyRule(() => '')},
          {title:'暂无数据', col_type:'text_center_1', url:'hiker://empty'}
        ]);
      ''',
    });
    final service = HikerService(runtime: HikerRuntime(
      evaluate: _evaluate,
      loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
      read: (uri, {method = 'GET', headers = const {}, body, timeout = const Duration(seconds: 1), maxBytes = 2000000}) async {
        throw const HttpException('HTTP 503');
      },
    ));
    final page = await service.browse(source);
    expect(page.controls.single.title, '分类');
    expect(page.videos, isEmpty);
    expect(page.message, '站点 fixture.test 返回 HTTP 503');
  }, skip: !_hasNode());

  test('supports isolated module exports and links between reading pages', () async {
    const source = HikerSource('reader', {
      'title': '阅读测试',
      'url': 'hiker://empty',
      'find_rule': r'js:$.require("catalog").home()',
      'pages': [
        {'path': 'catalog', 'rule': r'''
          $.exports = { home() { $.require('ui').show(); } };
        '''},
        {'path': 'ui', 'rule': r'''
          $.exports = { show() { setResult([
            { title: '阅读第一章', col_type: 'text_2', url: 'hiker://page/read?chapter=1' }
          ]); } };
        '''},
        {'path': 'read', 'rule': r'''
          setResult([
            { title: '正文 ' + getParam('chapter'), col_type: 'rich_text' },
            { pic_url: 'https://fixture.test/chapter.png', col_type: 'pic_1_full' },
            { title: '下一章', url: 'hiker://page/read?chapter=2', col_type: 'text_2' }
          ]);
        '''},
      ],
    });
    final service = HikerService(runtime: HikerRuntime(
      evaluate: _evaluate,
      loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
    ));
    final item = (await service.browse(source)).videos.single;
    final detail = await service.detail(source, item);
    expect(detail.lines, isEmpty);
    expect(detail.content.first.text, '正文 1');
    expect(detail.content[1].image, 'https://fixture.test/chapter.png');
    expect(detail.content.last.target, 'hiker://page/read?chapter=2');
  }, skip: !_hasNode());

  test('legacy rules can use signed bytes, MD5, AES and zlib without Java', () async {
    final compressed = base64Encode(zlib.encode([1, 2, 128, 255]));
    final large = List<int>.filled(63000, 97);
    final runtime = HikerRuntime(
      evaluate: _evaluate,
      loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
    );
    final result = await runtime.run(
      rule: {'title': '兼容测试'},
      code: r'''
        const bytes = java.lang.reflect.Array.newInstance(java.lang.Byte.TYPE, 3);
        bytes.set([97, 98, 99]);
        const b64 = java.util.Base64.getEncoder();
        const digest = java.security.MessageDigest.getInstance('MD5').digest(bytes);
        const largeDigest = java.security.MessageDigest.getInstance('MD5')
          .digest(Int8Array.from(decodeBytes(getMyVar('large'))));
        const native = javax.crypto;
        const key = new native.spec.SecretKeySpec(new Int8Array(16), 'AES');
        const iv = new native.spec.IvParameterSpec(new Int8Array(16));
        const output = {};
        for (const mode of ['CBC', 'ECB']) {
          const cipher = native.Cipher.getInstance('AES/' + mode + '/PKCS5Padding');
          cipher.init(native.Cipher.ENCRYPT_MODE, key, iv);
          const ciphertext = cipher.doFinal(bytes);
          cipher.init(native.Cipher.DECRYPT_MODE, key, iv);
          output[mode] = b64.encodeToString(cipher.doFinal(ciphertext));
        }
        const input = Int8Array.from(decodeBytes(getMyVar('compressed')));
        const inflater = new java.util.zip.Inflater();
        const block = new Int8Array(2);
        inflater.setInput(input);
        const expanded = [];
        while (!inflater.finished()) {
          expanded.push(...block.slice(0, inflater.inflate(block)));
        }
        ({digest: b64.encodeToString(digest), largeDigest: b64.encodeToString(largeDigest), ...output, expanded});
      ''',
      url: 'hiker://empty', action: 'lazy', state: {'compressed': compressed, 'large': base64Encode(large)},
    );
    expect(result['result'], {
      'digest': 'kAFQmDzST7DWlj99KOF/cg==',
      'largeDigest': base64Encode(md5.convert(large).bytes),
      'CBC': 'YWJj', 'ECB': 'YWJj', 'expanded': [1, 2, -128, -1],
    });
  }, skip: !_hasNode());

  test('Hiker playback keeps inline headers and selects the next usable mirror', () async {
    const source = HikerSource('media', {
      'title': '播放测试',
      'url': 'https://fixture.test/index',
      'find_rule': r'''setResult([{
        title:'剧集', col_type:'movie_3',
        url: 'hiker://empty@rule=js:$.require("detail")'
      }])''',
      'pages': [
        {'path':'detail', 'rule': r'''setResult([
          {title:'播放', col_type:'text_3', url:'video://https://fixture.test/movie.m3u8?sig=a%2Bb;{Referer@https://fixture.test/}'},
          {title:'无后缀', col_type:'text_3', url:'video://https://fixture.test/stream#.m3u8#'},
          {title:'备用', col_type:'text_3', url:$().lazyRule(() => ({
            urls: ['video://https://fixture.test/page.html', 'https://fixture.test/first.m3u8', '/second.mp4'],
            headers: [{}, {'User-Agent':'Main'}, {'User-Agent':'Backup'}]
          }))}
        ])'''},
      ],
    });
    final service = HikerService(runtime: HikerRuntime(
      evaluate: _evaluate,
      loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
    ));
    final item = (await service.browse(source)).videos.single;
    final line = (await service.detail(source, item)).lines.single;
    expect(line.titles, ['播放', '无后缀', '备用']);
    final media = await service.playback(source, line.urls.first);
    expect(media.url.queryParameters['sig'], 'a+b');
    expect(media.headers, {'referer': 'https://fixture.test/'});
    final extensionless = await service.playback(source, line.urls[1]);
    expect(extensionless.url.path, '/stream');
    expect(extensionless.url.hasFragment, isFalse);
    final main = await service.playback(source, line.urls.last);
    expect(main.url.path, '/first.m3u8');
    expect(main.headers, {'user-agent': 'Main'});
    final alternative = await service.playback(source, line.urls.last, exclude: main.url);
    expect(alternative.url.path, '/second.mp4');
    expect(alternative.headers, {'user-agent': 'Backup'});
  }, skip: !_hasNode());

  test('uses published free episode addresses and omits locked episodes', () async {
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
          {'indexNo': 1, 'locked': false, 'seoContentUrl': 'https://fixture.test/01.m3u8'},
          {'indexNo': 2, 'locked': false, 'seoContentUrl': 'https://fixture.test/02.m3u8'},
          {'indexNo': 3, 'locked': true},
        ],
      });
    }
    const source = HikerSource('drama', {
      'title': '短剧测试',
      'url': 'hiker://empty',
      'find_rule': r'''js:setResult([{ title: '短剧', col_type: 'movie_3', url: 'hiker://empty?id=fixture@rule=js:$.require("detail")' }])''',
      'pages': [
        {'path': 'detail', 'rule': r'''
          const data = JSON.parse(fetch('https://above.pirelto.cc/api/toc/v1/dramas/' + getParam('id')));
          setResult(data.episodes.map(episode => ({
            title: '第' + episode.indexNo + '集',
            url: $('hiker://empty').lazyRule(function () { throw Error('No direct address'); }),
            col_type: 'text_2'
          })));
        '''},
      ],
    });
    final service = HikerService(runtime: HikerRuntime(
      evaluate: _evaluate,
      read: read,
      loadBootstrap: () => File('assets/hiker_runtime.js').readAsString(),
    ));
    final movie = (await service.browse(source)).videos.single;
    final line = (await service.detail(source, movie)).lines.single;
    expect(line.titles, ['第1集', '第2集']);
    final first = await service.playback(source, line.urls.first);
    final second = await service.playback(source, line.urls.last);
    expect([first.url.path, second.url.path], ['/01.m3u8', '/02.m3u8']);
    expect(requests, ['/api/toc/v1/dramas/fixture']);
  }, skip: !_hasNode());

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

// The fixture server is local. Production requests use HikerHttp's public-address check.
class _FixtureHttpOverrides extends HttpOverrides {}

class _LoopbackClient extends Fake implements HttpClient {
  _LoopbackClient(this._client);

  final HttpClient _client;

  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;

  @override
  set findProxy(String Function(Uri)? callback) => _client.findProxy = callback;

  @override
  set connectionFactory(Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? callback) {}

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => _client.openUrl(method, url);

  @override
  void close({bool force = false}) => _client.close(force: force);
}
