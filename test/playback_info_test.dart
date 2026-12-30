import 'package:echotv/services/playback_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('information reports actual decoder and fractional source frame rate', () async {
    final info = await readPlaybackInfo((name) async => {
      'hwdec-current': 'd3d11va', 'video-format': 'hevc',
      'width': '3840', 'height': '2160', 'container-fps': '59.94',
      'video-bitrate': '24500000', 'estimated-vf-fps': '59.91',
    }[name] ?? (throw UnsupportedError(name)));
    expect(info.summary, 'HW  HEVC  2160P  59.94FPS  24.5Mbps');
    expect(info.details['解码方式'], '硬件解码 · d3d11va');
    expect(info.details['分辨率'], '3840 × 2160');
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
    expect(starved.summary, contains('丢帧120'));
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
