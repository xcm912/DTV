import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:video_player/video_player.dart';

import '../services/android_video_backend.dart';
import '../services/bili_music_service.dart';
import '../services/crash_log.dart';
import '../services/ios_video_backend.dart';
import '../services/bili_audio_relay.dart';
import '../services/resilient_video_controller.dart';
import '../services/tv_volume_service.dart';
import 'audio_exclusion.dart';

/// Audible-start test: position advanced at least 400ms past
/// where playback was asked to start. initialize() alone does
/// not prove sound (Jason 1.1.79: icon playing, silent, stuck).
bool biliStartAdvanced(Duration position, Duration from) =>
    position >= from + const Duration(milliseconds: 400);

/// Post-start guard (Jason 1.1.87: 点击播放还是会暂停, 要自己
/// 暂停再播放): after a verified start the native player can
/// drop back to paused on its own (cache refill / audio focus
/// settling). While the user still wants playback, re-assert
/// play() instead of leaving it paused. A manual pause clears
/// the intent first, so the guard never fights the user.
bool biliShouldResume({
  required bool wantPlaying,
  required bool isPlaying,
  required bool isCompleted,
  required bool hasError,
  required bool loading,
}) => wantPlaying && !isPlaying && !isCompleted && !hasError && !loading;

/// Bili音乐 playback (Jason 1.1.73): one shared controller like
/// the FM/WebDAV bars — leaving the page keeps the music playing
/// in the shell bottom bar, starting Bili stops FM/WebDAV music
/// (and vice versa via [AudioExclusion]). Stream URLs are
/// resolved at play time only; they expire.
class BiliAudioPlayerController extends ChangeNotifier
    with WidgetsBindingObserver {
  BiliAudioPlayerController._() {
    AudioExclusion.register('bili', stop);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 息屏/切后台回来 (Jason 1.1.87): route may have fallen
    // to the earpiece and the player may sit paused. Repair
    // the route and resume if the user still wants playback.
    if (state != AppLifecycleState.resumed || !_wantPlaying) return;
    unawaited(TvVolumeService().ensureSpeakerRoute());
    final player = _player;
    if (player != null &&
        biliShouldResume(
          wantPlaying: _wantPlaying,
          isPlaying: player.value.isPlaying,
          isCompleted: player.value.isCompleted,
          hasError: player.value.hasError,
          loading: _loading,
        )) {
      unawaited(player.play().catchError((Object _) {}));
    }
  }

  static final BiliAudioPlayerController instance =
      BiliAudioPlayerController._();

  List<BiliTrack> _tracks = const [];
  VideoPlayerController? _player;
  int _index = 0;
  BiliVideoDetail? _detail;
  int _pageIndex = 0;
  int _generation = 0;
  bool _loading = false;
  bool _loop = true;
  bool _endedHandled = false;
  String? _error;
  Timer? _stallTimer;
  Timer? _ensureTimer;
  bool _wantPlaying = false;
  Duration _lastPosition = Duration.zero;
  int _frozenChecks = 0;
  bool _stallRecovered = false;

  final ValueNotifier<VideoPlayerValue?> progress = ValueNotifier(null);

  bool get hasQueue => _tracks.isNotEmpty;
  List<BiliTrack> get tracks => _tracks;
  int get index => _index;
  BiliTrack? get current => hasQueue ? _tracks[_index] : null;
  bool get loading => _loading;
  bool get loop => _loop;
  String? get error => _error;
  bool get isPlaying => progress.value?.isPlaying ?? false;
  BiliVideoDetail? get detail => _detail;
  int get pageIndex => _pageIndex;
  List<BiliPage> get pages => _detail?.pages ?? const [];
  BiliPage? get currentPage =>
      pages.isEmpty ? null : pages[_pageIndex.clamp(0, pages.length - 1)];

  bool isCurrent(BiliTrack track) =>
      hasQueue && _tracks[_index].identity == track.identity;

  Future<void> playQueue(List<BiliTrack> tracks, int index) async {
    if (tracks.isEmpty) return;
    await AudioExclusion.stopOthers('bili');
    _tracks = List.of(tracks);
    await _open(index.clamp(0, tracks.length - 1));
  }

  Future<void> playAt(int index) => _open(index);

  /// Switch part (选集) of the current multi-part video.
  Future<void> playPage(int pageIndex) => _open(_index, pageIndex: pageIndex);

  Future<void> _open(int index, {int pageIndex = 0, Duration? resumeAt}) async {
    if (index < 0 || index >= _tracks.length) return;
    final generation = ++_generation;
    _wantPlaying = true;
    unawaited(TvVolumeService().ensureSpeakerRoute());
    _index = index;
    _pageIndex = pageIndex;
    _loading = true;
    _error = null;
    _endedHandled = false;
    if (resumeAt == null) _stallRecovered = false;
    // Keep the old player (and its progress) alive until the new
    // one is initialized: opening pages / switching parts must
    // not stop the music first (Jason 1.1.77).
    notifyListeners();
    final track = _tracks[index];
    try {
      final resolved = await BiliMusicService.instance.resolveAudio(
        track,
        pageIndex: pageIndex,
      );
      if (generation != _generation) return;
      _detail = resolved.detail;
      _pageIndex = resolved.pageIndex;
      // Replace the queue entry with the resolved track (real
      // aid/bvid/total duration) so favorites/lyrics/hearts work
      // for chart tracks too.
      _tracks = List.of(_tracks)..[index] = resolved.detail.track;
      notifyListeners();
      Object? lastError;
      // Upstream bili-music alignment (1.1.79): media_kit/MPV
      // DIRECT to the CDN with UA/Referer/Cookie headers, mpv
      // defaults — exactly what upstream does on every
      // platform, and it plays smoothly on Jason's network.
      // DTV 1.1.78 instead routed every platform through the
      // loopback relay (Android on ExoPlayer, iPad/Win on MPV
      // with custom cache properties) and speed-probed lines;
      // result: 播几秒就停 on phone and iPad. The relay stays
      // only as the fallback attempt per line (it guarantees
      // Range+headers for ExoPlayer, whose first progressive
      // request has no Range and gets the CDN's 567 page).
      var attemptsLeft = 4;
      for (final upstream in resolved.urls.take(3)) {
        if (generation != _generation || attemptsLeft <= 0) return;
        final relay = await BiliAudioRelay.open(upstream, resolved.headers);
        final attempts = <({Uri url, Map<String, String>? headers})>[];
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          if (IosVideoBackend.isInstalled) {
            attempts.add((
              url: IosVideoBackend.compatibilityUrl(upstream),
              headers: resolved.headers,
            ));
            attempts.add((
              url: IosVideoBackend.compatibilityUrl(relay),
              headers: null,
            ));
          } else {
            attempts.add((url: relay, headers: null));
          }
        } else if (defaultTargetPlatform == TargetPlatform.android) {
          if (AndroidVideoBackend.isInstalled) {
            attempts.add((
              url: AndroidVideoBackend.mpvUrl(upstream),
              headers: resolved.headers,
            ));
          }
          attempts.add((url: relay, headers: null));
        } else {
          // Windows/desktop: media_kit MPV direct, relay fallback.
          attempts.add((url: upstream, headers: resolved.headers));
          attempts.add((url: relay, headers: null));
        }
        for (final attempt in attempts) {
          if (generation != _generation || attemptsLeft-- <= 0) return;
          ResilientVideoController? opened;
          try {
            final player = await _openPlayer(attempt, generation);
            if (player == null) return; // superseded
            opened = player;
            await player.play();
            if (resumeAt != null && resumeAt > Duration.zero) {
              await player.seekTo(resumeAt);
            }
            // initialize() completing is NOT sound: the media_kit
            // adapter opens paused and reports initialized on
            // duration+tracks while mpv may still be waiting on
            // the CDN's first bytes — icon showed playing, no
            // sound, stuck until pause/play (Jason 1.1.79 search
            // tap). Only adopt the player once its position
            // actually advances; _loading stays true meanwhile,
            // so the bar shows 连接中, never a false pause icon.
            // A silent start kicks pause→play once (what Jason
            // did by hand), then falls through to the relay /
            // next line instead of sitting silent.
            await _verifyStart(player, generation, resumeAt ?? Duration.zero);
            if (generation != _generation) {
              unawaited(player.dispose());
              return;
            }
            final old = _player;
            _player = player;
            progress.value = player.value;
            player.addListener(() => _onValue(generation, player));
            if (old != null) unawaited(old.dispose());
            CrashLog.record(
              'bili adopt gen=$generation index=$_index page=$_pageIndex '
              'host=${attempt.url.host}',
            );
            _startStallWatchdog(generation);
            _startEnsurePlaying(generation, player);
            _prefetchNext();
            return;
          } catch (error) {
            lastError = error;
            if (opened != null && !identical(opened, _player)) {
              unawaited(opened.dispose());
            }
          }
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

  /// Warm the next track's detail (pages/aid) while this one
  /// plays so auto-next only pays playurl. Stream URLs are NOT
  /// prefetched: they expire.
  void _prefetchNext() {
    if (_tracks.length < 2) return;
    final next = _tracks[(_index + 1) % _tracks.length];
    unawaited(
      BiliMusicService.instance
          .fetchDetail(next)
          .catchError((_) => BiliVideoDetail(track: next, pages: const [])),
    );
  }

  Future<ResilientVideoController?> _openPlayer(
    ({Uri url, Map<String, String>? headers}) attempt,
    int generation,
  ) async {
    final player = ResilientVideoController.networkUrl(
      attempt.url,
      httpHeaders: attempt.headers ?? const {},
      videoPlayerOptions: VideoPlayerOptions(allowBackgroundPlayback: true),
      watchForStalls: false,
    );
    try {
      await player.initialize().timeout(const Duration(seconds: 8));
      if (generation != _generation) {
        unawaited(player.dispose());
        return null;
      }
      return player;
    } catch (_) {
      unawaited(player.dispose());
      rethrow;
    }
  }

  /// Position must advance past [from] within the window or
  /// this attempt is a silent start and the caller falls
  /// through to the next attempt (relay / next line). One
  /// pause→play kick halfway: Jason's manual workaround,
  /// automated.
  Future<void> _verifyStart(
    ResilientVideoController player,
    int generation,
    Duration from,
  ) async {
    const window = Duration(seconds: 6);
    final watch = Stopwatch()..start();
    Duration? advancedAt;
    var advancedPosition = Duration.zero;
    while (watch.elapsed < window) {
      if (generation != _generation) return;
      final value = player.value;
      if (value.hasError) {
        throw BiliException(
          '这条线路起播失败（${describePlaybackError(value.errorDescription)}）',
        );
      }
      // Re-assert play() only — never pause first. The old
      // pause->play kick at 1.6s raced the cache refill and
      // could leave the player paused again right after the
      // position check passed (Jason 1.1.87).
      if (!value.isPlaying &&
          watch.elapsed >= const Duration(milliseconds: 800)) {
        unawaited(player.play().catchError((Object _) {}));
      }
      if (biliStartAdvanced(value.position, from) && value.isPlaying) {
        // Sustained advance: position must keep moving for
        // another 400ms while still playing, not just cross
        // the line once on buffered audio then pause.
        if (advancedAt == null) {
          advancedAt = watch.elapsed;
          advancedPosition = value.position;
        } else if (watch.elapsed - advancedAt >=
                const Duration(milliseconds: 400) &&
            value.position > advancedPosition) {
          return;
        }
      } else {
        advancedAt = null;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final value = player.value;
    if (biliStartAdvanced(value.position, from) && value.isPlaying) return;
    throw const BiliException('这条线路起播无声，已自动换线重试。');
  }

  /// For 15s after a verified start, if the native player
  /// drops to paused by itself while the user still wants
  /// playback, press play again for them (Jason 1.1.87:
  /// 点击播放还是会暂停, 需要自己暂停和再播放).
  void _startEnsurePlaying(int generation, VideoPlayerController player) {
    _ensureTimer?.cancel();
    var checks = 0;
    _ensureTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (generation != _generation ||
          !identical(player, _player) ||
          ++checks > 15) {
        timer.cancel();
        return;
      }
      final value = player.value;
      if (biliShouldResume(
        wantPlaying: _wantPlaying,
        isPlaying: value.isPlaying,
        isCompleted: value.isCompleted,
        hasError: value.hasError,
        loading: _loading,
      )) {
        unawaited(player.play().catchError((Object _) {}));
      }
    });
  }

  /// 出声就卡自恢复 (Jason 1.1.78): if the position freezes
  /// while supposedly playing, re-resolve a fresh stream and
  /// resume at the same spot once, instead of sitting silent
  /// until the user picks another song.
  void _startStallWatchdog(int generation) {
    _stallTimer?.cancel();
    _lastPosition = Duration.zero;
    _frozenChecks = 0;
    _stallTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (generation != _generation) {
        _stallTimer?.cancel();
        return;
      }
      final value = progress.value;
      if (value == null || _loading || _error != null) return;
      if (!value.isPlaying || value.isCompleted) {
        _frozenChecks = 0;
        _lastPosition = value.position;
        return;
      }
      if (value.position > _lastPosition) {
        _lastPosition = value.position;
        _frozenChecks = 0;
        return;
      }
      // Frozen while playing (buffering or not): 3 checks = 6s.
      if (++_frozenChecks >= 3 && !_stallRecovered) {
        _stallRecovered = true;
        CrashLog.record(
          'bili stall recover gen=$generation pos=${value.position.inSeconds}s',
        );
        _stallTimer?.cancel();
        unawaited(
          _open(_index, pageIndex: _pageIndex, resumeAt: value.position),
        );
      }
    });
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
        value.duration > const Duration(seconds: 10) &&
        value.position >= value.duration - const Duration(milliseconds: 400) &&
        !value.isPlaying &&
        !_loading) {
      _endedHandled = true;
      CrashLog.record(
        'bili auto-next gen=$generation index=$_index page=$_pageIndex',
      );
      if (_pageIndex + 1 < pages.length) {
        unawaited(_open(_index, pageIndex: _pageIndex + 1));
      } else if (_index + 1 < _tracks.length) {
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
      _wantPlaying = false;
      await player.pause();
    } else {
      _wantPlaying = true;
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
    if (hasQueue) await _open(_index, pageIndex: _pageIndex);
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
    _wantPlaying = false;
    _ensureTimer?.cancel();
    _stallTimer?.cancel();
    _generation++;
    _tracks = const [];
    _detail = null;
    _pageIndex = 0;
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
    _detail = null;
    _pageIndex = 0;
    _player = null;
    _index = 0;
    _loading = false;
    _error = null;
    progress.value = null;
  }
}

/// Favorite sheet (Jason 1.1.77): pick a folder to add the
/// track to, or create one. Signed in uses Bilibili folders;
/// signed out uses on-device local folders (labeled as such).
Future<void> showBiliFavoriteSheet(BuildContext context, BiliTrack track) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => _BiliFavoriteSheet(track: track),
  );
}

