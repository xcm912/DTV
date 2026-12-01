import 'package:echotv/main.dart';
import 'package:echotv/pages/home.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
        ],
        child: const EchoTVApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.textContaining('欢迎使用 DTV'), findsOneWidget);
    expect(find.text('同意并继续'), findsOneWidget);
  });
}
