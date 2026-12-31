import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
// The adapter exposes its registration helper publicly and keeps the class in src.
// ignore: implementation_imports
import 'package:video_player_media_kit/src/media_kit_video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'playback_tuning.dart';

Player? mediaKitPlayer(MediaKitVideoPlayer backend, int id) {
  final view = backend.buildView(id);
  return view is Video ? view.controller.player : null;
}

// The outer VideoAspectSurface owns fitting. The adapter's default contain fit
// would add letterboxing again inside a forced 4:3 / stretch frame.
Widget mediaKitStretchView(Widget view) =>
    view is Video ? _CappedMediaKitView(view) : view;

/// Video surface whose render texture is capped to the physical
/// display size (see [cappedRenderSize]). Without the cap a 4K
/// stream renders and composites at 3840x2160 even in a 1080p
/// window; the copy through the Flutter texture is a prime
/// suspect in Jason's 4K stutter on integrated graphics.
/// Android's controller cannot resize (setSize is a no-op print
/// there) and ExoPlayer is the Android default anyway.
class _CappedMediaKitView extends StatefulWidget {
  const _CappedMediaKitView(this.view);
  final Video view;

  @override
  State<_CappedMediaKitView> createState() => _CappedMediaKitViewState();
}

class _CappedMediaKitViewState extends State<_CappedMediaKitView> {
  final _subs = <StreamSubscription<dynamic>>[];
  ({int width, int height})? _applied;
  bool _scheduled = false;
  Timer? _resizeDebounce;

  VideoController get _controller => widget.view.controller;
  Player get _player => _controller.player;

  @override
  void initState() {
    super.initState();
    // Re-apply when the track (re)opens: media_kit's native
    // controller resets the texture to source size on every
    // video-params change.
    _subscribe();
  }

  void _subscribe() {
    _subs.add(_player.stream.width.listen((_) => _schedule()));
    _subs.add(_player.stream.height.listen((_) => _schedule()));
  }

  @override
  void didUpdateWidget(_CappedMediaKitView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view.controller != widget.view.controller) {
      // Episode/source switch mounts a new controller in the
      // same slot: the old subscriptions and applied cap belong
      // to the dead player. Keeping them left the new stream
      // capped at the previous stream's preview size — a real
      // clarity downgrade (Jason: 是不是会降清晰度).
      for (final sub in _subs) {
        sub.cancel();
      }
      _subs.clear();
      _applied = null;
      RenderTextureState.applied = null;
      _subscribe();
      _schedule();
    }
  }

  @override
  void dispose() {
    _resizeDebounce?.cancel();
    for (final sub in _subs) {
      sub.cancel();
    }
    RenderTextureState.applied = null;
    super.dispose();
  }

  void _schedule() {
    if (!mounted) return;
    // First cap applies immediately; later resizes (fullscreen
    // / rotation transitions change the box every frame)
    // debounce 250ms so setSize does not reallocate the
    // texture per frame and burst-drop VO frames.
    if (_applied == null && _resizeDebounce == null) {
      if (_scheduled) return;
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) _applyCap();
      });
      return;
    }
    _resizeDebounce?.cancel();
    _resizeDebounce = Timer(const Duration(milliseconds: 250), () {
      _resizeDebounce = null;
      if (mounted) _applyCap();
    });
  }

  void _applyCap() {
    if (defaultTargetPlatform == TargetPlatform.android) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final sourceWidth = _player.state.width ?? 0;
    final sourceHeight = _player.state.height ?? 0;
    final cap = cappedRenderSize(
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      displayWidth: (box.size.width * dpr).round(),
      displayHeight: (box.size.height * dpr).round(),
    );
    if (cap == null) {
      // Source fits the surface now (window grew, external
      // display, smaller next episode): lift a cap applied
      // earlier instead of rendering below source size
      // forever. The old code returned here and kept the
      // stale preview-sized texture — visible as soft 4K.
      if (_applied != null && sourceWidth > 0 && sourceHeight > 0) {
        _applied = null;
        RenderTextureState.applied = null;
        unawaited(
          _controller
              .setSize(width: sourceWidth, height: sourceHeight)
              .catchError((Object _) {}),
        );
      }
      return;
    }
    if (cap == _applied) return;
    _applied = cap;
    RenderTextureState.applied = (
      width: cap.width,
      height: cap.height,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
    );
    unawaited(
      _controller
          .setSize(width: cap.width, height: cap.height)
          .catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Depend on size/DPR so rotation, fullscreen and external
    // display changes rebuild (and re-cap) even when nothing
    // else in the tree changes.
    MediaQuery.sizeOf(context);
    MediaQuery.devicePixelRatioOf(context);
    _schedule();
    final view = widget.view;
    return Video(
      key: view.key,
      controller: view.controller,
      fit: BoxFit.fill,
      wakelock: false,
      controls: NoVideoControls,
      fill: const Color(0x00000000),
      pauseUponEnteringBackgroundMode: false,
      resumeUponEnteringForegroundMode: false,
    );
  }
}

class WindowsVideoBackend extends MediaKitVideoPlayer {
  @override
  Widget buildView(int textureId) => mediaKitStretchView(super.buildView(textureId));

  static void initialize() {
    MediaKit.ensureInitialized();
    VideoPlayerPlatform.instance = WindowsVideoBackend();
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = await super.createWithOptions(options);
    if (id == null) return null;
    final player = mediaKitPlayer(this, id)?.platform;
    if (player is NativePlayer) {
      if (isBiliAudioRelayUrl(Uri.tryParse(options.dataSource.uri ?? ''))) {
        await applyMpvAudioProperties(player.setProperty);
      } else {
        // Apply the VOD cache set before loadfile: tuning after
        // initialize left the first (4K) buffering on mpv defaults.
        // The widget retunes live streams to the low-latency set.
        await applyMpvPlaybackProperties(player.setProperty, isLive: false,
            desktop: true, platform: MpvPlatform.windows);
      }
    }
    return id;
  }
}
