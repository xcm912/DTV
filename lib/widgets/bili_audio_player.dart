import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import '../services/android_video_backend.dart';
import '../services/bili_music_service.dart';
import '../services/ios_video_backend.dart';
import '../services/media_server_proxy.dart';
import '../services/resilient_video_controller.dart';
import 'audio_exclusion.dart';

/// Bili音乐 playback (Jason 1.1.73): one shared controller like
/// the FM/WebDAV bars — leaving the page keeps the music playing
/// in the shell bottom bar, starting Bili stops FM/WebDAV music
/// (and vice versa via [AudioExclusion]). Stream URLs are
/// resolved at play time only; they expire.
class BiliAudioPlayerController extends ChangeNotifier {
  BiliAudioPlayerController._() {
    AudioExclusion.register('bili', stop);
  }
  static final BiliAudioPlayerController instance =
      BiliAudioPlayerController._();

  List<BiliTrack> _tracks = const [];
  VideoPlayerController? _player;
  int _index = 0;
  int _generation = 0;
  bool _loading = false;
  bool _loop = true;
  bool _endedHandled = false;
  String? _error;

  final ValueNotifier<VideoPlayerValue?> progress = ValueNotifier(null);

  bool get hasQueue => _tracks.isNotEmpty;
  List<BiliTrack> get tracks => _tracks;
  int get index => _index;
  BiliTrack? get current => hasQueue ? _tracks[_index] : null;
  bool get loading => _loading;
  bool get loop => _loop;
  String? get error => _error;
  bool get isPlaying => progress.value?.isPlaying ?? false;

  bool isCurrent(BiliTrack track) =>
      hasQueue && _tracks[_index].identity == track.identity;

  Future<void> playQueue(List<BiliTrack> tracks, int index) async {
    if (tracks.isEmpty) return;
    await AudioExclusion.stopOthers('bili');
    _tracks = List.of(tracks);
    await _open(index.clamp(0, tracks.length - 1));
  }

  Future<void> playAt(int index) => _open(index);

