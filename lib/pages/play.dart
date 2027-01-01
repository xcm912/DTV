import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/iduanju_video.dart';
import '../widgets/video_player.dart';
import '../widgets/remote_action.dart';
import '../services/tvbox_service.dart';
import '../services/live_playback_service.dart';

class PlayPage extends ConsumerStatefulWidget {
  final String videoUrl;
  final String title;
  final bool isLive;
  final Map<String, String> httpHeaders;
  final bool probeTvBoxMedia;
  final List<String> episodeTitles;
  final int initialEpisode;
  final Future<TvBoxPlayback> Function(int)? resolveEpisode;
  final Future<TvBoxPlayback?> Function(int, Uri)? resolveEpisodeFallback;
  final double? Function(int)? resumeEpisode;
  final void Function(int, double)? onEpisodeProgress;
  final bool enhancedGestures;
  final SharedPreferences? enhancedPreferences;
  final Future<List<Danmaku>> Function(int)? episodeDanmaku;
  final List<IduanJuSubtitle> Function(int)? episodeSubtitles;
  final LiveMediaFormat Function(int)? episodeFormat;
  final double? playbackSpeed;
  final ValueChanged<double>? onPlaybackSpeedChanged;

  /// Enter true fullscreen as soon as the player is ready (web
  /// sources pass fm.play {fullscreen:true} from their fullscreen
  /// button; without it the player stays embedded in the shell).
  final bool autoFullscreen;

  /// Resume offset (seconds) for the first episode only, e.g. a web
  /// source handing over mid-playback via fm.play {position}.
  final double? initialPosition;

  /// Label for the episode/playlist picker (music uses 播放列表).
  final String playlistLabel;

  /// Wrap to the first item after the last (music 合集播放).
  final bool loopPlaylist;

  const PlayPage({
    super.key,
    required this.videoUrl,
    required this.title,
    this.isLive = true,
    this.httpHeaders = const {},
    this.probeTvBoxMedia = false,
    this.episodeTitles = const [],
    this.initialEpisode = 0,
    this.resolveEpisode,
    this.resolveEpisodeFallback,
    this.resumeEpisode,
    this.onEpisodeProgress,
    this.enhancedGestures = false,
    this.enhancedPreferences,
    this.episodeDanmaku,
    this.episodeSubtitles,
    this.episodeFormat,
    this.playbackSpeed,
    this.onPlaybackSpeedChanged,
    this.autoFullscreen = false,
    this.initialPosition,
    this.playlistLabel = '选集',
    this.loopPlaylist = false,
  });

  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  final _playerKey = GlobalKey<EchoVideoPlayerState>();
  TvBoxPlayback? _playback;
  late int _episode = widget.initialEpisode;
  int _playbackAttempt = 0;
  bool _autoPlay = true;
  late bool _loop = widget.loopPlaylist;
  bool _reloading = false;
  int? _finishedAttempt;
  String? _reloadError;
  int? _requestedEpisode;
  Timer? _sleepTimer;
  Timer? _fullscreenTimer;
  int _sleepMinutes = 0;
  late final IduanJuVideoSettings? _enhanced = switch (widget.enhancedPreferences) {
    final prefs? => IduanJuVideoSettings(prefs),
    null => null,
  };
  late double? _speed = widget.playbackSpeed;

