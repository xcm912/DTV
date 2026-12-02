import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

class IosFlvPlayer extends StatefulWidget {
  const IosFlvPlayer({
    super.key,
    required this.url,
    required this.headers,
    required this.refreshUrl,
  });

  final Uri url;
  final Map<String, String> headers;
  final Future<Uri> Function() refreshUrl;

  @override
  State<IosFlvPlayer> createState() => _IosFlvPlayerState();
}

enum _StreamStatus { playing, reconnecting, failed }

class _IosFlvPlayerState extends State<IosFlvPlayer>
    with WidgetsBindingObserver {
  Player? _player;
  VideoController? _video;
  StreamSubscription<String>? _errors;
  StreamSubscription<bool>? _completion;
  final _status = ValueNotifier(_StreamStatus.playing);
  Timer? _retry;
  Timer? _watchdog;
  Duration _lastPosition = Duration.zero;
  int _attempts = 0;
  int _idleChecks = 0;
  int _advancingChecks = 0;
  bool _opening = false;
  bool _waitingForPlayback = false;
  bool _retryRequested = false;
  bool _background = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open(refresh: false));
    _watchdog = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _checkPlayback(),
    );
  }

  Future<void> _open({required bool refresh}) async {
    if (!mounted || _background || _opening) return;
    _opening = true;
    _idleChecks = 0;
    _advancingChecks = 0;
    _waitingForPlayback = true;
    if (refresh) _status.value = _StreamStatus.reconnecting;
    try {
      if (_player == null) {
        MediaKit.ensureInitialized();
        final player = Player();
        _player = player;
        _errors = player.stream.error.listen((_) => _scheduleRetry());
        _completion = player.stream.completed.listen((completed) {
          if (completed && !_opening) _scheduleRetry();
        });
        setState(() => _video = VideoController(player));
      }
      final player = _player!;
      final url = refresh ? await widget.refreshUrl() : widget.url;
      if (!mounted) return;
      if (_background) {
        _retryRequested = true;
        return;
      }
      await player
          .open(Media(url.toString(), httpHeaders: widget.headers))
          .timeout(const Duration(seconds: 10));
      if (mounted && _background) {
        _retryRequested = true;
        await player.pause();
      }
    } catch (_) {
      _retryRequested = true;
    } finally {
      _opening = false;
      if (mounted) {
        _lastPosition = _player?.state.position ?? Duration.zero;
        if (_retryRequested) _scheduleRetry();
      }
    }
  }

  void _checkPlayback() {
    final player = _player;
    if (!mounted ||
        player == null ||
        _background ||
        _opening ||
        _retry != null ||
        _status.value == _StreamStatus.failed) {
      return;
    }
    final state = player.state;
    if (state.position != _lastPosition) {
      _lastPosition = state.position;
      _waitingForPlayback = false;
      _idleChecks = 0;
      if (++_advancingChecks >= 2) _attempts = 0;
      _status.value = _StreamStatus.playing;
    } else if (state.playing || state.buffering || _waitingForPlayback) {
      _advancingChecks = 0;
      if (++_idleChecks >= 4) _scheduleRetry();
    } else {
      _idleChecks = 0;
    }
  }

  void _scheduleRetry() {
    if (!mounted || _retry != null || _status.value == _StreamStatus.failed) {
      return;
    }
    _retryRequested = true;
    if (_opening || _background) return;
    if (_attempts >= 4) {
      _status.value = _StreamStatus.failed;
      return;
    }
    _status.value = _StreamStatus.reconnecting;
    _retry = Timer(Duration(seconds: 1 << _attempts), () {
      _retry = null;
      _retryRequested = false;
      _attempts++;
      unawaited(_open(refresh: true));
    });
  }

  void _restart() {
    _attempts = 0;
    _retryRequested = false;
    unawaited(_open(refresh: true));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _background = true;
      _retry?.cancel();
      _retry = null;
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      _idleChecks = 0;
      if (_retryRequested) _scheduleRetry();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retry?.cancel();
    _watchdog?.cancel();
    _status.dispose();
    unawaited(_errors?.cancel());
    unawaited(_completion?.cancel());
    unawaited(_player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    if (video == null) {
      return _statusOverlay(showLoading: true);
    }
    return Video(
      controller: video,
      resumeUponEnteringForegroundMode: true,
      controls: (state) => Stack(
        fit: StackFit.expand,
        children: [AdaptiveVideoControls(state), _statusOverlay()],
      ),
    );
  }

  Widget _statusOverlay({bool showLoading = false}) => ValueListenableBuilder(
    valueListenable: _status,
    builder: (context, status, _) {
      if (status == _StreamStatus.failed) {
        return Center(
          child: TextButton(
            onPressed: _restart,
            child: const Text('直播连接中断 · 重试'),
          ),
        );
      }
      if (status == _StreamStatus.reconnecting || showLoading) {
        return IgnorePointer(
          child: Center(
            child: Text(
              status == _StreamStatus.reconnecting ? '正在重新连接直播…' : '正在加载直播…',
              style: const TextStyle(color: Colors.white),
            ),
          ),
        );
      }
      return const SizedBox.shrink();
    },
  );
}
