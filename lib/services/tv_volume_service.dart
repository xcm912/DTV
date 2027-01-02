import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What a remote volume key asks for on Android TV.
enum TvVolumeAction { up, down, toggleMute }

/// Maps remote volume keys to actions; null for every other key.
/// Pure so the key handling is unit-testable without a device.
TvVolumeAction? tvVolumeActionForKey(LogicalKeyboardKey key) => switch (key) {
  LogicalKeyboardKey.audioVolumeUp => TvVolumeAction.up,
  LogicalKeyboardKey.audioVolumeDown => TvVolumeAction.down,
  LogicalKeyboardKey.audioVolumeMute => TvVolumeAction.toggleMute,
  _ => null,
};

/// System media volume snapshot from the native layer.
class TvVolumeState {
  const TvVolumeState({required this.volume, required this.muted});

  /// 0..1 fraction of the system media stream maximum.
  final double volume;
  final bool muted;

  /// What the in-app slider/icon should show.
  double get effectiveVolume => muted ? 0 : volume;

  static TvVolumeState? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final volume = raw['volume'];
    if (volume is! num) return null;
    return TvVolumeState(
      volume: volume.toDouble().clamp(0.0, 1.0),
      muted: raw['muted'] == true,
    );
  }
}

/// System-volume bridge: Android AudioManager STREAM_MUSIC in
/// MainActivity (channel dtv/android_tv, TV + phone + tablet),
/// iOS AVAudioSession outputVolume + MPVolumeView in AppDelegate
/// (channel dtv/system_volume). On Android/iOS the system media
/// volume is the single volume (Jason 1.1.61: iPad/平板/移动端
/// 音量要同步): the player runs at full gain, hardware keys,
/// in-app slider/gesture and mute all move the same stream.
/// Windows keeps the in-app player volume (desktop convention).
class TvVolumeService {
  TvVolumeService([MethodChannel? channel])
    : _channel =
          channel ??
          MethodChannel(
            defaultTargetPlatform == TargetPlatform.iOS
                ? 'dtv/system_volume'
                : 'dtv/android_tv',
          );

  /// Android (TV/phone/tablet) and iOS/iPadOS sync to the
  /// system volume; Windows does not.
  static bool get useSystemVolume =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  final MethodChannel _channel;

  Future<TvVolumeState?> current() => _invoke('getVolume');

  /// Speaker-first audio route (Jason 1.1.87: Bili音乐息屏/
  /// 操作其他内容后声音跑到听筒或消失). Android resets the
  /// audio mode to normal media + speakerphone + media focus;
  /// iOS re-asserts the playback category and overrides a
  /// receiver route to the loudspeaker. No-op elsewhere.
  Future<void> ensureSpeakerRoute() async {
    if (!useSystemVolume) return;
    try {
      await _channel.invokeMethod<void>('ensureSpeaker');
    } catch (_) {
      // Route repair is best-effort; playback continues.
    }
  }

  Future<TvVolumeState?> adjust(TvVolumeAction action) =>
      _invoke('adjustVolume', {
        'direction': switch (action) {
          TvVolumeAction.up => 1,
          TvVolumeAction.down => -1,
          TvVolumeAction.toggleMute => 0,
        },
      });

  Future<TvVolumeState?> setVolume(double fraction) =>
      _invoke('setVolume', {'volume': fraction.clamp(0.0, 1.0)});

  Future<TvVolumeState?> _invoke(String method, [Object? args]) async {
    try {
      return TvVolumeState.fromChannel(
        await _channel.invokeMethod<Object?>(method, args),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
