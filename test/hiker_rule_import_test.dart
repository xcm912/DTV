import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/hiker_rule_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final raw = jsonEncode({
    'title': '测试站源',
    'url': 'hiker://empty',
    'find_rule': 'js:setResult([])',
    'pages': '[{"path":"test","rule":"js:setResult([])"}]',
  });
  final exported =
      '海阔小程序：测试站源\nbase64://@测试站源@${base64Encode(utf8.encode(raw))}';

  test('imports a JSON file, share text and a paste page', () {
    final rule = HikerRuleImport.parse(raw).single;
    expect(rule['pages'], hasLength(1));
    expect(HikerRuleImport.parse(exported).single, rule);
    expect(HikerRuleImport.parse('<pre>$exported</pre>').single, rule);
    expect(HikerRuleImport.parse(jsonEncode({'data': exported})).single, rule);
  });

  test('resolves complete share codes and rejects invalid rules', () {
    expect(
      HikerRuleImport.address('小程序：七猫短剧\n云6oooole/xxxxxx/hm131px4fkx2xdyd'),
      Uri.parse('https://pasteme.tyrantg.com/api/getContent/hm131px4fkx2xdyd'),
    );
    expect(
      () => HikerRuleImport.parse('{"title":"缺少规则"}'),
      throwsFormatException,
    );
    expect(
      () => HikerRuleImport.address('file:///etc/rule.json'),
      throwsFormatException,
    );
  });

  test('resolves all four user codes and ignores copied line-end backslashes', () {
    for (final id in ['085xwrrlcpagpbwg', 'trcllauhujwvmlyi', 'ze3fpny59058swbv']) {
      expect(HikerRuleImport.address('云6oooole/xxxxxx/$id\\\n小程序：测试'),
          Uri.parse('https://pasteme.tyrantg.com/api/getContent/$id'));
    }
    expect(HikerRuleImport.address('云5oooole/tudd 小程序：男人本色'), Uri.parse('https://cmd.im/tudd'));
  });

  for (final (id, title) in [
    ('hm131px4fkx2xdyd', '七猫短剧'),
    ('wat2hb1ptnljv852', '小小影视'),
    ('covm00yhkl1gygqe', '每日大乱斗'),
  ]) {
    final sample = File('build/hiker-probe/$id.json');
    test('imports saved share response for $title', () async {
      final rule = HikerRuleImport.parse(await sample.readAsString()).single;
      expect(rule['title'], startsWith(title));
      expect(rule['searchFind'], startsWith('js:'));
      expect(rule['pages'], isNotEmpty);
    }, skip: !sample.existsSync());
  }
}
