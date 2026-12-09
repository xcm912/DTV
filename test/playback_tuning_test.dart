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
    expect(vod['framedrop'], 'decoder+vo');
    expect(live['framedrop'], 'vo');
    expect(live, isNot(contains('cache-secs')));
    expect(live, isNot(contains('demuxer-readahead-secs')));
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
