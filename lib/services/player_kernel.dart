import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-selectable playback kernel (设置 → 外观与偏好 → 播放器设置).
///
/// Switching takes effect on the next playback; a stream that is already
/// playing is never interrupted.
enum PlayerKernel {
  automatic('自动选择', '系统播放器优先，播不了自动切换 MPV'),
  exoplayer('ExoPlayer', '电视遥控与硬件解码稳定，推荐电视使用'),
  mpv('MPV', '格式兼容强，ASS 字幕与音轨支持好'),
  system('系统播放器', '系统原生解码，省电，支持画中画与后台播放');

  const PlayerKernel(this.label, this.description);
  final String label;
  final String description;
}

/// Kernels offered per platform. Windows has no native video_player
/// backend, so MPV is the only (and default) option there.
List<PlayerKernel> playerKernelsFor(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.android => const [
        PlayerKernel.exoplayer,
        PlayerKernel.mpv,
      ],
      TargetPlatform.iOS => const [
        PlayerKernel.automatic,
        PlayerKernel.mpv,
        PlayerKernel.system,
      ],
      TargetPlatform.windows => const [PlayerKernel.mpv],
      _ => const [PlayerKernel.mpv],
    };

PlayerKernel defaultPlayerKernel(TargetPlatform platform) =>
    playerKernelsFor(platform).first;

/// Persisted kernel choice, cached synchronously for backend routing
/// (VideoPlayerPlatform.createWithOptions cannot await preferences).
class PlayerKernelStore {
  static const _key = 'player_kernel';
  static PlayerKernel? _current;

  static PlayerKernel get current =>
      _current ?? defaultPlayerKernel(defaultTargetPlatform);

  static bool _hasManualChoice = false;

  /// True only when the user explicitly picked a kernel (settings
  /// or the TV live menu). Distinguishes "never touched it" from
  /// "chose ExoPlayer on purpose" so TV live can default to MPV
  /// without overriding a deliberate choice.
  static bool get hasManualChoice => _hasManualChoice;

  static Future<PlayerKernel> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    final available = playerKernelsFor(defaultTargetPlatform);
    _hasManualChoice = available.any((k) => k.name == saved);
    _current =
        available.where((k) => k.name == saved).firstOrNull ??
        defaultPlayerKernel(defaultTargetPlatform);
    return _current!;
  }

  static Future<void> save(PlayerKernel kernel) async {
    _current = kernel;
    _hasManualChoice = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, kernel.name);
  }

  @visibleForTesting
  static void resetForTest() {
    _current = null;
    _hasManualChoice = false;
  }
}

/// Kernel for the TV live page. Jason's TV box drops frames badly
/// on the default ExoPlayer live path while MPV plays the same
/// channels smoothly, so TV live defaults to MPV; a kernel the
/// user picked explicitly always wins. VOD defaults are untouched.
PlayerKernel effectiveTvLiveKernel({
  required PlayerKernel current,
  required bool hasManualChoice,
}) => hasManualChoice ? current : PlayerKernel.mpv;
