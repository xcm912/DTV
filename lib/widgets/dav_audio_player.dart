import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import '../providers/android_tv_provider.dart';
import '../services/android_video_backend.dart';
import '../services/ios_video_backend.dart';
import '../services/media_server_service.dart';
import '../services/player_kernel.dart';
import '../services/resilient_video_controller.dart';
import 'audio_exclusion.dart';
import 'remote_action.dart';

/// Resolves a track to a playable URL (the WebDAV local relay, so
/// drive redirects and auth are handled exactly like video).
typedef DavAudioResolver =
    Future<({Uri url, Map<String, String> headers})> Function(DavEntry track);

/// Formats AVFoundation (iOS system kernel) cannot decode; these
/// go straight to the MPV compatibility backend on iOS.
const _iosSystemUnsupported = {
  'ogg',
  'oga',
  'opus',
  'ape',
  'wma',
  'wv',
  'tta',
  'shn',
  'dsf',
  'dff',
  'dts',
  'mka',
  'ra',
  'ram',
  'gsm',
  'alac',
};

/// Formats ExoPlayer (Android default kernel) cannot decode;
/// these are forced onto MPV for that one track on Android.
const _exoUnsupported = {
  'ape',
  'wma',
  'wv',
  'tta',
  'shn',
  'dsf',
  'dff',
  'dts',
  'ra',
  'ram',
  'gsm',
  'alac',
  'aiff',
  'aif',
  'aifc',
  'caf',
};

/// Whether [name] needs the MPV backend on this platform/kernel.
/// MPV (Windows always, or the user's chosen kernel) plays every
/// recognised audio format; the system kernels cover the common
/// ones (mp3/flac/m4a/aac/wav/ogg/opus…) and exotic formats are
/// routed to MPV instead of failing.
@visibleForTesting
bool davAudioNeedsMpv(String name, {TargetPlatform? platform}) {
  final ext = davFileExtension(name);
  return switch (platform ?? defaultTargetPlatform) {
    TargetPlatform.iOS =>
      PlayerKernelStore.current == PlayerKernel.mpv ||
          _iosSystemUnsupported.contains(ext),
    TargetPlatform.android =>
      PlayerKernelStore.current != PlayerKernel.mpv &&
          _exoUnsupported.contains(ext),
    _ => false,
  };
}

/// Same-folder WebDAV music playback (Jason 1.1.50): tapping a
/// track no longer opens the video player page; a bottom audio
/// bar appears on the list page instead. One shared controller,
/// so browsing into subfolders keeps the music (and the bar)
/// alive, starting a track elsewhere replaces the queue instead
/// of overlapping, and opening a video stops the music first.
class DavAudioPlayerController extends ChangeNotifier {
  DavAudioPlayerController._() {
    AudioExclusion.register('dav', stop);
  }
  static final DavAudioPlayerController instance = DavAudioPlayerController._();

  List<DavEntry> _tracks = const [];
  DavAudioResolver? _resolve;
  VideoPlayerController? _player;
  int _index = 0;
  int _generation = 0;
  bool _loop = true;
  bool _loading = false;
  bool _endedHandled = false;
  String? _error;

  /// Progress stream for the bar (position/duration/isPlaying);
  /// kept separate so position ticks don't rebuild the file list.
  final ValueNotifier<VideoPlayerValue?> progress = ValueNotifier(null);

  bool get hasQueue => _tracks.isNotEmpty;
  List<DavEntry> get tracks => _tracks;
  int get index => _index;
  DavEntry? get current => hasQueue ? _tracks[_index] : null;
  bool get loop => _loop;
  bool get loading => _loading;
  String? get error => _error;
  bool get isPlaying => progress.value?.isPlaying ?? false;

  bool isCurrentTrack(DavEntry entry) =>
      hasQueue && _tracks[_index].href == entry.href;

  Future<void> playQueue(
    List<DavEntry> tracks,
    int index,
    DavAudioResolver resolve,
  ) async {
    // WebDAV music, FM and Bili音乐 never overlap.
    await AudioExclusion.stopOthers('dav');
    _tracks = List.of(tracks);
    _resolve = resolve;
    await _open(index);
  }

  Future<void> playAt(int index) => _open(index);

