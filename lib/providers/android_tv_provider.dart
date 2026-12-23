import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Native TV detection (uiMode / Leanback / no-touchscreen heuristics in
/// MainActivity). This alone misses cheap TV boxes that report themselves
/// as a normal Android device, so UI code must go through [resolveTvMode]
/// / [isTvMode] instead of reading this provider directly.
final androidTvProvider = FutureProvider<bool>((ref) async {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await const MethodChannel(
          'dtv/android_tv',
        ).invokeMethod<bool>('isTv') ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
});

/// Single source of truth for "should this screen behave like a TV".
///
/// True when the native layer detected a TV, or as a conservative
/// fallback for undetected boxes: Android + a large 16:9-ish landscape
/// viewport (logical width >= 1280, shortest side >= 600, aspect > 1.7).
/// A phone in landscape fails the shortest-side test, and tablets
/// (4:3 / 16:10, aspect <= 1.6) fail the aspect test, so neither is
/// reclassified as a TV. A 1080p box at density 1.5 (1280x720) passes;
/// denser boxes rely on the native no-touchscreen signal instead.
bool resolveTvMode({
  required bool nativeDetected,
  required TargetPlatform platform,
  required Size viewport,
}) {
  if (nativeDetected) return true;
  if (platform != TargetPlatform.android) return false;
  return viewport.width >= 1280 &&
      viewport.shortestSide >= 600 &&
      viewport.aspectRatio > 1.7;
}

/// [resolveTvMode] for a widget that already has the native result.
bool isTvMode(BuildContext context, bool nativeDetected) {
  return resolveTvMode(
    nativeDetected: nativeDetected,
    platform: Theme.of(context).platform,
    viewport: MediaQuery.sizeOf(context),
  );
}
