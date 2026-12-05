import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../widgets/video_player.dart';
import '../services/tvbox_service.dart';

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
  String? _reloadError;

  bool get _hasNext => widget.resolveEpisode != null && _episode + 1 < widget.episodeTitles.length;

  Future<void> _loadEpisode(int index) async {
    final resolve = widget.resolveEpisode;
    if (!mounted || _reloading || resolve == null || index < 0 ||
        index >= widget.episodeTitles.length) {
      return;
    }
    setState(() {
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
            Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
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
                        onRetry: widget.resolveEpisode == null ? null : _retry,
                        resolvePlaybackFallback: widget.resolveEpisodeFallback == null
                            ? null
                            : (url) => widget.resolveEpisodeFallback!(current, url),
                        hasNextEpisode: _hasNext,
                        onNextEpisode: _hasNext ? () => _next(current, attempt) : null,
                        onEnded: _autoPlay && _hasNext ? () {
                          if (_autoPlay) _next(current, attempt);
                        } : null,
                        referer:
                            widget.isLive && widget.videoUrl.startsWith('http')
                            ? Uri.parse(widget.videoUrl).origin
                            : '',
                      ),
              ),
            ),
            if (widget.episodeTitles.length > 1)
              Positioned(
                top: 40,
                right: 20,
                child: FilterChip(
                  label: const Text('自动连播'),
                  selected: _autoPlay,
                  onSelected: (value) => setState(() => _autoPlay = value),
                ),
              ),

            // Back button - 采用与点播页一致的简洁风格
            Positioned(
              top: 40,
              left: 20,
              child: IconButton(
                icon: const Icon(
                  LucideIcons.chevronLeft,
                  size: 28,
                  color: Colors.white,
                ),
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
