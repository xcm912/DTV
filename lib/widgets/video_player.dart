import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../models/site.dart';
import '../services/ad_block_service.dart';
import '../services/ios_video_backend.dart';
import '../services/resilient_video_controller.dart';
import '../services/live_playback_service.dart';
import '../services/tvbox_service.dart' show TvBoxPlayback;
import '../providers/settings_provider.dart';
import 'video_controls.dart';
import 'windows_fullscreen.dart';
import 'ios_flv_player.dart';

class EchoVideoPlayer extends ConsumerStatefulWidget {
  final String url;
  final String title;
  final String? referer;
  final Map<String, String> httpHeaders;
  final bool isLive;
  final bool probeTvBoxMedia;
  final double? initialPosition;
  final SkipConfig? skipConfig;
  final Function(SkipConfig)? onSkipConfigChange;
  final VoidCallback? onNextEpisode;
  final bool hasNextEpisode;
  final Function(Duration position, Duration duration, {bool isFinal})?
  onProgress;
  final VoidCallback? onEnded;
  final VoidCallback? onRetry;
  final ValueChanged<Size>? onVideoSizeChanged;
  final bool Function()? onStartupFailure;
  final Future<TvBoxPlayback?> Function(Uri)? resolvePlaybackFallback;

  const EchoVideoPlayer({
    super.key,
    required this.url,
    required this.title,
    this.referer,
    this.httpHeaders = const {},
    this.isLive = false,
    this.probeTvBoxMedia = false,
    this.initialPosition,
    this.skipConfig,
    this.onSkipConfigChange,
    this.onNextEpisode,
    this.hasNextEpisode = false,
    this.onProgress,
    this.onEnded,
    this.onRetry,
    this.onVideoSizeChanged,
    this.onStartupFailure,
    this.resolvePlaybackFallback,
  });

  @override
  ConsumerState<EchoVideoPlayer> createState() => EchoVideoPlayerState();
}

