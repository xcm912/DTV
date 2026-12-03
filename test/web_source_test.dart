import 'dart:convert';
import 'dart:io';

import 'package:echotv/services/web_source_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('imports and deduplicates an HTML source and preserves its isolated cache', () async {
    SharedPreferences.setMockInitialValues({});
    final service = WebSourceService();
    final html = utf8.encode('<html><head><title>聚合听书</title></head><body>音频</body></html>');
    final source = await service.add(html);
    await service.add(html);
    expect((await service.sources()).single.title, '聚合听书');
    await service.store(source, 'chapter', '</script>');
    final storage = await service.storage(source);
    final sdk = await File('assets/web_source_sdk.js').readAsString();
    final page = WebSourceService.prepare(source.content, sdk, 'fixture', storage);
    expect(page, contains(r'{"chapter":"\u003c/script>"}'));
    expect(page.indexOf('window.fm'), lessThan(page.indexOf('<body>')));
    await service.remove(source);
    expect(await service.sources(), isEmpty);
    expect(await service.storage(source), isEmpty);
  });

  test('rejects non-HTTP native requests', () async {
    await expectLater(WebSourceService.request('file:///document', null), throwsFormatException);
  });
}
