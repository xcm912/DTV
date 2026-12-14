import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/hiker_rule_import.dart';
import 'package:echotv/services/hiker_runtime.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:flutter_test/flutter_test.dart';

Future<String> _evaluate(String script) async {
  final process = await Process.start('node', [
    '-e',
    'const fs=require("node:fs"),vm=require("node:vm");'
        'process.stdout.write(vm.runInNewContext(fs.readFileSync(0,"utf8"),{}, {timeout:1500}));',
  ]);
  final stdout = process.stdout.transform(utf8.decoder).join();
  final stderr = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(utf8.encode(script));
  await process.stdin.close();
  if (await process.exitCode != 0) throw FormatException(await stderr);
  return stdout;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (id, title) in [
    ('085xwrrlcpagpbwg', '爱优丨腾芒★'),
    ('trcllauhujwvmlyi', '番茄听书'),
    ('ze3fpny59058swbv', '听友FM'),
  ]) {
    final rule = HikerRuleImport.parse(File('test/fixtures/hiker_shares/$id-rule.json').readAsStringSync()).single;
    final source = HikerSource(id, rule);
    for (final action in ['home', 'search']) {
      final cassette = jsonDecode(File('test/fixtures/hiker_shares/$id-$action.json').readAsStringSync()) as Map;
      Future<String> read(Uri uri, {String method = 'GET',
        Map<String, String> headers = const {}, String? body,
        Duration timeout = const Duration(seconds: 12), int maxBytes = 0}) async {
        for (final entry in (cassette['responses'] as Map).entries) {
          final request = jsonDecode(entry.key as String) as List;
          // The same public request can include a clock-dependent signature.
          if (request[0] == method && request[1] == uri.toString()) {
            return entry.value as String;
          }
        }
        // A recorded failed provider is kept as a failure; do not fabricate data.
        throw HttpException('HTTP 503', uri: uri);
      }
      test('real shared $title $action executes through DTV', () async {
        final service = HikerService(runtime: HikerRuntime(evaluate: _evaluate, read: read));
        final result = action == 'home' ? await service.browse(source) : await service.searchPage(source, '三体');
        expect(result.videos, isNotEmpty);
        expect(result.videos.any((item) => item.title.contains('items has already')), isFalse);
        if (action == 'home' && id != '085xwrrlcpagpbwg') {
          expect(result.controls.map((item) => item.title), containsAll(['分类', '热门', '我的']));
          expect(result.videos.every((item) => item.title != '分类'), isTrue);
        }
      });
    }
  }
  test('rule variables have their own scope and pre-rule declarations survive', () async {
    final runtime = HikerRuntime(evaluate: _evaluate);
    final result = await runtime.run(rule: const {
      'title':'作用域',
      'preRule': 'js:var sharedTitle="预处理"; function label(){return sharedTitle;}',
    }, code: 'js:var items=[], state="规则", result="结果", error="错误"; '
        'setResult([{title:label()+state+result+error,url:"https://fixture.test/film"}]);',
        url:'hiker://empty', action:'home', state:const {});
    expect((result['items'] as List).single['title'], '预处理规则结果错误');
  });
  test('KEYWORD and MY_CLASS_URL match the requested keyword and selected class', () async {
    final result = await HikerRuntime(evaluate: _evaluate).run(
        rule: const {'class_url':'tx&iqiyi'}, code:'setResult([{title:KEYWORD+":"+MY_CLASS_URL}]);',
        url:'hiker://empty?class=iqiyi',action:'search',state:const {},keyword:'三体');
    expect((result['items'] as List).single['title'], '三体:iqiyi');
  });
}
