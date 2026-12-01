import 'package:echotv/pages/settings.dart';
import 'package:echotv/services/config_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('saves source rules from the ad-block settings page', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const AdBlockSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('采集源广告规则'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField),
      '{"ads":["ads.example.test","ADS.example.test"]}',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.byType(TextFormField), findsNothing);
    expect(
      (await ConfigService().getHlsAdRules()).ads,
      ['ads.example.test'],
    );
  });
}
