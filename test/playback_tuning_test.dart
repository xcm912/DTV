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
    // Unknown dimensions = creation time: UHD-sized cushion
    // so the first 4K buffering is not starved (1.1.61).
    expect(vod['demuxer-max-bytes'], '${192 * 1024 * 1024}');
    expect(vod['video-sync'], 'audio');
    // Creation (unknown size) assumes UHD for framedrop/cache
    // too, not just bytes (1.1.62); retune corrects for 1080p.
    expect(vod['framedrop'], 'decoder+vo');
    expect(vod['cache-secs'], '120');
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
    expect(uhd['audio-buffer'], '0.5'); // 1.1.62: smaller queue, less drop-chasing on recovery
    expect(uhd['cache-secs'], '120');
    expect(uhd['demuxer-readahead-secs'], '60');
    expect(uhd['interpolation'], 'no');
    expect(uhd, isNot(contains('hwdec'))); // VideoController owns fallback.
    final movie = mpvPlaybackProperties(isLive: false, desktop: true,
      width: 3840, height: 2160, fps: 24);
    expect(movie['scale'], 'bilinear'); // 4K downscale cost at any fps
    // The bilinear light mode is only for non-live desktop UHD >= 50fps.
    expect(mpvPlaybackProperties(isLive: true, desktop: true, width: 3840, fps: 60)['scale'],
        'bilinear');
    expect(mpvPlaybackProperties(isLive: false, desktop: true, width: 1920, height: 1080, fps: 60)['scale'],
        'bilinear');
    expect(uhd['scale'], 'bilinear');
    expect(uhd['framedrop'], 'decoder+vo');
    expect(uhd['hdr-compute-peak'], 'no');
    expect(uhd['hwdec-codecs'], contains('av1'));
    // Cache follows bitrate: 80 Mbps needs ~430 MB for 45 s,
    // above the mobile cap, bounded at 256 MB there (1.1.59
    // jetsam budget) and honoured on Windows.
    final remuxIos = mpvPlaybackProperties(isLive: false,
      platform: MpvPlatform.ios, width: 3840, height: 2160,
      bitrate: 80000000);
    expect(remuxIos['demuxer-max-bytes'], '${256 * 1024 * 1024}');
    final remuxWin = mpvPlaybackProperties(isLive: false,
      platform: MpvPlatform.windows, width: 3840, height: 2160,
      bitrate: 80000000);
    expect(int.parse(remuxWin['demuxer-max-bytes']!),
        greaterThan(384 * 1024 * 1024));
    // Known small source + low bitrate keeps the small base.
    expect(mpvPlaybackProperties(isLive: false,
        platform: MpvPlatform.ios, width: 1280, height: 720,
        bitrate: 5000000)['demuxer-max-bytes'],
        '${96 * 1024 * 1024}');
  });

  test('render texture caps to display size, preserving aspect', () {
    expect(cappedRenderSize(sourceWidth: 3840, sourceHeight: 2160,
        displayWidth: 1920, displayHeight: 1080),
        (width: 1920, height: 1080));
    expect(cappedRenderSize(sourceWidth: 3840, sourceHeight: 1600,
        displayWidth: 1920, displayHeight: 1080),
        (width: 1920, height: 800));
    // Source already fits: no cap, no quality loss.
    expect(cappedRenderSize(sourceWidth: 1920, sourceHeight: 1080,
        displayWidth: 3840, displayHeight: 2160), isNull);
    expect(cappedRenderSize(sourceWidth: 0, sourceHeight: 0,
        displayWidth: 1920, displayHeight: 1080), isNull);
  });

  test('windows and ios tuning carries mpv quality options, other platforms gated', () async {
    final win = mpvPlaybackProperties(isLive: false, platform: MpvPlatform.windows);
    expect(win['scale'], 'bilinear');
    expect(win['hr-seek'], 'yes');
    expect(win['demuxer-max-bytes'], '${768 * 1024 * 1024}');
    expect(win['slang'], contains('zh'));
    expect(win, isNot(contains('vo')));
    expect(win, isNot(contains('hwdec')));
    final ios = mpvPlaybackProperties(isLive: false, platform: MpvPlatform.ios);
    expect(ios['scale'], 'bilinear');
    expect(ios['demuxer-max-bytes'], '${192 * 1024 * 1024}');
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

  test('retune never shrinks demuxer cache below creation budget', () {
    final retuned = mpvPlaybackProperties(
      isLive: false, width: 1920, height: 1080,
      platform: MpvPlatform.windows, minForwardMb: 768,
    );
    expect(retuned['demuxer-max-bytes'], '${768 * 1024 * 1024}');
    expect(retuned['framedrop'], 'vo');
    final highBitrate = mpvPlaybackProperties(
      isLive: false, width: 3840, height: 2160, bitrate: 80000000,
      platform: MpvPlatform.ios,
    );
    expect(highBitrate['cache-pause-wait'], '5');
  });

  test('android TV MPV sheds VO passes and readahead churn (1.1.84)', () {
    final android = mpvPlaybackProperties(
      isLive: false, platform: MpvPlatform.android,
      width: 2848, height: 1596, fps: 24,
    );
    // Texture-rendered on a weak TV GPU: no deband/sigmoid/
    // correct-downscaling/dither passes, bilinear only.
    expect(android['scale'], 'bilinear');
    expect(android['deband'], 'no');
    expect(android['correct-downscaling'], 'no');
    expect(android['sigmoid-upscaling'], 'no');
    expect(android['linear-downscaling'], 'no');
    expect(android['temporal-dither'], 'no');
    // Relay readahead capped so segment downloads stop
    // competing with frame compositing; cushion stays deep.
    expect(android['cache-secs'], '45');
    expect(android['demuxer-readahead-secs'], '20');
    // Windows/iOS keep the deep cushion unchanged.
    final ios = mpvPlaybackProperties(
      isLive: false, platform: MpvPlatform.ios,
      width: 3840, height: 2160,
    );
    expect(ios['cache-secs'], '120');
    expect(ios['demuxer-readahead-secs'], '60');
    final win = mpvPlaybackProperties(
      isLive: false, platform: MpvPlatform.windows,
      width: 3840, height: 2160,
    );
    expect(win['cache-secs'], '120');
    // Live Android unchanged.
    final live = mpvPlaybackProperties(
      isLive: true, platform: MpvPlatform.android,
    );
    expect(live['cache-secs'], '10');
    expect(live['demuxer-readahead-secs'], '5');
  });

  test('bili audio detection matches relay and CDN m4s only', () {
    // Relay + direct CDN (upstream alignment 1.1.79).
    expect(
      isBiliAudioRelayUrl(Uri.parse('http://127.0.0.1:9/tok/a-30280.m4s')),
      isTrue,
    );
    expect(
      isBiliAudioRelayUrl(
        Uri.parse('https://upos-sz-mirrorcosov.bilivideo.com/x/a.m4s?e=1'),
      ),
      isTrue,
    );
    expect(
      isBiliAudioRelayUrl(
        Uri.parse('https://upos-hz-mirrorakam.akamaized.net/x/a.m4s'),
      ),
      isTrue,
    );
    // Collection / WebDAV / live URLs must never match: the
    // collection path is frozen and keeps VOD tuning.
    expect(
      isBiliAudioRelayUrl(Uri.parse('https://cdn.example.com/movie/index.m3u8')),
      isFalse,
    );
    expect(
      isBiliAudioRelayUrl(Uri.parse('http://127.0.0.1:9/dav/movie.mp4')),
      isFalse,
    );
    expect(
      isBiliAudioRelayUrl(Uri.parse('https://example.com/a.m4s')),
      isFalse,
    );
    expect(isBiliAudioRelayUrl(null), isFalse);
    // Audio keeps mpv defaults except a demuxer cache cap so
    // long playback cannot balloon memory (Jason 1.1.87).
    final audio = mpvAudioProperties();
    expect(audio['demuxer-max-bytes'], '${32 * 1024 * 1024}');
    expect(audio.containsKey('cache-pause'), isFalse);
  });
}
