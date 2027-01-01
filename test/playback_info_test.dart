import 'package:echotv/services/playback_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('information reports actual decoder and fractional source frame rate', () async {
    final info = await readPlaybackInfo((name) async => {
      'hwdec-current': 'd3d11va', 'video-format': 'hevc',
      'width': '3840', 'height': '2160', 'container-fps': '59.94',
      'video-bitrate': '24500000', 'estimated-vf-fps': '59.91',
    }[name] ?? (throw UnsupportedError(name)));
    expect(info.summary, 'HW  HEVC  4K 2160P  59.94FPS  24.5Mbps');
    expect(info.details['解码方式'], '硬件解码 · d3d11va');
    expect(info.details['源分辨率'], '3840 × 2160（4K）');
    expect(info.details['渲染丢帧'], '暂不可用');
  });

  test('current mpv packet bitrate is used when the legacy property is absent', () async {
    final info = await readPlaybackInfo((name) async {
      if (name == 'packet-video-bitrate') return '10100000';
      throw UnsupportedError(name);
    });
    expect(info.summary, '10.1Mbps');
    expect(info.details['视频码率（估算）'], '10.10 Mbps');
  });

  test('unknown current bitrate falls back to known track metadata', () {
    const info = PlaybackInfo({'packet-video-bitrate': '0', 'track-video-bitrate': '8000000'});
    expect(info.summary, '8.0Mbps');
  });

  test('buffer, drops and verdict locate 4K stutter', () {
    const starved = PlaybackInfo({
      'hwdec-current': 'd3d11va', 'video-format': 'hevc',
      'height': '2160', 'demuxer-cache-duration': '0.4',
      'frame-drop-count': '120',
    });
    expect(starved.summary, contains('缓冲0.4s'));
    expect(starved.summary, contains('丢帧累计120'));
    expect(starved.details['卡顿判断'], contains('供数不足'));
    const soft = PlaybackInfo({
      'hwdec-current': 'no', 'demuxer-cache-duration': '30',
      'decoder-frame-drop-count': '900', 'frame-drop-count': '10',
    });
    expect(soft.details['卡顿判断'], contains('软件解码'));
    const smooth = PlaybackInfo({
      'hwdec-current': 'videotoolbox', 'demuxer-cache-duration': '25',
      'decoder-frame-drop-count': '0', 'frame-drop-count': '0',
    });
    expect(smooth.details['卡顿判断'], contains('流畅'));
    expect(smooth.details['缓冲时长'], '25.0 秒');
  });

  test('clarity source, render size and buffer trend are explicit', () {
    const original = PlaybackInfo({
      'width': '3840', 'height': '2160',
      'render-width': '2732', 'render-height': '1536',
      'drive-label': '百度网盘', 'supply-mbps': '72.5',
      'demuxer-cache-duration': '10', 'buffer-trend': '-0.8',
      'decoder-frame-drop-count': '0', 'frame-drop-count': '0',
    });
    expect(original.details['实际渲染'], contains('2732 × 1536'));
    expect(original.details['清晰度来源'], contains('百度网盘 原文件直传'));
    expect(original.details['中转供数'], contains('72.5 Mbps'));
    expect(original.details['卡顿判断'], contains('供数低于码率'));
    const transcoded = PlaybackInfo({
      'width': '1920', 'height': '1080',
      'hls-variant': '1920x1080 · 3.0 Mbps（转码共 4 档，已选最高档）',
      'drive-label': '移动云盘',
    });
    expect(transcoded.details['清晰度来源'], contains('网盘转码流'));
    expect(transcoded.details['转码档位'], contains('最高档'));
    // Trend needs a real window; short history says nothing.
    final t0 = DateTime(2026, 12, 30);
    expect(bufferTrendPerSecond([(t0, 30), (t0.add(const Duration(seconds: 5)), 20)]),
        isNull);
    expect(
      bufferTrendPerSecond([
        (t0, 30),
        (t0.add(const Duration(seconds: 30)), 15),
        (t0.add(const Duration(seconds: 60)), 0),
      ]),
      closeTo(-0.5, 0.01),
    );
  });

  test('drop rate separates occasional hiccups from sustained drops', () {
    const occasional = PlaybackInfo({
      'hwdec-current': 'videotoolbox', 'container-fps': '25',
      'decoder-frame-drop-count': '2', 'frame-drop-count': '3',
      'demuxer-cache-duration': '20', 'drop-rate-per-minute': '1.5',
    });
    expect(occasional.summary, isNot(contains('丢帧')));
    expect(occasional.details['渲染丢帧'], contains('偶发属正常'));
    expect(occasional.details['卡顿判断'], contains('速率正常'));
    const sustained = PlaybackInfo({
      'hwdec-current': 'videotoolbox', 'container-fps': '25',
      'decoder-frame-drop-count': '10', 'frame-drop-count': '400',
      'demuxer-cache-duration': '20', 'drop-rate-per-minute': '120',
      'decoder-frame-drop-count-rate-per-minute': '2',
      'frame-drop-count-rate-per-minute': '118',
    });
    expect(sustained.summary, contains('丢帧120/分钟（累计410）'));
    // Per-counter rate: render row shows its own 118, not merged.
    expect(sustained.details['渲染丢帧'], contains('118.0/分钟'));
    expect(sustained.details['解码丢帧'], contains('2.0/分钟'));
    expect(sustained.details['卡顿判断'], contains('渲染跟不上'));
    // Cumulative-only (Jason: 丢帧38) must not convict.
    const cumulativeOnly = PlaybackInfo({
      'hwdec-current': 'videotoolbox', 'container-fps': '24',
      'decoder-frame-drop-count': '20', 'frame-drop-count': '18',
      'demuxer-cache-duration': '20',
    });
    expect(cumulativeOnly.summary, contains('丢帧累计38'));
    expect(cumulativeOnly.details['卡顿判断'], contains('采样中'));
    final t0 = DateTime(2026, 12, 30);
    expect(dropRatePerMinute([(t0, 0), (t0.add(const Duration(seconds: 30)), 30),
        (t0.add(const Duration(seconds: 60)), 60)]), closeTo(60, 0.01));
    // 10 s startup burst must not extrapolate to 458/min
    // (Jason 1.1.84 screenshot at 00:10).
    expect(dropRatePerMinute([(t0, 0), (t0.add(const Duration(seconds: 5)), 40),
        (t0.add(const Duration(seconds: 10)), 76)]), isNull);
    // Near-zero packet bitrate estimator hides instead of
    // printing 0.0Mbps beside a healthy cushion.
    const warming = PlaybackInfo({
      'hwdec-current': 'mediacodec-copy', 'video-format': 'h264',
      'height': '1596', 'container-fps': '24',
      'packet-video-bitrate': '1200',
      'demuxer-cache-duration': '36',
    });
    expect(warming.summary, contains('缓冲36s'));
    expect(warming.summary, isNot(contains('0.0Mbps')));
  });

  test('software fallback and unavailable metadata never claim hardware or zero bitrate', () async {
    final info = await readPlaybackInfo((name) async {
      if (name == 'hwdec-current') return 'no';
      if (name == 'container-fps') return 'nan';
      if (name == 'video-bitrate') return '0';
      throw UnsupportedError(name);
    });
    expect(info.summary, 'SW');
    expect(info.details['解码方式'], '软件解码');
    expect(info.details['源帧率'], '暂不可用');
    expect(info.details['视频码率（估算）'], '暂不可用');
  });
}
