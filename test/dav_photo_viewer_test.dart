import 'package:echotv/pages/media_servers.dart';
import 'package:echotv/services/media_server_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('photo viewer goes next/prev in same folder', (tester) async {
    DavEntry img(String name) => DavEntry(
      name: name,
      href: 'http://127.0.0.1:9/$name',
      isDirectory: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DavPhotoViewerPage(
          images: [img('a.jpg'), img('b.jpg'), img('c.jpg')],
          initialIndex: 0,
          headers: const {},
        ),
      ),
    );
    await tester.pump();
    while (tester.takeException() != null) {}
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('a.jpg'), findsOneWidget);

    // On-screen next button.
    await tester.tap(find.byTooltip('下一张'));
    await tester.pumpAndSettle();
    while (tester.takeException() != null) {}
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('b.jpg'), findsOneWidget);

    // Arrow key (Windows keyboard / TV remote).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    while (tester.takeException() != null) {}
    expect(find.text('3 / 3'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    while (tester.takeException() != null) {}
    expect(find.text('2 / 3'), findsOneWidget);
  });
}
