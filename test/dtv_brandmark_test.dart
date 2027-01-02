import 'package:echotv/widgets/dtv_brandmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('gradient logo switches asset by theme and fits narrow sidebar', (
    tester,
  ) async {
    for (final (brightness, asset) in [
      (Brightness.dark, 'assets/icon/dtv_logo_dark.png'),
      (Brightness.light, 'assets/icon/dtv_logo_light.png'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(brightness),
          theme: ThemeData(brightness: brightness),
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              // TV narrow sidebar content width: 165 - 24 - 20 = 121.
              child: SizedBox(width: 121, child: DtvBrandmark(height: 30)),
            ),
          ),
        ),
      );
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as AssetImage).assetName, asset);
      final size = tester.getSize(find.byType(DtvBrandmark));
      expect(size.height, 30);
      expect(size.width, lessThanOrEqualTo(121));
      expect(tester.takeException(), isNull);
    }
  });
}