  Future<void> _open(int index, {bool forceMpv = false}) async {
    final resolve = _resolve;
    if (resolve == null || index < 0 || index >= _tracks.length) return;
    final generation = ++_generation;
    _index = index;
    _loading = true;
    _error = null;
    _endedHandled = false;
    notifyListeners();
    final track = _tracks[index];
    try {
      // Resolve at play time: relay/drive URLs expire, never
      // resolve the whole queue up front.
      final relay = await resolve(track);
      if (generation != _generation) return;
      var url = relay.url;
      if (forceMpv || davAudioNeedsMpv(track.name)) {
        if (defaultTargetPlatform == TargetPlatform.iOS &&
            IosVideoBackend.isInstalled) {
          url = IosVideoBackend.compatibilityUrl(url);
        } else if (defaultTargetPlatform == TargetPlatform.android &&
            AndroidVideoBackend.isInstalled) {
          url = Uri(
            scheme: AndroidVideoBackend.mpvScheme,
            queryParameters: {'url': url.toString()},
          );
        }
      }
      final player = ResilientVideoController.networkUrl(
        url,
        httpHeaders: relay.headers,
        videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
        watchForStalls: false,
      );
      await player.initialize().timeout(const Duration(seconds: 30));
      if (generation != _generation) {
        unawaited(player.dispose());
        return;
      }
      final old = _player;
      _player = player;
      progress.value = player.value;
      player.addListener(() => _onPlayerValue(generation, player));
      if (old != null) unawaited(old.dispose());
      await player.play();
    } catch (error) {
      if (generation != _generation) return;
      // iOS automatic kernel: a format AVFoundation rejects gets
      // one retry on the MPV compatibility backend.
      if (!forceMpv &&
          defaultTargetPlatform == TargetPlatform.iOS &&
          IosVideoBackend.isInstalled &&
          PlayerKernelStore.current == PlayerKernel.automatic) {
        await _open(index, forceMpv: true);
        return;
      }
      _error = '这首播放失败：${track.name}（可换一首，或检查网络后重试）';
    } finally {
      if (generation == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  void _onPlayerValue(int generation, VideoPlayerController player) {
    if (generation != _generation || !identical(player, _player)) return;
    progress.value = player.value;
    final value = player.value;
    if (value.hasError && _error == null) {
      _error = '这首播放失败：${current?.name ?? ''}（可换一首，或检查网络后重试）';
      notifyListeners();
      return;
    }
    final finished =
        value.isInitialized &&
        value.duration > Duration.zero &&
        !value.isPlaying &&
        value.position >= value.duration - const Duration(milliseconds: 400);
    if (finished && !_endedHandled && !_loading) {
      _endedHandled = true;
      unawaited(next(auto: true));
    }
  }

  Future<void> toggle() async {
    final player = _player;
    if (player == null) {
      if (hasQueue) await _open(_index);
      return;
    }
    if (player.value.isPlaying) {
      await player.pause();
    } else {
      // Restart a finished track instead of staying at the end.
      final value = player.value;
      if (value.duration > Duration.zero &&
          value.position >=
              value.duration - const Duration(milliseconds: 400)) {
        await player.seekTo(Duration.zero);
      }
      await player.play();
    }
    progress.value = player.value;
    notifyListeners();
  }

  Future<void> next({bool auto = false}) async {
    if (!hasQueue) return;
    if (_index + 1 < _tracks.length) {
      await _open(_index + 1);
    } else if (_loop) {
      await _open(0);
    } else if (auto) {
      // Sequential playback finished: stay on the last track,
      // paused at the end; play button restarts it.
      notifyListeners();
    }
  }

  Future<void> previous() async {
    if (!hasQueue) return;
    // Restart the track when well into it, like music players.
    final position = progress.value?.position ?? Duration.zero;
    if (position > const Duration(seconds: 3) && _player != null) {
      await _player!.seekTo(Duration.zero);
      return;
    }
    if (_index > 0) {
      await _open(_index - 1);
    } else if (_loop) {
      await _open(_tracks.length - 1);
    }
  }

  Future<void> seek(Duration position) async {
    await _player?.seekTo(position);
    if (_player != null) progress.value = _player!.value;
  }

  Future<void> seekBy(Duration delta) async {
    final value = progress.value;
    if (value == null) return;
    var target = value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (value.duration > Duration.zero && target > value.duration) {
      target = value.duration;
    }
    await seek(target);
  }

  void setLoop(bool loop) {
    _loop = loop;
    notifyListeners();
  }

  /// Stop and hide the bar (close button, or before a video
  /// starts so music never overlaps the film).
  Future<void> stop() async {
    _generation++;
    _tracks = const [];
    _resolve = null;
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
    _resolve = null;
    _player = null;
    _index = 0;
    _loop = true;
    _loading = false;
    _error = null;
    progress.value = null;
  }
}

String _formatTime(Duration duration) {
  final total = duration.inSeconds;
  final minutes = total ~/ 60;
  final seconds = (total % 60).toString().padLeft(2, '0');
  if (minutes >= 60) {
    return '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')}:$seconds';
  }
  return '$minutes:$seconds';
}

/// Bottom audio bar shown on WebDAV list pages while a queue
/// exists. Mouse/touch buttons and a draggable progress slider;
/// on TV every button is remote-focusable and the slider stays
/// out of the directional path (seek with the ±10s buttons).
class DavAudioPlayerBar extends ConsumerWidget {
  const DavAudioPlayerBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = DavAudioPlayerController.instance;
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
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
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(LucideIcons.music, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          controller.error ?? track.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: controller.error == null
                                ? null
                                : theme.colorScheme.error,
                          ),
                        ),
                      ),
                      Text(
                        '${controller.index + 1} / ${controller.tracks.length}',
                        style: theme.textTheme.bodySmall,
                      ),
                      _barButton(
                        context,
                        icon: LucideIcons.list,
                        tooltip: '播放列表',
                        onPressed: () => _showPlaylist(context, controller),
                      ),
                      _barButton(
                        context,
                        icon: LucideIcons.x,
                        tooltip: '关闭播放器',
                        onPressed: () => unawaited(controller.stop()),
                      ),
                    ],
                  ),
                  ValueListenableBuilder<VideoPlayerValue?>(
                    valueListenable: controller.progress,
                    builder: (context, value, _) {
                      final duration = value?.duration ?? Duration.zero;
                      final position = value?.position ?? Duration.zero;
                      final max = duration.inMilliseconds.toDouble();
                      final current = position.inMilliseconds
                          .clamp(0, max <= 0 ? 0 : max)
                          .toDouble();
                      final slider = Slider(
                        value: current,
                        max: max <= 0 ? 1 : max,
                        onChanged: duration <= Duration.zero
                            ? null
                            : (v) => unawaited(
                                controller.seek(
                                  Duration(milliseconds: v.round()),
                                ),
                              ),
                      );
                      return Row(
                        children: [
                          Text(
                            _formatTime(position),
                            style: theme.textTheme.bodySmall,
                          ),
                          Expanded(
                            child: isTv ? ExcludeFocus(child: slider) : slider,
                          ),
                          Text(
                            _formatTime(duration),
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      );
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _barButton(
                        context,
                        icon: LucideIcons.repeat,
                        tooltip: controller.loop ? '循环播放（开）' : '循环播放（关）',
                        selected: controller.loop,
                        onPressed: () => controller.setLoop(!controller.loop),
                      ),
                      _barButton(
                        context,
                        icon: LucideIcons.skipBack,
                        tooltip: '上一首',
                        onPressed: () => unawaited(controller.previous()),
                      ),
                      _barButton(
                        context,
                        icon: LucideIcons.rotateCcw,
                        tooltip: '后退10秒',
                        onPressed: () => unawaited(
                          controller.seekBy(const Duration(seconds: -10)),
                        ),
                      ),
                      ValueListenableBuilder<VideoPlayerValue?>(
                        valueListenable: controller.progress,
                        builder: (context, value, _) => _barButton(
                          context,
                          icon: controller.loading
                              ? LucideIcons.loader
                              : (value?.isPlaying ?? false)
                              ? LucideIcons.pause
                              : LucideIcons.play,
                          tooltip: (value?.isPlaying ?? false) ? '暂停' : '播放',
                          big: true,
                          onPressed: () => unawaited(controller.toggle()),
                        ),
                      ),
                      _barButton(
                        context,
                        icon: LucideIcons.rotateCw,
                        tooltip: '快进10秒',
                        onPressed: () => unawaited(
                          controller.seekBy(const Duration(seconds: 10)),
                        ),
                      ),
                      _barButton(
                        context,
                        icon: LucideIcons.skipForward,
                        tooltip: '下一首',
                        onPressed: () => unawaited(controller.next()),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _barButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    bool selected = false,
    bool big = false,
  }) {
    final theme = Theme.of(context);
    return TvFocusBorder(
      borderRadius: 24,
      child: IconButton(
        icon: Icon(icon, size: big ? 34 : 24),
        tooltip: tooltip,
        color: selected ? theme.colorScheme.primary : null,
        style: selected
            ? IconButton.styleFrom(
                backgroundColor: theme.colorScheme.primaryContainer,
              )
            : null,
        onPressed: onPressed,
      ),
    );
  }

  void _showPlaylist(
    BuildContext context,
    DavAudioPlayerController controller,
  ) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  '播放列表（${controller.tracks.length} 首）',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: controller.tracks.length,
                  itemBuilder: (context, i) {
                    final track = controller.tracks[i];
                    final current = i == controller.index;
                    return ListTile(
                      leading: Icon(
                        current && controller.isPlaying
                            ? LucideIcons.pause
                            : LucideIcons.music,
                      ),
                      title: Text(
                        track.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: current
                              ? FontWeight.w700
                              : FontWeight.normal,
                        ),
                      ),
                      trailing: current
                          ? const Icon(LucideIcons.check, size: 18)
                          : null,
                      onTap: () {
                        Navigator.pop(sheetContext);
                        unawaited(controller.playAt(i));
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
