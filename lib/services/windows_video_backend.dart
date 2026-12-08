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

class WindowsVideoBackend extends MediaKitVideoPlayer {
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
      // Do not add VOD read-ahead to live streams here; the widget knows which
      // kind of media is opening and applies its packet limits before play.
      await applyMpvPlaybackProperties(player.setProperty, isLive: true);
    }
    return id;
  }
}
