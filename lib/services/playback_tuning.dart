import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

enum IosPlaybackEngine {
  automatic('自动选择'),
  system('系统播放器'),
  compatibility('高兼容播放器');

  const IosPlaybackEngine(this.label);
  final String label;
}

/// Platforms that run the libmpv (media_kit) backend in DTV.
///
/// Android plays through ExoPlayer by default and only receives mpv
/// properties when the user explicitly selects the MPV kernel in
/// 设置 → 播放器设置; the TV remote path is untouched either way.
enum MpvPlatform { windows, ios, android, other }

MpvPlatform get currentMpvPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.windows => MpvPlatform.windows,
  TargetPlatform.iOS => MpvPlatform.ios,
  TargetPlatform.android => MpvPlatform.android,
  _ => MpvPlatform.other,
};

/// Central mpv tuning for the Windows / iOS libmpv backend.
///
/// Parameter choices follow the same public mpv options a tuned desktop
/// mpv.conf would use (hardware decode fallback, network cache, precise
/// seek, scaler quality, subtitle handling), adapted to media_kit's
/// embedded texture rendering:
/// - `vo` / `gpu-api` are owned by media_kit_video (embedded `gpu` VO);
///   desktop values such as `gpu-next` + `d3d11` would break texture
///   embedding, so they are deliberately not set here.
/// - `hwdec` is owned by media_kit_video's VideoController (`auto`, which
///   resolves to d3d11va on Windows and videotoolbox on iOS with software
///   fallback); overriding it after creation can break that fallback.
/// - Conditional profile groups from a desktop mpv.conf (HDR tone mapping,
///   deband, 4K60 light mode) cannot be expressed as plain properties;
///   the resolution/fps-aware branches below cover the 4K60 case, and HDR
///   output is left to libmpv defaults under the embedded VO.
///
/// Compressed packet limits, not decoded 4K frame allocations.
Map<String, String> mpvPlaybackProperties({
  required bool isLive,
  int width = 0,
  int height = 0,
  double fps = 0,
  double bitrate = 0,
  bool desktop = false,
  MpvPlatform platform = MpvPlatform.other,
}) {
  final isWindows = platform == MpvPlatform.windows || desktop;
  final uhd = width >= 3800 || height >= 2100;
  final uhdHighFps = isWindows && !isLive && uhd && fps >= 50;
  // Forward packet cache sized by bitrate, not just resolution:
  // 45 s of cushion at the stream's own rate (an 80 Mbps 4K
  // remux needs ~450 MB; the old fixed 768 MB was fine on
  // Windows but the 256 MB iOS/Android cap held only ~25 s and
  // any drive hiccup longer than that stalled playback).
  // Bounded so a small device never tries to cache a whole film.
  // Mobile caps lowered 1.1.59: demuxer packets + segment
  // cache + decoded 4K frame pool stack against the iOS
  // jetsam limit; 384 MiB forward + 96 MiB back alone could
  // approach it on a 3-4 GB iPad. ~25 s at 80 Mbps is the
  // mobile cushion ceiling; Windows keeps the deep cache.
  final baseForwardMb = isWindows ? (uhd ? 768 : 256) : (uhd ? 192 : 96);
  final capForwardMb = isWindows ? 1024 : 256;
  final bitrateForwardMb = bitrate > 0 ? (bitrate / 8 * 45 / 1048576).ceil() : 0;
  final forwardMb = bitrateForwardMb > baseForwardMb
      ? (bitrateForwardMb > capForwardMb ? capForwardMb : bitrateForwardMb)
      : baseForwardMb;
  return {
    // Audio-master sync is the stable choice for 23.976 sources on 60 Hz
    // panels; interpolation costs more GPU than the judder it removes.
    'video-sync': 'audio',
    'interpolation': 'no',
    // UHD: also drop at the decoder. With framedrop=vo only, a
    // decoder that falls behind (4K HEVC software fallback, or
    // hwdec copy-back saturation) queues every late frame and
    // never catches up — the classic 4K judder-then-stall.
    // Smaller sources keep reference frames intact.
    'framedrop': uhd && !isLive ? 'decoder+vo' : 'vo',
    // Never let hwdec refuse a codec the hardware can do:
    // AV1/HEVC 10-bit fall back to software silently when the
    // codec is missing from this list on some libmpv builds.
    'hwdec-codecs': 'h264,hevc,vp8,vp9,av1,mpeg2video,mpeg4,mjpeg',
    if (uhd && !isLive) ...{
      // Per-frame HDR peak detection is a full-frame GPU pass
      // every frame; on integrated graphics it alone can eat
      // the 4K frame budget. Static metadata tone mapping is
      // visually near-identical for film content.
      'hdr-compute-peak': 'no',
    },
    'hr-seek': 'yes',
    'hr-seek-framedrop': 'yes',
    // Software-decode fallback threading (Hi10P / unsupported profiles);
    // 4K software decode needs the wider thread pool Arcane's tuned
    // mpv.conf hints at, smaller sources start faster with 4.
    // 0 = one thread per core; a fixed 8 underuses many-core
    // desktops and oversubscribes small TV boxes alike.
    'vd-lavc-threads': uhd ? '0' : '4',
    // Network sources: give slow CDNs time before declaring failure.
    'network-timeout': '30',
    // Subtitles: Chinese-first track preference, legacy GBK subtitle files,
    // and no VSFilter colour distortion on ASS subtitles.
    'slang': 'chs,sc,zh-Hans,zh-CN,chi,zho,zh',
    'sub-codepage': 'gb18030',
    'sub-ass-vsfilter-color-compat': 'no',
    if (uhd && isWindows && !isLive) ...{
      // Downscaling 4K with spline36/mitchell costs more GPU
      // than the frame budget on integrated graphics at any
      // fps; bilinear keeps 4K smooth, sharpness loss is minor
      // when shrinking. Hardware decode stays VideoController's.
      'scale': 'bilinear',
      'dscale': 'bilinear',
      'cscale': 'bilinear',
      'deband': 'no',
      'correct-downscaling': 'no',
      'sigmoid-upscaling': 'no',
    } else if (uhdHighFps) ...{
      // 4K60 on integrated graphics: scaler passes are the frame budget.
      // Hardware decode stays under VideoController's auto selection.
      'scale': 'bilinear',
      'dscale': 'bilinear',
      'cscale': 'bilinear',
      'deband': 'no',
      'correct-downscaling': 'no',
      'sigmoid-upscaling': 'no',
    } else if (isWindows) ...{
      // Desktop quality scalers; only engage when actually resizing.
      'scale': 'spline36',
      'cscale': 'bilinear',
      'dscale': 'mitchell',
      'sigmoid-upscaling': 'yes',
      'correct-downscaling': 'yes',
      'linear-downscaling': 'no',
    } else ...{
      // iOS: efficient scalers, battery over marginal sharpness.
      'scale': 'bilinear',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
    },
    if (!isLive) ...{
      // Forward/back packet cache: the main defence against network-source
      // stalls and seek-back reloads. Desktop gets the larger budget.
      'demuxer-max-bytes': '${forwardMb * 1024 * 1024}',
      'demuxer-max-back-bytes': '${(forwardMb ~/ 4) * 1024 * 1024}',
      'cache': 'yes',
      'cache-pause': 'yes',
      // Wait for a fuller cushion before resuming a stalled 4K
      // stream: resuming on 1s of cache just stalls again and
      // the audio clock runs ahead of the dropped video.
      'cache-pause-wait': uhd ? '3' : '1',
      'cache-secs': uhd ? '120' : '60',
      'demuxer-readahead-secs': uhd ? '60' : '30',
      // A deeper audio queue rides out network jitter without
      // the audio/video drift a starved 0.2s default produces.
      'audio-buffer': uhd ? '1.0' : '0.5',
    } else ...{
      // Explicit live values: the backends now apply the VOD
      // cache set at player creation (before loadfile, so the
      // first buffering already uses it), and the widget retunes
      // live streams here to shed the pause-wait latency.
      'cache-pause': 'no',
      'cache-secs': '10',
      'demuxer-readahead-secs': '5',
      'demuxer-max-bytes': '${64 * 1024 * 1024}',
      'demuxer-max-back-bytes': '${16 * 1024 * 1024}',
    },
  };
}

