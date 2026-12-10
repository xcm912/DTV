import 'package:media_kit/media_kit.dart';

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
    ].join('  ');
  }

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
    '色彩': [_text('video-params/primaries'), _text('video-params/gamma')].nonNulls.join(' / '),
  };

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
    });
  }
  return const PlaybackInfo({});
}
