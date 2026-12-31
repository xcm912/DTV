import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import '../services/fm_radio_service.dart';
import '../services/resilient_video_controller.dart';
import 'audio_exclusion.dart';

/// FM live-radio playback (Jason 1.1.67, mobile only). One shared
/// controller like the WebDAV audio bar: leaving the FM page keeps
/// the radio playing, starting FM stops WebDAV music (and starting
/// WebDAV music stops FM — see media_servers), so two audios never
/// overlap. Live streams have no seek/loop; prev/next wrap around
/// the current station list.
class FmAudioPlayerController extends ChangeNotifier {
  FmAudioPlayerController._() {
    AudioExclusion.register('fm', stop);
  }
  static final FmAudioPlayerController instance = FmAudioPlayerController._();

  List<FmStation> _stations = const [];
  VideoPlayerController? _player;
  int _index = 0;
  int _generation = 0;
  bool _loading = false;
  String? _error;

  final ValueNotifier<bool> playing = ValueNotifier(false);

  bool get hasQueue => _stations.isNotEmpty;
  List<FmStation> get stations => _stations;
  int get index => _index;
  FmStation? get current => hasQueue ? _stations[_index] : null;
  bool get loading => _loading;
  String? get error => _error;
  bool get isPlaying => playing.value;

  bool isCurrent(FmStation station) =>
      hasQueue && _stations[_index].identity == station.identity;

  Future<void> playQueue(List<FmStation> stations, int index) async {
    if (stations.isEmpty) return;
    // Music and radio never overlap (WebDAV/Bili included).
    await AudioExclusion.stopOthers('fm');
    _stations = List.of(stations);
    await _open(index.clamp(0, stations.length - 1));
  }

  Future<void> playAt(int index) => _open(index);

  Future<void> _open(int index) async {
    if (index < 0 || index >= _stations.length) return;
    final generation = ++_generation;
    _index = index;
    _loading = true;
    _error = null;
    playing.value = false;
    notifyListeners();
    final station = _stations[index];
    try {
      final uri = Uri.parse(station.url);
      final player = ResilientVideoController.networkUrl(
        uri,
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
      player.addListener(() => _onValue(generation, player));
      if (old != null) unawaited(old.dispose());
      await player.play();
      if (generation == _generation) playing.value = player.value.isPlaying;
    } catch (_) {
      if (generation != _generation) return;
      _error = '这个电台播放失败：${station.name}（可换一台，或点重试）';
      playing.value = false;
    } finally {
      if (generation == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  void _onValue(int generation, VideoPlayerController player) {
    if (generation != _generation || !identical(player, _player)) return;
    playing.value = player.value.isPlaying;
    if (player.value.hasError && _error == null && !_loading) {
      _error = '这个电台播放失败：${current?.name ?? ''}（可换一台，或点重试）';
      notifyListeners();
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
      // Live radio: resume from the live edge, not the pause point.
      await player.play();
    }
    playing.value = player.value.isPlaying;
    notifyListeners();
  }

  Future<void> retry() async {
    if (hasQueue) await _open(_index);
  }

  Future<void> next() async {
    if (!hasQueue) return;
    await _open((_index + 1) % _stations.length);
  }

  Future<void> previous() async {
    if (!hasQueue) return;
    await _open((_index - 1 + _stations.length) % _stations.length);
  }

  Future<void> stop() async {
    _generation++;
    _stations = const [];
    _error = null;
    _loading = false;
    playing.value = false;
    final player = _player;
    _player = null;
    notifyListeners();
    await player?.dispose();
  }

  @visibleForTesting
  void resetForTest() {
    _generation++;
    _stations = const [];
    _player = null;
    _index = 0;
    _loading = false;
    _error = null;
    playing.value = false;
  }
}

/// Compact bottom bar for FM, shown by the shell on phone/tablet
/// while a station queue exists (so it survives leaving the FM
/// page). Logo + station name + prev/play/next/close; an error
/// turns the name line into a retry affordance.
class FmAudioPlayerBar extends StatelessWidget {
  const FmAudioPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = FmAudioPlayerController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final station = controller.current;
        if (station == null) return const SizedBox.shrink();
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.surfaceContainerHigh,
          elevation: 8,
          child: SafeArea(
            top: false,
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
              child: Row(
                children: [
                  _StationLogo(station: station, size: 40),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GestureDetector(
                      onTap: controller.error == null
                          ? null
                          : () => unawaited(controller.retry()),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            controller.error ?? station.name,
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
                                : 'FM 电台 · ${controller.index + 1}/${controller.stations.length}',
                            maxLines: 1,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.skipBack),
                    tooltip: '上一台',
                    onPressed: () => unawaited(controller.previous()),
                  ),
                  ValueListenableBuilder<bool>(
                    valueListenable: controller.playing,
                    builder: (context, isPlaying, _) => IconButton(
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
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.skipForward),
                    tooltip: '下一台',
                    onPressed: () => unawaited(controller.next()),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.x),
                    tooltip: '关闭电台',
                    onPressed: () => unawaited(controller.stop()),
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

class _StationLogo extends StatelessWidget {
  const _StationLogo({required this.station, required this.size});

  final FmStation station;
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
        LucideIcons.radio,
        size: size * 0.55,
        color: theme.colorScheme.onPrimaryContainer,
      ),
    );
    final logo = station.logo;
    if (logo == null || logo.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        logo,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

/// Shared station logo for the FM list (same fallback as the bar).
class FmStationLogo extends StatelessWidget {
  const FmStationLogo({super.key, required this.station, this.size = 48});

  final FmStation station;
  final double size;

  @override
  Widget build(BuildContext context) =>
      _StationLogo(station: station, size: size);
}
