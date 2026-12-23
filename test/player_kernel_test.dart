import 'package:echotv/services/player_kernel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('platform kernel options and defaults', () {
    expect(playerKernelsFor(TargetPlatform.android),
        [PlayerKernel.exoplayer, PlayerKernel.mpv]);
    expect(defaultPlayerKernel(TargetPlatform.android), PlayerKernel.exoplayer);
    expect(playerKernelsFor(TargetPlatform.iOS),
        [PlayerKernel.automatic, PlayerKernel.mpv, PlayerKernel.system]);
    expect(defaultPlayerKernel(TargetPlatform.iOS), PlayerKernel.automatic);
    expect(playerKernelsFor(TargetPlatform.windows), [PlayerKernel.mpv]);
    expect(defaultPlayerKernel(TargetPlatform.windows), PlayerKernel.mpv);
  });

  test('kernel choice persists and invalid values fall back to default', () async {
    SharedPreferences.setMockInitialValues({});
    PlayerKernelStore.resetForTest();
    // Test host platform is Android by default in flutter_test.
    expect(await PlayerKernelStore.load(), PlayerKernel.exoplayer);
    await PlayerKernelStore.save(PlayerKernel.mpv);
    PlayerKernelStore.resetForTest();
    expect(await PlayerKernelStore.load(), PlayerKernel.mpv);
    expect(PlayerKernelStore.current, PlayerKernel.mpv);

    SharedPreferences.setMockInitialValues({'player_kernel': 'system'});
    PlayerKernelStore.resetForTest();
    // 'system' is not offered on Android, so the platform default wins.
    expect(await PlayerKernelStore.load(), PlayerKernel.exoplayer);
  });
}
