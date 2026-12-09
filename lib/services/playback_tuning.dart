import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

enum IosPlaybackEngine {
  automatic('自动选择'),
  system('系统播放器'),
  compatibility('高兼容播放器');

  const IosPlaybackEngine(this.label);
  final String label;
}

/// Compressed packet limits, not decoded 4K frame allocations. Hardware
/// decoding remains enabled by media_kit_video's VideoController.
Map<String, String> mpvPlaybackProperties({required bool isLive}) => {
  'video-sync': 'audio',
  'framedrop': isLive ? 'vo' : 'decoder+vo',
  'hr-seek-framedrop': 'yes',
  if (!isLive) ...{
    'demuxer-max-bytes': '${128 * 1024 * 1024}',
    'demuxer-max-back-bytes': '${32 * 1024 * 1024}',
    'cache': 'yes',
    'cache-secs': '30',
    'demuxer-readahead-secs': '30',
  },
};

Future<void> applyMpvPlaybackProperties(
  Future<void> Function(String, String) setProperty, {
  required bool isLive,
}) async {
  for (final entry in mpvPlaybackProperties(isLive: isLive).entries) {
    try {
      await setProperty(entry.key, entry.value);
    } catch (error) {
      // An older libmpv build may omit an option. Keep the playable stream.
      debugPrint('Playback option ${entry.key} unavailable: $error');
    }
  }
}

Future<void> tuneMpvPlayback(Player player, {required bool isLive}) async {
  if (player.platform case final NativePlayer native) {
    await applyMpvPlaybackProperties(native.setProperty, isLive: isLive);
  }
}

Future<void> tuneIosSystemPlayback(int playerId) async {
  try {
    await const MethodChannel('dtv/iduanju_device')
        .invokeMethod<void>('configurePlayback', {'player': playerId})
        .timeout(const Duration(seconds: 2));
  } on MissingPluginException {
    // Widget tests and older platform builds can use the default buffering.
  } catch (error) {
    debugPrint('System playback tuning unavailable: $error');
  }
}
