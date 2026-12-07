import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/iduanju_video.dart';
import '../widgets/video_player.dart';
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
  });

  @override
  ConsumerState<PlayPage> createState() => _PlayPageState();
}

class _PlayPageState extends ConsumerState<PlayPage> {
  TvBoxPlayback? _playback;
  late int _episode = widget.initialEpisode;
  int _playbackAttempt = 0;
  bool _autoPlay = true;
  bool _reloading = false;
  bool _fullscreen = false, _restoreFullscreen = false;
  int? _finishedAttempt;
  String? _reloadError;
  Timer? _sleepTimer;
  int _sleepMinutes = 0;
  late final IduanJuVideoSettings? _enhanced = switch (widget.enhancedPreferences) {
    final prefs? => IduanJuVideoSettings(prefs),
    null => null,
  };
  late double? _speed = widget.playbackSpeed;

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
    _sleepTimer?.cancel();
    _enhanced?.dispose();
    super.dispose();
  }

  bool get _hasNext => widget.resolveEpisode != null && _episode + 1 < widget.episodeTitles.length;

  Future<void> _loadEpisode(int index) async {
    final resolve = widget.resolveEpisode;
    if (!mounted || _reloading || resolve == null || index < 0 ||
        index >= widget.episodeTitles.length) {
      return;
    }
    setState(() {
      _restoreFullscreen = _fullscreen;
      _fullscreen = false;
      _episode = index;
      _playbackAttempt++;
      _reloading = true;
      _reloadError = null;
    });
    try {
      final playback = await resolve(index);
      if (mounted) setState(() => _playback = playback);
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

  void _retry() => _loadEpisode(_episode);

  void _next(int current, int attempt) {
    if (current == _episode && attempt == _playbackAttempt && _hasNext) {
      _loadEpisode(current + 1);
    }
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
        if (didPop) return;
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: _reloading
                    ? const Center(child: CircularProgressIndicator())
                    : _reloadError != null
                    ? Center(
                        child: TextButton(
                          onPressed: _retry,
                          child: Text('$_reloadError · 重试'),
                        ),
                      )
                    : EchoVideoPlayer(
                        key: ValueKey(attempt),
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
                        initialPosition: widget.resumeEpisode?.call(current),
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
                        episodeIndex: current,
                        onEpisodeSelected: widget.resolveEpisode == null ? null : _loadEpisode,
                        startFullscreen: _restoreFullscreen,
                        onFullscreenChanged: (value) {
                          if (attempt == _playbackAttempt) {
                            _fullscreen = value;
                            if (value) _restoreFullscreen = false;
                          }
                        },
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
            Positioned(top: 40, left: 20, right: 20,
              child: _enhanced == null ? _pageActions(context) :
                ListenableBuilder(listenable: _enhanced, builder: (context, _) =>
                  _enhanced.inPictureInPicture ? const SizedBox.shrink() : _pageActions(context))),
          ],
        ),
      ),
    );
  }

  Widget _pageActions(BuildContext context) => Row(children: [
    IconButton(icon: const Icon(LucideIcons.chevronLeft, size: 28, color: Colors.white),
      onPressed: () => Navigator.maybePop(context)),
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
    if (widget.episodeTitles.length > 1)
      FilterChip(label: const Text('自动连播'), selected: _autoPlay,
        onSelected: (value) => setState(() => _autoPlay = value)),
  ]);
}
