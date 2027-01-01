import 'package:media_kit/media_kit.dart';

import 'hdr_format.dart';
import 'media_server_proxy.dart';
import 'playback_tuning.dart';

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

  /// HDR/DV format of the open stream: mpv properties when
  /// present, the player's name detection otherwise.
  HdrInfo get hdr => detectHdrFromMpvValues(
    values,
    nameHint: HdrPlaybackState.detected,
  );

  HdrKernel get _kernel {
    // A readable hwdec property means an mpv player answered;
    // otherwise trust what the player widget recorded (iOS
    // system / ExoPlayer expose no mpv properties).
    if (values.containsKey('hwdec-current')) return HdrKernel.mpv;
    return HdrPlaybackState.kernel;
  }

  String get summary {
    final hw = values['hwdec-current'];
    final codec = _text('video-format')?.toUpperCase();
    final height = _number('height');
    final fps = _number('container-fps');
    final bitrate = _bitrate;
    return [
      if (hw != null && hw.isNotEmpty) hw == 'no' ? 'SW' : 'HW',
      if (codec != null) codec,
      // 2160p IS 4K; label it so it does not read as a
      // downgrade (Jason, 1.1.60).
      if (height != null && height > 0)
        height >= 2100 ? '4K ${height.round()}P' : '${height.round()}P',
      // HDR tag next to resolution, SenPlayer-style: DV P7 /
      // HDR10+ / HLG at a glance (SDR stays unlabelled here,
      // the detail row still says it).
      if (hdr.isHdr) hdr.tag,
      if (fps != null && fps > 0) '${fps.toStringAsFixed(fps % 1 < .005 ? 0 : 2)}FPS',
      // packet-video-bitrate reads ~0 for the first seconds;
      // printing 0.0Mbps next to a 36 s cushion reads as
      // supply failure when it is just an unfilled estimator
      // (Jason 1.1.84 screenshot).
      if (bitrate != null && bitrate >= 100000)
        '${(bitrate / 1000000).toStringAsFixed(1)}Mbps',
      // Buffer cushion is the fastest tell for 4K stutter:
      // near zero = supply starved, healthy + drops = decode.
      if (_number('demuxer-cache-duration') case final double cache
          when cache > 0)
        '缓冲${cache < 10 ? cache.toStringAsFixed(1) : cache.toStringAsFixed(0)}s',
      // Cumulative drops include startup/seek hiccups; show
      // both numbers so a bare total (Jason: 丢帧38) is never
      // mistaken for a per-minute rate.
      if (_dropRatePerMinute case final double rate when rate >= 6)
        '丢帧${rate.toStringAsFixed(0)}/分钟（累计$_dropTotal）'
      else if (_dropTotal >= 30) '丢帧累计$_dropTotal',
    ].join('  ');
  }

  int get _dropTotal =>
      ((_number('decoder-frame-drop-count') ?? 0) +
              (_number('frame-drop-count') ?? 0))
          .round();

  double? get _dropRatePerMinute {
    final rate = double.tryParse(values['drop-rate-per-minute'] ?? '');
    return rate != null && rate.isFinite && rate >= 0 ? rate : null;
  }

  String _dropRow(String key) {
    final count = _number(key);
    if (count == null) return '暂不可用';
    // Per-counter rate: decoder vs render is the whole point
    // of the split; a shared merged rate hid which side drops.
    final rate = _number('$key-rate-per-minute');
    final fps = _number('container-fps');
    final share = rate != null && fps != null && fps > 0
        ? '，占 ${(rate / 60 / fps * 100).toStringAsFixed(2)}%'
        : '';
    final rateText = rate == null
        ? '（速率采样中）'
        : '（近1分钟 ${rate.toStringAsFixed(1)}/分钟$share）';
    final normal = count < 10 && (rate == null || rate < 6)
        ? '，偶发属正常（启动/拖动）'
        : '';
    return '${count.round()}$rateText$normal';
  }

  Map<String, String> get details => {
    '解码方式': switch (values['hwdec-current']) {
      'no' => '软件解码',
      final String value when value.isNotEmpty => '硬件解码 · $value',
      _ => '暂不可用',
    },
    '视频编码': _text('video-codec') ?? _text('video-format') ?? '暂不可用',
    '源分辨率': _number('width') != null && _number('height') != null
        ? '${_number('width')!.round()} × ${_number('height')!.round()}'
              '${_number('height')! >= 2100 ? '（4K）' : ''}'
        : '暂不可用',
    // Rendered texture size vs source: capped only to what
    // the physical display can show, never below it.
    if (_number('render-width') != null && _number('render-height') != null)
      '实际渲染':
          '${_number('render-width')!.round()} × ${_number('render-height')!.round()}'
          '（按屏幕物理像素封顶，屏幕显示不出的部分不渲染）',
    // Where the clarity comes from: transcoded ladder (139,
    // or Quark with its transcoding option on) vs the
    // drive's original file bytes. The relay never
    // transcodes or scales.
    if (_text('hls-variant') != null)
      '清晰度来源': '网盘转码流（非原文件，档位见下；WebDAV 入口拿不到原画）'
    else if (_text('drive-label') case final String drive)
      '清晰度来源': '$drive 原文件直传（DTV 中转不转码、不缩放）',
    // HDR format + what this kernel does with it, next to
    // the clarity-source row: DV P7 on MPV is an HDR10
    // fallback, on the iOS system kernel it is native —
    // say which, never let a downgrade pass silently.
    if (hdr.format != HdrFormat.unknown)
      'HDR格式': hdr.supportLabel(_kernel),
    if (_number('supply-mbps') case final double supply when supply > 0)
      '中转供数': '${supply.toStringAsFixed(1)} Mbps（近30秒均值）',
    '源帧率': _positive('container-fps', ' FPS'),
    '输出帧率（估算）': _positive('estimated-vf-fps', ' FPS'),
    '视频码率（估算）': switch (_bitrate) {
      final double rate when rate > 0
        => '${(rate / 1000000).toStringAsFixed(2)} Mbps',
      _ => '暂不可用',
    },
    '解码丢帧': _dropRow('decoder-frame-drop-count'),
    '渲染丢帧': _dropRow('frame-drop-count'),
    if (_number('playback-speed') case final double speed when speed > 0)
      '播放倍速': '${speed.toStringAsFixed(2)}x',
    if (_number('played-seconds') case final double played when played > 0)
      '已播时长': played >= 60
          ? '${(played / 60).toStringAsFixed(1)} 分钟'
          : '${played.toStringAsFixed(0)} 秒',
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
    // Signed: _number rejects negatives, trend is negative
    // exactly when it matters.
    final trend = double.tryParse(values['buffer-trend'] ?? '');
    if (trend != null && trend < -0.5 && cache != null && cache < 15) {
      return '供数低于码率（缓冲持续下降，几分钟后会卡：网盘限速）';
    }
    if (values['hwdec-current'] == 'no' && decoderDrops > 0) {
      return '软件解码跟不上（硬解未启用或编码不支持）';
    }
    final rate = _dropRatePerMinute;
    if (rate == null) {
      // No rate yet: cumulative counters include startup/seek
      // drops from long ago; do not convict on them.
      return decoderDrops + renderDrops > 0
          ? '采样中（丢帧速率为准，累计数含启动/拖动）'
          : '当前流畅（缓冲健康、无丢帧）';
    }
    if (rate < 6) return '当前流畅（丢帧为偶发，速率正常）';
    final decoderRate =
        _number('decoder-frame-drop-count-rate-per-minute') ?? 0;
    final renderRate = _number('frame-drop-count-rate-per-minute') ?? 0;
    if (decoderRate >= renderRate && decoderRate > 0) {
      return '解码跟不上（解码丢帧为主，看 HW/SW 与编码）';
    }
    return '渲染跟不上（缓冲健康但渲染丢帧）';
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
    // DV profile (newer libmpv; absent on old builds, the
    // read tolerates it) and signal peak for the HDR row.
    'video-params/dolby-vision-profile', 'video-params/dovi-profile',
    'video-params/sig-peak',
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
    final cache = double.tryParse(info.values['demuxer-cache-duration'] ?? '');
    if (cache != null && cache >= 0) noteBufferSample(cache);
    final trend = bufferTrendPerSecond(_bufferSamples);
    final decoderDrops =
        double.tryParse(info.values['decoder-frame-drop-count'] ?? '') ?? 0;
    final renderDrops =
        double.tryParse(info.values['frame-drop-count'] ?? '') ?? 0;
    noteDropSample(decoderDrops + renderDrops);
    noteDropSample(decoderDrops, _decoderDropSamples);
    noteDropSample(renderDrops, _renderDropSamples);
    final dropRate = dropRatePerMinute(_dropSamples);
    final decoderRate = dropRatePerMinute(_decoderDropSamples);
    final renderRate = dropRatePerMinute(_renderDropSamples);
    final state = player!.state;
    final track = state.tracks.video.where((track) => track.id == state.track.video.id).firstOrNull ??
        state.tracks.video.where((track) => track.w != null).firstOrNull;
    return PlaybackInfo({...info.values, ..._relayValues(),
      if (trend != null) 'buffer-trend': '$trend',
      if (dropRate != null) 'drop-rate-per-minute': '$dropRate',
      if (decoderRate != null)
        'decoder-frame-drop-count-rate-per-minute': '$decoderRate',
      if (renderRate != null)
        'frame-drop-count-rate-per-minute': '$renderRate',
      'playback-speed': '${player.state.rate}',
      'played-seconds': '${player.state.position.inSeconds}',
      if (track?.bitrate case final int rate when rate > 0) 'track-video-bitrate': '$rate',
    });
  }
  return PlaybackInfo(_relayValues());
}

