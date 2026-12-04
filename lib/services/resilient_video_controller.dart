import 'dart:async';

import 'package:video_player/video_player.dart';

/// A decoder warning must not erase a stream that is still advancing.
class ResilientVideoController extends VideoPlayerController {
  ResilientVideoController.networkUrl(
    super.url, {
    super.httpHeaders,
    super.formatHint,
  }) : super.networkUrl();

  Timer? _recoveryTimer;
  bool _recovering = false;
  bool _released = false;
  int _recoveryId = 0;

  @override
  set value(VideoPlayerValue next) {
    final previous = super.value;
    if (!_released && next.hasError && previous.isInitialized) {
      if (_recovering) return;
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
    _recoveryTimer?.cancel();
    return super.dispose();
  }
}
