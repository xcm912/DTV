import 'package:echotv/services/playback_tuning.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('optional mpv settings cannot prevent a supported video from playing', () async {
    final applied = <String>[];
    await applyMpvPlaybackProperties((name, value) async {
      applied.add(name);
      if (name == 'framedrop') throw UnsupportedError('older libmpv');
    }, isLive: false, platform: MpvPlatform.windows);
    expect(applied, contains('demuxer-readahead-secs'));
    expect(applied.last, 'audio-buffer');
  });

  test('VOD buffers compressed packets and live playback avoids extra latency', () {
    final vod = mpvPlaybackProperties(isLive: false);
    final live = mpvPlaybackProperties(isLive: true);
    expect(vod['demuxer-max-bytes'], '${128 * 1024 * 1024}');
    expect(vod['video-sync'], 'audio');
    expect(vod['framedrop'], 'vo');
    expect(live['framedrop'], 'vo');
    // Live explicitly sheds the VOD cache set applied at creation.
    expect(live['cache-pause'], 'no');
    expect(live['cache-secs'], '10');
  });

  test('UHD buffer is bounded and high-fps desktop tuning leaves mobile and live alone', () {
    final uhd = mpvPlaybackProperties(isLive: false, desktop: true,
      width: 3840, height: 2160, fps: 59.94);
    expect(uhd['demuxer-max-bytes'], '${768 * 1024 * 1024}');
    expect(uhd['vd-lavc-threads'], '0');
    expect(uhd['cache-pause-wait'], '3');
    expect(uhd['audio-buffer'], '1.0');
    expect(uhd['cache-secs'], '120');
    expect(uhd['demuxer-readahead-secs'], '60');
    expect(uhd['interpolation'], 'no');
    expect(uhd, isNot(contains('hwdec'))); // VideoController owns fallback.
    final movie = mpvPlaybackProperties(isLive: false, desktop: true,
      width: 3840, height: 2160, fps: 24);
    expect(movie['scale'], 'bilinear'); // 4K downscale cost at any fps
    // The bilinear light mode is only for non-live desktop UHD >= 50fps.
    expect(mpvPlaybackProperties(isLive: true, desktop: true, width: 3840, fps: 60)['scale'],
        'spline36');
    expect(mpvPlaybackProperties(isLive: false, desktop: true, width: 1920, height: 1080, fps: 60)['scale'],
        'spline36');
    expect(uhd['scale'], 'bilinear');
  });

  test('windows and ios tuning carries mpv quality options, other platforms gated', () async {
    final win = mpvPlaybackProperties(isLive: false, platform: MpvPlatform.windows);
    expect(win['scale'], 'spline36');
    expect(win['hr-seek'], 'yes');
    expect(win['demuxer-max-bytes'], '${256 * 1024 * 1024}');
    expect(win['slang'], contains('zh'));
    expect(win, isNot(contains('vo')));
    expect(win, isNot(contains('hwdec')));
    final ios = mpvPlaybackProperties(isLive: false, platform: MpvPlatform.ios);
    expect(ios['scale'], 'bilinear');
    expect(ios['demuxer-max-bytes'], '${128 * 1024 * 1024}');
    final live = mpvPlaybackProperties(isLive: true, platform: MpvPlatform.windows);
    expect(live['cache-pause'], 'no');

    var calls = 0;
    await applyMpvPlaybackProperties((_, __) async => calls++,
        isLive: false, platform: MpvPlatform.other);
    expect(calls, 0);
  });

  test('native buffering targets the selected controller and tolerates missing platform support', () async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('dtv/iduanju_device');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async { calls.add(call); return null; });
    await tuneIosSystemPlayback(42);
    expect(calls.single.method, 'configurePlayback');
    expect(calls.single.arguments, {'player': 42});
    messenger.setMockMethodCallHandler(channel, null);
    await tuneIosSystemPlayback(43);
  });
}