/// Relay/render facts that do not come from mpv properties,
/// plus the buffer trend across panel refreshes (the panel
/// re-reads every 2 s): a steadily falling cushion predicts
/// the stall minutes before it happens.
final _bufferSamples = <(DateTime, double)>[];

Map<String, String> _relayValues() {
  final render = RenderTextureState.applied;
  final supply = MediaServerProxy.supplyMbps();
  return {
    if (MediaServerProxy.lastHlsVariant case final String variant)
      'hls-variant': variant,
    if (MediaServerProxy.lastDriveLabel case final String drive)
      'drive-label': drive,
    if (render != null) ...{
      'render-width': '${render.width}',
      'render-height': '${render.height}',
    },
    if (supply != null) 'supply-mbps': '$supply',
  };
}

void noteBufferSample(double cacheSeconds) {
  final now = DateTime.now();
  _bufferSamples.add((now, cacheSeconds));
  _bufferSamples.removeWhere(
    (s) => now.difference(s.$1) > const Duration(seconds: 60),
  );
}

/// Buffer change per second over the sample window, or null
/// without enough history. Pure for tests.
double? bufferTrendPerSecond(List<(DateTime, double)> samples) {
  if (samples.length < 3) return null;
  final first = samples.first;
  final last = samples.last;
  final seconds = last.$1.difference(first.$1).inMilliseconds / 1000;
  if (seconds < 10) return null;
  return (last.$2 - first.$2) / seconds;
}


