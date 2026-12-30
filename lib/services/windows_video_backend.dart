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

  VideoController get _controller => widget.view.controller;
  Player get _player => _controller.player;

  @override
  void initState() {
    super.initState();
    // Re-apply when the track (re)opens: media_kit's native
    // controller resets the texture to source size on every
    // video-params change.
    _subs.add(_player.stream.width.listen((_) => _schedule()));
    _subs.add(_player.stream.height.listen((_) => _schedule()));
  }

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    super.dispose();
  }

  void _schedule() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _applyCap();
    });
  }

  void _applyCap() {
    if (defaultTargetPlatform == TargetPlatform.android) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cap = cappedRenderSize(
      sourceWidth: _player.state.width ?? 0,
      sourceHeight: _player.state.height ?? 0,
      displayWidth: (box.size.width * dpr).round(),
      displayHeight: (box.size.height * dpr).round(),
    );
    if (cap == null || cap == _applied) return;
    _applied = cap;
    unawaited(
      _controller
          .setSize(width: cap.width, height: cap.height)
          .catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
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
      // Apply the VOD cache set before loadfile: tuning after
      // initialize left the first (4K) buffering on mpv defaults.
      // The widget retunes live streams to the low-latency set.
      await applyMpvPlaybackProperties(player.setProperty, isLive: false,
          desktop: true, platform: MpvPlatform.windows);
    }
    return id;
  }
}
