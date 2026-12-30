/// HDR / Dolby Vision format detection and honest labelling.
///
/// Benchmarked against SenPlayer's HDR tag (2026-12-30
/// analysis): DTV cannot borrow its closed-source pipeline,
/// but it can tell Jason exactly what the source is and what
/// the current kernel does with it. Detection is pure logic
/// over two evidence sources, in precedence order:
/// 1. mpv stream properties (authoritative once playing);
/// 2. release-name markers in the title / file name (the only
///    evidence available before opening, and the only one on
///    the iOS system / ExoPlayer kernels, which expose no mpv
///    properties).
library;

enum HdrFormat { dolbyVision, hdr10Plus, hdr10, hlg, sdr, unknown }

/// Which kernel is actually rendering, for the support label.
enum HdrKernel { mpv, iosSystem, exoplayer, unknown }

class HdrInfo {
  const HdrInfo(this.format, {this.dvProfile});

  final HdrFormat format;

  /// Dolby Vision profile (5 / 7 / 8 …) when known.
  final int? dvProfile;

  bool get isDolbyVision => format == HdrFormat.dolbyVision;
  bool get isHdr =>
      format == HdrFormat.dolbyVision ||
      format == HdrFormat.hdr10Plus ||
      format == HdrFormat.hdr10 ||
      format == HdrFormat.hlg;

  /// Short tag for the summary line: `DV P7`, `HDR10+`, …
  String get tag => switch (format) {
    HdrFormat.dolbyVision => dvProfile == null ? 'DV' : 'DV P$dvProfile',
    HdrFormat.hdr10Plus => 'HDR10+',
    HdrFormat.hdr10 => 'HDR10',
    HdrFormat.hlg => 'HLG',
    HdrFormat.sdr => 'SDR',
    HdrFormat.unknown => '',
  };

  /// Detail-row text: format plus what the current kernel
  /// really does with it. The embedded gpu VO (media_kit
  /// texture path) has no libplacebo, so MPV cannot reshape
  /// Dolby Vision: P7/P8 fall back to their HDR10 base layer
  /// and P5 (no HDR10 base, IPTPQc2) renders with wrong
  /// colours. iOS AVPlayer is genuine native DV. ExoPlayer
  /// depends on the device's DV decoder licence.
  String supportLabel(HdrKernel kernel) {
    final base = tag;
    return switch ((format, kernel)) {
      (HdrFormat.dolbyVision, HdrKernel.iosSystem) =>
        '$base · 系统内核原生杜比视界',
      (HdrFormat.dolbyVision, HdrKernel.mpv) when dvProfile == 5 =>
        '$base · MPV 不支持 P5，颜色可能异常（建议系统内核）',
      (HdrFormat.dolbyVision, HdrKernel.mpv) =>
        '$base · MPV 退化 HDR10 底图（无杜比动态元数据）',
      (HdrFormat.dolbyVision, HdrKernel.exoplayer) =>
        '$base · ExoPlayer（设备支持杜比视界才原生，否则退化 HDR10）',
      (HdrFormat.hdr10Plus, HdrKernel.mpv) =>
        '$base · MPV 按 HDR10 色调映射（动态元数据未用）',
      (HdrFormat.hdr10Plus, HdrKernel.iosSystem) =>
        '$base · 系统内核（iOS 按 HDR10 播放）',
      (HdrFormat.hdr10, HdrKernel.mpv) => '$base · MPV 色调映射到屏幕',
      (HdrFormat.hlg, HdrKernel.mpv) => '$base · MPV 色调映射到屏幕',
      (HdrFormat.sdr, _) => 'SDR · 标准动态范围',
      _ => base,
    };
  }
}

final _dvProfilePattern = RegExp(
  r'(?:dolby[ ._-]?vision|dovi|dvhe|dvh1|dv)[ ._-]?p(?:rofile)?[ ._-]?([578])\b'
  r'|dvhe\.0([578])'
  r'|\bp([578])[ ._-]?(?:dolby|dovi|dv)\b',
  caseSensitive: false,
);
final _dvPattern = RegExp(
  r'dolby[ ._-]?vision|\bdovi\b|\bdvhe\b|\bdvh1\b|(?:^|[ ._\-\[(])dv(?:[ ._\-\])]|$)',
  caseSensitive: false,
);
final _hdr10PlusPattern = RegExp(
  r'hdr10\+|hdr10[ ._-]?plus',
  caseSensitive: false,
);
final _hdr10Pattern = RegExp(r'hdr10\b', caseSensitive: false);
final _hlgPattern = RegExp(r'\bhlg\b', caseSensitive: false);
final _hdrPattern = RegExp(r'\bhdr\b', caseSensitive: false);

