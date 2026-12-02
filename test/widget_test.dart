import 'package:echotv/main.dart';
import 'package:echotv/pages/home.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('shows the terms on first launch', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final channel in const [
      MethodChannel('window_manager'),
      MethodChannel('tray_manager'),
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hotMoviesProvider.overrideWith((ref) => []),
          hotTvShowsProvider.overrideWith((ref) => []),
          hotVarietyShowsProvider.overrideWith((ref) => []),
          androidTvProvider.overrideWith((ref) => true),
        ],
        child: const EchoTVApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.textContaining('欢迎使用 DTV'), findsOneWidget);
    expect(find.text('同意并继续'), findsOneWidget);
    bool focused(String label) =>
        Focus.of(tester.element(find.text(label))).hasPrimaryFocus;
    expect(focused('同意并继续'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(focused('退出应用'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(focused('同意并继续'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('用户条款'), findsNothing);
  });

  testWidgets('TV directional focus enters the sidebar and reaches settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 480);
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
                child: TextButton(onPressed: () {}, child: const Text('节目内容')),
              ),
            ),
            GoRoute(
              path: '/settings',
              builder: (_, _) => const Center(child: Text('设置已打开')),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('节目内容'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(find.text('首页'))).hasPrimaryFocus, isTrue);
    for (var i = 0; i < 7; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(Focus.of(tester.element(find.text('系统设置'))).hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('设置已打开'), findsOneWidget);
  });
}