Future<void> applyMpvPlaybackProperties(
  Future<void> Function(String, String) setProperty, {
  required bool isLive,
  int width = 0,
  int height = 0,
  double fps = 0,
  double bitrate = 0,
  bool desktop = false,
  MpvPlatform? platform,
}) async {
  final effective = platform ?? currentMpvPlatform;
  // mpv tuning only touches a libmpv player: Windows / iOS always, Android
  // only when the user selected the MPV kernel. The default ExoPlayer path
  // on Android TV/phone is completely untouched.
  if (effective == MpvPlatform.other && !desktop) return;
  for (final entry in mpvPlaybackProperties(
    isLive: isLive,
    width: width,
    height: height,
    fps: fps,
    bitrate: bitrate,
    desktop: desktop,
    platform: effective,
  ).entries) {
    try {
      await setProperty(entry.key, entry.value);
    } catch (error) {
      // An older libmpv build may omit an option. Keep the playable stream.
      debugPrint('Playback option ${entry.key} unavailable: $error');
    }
  }
}

Future<void> tuneMpvPlayback(Player player, {required bool isLive}) async {
  final platform = currentMpvPlatform;
  if (platform == MpvPlatform.other) return;
  if (player.platform case final NativePlayer native) {
    final state = player.state;
    final selected = state.tracks.video
        .where((track) => track.id == state.track.video.id)
        .firstOrNull;
    final track =
        selected ??
        state.tracks.video.where((track) => track.w != null).firstOrNull;
    double fps = track?.fps ?? 0;
    if (fps <= 0) {
      try {
        fps =
            double.tryParse(
              await native
                  .getProperty('container-fps')
                  .timeout(const Duration(milliseconds: 300)),
            ) ??
            0;
      } catch (_) {}
    }
    var bitrate = (track?.bitrate ?? 0).toDouble();
    if (bitrate <= 0) {
      try {
        bitrate =
            double.tryParse(
              await native
                  .getProperty('packet-video-bitrate')
                  .timeout(const Duration(milliseconds: 300)),
            ) ??
            0;
      } catch (_) {}
    }
    await applyMpvPlaybackProperties(
      native.setProperty,
      isLive: isLive,
      width: state.videoParams.w ?? state.width ?? track?.w ?? 0,
      height: state.videoParams.h ?? state.height ?? track?.h ?? 0,
      fps: fps,
      bitrate: bitrate,
      desktop: platform == MpvPlatform.windows,
      platform: platform,
    );
  }
}

