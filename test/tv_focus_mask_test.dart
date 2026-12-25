import 'package:echotv/pages/tmdb_settings.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/tmdb_service.dart';
import 'package:echotv/widgets/douban_selector.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool _hasBlueRing(WidgetTester tester) {
  var found = false;
  for (final element in find.byType(DecoratedBox).evaluate()) {
    final box = element.widget as DecoratedBox;
    final decoration = box.decoration;
    if (decoration is BoxDecoration &&
        decoration.border?.top.color == RemoteAction.focusBorderColor) {
      found = true;
    }
  }
  return found;
}

void main() {
  testWidgets('TV RemoteAction ring shows even in touch highlight mode', (
    tester,
  ) async {
    // Some TV boxes report touch highlight mode, so
    // onShowFocusHighlight never fires; the ring must follow focus.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp(
          home: Scaffold(
            body: RemoteAction(
              autofocus: true,
              onActivate: () {},
              child: const SizedBox(width: 120, height: 44, child: Text('最新')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_hasBlueRing(tester), isTrue, reason: 'TV 焦点蓝框应可见');
  });

  testWidgets('TV filter chips and menus show a focus ring', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp(
          home: Scaffold(
            body: DoubanSelector(
              type: 'tv',
              primarySelection: 'all',
              multiSelections: const {
                'type': 'all',
                'region': 'all',
                'year': 'all',
                'sort': 'T',
              },
              onPrimaryChange: (_) {},
              onMultiLevelChange: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Focus the 类型 menu button (PopupMenuButton) via traversal.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    for (var i = 0; i < 8 && !_hasBlueRing(tester); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(_hasBlueRing(tester), isTrue, reason: '筛选焦点蓝框应可见');
  });

  testWidgets('TMDB built-in key is masked, user key stays visible', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: TmdbSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('****************'), findsOneWidget);
    expect(find.text(TmdbSettings.defaults.apiKey), findsNothing);
    expect(find.text('更换'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.ancestor(
        of: find.text('****************'),
        matching: find.byType(TextField),
      ),
    );
    expect(field.readOnly, isTrue);
    expect(field.enableInteractiveSelection, isFalse);
  });
}
