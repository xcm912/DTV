import 'dart:convert';
import 'dart:io';

import 'package:echotv/pages/iduanju.dart';
import 'package:echotv/pages/iduanju_editor.dart';
import 'package:echotv/services/iduanju_service.dart';
import 'package:echotv/services/iduanju_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

IduanJuPlugin _plugin({String version = '1.0.0'}) => IduanJuPlugin.parse(
  {
    'schema': 1,
    'id': 'com.example.editor',
    'name': '编辑测试',
    'type': 'video',
    'version': version,
    'adult': false,
    'entry': 'main.js',
    'permissions': {
      'http': ['original.test'],
      'media': ['original.test'],
      'storage': true,
    },
    'settings': [
      {'key': 'mirror', 'default': 'original'},
    ],
  },
  'export default {home(){return {mirror:host.settings.get("mirror"), count:host.storage.get("count")}}};',
);

Future<String> _evaluate(String source) async {
  final worker = await Process.start('node', [
    '-e',
    'const fs=require("node:fs"),vm=require("node:vm");'
        'Promise.resolve(vm.runInNewContext(fs.readFileSync(0,"utf8"),{}, {timeout:5000}))'
        '.then(s=>process.stdout.write(s)).catch(e=>{console.error(e);process.exitCode=1});',
  ]);
  final result = worker.stdout.transform(utf8.decoder).join();
  final errors = worker.stderr.transform(utf8.decoder).join();
  worker.stdin.write(source);
  await worker.stdin.close();
  if (await worker.exitCode != 0) throw StateError(await errors);
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'domain edits survive service restart, enable toggle and plugin upgrade',
    () async {
      final service = IduanJuService();
      final plugin = _plugin();
      await service.install(plugin);
      await service.saveOptions(plugin, {
        'http': ['mirror.test', '*.mirror.test'],
        'media': ['cdn.test'],
        'loginUrl': 'https://mirror.test/login',
        'settings': {'mirror': 'new'},
      });
      await service.manage(plugin.id, enabled: false);
      await service.install(_plugin(version: '2.0.0'));
      final restarted = IduanJuService();
      final current = (await restarted.plugins()).single;
      expect(current.version, '2.0.0');
      expect(current.enabled, false);
      expect(current.allows(Uri.parse('https://mirror.test/')), true);
      expect(current.allows(Uri.parse('https://api.mirror.test/')), true);
      expect(current.allows(Uri.parse('https://original.test/')), false);
      expect(
        current.allows(Uri.parse('https://mirror.test.evil.test/')),
        false,
      );
      expect(current.media('https://cdn.test/video.mp4'), isNotNull);
      expect((await restarted.options(plugin.id))['settings'], {
        'mirror': 'new',
      });
    },
  );

  test(
    'invalid grants, login addresses and cookie injection are rejected',
    () async {
      final service = IduanJuService();
      final plugin = _plugin();
      for (final domain in [
        '*',
        '*.test/path',
        'https://example.test',
        '127.0.0.1',
        '-bad.test',
      ]) {
        await expectLater(
          service.saveOptions(plugin, {
            'http': [domain],
          }),
          throwsFormatException,
        );
      }
      await expectLater(
        service.saveOptions(plugin, {'loginUrl': 'https://outside.test/'}),
        throwsFormatException,
      );
      await expectLater(
        service.saveOptions(plugin, {'userAgent': 'test\r\nInjected: 1'}),
        throwsFormatException,
      );
      await expectLater(
        service.saveOptions(plugin, {
          'cookies': [
            {
              'name': 'x',
              'value': 'a\r\nfoo',
              'domain': 'original.test',
              'path': '/',
            },
          ],
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'saved settings and storage reach the runtime and clear keeps domain grants',
    () async {
      final service = IduanJuService(evaluate: _evaluate);
      final plugin = _plugin();
      await service.install(plugin);
      await service.saveOptions(plugin, {
        'http': ['mirror.test'],
        'settings': {'mirror': 'saved'},
        'cookies': [
          {
            'name': 'session',
            'value': 'test',
            'domain': 'mirror.test',
            'path': '/',
          },
        ],
      });
      await service.saveStorage(plugin.id, {'count': 8});
      expect(await service.call(plugin, 'home'), {
        'mirror': 'saved',
        'count': 8,
      });
      await service.clearData(plugin);
      expect(await service.storage(plugin.id), isEmpty);
      final options = await service.options(plugin.id);
      expect(options['http'], ['mirror.test']);
      expect(options['cookies'], isNull);
      expect(await service.call(plugin, 'home'), {'mirror': 'saved'});
      await service.manage(plugin.id);
      expect(await service.options(plugin.id), isEmpty);
    },
  );

  test(
    'cookie scope, secure flag, expiry and deletion survive serialization',
    () {
      final session = IduanJuSession([]);
      session.receive(Uri.parse('https://sub.example.test/account/login'), [
        Cookie('host', 'one')..secure = true,
        Cookie('domain', 'two')
          ..domain = '.example.test'
          ..path = '/',
        Cookie('bad', 'three')..domain = '.outside.test',
      ]);
      final restored = IduanJuSession(jsonDecode(jsonEncode(session.cookies)));
      expect(
        restored.header(Uri.parse('https://sub.example.test/account')),
        'host=one; domain=two',
      );
      expect(
        restored.header(Uri.parse('https://other.example.test/')),
        'domain=two',
      );
      expect(
        restored.header(Uri.parse('http://sub.example.test/account/a')),
        'domain=two',
      );
      expect(
        restored.header(Uri.parse('https://sub.example.test/accounting')),
        'domain=two',
      );
      expect(restored.header(Uri.parse('https://example.test.evil.test/')), '');
      restored.receive(Uri.parse('https://sub.example.test/'), [
        Cookie('domain', '')
          ..domain = '.example.test'
          ..path = '/'
          ..maxAge = 0,
      ]);
      expect(restored.header(Uri.parse('https://other.example.test/')), '');
    },
  );

  test('browser and HTTP forms of the same cookie keep the latest value', () {
    final session = IduanJuSession([
      {
        'name': 'session',
        'value': 'old',
        'domain': 'example.test',
        'path': '/',
        'hostOnly': false,
      },
      {
        'name': 'session',
        'value': 'browser',
        'domain': '.Example.test',
        'path': '/',
        'hostOnly': false,
      },
    ]);
    final url = Uri.parse('https://sub.example.test/');
    expect(session.header(url), 'session=browser');
    session.receive(url, [
      Cookie('session', 'latest')..domain = '.example.test',
    ]);
    expect(session.header(url), 'session=latest');
    session.receive(url, [
      Cookie('session', '')
        ..domain = '.example.test'
        ..maxAge = 0,
    ]);
    expect(session.header(url), isEmpty);
  });

  testWidgets('replacing a domain clears the old saved verification URL', (
    tester,
  ) async {
    final service = IduanJuService();
    final plugin = _plugin();
    await service.install(plugin);
    await service.saveOptions(plugin, {'loginUrl': 'https://original.test/'});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [iduanjuServiceProvider.overrideWithValue(service)],
        child: const MaterialApp(home: IduanJuSourcesPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('编辑编辑测试'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, '可访问的网络域名');
    await tester.enterText(field, 'mirror.test');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final options = await service.options(plugin.id);
    expect(options['http'], ['mirror.test']);
    expect(idjText(options['loginUrl']), isEmpty);
    expect(find.byType(IduanJuEditorPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'clears saved plugin data when the browser is unavailable',
    (tester) async {
      const browser = MethodChannel('io.jns.webview.win');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(browser, (_) async {
        throw PlatformException(
          code: 'unavailable',
          message: 'WebView2 unavailable',
        );
      });
      addTearDown(() => messenger.setMockMethodCallHandler(browser, null));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = IduanJuService();
      final plugin = _plugin();
      await service.saveStorage(plugin.id, {'saved': true});
      await service.saveOptions(plugin, {
        'http': ['original.test'],
        'cookies': [
          {
            'name': 'session',
            'value': 'test',
            'domain': 'original.test',
            'path': '/',
          },
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: IduanJuEditorPage(plugin: plugin, service: service),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('清除 Cookie 与存储'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.widgetWithText(FilledButton, '清除'));
      await tester.pumpAndSettle();
      expect(await service.storage(plugin.id), isEmpty);
      expect((await service.options(plugin.id))['cookies'], isNull);
      expect((await service.options(plugin.id))['http'], ['original.test']);
      expect(find.textContaining('网页会话清理失败'), findsOneWidget);
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'edit appears before uninstall and saves a new authorized domain',
    (tester) async {
      final service = IduanJuService();
      await service.install(_plugin());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [iduanjuServiceProvider.overrideWithValue(service)],
          child: const MaterialApp(home: IduanJuSourcesPage()),
        ),
      );
      await tester.pumpAndSettle();
      final edit = find.byTooltip('编辑编辑测试');
      final remove = find.byTooltip('卸载编辑测试');
      expect(tester.getCenter(edit).dx, lessThan(tester.getCenter(remove).dx));
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(find.byType(IduanJuEditorPage), findsOneWidget);
      final field = find.widgetWithText(TextField, '可访问的网络域名');
      await tester.enterText(field, 'original.test\nmirror.test');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.byType(IduanJuEditorPage), findsNothing);
      expect(
        (await service.plugins()).single.allows(
          Uri.parse('https://mirror.test/'),
        ),
        true,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
