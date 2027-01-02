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
/// - Conditional profile groups from a desktop mpv.conf (deband,
///   4K60 light mode) cannot be expressed as plain properties;
///   the resolution/fps-aware branches below cover the 4K60 case.
/// - HDR: the embedded VO renders into an SDR Flutter texture
///   (no HDR passthrough — that needs gpu-next, which the
///   render API cannot host), so HDR sources are tone-mapped.
///   The properties below pin that mapping to the BT.2390
///   curve at the BT.2408 SDR reference peak instead of
///   libmpv's dimmer defaults; they only engage for PQ/HLG
///   sources, SDR content is untouched (inverse tone mapping
///   stays off — no fake SDR-to-HDR expansion).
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
  int minForwardMb = 0,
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
  // Creation-time tuning runs before the track opens, so the
  // dimensions are unknown (0x0): size the packet cache for
  // UHD there. The old creation default (96 MiB mobile) was
  // the cushion the first 4K buffering actually ran on until
  // the widget retuned after initialize — and a demuxer that
  // starts starved keeps saw-toothing (Jason: 播几分钟卡一下).
  // The cache only fills as bytes arrive, so a small file
  // never allocates the UHD budget.
  final cacheUhd = uhd || (width == 0 && height == 0 && !isLive);
  final baseForwardMb = isWindows
      ? (cacheUhd ? 768 : 256)
      : (cacheUhd ? 192 : 96);
  final capForwardMb = isWindows ? 1024 : 256;
  final bitrateForwardMb = bitrate > 0
      ? (bitrate / 8 * 45 / 1048576).ceil()
      : 0;
  var forwardMb = bitrateForwardMb > baseForwardMb
      ? (bitrateForwardMb > capForwardMb ? capForwardMb : bitrateForwardMb)
      : baseForwardMb;
  // Retune after initialize must never shrink the packet cache
  // below the creation budget: shrinking evicts already-cached
  // packets right when playback starts (1080p collection
  // streams were created at the UHD budget, then cut).
  if (forwardMb < minForwardMb) forwardMb = minForwardMb;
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
    'framedrop': cacheUhd && !isLive ? 'decoder+vo' : 'vo',
    // Never let hwdec refuse a codec the hardware can do:
    // AV1/HEVC 10-bit fall back to software silently when the
    // codec is missing from this list on some libmpv builds.
    'hwdec-codecs': 'h264,hevc,vp8,vp9,av1,mpeg2video,mpeg4,mjpeg',
    if (cacheUhd && !isLive) ...{
      // Per-frame HDR peak detection is a full-frame GPU pass
      // every frame; on integrated graphics it alone can eat
      // the 4K frame budget. Static metadata tone mapping is
      // visually near-identical for film content.
      'hdr-compute-peak': 'no',
    },
    // HDR tone mapping into the SDR texture (1.1.64,对标
    // SenPlayer HDR 管线中不动架构可做的部分): BT.2390 is
    // the standard film roll-off (the old gpu VO default,
    // pinned so libmpv upgrades cannot silently change the
    // look); target-peak 203 is the BT.2408 SDR reference
    // white — the historical 100-nit assumption is why HDR
    // looked dim/grey on SDR screens. gamut-mapping-mode
    // and hdr-reference-white only exist on gpu-next builds;
    // on the embedded gpu VO setting them fails and the
    // apply loop tolerates it per property, so a future
    // media_kit with libplacebo picks them up for free.
    // None of these touch SDR sources.
    'tone-mapping': 'bt.2390',
    'target-peak': '203',
    'gamut-mapping-mode': 'perceptual',
    'hdr-reference-white': '203',
    'inverse-tone-mapping': 'no',
    'hr-seek': 'yes',
    'hr-seek-framedrop': 'yes',
    // Software-decode fallback threading (Hi10P / unsupported profiles);
    // 4K software decode needs the wider thread pool Arcane's tuned
    // mpv.conf hints at, smaller sources start faster with 4.
    // 0 = one thread per core; a fixed 8 underuses many-core
    // desktops and oversubscribes small TV boxes alike.
    'vd-lavc-threads': cacheUhd ? '0' : '4',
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
      // Bilinear everywhere on Windows too (1.1.61): the
      // spline36/mitchell/sigmoid stack cost more GPU than
      // the frame budget on integrated graphics for the
      // 1080p collection streams Jason watches most, showing
      // up as VO frame drops; sharpness loss is marginal.
      'scale': 'bilinear',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
      'sigmoid-upscaling': 'no',
      'correct-downscaling': 'no',
      'linear-downscaling': 'no',
    } else ...{
      // iOS/Android: efficient scalers, battery over marginal
      // sharpness. Android TV boxes render MPV through the
      // Flutter texture at source size (setSize is a no-op
      // there) with mediacodec copy-back, unlike OK影视/FongMi
      // whose Exo/IJK/MPV cores draw to a native SurfaceView
      // overlay — so every extra VO pass (deband, sigmoid,
      // correct/linear downscaling, dither) is frame budget
      // the box does not have (Jason 1.1.84: 缓冲36s 仍丢帧
      // 458/分钟, 1596P). Windows already shed these (1.1.61);
      // Android/iOS now match.
      'scale': 'bilinear',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
      'deband': 'no',
      'correct-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'linear-downscaling': 'no',
      'dither-depth': 'no',
      'temporal-dither': 'no',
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
      // High-bitrate sources need a deeper resume cushion or
      // pause/resume/drop cycles; low-bitrate (collection,
      // 139 transcode) resumes fast.
      'cache-pause-wait': bitrate > 25000000
          ? '5'
          : cacheUhd
          ? '3'
          : '1',
      // Android TV: cap readahead at 20 s. A 60 s readahead
      // keeps the Dart relay (12-way segment downloads +
      // cache copies) churning against the same weak CPU/GPU
      // that must composite every frame, so the cushion was
      // full (36 s) while VO frames dropped (Jason 1.1.84).
      // 45 s cache / 20 s readahead still rides out drive
      // hiccups; Windows/iOS keep the deep cushion.
      'cache-secs': platform == MpvPlatform.android
          ? '45'
          : cacheUhd
          ? '120'
          : '60',
      'demuxer-readahead-secs': platform == MpvPlatform.android
          ? '20'
          : cacheUhd
          ? '60'
          : '30',
      // A deeper audio queue rides out network jitter without
      // the audio/video drift a starved 0.2s default produces.
      'audio-buffer': '0.5',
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

/// Bili音乐 audio (relay URL, or the direct bilivideo CDN
/// .m4s upstream bili-music plays). It must NOT get the VOD
/// video tuning, and it must not get custom audio tuning
/// either: upstream runs a plain media_kit Player() on mpv
/// defaults and plays smoothly, while DTV's custom cache set
/// is one of the variables in 播几秒就停 (Jason 1.1.78,
/// phone + iPad). Detection is bili-specific (loopback relay
/// or bilivideo/akamaized .m4s) so collection/WebDAV/live
/// URLs never match — the collection path is frozen.
bool isBiliAudioRelayUrl(Uri? uri) {
  if (uri == null) return false;
  final path = uri.path.toLowerCase();
  if (!path.endsWith('.m4s')) return false;
  final host = uri.host.toLowerCase();
  return host == '127.0.0.1' ||
      host.endsWith('.bilivideo.com') ||
      host.endsWith('.akamaized.net');
}

/// Upstream defaults, plus a demuxer cache cap: mpv's default
/// forward cache (150 MiB) is sized for video; for a few
/// minutes of audio on a phone it only invites jetsam kills
/// (Jason 1.1.87: 放了几分钟后闪退). 32 MiB forward / 8 MiB
/// back is still minutes of audio cushion.
Map<String, String> mpvAudioProperties() => const {
  'demuxer-max-bytes': '${32 * 1024 * 1024}',
  'demuxer-max-back-bytes': '${8 * 1024 * 1024}',
  'cache-secs': '30',
};

Future<void> applyMpvAudioProperties(
  Future<void> Function(String, String) setProperty,
) async {
  for (final entry in mpvAudioProperties().entries) {
    try {
      await setProperty(entry.key, entry.value);
    } catch (error) {
      debugPrint('Audio option ${entry.key} unavailable: $error');
    }
  }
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
  int minForwardMb = 0,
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
    minForwardMb: minForwardMb,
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
      // Creation applied the unknown-size (UHD) budget; the
      // retune may raise it for bitrate but never shrink it.
      minForwardMb: platform == MpvPlatform.windows ? 768 : 192,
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
  if (sourceWidth <= 0 ||
      sourceHeight <= 0 ||
      displayWidth <= 0 ||
      displayHeight <= 0) {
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

/// What the render texture is actually doing right now, for
/// the playback-info panel (Jason asked whether 4K gets
/// downgraded: 2160p is 4K, but the panel must show source
/// vs rendered size so he can see it). Written by the capped
/// media_kit view whenever it applies or lifts the texture
/// cap; null when no cap is in force (rendering at source
/// size) or no media_kit surface is mounted (ExoPlayer /
/// AVFoundation render at display size natively).
class RenderTextureState {
  static ({int width, int height, int sourceWidth, int sourceHeight})? applied;
}
