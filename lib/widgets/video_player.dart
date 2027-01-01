import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import '../models/site.dart';
import '../services/ad_block_service.dart';
import '../services/android_video_backend.dart';
import '../services/episode_label.dart';
import '../services/hdr_format.dart';
import '../services/ios_video_backend.dart';
import '../services/playback_tuning.dart';
import '../services/player_kernel.dart';
import '../services/iduanju_device.dart';
import '../services/resilient_video_controller.dart';
import '../services/live_playback_service.dart';
import '../services/media_server_proxy.dart';
import '../services/playback_wakelock.dart';
import '../services/tvbox_service.dart' show TvBoxPlayback;
import '../providers/settings_provider.dart';
import '../providers/android_tv_provider.dart';
import 'horizontal_mouse_scroll.dart';
import 'remote_action.dart';
import 'tv_live_overlay.dart';
import 'video_controls.dart';
import 'iduanju_video.dart';
import 'windows_fullscreen.dart';
import 'ios_flv_player.dart';
import 'video_presentation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One selectable playback source shown at the top of the episode
/// sheet, so the source can be switched without leaving fullscreen
/// or the detail page.
class PlaybackSourceOption {
  const PlaybackSourceOption({required this.label, this.selected = false});

  final String label;
  final bool selected;
}

class EchoVideoPlayer extends ConsumerStatefulWidget {
  final String url;
  final String title;
  final String? referer;
  final Map<String, String> httpHeaders;
  final bool isLive;
  final bool isCms;
  final bool probeTvBoxMedia;
  final LiveMediaFormat Function()? mediaFormat;
  final double? initialPosition;
  final bool enhancedGestures;
  final IduanJuVideoSettings? enhancedSettings;
  final Future<List<Danmaku>> Function()? loadDanmaku;
  final List<IduanJuSubtitle> externalSubtitles;
  final double? initialPlaybackSpeed;
  final ValueChanged<double>? onPlaybackSpeedChanged;
  final SkipConfig? skipConfig;
  final Function(SkipConfig)? onSkipConfigChange;
  final VoidCallback? onNextEpisode;
  final bool hasNextEpisode;
  final List<String> episodeTitles;
  final String episodePickerLabel;
  final int episodeIndex;
  final ValueChanged<int>? onEpisodeSelected;

  /// Playback sources offered in the episode sheet header. Empty
  /// hides the source row (single-source playback).
  final List<PlaybackSourceOption> sourceOptions;
  final ValueChanged<int>? onSourceSelected;
  final bool startFullscreen;
  final int playbackRevision;
  final bool isResolving;
  final String? resolveError;
  final ValueChanged<bool>? onFullscreenChanged;

  /// TV detail page only: media play / menu key pressed while focus
  /// is inside the (non-fullscreen) player goes to the page so it can
  /// enter fullscreen, instead of toggling pause/settings. Null on
  /// every other page/platform keeps the original media-key behaviour.
  final VoidCallback? onTvMediaPlayKey;

  /// TV detail preview (batch B): see ZenVideoControls.tvPreview.
  final bool tvPreview;

  /// TV live page only: see ZenVideoControls.tvLiveConfig.
  final TvLiveConfig? Function()? tvLiveConfig;

  /// Per-surface kernel override (TV live defaults to MPV, manual
  /// choice wins). Null keeps the global kernel choice; VOD never
  /// sets this.
  final PlayerKernel? kernelOverride;

  final Function(Duration position, Duration duration, {bool isFinal})?
  onProgress;
  final VoidCallback? onEnded;
  final VoidCallback? onRetry;
  final ValueChanged<Size>? onVideoSizeChanged;
  final bool Function()? onStartupFailure;

  /// Notified when startup/playback failure is surfaced to the user.
  /// Purely observational (unlike [onStartupFailure] it changes no
  /// retry or timeout behaviour); the live page uses it to fall back
  /// to the next live source when the first channel cannot play.
  final VoidCallback? onPlaybackFailed;

  /// Live only: remote channel change (delta -1/+1), returns the new
  /// channel name for the hint or null when not applicable.
  final String? Function(int delta)? onChannelChange;
  final Future<TvBoxPlayback?> Function(Uri)? resolvePlaybackFallback;

  const EchoVideoPlayer({
    super.key,
    required this.url,
    required this.title,
    this.referer,
    this.httpHeaders = const {},
    this.isLive = false,
    this.isCms = false,
    this.probeTvBoxMedia = false,
    this.mediaFormat,
    this.initialPosition,
    this.enhancedGestures = false,
    this.enhancedSettings,
    this.loadDanmaku,
    this.externalSubtitles = const [],
    this.initialPlaybackSpeed,
    this.onPlaybackSpeedChanged,
    this.skipConfig,
    this.onSkipConfigChange,
    this.onNextEpisode,
    this.hasNextEpisode = false,
    this.episodeTitles = const [],
    this.episodePickerLabel = '选集',
    this.episodeIndex = 0,
    this.onEpisodeSelected,
    this.sourceOptions = const [],
    this.onSourceSelected,
    this.startFullscreen = false,
    this.playbackRevision = 0,
    this.isResolving = false,
    this.resolveError,
    this.onFullscreenChanged,
    this.onTvMediaPlayKey,
    this.tvPreview = false,
    this.tvLiveConfig,
    this.kernelOverride,
    this.onProgress,
    this.onEnded,
    this.onRetry,
    this.onVideoSizeChanged,
    this.onStartupFailure,
    this.onPlaybackFailed,
    this.onChannelChange,
    this.resolvePlaybackFallback,
  });

  @override
  ConsumerState<EchoVideoPlayer> createState() => EchoVideoPlayerState();
}

