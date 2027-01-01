import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:echotv/services/catpaw_service.dart';
import 'package:echotv/services/media_server_service.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/services/web_source_discovery.dart';
import 'package:echotv/services/web_source_service.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'TV sidebar up reaches every item after returning from playback',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(960, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const server = MediaServer(
        id: 's1',
        name: 'srv',
        baseUrl: 'http://127.0.0.1:8096',
        username: 'u',
        password: 'p',
      );
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (_, state, child) =>
                MainLayout(currentPath: state.matchedLocation, child: child),
            routes: [
              GoRoute(path: '/', builder: (_, _) => const Text('home')),
              for (final path in [
                '/search', '/movies', '/series', '/anime', '/variety',
                '/live', '/favorites', '/sources/hiker', '/sources/webdav',
                '/settings',
              ])
                GoRoute(path: path, builder: (_, _) => Text(path)),
              GoRoute(
                path: '/sources/emby',
                builder: (_, _) => Builder(
                  builder: (context) => Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            body: Center(
                              child: TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('返回播放页'),
                              ),
                            ),
                          ),
                        ),
                      ),
                      child: const Text('Emby影片'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            androidTvProvider.overrideWith((ref) => true),
            webDavServersProvider.overrideWith((ref) async => [server]),
            embyServersProvider.overrideWith((ref) async => [server]),
            tvBoxSourcesProvider.overrideWith(
              (ref) async => [const TvBoxSource('t1', 'tv', 'f.py', true)],
            ),
            catPawSourcesProvider.overrideWith(
              (ref) async => [const CatPawSource('c1', 'cat', 'f.js', true)],
            ),
            webSourcesProvider.overrideWith(
              (ref) async => [const WebSource('w1', 'web', '')],
            ),
            hikerSourcesProvider.overrideWith(
              (ref) async => [
                const HikerSource('h1', {'title': '独播库'}),
              ],
            ),
          ],
          child: MaterialApp.router(
            theme: ThemeData(platform: TargetPlatform.android),
            routerConfig: router,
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

      // Walk the sidebar down to Emby like Jason, enter it.
      for (var i = 0; i < 20 && !focused('Emby'); i++) {
        await press(LogicalKeyboardKey.arrowDown);
      }
      expect(focused('Emby'), isTrue);
      await press(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      // Enter content, open the (fake) player, come back.
      await press(LogicalKeyboardKey.arrowRight);
      expect(focused('Emby影片'), isTrue);
      await tester.tap(find.text('Emby影片'));
      await tester.pumpAndSettle();
      expect(find.text('返回播放页'), findsOneWidget);
      await tester.tap(find.text('返回播放页'));
      await tester.pumpAndSettle();
      expect(find.text('返回播放页'), findsNothing);
      // Back in the shell: left into the sidebar, then up must
      // walk every category above WebDAV, not stop there.
      await press(LogicalKeyboardKey.arrowLeft);
      final seen = <String>[];
      for (var i = 0; i < 14; i++) {
        for (final label in [
          '首页', '搜索', '电影', '剧集', '动漫', '综艺', '直播', '收藏',
          'TVBox源', '猫爪JS源', '网页源', '海阔小程序', 'WebDAV', 'Emby', '系统设置',
        ]) {
          if (find.text(label).evaluate().isNotEmpty && focused(label)) {
            seen.add(label);
          }
        }
        await press(LogicalKeyboardKey.arrowUp);
      }
      expect(seen, contains('海阔小程序'));
      expect(seen, contains('收藏'));
      expect(seen.last, '首页');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