  @override
  void initState() {
    super.initState();
    if (widget.autoFullscreen) {
      // The Chewie controller only exists once the stream opens,
      // so keep asking until fullscreen is entered, playback
      // fails, or a bounded wait runs out. Entering fullscreen
      // uses the same route as the player's own fullscreen
      // button, so Windows also gets real window fullscreen
      // (taskbar/title bar hidden) via WindowsFullscreenVideo.
      var attempts = 0;
      var lastEnterAttempt = -100;
      bool tryEnter() {
        attempts++;
        final player = _playerKey.currentState;
        if (!mounted || attempts > 100 ||
            player?.hasPlaybackError == true) {
          return true;
        }
        if (player?.isFullscreenRouteActive == true) return true;
        // After a successful enter call the route push is in
        // flight; calling again too soon would stack a second
        // fullscreen route. Only re-ask after ~1s, which also
        // covers the flag-set-before-host-mounted case.
        if (attempts - lastEnterAttempt < 5) return false;
        if (player?.enterFullscreen() == true) {
          lastEnterAttempt = attempts;
          return player!.isFullscreenRouteActive;
        }
        return false;
      }
      // First try right after the first frame so fullscreen feels
      // immediate, then keep retrying while the stream opens.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (tryEnter()) return;
        _fullscreenTimer =
            Timer.periodic(const Duration(milliseconds: 200), (timer) {
          if (tryEnter()) {
            timer.cancel();
            if (identical(_fullscreenTimer, timer)) _fullscreenTimer = null;
          }
        });
      });
    }
  }

  void _setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    setState(() => _sleepMinutes = minutes);
    if (minutes == 0) return;
    final route = ModalRoute.of(context);
    _sleepTimer = Timer(Duration(minutes:minutes), () {
      if (mounted && route != null && route.isActive) {
        route.navigator?.removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    _fullscreenTimer?.cancel();
    _sleepTimer?.cancel();
    _enhanced?.dispose();
    super.dispose();
  }

  bool get _hasNext =>
      widget.resolveEpisode != null &&
      widget.episodeTitles.length > 1 &&
      (_loop || _episode + 1 < widget.episodeTitles.length);

  Future<void> _loadEpisode(int index) async {
    final resolve = widget.resolveEpisode;
    if (!mounted || _reloading || resolve == null || index < 0 ||
        index >= widget.episodeTitles.length) {
      return;
    }
    setState(() {
      _reloading = true;
      _requestedEpisode = index;
      _reloadError = null;
    });
    try {
      final playback = await resolve(index);
      if (mounted) {
        setState(() {
          _playback = playback;
          _episode = index;
          _playbackAttempt++;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _reloadError = error is FormatException
              ? error.message
              : '重新解析播放地址失败',
        );
      }
    } finally {
      if (mounted) setState(() => _reloading = false);
    }
  }

  void _retry() => _loadEpisode(_requestedEpisode ?? _episode);

  void _next(int current, int attempt) {
    if (current == _episode && attempt == _playbackAttempt && _hasNext) {
      _loadEpisode((current + 1) % widget.episodeTitles.length);
    }
  }

  void _leavePlayback() {
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;
    final navigator = route!.navigator;
    if (navigator?.canPop() == true) {
      _playerKey.currentState?.pauseForNavigation();
      navigator!.pop();
      return;
    }
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    _playerKey.currentState?.pauseForNavigation();
    router.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final current = _episode;
    final attempt = _playbackAttempt;
    final title = widget.episodeTitles.isEmpty
        ? widget.title : '${widget.title} · ${widget.episodeTitles[current]}';
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        // System/remote back: stop playback promptly instead of
        // waiting for dispose, same as the on-screen back button.
        if (didPop) _playerKey.currentState?.pauseForNavigation();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: EchoVideoPlayer(
                        key: _playerKey,
                        playbackRevision: attempt,
                        isResolving: _reloading,
                        resolveError: _reloadError,
                        url: _playback?.url.toString() ?? widget.videoUrl,
                        title: title,
                        isLive: widget.isLive,
                        httpHeaders: _playback?.headers ?? widget.httpHeaders,
                        probeTvBoxMedia: widget.probeTvBoxMedia,
                        mediaFormat: widget.episodeFormat == null ? null :
                            () => widget.episodeFormat!(current),
                        enhancedGestures: widget.enhancedGestures && !widget.isLive,
                        enhancedSettings: _enhanced,
                        loadDanmaku: widget.episodeDanmaku == null ? null : () => widget.episodeDanmaku!(current),
                        externalSubtitles: widget.episodeSubtitles?.call(current) ?? const [],
                        initialPlaybackSpeed: _speed,
                        onPlaybackSpeedChanged: (speed) {
                          _speed = speed;
                          widget.onPlaybackSpeedChanged?.call(speed);
                        },
                        initialPosition: attempt == 0 &&
                                current == widget.initialEpisode &&
                                widget.initialPosition != null
                            ? widget.initialPosition
                            : widget.resumeEpisode?.call(current),
                        onProgress: widget.onEpisodeProgress == null || widget.isLive
                            ? null : (position, duration, {isFinal = false}) {
                          if (_finishedAttempt != attempt && position.inSeconds > 0 &&
                              (isFinal || position.inSeconds % 10 == 0)) {
                            widget.onEpisodeProgress!(current, position.inSeconds.toDouble());
                          }
                        },
                        onRetry: widget.resolveEpisode == null ? null : _retry,
                        resolvePlaybackFallback: widget.resolveEpisodeFallback == null
                            ? null
                            : (url) => widget.resolveEpisodeFallback!(current, url),
                        hasNextEpisode: _hasNext,
                        onNextEpisode: _hasNext ? () => _next(current, attempt) : null,
                        episodeTitles: widget.episodeTitles,
                        episodePickerLabel: widget.playlistLabel,
                        episodeIndex: current,
                        onEpisodeSelected: widget.resolveEpisode == null ? null : _loadEpisode,
                        onEnded: widget.isLive || widget.episodeTitles.isEmpty ? null : () {
                          _finishedAttempt = attempt;
                          widget.onEpisodeProgress?.call(current, 0);
                          if (_autoPlay) _next(current, attempt);
                        },
                        referer:
                            widget.isLive && widget.videoUrl.startsWith('http')
                            ? Uri.parse(widget.videoUrl).origin
                            : '',
                      ),
            ),
            Positioned(top: 0, left: 0, right: 0,
              child: SafeArea(
                bottom: false,
                minimum: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: _enhanced == null ? _pageActions(context) :
                  ListenableBuilder(listenable: _enhanced, builder: (context, _) =>
                    _enhanced.inPictureInPicture ? const SizedBox.shrink() : _pageActions(context)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageActions(BuildContext context) => Row(children: [
    IconButton(icon: const Icon(LucideIcons.chevronLeft, size: 28, color: Colors.white),
      onPressed: _leavePlayback),
    const Spacer(),
    if (widget.enhancedGestures && !widget.isLive)
      PopupMenuButton<int>(
        tooltip: '定时关闭',
        icon: Icon(Icons.timer_outlined, color: _sleepMinutes == 0 ? Colors.white : Colors.amber),
        onSelected: _setSleepTimer,
        itemBuilder: (_) => [
          for (final minutes in [0, 15, 30, 60])
            CheckedPopupMenuItem(value: minutes, checked: _sleepMinutes == minutes,
              child: Text(minutes == 0 ? '关闭定时' : '$minutes 分钟后关闭')),
        ],
      ),
    if (!widget.isLive && widget.episodeTitles.length > 1) ...[
      TvFocusBorder(borderRadius: 20, child: FilterChip(label: const Text('自动连播'), selected: _autoPlay,
        onSelected: (value) => setState(() => _autoPlay = value))),
      const SizedBox(width: 8),
      TvFocusBorder(borderRadius: 20, child: FilterChip(label: const Text('循环播放'), selected: _loop,
        onSelected: (value) => setState(() => _loop = value))),
    ],
  ]);
}
