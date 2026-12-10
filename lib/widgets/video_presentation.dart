import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

enum VideoAspectMode {
  fit('适应屏幕'),
  crop('裁剪全屏'),
  stretch('拉伸全屏'),
  ratio4x3('4:3', 4 / 3),
  ratio5x4('5:4', 5 / 4),
  ratio16x9('16:9', 16 / 9),
  ratio21x9('21:9', 21 / 9),
  ratio239('2.39:1', 2.39);

  const VideoAspectMode(this.label, [this.ratio]);
  final String label;
  final double? ratio;
}

class PlaybackDisplaySettings extends ChangeNotifier {
  PlaybackDisplaySettings([SharedPreferences? prefs]) {
    if (prefs != null) restore(prefs);
  }

  SharedPreferences? _displayPrefs;
  VideoAspectMode aspectMode = VideoAspectMode.fit;
  bool showPlaybackInfo = true;
  bool _edited = false;

  void restore(SharedPreferences prefs) {
    _displayPrefs = prefs;
    // A late preferences read must not undo a choice already made on screen.
    if (_edited) return;
    final saved = prefs.getString('video_aspect_mode');
    aspectMode = VideoAspectMode.values.where((mode) => mode.name == saved).firstOrNull ??
        (prefs.getBool('iduanju_fill') == true ? VideoAspectMode.crop : VideoAspectMode.fit);
    showPlaybackInfo = prefs.getBool('video_playback_info') ?? true;
    notifyListeners();
  }

  void setAspectMode(VideoAspectMode value) {
    _edited = true;
    if (aspectMode == value) return;
    aspectMode = value;
    _displayPrefs?.setString('video_aspect_mode', value.name);
    notifyListeners();
  }

  void setShowPlaybackInfo(bool value) {
    _edited = true;
    if (showPlaybackInfo == value) return;
    showPlaybackInfo = value;
    _displayPrefs?.setBool('video_playback_info', value);
    notifyListeners();
  }
}

/// Only the picture is resized. Controls, captions and touch targets keep their
/// screen coordinates, and switching mode never reopens or seeks the decoder.
class VideoAspectSurface extends StatelessWidget {
  const VideoAspectSurface({super.key, required this.video, required this.mode});

  final VideoPlayerController video;
  final VideoAspectMode mode;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<VideoPlayerValue>(
    valueListenable: video,
    child: VideoPlayer(video),
    builder: (context, value, child) {
      final size = value.size;
      final ratio = mode.ratio ?? value.aspectRatio;
      return ClipRect(child: SizedBox.expand(child: FittedBox(
        fit: switch (mode) {
          VideoAspectMode.crop => BoxFit.cover,
          VideoAspectMode.stretch => BoxFit.fill,
          _ => BoxFit.contain,
        },
        child: SizedBox(
          width: mode.ratio != null ? ratio * 1000 : (size.width > 0 ? size.width : 16),
          height: mode.ratio != null ? 1000 : (size.height > 0 ? size.height : 9),
          child: child,
        ),
      )));
    },
  );
}
