import 'dart:io';

import 'package:echotv/widgets/tv_file_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('import type group carries iOS uniformTypeIdentifiers', () {
    final group = importTypeGroup('导入', ['py', 'js', 'html', 'json']);
    expect(group.uniformTypeIdentifiers, isNotEmpty);
    expect(group.extensions, ['py', 'js', 'html', 'json']);
  });

  test('web source SDK exposes fm.vodInline for multi-episode push', () {
    final sdk = File('assets/web_source_sdk.js').readAsStringSync();
    expect(sdk, contains('vodInline'));
    expect(sdk, contains('__fmWebHomeInlineResolver'));
    expect(sdk, contains('mediaUrl'));
  });
}