/// Release-name detection over a title / file name / URL path.
/// Token-boundaried so words merely containing the letters
/// (e.g. a title with "Dvd" or "Hdr" inside a word) do not
/// fire. A bare `HDR` tag is reported as HDR10, the format
/// such releases virtually always are.
HdrInfo detectHdrFromName(String text) {
  if (text.isEmpty) return const HdrInfo(HdrFormat.unknown);
  final profileMatch = _dvProfilePattern.firstMatch(text);
  if (profileMatch != null) {
    final digit = profileMatch.group(1) ??
        profileMatch.group(2) ??
        profileMatch.group(3);
    return HdrInfo(
      HdrFormat.dolbyVision,
      dvProfile: digit == null ? null : int.tryParse(digit),
    );
  }
  if (_dvPattern.hasMatch(text)) {
    return const HdrInfo(HdrFormat.dolbyVision);
  }
  if (_hdr10PlusPattern.hasMatch(text)) {
    return const HdrInfo(HdrFormat.hdr10Plus);
  }
  if (_hdr10Pattern.hasMatch(text) || _hdrPattern.hasMatch(text)) {
    return const HdrInfo(HdrFormat.hdr10);
  }
  if (_hlgPattern.hasMatch(text)) return const HdrInfo(HdrFormat.hlg);
  return const HdrInfo(HdrFormat.unknown);
}

/// Authoritative detection from mpv properties once playing.
/// [nameHint] only refines what properties cannot say
/// (HDR10+ dynamic metadata has no plain mpv property, and
/// older libmpv builds may lack the DV profile property).
HdrInfo detectHdrFromMpvValues(
  Map<String, String> values, {
  HdrInfo nameHint = const HdrInfo(HdrFormat.unknown),
}) {
  final profile = int.tryParse(
    values['video-params/dolby-vision-profile'] ??
        values['video-params/dovi-profile'] ??
        '',
  );
  if (profile != null && profile > 0) {
    return HdrInfo(HdrFormat.dolbyVision, dvProfile: profile);
  }
  final gamma = (values['video-params/gamma'] ?? '').toLowerCase();
  final primaries = (values['video-params/primaries'] ?? '').toLowerCase();
  if (gamma == 'hlg') return const HdrInfo(HdrFormat.hlg);
  if (gamma == 'pq') {
    // PQ transfer: HDR10 family, or DV whose profile the
    // property did not expose (name hint decides).
    if (nameHint.isDolbyVision) return nameHint;
    if (nameHint.format == HdrFormat.hdr10Plus) return nameHint;
    return const HdrInfo(HdrFormat.hdr10);
  }
  if (gamma.isNotEmpty && gamma != 'unknown') {
    // A known SDR transfer function wins over a name tag:
    // mislabelled releases exist, the stream does not lie.
    return const HdrInfo(HdrFormat.sdr);
  }
  if (primaries.contains('2020')) {
    final sigPeak = double.tryParse(values['video-params/sig-peak'] ?? '');
    if (sigPeak != null && sigPeak > 1.05) {
      return const HdrInfo(HdrFormat.hdr10);
    }
  }
  return nameHint;
}

/// What the currently-open stream is, written by the player
/// widget at initialize time (same pattern as
/// RenderTextureState): the info panel has only the video
/// controller, and on the iOS system / ExoPlayer kernels
/// there is no mpv player to interrogate at all.
class HdrPlaybackState {
  static HdrInfo detected = const HdrInfo(HdrFormat.unknown);
  static HdrKernel kernel = HdrKernel.unknown;

  static void reset() {
    detected = const HdrInfo(HdrFormat.unknown);
    kernel = HdrKernel.unknown;
  }
}