class EchoVideoPlayerState extends ConsumerState<EchoVideoPlayer>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  VideoPlayerController? _videoController;
  final _openingControllers = <VideoPlayerController, Completer<void>>{};
  ChewieController? _chewieController;
  ModalRoute<void>? _fullScreenRoute;
  bool _restoreFullscreen = false;
  bool _isInitializing = false;
  bool _isDisposed = false;
  bool _leavingPage = false;
  ModalRoute<void>? _closingFullScreenRoute;
  int _requestId = 0;
  bool _retryDirectOnError = false;
  bool _retryIosCompatibilityOnError = false;
  bool _canSwitchStartupLine = false;
  // Long-play auto-recovery budget (1.1.61): a signed drive
  // link expiring minutes into a film errors the player;
  // reopening at the same position on a fresh link is the
  // recovery. Once-per-widget was not enough for a two-hour
  // film (first expiry recovered, second = 播放失败), so
  // the budget refills after healthy playback and only
  // rapid-fire failures give up.
  int _errorReopenStreak = 0;
  DateTime? _lastErrorReopenAt;
  Duration _lastErrorReopenPosition = Duration.zero;
  bool _introSkipped = false;
  bool _retryScheduled = false;
  bool _startupAdvanced = false;
  bool _playingOrigin = false;
  bool _usingCompatibility = false;
  bool _endNotified = false;
  Timer? _startupWatchdog;
  Timer? _startupEarlyCheck;
  // Live reconnect (Jason: 虎牙流播几秒就断): a live stream that
  // errors or stalls after starting used to sit on the error
  // picture forever — the long-play reopen below excluded live.
  // Reopen with backoff on both kernels (same listener path);
  // a healthy minute refills the budget, exhaustion reports
  // failure so source fallback can move on.
  int _liveReconnectStreak = 0;
  DateTime? _liveHealthySince;
  Timer? _liveReconnectTimer;
  Timer? _liveStallTimer;
  Duration _liveStallPosition = Duration.zero;
  Duration _playbackStart = Duration.zero;
  String? _errorMessage;
  DateTime? _openStartedAt;
  Size? _reportedVideoSize;
  TvBoxPlayback? _fallbackPlayback;
  ({Uri url, Map<String, String> headers})? _iosFlv;
  final _danmaku = ValueNotifier<List<Danmaku>>([]);
  final _caption = ValueNotifier('');
  final _fullscreenRevision = ValueNotifier(0);
  Timer? _captionTimer, _pipTimer;
  bool _resumeAfterBackground = false;
  // Screen stays awake only while actually playing; reference
  // counted so another player's pause/dispose cannot darken this
  // one (iOS WebDAV mp4 dimming to sleep, 1.1.51).
  final _wakelock = PlaybackWakelockLease();
  IosPlaybackEngine _playbackEngine = IosPlaybackEngine.automatic;
  // Kernel picked in-player (切换播放器); null keeps
  // the widget override / global choice.
  PlayerKernel? _kernelOverride;
  PlayerKernel get _effectiveKernel =>
      _kernelOverride ?? widget.kernelOverride ?? PlayerKernelStore.current;
  // HDR/DV format detected from title + file name before
  // opening (the only evidence on the system kernel), and
  // the one-shot downgrade hint when DV ends up on MPV.
  HdrInfo _detectedHdr = const HdrInfo(HdrFormat.unknown);
  String? _hdrHint;
  Timer? _hdrHintTimer;
  final _displaySettings = PlaybackDisplaySettings();
  PlaybackDisplaySettings get _display =>
      widget.enhancedSettings ?? _displaySettings;

  bool get _isSeeking =>
      _videoController is ResilientVideoController &&
      (_videoController! as ResilientVideoController).isSeeking;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // iOS kernel choice from 设置 → 播放器设置; in-player switching still works.
    _playbackEngine = switch (PlayerKernelStore.current) {
      PlayerKernel.system => IosPlaybackEngine.system,
      PlayerKernel.mpv => IosPlaybackEngine.compatibility,
      PlayerKernel.automatic ||
      PlayerKernel.exoplayer => IosPlaybackEngine.automatic,
    };
    unawaited(
      SharedPreferences.getInstance().then((prefs) {
        if (mounted && !_isDisposed) _displaySettings.restore(prefs);
      }),
    );
    _restoreFullscreen = widget.startFullscreen;
    WidgetsBinding.instance.addObserver(this);
    if (!widget.isResolving && widget.resolveError == null) {
      _initializePlayer();
      unawaited(_loadDanmaku());
    }
  }

  Future<void> _loadDanmaku() async {
    final requestId = _requestId;
    try {
      final rows = await widget.loadDanmaku?.call();
      if (mounted &&
          requestId == _requestId &&
          rows != null &&
          _danmaku.value.isEmpty) {
        _danmaku.value = rows;
      }
    } catch (error) {
      debugPrint('DTV 弹幕加载失败：$error');
    }
  }

  @override
  void didUpdateWidget(EchoVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isResolving &&
        widget.resolveError == null &&
        (oldWidget.isResolving ||
            oldWidget.resolveError != null ||
            oldWidget.url != widget.url ||
            oldWidget.playbackRevision != widget.playbackRevision ||
            oldWidget.episodeIndex != widget.episodeIndex ||
            oldWidget.isLive != widget.isLive ||
            oldWidget.isCms != widget.isCms ||
            oldWidget.probeTvBoxMedia != widget.probeTvBoxMedia ||
            oldWidget.referer != widget.referer ||
            !mapEquals(oldWidget.httpHeaders, widget.httpHeaders))) {
      _fallbackPlayback = null;
      _errorReopenStreak = 0;
      _liveReconnectStreak = 0;
      _liveHealthySince = null;
      _liveReconnectTimer?.cancel();
      _liveStallTimer?.cancel();
      final previous = _videoController?.value;
      if (previous?.isInitialized == true && _startupAdvanced && !_isSeeking) {
        oldWidget.onProgress?.call(
          previous!.position,
          previous.duration,
          isFinal: true,
        );
      }
      scheduleMicrotask(() {
        if (!mounted || _isDisposed) return;
        _danmaku.value = [];
        _caption.value = '';
      });
      _initializePlayer();
      unawaited(_loadDanmaku());
    }
    if (!oldWidget.isResolving && widget.isResolving) {
      ++_requestId;
      _cancelOpening();
      _startupWatchdog?.cancel();
      _startupEarlyCheck?.cancel();
      _retryDirectOnError = false;
      _retryIosCompatibilityOnError = false;
      _canSwitchStartupLine = false;
      final previous = _videoController;
      scheduleMicrotask(() => previous?.pause());
    }
    _refreshFullscreen();
  }

  void _refreshFullscreen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isDisposed) _fullscreenRevision.value++;
    });
  }

  Future<void> _initializePlayer({
    bool direct = false,
    bool compatibility = false,
    VideoPlayerValue? restoreState,
    bool sameRoute = false,
    Duration? resumeAt,
  }) async {
    if (_isDisposed || _leavingPage) return;
    final requestId = ++_requestId;
    bool isCurrent() =>
        !_isDisposed && !_leavingPage && requestId == _requestId;

    _startupWatchdog?.cancel();
    _startupEarlyCheck?.cancel();
    _retryDirectOnError = false;
    _retryIosCompatibilityOnError = false;
    _canSwitchStartupLine = false;
    _retryScheduled = false;
    _startupAdvanced = false;
    _introSkipped = false;
    _endNotified = false;
    _playingOrigin = direct;
    _playbackStart =
        resumeAt ?? Duration(seconds: (widget.initialPosition ?? 0).toInt());
    _lastProgressSaveTime = null;
    final oldController = _videoController;
    oldController?.removeListener(_videoListener);
    scheduleMicrotask(() => oldController?.pause());
    _cancelOpening();
    _openStartedAt = DateTime.now();
    _videoController = null;
    _reportedVideoSize = null;
    setState(() {
      _isInitializing = true;
      _errorMessage = null;
      _iosFlv = null;
    });
    _refreshFullscreen();

    final source = _fallbackPlayback;
    final sourceUrl = source?.url;
    try {
      var uri = sourceUrl ?? Uri.parse(widget.url);
      // DV/HDR detection from the release name (title + file
      // name; the WebDAV relay URL keeps the original file
      // name segment). Drives the iOS kernel policy below
      // and the info panel's HDR row.
      _detectedHdr = detectHdrFromName(
        '${widget.title} ${Uri.decodeComponent(uri.path)}',
      );
      HdrPlaybackState.detected = _detectedHdr;
      final isIOS = defaultTargetPlatform == TargetPlatform.iOS;
      final isWindows = defaultTargetPlatform == TargetPlatform.windows;
      final isAdBlockEnabled = ref.read(adBlockEnabledProvider);
      final suppliedHeaders = (source?.headers ?? widget.httpHeaders).map(
        (name, value) => MapEntry(name.toLowerCase(), value),
      );
      final referer = suppliedHeaders['referer'] ?? widget.referer;
      var headers = {
        if (!widget.probeTvBoxMedia)
          'user-agent':
              'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36',
        if (referer?.isNotEmpty == true) 'referer': referer!,
        ...suppliedHeaders,
      };
      // Huya CDN segments are anti-leech checked: without a
      // huya.com referer the playlist opens, plays a few
      // seconds of already-signed segments, then 403s on
      // refresh (Jason: 虎牙直播流播放几秒就断). Only fills a
      // missing referer; a source-supplied one wins.
      if (widget.isLive &&
          (headers['referer']?.isEmpty ?? true) &&
          uri.host.toLowerCase().contains('huya')) {
        headers = {...headers, 'referer': 'https://www.huya.com/'};
      }
      var liveFormat = widget.mediaFormat?.call() ?? LiveMediaFormat.unknown;
      if (isIOS && widget.isLive) {
        if (liveFormat == LiveMediaFormat.unknown) {
          final route = await ref
              .read(livePlaybackServiceProvider)
              .resolve(uri, headers);
          if (!isCurrent()) return;
          headers = mediaHeadersFor(uri, route.uri, headers);
          uri = route.uri;
          liveFormat = route.format;
        }
        if (liveFormat == LiveMediaFormat.flv) {
          setState(() => _iosFlv = (url: uri, headers: headers));
          return;
        }
      } else if (liveFormat == LiveMediaFormat.unknown &&
          (widget.isCms && isAdBlockEnabled ||
              !isIOS &&
                  widget.probeTvBoxMedia &&
                  (!isWindows || isAdBlockEnabled)) &&
          !RegExp(
            r'\.(m3u8?|mp4|m4v|mov|mpd|mkv|webm|flv|ts|avi)$',
            caseSensitive: false,
          ).hasMatch(uri.path)) {
        final route = await ref
            .read(livePlaybackServiceProvider)
            .resolve(uri, headers);
        if (!isCurrent()) return;
        liveFormat = route.format;
        if (liveFormat != LiveMediaFormat.unknown) {
          headers = mediaHeadersFor(uri, route.uri, headers);
          uri = route.uri;
        }
      }
      final path = uri.path.toLowerCase();
      final isM3u8 =
          path.endsWith('.m3u8') || liveFormat == LiveMediaFormat.hls;
      final cmsHls = widget.isCms && isM3u8;
      // Live HLS goes through the proxy too; the filter restricts
      // itself to explicit ad markers/rules on sliding windows, and
      // a proxy failure falls back to the original live URL below.
      final requiresHlsProxy = !direct && isAdBlockEnabled && isM3u8;
      var proxyUri = uri;
      if (requiresHlsProxy) {
        final proxy = ref.read(adBlockServiceProvider);
        Uri getProxyUri() =>
            Uri.parse(proxy.getProxyUrl(uri.toString(), headers: headers));
        proxyUri = getProxyUri();
        if (proxyUri == uri) {
          await proxy.init();
          if (!isCurrent()) return;
          proxyUri = getProxyUri();
          if (cmsHls && proxyUri == uri) {
            throw const FormatException('采集源去广告代理未就绪');
          }
        }
      }
      final useHlsHint =
          isM3u8 ||
          widget.isLive &&
              liveFormat != LiveMediaFormat.progressive &&
              !['.mp4', '.mov', '.mpd', '.mkv', '.webm'].any(path.endsWith);
      // Android/iOS: player gain stays at full and the system
      // media volume is the single volume (hardware keys /
      // slider / gesture / mute move it), so no persisted
      // in-app volume is applied there. Windows keeps it.
      // No Theme/MediaQuery here: this runs during initState. The
      // dispatcher view gives the same viewport isTvMode would see.
      final view = WidgetsBinding.instance.platformDispatcher.implicitView;
      final isTv = resolveTvMode(
        nativeDetected: ref.read(androidTvProvider).value ?? false,
        platform: defaultTargetPlatform,
        viewport: view == null
            ? Size.zero
            : view.physicalSize / view.devicePixelRatio,
      );
      final double volume =
          (isTv ||
              defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)
          ? 1.0
          : (restoreState?.volume ?? ref.read(playerVolumeProvider));
      final requestedStart = _playbackStart;
      var usingProxy = proxyUri != uri;
      final canUseCompatibility =
          isIOS && !widget.isLive && IosVideoBackend.isInstalled;
      final allowAutomaticCompatibility =
          canUseCompatibility && _playbackEngine == IosPlaybackEngine.automatic;
      var usingCompatibility =
          canUseCompatibility &&
          (_playbackEngine == IosPlaybackEngine.compatibility ||
              (allowAutomaticCompatibility && compatibility));
      Uri backendUrl(Uri address) {
        if (usingCompatibility) {
          return IosVideoBackend.compatibilityUrl(address);
        }
        // Android per-surface kernel override (TV live): route
        // this stream only, global choice untouched.
        final override = _kernelOverride ?? widget.kernelOverride;
        if (defaultTargetPlatform == TargetPlatform.android &&
            override != null &&
            override != PlayerKernelStore.current) {
          return override == PlayerKernel.mpv
              ? AndroidVideoBackend.mpvUrl(address, live: widget.isLive)
              : AndroidVideoBackend.nativeUrl(address);
        }
        return address;
      }

      Future<VideoPlayerController> openWithFallback(
        Uri address,
        Map<String, String> requestHeaders, {
        required bool hlsHint,
        required Duration systemTimeout,
      }) async {
        if (!usingCompatibility) {
          try {
            return await _openVideo(
              backendUrl(address),
              requestHeaders,
              hlsHint,
              volume,
              requestedStart,
              requestId,
              timeout: systemTimeout,
              restoreState: restoreState,
            );
          } catch (_) {
            if (!isCurrent() || !allowAutomaticCompatibility) rethrow;
            usingCompatibility = true;
          }
        }
        return _openVideo(
          backendUrl(address),
          requestHeaders,
          hlsHint,
          volume,
          requestedStart,
          requestId,
          timeout: const Duration(seconds: 15),
          restoreState: restoreState,
        );
      }

      Future<VideoPlayerController> openOrigin() => openWithFallback(
        uri,
        headers,
        hlsHint: useHlsHint,
        systemTimeout: Duration(
          seconds: cmsHls
              ? 20
              // Dolby Vision on iOS: AVPlayer is the only
              // native DV path, MPV degrades it (P7/P8 to
              // HDR10, P5 wrong colours). Automatic mode
              // already tries the system kernel first; give
              // it the full window instead of the 9 s probe
              // so a slow-opening DV remux is not silently
              // downgraded to MPV. Manual kernel choice is
              // untouched (allowAutomaticCompatibility is
              // false then). Fallback to MPV still happens
              // on real failure — playback first.
              : allowAutomaticCompatibility && _detectedHdr.isDolbyVision
              ? 20
              : allowAutomaticCompatibility
              ? 9
              : widget.onStartupFailure != null
              ? 12
              : 20,
        ),
      );

      VideoPlayerController controller;
      try {
        if (usingProxy && cmsHls) {
          try {
            controller = await openWithFallback(
              proxyUri,
              const {},
              hlsHint: true,
              systemTimeout: const Duration(seconds: 20),
            );
          } catch (_) {
            // Playback first (Jason red line): a collection stream
            // whose ad-filter proxy route fails to open must fall
            // back to the origin playlist (headers preserved, ads
            // may return) instead of failing outright. CMS was the
            // only proxied path without this fallback.
            if (!isCurrent()) return;
            if (sameRoute) rethrow;
            usingProxy = false;
            usingCompatibility = false;
            controller = await openOrigin();
          }
        } else if (usingProxy) {
          try {
            controller = await _openVideo(
              backendUrl(proxyUri),
              const {},
              useHlsHint,
              volume,
              requestedStart,
              requestId,
              // The proxy has to fetch and rewrite the upstream playlist first.
              // The old 3 second probe timeout made Hiker/TVBox HLS fall back
              // to the original URL before filtering on slower sources.
              timeout: Duration(seconds: cmsHls ? 20 : 15),
              restoreState: restoreState,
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
        if (!usingProxy &&
            liveFormat == LiveMediaFormat.unknown &&
            widget.probeTvBoxMedia &&
            (isIOS || isWindows) &&
            LivePlaybackService.format(uri) == LiveMediaFormat.unknown) {
          // An endpoint may serve HLS without a filename extension.
          final route = await ref
              .read(livePlaybackServiceProvider)
              .resolve(uri, headers);
          if (!isCurrent()) return;
          if (route.format == LiveMediaFormat.unknown ||
              (route.uri == uri && route.format != LiveMediaFormat.hls)) {
            rethrow;
          }
          controller = await openWithFallback(
            route.uri,
            mediaHeadersFor(uri, route.uri, headers),
            hlsHint: route.format == LiveMediaFormat.hls,
            systemTimeout: const Duration(seconds: 20),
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
      _playingOrigin = !usingProxy && (direct || proxyUri != uri);
      _usingCompatibility = usingCompatibility;
      HdrPlaybackState.kernel = isIOS
          ? (usingCompatibility ? HdrKernel.mpv : HdrKernel.iosSystem)
          : isWindows
          ? HdrKernel.mpv
          : _effectiveKernel ==
                PlayerKernel.mpv
          ? HdrKernel.mpv
          : HdrKernel.exoplayer;
      _updateHdrHint(usingCompatibility: usingCompatibility);
      // CMS included: if the filtered route stalls or errors
      // after opening, retry the origin directly (see
      // _retryStartup for the iOS kernel-first ordering).
      _retryDirectOnError = usingProxy && !sameRoute;
      _retryIosCompatibilityOnError =
          allowAutomaticCompatibility &&
          !usingCompatibility &&
          (!usingProxy || cmsHls);
      _canSwitchStartupLine = !sameRoute && widget.onStartupFailure != null;
      // A resume command updates value.position optimistically. Require
      // movement past that target before declaring startup successful.
      // Async resume seek may not have landed yet: keep the
      // requested start so a fallback reopen resumes there
      // instead of at 0.
      _playbackStart = requestedStart > controller.value.position
          ? requestedStart
          : controller.value.position;
      final watchSourceStartup =
          (widget.probeTvBoxMedia || cmsHls) && !widget.isLive;
      if (_retryDirectOnError ||
          _retryIosCompatibilityOnError ||
          _canSwitchStartupLine ||
          watchSourceStartup) {
        final wait = cmsHls
            ? 12
            : _retryDirectOnError
            ? 4
            : _retryIosCompatibilityOnError
            // DV on the system kernel: a stall retry switches
            // to MPV and downgrades DV, so only do it after
            // the full window, not the 7 s probe.
            ? (_detectedHdr.isDolbyVision ? 20 : 7)
            : _canSwitchStartupLine
            ? 8
            : 20;
        final startupWait = requestedStart > Duration.zero && wait < 20
            ? 20
            : wait;
        // Activity-aware early check (CMS): at 6s, a line with
        // zero buffered and no position movement is dead —
        // fall back then instead of spinning the full 12s.
        // Buffered data growing means a slow-but-alive CDN:
        // keep the full window (cutting it would lose the
        // ad-filtered route on lines that would have played).
        if (cmsHls && startupWait > 6 && requestedStart == Duration.zero) {
          _startupEarlyCheck?.cancel();
          _startupEarlyCheck = Timer(const Duration(seconds: 6), () {
            final value = controller.value;
            final buffered = value.buffered.fold<Duration>(
              Duration.zero,
              (sum, range) => sum + (range.end - range.start),
            );
            if (isCurrent() &&
                !_startupAdvanced &&
                buffered == Duration.zero &&
                value.position <= _playbackStart) {
              _retryStartup();
            }
          });
        }
        _startupWatchdog = Timer(Duration(seconds: startupWait), () {
          final value = controller.value;
          if (isCurrent() &&
              !_startupAdvanced &&
              (value.isPlaying || value.isBuffering)) {
            if (!_retryStartup() && watchSourceStartup) {
              setState(() => _errorMessage = '线路未能开始播放，请重试或切换线路');
              _notifyPlaybackFailed();
              unawaited(controller.pause().catchError((Object _) {}));
            }
          }
        });
      }

      // 进度监听
      controller.addListener(_videoListener);

      final oldChewie = _chewieController;
      _chewieController = ChewieController(
        videoPlayerController: controller,
        looping: false,
        allowFullScreen: true,
        // Chewie would enable on fullscreen entry and disable on
        // exit; the lease above owns the lock for the whole play.
        allowedScreenSleep: true,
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
              ? '正在使用 HLS 播放代理'
              : isM3u8 && (direct || proxyUri != uri)
              ? '已回退到原始线路，广告可能保留'
              : '当前线路未启用分片过滤',
          onExitFullScreen: _popFullScreen,
          onRetry: _retryPlayback,
          playbackEngine: _playbackEngine,
          playbackEngineLabel: _playbackEngine == IosPlaybackEngine.automatic
              ? '自动 · ${usingCompatibility ? '高兼容' : '系统'}'
              : _playbackEngine.label,
          onPlaybackEngineChanged: canUseCompatibility
              ? _switchPlaybackEngine
              : null,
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
          onNextEpisode: widget.onNextEpisode == null
              ? null
              : () => widget.onNextEpisode?.call(),
          onChooseEpisode:
              widget.onEpisodeSelected != null &&
                  (widget.episodeTitles.length > 1 ||
                      widget.sourceOptions.length > 1)
              ? () => _chooseEpisode()
              : null,
          enhancedGestures: widget.enhancedGestures,
          enhancedSettings: widget.enhancedSettings,
          displaySettings: _display,
          onPictureInPicture: () => _startPictureInPicture(controller),
          onTrackSelected: (kind, id) => _selectTrack(controller, kind, id),
          onDanmakuLoaded: (comments) => _danmaku.value = comments,
          externalSubtitles: widget.externalSubtitles,
          onPlaybackSpeedChanged: widget.onPlaybackSpeedChanged,
          isLive: widget.isLive,
          onChannelChange: widget.onChannelChange,
          onTvMediaPlayKey: widget.onTvMediaPlayKey,
          tvPreview: widget.tvPreview,
          tvLiveConfig: widget.tvLiveConfig,
          kernelLabels:
              playerKernelsFor(defaultTargetPlatform).length > 1 &&
                  (defaultTargetPlatform != TargetPlatform.iOS ||
                      canUseCompatibility)
              ? [
                  for (final k in playerKernelsFor(defaultTargetPlatform))
                    k.label,
                ]
              : const [],
          kernelIndex: playerKernelsFor(
            defaultTargetPlatform,
          ).indexOf(_effectiveKernel).clamp(
            0,
            playerKernelsFor(defaultTargetPlatform).length - 1,
          ),
          onKernelSelected: (index) {
            final kernels = playerKernelsFor(defaultTargetPlatform);
            if (index >= 0 && index < kernels.length) {
              unawaited(_switchKernel(kernels[index]));
            }
          },
        ),
        materialProgressColors: ChewieProgressColors(
          playedColor: widget.isLive ? Colors.white : const Color(0xFF0A84FF),
          handleColor: widget.isLive ? Colors.white : const Color(0xFF0A84FF),
          bufferedColor: Colors.white.withValues(alpha: 0.3),
          backgroundColor: Colors.white.withValues(alpha: 0.1),
        ),
      );
      // Keep the Chewie host and fullscreen route mounted while replacing media.
      // Its state transfers fullscreen to the new controller on the next build.
      if (oldChewie != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          oldChewie.dispose();
          unawaited(_releaseVideo(oldChewie.videoPlayerController));
        });
      }
      if (_restoreFullscreen) {
        final chewie = _chewieController!;
        _restoreFullscreen = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (isCurrent() &&
              _chewieController == chewie &&
              ModalRoute.of(context)?.isCurrent == true) {
            chewie.enterFullScreen();
          }
        });
      }
    } catch (e) {
      debugPrint('EchoVideoPlayer error: $e');
      final fallback = widget.resolvePlaybackFallback;
      final failedUrl = sourceUrl ?? Uri.tryParse(widget.url);
      if (isCurrent() &&
          !sameRoute &&
          source == null &&
          fallback != null &&
          failedUrl != null) {
        TvBoxPlayback? alternate;
        try {
          alternate = await fallback(
            failedUrl,
          ).timeout(const Duration(seconds: 12));
        } catch (_) {
          // Report the original startup failure if no replacement is available.
        }
        if (isCurrent() && alternate != null && alternate.url != failedUrl) {
          _fallbackPlayback = alternate;
          await _initializePlayer(
            direct: true,
            resumeAt: resumeAt,
            restoreState: restoreState,
          );
          return;
        }
      }
      if (isCurrent()) {
        if (!sameRoute && widget.onStartupFailure != null) {
          // The parent may be building the player when a URL is rejected.
          await Future<void>.value();
          if (!isCurrent() || widget.onStartupFailure?.call() == true) return;
        }
        setState(
          () => _errorMessage = e is FormatException
              ? e.message
              : describePlaybackError(e),
        );
        _notifyPlaybackFailed();
      }
    } finally {
      if (isCurrent()) {
        setState(() => _isInitializing = false);
        _refreshFullscreen();
      }
    }
  }

  /// Open deadline for [uri]. Ordinary sources keep the plain
  /// fixed timeout — collection playback and its ad-filter
  /// proxy included, byte for byte. A WebDAV relay URL is
  /// different: opening a 27 GB 4K file makes the player probe
  /// head/moov/resume windows for a long while, and Jason's
  /// diagnostic showed every relay segment answering 206 with
  /// data flowing the whole time, yet the fixed initialize
  /// deadline declared 视频连接超时. For relay URLs the deadline
  /// therefore only bites when data has actually stopped: it
  /// extends while relay bytes keep landing, up to a hard cap
  /// so a truly stuck open still fails with a diagnosis.
  Future<void> _openWithDeadline(
    Future<void> opening,
    Uri uri,
    Duration timeout,
  ) async {
    if (!MediaServerProxy.isRelayUrl(uri)) {
      await opening.timeout(timeout);
      return;
    }
    // Relay opens get a floor window: the iOS system kernel
    // attempt is only 9 s (so automatic fallback can engage),
    // shorter than a throttled drive's first-byte time on a
    // 4K file even when everything is working. Collection and
    // ad-filter routes never reach this branch.
    final window = timeout < const Duration(seconds: 20)
        ? const Duration(seconds: 20)
        : timeout;
    var done = false;
    Object? error;
    unawaited(
      opening.then(
        (_) => done = true,
        onError: (Object e) {
          done = true;
          error = e;
        },
      ),
    );
    final started = DateTime.now();
    var deadline = started.add(window);
    const hardCap = Duration(seconds: 90);
    while (!done) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (done) break;
      final now = DateTime.now();
      if (now.isBefore(deadline)) continue;
      final flowing = MediaServerProxy.relayFlowing(const Duration(seconds: 4));
      if (flowing && now.difference(started) < hardCap) {
        deadline = now.add(window);
        continue;
      }
      throw TimeoutException('视频连接超时', window);
    }
    if (error != null) throw error!;
  }

  Future<VideoPlayerController> _openVideo(
    Uri uri,
    Map<String, String> headers,
    bool useHlsHint,
    double volume,
    Duration startAt,
    int requestId, {
    required Duration timeout,
    VideoPlayerValue? restoreState,
  }) async {
    final controller = ResilientVideoController.networkUrl(
      uri,
      httpHeaders: headers,
      formatHint: useHlsHint
          ? VideoFormat.hls
          : uri.path.toLowerCase().endsWith('.mpd')
          ? VideoFormat.dash
          : null,
      videoPlayerOptions: widget.enhancedSettings == null
          ? null
          : VideoPlayerOptions(allowBackgroundPlayback: true),
      watchForStalls: !widget.isLive,
    );
    final cancelled = Completer<void>();
    _openingControllers[controller] = cancelled;
    try {
      await _openWithDeadline(
        Future.any<void>([
          controller.initialize(),
          cancelled.future.then(
            (_) => throw StateError('Playback request superseded'),
          ),
        ]),
        uri,
        timeout,
      );
      _checkOpening(controller, requestId);
      await _openWithDeadline(
        Future.any<void>([
          _startVideo(
            controller,
            volume,
            startAt,
            requestId,
            restoreState: restoreState,
          ),
          cancelled.future.then(
            (_) => throw StateError('Playback request superseded'),
          ),
        ]),
        uri,
        const Duration(seconds: 12),
      );
      return controller;
    } catch (_) {
      if (_openingControllers.remove(controller) != null) {
        unawaited(_releaseVideo(controller));
      }
      rethrow;
    } finally {
      _openingControllers.remove(controller);
    }
  }

  void _checkOpening(VideoPlayerController controller, int requestId) {
    if (_isDisposed ||
        requestId != _requestId ||
        !_openingControllers.containsKey(controller)) {
      throw StateError('Playback request superseded');
    }
  }

  Future<void> _startVideo(
    VideoPlayerController controller,
    double volume,
    Duration startAt,
    int requestId, {
    VideoPlayerValue? restoreState,
  }) async {
    _checkOpening(controller, requestId);
    final id = IduanJuDevice.playerId(controller);
    final mediaPlayer = IduanJuDevice.mediaPlayer(id);
    // Retune runs in the background: creation already applied
    // the tuning set, this only refines cache by resolution,
    // and serial tune(≤3s)+volume(≤2s) sat in front of play()
    // on every collection open (Jason: 转圈很久).
    if (mediaPlayer != null) {
      unawaited(
        tuneMpvPlayback(
          mediaPlayer,
          isLive: widget.isLive,
        ).timeout(const Duration(seconds: 3), onTimeout: () {}),
      );
    } else if (defaultTargetPlatform == TargetPlatform.iOS &&
        IosVideoBackend.isInstalled &&
        id >= 0 &&
        !widget.isLive) {
      unawaited(tuneIosSystemPlayback(id));
    }
    try {
      await controller.setVolume(volume).timeout(const Duration(seconds: 2));
    } catch (_) {
      // The player can still start at its current volume.
    }
    _checkOpening(controller, requestId);
    if (restoreState == null) {
      await controller.play();
    }
    _checkOpening(controller, requestId);
    if (restoreState?.playbackSpeed ?? widget.initialPlaybackSpeed
        case final double speed when speed > 0 && speed != 1) {
      try {
        await controller.setPlaybackSpeed(speed);
      } catch (_) {
        // Some backends cannot change the rate for this stream.
      }
      _checkOpening(controller, requestId);
    }
    if (startAt > Duration.zero && startAt < controller.value.duration) {
      // Resume seek must not hold the spinner: playback is
      // already running, seek lands when it lands.
      unawaited(
        controller
            .seekTo(startAt)
            .timeout(const Duration(seconds: 8))
            .catchError((Object _) {}),
      );
    }
    _checkOpening(controller, requestId);
    if (restoreState?.isPlaying == true) {
      await controller.play();
    }
    if (controller.value.hasError) {
      throw StateError(controller.value.errorDescription!);
    }
  }

  /// 切换播放器: reopen the same file on the picked
  /// kernel at the current position (same keep-old-decoder
  /// safety as the iOS engine switch).
  Future<void> _switchKernel(PlayerKernel kernel) async {
    final controller = _videoController;
    if (_isDisposed ||
        _isInitializing ||
        controller == null ||
        _effectiveKernel == kernel) {
      return;
    }
    final state = controller.value;
    final previous = _kernelOverride;
    final previousEngine = _playbackEngine;
    _kernelOverride = kernel;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _playbackEngine = switch (kernel) {
        PlayerKernel.mpv => IosPlaybackEngine.compatibility,
        PlayerKernel.system => IosPlaybackEngine.system,
        _ => IosPlaybackEngine.automatic,
      };
    }
    // Same persistence as the TV live kernel menu: the pick
    // becomes the manual choice for later playback too.
    unawaited(PlayerKernelStore.save(kernel));
    final requestId = _requestId + 1;
    await _initializePlayer(
      direct: _playingOrigin,
      sameRoute: true,
      resumeAt: state.position,
      restoreState: state,
    );
    if (!_isDisposed &&
        _requestId == requestId &&
        _videoController == null &&
        _chewieController?.videoPlayerController == controller) {
      _videoController = controller;
      _kernelOverride = previous;
      _playbackEngine = previousEngine;
      controller.addListener(_videoListener);
      setState(() => _errorMessage = null);
      if (state.isPlaying) {
        try {
          await controller.play();
        } catch (_) {}
      }
      if (mounted && _requestId == requestId) {
        ScaffoldMessenger.maybeOf(
          _fullScreenRoute?.subtreeContext ?? context,
        )?.showSnackBar(const SnackBar(content: Text('切换失败，已返回原播放器')));
      }
    }
  }

  Future<void> _switchPlaybackEngine(IosPlaybackEngine engine) async {
    final controller = _videoController;
    if (_isDisposed ||
        _isInitializing ||
        controller == null ||
        _playbackEngine == engine) {
      return;
    }
    final state = controller.value;
    final previousEngine = _playbackEngine;
    _playbackEngine = engine;
    _captionTimer?.cancel();
    _caption.value = '';
    final requestId = _requestId + 1;
    await _initializePlayer(
      direct: _playingOrigin,
      sameRoute: true,
      resumeAt: state.position,
      restoreState: state,
    );
    if (!_isDisposed &&
        _requestId == requestId &&
        _videoController == null &&
        _chewieController?.videoPlayerController == controller) {
      // Keep the still usable decoder until the replacement has opened. A
      // manual choice that cannot play this codec must not strand the user.
      _videoController = controller;
      _playbackEngine = previousEngine;
      controller.addListener(_videoListener);
      setState(() => _errorMessage = null);
      if (state.isPlaying) {
        try {
          await controller.play();
        } catch (_) {
          // The ordinary playback error listener handles an unavailable source.
        }
      }
      if (mounted && _requestId == requestId) {
        ScaffoldMessenger.maybeOf(
          _fullScreenRoute?.subtreeContext ?? context,
        )?.showSnackBar(const SnackBar(content: Text('切换失败，已返回原播放器')));
      }
    }
  }

  void _cancelOpening() {
    final opening = _openingControllers.entries.toList();
    _openingControllers.clear();
    for (final entry in opening) {
      entry.value.complete();
      unawaited(_releaseVideo(entry.key));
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
    if (route == null || !route.isCurrent || route == _closingFullScreenRoute) {
      return;
    }
    _closingFullScreenRoute = route;
    route.navigator?.pop();
  }

  bool get isFullscreen => _chewieController?.isFullScreen == true;

  /// Enter fullscreen from outside the player (TV detail page's big
  /// play button / media key), so fullscreen no longer requires
  /// remote focus to be inside the player. Returns false while the
  /// player is still initializing (no Chewie controller yet).
  /// Whether the fullscreen route itself is on screen (the Chewie
  /// flag alone can be set before its host widget mounted, in
  /// which case no route was ever pushed).
  bool get isFullscreenRouteActive => _fullScreenRoute != null;

  bool enterFullscreen() {
    final chewie = _chewieController;
    if (_isDisposed || _leavingPage || chewie == null) return false;
    if (chewie.isFullScreen) {
      if (_fullScreenRoute != null) return true;
      // Flag set while the Chewie host was not mounted yet: the
      // listener that pushes the route never fired. Reset so the
      // enter below notifies again now that it may be mounted.
      chewie.exitFullScreen();
    }
    final video = _videoController;
    if (video != null && video.value.isInitialized && !video.value.isPlaying) {
      unawaited(video.play().catchError((Object _) {}));
    }
    chewie.enterFullScreen();
    return true;
  }

  /// Whether startup/playback has failed, so an outside play button
  /// can retry with a fresh address instead of entering fullscreen
  /// on a dead player.
  void _notifyPlaybackFailed() {
    final callback = widget.onPlaybackFailed;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isDisposed) callback();
    });
  }

  bool get hasPlaybackError =>
      _errorMessage != null || _videoController?.value.hasError == true;

  /// Current playback position, for resuming after a source switch
  /// from the episode sheet.
  Duration get position =>
      (_videoController ?? _chewieController?.videoPlayerController)
          ?.value
          .position ??
      Duration.zero;

  void pauseForNavigation() {
    if (_leavingPage || _isDisposed) return;
    _leavingPage = true;
    _wakelock.release();
    _requestId++;
    _startupWatchdog?.cancel();
    _startupEarlyCheck?.cancel();
    _cancelOpening();
    final video = _videoController ?? _chewieController?.videoPlayerController;
    video?.removeListener(_videoListener);
    if (video?.value.isPlaying == true) {
      unawaited(video!.pause().catchError((Object _) {}));
    }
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
      widget.onFullscreenChanged?.call(true);
      unawaited(
        route.completed.then((_) {
          if (identical(_closingFullScreenRoute, route)) {
            _closingFullScreenRoute = null;
          }
          if (identical(_fullScreenRoute, route)) {
            _fullScreenRoute = null;
            // Fullscreen exit must not leave the screen able to sleep
            // while playback continues inline.
            _wakelock.refresh();
            if (mounted) widget.onFullscreenChanged?.call(false);
          }
        }),
      );
    }
    final body = ValueListenableBuilder<int>(
      valueListenable: _fullscreenRevision,
      builder: (context, _, __) {
        if (_isDisposed) return const SizedBox.shrink();
        final placeholder = _playbackPlaceholder();
        final chewie = _chewieController;
        if (chewie == null) return placeholder ?? const SizedBox.shrink();
        // Keep the controls mounted under the loading/error
        // placeholder: replacing them unmounted the remote focus
        // node, so a channel that was still opening (or dead)
        // could not be zapped away from in fullscreen.
        return Stack(
          fit: StackFit.expand,
          children: [
            ChewieControllerProvider(
              controller: chewie,
              child: _enhancedBody(chewie, fullscreen: true),
            ),
            if (placeholder != null) placeholder,
          ],
        );
      },
    );
    final player = Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Center(child: body),
    );
    return defaultTargetPlatform == TargetPlatform.windows
        ? WindowsFullscreenVideo(onExit: _popFullScreen, child: player)
        : player;
  }

  Future<void> _chooseEpisode() async {
    if (!mounted || widget.episodeTitles.isEmpty) return;
    final player = _videoController;
    final host = _fullScreenRoute?.subtreeContext ?? context;
    final titles = widget.episodeTitles;
    final current = widget.episodeIndex;
    final sources = widget.sourceOptions;
    // (episode, source): exactly one is set by the sheet.
    final selected = await showModalBottomSheet<(int?, int?)>(
      context: host,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => TvFocusTraversalGroup(
        child: FractionallySizedBox(
          heightFactor: .72,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(
                  widget.episodePickerLabel,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              if (sources.length > 1 && widget.onSourceSelected != null) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 6),
                  child: Text(
                    '播放源',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: HorizontalMouseScroll(
                    builder: (context, controller) => ListView.separated(
                      controller: controller,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: sources.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final option = sources[index];
                        final theme = Theme.of(context);
                        return RemoteAction(
                          onActivate: () =>
                              Navigator.pop(context, (null, index)),
                          child: GestureDetector(
                            onTap: () => Navigator.pop(context, (null, index)),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Container(
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: option.selected
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.onSurface.withValues(
                                          alpha: 0.06,
                                        ),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (option.selected) ...[
                                      Icon(
                                        Icons.check_circle,
                                        size: 14,
                                        color:
                                            theme.brightness == Brightness.dark
                                            ? Colors.black
                                            : Colors.white,
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Text(
                                      option.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: option.selected
                                            ? (theme.brightness ==
                                                      Brightness.dark
                                                  ? Colors.black
                                                  : Colors.white)
                                            : theme.colorScheme.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 145,
                    mainAxisExtent: 48,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: titles.length,
                  itemBuilder: (context, index) {
                    final theme = Theme.of(context);
                    final isCurrent = index == current;
                    return RemoteAction(
                      autofocus: isCurrent,
                      onActivate: () => Navigator.pop(context, (index, null)),
                      child: GestureDetector(
                        onTap: () => Navigator.pop(context, (index, null)),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: Container(
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: isCurrent
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurface.withValues(
                                      alpha: 0.05,
                                    ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              episodeLabel(titles[index], index),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: isCurrent
                                    ? (theme.brightness == Brightness.dark
                                          ? Colors.black
                                          : Colors.white)
                                    : theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || player != _videoController || selected == null) return;
    final (episode, source) = selected;
    if (source != null) {
      if (!sources[source].selected) widget.onSourceSelected?.call(source);
    } else if (episode != null && episode != current) {
      widget.onEpisodeSelected?.call(episode);
    }
  }

  Widget _enhancedBody(ChewieController chewie, {bool fullscreen = false}) {
    final settings = widget.enhancedSettings;
    return ListenableBuilder(
      listenable: _display,
      builder: (context, _) {
        final controls = chewie.customControls!;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (settings != null)
              IduanJuVideoSurface(
                key: ObjectKey(chewie.videoPlayerController),
                video: chewie.videoPlayerController,
                settings: settings,
                danmaku: _danmaku,
                nativeCaption: _caption,
              )
            else ...[
              VideoAspectSurface(
                video: chewie.videoPlayerController,
                mode: _display.aspectMode,
                mirror: _display.mirror,
              ),
              IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, .68),
                  child: ValueListenableBuilder<VideoPlayerValue>(
                    valueListenable: chewie.videoPlayerController,
                    builder: (context, value, _) =>
                        ClosedCaption(text: value.caption.text),
                  ),
                ),
              ),
            ],
            if (settings?.inPictureInPicture != true)
              fullscreen ? SafeArea(bottom: false, child: controls) : controls,
          ],
        );
      },
    );
  }

  Future<bool> _startPictureInPicture(VideoPlayerController video) async {
    final id = IduanJuDevice.playerId(video);
    if (_videoController != video || !IduanJuDevice.supportsPip || id < 0) {
      return false;
    }
    final settings = widget.enhancedSettings!;
    final size = video.value.size;
    settings.setPictureInPicture(true);
    try {
      // Android captures the activity after the Flutter controls have been hidden.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || _videoController != video) {
        if (mounted) settings.setPictureInPicture(false);
        return false;
      }
      if (!await IduanJuDevice.pictureInPicture(
        id,
        size.width.round(),
        size.height.round(),
      )) {
        if (mounted) settings.setPictureInPicture(false);
        return false;
      }
      _pipTimer?.cancel();
      _pipTimer = Timer(
        const Duration(milliseconds: 700),
        _checkPictureInPicture,
      );
      return true;
    } catch (_) {
      if (mounted) settings.setPictureInPicture(false);
      return false;
    }
  }

  Future<void> _checkPictureInPicture() async {
    var active = false;
    try {
      active = await IduanJuDevice.inPictureInPicture();
    } catch (_) {}
    if (!mounted) return;
    if (active) {
      _pipTimer = Timer(
        const Duration(milliseconds: 700),
        _checkPictureInPicture,
      );
    } else {
      widget.enhancedSettings?.setPictureInPicture(false);
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
        _videoController?.pause();
      }
    }
  }

  Future<void> _selectTrack(
    VideoPlayerController video,
    String kind,
    String id,
  ) async {
    final playerId = IduanJuDevice.playerId(video);
    await IduanJuDevice.selectTrack(playerId, kind, id);
    if (!mounted || video != _videoController || kind != 'subtitle') return;
    _captionTimer?.cancel();
    _caption.value = '';
    await video.setClosedCaptionFile(null);
    if (id == 'off' || IduanJuDevice.mediaPlayer(playerId) != null) return;
    _captionTimer = Timer.periodic(const Duration(milliseconds: 240), (
      _,
    ) async {
      if (!mounted || video != _videoController) return;
      try {
        final text = await IduanJuDevice.subtitle(playerId);
        if (mounted &&
            video == _videoController &&
            video.closedCaptionFile == null) {
          _caption.value = text;
        }
      } catch (_) {}
    });
  }

  bool _retryStartup() {
    if (_retryScheduled) return true;
    final compatibility = _retryIosCompatibilityOnError;
    // iOS CMS: try the MPV kernel on the filtered route first
    // (codec failure keeps ad filtering + authenticated route);
    // the reopened player recomputes _retryDirectOnError, so a
    // second stall falls back to the origin. Everywhere else a
    // stalled proxy route goes straight to the origin.
    final proxyToDirect = _retryDirectOnError && !compatibility;
    final direct = proxyToDirect || _playingOrigin;
    final reopen = _retryDirectOnError || compatibility;
    if (!reopen && !_canSwitchStartupLine) return false;
    _retryScheduled = true;
    _retryDirectOnError = false;
    _retryIosCompatibilityOnError = false;
    _canSwitchStartupLine = false;
    _startupWatchdog?.cancel();
    _startupEarlyCheck?.cancel();
    final requestId = _requestId;
    scheduleMicrotask(() {
      if (!_isDisposed && requestId == _requestId) {
        if (reopen) {
          _initializePlayer(
            direct: direct,
            compatibility: proxyToDirect
                ? false
                : compatibility || _usingCompatibility,
            resumeAt: _playbackStart,
          );
        } else if (widget.onStartupFailure?.call() != true &&
            _videoController?.value.hasError != true) {
          setState(() => _errorMessage = '线路未能开始播放，请重试或切换线路');
          _notifyPlaybackFailed();
        }
        _retryScheduled = false;
      }
    });
    return true;
  }

  void _reportVideoSize(Size size) {
    if (size.isEmpty || !size.isFinite || _reportedVideoSize == size) return;
    _reportedVideoSize = size;
    final controller = _videoController;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(controller, _videoController) &&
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
    _errorReopenStreak = 0;
    unawaited(
      _initializePlayer(
        resumeAt: _videoController?.value.position ?? _playbackStart,
        direct: _playingOrigin,
      ),
    );
  }

  /// Reopen a live stream that errored/stalled after starting.
  /// Backoff 1/2/4/8/15s, budget refills after a healthy
  /// minute; alternate proxy/direct route so a broken proxy
  /// playlist refresh cannot loop forever. Returns false when
  /// the budget is exhausted.
  bool _reconnectLive(String why) {
    if (_liveReconnectTimer?.isActive == true) return true;
    final healthySince = _liveHealthySince;
    if (healthySince != null &&
        DateTime.now().difference(healthySince) > const Duration(seconds: 60)) {
      _liveReconnectStreak = 0;
    }
    if (_liveReconnectStreak >= 8) return false;
    _liveReconnectStreak++;
    _liveHealthySince = null;
    final delay = Duration(
      seconds: switch (_liveReconnectStreak) {
        1 => 1,
        2 => 2,
        3 => 4,
        4 => 8,
        _ => 15,
      },
    );
    debugPrint('DTV live reconnect #$_liveReconnectStreak ($why)');
    final request = _requestId;
    _liveReconnectTimer = Timer(delay, () {
      if (_isDisposed || _leavingPage || request != _requestId) return;
      unawaited(
        _initializePlayer(
          // Alternate route each attempt: proxy first failure
          // goes direct, next returns to the filtered route.
          direct: _liveReconnectStreak.isOdd ? !_playingOrigin : _playingOrigin,
          compatibility: _usingCompatibility,
          sameRoute: true,
        ),
      );
    });
    return true;
  }

  void _videoListener() {
    if (_videoController == null || _isDisposed) return;

    final value = _videoController!.value;
    // Buffering with play intent keeps isPlaying true; pause,
    // completion and errors release the screen. Repeated position
    // updates re-assert the lock (throttled) against stray disables.
    _wakelock.setPlaying(
      value.isPlaying && !value.isCompleted && !value.hasError,
    );
    _reportVideoSize(value.size);

    final seeking = _isSeeking;
    if (!value.hasError &&
        !value.isBuffering &&
        !seeking &&
        value.position > _playbackStart + const Duration(milliseconds: 250)) {
      _startupAdvanced = true;
      // Position is advancing: any failure overlay left over
      // from a slow open (Emby initialize timeout while frames
      // were already playing, Jason TV) must come down.
      if (_errorMessage != null && mounted) {
        setState(() => _errorMessage = null);
      }
      _retryDirectOnError = false;
      _retryIosCompatibilityOnError = false;
      _canSwitchStartupLine = false;
      _startupWatchdog?.cancel();
      _startupEarlyCheck?.cancel();
    }
    if (widget.isLive && _startupAdvanced) {
      if (value.isPlaying && !value.isBuffering && !value.hasError) {
        _liveHealthySince ??= DateTime.now();
        _liveStallTimer?.cancel();
        _liveStallTimer = null;
      } else if (value.isBuffering && !value.hasError) {
        // Stall watchdog: buffering with no position movement
        // for 15s is a dead live stream, not a slow one.
        if (_liveStallTimer == null) {
          _liveStallPosition = value.position;
          final request = _requestId;
          _liveStallTimer = Timer(const Duration(seconds: 15), () {
            _liveStallTimer = null;
            if (_isDisposed || request != _requestId) return;
            final current = _videoController?.value;
            if (current != null &&
                current.isBuffering &&
                current.position <= _liveStallPosition) {
              if (!_reconnectLive('stall')) _notifyPlaybackFailed();
            }
          });
        }
      }
    }
    if (value.hasError) {
      if (_retryStartup()) return;
      if (widget.isLive && _startupAdvanced) {
        if (!_reconnectLive('error')) _notifyPlaybackFailed();
        return;
      }
      final now = DateTime.now();
      final healthySinceReopen =
          value.position >
              _lastErrorReopenPosition + const Duration(seconds: 120) ||
          (_lastErrorReopenAt != null &&
              now.difference(_lastErrorReopenAt!) > const Duration(minutes: 2));
      if (healthySinceReopen) _errorReopenStreak = 0;
      if (!widget.isLive &&
          _startupAdvanced &&
          _errorReopenStreak < 3 &&
          value.position > Duration.zero &&
          value.position < value.duration) {
        _errorReopenStreak++;
        _lastErrorReopenAt = now;
        _lastErrorReopenPosition = value.position;
        final request = _requestId;
        scheduleMicrotask(() {
          if (!_isDisposed && _requestId == request) {
            unawaited(
              _initializePlayer(
                resumeAt: value.position,
                direct: _playingOrigin,
                compatibility: _usingCompatibility,
                sameRoute: true,
              ),
            );
          }
        });
      }
      return;
    }

    // 进度回调
    // 进度回调 (每秒最多回调一次，且在播放时回调)
    if (widget.onProgress != null &&
        value.isPlaying &&
        !seeking &&
        _startupAdvanced) {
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
      if (!_introSkipped &&
          !seeking &&
          widget.skipConfig!.introTime > 0 &&
          position < widget.skipConfig!.introTime) {
        _introSkipped = true;
        unawaited(
          _videoController!
              .seekTo(Duration(seconds: widget.skipConfig!.introTime))
              .catchError((Object _) {}),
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
        value.duration > Duration.zero &&
            value.position >= value.duration &&
            !value.isPlaying) {
      _notifyEnded();
    }
  }

  void _notifyEnded() {
    final callback = widget.onEnded;
    if (_endNotified || callback == null || widget.isResolving) return;
    _endNotified = true;
    callback();
  }

  Duration? _lastProgressSaveTime;

  @override
  void dispose() {
    _isDisposed = true;
    _startupWatchdog?.cancel();
    _startupEarlyCheck?.cancel();
    _liveReconnectTimer?.cancel();
    _liveStallTimer?.cancel();
    _pipTimer?.cancel();
    _captionTimer?.cancel();
    _hdrHintTimer?.cancel();
    if (widget.enhancedSettings?.inPictureInPicture == true) {
      unawaited(IduanJuDevice.stopPictureInPicture().catchError((Object _) {}));
    }
    WidgetsBinding.instance.removeObserver(this);

    // 销毁前保存最后进度
    if (_videoController != null && widget.onProgress != null) {
      final value = _videoController!.value;
      if (value.isInitialized && _startupAdvanced && !_isSeeking) {
        widget.onProgress!(value.position, value.duration, isFinal: true);
      }
    }

    final video = _videoController ?? _chewieController?.videoPlayerController;
    final chewie = _chewieController;
    final route = _fullScreenRoute;
    video?.removeListener(_videoListener);
    _cancelOpening();
    scheduleMicrotask(() async {
      if (route != null) {
        _closeFullScreen(route);
        await route.completed;
      }
      chewie?.dispose();
      if (video != null) await _releaseVideo(video);
      _caption.dispose();
      _danmaku.dispose();
      _fullscreenRevision.dispose();
      _displaySettings.dispose();
    });
    _wakelock.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isDisposed || _leavingPage) return;
    if (state == AppLifecycleState.resumed) _wakelock.refresh();
    final settings = widget.enhancedSettings;
    if (settings != null) {
      final video = _videoController;
      if (state == AppLifecycleState.paused && !settings.inPictureInPicture) {
        _resumeAfterBackground = video?.value.isPlaying == true;
        video?.pause();
      } else if (state == AppLifecycleState.resumed && _resumeAfterBackground) {
        _resumeAfterBackground = false;
        video?.play();
      }
      return;
    }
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
        _initializePlayer(resumeAt: _videoController?.value.position);
      }
    });

    final placeholder = _playbackPlaceholder();
    final chewie = _chewieController;
    final host = chewie == null
        ? null
        : _IduanJuChewie(controller: chewie, child: _enhancedBody(chewie));
    if (host == null) return placeholder ?? const SizedBox.shrink();
    return Stack(
      fit: StackFit.expand,
      children: [
        // Not Offstage: hiding the host while a channel opens
        // dropped the controls' remote focus, locking every key
        // until the stream initialized (Jason: loading channel,
        // nothing responds). The placeholder draws above it.
        host,
        if (placeholder != null) placeholder,
        if (_hdrHint case final String hint)
          Positioned(
            top: 12,
            left: 16,
            right: 16,
            child: Center(
              child: Material(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => setState(() => _hdrHint = null),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(
                      hint,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// One-shot hint when Dolby Vision lands on MPV, which
  /// cannot reshape it: P5 colours go wrong, P7/P8 lose the
  /// dynamic metadata. Manual MPV choice is respected — this
  /// only tells Jason, it never switches behind his back.
  void _updateHdrHint({required bool usingCompatibility}) {
    _hdrHintTimer?.cancel();
    final onMpv =
        usingCompatibility ||
        defaultTargetPlatform == TargetPlatform.windows ||
        (defaultTargetPlatform == TargetPlatform.android &&
            PlayerKernelStore.current == PlayerKernel.mpv);
    String? hint;
    if (_detectedHdr.isDolbyVision && onMpv) {
      hint = _detectedHdr.dvProfile == 5
          ? '杜比视界 P5：当前 MPV 内核不支持，颜色可能异常'
                '${defaultTargetPlatform == TargetPlatform.iOS ? '，切系统播放器可原生播放' : ''}'
          : '杜比视界 ${_detectedHdr.tag}：MPV 按 HDR10 底图播放'
                '${defaultTargetPlatform == TargetPlatform.iOS ? '，系统播放器可原生杜比视界' : ''}';
    }
    if (hint == null) {
      if (_hdrHint != null && mounted) setState(() => _hdrHint = null);
      return;
    }
    if (mounted) setState(() => _hdrHint = hint);
    _hdrHintTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && !_isDisposed) setState(() => _hdrHint = null);
    });
  }

  String _kernelLabel() {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return _usingCompatibility ? 'iOS高兼容MPV' : 'iOS系统';
    }
    if (defaultTargetPlatform == TargetPlatform.windows) return 'WinMPV';
    if (defaultTargetPlatform == TargetPlatform.android) {
      return PlayerKernelStore.current == PlayerKernel.mpv
          ? '安卓MPV'
          : '安卓ExoPlayer';
    }
    return defaultTargetPlatform.name;
  }

  Widget? _playbackPlaceholder() {
    final error = widget.resolveError ?? _errorMessage;
    if (error != null) {
      // WebDAV relay failures carry an upstream diagnosis
      // (status/host/Range shape); show it on the failure page
      // itself, not only in a transient snackbar (a139, 1.1.50).
      final isRelay = Uri.tryParse(widget.url)?.host == '127.0.0.1';
      final diagnostic = isRelay
          ? (MediaServerProxy.lastDiagnostic ??
                MediaServerProxy.lastUpstreamShape)
          : null;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: Colors.white54, size: 42),
            const SizedBox(height: 16),
            Text(
              error,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
              textAlign: TextAlign.center,
            ),
            if (diagnostic != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  '诊断：$diagnostic',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  MediaServerProxy.relayStats(
                    openElapsed: _openStartedAt == null
                        ? null
                        : DateTime.now().difference(_openStartedAt!),
                    kernel: _kernelLabel(),
                  ),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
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
          final route = await ref
              .read(livePlaybackServiceProvider)
              .resolve(Uri.parse(widget.url), stream.headers, refresh: true);
          return route.uri;
        },
      );
    }
    if (widget.isResolving || _isInitializing || _chewieController == null) {
      return const IgnorePointer(
        child: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    return null;
  }
}

// Chewie still owns the fullscreen route, orientation and platform chrome.
class _IduanJuChewie extends Chewie {
  const _IduanJuChewie({required super.controller, required this.child});
  final Widget child;

  @override
  ChewieState createState() => _IduanJuChewieState();
}

class _IduanJuChewieState extends ChewieState {
  @override
  Widget build(BuildContext context) => ChewieControllerProvider(
    controller: widget.controller,
    child: (widget as _IduanJuChewie).child,
  );
}
