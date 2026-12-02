import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
