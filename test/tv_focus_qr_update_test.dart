import 'package:dio/dio.dart';
import 'package:echotv/pages/media_servers.dart';
import 'package:echotv/pages/tvbox.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/douban_service.dart';
import 'package:echotv/services/qr_input_service.dart';
import 'package:echotv/services/update_service.dart';
import 'package:echotv/widgets/qr_input_panel.dart';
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

void main() {
  testWidgets('TV focus overlay rings a plain ListTile focus', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      tvApp(
        Scaffold(
          body: ListView(
            children: [
              ListTile(title: const Text('第一项'), onTap: () {}),
              ListTile(title: const Text('第二项'), onTap: () {}),
            ],
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final rings = find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).border != null,
    );
    expect(rings, findsWidgets);
  });

  testWidgets('enhanced sources page claims first focus on TV', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(tvApp(const EnhancedSourcesPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final focused = FocusManager.instance.primaryFocus;
    expect(focused, isNotNull);
    expect(focused, isNot(isA<FocusScopeNode>()));
  });

  testWidgets('QR input button shows on TV, hidden on phone', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final button = QrInputButton(
      title: '扫码搜索',
      fields: const [QrFormField(key: 'q', label: '关键词', required: true)],
      onValues: (_) {},
    );
    await tester.pumpWidget(tvApp(Scaffold(body: button)));
    await tester.pump();
    expect(find.text('手机扫码输入'), findsOneWidget);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [androidTvProvider.overrideWith((ref) => false)],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(body: button),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('手机扫码输入'), findsNothing);
  });

  testWidgets('WebDAV folder search: TV right reaches QR, left returns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      tvApp(
        Scaffold(
          body: DavFolderSearchBar(
            controller: controller,
            query: '',
            onChanged: (_) {},
            onClear: () {},
            onQrKeyword: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('扫码搜索'), findsOneWidget);
    // Focus the search field, then D-pad right: cursor-at-end
    // must exit to the QR button instead of trapping in text.
    await tester.tap(find.byKey(const Key('webdav-folder-search')));
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'webdav folder search',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'webdav qr search button',
      reason: 'QR button must be reachable by remote (Jason 1.1.79)',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'webdav folder search',
    );
  });

  group('update service', () {
    test('version comparison', () {
      expect(UpdateService.hasNewVersion('1.1.29', 'v1.1.30'), isTrue);
      expect(UpdateService.hasNewVersion('1.1.30', '1.1.30'), isFalse);
      expect(UpdateService.hasNewVersion('1.2.0', '1.1.99'), isFalse);
      expect(UpdateService.hasNewVersion('1.1.29', ''), isFalse);
    });

    test('direct github urls, private-repo error and asset picking', () {
      expect(
        UpdateService.apiUrl,
        'https://api.github.com/repos/xcm912/DTV/releases/latest',
      );
      expect(UpdateService.errorMessageForStatus(404), contains('私有'));
      expect(UpdateService.errorMessageForStatus(403), contains('私有'));
      expect(UpdateService.errorMessageForStatus(500), isNot(contains('私有')));
      final assets = [
        {'name': 'DTV-Windows-x64.zip', 'browser_download_url': 'w'},
        {'name': 'DTV-Android-test.apk', 'browser_download_url': 'a'},
        {'name': 'DTV-iOS.ipa', 'browser_download_url': 'i'},
      ];
      expect(
        UpdateService.pickAsset(
          assets,
          platform: TargetPlatform.android,
        )?['browser_download_url'],
        'a',
      );
      expect(
        UpdateService.pickAsset(
          assets,
          platform: TargetPlatform.windows,
        )?['browser_download_url'],
        'w',
      );
      expect(
        UpdateService.pickAsset(
          assets,
          platform: TargetPlatform.iOS,
        )?['browser_download_url'],
        'i',
      );
    });
  });

  group('douban catalog speed', () {
    test('slow mirror does not block: official host wins the race, '
        'second call hits cache', () async {
      SharedPreferences.setMockInitialValues({});
      var requests = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            requests++;
            if (options.uri.host.contains('cmlius')) {
              // Dead mirror: hangs, then fails (measured 522 after 11.5s).
              await Future<void>.delayed(const Duration(seconds: 3));
              handler.reject(
                DioException(requestOptions: options, error: '522'),
              );
            } else {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'start': 0,
                    'total': 1,
                    'items': [
                      {'id': '1', 'title': '测试片', 'type': 'movie'},
                    ],
                  },
                ),
              );
            }
          },
        ),
      );
      final container = ProviderContainer(
        overrides: [
          doubanServiceProvider.overrideWith(
            (ref) => _MirrorCatalog(ref, dio: dio),
          ),
        ],
      );
      addTearDown(container.dispose);
      final service = container.read(doubanServiceProvider);

      final watch = Stopwatch()..start();
      final page = await service.getRecommendPage('movie', {'sort': 'U'});
      watch.stop();
      expect(page.items.single.title, '测试片');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));

      final before = requests;
      final again = await service.getRecommendPage('movie', {'sort': 'U'});
      expect(again.items.single.title, '测试片');
      expect(requests, before, reason: 'cache hit must not re-request');
    });
  });
}

class _MirrorCatalog extends DoubanService {
  _MirrorCatalog(super.ref, {required super.dio});

  @override
  Future<String> getDoubanBase(String subdomain) async =>
      'https://$subdomain.douban.cmliussss.net';
}
