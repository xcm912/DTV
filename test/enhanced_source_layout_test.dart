import 'dart:io';
import 'dart:ui' as ui;
import 'package:echotv/pages/tvbox.dart';
import 'package:echotv/pages/catpaw.dart';
import 'package:echotv/services/catpaw_service.dart';
import 'package:echotv/pages/hiker.dart';
import 'package:echotv/pages/iduanju.dart';
import 'package:echotv/pages/web_sources.dart';
import 'package:echotv/services/tvbox_service.dart';
import 'package:echotv/services/hiker_service.dart';
import 'package:echotv/services/web_source_service.dart';
import 'package:echotv/services/web_source_discovery.dart';
import 'package:echotv/widgets/main_layout.dart';
import 'package:echotv/widgets/dtv_brandmark.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/core/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('source pages fit phones, desktops and compact TV windows', (tester) async {
    SharedPreferences.setMockInitialValues({});
    for (final family in ['MiSans']) {
      final fonts = FontLoader(family);
      for (final weight in ['Normal', 'Medium', 'Semibold', 'Bold']) {
        fonts.addFont(rootBundle.load('fonts/MiSans-$weight.otf'));
      }
      await fonts.load();
    }
    await (FontLoader('packages/lucide_icons/Lucide')
      ..addFont(rootBundle.load('packages/lucide_icons/assets/lucide.ttf'))).load();
    await (FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final pages=<String,Widget>{'enhanced':const EnhancedSourcesPage(),
      'tvbox':const TvBoxSourcesPage(),'hiker':const HikerSourcesPage(),
      'catpaw':const CatPawSourcesPage(),
      'iduanju':const IduanJuSourcesPage(),
      'web':const WebSourcesPage(),'web-manage':const WebSourcesPage(manage:true)};
    for (final size in [const Size(320,640),const Size(1280,800),const Size(640,360)]) {
      tester.view.physicalSize=size; tester.view.devicePixelRatio=1;
      for (final entry in pages.entries) {
        final key=GlobalKey();
        await tester.pumpWidget(ProviderScope(overrides:[
          androidTvProvider.overrideWith((ref)async=>false),
          tvBoxSourcesProvider.overrideWith((ref)async=>[const TvBoxSource('a','影视精选站','精选影视资源.py',true)]),
          catPawSourcesProvider.overrideWith((ref)async=>[
            const CatPawSource('a','一起看TV','一起看TV_猫爪JS.js',true),
            const CatPawSource('b','麦田影视 · 自动选站','麦田影视_自动选站_猫爪JS.js',true),
            const CatPawSource('c','「直」动漫共和国','动漫共和国.js',true),
          ]),
          hikerSourcesProvider.overrideWith((ref)async=>[const HikerSource('a',{'title':'红果短剧','author':'海阔小程序'})]),
          webSourcesProvider.overrideWith((ref)async=>[WebSource('a','音乐与影视','',address:Uri.parse('https://example.com/music/'))]),
        ],child:MaterialApp(theme:ZenTheme.lightTheme().copyWith(
          textTheme: ZenTheme.lightTheme().textTheme.apply(fontFamily: 'MiSans'),
          primaryTextTheme: ZenTheme.lightTheme().primaryTextTheme.apply(fontFamily: 'MiSans'),
          appBarTheme: ZenTheme.lightTheme().appBarTheme.copyWith(
            titleTextStyle: const TextStyle(fontFamily: 'MiSans', fontSize: 20,
              fontWeight: FontWeight.w700, color: Colors.black)),
        ),
          home:RepaintBoundary(key:key,child:size.width>800?MainLayout(currentPath:'/settings',child:entry.value):entry.value))));
        await tester.pumpAndSettle();
        if (size.width > 800) {
          final brandmark = find.byType(DtvBrandmark);
          expect(brandmark, findsOneWidget);
          await tester.runAsync(() => precacheImage(
            const AssetImage('assets/icon/dtv_logo_light.png'),
            tester.element(brandmark),
          ));
          await tester.pumpAndSettle();
          final emblem = find.descendant(of: brandmark, matching: find.byType(RawImage));
          expect(tester.widget<RawImage>(emblem).image, isNotNull);
        }
        expect(tester.takeException(),isNull,reason:'${entry.key} $size');
        if (size.width == 320) {
          final source = switch (entry.key) {
            'tvbox' => ('影视精选站', find.text('进入')),
            'catpaw' => ('一起看TV', find.text('进入').first),
            'hiker' => ('红果短剧', find.byTooltip('删除小程序')),
            'web-manage' => ('音乐与影视', find.byTooltip('编辑')),
            _ => null,
          };
          if (source != null) {
            final title = find.text(source.$1);
            expect(title, findsOneWidget);
            expect(source.$2, findsOneWidget);
            expect(tester.getSize(title).width, greaterThanOrEqualTo(120));
            expect(tester.getBottomLeft(title).dy,
              lessThan(tester.getTopLeft(source.$2).dy));
          }
        }
        if (Platform.environment['DTV_RENDER_PREVIEWS']=='1' && size.width!=640) {
          await tester.runAsync(()async{
            final boundary=key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final image=await boundary.toImage();
            final bytes=(await image.toByteData(format:ui.ImageByteFormat.png))!;
            final folder=Directory('../previews')..createSync(recursive:true);
            await File('${folder.path}/${entry.key}-${size.width.toInt()}.png').writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }
      }
    }
    tester.view.resetPhysicalSize();tester.view.resetDevicePixelRatio();
  });
}