  Future<void> _open(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    final generation = ++_generation;
    _index = index;
    _loading = true;
    _error = null;
    _endedHandled = false;
    progress.value = null;
    notifyListeners();
    final track = _tracks[index];
    try {
      final resolved = await BiliMusicService.instance.resolveAudio(track);
      if (generation != _generation) return;
      // Play through the local relay: the Bilibili CDN answers
      // 403 without a Referer (verified 2026-12-31), and not
      // every player backend forwards custom headers reliably.
      // The relay fetches upstream with the headers and serves
      // 127.0.0.1, exactly like WebDAV playback. Candidates are
      // tried in order (primary, backups, lower bandwidths);
      // a refused line falls through to the next instead of
      // failing the song.
      Object? lastError;
      for (final upstream in resolved.urls) {
        if (generation != _generation) return;
        try {
          final relayUrl = await MediaServerProxy.open(
            upstream,
            resolved.headers,
          );
          final diagnostic = await MediaServerProxy.probe(relayUrl);
          if (diagnostic != null) {
            lastError = diagnostic;
            continue;
          }
          final player = await _openPlayer(relayUrl, generation);
          if (player == null) return; // superseded
          final old = _player;
          _player = player;
          progress.value = player.value;
          player.addListener(() => _onValue(generation, player));
          if (old != null) unawaited(old.dispose());
          await player.play();
          return;
        } catch (error) {
          lastError = error;
        }
      }
      throw lastError ?? const BiliException('所有音频线路都不可用。');
    } catch (error) {
      if (generation != _generation) return;
      _error = error is BiliException
          ? error.message
          : '这首播放失败：${track.title}（${describePlaybackError(error)}，可换一首或点重试）';
    } finally {
      if (generation == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// Open one relay URL. Bilibili DASH audio is fragmented MP4
  /// with no video track: iOS goes straight to the MPV
  /// compatibility backend (AVFoundation is unreliable on
  /// progressive fMP4 audio), Android tries ExoPlayer first
  /// and falls back to MPV once, Windows is media_kit already.
  Future<ResilientVideoController?> _openPlayer(
    Uri relayUrl,
    int generation,
  ) async {
    final attempts = <Uri>[
      if (defaultTargetPlatform == TargetPlatform.iOS &&
          IosVideoBackend.isInstalled)
        IosVideoBackend.compatibilityUrl(relayUrl)
      else ...[
        relayUrl,
        if (defaultTargetPlatform == TargetPlatform.android &&
            AndroidVideoBackend.isInstalled)
          AndroidVideoBackend.mpvUrl(relayUrl),
      ],
    ];
    Object? lastError;
    for (final url in attempts) {
      final player = ResilientVideoController.networkUrl(
        url,
        videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
        watchForStalls: false,
      );
      try {
        await player.initialize().timeout(const Duration(seconds: 30));
        if (generation != _generation) {
          unawaited(player.dispose());
          return null;
        }
        return player;
      } catch (error) {
        lastError = error;
        unawaited(player.dispose());
        if (generation != _generation) return null;
      }
    }
    throw lastError ?? StateError('播放器打开失败');
  }

  void _onValue(int generation, VideoPlayerController player) {
    if (generation != _generation || !identical(player, _player)) return;
    progress.value = player.value;
    final value = player.value;
    if (value.hasError && _error == null && !_loading) {
      _error = '这首播放失败：${current?.title ?? ''}（可换一首，或点重试）';
      notifyListeners();
      return;
    }
    // Auto-next at track end (queue wraps when loop is on).
    if (!_endedHandled &&
        value.duration > Duration.zero &&
        value.position >= value.duration - const Duration(milliseconds: 400) &&
        !value.isPlaying &&
        !_loading) {
      _endedHandled = true;
      if (_index + 1 < _tracks.length) {
        unawaited(_open(_index + 1));
      } else if (_loop && _tracks.isNotEmpty) {
        unawaited(_open(0));
      }
    }
  }

  Future<void> toggle() async {
    final player = _player;
    if (player == null || _error != null) {
      if (hasQueue) await _open(_index);
      return;
    }
    if (player.value.isPlaying) {
      await player.pause();
    } else {
      await player.play();
    }
    progress.value = player.value;
    notifyListeners();
  }

  Future<void> seek(Duration position) async {
    await _player?.seekTo(position);
  }

  void toggleLoop() {
    _loop = !_loop;
    notifyListeners();
  }

  Future<void> retry() async {
    if (hasQueue) await _open(_index);
  }

  Future<void> next() async {
    if (!hasQueue) return;
    await _open((_index + 1) % _tracks.length);
  }

  Future<void> previous() async {
    if (!hasQueue) return;
    await _open((_index - 1 + _tracks.length) % _tracks.length);
  }

  Future<void> stop() async {
    _generation++;
    _tracks = const [];
    _error = null;
    _loading = false;
    progress.value = null;
    final player = _player;
    _player = null;
    notifyListeners();
    await player?.dispose();
  }

  @visibleForTesting
  void resetForTest() {
    _generation++;
    _tracks = const [];
    _player = null;
    _index = 0;
    _loading = false;
    _error = null;
    progress.value = null;
  }
}

/// Cover with the Referer Bilibili's image CDN expects.
class BiliCover extends StatelessWidget {
  const BiliCover({super.key, required this.url, this.size = 44});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        LucideIcons.music,
        size: size * 0.55,
        color: theme.colorScheme.onPrimaryContainer,
      ),
    );
    final cover = url;
    if (cover == null || cover.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        cover,
        width: size,
        height: size,
        fit: BoxFit.cover,
        headers: const {'Referer': biliReferer, 'User-Agent': biliUserAgent},
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

/// Bottom bar for Bili音乐, shown by the shell on phone/tablet
/// while a queue exists. Same shape as the FM bar, plus loop and
/// a seek slider.
class BiliAudioPlayerBar extends StatelessWidget {
  const BiliAudioPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = BiliAudioPlayerController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final track = controller.current;
        if (track == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.surfaceContainerHigh,
          elevation: 8,
          child: SafeArea(
            top: false,
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      BiliCover(url: track.cover, size: 40),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GestureDetector(
                          onTap: controller.error == null
                              ? () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const BiliNowPlayingPage(),
                                  ),
                                )
                              : () => unawaited(controller.retry()),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                controller.error ?? track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                  color: controller.error == null
                                      ? null
                                      : theme.colorScheme.error,
                                ),
                              ),
                              Text(
                                controller.loading
                                    ? '正在连接…'
                                    : 'Bili音乐 · ${track.author} · '
                                          '${controller.index + 1}/${controller.tracks.length}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          LucideIcons.repeat,
                          size: 20,
                          color: controller.loop
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurface.withValues(
                                  alpha: 0.45,
                                ),
                        ),
                        tooltip: controller.loop ? '队列循环开' : '队列循环关',
                        onPressed: controller.toggleLoop,
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.skipBack),
                        tooltip: '上一首',
                        onPressed: () => unawaited(controller.previous()),
                      ),
                      ValueListenableBuilder<VideoPlayerValue?>(
                        valueListenable: controller.progress,
                        builder: (context, value, _) {
                          final isPlaying = value?.isPlaying ?? false;
                          return IconButton(
                            icon: Icon(
                              controller.loading
                                  ? LucideIcons.loader
                                  : isPlaying
                                  ? LucideIcons.pause
                                  : LucideIcons.play,
                              size: 30,
                            ),
                            tooltip: isPlaying ? '暂停' : '播放',
                            onPressed: () => unawaited(controller.toggle()),
                          );
                        },
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.skipForward),
                        tooltip: '下一首',
                        onPressed: () => unawaited(controller.next()),
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.x),
                        tooltip: '关闭音乐',
                        onPressed: () => unawaited(controller.stop()),
                      ),
                    ],
                  ),
                  ValueListenableBuilder<VideoPlayerValue?>(
                    valueListenable: controller.progress,
                    builder: (context, value, _) {
                      final duration = value?.duration ?? Duration.zero;
                      final position = value?.position ?? Duration.zero;
                      if (duration <= Duration.zero) {
                        return const SizedBox(height: 4);
                      }
                      return SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 2,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                        ),
                        child: Slider(
                          value: position.inMilliseconds
                              .clamp(0, duration.inMilliseconds)
                              .toDouble(),
                          max: duration.inMilliseconds.toDouble(),
                          onChanged: (v) => unawaited(
                            controller.seek(Duration(milliseconds: v.round())),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Expanded now-playing page (Jason 1.1.75, bili-music form):
/// big cover, title/author, subtitle lyrics highlighted by
/// position, seek + transport controls. Bottom bar stays the
/// always-on surface; this page is opened by tapping it.
class BiliNowPlayingPage extends StatefulWidget {
  const BiliNowPlayingPage({super.key});

  @override
  State<BiliNowPlayingPage> createState() => _BiliNowPlayingPageState();
}

class _BiliNowPlayingPageState extends State<BiliNowPlayingPage> {
  final _controller = BiliAudioPlayerController.instance;
  List<BiliLyricLine> _lyrics = const [];
  String? _lyricsFor;
  bool _lyricsLoading = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_maybeLoadLyrics);
    _maybeLoadLyrics();
  }

  @override
  void dispose() {
    _controller.removeListener(_maybeLoadLyrics);
    super.dispose();
  }

  void _maybeLoadLyrics() {
    final track = _controller.current;
    if (track == null || track.identity == _lyricsFor) return;
    _lyricsFor = track.identity;
    setState(() {
      _lyrics = const [];
      _lyricsLoading = true;
    });
    BiliMusicService.instance.fetchLyrics(track).then((lines) {
      if (!mounted || _lyricsFor != track.identity) return;
      setState(() {
        _lyrics = lines;
        _lyricsLoading = false;
      });
    });
  }

  String _fmt(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(LucideIcons.chevronDown),
          tooltip: '收起',
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Bili音乐'),
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final track = _controller.current;
          if (track == null) {
            return const Center(child: Text('没有正在播放的歌曲'));
          }
          final wide = MediaQuery.sizeOf(context).width > 800;
          final coverAndTitle = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              BiliCover(url: track.cover, size: wide ? 300 : 260),
              const SizedBox(height: 20),
              Text(
                track.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                track.author,
                style: theme.textTheme.bodyMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (_controller.error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _controller.error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                TextButton(
                  onPressed: () => unawaited(_controller.retry()),
                  child: const Text('重试'),
                ),
              ],
            ],
          );
          final lyrics = _lyricsView(theme);
          final controls = _controls(theme);
          if (wide) {
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Row(
                children: [
                  Expanded(child: Center(child: coverAndTitle)),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(child: lyrics),
                        controls,
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Column(
              children: [
                coverAndTitle,
                const SizedBox(height: 12),
                Expanded(child: lyrics),
                controls,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _lyricsView(ThemeData theme) {
    if (_lyricsLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_lyrics.isEmpty) {
      return Center(child: Text('暂无歌词', style: theme.textTheme.bodyMedium));
    }
    return ValueListenableBuilder<VideoPlayerValue?>(
      valueListenable: _controller.progress,
      builder: (context, value, _) {
        final pos = (value?.position ?? Duration.zero).inMilliseconds / 1000;
        var active = 0;
        for (var i = 0; i < _lyrics.length; i++) {
          if (_lyrics[i].atSeconds <= pos) active = i;
        }
        return ListView.builder(
          itemCount: _lyrics.length,
          itemBuilder: (context, i) {
            final isActive = i == active;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Text(
                _lyrics[i].text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: isActive ? 18 : 15,
                  fontWeight: isActive ? FontWeight.w800 : FontWeight.w500,
                  color: isActive
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _controls(ThemeData theme) {
    return ValueListenableBuilder<VideoPlayerValue?>(
      valueListenable: _controller.progress,
      builder: (context, value, _) {
        final duration = value?.duration ?? Duration.zero;
        final position = value?.position ?? Duration.zero;
        final isPlaying = value?.isPlaying ?? false;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (duration > Duration.zero)
              Slider(
                value: position.inMilliseconds
                    .clamp(0, duration.inMilliseconds)
                    .toDouble(),
                max: duration.inMilliseconds.toDouble(),
                onChanged: (v) => unawaited(
                  _controller.seek(Duration(milliseconds: v.round())),
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_fmt(position), style: theme.textTheme.bodySmall),
                Text(
                  '${_controller.index + 1}/${_controller.tracks.length}',
                  style: theme.textTheme.bodySmall,
                ),
                Text(_fmt(duration), style: theme.textTheme.bodySmall),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: Icon(
                    LucideIcons.repeat,
                    color: _controller.loop
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface.withValues(alpha: 0.45),
                  ),
                  tooltip: _controller.loop ? '队列循环开' : '队列循环关',
                  onPressed: _controller.toggleLoop,
                ),
                IconButton(
                  icon: const Icon(LucideIcons.skipBack, size: 30),
                  tooltip: '上一首',
                  onPressed: () => unawaited(_controller.previous()),
                ),
                IconButton(
                  icon: Icon(
                    _controller.loading
                        ? LucideIcons.loader
                        : isPlaying
                        ? LucideIcons.pause
                        : LucideIcons.play,
                    size: 44,
                  ),
                  tooltip: isPlaying ? '暂停' : '播放',
                  onPressed: () => unawaited(_controller.toggle()),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.skipForward, size: 30),
                  tooltip: '下一首',
                  onPressed: () => unawaited(_controller.next()),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x),
                  tooltip: '关闭音乐',
                  onPressed: () {
                    unawaited(_controller.stop());
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
