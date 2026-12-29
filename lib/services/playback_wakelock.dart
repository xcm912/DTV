import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Reference-counted screen-awake lease for video playback.
///
/// The platform wakelock is a single global switch (iOS idle timer,
/// Android FLAG_KEEP_SCREEN_ON, Windows SetThreadExecutionState), but
/// several owners used to flip it independently: EchoVideoPlayer
/// enabled it in initState and disabled it in dispose, media_kit's
/// Video widget disables it when its player pauses, Chewie disables
/// it on fullscreen exit when configured to. Any one of those
/// disables wins over a player that is still playing — on iOS that
/// showed up as the screen dimming and sleeping mid-movie (WebDAV
/// mp4, Jason 1.1.51) even though the player had enabled the lock.
///
/// Every video surface now holds a lease only while it is actually
/// playing. The global switch turns on with the first lease and off
/// when the last one is released, so disposing or pausing one player
/// can never darken another. While a lease is held, repeated
/// [setPlaying] calls (position updates) re-assert the lock at most
/// every [_reassertInterval], so a stray disable from outside this
/// class self-heals within seconds instead of lasting the movie.
class PlaybackWakelockLease {
  static const _reassertInterval = Duration(seconds: 10);

  static int _holders = 0;
  static DateTime? _lastAssert;

  /// Test seam: replaces the platform toggle.
  @visibleForTesting
  static Future<void> Function(bool enable)? toggleOverride;

  @visibleForTesting
  static int get holderCount => _holders;

  @visibleForTesting
  static void resetForTest() {
    _holders = 0;
    _lastAssert = null;
    toggleOverride = null;
  }

  bool _held = false;
  bool get held => _held;

  /// Acquire while playing (including buffering with play intent),
  /// release on pause/complete/error.
  void setPlaying(bool playing) => playing ? acquire() : release();

  void acquire() {
    if (_held) {
      _assert(force: false);
      return;
    }
    _held = true;
    _holders++;
    _assert(force: true);
  }

  /// Re-assert after events that may have flipped the global switch
  /// behind our back (fullscreen exit, app resume).
  void refresh() {
    if (_held) _assert(force: true);
  }

  void release() {
    if (!_held) return;
    _held = false;
    _holders--;
    if (_holders <= 0) {
      _holders = 0;
      _lastAssert = null;
      _toggle(false);
    }
  }

  void dispose() => release();

  void _assert({required bool force}) {
    final now = DateTime.now();
    final last = _lastAssert;
    if (!force && last != null && now.difference(last) < _reassertInterval) {
      return;
    }
    _lastAssert = now;
    _toggle(true);
  }

  static void _toggle(bool enable) {
    final toggle =
        toggleOverride ?? (bool value) => WakelockPlus.toggle(enable: value);
    unawaited(toggle(enable).catchError((Object _) {}));
  }
}
