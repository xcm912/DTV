import 'dart:async';

/// One-audio-at-a-time registry for the bottom-bar players
/// (WebDAV music, FM radio, Bili音乐). Each controller registers
/// its stop callback when its singleton is first created — a
/// player that was never created cannot be playing — and starting
/// playback stops every other registered player, so two audios
/// never overlap whichever entry point starts first.
class AudioExclusion {
  AudioExclusion._();

  static final _stoppers = <String, Future<void> Function()>{};

  static void register(String name, Future<void> Function() stop) {
    _stoppers[name] = stop;
  }

  static Future<void> stopOthers(String except) async {
    for (final entry in _stoppers.entries) {
      if (entry.key == except) continue;
      await entry.value();
    }
  }
}
