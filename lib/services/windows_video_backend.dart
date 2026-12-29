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
Widget mediaKitStretchView(Widget view) => view is Video ? Video(
  key: view.key,
  controller: view.controller,
  fit: BoxFit.fill,
  wakelock: false,
  controls: NoVideoControls,
  fill: const Color(0x00000000),
  pauseUponEnteringBackgroundMode: false,
  resumeUponEnteringForegroundMode: false,
) : view;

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
