import 'package:echotv/models/movie.dart';
import 'package:echotv/providers/android_tv_provider.dart';
import 'package:echotv/widgets/remote_action.dart';
import 'package:echotv/widgets/zen_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('TV 海报卡焦点框贴合整卡且线宽 2.5，不撑满行高', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final focus = FocusNode();
    addTearDown(focus.dispose);
    const posterWidth = 148.0;
    final rowHeight =
        posterWidth / MovieCard.posterAspectRatio +
        MovieCard.captionHeightFor(isTv: true) +
        12;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [androidTvProvider.overrideWith((ref) => true)],
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          home: Scaffold(
            body: SizedBox(
              height: rowHeight,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 6,
                ),
                children: [
                  SizedBox(
                    width: posterWidth,
                    child: MovieCard(
                      movie: DoubanSubject(
                        id: '1',
                        title: '明日乐园',
                        rate: '0',
                        cover: '',
                        year: '2026',
                      ),
                      onTap: () {},
                      focusNode: focus,
                      cover: const AspectRatio(
                        aspectRatio: MovieCard.posterAspectRatio,
                        child: ColoredBox(color: Colors.red),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The ring decoration hugs poster+title+caption instead of
    // stretching to the full row height (empty space inside the
    // ring below the caption, bottom edge clipped — Jason photo).
    final ringFinder = find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).border != null,
    );
    expect(ringFinder, findsOneWidget);
    final decoration =
        (tester.widget<DecoratedBox>(ringFinder).decoration as BoxDecoration);
    expect(decoration.border!.top.width, 2.5);
    expect(
      decoration.border!.top.color,
      RemoteAction.focusBorderColor,
    );
    final ringSize = tester.getSize(ringFinder);
    expect(ringSize.width, posterWidth);
    expect(ringSize.height, lessThan(rowHeight - 12));
    expect(
      ringSize.height,
      greaterThan(posterWidth / MovieCard.posterAspectRatio),
    );
  });
}
