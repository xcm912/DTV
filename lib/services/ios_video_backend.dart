import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
// The adapter exposes its registration helper publicly and keeps the class in src.
// ignore: implementation_imports
import 'package:video_player_media_kit/src/media_kit_video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'playback_tuning.dart';
import 'windows_video_backend.dart' show mediaKitPlayer, mediaKitStretchView;

/// Keeps AVFoundation as the iOS default and routes compatibility requests to
/// libmpv without changing the backend of an existing controller.
class IosVideoBackend extends VideoPlayerPlatform {
  IosVideoBackend(this._native, this._createCompatibility);

  static const _scheme = 'dtv-video-compatibility';
  static bool get isInstalled => VideoPlayerPlatform.instance is IosVideoBackend;

  static void initialize() {
    VideoPlayerPlatform.instance = IosVideoBackend(
      VideoPlayerPlatform.instance,
      () {
        MediaKit.ensureInitialized();
        return MediaKitVideoPlayer();
      },
    );
  }

  static Uri compatibilityUrl(Uri uri) =>
      Uri(scheme: _scheme, queryParameters: {'url': uri.toString()});

  final VideoPlayerPlatform _native;
  final VideoPlayerPlatform Function() _createCompatibility;
  VideoPlayerPlatform? _compatibility;
  final _compatibilityIds = <int, int>{};
  // video_player uses -1 to identify a controller with no player.
  int _nextCompatibilityId = -2;

  VideoPlayerPlatform _platform(int id) =>
      _compatibilityIds.containsKey(id) ? _compatibility! : _native;
  int _playerId(int id) => _compatibilityIds[id] ?? id;

  Player? compatibilityPlayer(int id) {
    final mapped = _compatibilityIds[id];
    final backend = _compatibility;
    return mapped != null && backend is MediaKitVideoPlayer
        ? mediaKitPlayer(backend, mapped)
        : null;
  }

  @override
  Future<void> init() async {
    final ids = _compatibilityIds.keys.toList();
    await Future.wait([_native.init(), for (final id in ids) dispose(id)]);
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final source = options.dataSource;
    final uri = Uri.tryParse(source.uri ?? '');
    if (source.sourceType != DataSourceType.network || uri?.scheme != _scheme) {
      return _native.createWithOptions(options);
    }
    final address = uri!.queryParameters['url'];
    final original = Uri.tryParse(address ?? '');
    if (original == null ||
        !const {'http', 'https'}.contains(original.scheme) ||
        original.host.isEmpty) {
      throw const FormatException('无效的媒体地址');
    }
    final backend = _compatibility ??= _createCompatibility();
    final player = await backend.createWithOptions(VideoCreationOptions(
      viewType: options.viewType,
      dataSource: DataSource(
        sourceType: DataSourceType.network,
        uri: address,
        formatHint: source.formatHint,
        httpHeaders: source.httpHeaders,
      ),
    ));
    if (player == null) return null;
    // Same creation-time VOD cache set Windows/Android apply:
    // iOS compatibility playback previously ran on mpv defaults
    // (32 MB demuxer) until the widget retuned after initialize,
    // so the first 4K buffering — the part that decides whether
    // playback starts smooth — had almost no cushion.
    final mpv = backend is MediaKitVideoPlayer
        ? mediaKitPlayer(backend, player)?.platform
        : null;
    if (mpv is NativePlayer) {
      if (isBiliAudioRelayUrl(original)) {
        await applyMpvAudioProperties(mpv.setProperty);
      } else {
        await applyMpvPlaybackProperties(
          mpv.setProperty,
          isLive: false,
          platform: MpvPlatform.ios,
        );
      }
    }
    final id = _nextCompatibilityId--;
    _compatibilityIds[id] = player;
    return id;
  }

  @override
  Future<void> dispose(int playerId) async {
    final id = _compatibilityIds.remove(playerId);
    if (id == null) {
      await _native.dispose(playerId);
    } else {
      await _compatibility!.dispose(id);
    }
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _platform(playerId).videoEventsFor(_playerId(playerId));

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      mediaKitStretchView(_platform(options.playerId).buildViewWithOptions(
        VideoViewOptions(playerId: _playerId(options.playerId)),
      ));

  @override
  Future<void> play(int playerId) => _platform(playerId).play(_playerId(playerId));

  @override
  Future<void> pause(int playerId) => _platform(playerId).pause(_playerId(playerId));

  @override
  Future<void> setLooping(int playerId, bool looping) =>
      _platform(playerId).setLooping(_playerId(playerId), looping);

  @override
  Future<void> setVolume(int playerId, double volume) =>
      _platform(playerId).setVolume(_playerId(playerId), volume);

  @override
  Future<void> seekTo(int playerId, Duration position) =>
      _platform(playerId).seekTo(_playerId(playerId), position);

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) =>
      _platform(playerId).setPlaybackSpeed(_playerId(playerId), speed);

  @override
  Future<Duration> getPosition(int playerId) =>
      _platform(playerId).getPosition(_playerId(playerId));

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) =>
      _native.setMixWithOthers(mixWithOthers);

  @override
  Future<void> setAllowBackgroundPlayback(bool allowBackgroundPlayback) =>
      _native.setAllowBackgroundPlayback(allowBackgroundPlayback);
}
