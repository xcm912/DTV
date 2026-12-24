import 'package:flutter/services.dart';

/// What a remote volume key asks for on Android TV.
enum TvVolumeAction { up, down, toggleMute }

/// Maps remote volume keys to actions; null for every other key.
/// Pure so the key handling is unit-testable without a device.
TvVolumeAction? tvVolumeActionForKey(LogicalKeyboardKey key) =>
    switch (key) {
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

/// Android TV system-volume bridge (AudioManager STREAM_MUSIC in
/// MainActivity). On TV the system media volume is the single volume:
/// the player itself runs at full gain, the remote volume keys adjust
/// the system stream, and the in-app slider reads/writes the same
/// stream, so the two can never drift apart. Only call this when
/// isTvMode is true; phones/tablets/Windows/iOS keep the in-app
/// player volume exactly as before.
class TvVolumeService {
  TvVolumeService([MethodChannel? channel])
    : _channel = channel ?? const MethodChannel('dtv/android_tv');

  final MethodChannel _channel;

  Future<TvVolumeState?> current() => _invoke('getVolume');

  Future<TvVolumeState?> adjust(TvVolumeAction action) => _invoke(
    'adjustVolume',
    {'direction': switch (action) {
      TvVolumeAction.up => 1,
      TvVolumeAction.down => -1,
      TvVolumeAction.toggleMute => 0,
    }},
  );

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