class _BiliFavoriteSheet extends StatefulWidget {
  const _BiliFavoriteSheet({required this.track});
  final BiliTrack track;
  @override
  State<_BiliFavoriteSheet> createState() => _BiliFavoriteSheetState();
}

class _BiliFavoriteSheetState extends State<_BiliFavoriteSheet> {
  final _service = BiliMusicService.instance;
  List<BiliFolder> _folders = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  bool get _remote => _service.isLoggedIn;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final folders = _remote
          ? await _service.fetchMyFolders()
          : await _service.localFolders();
      if (mounted) {
        setState(() {
          _folders = folders;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = error is BiliException ? error.message : '加载收藏夹失败，请重试。';
        });
      }
    }
  }

  Future<void> _add(BiliFolder folder) async {
    setState(() => _busy = true);
    try {
      if (_remote) {
        await _service.dealFavorite(
          track: widget.track,
          addFolderIds: [folder.id],
        );
      } else {
        await _service.addLocalFavorite(folder.id, widget.track);
      }
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已收藏到「${folder.title}」')));
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error is BiliException ? error.message : '收藏失败，请重试。';
        });
      }
    }
  }

  Future<void> _create() async {
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_remote ? '新建 B站收藏夹' : '新建本地收藏夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '收藏夹名称'),
          onSubmitted: (v) => Navigator.pop(context, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final folder = _remote
          ? await _service.createFolder(title)
          : await _service.createLocalFolder(title);
      if (!mounted) return;
      setState(() => _busy = false);
      await _add(folder);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error is BiliException ? error.message : '创建收藏夹失败，请重试。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '收藏「${widget.track.title}」',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              _remote ? '收藏到你的 B站收藏夹' : '未登录：收藏到本机本地收藏夹，登录后可收藏到 B站',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              )
            else ...[
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final folder in _folders)
                      ListTile(
                        leading: const Icon(LucideIcons.folderHeart),
                        title: Text(folder.title),
                        subtitle: Text('${folder.mediaCount} 首'),
                        enabled: !_busy,
                        onTap: () => unawaited(_add(folder)),
                      ),
                    ListTile(
                      leading: const Icon(LucideIcons.plus),
                      title: const Text('新建收藏夹'),
                      enabled: !_busy,
                      onTap: () => unawaited(_create()),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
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
                                    : [
                                        if ((controller.currentPage?.part ?? '')
                                            .isNotEmpty)
                                          controller.currentPage!.part,
                                        track.author,
                                        '${controller.index + 1}/${controller.tracks.length}',
                                      ].where((e) => e.isNotEmpty).join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.heart, size: 20),
                        tooltip: '收藏',
                        onPressed: () =>
                            unawaited(showBiliFavoriteSheet(context, track)),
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
                        child: _BiliSeekSlider(
                          position: position,
                          duration: duration,
                          onSeek: controller.seek,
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
  final _lyricScroll = ScrollController();
  int _activeLyric = -1;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_maybeLoadLyrics);
    _maybeLoadLyrics();
  }

  @override
  void dispose() {
    _controller.removeListener(_maybeLoadLyrics);
    _lyricScroll.dispose();
    super.dispose();
  }

  void _maybeLoadLyrics() {
    final track = _controller.current;
    if (track == null) return;
    final key = '${track.identity}#${_controller.pageIndex}';
    if (key == _lyricsFor) return;
    _lyricsFor = key;
    _activeLyric = -1;
    setState(() {
      _lyrics = const [];
      _lyricsLoading = true;
    });
    BiliMusicService.instance
        .fetchLyrics(
          track,
          pageIndex: _controller.pageIndex,
          partTitle: _controller.currentPage?.part,
        )
        .then((lines) {
          if (!mounted || _lyricsFor != key) return;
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
                [
                  if ((_controller.currentPage?.part ?? '').isNotEmpty)
                    _controller.currentPage!.part,
                  track.author,
                ].where((e) => e.isNotEmpty).join(' · '),
                style: theme.textTheme.bodyMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              IconButton(
                icon: const Icon(LucideIcons.heart),
                tooltip: '收藏',
                onPressed: () =>
                    unawaited(showBiliFavoriteSheet(context, track)),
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
          final pages = _pagesView(theme);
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
                        pages,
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
                pages,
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
        if (active != _activeLyric) {
          _activeLyric = active;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!_lyricScroll.hasClients) return;
            final target = (active * 34.0 - 90).clamp(
              0.0,
              _lyricScroll.position.maxScrollExtent,
            );
            unawaited(
              _lyricScroll.animateTo(
                target,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOut,
              ),
            );
          });
        }
        return ListView.builder(
          controller: _lyricScroll,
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

  /// 选集: parts of a multi-part video (Jason 1.1.77). Hidden
  /// for single-part songs.
  Widget _pagesView(ThemeData theme) {
    final pages = _controller.pages;
    if (pages.length < 2) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 6),
          child: Text(
            '选集 · 共 ${pages.length} P · 总时长 ${_controller.detail?.totalDurationSeconds == null ? '' : BiliTrack(aid: 0, bvid: '', title: '', author: '', durationSeconds: _controller.detail!.totalDurationSeconds).durationText}',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        SizedBox(
          height: 148,
          child: ListView.builder(
            itemCount: pages.length,
            itemBuilder: (context, i) {
              final page = pages[i];
              final current = i == _controller.pageIndex;
              return ListTile(
                dense: true,
                selected: current,
                leading: SizedBox(
                  width: 36,
                  child: Text(
                    'P${page.page}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: current ? theme.colorScheme.primary : null,
                    ),
                  ),
                ),
                title: Text(
                  page.part.isEmpty ? '第 ${page.page} P' : page.part,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: current ? FontWeight.w800 : FontWeight.w500,
                    color: current ? theme.colorScheme.primary : null,
                  ),
                ),
                trailing: Text(page.durationText),
                onTap: current
                    ? null
                    : () => unawaited(_controller.playPage(i)),
              );
            },
          ),
        ),
      ],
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
              _BiliSeekSlider(
                position: position,
                duration: duration,
                onSeek: _controller.seek,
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

/// Seek slider that seeks once on release. The old onChanged
/// seek fired a network seek per progress tick while dragging
/// (and fought the progress rebuild), which could wedge the
/// stream silent (Jason 1.1.78).
class _BiliSeekSlider extends StatefulWidget {
  const _BiliSeekSlider({
    required this.position,
    required this.duration,
    required this.onSeek,
  });
  final Duration position;
  final Duration duration;
  final Future<void> Function(Duration) onSeek;
  @override
  State<_BiliSeekSlider> createState() => _BiliSeekSliderState();
}

class _BiliSeekSliderState extends State<_BiliSeekSlider> {
  double? _drag;
  @override
  Widget build(BuildContext context) {
    final max = widget.duration.inMilliseconds.toDouble();
    if (max <= 0) return const SizedBox(height: 4);
    return Slider(
      value: (_drag ?? widget.position.inMilliseconds.toDouble()).clamp(0, max),
      max: max,
      onChanged: (v) => setState(() => _drag = v),
      onChangeEnd: (v) {
        setState(() => _drag = null);
        unawaited(widget.onSeek(Duration(milliseconds: v.round())));
      },
    );
  }
}
