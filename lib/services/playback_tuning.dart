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
Map<String, String> mpvPlaybackProperties({required bool isLive,
  int width = 0, int height = 0, double fps = 0, bool desktop = false}) => {
  'video-sync': 'audio',
  // Keep decoder reference frames intact; drop only frames too late to present.
  'framedrop': 'vo',
  'hr-seek-framedrop': 'yes',
  if (desktop && !isLive && (width >= 3800 || height >= 2100) && fps >= 50) ...{
    // Avoid expensive extra passes on UHD high-frame-rate video. Hardware decode
    // stays under VideoController's auto selection and software fallback.
    'scale': 'bilinear',
    'dscale': 'bilinear',
    'cscale': 'bilinear',
    'deband': 'no',
    'interpolation': 'no',
  },
  if (!isLive) ...{
    'demuxer-max-bytes': '${(desktop && (width >= 3800 || height >= 2100) ? 256 : 128) * 1024 * 1024}',
    'demuxer-max-back-bytes': '${(desktop && (width >= 3800 || height >= 2100) ? 64 : 32) * 1024 * 1024}',
    'cache': 'yes',
    'cache-secs': '30',
    'demuxer-readahead-secs': '30',
  },
};

Future<void> applyMpvPlaybackProperties(
  Future<void> Function(String, String) setProperty, {
  required bool isLive,
  int width = 0, int height = 0, double fps = 0, bool desktop = false,
}) async {
  for (final entry in mpvPlaybackProperties(isLive: isLive,
      width: width, height: height, fps: fps, desktop: desktop).entries) {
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
    final state = player.state;
    final selected = state.tracks.video.where((track) => track.id == state.track.video.id).firstOrNull;
    final track = selected ?? state.tracks.video.where((track) => track.w != null).firstOrNull;
    double fps = track?.fps ?? 0;
    if (fps <= 0) {
      try {
        fps = double.tryParse(await native.getProperty('container-fps')
            .timeout(const Duration(milliseconds: 300))) ?? 0;
      } catch (_) {}
    }
    await applyMpvPlaybackProperties(native.setProperty, isLive: isLive,
      width: state.videoParams.w ?? state.width ?? track?.w ?? 0,
      height: state.videoParams.h ?? state.height ?? track?.h ?? 0,
      fps: fps,
      desktop: defaultTargetPlatform == TargetPlatform.windows,
    );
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
