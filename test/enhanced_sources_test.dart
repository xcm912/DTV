import 'dart:convert';
import 'dart:io';

import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/catpaw_service.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/services/web_source_discovery.dart';
import 'package:echotv/services/web_source_service.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:echotv/widgets/tv_file_import.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('CatPaw online interface', () {
    test('filename from URL, name override and de-duplication', () {
      expect(
        CatPawService.onlineFilename(
          Uri.parse('https://example.com/a/b/source.js?x=1'),
          null,
          null,
          const {},
        ),
        'source.js',
      );
      expect(
        CatPawService.onlineFilename(
          Uri.parse('https://example.com/api?id=3'),
          null,
          '我的源',
          const {},
        ),
        '我的源.js',
      );
      expect(
        CatPawService.onlineFilename(
          Uri.parse('https://example.com/source.js'),
          null,
          null,
          const {'source.js'},
        ),
        'source (1).js',
      );
    });

    test('onlineUrl persists through json round-trip', () {
      const source = CatPawSource(
        'id1',
        '在线源',
        'a.js',
        true,
        {},
        'https://example.com/a.js',
      );
      final restored = CatPawSource.fromJson(
        jsonDecode(jsonEncode(source.toJson())) as Map<String, dynamic>,
      );
      expect(restored.onlineUrl, 'https://example.com/a.js');
      expect(restored.copyWith(name: '改名').onlineUrl, source.onlineUrl);
    });

    test('invalid online URLs are rejected readably', () async {
      await expectLater(
        CatPawService.downloadOnlineSource('ftp://example.com/a.js'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        CatPawService.downloadOnlineSource('https://user:pw@example.com/a.js'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        CatPawService.downloadOnlineSource('不是链接'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('TV file import scan', () {
    test('finds matching files newest-first, skips hidden/Android', () async {
      final root = await Directory.systemTemp.createTemp('dtv_import_');
      addTearDown(() => root.delete(recursive: true));
      final older = File('${root.path}/old.js')
        ..writeAsStringSync('// old');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      File('${root.path}/new.js').writeAsStringSync('// new');
      File('${root.path}/note.txt').writeAsStringSync('x');
      File('${root.path}/.hidden.js').writeAsStringSync('// hidden');
      final android = Directory('${root.path}/Android')..createSync();
      File('${android.path}/skip.js').writeAsStringSync('// skip');
      final sub = Directory('${root.path}/usb')..createSync();
      File('${sub.path}/deep.py').writeAsStringSync('# py');
      expect(older.existsSync(), isTrue);

      final js = await scanImportCandidates(['js'], roots: [root.path]);
      expect(js.map((f) => f.uri.pathSegments.last), ['new.js', 'old.js']);
      final py = await scanImportCandidates(['py'], roots: [root.path]);
      expect(py.map((f) => f.uri.pathSegments.last), ['deep.py']);
      final none = await scanImportCandidates(
        ['epub'],
        roots: ['${root.path}/missing'],
      );
      expect(none, isEmpty);
    });
  });

  group('TV sidebar enhanced entries', () {
    Future<void> pumpShell(
      WidgetTester tester, {
      required bool tv,
      List<Object> overrides = const [],
    }) async {
      tester.view.physicalSize = tv ? const Size(1920, 1080) : const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (context, state, child) =>
                MainLayout(currentPath: state.matchedLocation, child: child),
            routes: [
              GoRoute(path: '/', builder: (_, _) => const Text('home')),
              GoRoute(path: '/live', builder: (_, _) => const Text('live')),
              GoRoute(
                path: '/sources/web',
                builder: (_, _) => const Text('web list'),
              ),
              GoRoute(
                path: '/sources/catpaw',
                builder: (_, _) => const Text('catpaw list'),
              ),
            ],
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidTvProvider.overrideWith((ref) async => tv),
            ...overrides.cast(),
          ],
          child: MaterialApp.router(
            theme: ThemeData(platform: TargetPlatform.android),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('no sources: no enhanced entries under 直播', (tester) async {
      await pumpShell(
        tester,
        tv: true,
        overrides: [
          tvBoxSourcesProvider.overrideWith((ref) async => <TvBoxSource>[]),
          catPawSourcesProvider.overrideWith((ref) async => <CatPawSource>[]),
          webSourcesProvider.overrideWith((ref) async => <WebSource>[]),
          hikerSourcesProvider.overrideWith((ref) async => <HikerSource>[]),
        ],
      );
      expect(find.text('直播'), findsOneWidget);
      expect(find.text('网页源'), findsNothing);
      expect(find.text('猫爪JS源'), findsNothing);
      expect(find.text('TVBox源'), findsNothing);
    });

    testWidgets('enabled web+catpaw sources appear; disabled do not', (
      tester,
    ) async {
      await pumpShell(
        tester,
        tv: true,
        overrides: [
          tvBoxSourcesProvider.overrideWith(
            (ref) async => [const TvBoxSource('1', 'py', 'a.py', false)],
          ),
          catPawSourcesProvider.overrideWith(
            (ref) async => [const CatPawSource('2', '猫', 'a.js', true)],
          ),
          webSourcesProvider.overrideWith(
            (ref) async => [
              const WebSource('3', '站一', ''),
              const WebSource('4', '站二', ''),
            ],
          ),
          hikerSourcesProvider.overrideWith((ref) async => <HikerSource>[]),
        ],
      );
      expect(find.text('网页源'), findsOneWidget);
      expect(find.text('猫爪JS源'), findsOneWidget);
      expect(find.text('TVBox源'), findsNothing);
      // Entry sits below 直播 in the sidebar.
      expect(
        tester.getTopLeft(find.text('网页源')).dy,
        greaterThan(tester.getTopLeft(find.text('直播')).dy),
      );
      // Tapping opens the category list page (pick a source there),
      // not a source directly.
      await tester.tap(find.text('网页源'));
      await tester.pumpAndSettle();
      expect(find.text('web list'), findsOneWidget);
    });

    testWidgets('non-TV sidebar unchanged even with sources', (tester) async {
      await pumpShell(
        tester,
        tv: false,
        overrides: [
          webSourcesProvider.overrideWith(
            (ref) async => [const WebSource('3', '站一', '')],
          ),
        ],
      );
      expect(find.text('网页源'), findsNothing);
    });
  });
}