Future<void> tuneIosSystemPlayback(int playerId) async {
  try {
    await const MethodChannel('dtv/iduanju_device')
        .invokeMethod<void>('configurePlayback', {'player': playerId})
        .timeout(const Duration(seconds: 2));
  } on MissingPluginException {
    // Widget tests and older platform builds can use the default buffering.
  } catch (error) {
    debugPrint('System playback tuning unavailable: $error');
  }
}

/// Render-texture size capped to the physical display size,
/// preserving aspect. media_kit creates the texture at source
/// resolution: a 4K stream in a 1080p window still renders,
/// copies and composites 3840x2160 every frame through the
/// Flutter texture, which on integrated graphics is a frame
/// budget by itself. Capping to what the screen can show loses
/// nothing visible. Returns null when no cap is needed.
({int width, int height})? cappedRenderSize({
  required int sourceWidth,
  required int sourceHeight,
  required int displayWidth,
  required int displayHeight,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0 ||
      displayWidth <= 0 || displayHeight <= 0) {
    return null;
  }
  if (sourceWidth <= displayWidth && sourceHeight <= displayHeight) {
    return null;
  }
  final scale = (displayWidth / sourceWidth) < (displayHeight / sourceHeight)
      ? displayWidth / sourceWidth
      : displayHeight / sourceHeight;
  // Even dimensions: several hwdec/VO paths reject odd sizes.
  int even(double v) => (v.round() ~/ 2) * 2;
  final w = even(sourceWidth * scale);
  final h = even(sourceHeight * scale);
  if (w < 2 || h < 2) return null;
  return (width: w, height: h);
}
