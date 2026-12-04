import 'dart:async';

import 'package:video_player/video_player.dart';

/// A decoder warning must not erase a stream that is still advancing.
class ResilientVideoController extends VideoPlayerController {
  ResilientVideoController.networkUrl(
    super.url, {
    super.httpHeaders,
    super.formatHint,
    this.watchForStalls = true,
  }) : super.networkUrl();

  final bool watchForStalls;
  Timer? _stallTimer;
  Timer? _recoveryTimer;
  bool _recovering = false;
  bool _released = false;
  int _recoveryId = 0;

  @override
  set value(VideoPlayerValue next) {
    final previous = super.value;
    if (!_released && next.hasError && !previous.hasError && previous.isInitialized) {
      if (_recovering) return;
      _clearStallTimer();
      _recovering = true;
      final id = ++_recoveryId;
      // video_player replaces all metadata and stops its position timer on an
      // error. Keep the last usable state until the backend confirms a stall.
      super.value = previous.copyWith(errorDescription: null);
      _recoveryTimer = Timer(
        const Duration(milliseconds: 400),
        () => unawaited(_checkProgress(id, previous.position, 8, next.errorDescription!)),
      );
      return;
    }
    super.value = next;
    if (_released || !watchForStalls || _recovering || !next.isInitialized ||
        !next.isPlaying || next.isCompleted || next.hasError ||
        next.position != previous.position) {
      _clearStallTimer();
    }
    if (!_released && watchForStalls && !_recovering && next.isInitialized &&
        next.isPlaying && !next.isCompleted && !next.hasError) {
      _stallTimer ??= Timer(const Duration(seconds: 20), _reportStall);
    }
  }

  void _clearStallTimer() {
    _stallTimer?.cancel();
    _stallTimer = null;
  }

  void _reportStall() {
    _stallTimer = null;
    final current = value;
    if (_released || _recovering || !current.isPlaying || current.isCompleted ||
        current.hasError) {
      return;
    }
    unawaited(pause().catchError((Object _) {}));
    super.value = value.copyWith(
      isPlaying: false,
      isBuffering: false,
      errorDescription: '播放长时间没有进度，请重试或换源',
    );
  }

  Future<void> _checkProgress(
    int id, Duration before, int attempts, String error,
  ) async {
    if (_released || id != _recoveryId) return;
    Duration? position;
    try {
      position = await super.position.timeout(const Duration(milliseconds: 600));
    } catch (_) {
      // An unavailable backend is treated as a stall after the grace period.
    }
    if (_released || id != _recoveryId) return;
    if (position != null && position > before && value.isPlaying) {
      _recovering = false;
      super.value = value.copyWith(position: position, errorDescription: null);
      // Restore video_player's position timer, cancelled by its error handler.
      try {
        await play();
      } catch (_) {
        if (!_released && id == _recoveryId) {
          super.value = value.copyWith(isPlaying: false, isBuffering: false, errorDescription: error);
        }
      }
      return;
    }
    if (attempts <= 1) {
      _recovering = false;
      super.value = value.copyWith(isPlaying: false, isBuffering: false, errorDescription: error);
      return;
    }
    _recoveryTimer = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(_checkProgress(id, before, attempts - 1, error)),
    );
  }

  @override
  Future<void> dispose() {
    _released = true;
    ++_recoveryId;
    _clearStallTimer();
    _recoveryTimer?.cancel();
    return super.dispose();
  }
}