class EchoVideoPlayerState extends ConsumerState<EchoVideoPlayer>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  VideoPlayerController? _videoController;
  VideoPlayerController? _openingController;
  ChewieController? _chewieController;
  ModalRoute<void>? _fullScreenRoute;
  bool _isInitializing = false;
  bool _isDisposed = false;
  int _requestId = 0;
  bool _retryDirectOnError = false;
  bool _retryIosCompatibilityOnError = false;
  bool _canSwitchStartupLine = false;
  bool _reopenedAfterError = false;
  bool _playingOrigin = false;
  bool _endNotified = false;
  Timer? _startupWatchdog;
  Duration _playbackStart = Duration.zero;
  String? _errorMessage;
  Size? _reportedVideoSize;
  TvBoxPlayback? _fallbackPlayback;
  ({Uri url, Map<String, String> headers})? _iosFlv;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _initializePlayer();
  }

  @override
  void didUpdateWidget(EchoVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.isLive != widget.isLive ||
        oldWidget.probeTvBoxMedia != widget.probeTvBoxMedia ||
        oldWidget.referer != widget.referer ||
        !mapEquals(oldWidget.httpHeaders, widget.httpHeaders)) {
      _fallbackPlayback = null;
      _reopenedAfterError = false;
      _initializePlayer();
    }
  }

  Future<void> _initializePlayer({
    bool direct = false,
    bool compatibility = false,
    bool sameRoute = false,
    Duration? resumeAt,
  }) async {
    if (_isDisposed) return;
    final requestId = ++_requestId;
    bool isCurrent() => !_isDisposed && requestId == _requestId;

    // Let Chewie finish closing its own route before disposing its controllers.
    final route = _fullScreenRoute;
    if (route != null) {
      _closeFullScreen(route);
      await route.completed;
      if (!isCurrent()) return;
    }

    _startupWatchdog?.cancel();
    _retryDirectOnError = false;
    _retryIosCompatibilityOnError = false;
    _canSwitchStartupLine = false;
    _endNotified = false;
    _playingOrigin = direct;
    _playbackStart =
        resumeAt ?? Duration(seconds: (widget.initialPosition ?? 0).toInt());
    _lastProgressSaveTime = null;
    final oldController = _videoController;
    oldController?.removeListener(_videoListener);
    if (oldController != null) unawaited(_releaseVideo(oldController));
    final openingController = _openingController;
    if (openingController != null) unawaited(_releaseVideo(openingController));
    _openingController = null;
    _videoController = null;
    _reportedVideoSize = null;
    _chewieController?.dispose();
    _chewieController = null;
    setState(() {
      _isInitializing = true;
      _errorMessage = null;
      _iosFlv = null;
    });

    final source = _fallbackPlayback;
    final sourceUrl = source?.url;
    try {
      var uri = sourceUrl ?? Uri.parse(widget.url);
      final isIOS = defaultTargetPlatform == TargetPlatform.iOS;
      final isWindows = defaultTargetPlatform == TargetPlatform.windows;
      final isAdBlockEnabled = ref.read(adBlockEnabledProvider);
      final suppliedHeaders = (source?.headers ?? widget.httpHeaders).map(
        (name, value) => MapEntry(name.toLowerCase(), value),
      );
      final referer = suppliedHeaders['referer'] ?? widget.referer;
      final headers = {
        if (!widget.probeTvBoxMedia) 'user-agent':
            'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36',
        if (referer?.isNotEmpty == true) 'referer': referer!,
        ...suppliedHeaders,
      };
      var liveFormat = LiveMediaFormat.unknown;
      if (isIOS && widget.isLive) {
        final route = await ref.read(livePlaybackServiceProvider).resolve(uri, headers);
        if (!isCurrent()) return;
        uri = route.uri;
        liveFormat = route.format;
        if (liveFormat == LiveMediaFormat.flv) {
          setState(() => _iosFlv = (url: uri, headers: headers));
          return;
        }
      } else if (!isIOS && widget.probeTvBoxMedia &&
          !isWindows &&
          !RegExp(r'\.(m3u8?|mp4|m4v|mov|mpd|mkv|webm|flv|ts|avi)$', caseSensitive: false).hasMatch(uri.path)) {
        final route = await ref.read(livePlaybackServiceProvider).resolve(uri, headers);
        if (!isCurrent()) return;
        liveFormat = route.format;
        if (liveFormat != LiveMediaFormat.unknown) uri = route.uri;
      }
      final path = uri.path.toLowerCase();
      final isM3u8 = path.endsWith('.m3u8') || liveFormat == LiveMediaFormat.hls;
      final requiresHeaders = suppliedHeaders.keys.any(
        (name) => name != 'referer',
      );
      final proxyUri =
          !direct &&
              !widget.isLive &&
              isAdBlockEnabled &&
              isM3u8 &&
              (!widget.probeTvBoxMedia || suppliedHeaders.isNotEmpty) &&
              !requiresHeaders
          ? Uri.parse(
              ref
                  .read(adBlockServiceProvider)
                  .getProxyUrl(uri.toString(), referer: referer),
            )
          : uri;
      final useHlsHint =
          isM3u8 ||
          widget.isLive && liveFormat != LiveMediaFormat.progressive &&
              !['.mp4', '.mov', '.mpd', '.mkv', '.webm'].any(path.endsWith);
      final volume = ref.read(playerVolumeProvider);
      final requestedStart = _playbackStart;
      var usingProxy = proxyUri != uri;
      final canUseCompatibility =
          isIOS && !widget.isLive && IosVideoBackend.isInstalled;
      var usingCompatibility = compatibility && canUseCompatibility;
      Future<VideoPlayerController> openOrigin() async {
        if (!usingCompatibility) {
          try {
            return await _openVideo(
              uri, headers, useHlsHint, volume, requestedStart, requestId,
              timeout: Duration(
                seconds: canUseCompatibility ? 9 : widget.onStartupFailure != null ? 12 : 20,
              ),
            );
          } catch (_) {
            if (!isCurrent() || !canUseCompatibility) rethrow;
            usingCompatibility = true;
          }
        }
        return _openVideo(
          IosVideoBackend.compatibilityUrl(uri),
          headers, useHlsHint, volume, requestedStart, requestId,
          timeout: const Duration(seconds: 15),
        );
      }

      VideoPlayerController controller;
      try {
        if (usingProxy) {
          try {
            controller = await _openVideo(
              proxyUri, headers, useHlsHint, volume, requestedStart, requestId,
              timeout: Duration(seconds: isIOS || widget.probeTvBoxMedia ? 3 : 5),
            );
          } catch (_) {
            if (!isCurrent()) return;
            if (sameRoute) rethrow;
            usingProxy = false;
            controller = await openOrigin();
          }
        } else {
          controller = await openOrigin();
        }
      } catch (_) {
        if (!isCurrent()) return;
        if (!usingProxy && widget.probeTvBoxMedia && (isIOS || isWindows) &&
            LivePlaybackService.format(uri) == LiveMediaFormat.unknown) {
          // An endpoint may serve HLS without a filename extension.
          final route = await ref.read(livePlaybackServiceProvider).resolve(uri, headers);
          if (!isCurrent()) return;
          if (route.format == LiveMediaFormat.unknown ||
              (route.uri == uri && route.format != LiveMediaFormat.hls)) {
            rethrow;
          }
          controller = await _openVideo(
            route.uri, headers, route.format == LiveMediaFormat.hls,
            volume, requestedStart, requestId,
            timeout: const Duration(seconds: 20),
          );
        } else {
          rethrow;
        }
      }
      if (!isCurrent()) {
        unawaited(_releaseVideo(controller));
        return;
      }

      _videoController = controller;
      _reportVideoSize(controller.value.size);
      _playingOrigin = direct || (proxyUri != uri && !usingProxy);
      _retryDirectOnError = usingProxy && !sameRoute;
      _retryIosCompatibilityOnError =
          canUseCompatibility && !usingProxy && !usingCompatibility;
      _canSwitchStartupLine = !sameRoute && widget.onStartupFailure != null;
      _playbackStart = controller.value.position;
      if (_retryDirectOnError || _retryIosCompatibilityOnError || _canSwitchStartupLine) {
        final wait = _retryDirectOnError ? 4 : _retryIosCompatibilityOnError ? 7 : 8;
        _startupWatchdog = Timer(Duration(seconds: wait), () {
          final value = controller.value;
          if (isCurrent() &&
              (value.isPlaying || value.isBuffering) &&
              value.position <= _playbackStart) {
            _retryStartup();
          }
        });
      }

      // 进度监听
      controller.addListener(_videoListener);

      _chewieController = ChewieController(
        videoPlayerController: controller,
        looping: false,
        allowFullScreen: true,
        deviceOrientationsOnEnterFullScreen:
            controller.value.size.height > controller.value.size.width
            ? const [DeviceOrientation.portraitUp]
            : null,
        routePageBuilder: _buildFullScreen,
        isLive: widget.isLive,
        customControls: ZenVideoControls(
          isAdBlockingEnabled: isAdBlockEnabled,
          adBlockingStatus: !isAdBlockEnabled
              ? null
              : usingProxy
              ? '正在使用 HLS 分片过滤'
              : isM3u8 && (direct || proxyUri != uri)
              ? '已回退到原始线路，广告可能保留'
              : '当前线路未启用分片过滤',
          onExitFullScreen: _popFullScreen,
          onRetry: _retryPlayback,
          onAdBlockingToggle: () {
            final currentEnabled = ref.read(adBlockEnabledProvider);
            ref
                .read(adBlockEnabledProvider.notifier)
                .setEnabled(!currentEnabled);
          },
          skipConfig: widget.skipConfig ?? SkipConfig(),
          onSkipConfigChange: widget.onSkipConfigChange,
          initialVolume: volume,
          onVolumeChanged: (vol) {
            ref.read(playerVolumeProvider.notifier).setVolume(vol);
          },
          hasNextEpisode: widget.hasNextEpisode,
          onNextEpisode: widget.onNextEpisode,
        ),
        materialProgressColors: ChewieProgressColors(
          playedColor: widget.isLive ? Colors.white : const Color(0xFF0A84FF),
          handleColor: widget.isLive ? Colors.white : const Color(0xFF0A84FF),
          bufferedColor: Colors.white.withValues(alpha: 0.3),
          backgroundColor: Colors.white.withValues(alpha: 0.1),
        ),
      );
    } catch (e) {
      debugPrint('EchoVideoPlayer error: $e');
      final fallback = widget.resolvePlaybackFallback;
      final failedUrl = sourceUrl ?? Uri.tryParse(widget.url);
      if (isCurrent() && !sameRoute && source == null && fallback != null && failedUrl != null) {
        TvBoxPlayback? alternate;
        try {
          alternate = await fallback(failedUrl).timeout(const Duration(seconds: 12));
        } catch (_) {
          // Report the original startup failure if no replacement is available.
        }
        if (isCurrent() && alternate != null && alternate.url != failedUrl) {
          _fallbackPlayback = alternate;
          await _initializePlayer(direct: true, resumeAt: resumeAt);
          return;
        }
      }
      if (isCurrent()) {
        if (!sameRoute && widget.onStartupFailure != null) {
          // The parent may be building the player when a URL is rejected.
          await Future<void>.value();
          if (!isCurrent() || widget.onStartupFailure?.call() == true) return;
        }
        setState(() => _errorMessage = describePlaybackError(e));
      }
    } finally {
      if (isCurrent()) {
        setState(() => _isInitializing = false);
      }
    }
  }

  Future<VideoPlayerController> _openVideo(
    Uri uri,
    Map<String, String> headers,
    bool useHlsHint,
    double volume,
    Duration startAt,
    int requestId, {
    required Duration timeout,
  }) async {
    final controller = ResilientVideoController.networkUrl(
      uri,
      httpHeaders: headers,
      formatHint: useHlsHint ? VideoFormat.hls : null,
      watchForStalls: !widget.isLive,
    );
    _openingController = controller;
    try {
      await (() async {
        await controller.initialize();
        if (_isDisposed || requestId != _requestId ||
            !identical(_openingController, controller)) {
          throw StateError('Playback request superseded');
        }
        try {
          await controller.setVolume(volume).timeout(const Duration(seconds: 2));
        } catch (_) {
          // The player can still start at its current volume.
        }
        if (_isDisposed ||
            requestId != _requestId ||
            !identical(_openingController, controller)) {
          throw StateError('Playback request superseded');
        }
        await controller.play();
        final duration = controller.value.duration;
        if (startAt > Duration.zero && startAt < duration) {
          try {
            await controller.seekTo(startAt).timeout(const Duration(seconds: 2));
          } catch (_) {
            // Continue from the current position if the resume seek fails.
          }
        }
        if (controller.value.hasError) {
          throw StateError(controller.value.errorDescription!);
        }
      })().timeout(timeout);
      return controller;
    } catch (_) {
      unawaited(_releaseVideo(controller));
      rethrow;
    } finally {
      if (identical(_openingController, controller)) _openingController = null;
    }
  }

  Future<void> _releaseVideo(VideoPlayerController controller) async {
    try {
      await controller.dispose();
    } catch (e) {
      debugPrint('EchoVideoPlayer dispose: $e');
    }
  }

  void _closeFullScreen(ModalRoute<void> route) {
    if (route.isActive) route.navigator?.removeRoute(route);
  }

  void _popFullScreen() {
    final route = _fullScreenRoute;
    if (route != null && route.isCurrent) route.navigator?.pop();
  }

  Widget _buildFullScreen(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    ChewieControllerProvider controls,
  ) {
    final route = ModalRoute.of<void>(context)!;
    if (!identical(_fullScreenRoute, route)) {
      _fullScreenRoute = route;
      unawaited(
        route.completed.then((_) {
          if (identical(_fullScreenRoute, route)) _fullScreenRoute = null;
        }),
      );
    }
    final player = Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Center(child: controls),
    );
    return defaultTargetPlatform == TargetPlatform.windows
        ? WindowsFullscreenVideo(
            onExit: _popFullScreen,
            child: player,
          )
        : player;
  }

  bool _retryStartup() {
    final compatibility = _retryIosCompatibilityOnError;
    final reopen = _retryDirectOnError || compatibility;
    if (!reopen && !_canSwitchStartupLine) return false;
    _retryDirectOnError = false;
    _retryIosCompatibilityOnError = false;
    _canSwitchStartupLine = false;
    _startupWatchdog?.cancel();
    final requestId = _requestId;
    scheduleMicrotask(() {
      if (!_isDisposed && requestId == _requestId) {
        if (reopen) {
          _initializePlayer(
            direct: true, compatibility: compatibility, resumeAt: _playbackStart,
          );
        } else if (widget.onStartupFailure?.call() != true &&
            _videoController?.value.hasError != true) {
          setState(() => _errorMessage = '线路未能开始播放，请重试或切换线路');
        }
      }
    });
    return true;
  }

  void _reportVideoSize(Size size) {
    if (size.isEmpty || !size.isFinite || _reportedVideoSize == size) return;
    _reportedVideoSize = size;
    final controller = _videoController;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(controller, _videoController) &&
          _reportedVideoSize == size) {
        widget.onVideoSizeChanged?.call(size);
      }
    });
  }

  void _retryPlayback() {
    final retry = widget.onRetry;
    if (retry != null) {
      retry();
      return;
    }
    _reopenedAfterError = false;
    unawaited(_initializePlayer(
      resumeAt: _videoController?.value.position ?? _playbackStart,
      direct: _playingOrigin,
    ));
  }

  void _videoListener() {
    if (_videoController == null || _isDisposed) return;

    final value = _videoController!.value;
    _reportVideoSize(value.size);

    if ((_retryDirectOnError || _retryIosCompatibilityOnError || _canSwitchStartupLine) &&
        value.position > _playbackStart) {
      _retryDirectOnError = false;
      _retryIosCompatibilityOnError = false;
      _canSwitchStartupLine = false;
      _startupWatchdog?.cancel();
    }
    if (value.hasError) {
      if (_retryStartup()) return;
      if (!widget.isLive && !_reopenedAfterError &&
          value.position > Duration.zero && value.position < value.duration) {
        _reopenedAfterError = true;
        final request = _requestId;
        scheduleMicrotask(() {
          if (!_isDisposed && _requestId == request) {
            unawaited(_initializePlayer(
              resumeAt: value.position,
              direct: _playingOrigin,
              sameRoute: true,
            ));
          }
        });
      }
      return;
    }

    // 进度回调
    // 进度回调 (每秒最多回调一次，且在播放时回调)
    if (widget.onProgress != null && value.isPlaying) {
      final currentPos = value.position;
      if (_lastProgressSaveTime == null ||
          (currentPos.inSeconds != _lastProgressSaveTime!.inSeconds)) {
        widget.onProgress!(currentPos, value.duration, isFinal: false);
        _lastProgressSaveTime = currentPos;
      }
    }

    // --- 新增：跳过片头片尾逻辑 ---
    if (value.isPlaying &&
        widget.skipConfig != null &&
        widget.skipConfig!.enable) {
      final position = value.position.inSeconds;
      final duration = value.duration.inSeconds;

      // 跳过片头
      if (widget.skipConfig!.introTime > 0 &&
          position < widget.skipConfig!.introTime) {
        _videoController!.seekTo(
          Duration(seconds: widget.skipConfig!.introTime),
        );
        debugPrint('🛡️ 已跳过片头: ${widget.skipConfig!.introTime}s');
      }

      // 跳过片尾
      if (widget.skipConfig!.outroTime > 0 &&
          duration > 0 &&
          position > (duration - widget.skipConfig!.outroTime)) {
        debugPrint('🛡️ 已触碰片尾: ${widget.skipConfig!.outroTime}s');
        if (widget.onEnded != null) {
          _notifyEnded();
        } else {
          _videoController!.pause();
        }
      }
    }

    // 结束回调
    if (value.isCompleted ||
        value.duration > Duration.zero && value.position >= value.duration && !value.isPlaying) {
      _notifyEnded();
    }
  }

  void _notifyEnded() {
    final callback = widget.onEnded;
    if (_endNotified || callback == null) return;
    _endNotified = true;
    callback();
  }

  Duration? _lastProgressSaveTime;

  @override
  void dispose() {
    _isDisposed = true;
    _startupWatchdog?.cancel();
    WidgetsBinding.instance.removeObserver(this);

    // 销毁前保存最后进度
    if (_videoController != null && widget.onProgress != null) {
      final value = _videoController!.value;
      if (value.isInitialized) {
        widget.onProgress!(value.position, value.duration, isFinal: true);
      }
    }

    final video = _videoController;
    final chewie = _chewieController;
    final opening = _openingController;
    final route = _fullScreenRoute;
    video?.removeListener(_videoListener);
    if (opening != null) unawaited(_releaseVideo(opening));
    scheduleMicrotask(() async {
      if (route != null) {
        _closeFullScreen(route);
        await route.completed;
      }
      chewie?.dispose();
      if (video != null) await _releaseVideo(video);
    });
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.isLive && defaultTargetPlatform == TargetPlatform.iOS) {
      // The controller owns pause/resume and remembers whether it was playing.
      return;
    }
    if (state == AppLifecycleState.paused) {
      _videoController?.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // 核心修正：监听去广告开关，变化时重新初始化播放器
    ref.listen(adBlockEnabledProvider, (previous, next) {
      if (!widget.isLive && previous != next) {
        _reopenedAfterError = false;
        _initializePlayer(resumeAt: _videoController?.value.position);
      }
    });

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.white54, size: 42),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _retryPlayback,
              child: const Text('重试', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
    }

    if (_iosFlv case final stream?) {
      return IosFlvPlayer(
        key: ValueKey(widget.url),
        url: stream.url,
        headers: stream.headers,
        refreshUrl: () async {
          final route = await ref.read(livePlaybackServiceProvider).resolve(
            Uri.parse(widget.url), stream.headers, refresh: true,
          );
          return route.uri;
        },
      );
    }
    if (_isInitializing || _chewieController == null) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return Chewie(key: ObjectKey(_chewieController), controller: _chewieController!);
  }
}
