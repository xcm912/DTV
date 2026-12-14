import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/hiker_dom.dart';
import 'package:echotv/services/hiker_rule_import.dart';
import 'package:echotv/services/hiker_runtime.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:flutter_test/flutter_test.dart';

Future<String> _evaluate(String script) async {
  final process = await Process.start('node', ['-e',
    'const fs=require("node:fs"),vm=require("node:vm");process.stdout.write(vm.runInNewContext(fs.readFileSync(0,"utf8"),{}, {timeout:1500}));']);
  final out = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(utf8.encode(script));
  await process.stdin.close();
  if (await process.exitCode != 0) throw FormatException(await error);
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('HTML selectors preserve entities, fragments, alternatives and relative links', () {
    const source = '<body><div class="row"><a href="../item?a=1&amp;b=2" title="条目">A &amp; B</a></div><div class="row"><a>第二项</a></div></body>';
    String query(String mode, String text, String selector) => HikerDom.run({'args':[mode,text,selector,'https://fixture.test/path/index']});
    final rows = jsonDecode(query('array',source,'body&&.row')) as List;
    expect(rows, hasLength(2));
    expect(jsonDecode(query('value',rows.first as String,'a&&Text')), 'A & B');
    expect(jsonDecode(query('url',rows.first as String,'a&&href')), 'https://fixture.test/item?a=1&b=2');
    expect(jsonDecode(query('value',source,'.row:eq(1)&&a&&Text')), '第二项');
    expect(jsonDecode(query('array',source,'body&&.missing||.row')), hasLength(2));
  });
  test('installed 男人本色 rule opens its real homepage through the DTV bridge', () async {
    final source = HikerSource('tudd', HikerRuleImport.parse(
        File('test/fixtures/hiker_shares/tudd-rule.json').readAsStringSync()).single);
    var networkCalls = 0;
    var metadataCalls = 0;
    var evaluations = 0;
    Future<String> read(Uri uri, {String method = 'GET',Map<String,String> headers = const {},
      String? body,Duration timeout = const Duration(seconds:12),int maxBytes = 0}) async {
      networkCalls++;
      expect(uri.host, 'nanrenbense1335674.buzz');
      return File('test/fixtures/hiker_shares/tudd-home.html').readAsString();
    }
    Future<String> metadata(Uri uri, {String method = 'GET',Map<String,String> headers = const {},
      String? body,Duration timeout = const Duration(seconds:12),int maxBytes = 0}) async {
      metadataCalls++;
      return jsonEncode({'url':uri.toString(),'statusCode':200,'headers':{}});
    }
    final service = HikerService(read:read, runtime:HikerRuntime(read:read,readHeaders:metadata,
      evaluate:(script) {evaluations++;return _evaluate(script);}));
    final page = await service.browse(source);
    expect(page.controls, isNotEmpty);
    expect(page.controls.any((item) => item.url.startsWith('https://nanrenbense1335674.buzz/')), isTrue);
    expect(metadataCalls, 0);
    expect(networkCalls, 1);
    expect(evaluations, lessThan(40));
    expect(page.videos, hasLength(50));
    final category = page.controls.first;
    final target = await service.browseAction(source, category.url);
    expect(target, category.url);
  });
  test('legacy DOM helpers and metadata requests work without the site adapter', () async {
    Future<String> headers(Uri uri, {String method = 'GET',Map<String,String> headers = const {},
      String? body,Duration timeout = const Duration(seconds:12),int maxBytes = 0}) async =>
        jsonEncode({'url':'https://fixture.test/final','statusCode':200,'headers':{}});
    final result = await HikerRuntime(evaluate:_evaluate,readHeaders:headers).run(
        rule:const {'preRule':'initConfig({host:"https://fixture.test/"});'},
        code:'var metadata=JSON.parse(fetch(config.host,{onlyHeaders:true})); '
          r'var nodes=pdfa("<div><a href=\"part\">条目</a></div>","div&&a"); '
          'setResult([{title:pdfh(nodes[0],"a&&Text"),url:pd(nodes[0],"a&&href")}]);',
        url:'hiker://empty',action:'home',state:const {});
    expect((result['items'] as List).single['title'],'条目');
    expect((result['items'] as List).single['url'],'https://fixture.test/part');
  });
  test('legacy MY_URL reassignment, config and bundled page requests coexist', () async {
    final result = await HikerRuntime(evaluate:_evaluate).run(rule: const {
      'preRule':'initConfig({host:"https://fixture.test/"});',
      'pages':[{'path':'helper','rule':'var label="子页面";'}],
    },code:'var MY_URL=MY_URL.replace("hiker://empty##",config.host); '
      'eval(JSON.parse(request("hiker://page/helper")).rule); '
      'setResult([{title:label,url:MY_URL}]);',url:'hiker://empty##/path',action:'home',state:const {});
    expect((result['items'] as List).single['url'],'https://fixture.test//path');
    expect((result['items'] as List).single['title'],'子页面');
  });
}
