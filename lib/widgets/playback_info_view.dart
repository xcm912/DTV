import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../services/iduanju_device.dart';
import '../services/playback_info.dart';

/// Mounted only while controls or the information panel are visible.
class PlaybackInfoView extends StatefulWidget {
  const PlaybackInfoView({super.key, required this.video, this.detailed = false});
  final VideoPlayerController video;
  final bool detailed;

  @override
  State<PlaybackInfoView> createState() => _PlaybackInfoViewState();
}

class _PlaybackInfoViewState extends State<PlaybackInfoView> {
  Timer? _timer;
  bool _reading = false;
  PlaybackInfo _info = const PlaybackInfo({});

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_reading) return;
    _reading = true;
    final video = widget.video;
    final info = await playerPlaybackInfo(IduanJuDevice.mediaPlayer(IduanJuDevice.playerId(video)));
    if (mounted && video == widget.video) setState(() => _info = info);
    _reading = false;
  }

  @override
  void didUpdateWidget(PlaybackInfoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.video != widget.video) {
      _info = const PlaybackInfo({});
      _refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.video.value.size;
    final summary = _info.summary.isEmpty && size.height > 0
        ? '${size.width.round()} × ${size.height.round()}' : _info.summary;
    if (!widget.detailed) {
      return Text(summary,
      key: const ValueKey('playback-info-summary'),
      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600,
        shadows: [Shadow(blurRadius: 3, color: Colors.black)]),
      );
    }
    final details = {..._info.details};
    if (size.width > 0 && size.height > 0 && details['源分辨率'] == '暂不可用') {
      details['源分辨率'] = '${size.width.round()} × ${size.height.round()}';
    }
    // Non-MPV kernels (Android ExoPlayer, iOS system) expose no
    // mpv properties; say so plainly instead of a panel of
    // 暂不可用. Both decode in hardware by construction.
    if (_info.values.isEmpty) {
      details['解码方式'] = switch (defaultTargetPlatform) {
        TargetPlatform.android => '硬件解码 · ExoPlayer（系统解码器）',
        TargetPlatform.iOS => '硬件解码 · 系统播放器（VideoToolbox）',
        _ => details['解码方式'] ?? '暂不可用',
      };
      details['卡顿判断'] =
          '此内核不提供缓冲/丢帧数据；4K 卡顿多为网盘供数或设备硬解上限，可切 MPV 内核看详细统计';
    }
    return ListView(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), children: [
      for (final entry in details.entries)
        if (entry.value.isNotEmpty) Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text('${entry.key}\n${entry.value}',
            style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ),
    ]);
  }
}
