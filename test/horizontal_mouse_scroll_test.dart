import 'package:echotv/widgets/horizontal_mouse_scroll.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mouse wheel and drag move an overflowing chip row',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 44,
            child: HorizontalMouseScroll(
              builder: (context, controller) => ListView.builder(
                controller: controller,
                scrollDirection: Axis.horizontal,
                itemCount: 30,
                itemBuilder: (context, index) => SizedBox(
                  width: 100,
                  child: Text('源站 $index'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final list = find.byType(ListView);
    ScrollableState state() =>
        tester.state<ScrollableState>(find.byType(Scrollable));
    expect(state().position.pixels, 0);

    // Vertical wheel over the row scrolls it horizontally (Win).
    final center = tester.getCenter(list);
    await tester.sendEventToBinding(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, 240)),
    );
    await tester.pump();
    expect(state().position.pixels, greaterThan(0));
    final afterWheel = state().position.pixels;

    // Mouse drag also moves it (default ScrollBehavior is touch-only).
    await tester.drag(list, const Offset(-200, 0),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(state().position.pixels, greaterThan(afterWheel));
  });
}
