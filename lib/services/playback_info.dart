import 'package:media_kit/media_kit.dart';

import 'media_server_proxy.dart';

class PlaybackInfo {
  const PlaybackInfo(this.values);
  final Map<String, String> values;

  String? _text(String key) {
    final value = values[key]?.trim();
    return value == null || value.isEmpty || value == 'no' || value == 'unknown' ? null : value;
  }

  double? _number(String key) {
    final value = double.tryParse(values[key] ?? '');
    return value != null && value.isFinite && value >= 0 ? value : null;
  }

  double? get _bitrate => [
    _number('packet-video-bitrate'), _number('video-bitrate'), _number('track-video-bitrate'),
  ].nonNulls.where((rate) => rate > 0).firstOrNull;

  String get summary {
    final hw = values['hwdec-current'];
    final codec = _text('video-format')?.toUpperCase();
    final height = _number('height');
    final fps = _number('container-fps');
    final bitrate = _bitrate;
    return [
      if (hw != null && hw.isNotEmpty) hw == 'no' ? 'SW' : 'HW',
      if (codec != null) codec,
      if (height != null && height > 0) '${height.round()}P',
      if (fps != null && fps > 0) '${fps.toStringAsFixed(fps % 1 < .005 ? 0 : 2)}FPS',
      if (bitrate != null && bitrate > 0) '${(bitrate / 1000000).toStringAsFixed(1)}Mbps',
      // Buffer cushion is the fastest tell for 4K stutter:
      // near zero = supply starved, healthy + drops = decode.
      if (_number('demuxer-cache-duration') case final double cache
          when cache > 0)
        '缓冲${cache < 10 ? cache.toStringAsFixed(1) : cache.toStringAsFixed(0)}s',
      if (_dropTotal > 0) '丢帧$_dropTotal',
    ].join('  ');
  }

  int get _dropTotal =>
      ((_number('decoder-frame-drop-count') ?? 0) +
              (_number('frame-drop-count') ?? 0))
          .round();

  Map<String, String> get details => {
    '解码方式': switch (values['hwdec-current']) {
      'no' => '软件解码',
      final String value when value.isNotEmpty => '硬件解码 · $value',
      _ => '暂不可用',
    },
    '视频编码': _text('video-codec') ?? _text('video-format') ?? '暂不可用',
    '分辨率': _number('width') != null && _number('height') != null
        ? '${_number('width')!.round()} × ${_number('height')!.round()}' : '暂不可用',
    '源帧率': _positive('container-fps', ' FPS'),
    '输出帧率（估算）': _positive('estimated-vf-fps', ' FPS'),
    '视频码率（估算）': switch (_bitrate) {
      final double rate when rate > 0
        => '${(rate / 1000000).toStringAsFixed(2)} Mbps',
      _ => '暂不可用',
    },
    '解码丢帧': _number('decoder-frame-drop-count')?.round().toString() ?? '暂不可用',
    '渲染丢帧': _number('frame-drop-count')?.round().toString() ?? '暂不可用',
    '缓冲时长': switch (_number('demuxer-cache-duration')) {
      final double cache when cache > 0 => '${cache.toStringAsFixed(1)} 秒',
      _ => '暂不可用',
    },
    '音画同步偏差': switch (double.tryParse(values['avsync'] ?? '')) {
      final double sync when sync.isFinite =>
        '${(sync * 1000).toStringAsFixed(0)} ms',
      _ => '暂不可用',
    },
    // 139-style transcoded HLS: the relay picked the highest
    // rung; show the ladder ceiling honestly instead of letting
    // a 1080p transcode of a 4K file look like a player fault.
    if (_text('hls-variant') case final String variant) '转码档位': variant,
    '像素格式': _text('video-params/pixelformat') ?? '暂不可用',
    '色彩': [_text('video-params/primaries'), _text('video-params/gamma')].nonNulls.join(' / '),
    '卡顿判断': _verdict,
  };

  /// Plain-language read of the numbers above, so a screenshot
  /// of this panel says where 4K stutter lives: supply
  /// (buffer near zero), decode (decoder drops, software), or
  /// render (VO drops with a healthy buffer).
  String get _verdict {
    final cache = _number('demuxer-cache-duration');
    final decoderDrops = _number('decoder-frame-drop-count') ?? 0;
    final renderDrops = _number('frame-drop-count') ?? 0;
    if (cache == null && decoderDrops == 0 && renderDrops == 0) {
      return '暂不可用';
    }
    if (cache != null && cache < 2) return '供数不足（缓冲见底：网盘限速或网络慢）';
    if (values['hwdec-current'] == 'no' && decoderDrops > 0) {
      return '软件解码跟不上（硬解未启用或编码不支持）';
    }
    if (decoderDrops > renderDrops && decoderDrops > 0) {
      return '解码跟不上（解码丢帧为主）';
    }
    if (renderDrops > 0) return '渲染跟不上（缓冲健康但渲染丢帧）';
    return '当前流畅（缓冲健康、无丢帧）';
  }

  String _positive(String key, String suffix) {
    final value = _number(key);
    return value != null && value > 0 ? '${value.toStringAsFixed(2)}$suffix' : '暂不可用';
  }
}

Future<PlaybackInfo> readPlaybackInfo(Future<String> Function(String) getProperty) async {
  const names = [
    'hwdec-current', 'video-format', 'video-codec', 'width', 'height',
    'container-fps', 'estimated-vf-fps', 'packet-video-bitrate', 'video-bitrate',
    'decoder-frame-drop-count', 'frame-drop-count',
    'demuxer-cache-duration', 'avsync', 'video-params/pixelformat',
    'video-params/primaries', 'video-params/gamma',
  ];
  final values = <String, String>{};
  await Future.wait(names.map((name) async {
    try {
      values[name] = await getProperty(name).timeout(const Duration(seconds: 1));
    } catch (_) {
      // Missing media metadata must not interrupt playback or invent a value.
    }
  }));
  return PlaybackInfo(values);
}

Future<PlaybackInfo> playerPlaybackInfo(Player? player) async {
  if (player?.platform case final NativePlayer native) {
    final info = await readPlaybackInfo(native.getProperty);
    final state = player!.state;
    final track = state.tracks.video.where((track) => track.id == state.track.video.id).firstOrNull ??
        state.tracks.video.where((track) => track.w != null).firstOrNull;
    return PlaybackInfo({...info.values,
      if (track?.bitrate case final int rate when rate > 0) 'track-video-bitrate': '$rate',
      if (MediaServerProxy.lastHlsVariant case final String variant)
        'hls-variant': variant,
    });
  }
  return PlaybackInfo({
    if (MediaServerProxy.lastHlsVariant case final String variant)
      'hls-variant': variant,
  });
}
