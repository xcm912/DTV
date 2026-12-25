import 'package:echotv/pages/search.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget tvApp(Widget home) => ProviderScope(
  overrides: [androidTvProvider.overrideWith((ref) => true)],
  child: MaterialApp(
    theme: ThemeData(
      platform: TargetPlatform.android,
      splashFactory: NoSplash.splashFactory,
    ),
    home: TvFocusOverlay(child: home),
  ),
);

Finder overlayRing() => find.byKey(const ValueKey('tv-focus-overlay-ring'));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void tvViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('overlay rings only controls without own focus style, thin',
      (tester) async {
    tvViewport(tester);
    final tile = FocusNode(debugLabel: 'tile');
    final icon = FocusNode(debugLabel: 'icon');
    final field = FocusNode(debugLabel: 'field');
    final button = FocusNode(debugLabel: 'button');
    await tester.pumpWidget(
      tvApp(
        Scaffold(
          body: Column(
            children: [
              ListTile(
                focusNode: tile,
                title: const Text('行'),
                onTap: () {},
              ),
              IconButton(
                focusNode: icon,
                icon: const Icon(Icons.add),
                onPressed: () {},
              ),
              TextField(focusNode: field),
              OutlinedButton(
                focusNode: button,
                onPressed: () {},
                child: const Text('按钮'),
              ),
            ],
          ),
        ),
      ),
    );

    tile.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(overlayRing(), findsOneWidget, reason: 'ListTile has no own ring');
    final ring = tester.widget<DecoratedBox>(overlayRing());
    final border = (ring.decoration as BoxDecoration).border as Border;
    expect(border.top.width, 2, reason: 'fallback ring is thin, not 3.5');

    icon.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(overlayRing(), findsNothing,
        reason: 'icon button (+) has theme focused border, no double ring');

    field.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(overlayRing(), findsNothing,
        reason: 'text field has own border/cursor, no huge hoop');

    button.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(overlayRing(), findsNothing,
        reason: 'button has theme focused border');
  });

  testWidgets('D-pad down/up escapes a text field on TV', (tester) async {
    tvViewport(tester);
    final field = FocusNode(debugLabel: 'field');
    final button = FocusNode(debugLabel: 'button');
    await tester.pumpWidget(
      tvApp(
        Scaffold(
          body: Column(
            children: [
              TextField(focusNode: field),
              OutlinedButton(
                focusNode: button,
                onPressed: () {},
                child: const Text('扫码'),
              ),
            ],
          ),
        ),
      ),
    );
    field.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(button.hasFocus, isTrue,
        reason: 'down must leave the field (was trapped)');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(field.hasFocus, isTrue);
  });

  testWidgets('TvFirstFocus skips text field, claims first button',
      (tester) async {
    tvViewport(tester);
    final button = FocusNode(debugLabel: 'qr');
    await tester.pumpWidget(
      tvApp(
        Scaffold(
          body: TvFirstFocus(
            child: Column(
              children: [
                const TextField(),
                OutlinedButton(
                  focusNode: button,
                  onPressed: () {},
                  child: const Text('手机扫码输入'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(button.hasFocus, isTrue,
        reason: 'first focus must not pop the keyboard');
  });

  testWidgets(
      'search page TV: no keyboard on entry, down to QR, confirm edits, '
      'down/up and escape recover focus', (tester) async {
    tvViewport(tester);
    await tester.pumpWidget(tvApp(const SearchPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Entry: bar shows plain text, no live text field, no hoop.
    expect(find.byType(TextField), findsNothing);
    expect(find.text('搜索电影、剧集、综艺...'), findsOneWidget);
    expect(overlayRing(), findsNothing);

    // Focus the bar (first traversal stop), then down to QR button.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'qr search button');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');

    // Confirm enters editing: text field appears and takes focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'search text field');
    await tester.pump();
    await tester.pump();
    expect(overlayRing(), findsNothing, reason: 'no hoop around the field');

    // Keyboard dismissed scenario: down leaves the field to QR,
    // up returns to the bar; editing mode ends.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump();
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'qr search button');
    expect(find.byType(TextField), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');

    // Edit again, escape returns focus to the bar.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump();
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'search text field');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');
    expect(find.byType(TextField), findsNothing);
  });
}
