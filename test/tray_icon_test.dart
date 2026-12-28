import 'dart:io';
import 'dart:typed_data';

import 'package:echotv/core/tray_icon.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('windowsTrayIconPath', () {
    test('resolves the bundled ICO next to the executable', () {
      expect(
        windowsTrayIconPath(r'C:\Apps\DTV\DTV.exe'),
        r'C:\Apps\DTV\data\flutter_assets\assets\icon\app_icon.ico',
      );
    });

    test('handles forward slashes and paths with spaces', () {
      expect(
        windowsTrayIconPath('C:/Program Files/DTV/DTV.exe'),
        r'C:/Program Files/DTV\data\flutter_assets\assets\icon\app_icon.ico',
      );
    });
  });

  test('bundled tray ICO is a valid multi-size icon matching the runner', () {
    final asset = File('assets/icon/app_icon.ico').readAsBytesSync();
    final runner = File(
      'windows/runner/resources/app_icon.ico',
    ).readAsBytesSync();
    expect(asset, runner, reason: 'tray icon must match the app icon');

    final header = ByteData.sublistView(asset);
    expect(header.getUint16(0, Endian.little), 0, reason: 'reserved');
    expect(header.getUint16(2, Endian.little), 1, reason: 'icon type');
    final count = header.getUint16(4, Endian.little);
    expect(count, greaterThanOrEqualTo(6));

    final sizes = <int>{};
    for (var i = 0; i < count; i++) {
      final entry = 6 + i * 16;
      final width = asset[entry] == 0 ? 256 : asset[entry];
      final height = asset[entry + 1] == 0 ? 256 : asset[entry + 1];
      expect(width, height);
      expect(header.getUint16(entry + 6, Endian.little), 32,
          reason: '32bpp entries');
      sizes.add(width);
    }
    // Tray (16/20/24), taskbar (32/40/48) and large sizes all covered.
    expect(sizes, containsAll(<int>[16, 20, 24, 32, 48, 256]));
  });
}
