import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/douban_explore_filters.dart';
import 'package:echotv/widgets/douban_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'TV filter menu: focus ring follows D-pad, confirm selects, '
    'back closes and focus returns to the button',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, String>? changed;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [androidTvProvider.overrideWith((ref) => true)],
          child: MaterialApp(
            theme: ThemeData(
              platform: TargetPlatform.android,
              splashFactory: NoSplash.splashFactory,
            ),
            home: Scaffold(
              body: DoubanSelector(
                type: 'tv',
                primarySelection: DoubanExploreFilters.defaultPrimary('tv'),
                multiSelections: const {
                  'type': 'all',
                  'region': '欧美',
                  'year': 'all',
                  'sort': 'T',
                },
                onPrimaryChange: (_) {},
                onMultiLevelChange: (value) => changed = value,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Focus the 地区 button and open the menu with confirm.
      final regionButton = find.text('地区 · 欧美');
      expect(regionButton, findsOneWidget);
      await tester.tap(regionButton);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tv-filter-option-欧美')), findsOneWidget);

      bool optionFocused(String value) {
        final element = tester.element(
          find.byKey(ValueKey('tv-filter-option-$value')),
        );
        var focused = false;
        void visit(Element child) {
          if (child.widget is FocusableActionDetector) {
            final detector = child.widget as FocusableActionDetector;
            if (detector.focusNode?.hasFocus ?? false) focused = true;
          }
          child.visitChildElements(visit);
        }
        element.visitChildElements(visit);
        return focused;
      }

      // Opens focused on the current value, ring follows down/up.
      expect(optionFocused('欧美'), isTrue, reason: '打开时焦点在当前值');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(optionFocused('欧美'), isFalse);
      expect(optionFocused('中国大陆'), isTrue, reason: '下键焦点跟随');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(optionFocused('欧美'), isTrue, reason: '上键焦点跟随');

      // Confirm selects and focus returns to the filter button.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(changed?['region'], '中国大陆');
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'douban-filter-button',
        reason: '选中后焦点回筛选按钮',
      );

      // Reopen and back out: menu closes, focus back on button.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tv-filter-option-欧美')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tv-filter-option-欧美')), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'douban-filter-button',
        reason: '返回关闭后焦点回筛选按钮',
      );
    },
  );
}
