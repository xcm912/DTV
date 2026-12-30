import 'dart:io';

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
  testWidgets('iOS moves categories below the content on phones and portrait iPads', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [androidTvProvider.overrideWith((ref) => false)],
      child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: const MainLayout(currentPath: '/', child: Text('内容')),
      ),
    ));

    for (final (viewport, sidebar) in [
      (const Size(390, 844), false),
      (const Size(932, 430), false),
      (const Size(1024, 1366), false),
      (const Size(1366, 1024), true),
      (const Size(1024, 1366), false),
    ]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pc_sidebar')), sidebar ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('mobile_bottom_nav')), sidebar ? findsNothing : findsOneWidget);
      expect(find.text('内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('shows the terms on first launch', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger = tester.binding.defaultBinaryMessenger;
    const windowChannel = MethodChannel('window_manager');
    final windowCalls = <String>[];
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      windowCalls.add(call.method);
      return call.method == 'isMaximized' ? false : null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('tray_manager'), (_) async => null,
    );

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

    expect(find.byType(HomePage), findsNothing);
    expect(find.textContaining('欢迎使用 DTV'), findsOneWidget);
    expect(find.text('同意并继续'), findsOneWidget);
    bool focused(String label) => Focus.of(tester.element(find.text(label))).hasPrimaryFocus;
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
    expect(find.byType(HomePage), findsOneWidget);
    expect(focused('首页'), isTrue);

    if (Platform.isWindows) {
      expect(windowCalls, contains('ensureInitialized'));
      expect(
        windowCalls.indexOf('isMaximized'),
        greaterThan(windowCalls.indexOf('ensureInitialized')),
      );
      await messenger.handlePlatformMessage(
        windowChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onEvent', {'eventName': 'restore'}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(windowCalls, isNot(contains('show')));
      expect(windowCalls, isNot(contains('focus')));
    }
  });

  testWidgets('TV hands off focus from the terms to content, navigation and settings', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(720, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var selections = 0;
    final router = GoRouter(routes: [
      ShellRoute(
        builder: (_, state, child) => MainLayout(currentPath: state.matchedLocation, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => Center(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(onPressed: () {}, child: const Text('节目内容一')),
                  TextButton(onPressed: () => selections++, child: const Text('节目内容二')),
                ],
              ),
              TextButton(onPressed: () {}, child: const Text('下一排节目')),
            ],
          ))),
          GoRoute(path: '/settings', builder: (_, _) => Center(
            child: TextButton(onPressed: () => selections++, child: const Text('设置选项')),
          )),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [androidTvProvider.overrideWith((ref) => true)],
      child: MaterialApp.router(
        routerConfig: router,
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        builder: (_, child) => Shortcuts(
          shortcuts: const {SingleActivator(LogicalKeyboardKey.select): ActivateIntent()},
          child: TermsGate(child: child!),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    bool focused(String label) => Focus.of(tester.element(find.text(label))).hasPrimaryFocus;
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    expect(focused('同意并继续'), isTrue);
    await press(LogicalKeyboardKey.select);
    expect(focused('首页'), isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focused('节目内容一'), isTrue);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focused('节目内容二'), isTrue);
    await press(LogicalKeyboardKey.select);
    expect(selections, 1);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focused('节目内容一'), isTrue);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(focused('首页'), isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focused('搜索'), isTrue);
    await press(LogicalKeyboardKey.arrowUp);
    expect(focused('首页'), isTrue);
    for (var i = 0; i < 7; i++) {
      await press(LogicalKeyboardKey.arrowDown);
    }
    // 收藏 sits directly below 直播 in the sidebar.
    expect(focused('收藏'), isTrue);
    await press(LogicalKeyboardKey.arrowDown);
    expect(focused('系统设置'), isTrue);
    await press(LogicalKeyboardKey.select);
    expect(find.text('设置选项'), findsOneWidget);
    await press(LogicalKeyboardKey.arrowRight);
    expect(focused('设置选项'), isTrue);
    await press(LogicalKeyboardKey.select);
    expect(selections, 2);
  });
}
