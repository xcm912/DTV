import 'package:echotv/services/hdr_format.dart';
import 'package:echotv/services/playback_info.dart';
import 'package:echotv/services/playback_tuning.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('release-name detection', () {
    test('DV profiles from common release tags', () {
      expect(detectHdrFromName('Movie.2024.2160p.DV.P7.HDR10.mkv').dvProfile, 7);
      expect(detectHdrFromName('Movie DV P5 WEB-DL.mp4').dvProfile, 5);
      expect(detectHdrFromName('Movie.Dolby.Vision.P8.1.mkv').dvProfile, 8);
      expect(detectHdrFromName('Movie dvhe.05.06.mp4').dvProfile, 5);
      expect(detectHdrFromName('Movie.DoVi.HDR.mkv').format,
          HdrFormat.dolbyVision);
      expect(detectHdrFromName('Movie.2160p.DV.mkv').format,
          HdrFormat.dolbyVision);
    });

    test('HDR10+, HDR10, HLG and bare HDR', () {
      expect(detectHdrFromName('Movie.HDR10+.mkv').format, HdrFormat.hdr10Plus);
      expect(detectHdrFromName('Movie HDR10Plus.mkv').format,
          HdrFormat.hdr10Plus);
      expect(detectHdrFromName('Movie.HDR10.mkv').format, HdrFormat.hdr10);
      expect(detectHdrFromName('Movie.HDR.mkv').format, HdrFormat.hdr10);
      expect(detectHdrFromName('Show.HLG.2160p.ts').format, HdrFormat.hlg);
    });

    test('no false positives inside words', () {
      expect(detectHdrFromName('Dvdrip.Movie.1080p.mkv').format,
          HdrFormat.unknown);
      expect(detectHdrFromName('普通电影 1080p.mp4').format, HdrFormat.unknown);
      expect(detectHdrFromName('').format, HdrFormat.unknown);
    });
  });

  group('mpv property detection', () {
    test('DV profile property wins', () {
      final info = detectHdrFromMpvValues({
        'video-params/dolby-vision-profile': '7',
        'video-params/gamma': 'pq',
      });
      expect(info.tag, 'DV P7');
    });

    test('PQ is HDR10, HLG is HLG, known SDR transfer wins over name', () {
      expect(
        detectHdrFromMpvValues({'video-params/gamma': 'pq'}).format,
        HdrFormat.hdr10,
      );
      expect(
        detectHdrFromMpvValues({'video-params/gamma': 'hlg'}).format,
        HdrFormat.hlg,
      );
      expect(
        detectHdrFromMpvValues(
          {'video-params/gamma': 'bt.1886'},
          nameHint: const HdrInfo(HdrFormat.hdr10),
        ).format,
        HdrFormat.sdr,
      );
    });

    test('PQ plus name hint keeps DV / HDR10+ identity', () {
      expect(
        detectHdrFromMpvValues(
          {'video-params/gamma': 'pq'},
          nameHint: const HdrInfo(HdrFormat.dolbyVision, dvProfile: 8),
        ).tag,
        'DV P8',
      );
      expect(
        detectHdrFromMpvValues(
          {'video-params/gamma': 'pq'},
          nameHint: const HdrInfo(HdrFormat.hdr10Plus),
        ).format,
        HdrFormat.hdr10Plus,
      );
    });
  });

  test('support label states native vs downgrade honestly', () {
    const p7 = HdrInfo(HdrFormat.dolbyVision, dvProfile: 7);
    expect(p7.supportLabel(HdrKernel.iosSystem), contains('原生'));
    expect(p7.supportLabel(HdrKernel.mpv), contains('退化 HDR10'));
    const p5 = HdrInfo(HdrFormat.dolbyVision, dvProfile: 5);
    expect(p5.supportLabel(HdrKernel.mpv), contains('颜色可能异常'));
    expect(const HdrInfo(HdrFormat.sdr).supportLabel(HdrKernel.mpv),
        contains('SDR'));
  });

  test('info panel HDR row and summary tag', () {
    HdrPlaybackState.detected =
        const HdrInfo(HdrFormat.dolbyVision, dvProfile: 7);
    HdrPlaybackState.kernel = HdrKernel.iosSystem;
    addTearDown(HdrPlaybackState.reset);
    const system = PlaybackInfo({'height': '2160'});
    expect(system.summary, contains('DV P7'));
    expect(system.details['HDR格式'], contains('系统内核原生'));
    const mpv = PlaybackInfo({
      'hwdec-current': 'videotoolbox',
      'height': '2160',
      'video-params/gamma': 'pq',
      'video-params/dolby-vision-profile': '7',
    });
    expect(mpv.details['HDR格式'], contains('退化 HDR10'));
    HdrPlaybackState.reset();
    const sdr = PlaybackInfo({
      'hwdec-current': 'd3d11va',
      'video-params/gamma': 'bt.1886',
    });
    expect(sdr.details['HDR格式'], contains('SDR'));
    expect(sdr.summary, isNot(contains('SDR')));
  });

  test('HDR tone mapping pinned, SDR untouched, no fake expansion', () {
    for (final platform in [
      MpvPlatform.windows,
      MpvPlatform.ios,
      MpvPlatform.android,
    ]) {
      final props = mpvPlaybackProperties(isLive: false, platform: platform);
      expect(props['tone-mapping'], 'bt.2390');
      expect(props['target-peak'], '203');
      expect(props['inverse-tone-mapping'], 'no');
    }
    // Live HLG gets the same mapping; nothing SDR-expanding.
    expect(mpvPlaybackProperties(isLive: true)['tone-mapping'], 'bt.2390');
  });
}
