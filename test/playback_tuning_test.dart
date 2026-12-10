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
    }, isLive: false);
    expect(applied, contains('demuxer-readahead-secs'));
    expect(applied.last, 'demuxer-readahead-secs');
  });

  test('VOD buffers compressed packets and live playback avoids extra latency', () {
    final vod = mpvPlaybackProperties(isLive: false);
    final live = mpvPlaybackProperties(isLive: true);
    expect(vod['demuxer-max-bytes'], '${128 * 1024 * 1024}');
    expect(vod['video-sync'], 'audio');
    expect(vod['framedrop'], 'vo');
    expect(live['framedrop'], 'vo');
    expect(live, isNot(contains('cache-secs')));
    expect(live, isNot(contains('demuxer-readahead-secs')));
  });

  test('UHD buffer is bounded and high-fps desktop tuning leaves mobile and live alone', () {
    final uhd = mpvPlaybackProperties(isLive: false, desktop: true,
      width: 3840, height: 2160, fps: 59.94);
    expect(uhd['demuxer-max-bytes'], '${256 * 1024 * 1024}');
    expect(uhd['interpolation'], 'no');
    expect(uhd, isNot(contains('hwdec'))); // VideoController owns fallback.
    final movie = mpvPlaybackProperties(isLive: false, desktop: true,
      width: 3840, height: 2160, fps: 24);
    expect(movie, isNot(contains('scale')));
    for (final p in [
      mpvPlaybackProperties(isLive: true, desktop: true, width: 3840, fps: 60),
      mpvPlaybackProperties(isLive: false, width: 3840, fps: 60),
      mpvPlaybackProperties(isLive: false, desktop: true, width: 1920, height: 1080, fps: 60),
    ]) {
      expect(p, isNot(contains('scale')));
    }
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
