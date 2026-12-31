import 'dart:async';

import 'package:video_player/video_player.dart';

String describePlaybackError(Object? error) {
  final message = error.toString().toLowerCase();
  if (message.contains('长时间没有进度')) return '播放长时间没有进度，请重试或切换线路';
  if (error is TimeoutException || message.contains('timed out') ||
      message.contains('timeout')) {
    return '视频连接超时，请重试或切换线路';
  }
  if (RegExp(r'\b(?:401|403)\b').hasMatch(message)) {
    return '源站拒绝访问（HTTP 403，常见于运营商/地域限制），请切换线路或频道';
  }
  if (RegExp(r'\b(?:404|410)\b').hasMatch(message)) {
    return '源站文件不存在或已失效（HTTP 404），请切换线路或频道';
  }
  final httpStatus = RegExp(
    r'(?:http|status|code)[^0-9]{0,12}([45]\d\d)\b',
  ).firstMatch(message);
  if (httpStatus != null) {
    return '源站返回 HTTP ${httpStatus.group(1)}，请重试或切换线路';
  }
  if (message.contains('decoder') || message.contains('decode')) {
    return '播放器解码失败，请重试或切换线路';
  }
  if (message.contains('network') || message.contains('connection')) {
    return '与视频源的连接中断，请重试或切换线路';
  }
  return '无法读取视频数据，请重试或切换线路';
}

/// A decoder warning must not erase a stream that is still advancing.
class ResilientVideoController extends VideoPlayerController {
  ResilientVideoController.networkUrl(
    super.url, {
    super.httpHeaders,
    super.formatHint,
    super.videoPlayerOptions,
    this.watchForStalls = true,
  }) : super.networkUrl();

  final bool watchForStalls;
  Timer? _stallTimer;
  Timer? _recoveryTimer;
  Timer? _seekTimer;
  Duration? _seekTarget;
  Duration? _seekOrigin;
  Duration? _seekSample;
  Future<void>? _pendingSeek;
  bool _recovering = false;
  bool _released = false;
  int _recoveryId = 0;
  int _bufferingStallExtensions = 0;

  /// seekTo publishes the requested position before the decoder reaches it.
  bool get isSeeking => _seekTarget != null;

  void _finishSeek() {
    _seekTimer?.cancel();
    _seekTarget = null;
    _seekOrigin = null;
    _seekSample = null;
  }

  @override
  Future<void> seekTo(Duration position) async {
    if (_released || !value.isInitialized) return;
    if (_pendingSeek != null && position == _seekTarget) {
      return _pendingSeek!;
    }
    if (_recovering) {
      _recoveryId++;
      _recoveryTimer?.cancel();
      _recovering = false;
    }
    _clearStallTimer();
    _seekOrigin = value.position;
    _seekTarget = position < Duration.zero ? Duration.zero :
        position > value.duration ? value.duration : position;
    _seekSample = null;
    _seekTimer?.cancel();
    _seekTimer = Timer(const Duration(seconds: 15), () {
      _finishSeek();
      value = value;
    });
    final pending = _pendingSeek = super.seekTo(position);
    try {
      await pending;
    } catch (_) {
      _finishSeek();
      rethrow;
    } finally {
      if (identical(_pendingSeek, pending)) _pendingSeek = null;
    }
  }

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
        () => unawaited(_checkProgress(id, previous.position,
            isSeeking ? 30 : 8, next.errorDescription!)),
      );
      return;
    }
    super.value = next;
    final target = _seekTarget;
    if (target != null && next.position > target + const Duration(milliseconds: 250) &&
        (next.position - target).abs() < const Duration(seconds: 4)) {
      _finishSeek();
    }
    if (_released || !watchForStalls || _recovering || !next.isInitialized ||
        isSeeking ||
        !next.isPlaying || next.isCompleted || next.hasError ||
        next.position != previous.position) {
      _clearStallTimer();
      if (next.position != previous.position) {
        _bufferingStallExtensions = 0;
      }
    }
    if (!_released && watchForStalls && !_recovering && next.isInitialized &&
        !isSeeking &&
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
    // Legitimate cache-pause buffering (slow drive refilling
    // the cushion) is not a dead stream: give it up to two
    // extra windows (60s total) before declaring a stall.
    if (current.isBuffering && _bufferingStallExtensions < 2) {
      _bufferingStallExtensions++;
      _stallTimer = Timer(const Duration(seconds: 20), _reportStall);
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
    final target = _seekTarget;
    final origin = _seekOrigin;
    final previousSample = _seekSample;
    if (position != null && target != null &&
        (position - target).abs() <= const Duration(seconds: 4)) {
      _seekSample = position;
    }
    final progressed = position != null && (target == null || origin == null
        ? position > before
        : previousSample != null && position > previousSample &&
            position != origin &&
            (position - target).abs() <= const Duration(seconds: 4));
    if (position != null && progressed && (value.isPlaying || target != null)) {
      _recovering = false;
      _finishSeek();
      super.value = value.copyWith(position: position, errorDescription: null);
      // Restore video_player's position timer, cancelled by its error handler.
      try {
        if (value.isPlaying) await play();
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
    _seekTimer?.cancel();
    return super.dispose();
  }
}