/// Drop-counter samples for the per-minute rate: cumulative
/// MPV counters (decoder-frame-drop-count = decoder dropped
/// because video fell behind audio; frame-drop-count = VO
/// dropped because rendering missed the frame deadline)
/// include startup/seek hiccups, so the rate over the last
/// minute is the honest health signal.
final _dropSamples = <(DateTime, double)>[];
final _decoderDropSamples = <(DateTime, double)>[];
final _renderDropSamples = <(DateTime, double)>[];

void noteDropSample(double totalDrops, [List<(DateTime, double)>? into]) {
  final samples = into ?? _dropSamples;
  final now = DateTime.now();
  // Counter reset (new stream) restarts the window.
  if (samples.isNotEmpty && totalDrops < samples.last.$2) {
    samples.clear();
  }
  samples.add((now, totalDrops));
  samples.removeWhere(
    (s) => now.difference(s.$1) > const Duration(seconds: 60),
  );
}

/// Drops per minute over the sample window. Pure for tests.
double? dropRatePerMinute(List<(DateTime, double)> samples) {
  if (samples.length < 3) return null;
  final first = samples.first;
  final last = samples.last;
  final seconds = last.$1.difference(first.$1).inMilliseconds / 1000;
  // 20 s minimum: a 10 s window extrapolates startup/seek
  // drop bursts to hundreds per minute (Jason 1.1.84:
  // 00:10 显示丢帧458/分钟), convicting a stream that may
  // already have settled. Cumulative total still shows.
  if (seconds < 20) return null;
  final rate = (last.$2 - first.$2) / seconds * 60;
  return rate < 0 ? null : rate;
}
