import 'package:echotv/main.dart';
import 'package:echotv/pages/search.dart';
import 'package:echotv/pages/settings.dart';
import 'package:echotv/pages/tvbox.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final detectedTv in [false, true]) {
    testWidgets(
      'remote reaches search and settings after terms when TV detection is $detectedTv',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        PackageInfo.setMockInitialValues(
          appName: 'DTV',
          packageName: 'com.hoowhoami.echotv',
          version: '1.1.6',
          buildNumber: '36',
          buildSignature: '',
        );
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final router = GoRouter(
          routes: [
            ShellRoute(
              builder: (_, state, child) =>
                  MainLayout(currentPath: state.matchedLocation, child: child),
              routes: [
                GoRoute(
                  path: '/',
                  builder: (_, _) => Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(onPressed: () {}, child: const Text('左侧节目')),
                        TextButton(onPressed: () {}, child: const Text('右侧节目')),
                      ],
                    ),
                  ),
                ),
                GoRoute(path: '/search', builder: (_, _) => const SearchPage()),
                GoRoute(
                  path: '/settings',
                  builder: (_, _) => const SettingsPage(),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [androidTvProvider.overrideWith((ref) => detectedTv)],
            child: MaterialApp.router(
              theme: ThemeData(
                platform: TargetPlatform.android,
                splashFactory: NoSplash.splashFactory,
              ),
              routerConfig: router,
              builder: (_, child) => Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
                },
                child: TermsGate(child: child!),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        bool focused(String label) =>
            Focus.of(tester.element(find.text(label).first)).hasPrimaryFocus;
        expect(focused('同意并继续'), isTrue);
        await press(LogicalKeyboardKey.select);
        expect(focused('首页'), isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(focused('左侧节目'), isTrue);
        await press(LogicalKeyboardKey.arrowRight);
        expect(focused('右侧节目'), isTrue);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(focused('左侧节目'), isTrue);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(focused('首页'), isTrue);
        await press(LogicalKeyboardKey.arrowDown);
        expect(focused('搜索'), isTrue);
        await press(LogicalKeyboardKey.select);
        expect(find.byType(SearchPage), findsOneWidget);
        await press(LogicalKeyboardKey.arrowRight);
        // Entry focus is the search bar shell, not the text field:
        // no keyboard pop, D-pad stays free.
        expect(find.byType(TextField), findsNothing);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');
        await press(LogicalKeyboardKey.arrowDown);
        expect(FocusManager.instance.primaryFocus?.debugLabel,
            'qr search button');
        await press(LogicalKeyboardKey.arrowUp);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');
        await press(LogicalKeyboardKey.select);
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.focusNode!.hasFocus, isTrue);
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.enterText(find.byType(TextField), '斗罗大陆');
        await press(LogicalKeyboardKey.arrowLeft);
        expect(field.focusNode!.hasFocus, isTrue);
        expect(field.controller!.selection.baseOffset, 3);
        // Keyboard dismissed: D-pad down escapes the field to the QR
        // button, up returns to the bar, left leaves to the sidebar.
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        await press(LogicalKeyboardKey.arrowDown);
        expect(FocusManager.instance.primaryFocus?.debugLabel,
            'qr search button');
        await press(LogicalKeyboardKey.arrowUp);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'search bar');
        await press(LogicalKeyboardKey.arrowLeft);
        expect(focused('搜索'), isTrue);
        for (var i = 0; i < 6; i++) {
          await press(LogicalKeyboardKey.arrowDown);
        }
        // 收藏 sits directly below 直播 in the sidebar.
        expect(focused('收藏'), isTrue);
        await press(LogicalKeyboardKey.arrowDown);
        expect(focused('系统设置'), isTrue);
        await press(LogicalKeyboardKey.select);
        expect(find.byType(SettingsPage), findsOneWidget);
        await press(LogicalKeyboardKey.arrowRight);
        expect(focused('主题模式'), isTrue);
        await press(LogicalKeyboardKey.select);
        expect(find.text('跟随系统'), findsWidgets);
        await press(LogicalKeyboardKey.escape);
        expect(focused('主题模式'), isTrue);
        for (var i = 0; i < 9; i++) {
          await press(LogicalKeyboardKey.arrowDown);
        }
        expect(focused('增强功能'), isTrue);
        await press(LogicalKeyboardKey.select);
        expect(find.byType(EnhancedSourcesPage), findsOneWidget);
        expect(find.text('猫爪js源'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
