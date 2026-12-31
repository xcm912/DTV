import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
// The adapter exposes its registration helper publicly and keeps the class in src.
// ignore: implementation_imports
import 'package:video_player_media_kit/src/media_kit_video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'playback_tuning.dart';
import 'player_kernel.dart';
import 'windows_video_backend.dart' show mediaKitPlayer, mediaKitStretchView;

/// Android playback routing: ExoPlayer (native video_player backend) by
/// default for TV remote stability; MPV (libmpv via media_kit) only when
/// the user selects it in 设置 → 播放器设置. The choice is read at player
/// creation, so switching kernels applies to the next playback and never
/// interrupts a stream that is already playing. The remote-control UI
/// layer above the video surface is identical for both kernels.
class AndroidVideoBackend extends VideoPlayerPlatform {
  AndroidVideoBackend(this._native, this._createMpv);

  static bool get isInstalled =>
      VideoPlayerPlatform.instance is AndroidVideoBackend;

  static void initialize() {
    VideoPlayerPlatform.instance = AndroidVideoBackend(
      VideoPlayerPlatform.instance,
      () {
        MediaKit.ensureInitialized();
        return MediaKitVideoPlayer();
      },
    );
  }

  final VideoPlayerPlatform _native;
  final VideoPlayerPlatform Function() _createMpv;
  VideoPlayerPlatform? _mpv;
  final _mpvIds = <int, int>{};
  // video_player uses -1 to identify a controller with no player.
  int _nextMpvId = -2;

  VideoPlayerPlatform _platform(int id) =>
      _mpvIds.containsKey(id) ? _mpv! : _native;
  int _playerId(int id) => _mpvIds[id] ?? id;

  Player? mpvPlayer(int id) {
    final mapped = _mpvIds[id];
    final backend = _mpv;
    return mapped != null && backend is MediaKitVideoPlayer
        ? mediaKitPlayer(backend, mapped)
        : null;
  }

  @override
  Future<void> init() async {
    final ids = _mpvIds.keys.toList();
    await Future.wait([_native.init(), for (final id in ids) dispose(id)]);
  }

  /// Scheme the WebDAV audio player uses to force one track onto
  /// MPV (ape/wma/dsf… that ExoPlayer cannot decode) without
  /// changing the user's kernel choice for video. Mirrors the iOS
  /// compatibility scheme; video playback never generates it.
  static const mpvScheme = 'dtv-video-compatibility';

  /// Force the native ExoPlayer backend for one stream even when
  /// the global kernel choice is MPV (TV live menu picked
  /// ExoPlayer explicitly).
  static const nativeScheme = 'dtv-video-native';

  static Uri mpvUrl(Uri uri, {bool live = false}) => Uri(
    scheme: mpvScheme,
    queryParameters: {'url': uri.toString(), if (live) 'live': '1'},
  );

  static Uri nativeUrl(Uri uri) =>
      Uri(scheme: nativeScheme, queryParameters: {'url': uri.toString()});

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final source = options.dataSource;
    final uri = Uri.tryParse(source.uri ?? '');
    final forceMpv =
        source.sourceType == DataSourceType.network && uri?.scheme == mpvScheme;
    final forceNative =
        source.sourceType == DataSourceType.network &&
        uri?.scheme == nativeScheme;
    if (forceNative) {
      return _native.createWithOptions(
        VideoCreationOptions(
          viewType: options.viewType,
          dataSource: DataSource(
            sourceType: DataSourceType.network,
            uri: uri!.queryParameters['url'],
            formatHint: source.formatHint,
            httpHeaders: source.httpHeaders,
          ),
        ),
      );
    }
    if (!forceMpv && PlayerKernelStore.current != PlayerKernel.mpv) {
      return _native.createWithOptions(options);
    }
    final backend = _mpv ??= _createMpv();
    final player = await backend.createWithOptions(
      forceMpv
          ? VideoCreationOptions(
              viewType: options.viewType,
              dataSource: DataSource(
                sourceType: DataSourceType.network,
                uri: uri!.queryParameters['url'],
                formatHint: source.formatHint,
                httpHeaders: source.httpHeaders,
              ),
            )
          : options,
    );
    if (player == null) return null;
    final id = _nextMpvId--;
    _mpvIds[id] = player;
    final mpv = mpvPlayer(id)?.platform;
    if (mpv is NativePlayer &&
        isBiliAudioRelayUrl(Uri.tryParse(uri?.queryParameters['url'] ?? ''))) {
      await applyMpvAudioProperties(mpv.setProperty);
    } else if (mpv is NativePlayer) {
      await applyMpvPlaybackProperties(
        mpv.setProperty,
        // Live streams wrapped by the TV live page carry live=1;
        // creation-time tuning used to hardcode VOD, so live got
        // the deep VOD cache/framedrop profile.
        isLive: uri?.queryParameters['live'] == '1',
        platform: MpvPlatform.android,
      );
    }
    return id;
  }

  @override
  Future<void> dispose(int playerId) async {
    final id = _mpvIds.remove(playerId);
    if (id == null) {
      await _native.dispose(playerId);
    } else {
      await _mpv!.dispose(id);
    }
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      _platform(playerId).videoEventsFor(_playerId(playerId));

  @override
  Widget buildViewWithOptions(VideoViewOptions options) {
    final view = _platform(options.playerId).buildViewWithOptions(
      VideoViewOptions(playerId: _playerId(options.playerId)),
    );
    return _mpvIds.containsKey(options.playerId)
        ? mediaKitStretchView(view)
        : view;
  }

  @override
  Future<void> play(int playerId) =>
      _platform(playerId).play(_playerId(playerId));

  @override
  Future<void> pause(int playerId) =>
      _platform(playerId).pause(_playerId(playerId));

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
