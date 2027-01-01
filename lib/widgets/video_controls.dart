import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../models/site.dart';
import '../providers/android_tv_provider.dart';
import '../services/resilient_video_controller.dart';
import '../services/iduanju_device.dart';
import '../services/playback_tuning.dart';
import '../services/tv_volume_service.dart';
import 'iduanju_video.dart';
import 'remote_action.dart';
import 'zen_ui.dart';
import 'video_presentation.dart';
import 'playback_info_view.dart';
import 'tv_live_overlay.dart';

/// Windows only: hide the mouse cursor over the video after this
/// long without mouse movement (same delay as the control bar).
/// macOS/Linux desktop, iOS and Android keep the cursor/touch
/// behaviour they had; TV has no cursor.
const Duration cursorAutoHideDelay = Duration(seconds: 3);

/// Whether the cursor may hide right now: Windows, actually playing,
/// and no settings menu open. Paused video or an open menu keeps the
/// cursor visible. Pure so the timing policy is unit-testable.
bool shouldAutoHideCursor({
  required TargetPlatform platform,
  required bool isPlaying,
  required bool settingsOpen,
}) => platform == TargetPlatform.windows && isPlaying && !settingsOpen;

class ZenVideoControls extends ConsumerStatefulWidget {
  final bool isAdBlockingEnabled;
  final String? adBlockingStatus;
  final VoidCallback onRetry;
  final VoidCallback onExitFullScreen;
  final VoidCallback? onAdBlockingToggle;
  final VoidCallback? onNextEpisode;
  final VoidCallback? onChooseEpisode;
  final bool hasNextEpisode;
  final SkipConfig skipConfig;
  final Function(SkipConfig)? onSkipConfigChange;
  final double initialVolume;
  final Function(double)? onVolumeChanged;
  final bool enhancedGestures;
  final IduanJuVideoSettings? enhancedSettings;
  final Future<bool> Function()? onPictureInPicture;
  final Future<void> Function(String, String)? onTrackSelected;
  final ValueChanged<List<Danmaku>>? onDanmakuLoaded;
  final List<IduanJuSubtitle> externalSubtitles;
  final ValueChanged<double>? onPlaybackSpeedChanged;
  final String? playbackEngineLabel;
  final IosPlaybackEngine playbackEngine;
  final ValueChanged<IosPlaybackEngine>? onPlaybackEngineChanged;
  final PlaybackDisplaySettings? displaySettings;
  final bool isLive;

  /// Live channel change from the remote (delta -1/+1). Returns the new
  /// channel name for the on-screen hint, or null if not applicable.
  final String? Function(int delta)? onChannelChange;

  /// TV detail page only: see EchoVideoPlayer.onTvMediaPlayKey.
  final VoidCallback? onTvMediaPlayKey;

  /// TV detail preview (batch B): inline playback is an ambient
  /// layer with no control bar and no focus; fullscreen restores
  /// the full controls. False everywhere else.
  final bool tvPreview;

  /// TV live page only (Jason 1.1.66): channel overlay + live
  /// settings menu + preview key map. Null everywhere else, so
  /// VOD/phone/desktop controls keep their exact behaviour.
  final TvLiveConfig? Function()? tvLiveConfig;

  /// Kernel switch inside the player settings for every video
  /// playback scene (Jason), same shape as the TV live kernel
  /// submenu. Empty labels hide it (single-kernel platforms).
  final List<String> kernelLabels;
  final int kernelIndex;
  final ValueChanged<int>? onKernelSelected;

  const ZenVideoControls({
    super.key,
    this.isAdBlockingEnabled = true,
    this.adBlockingStatus,
    required this.onRetry,
    required this.onExitFullScreen,
    this.onAdBlockingToggle,
    this.onNextEpisode,
    this.onChooseEpisode,
    this.hasNextEpisode = false,
    required this.skipConfig,
    this.onSkipConfigChange,
    this.initialVolume = 0.5,
    this.onVolumeChanged,
    this.enhancedGestures = false,
    this.enhancedSettings,
    this.onPictureInPicture,
    this.onTrackSelected,
    this.onDanmakuLoaded,
    this.externalSubtitles = const [],
    this.onPlaybackSpeedChanged,
    this.playbackEngineLabel,
    this.playbackEngine = IosPlaybackEngine.automatic,
    this.onPlaybackEngineChanged,
    this.displaySettings,
    this.isLive = false,
    this.onChannelChange,
    this.onTvMediaPlayKey,
    this.tvPreview = false,
    this.tvLiveConfig,
    this.kernelLabels = const [],
    this.kernelIndex = 0,
    this.onKernelSelected,
  });

  @override
  ConsumerState<ZenVideoControls> createState() => _ZenVideoControlsState();
}

class _ZenVideoControlsState extends ConsumerState<ZenVideoControls> {
  final _keyboardFocus = FocusNode();

  // Explicit nodes for the control-bar buttons so fullscreen D-pad
  // up/down can move focus into the bar (previously the root node
  // consumed every arrow for seeking/showing and the buttons below
  // were unreachable), plus the first settings/submenu entries.
  final _barFocus = <String, FocusNode>{};
  final _settingsEntryFocus = FocusNode();
  final _submenuEntryFocus = FocusNode();

  FocusNode _barNode(String key) => _barFocus.putIfAbsent(key, FocusNode.new);
  VideoPlayerValue? _latestValue;
  Timer? _hideTimer;
  Timer? _hintTimer;
  bool _displayToggles = false;
  bool _showSettings = false;
  bool _showSpeedSubMenu = false;
  bool _showAspectSubMenu = false;
  bool _showInfoSubMenu = false;
  bool _showKernelSubMenu = false;

  // TV live channel overlay + live settings submenus.
  bool _showChannelList = false;
  int _listGroup = 0;
  int _listChannel = 0;
  int _listColumn = 1; // 0 = 一级分类， 1 = 频道
  String? _liveSubMenu; // 'source' | 'line' | 'kernel'
  final _groupScroll = ScrollController();
  final _channelScroll = ScrollController();
  bool _isBarHovered = false;
  double? _scrubPosition;
  bool _isLocked = false;
  bool _volumeHovered = false;
  bool _cursorHidden = false;
  // System volume (single source of truth on Android/iOS; see
  // TvVolumeService). Null until the first native read lands.
  TvVolumeState? _tvVolume;
  bool _tvVolumeSyncStarted = false;
  final _tvVolumeService = TvVolumeService();
  Timer? _volumePollTimer;
  DateTime? _lastVolumeWriteAt;
  bool _volumeWriteInFlight = false;
  double? _pendingVolumeWrite;

  bool get _useSystemVolume => TvVolumeService.useSystemVolume;
  bool _volumeFocused = false;
  // On TV there is no hover, so keep the slider expanded and visible;
  // elsewhere it expands on hover/focus. Collapsed = ExcludeFocus.
  bool get _showVolumeSlider => _volumeHovered || _volumeFocused || _isTv;
  bool _progressFocused = false;

  /// True while the root player node itself holds primary focus.
  /// On TV in the detail page this state was invisible (Jason: focus
  /// on the player looked like nothing), so build draws a strong
  /// frame + hint around the whole player in that state.
  bool _rootFocused = false;
  int _seekRepeatCount = 0;
  double _lastVolume = 0.5;
  bool _showHint = false;
  String _hintText = '';
  IconData _hintIcon = LucideIcons.play;
  final double _barHeight = 36.0;

  // Gesture states
  double _brightness = 0.5;
  bool _isDragging = false;
  Offset _dragStartOffset = Offset.zero;
  double _dragStartVolume = 0.0;
  double _dragStartBrightness = 0.0;
  Duration _dragStartPosition = Duration.zero;
  String _dragHintType = ''; // 'volume', 'brightness', 'seek'
  double? _heldSpeed;
  bool _seekAhead = true;
  final _touches = <int, Offset>{};
  double? _pinchStart;
  bool _multitouch = false;

  late SkipConfig _localSkipConfig;

  ChewieController? _chewieController;
  VideoPlayerController? _videoPlayerController;

  @override
  void initState() {
    super.initState();
    if (widget.onChooseEpisode != null) {
      _displayToggles = true;
      _startHideTimer();
    }
    _localSkipConfig = widget.skipConfig;
    _lastVolume = widget.initialVolume;
    _keyboardFocus.addListener(_onRootFocusChange);
    // No unconditional autofocus: entering a detail/live page must not
    // steal focus from the episode/channel list. But when nothing
    // concrete holds focus (standalone player, or the user just picked
    // an episode and focus fell back to a scope), claim it so the
    // remote OK key can enter fullscreen right away.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final primary = FocusManager.instance.primaryFocus;
      // TV detail page (onTvMediaPlayKey set) has an explicit big
      // play button that owns initial focus; the preview player must
      // not claim it (batch A: button first, player is not the
      // fullscreen entry any more).
      if (_isTv &&
          widget.onTvMediaPlayKey == null &&
          (widget.tvLiveConfig != null ||
              primary == null ||
              primary is FocusScopeNode)) {
        // TV live: entering 直播 lands the remote on the picture
        // itself (Jason: right from the sidebar went nowhere).
        // Left returns to the sidebar, right re-enters here.
        _keyboardFocus.requestFocus();
      }
    });
  }

  bool get _isTv =>
      isTvMode(context, ref.read(androidTvProvider).value ?? false);

  void _onRootFocusChange() {
    final focused = _keyboardFocus.hasPrimaryFocus;
    if (focused == _rootFocused) return;
    if (mounted) setState(() => _rootFocused = focused);
    // Landing on the player summons the control bar so the remote
    // user sees where they are and what OK/arrows will do.
    if (focused && _isTv && _chewieController?.isFullScreen != true) {
      _cancelAndRestartTimer();
    }
  }

  void _onChewieChanged() {
    if (_chewieController?.isFullScreen == true) _claimFullscreenFocus();
  }

  /// The fullscreen route builds a second controls instance after the
  /// fullscreen flag already flipped, so it never sees the change
  /// notification; claim focus on creation as well. Never steal focus
  /// that is already inside these controls (e.g. on a bar button).
  void _claimFullscreenFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          ModalRoute.of(context)?.isCurrent == true &&
          !_keyboardFocus.hasFocus) {
        _keyboardFocus.requestFocus();
      }
    });
  }

  bool _reclaimScheduled = false;

  /// TV live: a dead/buffering channel or a stream switch must
  /// never leave the remote without a focus target. If focus fell
  /// back to a scope (or nowhere), the picture takes it back.
  void _reclaimLiveFocus() {
    if (!_isTv || widget.tvLiveConfig == null || _reclaimScheduled) return;
    _reclaimScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _reclaimScheduled = false;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (_showSettings) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null || primary is FocusScopeNode) {
        _keyboardFocus.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(ZenVideoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reclaimLiveFocus();
    if (oldWidget.skipConfig != widget.skipConfig) {
      setState(() {
        _localSkipConfig = widget.skipConfig;
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final newChewieController = ChewieController.of(context);
    if (_chewieController != newChewieController) {
      _videoPlayerController?.removeListener(_updateState);
      _chewieController?.removeListener(_onChewieChanged);
      _chewieController = newChewieController;
      _chewieController?.addListener(_onChewieChanged);
      _videoPlayerController = newChewieController.videoPlayerController;
      _latestValue = _videoPlayerController?.value;
      _videoPlayerController?.addListener(_updateState);
      if (newChewieController.isFullScreen) _claimFullscreenFocus();
    }
  }

  @override
  void dispose() {
    _videoPlayerController?.removeListener(_updateState);
    _chewieController?.removeListener(_onChewieChanged);
    _hideTimer?.cancel();
    _hintTimer?.cancel();
    _volumePollTimer?.cancel();
    _keyboardFocus.removeListener(_onRootFocusChange);
    _keyboardFocus.dispose();
    for (final node in _barFocus.values) {
      node.dispose();
    }
    _settingsEntryFocus.dispose();
    _submenuEntryFocus.dispose();
    _groupScroll.dispose();
    _channelScroll.dispose();
    super.dispose();
  }

  void _updateState() {
    final value = _videoPlayerController?.value;
    if (!mounted || value == null) return;
    final previous = _latestValue;
    _latestValue = value;
    // While the channel overlay is open the picture keeps playing
    // behind it; player ticks rebuilding the overlay (and the live
    // config behind it) made category/channel movement stutter.
    if (_showChannelList && !_showSettings) return;
    final stateChanged =
        previous?.isInitialized != value.isInitialized ||
        previous?.isBuffering != value.isBuffering ||
        previous?.isPlaying != value.isPlaying ||
        previous?.errorDescription != value.errorDescription;
    if (stateChanged || _showSettings) {
      setState(() {});
      return;
    }
    // Position ticks arrive several times a second; rebuilding the
    // whole control stack per tick is the main-thread cost behind
    // "操作不够丝滑" on TV boxes (live preview and collection
    // playback alike). The bars only need one refresh a second;
    // the immersive live picture needs none (hint strip is static
    // text, state changes handled above).
    if (_tvLive && !_displayToggles) return;
    if (_displayToggles &&
        value.position.inSeconds != previous?.position.inSeconds) {
      setState(() {});
    }
  }

  void _cancelAndRestartTimer() {
    _hideTimer?.cancel();
    _startHideTimer();
    if (!_displayToggles || _cursorHidden) {
      setState(() {
        _displayToggles = true;
        _cursorHidden = false;
      });
    }
  }

  void _startHideTimer() {
    _hideTimer = Timer(cursorAutoHideDelay, () {
      if (!mounted || _showSettings) return;
      if (!(_isTv &&
          _keyboardFocus.hasFocus &&
          !_keyboardFocus.hasPrimaryFocus)) {
        _hideControls();
      }
      // Windows: the cursor hides with the control bar while playing;
      // any mouse movement (onHover) shows both again. Paused video
      // keeps the cursor.
      if (shouldAutoHideCursor(
        platform: Theme.of(context).platform,
        isPlaying: _videoPlayerController?.value.isPlaying ?? false,
        settingsOpen: _showSettings,
      )) {
        setState(() => _cursorHidden = true);
      }
    });
  }

  /// Hiding the bars also removes them from the focus tree (ExcludeFocus
  /// in build); if focus was on a bar button, park it back on the root
  /// keyboard node so remote keys keep working instead of being lost.
  void _hideControls() {
    if (!_displayToggles) return;
    setState(() => _displayToggles = false);
    if (_keyboardFocus.hasFocus && !_keyboardFocus.hasPrimaryFocus) {
      _keyboardFocus.requestFocus();
    }
  }

  void _afterFrame(void Function() action) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) action();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _openSettings() {
    _hideTimer?.cancel();
    _cursorHidden = false;
    setState(() {
      _showSettings = true;
      _showSpeedSubMenu = false;
      _showAspectSubMenu = false;
      _showInfoSubMenu = false;
      _showKernelSubMenu = false;
      _liveSubMenu = null;
      _showChannelList = false;
      _displayToggles = true;
    });
    _afterFrame(() {
      if (_showSettings) _settingsEntryFocus.requestFocus();
    });
  }

  void _openSubMenu(void Function() open) {
    setState(open);
    _afterFrame(() {
      if (_showSettings) _submenuEntryFocus.requestFocus();
    });
  }

  /// Show the control bar and move remote focus onto its first button.
  void _focusControlBar() {
    _cancelAndRestartTimer();
    _afterFrame(() {
      for (final key in ['play', 'next', 'volume', 'settings', 'episode']) {
        final node = _barFocus[key];
        if (node != null && node.context != null && node.canRequestFocus) {
          node.requestFocus();
          return;
        }
      }
    });
  }

  /// Closes one layer of the settings overlay (submenu first, then the
  /// overlay itself). Returns false when no layer was open.
  bool _closeSettingsLayer() {
    if (_showSpeedSubMenu ||
        _showAspectSubMenu ||
        _showInfoSubMenu ||
        _showKernelSubMenu ||
        _liveSubMenu != null) {
      setState(() {
        _showSpeedSubMenu = false;
        _showAspectSubMenu = false;
        _showInfoSubMenu = false;
        _showKernelSubMenu = false;
        _liveSubMenu = null;
      });
      _afterFrame(() {
        if (_showSettings) _settingsEntryFocus.requestFocus();
      });
      return true;
    }
    if (_showSettings) {
      setState(() => _showSettings = false);
      _startHideTimer();
      if (widget.tvLiveConfig != null) {
        // Live picture owns the remote again (preview and fullscreen).
        _keyboardFocus.requestFocus();
      } else if (_chewieController?.isFullScreen == true) {
        final settings = _barFocus['settings'];
        if (settings != null && settings.context != null) {
          settings.requestFocus();
        } else {
          _keyboardFocus.requestFocus();
        }
      }
      return true;
    }
    return false;
  }

  void _showActionHint(String text, IconData icon, {bool autoHide = true}) {
    _hintTimer?.cancel();
    setState(() {
      _hintText = text;
      _hintIcon = icon;
      _showHint = true;
    });
    if (autoHide) {
      _hintTimer = Timer(const Duration(milliseconds: 800), () {
        if (mounted) setState(() => _showHint = false);
      });
    }
  }

  void _togglePlayPause() {
    final player = _videoPlayerController;
    if (player == null) return;
    if (player.value.isPlaying) {
      player.pause();
      _showActionHint('已暂停', LucideIcons.pause);
    } else {
      player.play();
      _showActionHint('已播放', LucideIcons.play);
    }
    _cancelAndRestartTimer();
  }

  /// Fixed-step seek; holding the key repeats with a growing step
  /// (10s, then 30s after ~5 repeats, then 60s) for long jumps.
  void _seekByKey(int direction, {required bool repeat}) {
    final player = _videoPlayerController;
    if (player == null) return;
    _seekRepeatCount = repeat ? _seekRepeatCount + 1 : 0;
    final step = _seekRepeatCount >= 12
        ? 60
        : _seekRepeatCount >= 5
        ? 30
        : 10;
    final target = player.value.position + Duration(seconds: step * direction);
    final duration = player.value.duration;
    _seekTo(
      target < Duration.zero
          ? Duration.zero
          : duration > Duration.zero && target > duration
          ? duration
          : target,
    );
    _showActionHint(
      '${direction > 0 ? '+' : '-'}$step'
      's',
      direction > 0 ? LucideIcons.fastForward : LucideIcons.rewind,
    );
    _cancelAndRestartTimer();
  }

  void _volumeByKey(int direction) {
    final player = _videoPlayerController;
    if (player == null) return;
    final volume = (player.value.volume + 0.1 * direction).clamp(0.0, 1.0);
    player.setVolume(volume);
    if (volume > 0) _lastVolume = volume;
    _showActionHint(
      '音量: ${(volume * 100).toInt()}%',
      volume == 0
          ? LucideIcons.volumeX
          : volume < 0.5
          ? LucideIcons.volume1
          : LucideIcons.volume2,
    );
    _cancelAndRestartTimer();
  }

  /// First build: read the system volume for the slider/icon and
  /// pin the player itself to full gain so the system stream is
  /// the only volume (hardware keys, slider, gesture and mute
  /// all move it). Then poll once a second so external changes
  /// (hardware keys, control centre, CEC) move the slider too;
  /// on iOS the hidden MPVolumeView suppresses the system HUD,
  /// so external changes also surface our own hint.
  void _ensureTvVolumeSync() {
    if (_tvVolumeSyncStarted || !_useSystemVolume) return;
    _tvVolumeSyncStarted = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _videoPlayerController?.setVolume(1.0);
      final state = await _tvVolumeService.current();
      if (mounted && state != null) setState(() => _tvVolume = state);
    });
    _volumePollTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      final state = await _tvVolumeService.current();
      if (!mounted || state == null) return;
      final previous = _tvVolume;
      if (previous != null &&
          (previous.effectiveVolume - state.effectiveVolume).abs() < 0.001 &&
          previous.muted == state.muted) {
        return;
      }
      setState(() => _tvVolume = state);
      final volume = state.effectiveVolume;
      if (volume > 0) _lastVolume = volume;
      // Our own slider/gesture writes echo back through the
      // poll; only hint for genuinely external changes.
      final wroteRecently =
          _lastVolumeWriteAt != null &&
          DateTime.now().difference(_lastVolumeWriteAt!) <
              const Duration(milliseconds: 1500);
      if (previous != null && !wroteRecently) {
        _showActionHint(
          state.muted ? '静音' : '音量: ${(volume * 100).toInt()}%',
          volume == 0
              ? LucideIcons.volumeX
              : volume < 0.5
              ? LucideIcons.volume1
              : LucideIcons.volume2,
        );
      }
    });
  }

  Future<void> _adjustTvVolume(TvVolumeAction action) async {
    _lastVolumeWriteAt = DateTime.now();
    _videoPlayerController?.setVolume(1.0);
    final state = await _tvVolumeService.adjust(action);
    if (!mounted || state == null) return;
    setState(() => _tvVolume = state);
    final volume = state.effectiveVolume;
    if (volume > 0) _lastVolume = volume;
    _showActionHint(
      state.muted ? '静音' : '音量: ${(volume * 100).toInt()}%',
      volume == 0
          ? LucideIcons.volumeX
          : volume < 0.5
          ? LucideIcons.volume1
          : LucideIcons.volume2,
    );
  }

  Future<void> _setTvVolume(double fraction) async {
    _lastVolumeWriteAt = DateTime.now();
    _videoPlayerController?.setVolume(1.0);
    // Optimistic local state so the slider tracks the drag; the
    // native read-back (quantised to stream steps) then replaces it.
    setState(() => _tvVolume = TvVolumeState(volume: fraction, muted: false));
    // Coalesce drag writes: one channel call in flight, latest
    // value wins, instead of a call per drag pixel.
    if (_volumeWriteInFlight) {
      _pendingVolumeWrite = fraction;
      return;
    }
    _volumeWriteInFlight = true;
    try {
      var value = fraction;
      while (true) {
        final state = await _tvVolumeService.setVolume(value);
        if (mounted && state != null && _pendingVolumeWrite == null) {
          setState(() => _tvVolume = state);
        }
        final pending = _pendingVolumeWrite;
        if (pending == null || !mounted) break;
        _pendingVolumeWrite = null;
        value = pending;
        _lastVolumeWriteAt = DateTime.now();
      }
    } finally {
      _volumeWriteInFlight = false;
    }
  }

  static bool _isArrowKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight ||
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown;

  bool _changeChannel(int delta) {
    final name = widget.onChannelChange?.call(delta);
    if (name == null) return false;
    _showActionHint(name, LucideIcons.tv);
    return true;
  }

  bool get _tvLive => _isTv && widget.tvLiveConfig != null;

  /// Fresh config on every read: the controls widget inside Chewie
  /// is created once per stream, while channels/guide/favourites
  /// keep changing on the live page behind it.
  TvLiveConfig? get _liveConfig => widget.tvLiveConfig?.call();

  void _openChannelList() {
    final config = _liveConfig;
    if (config == null || config.groups.isEmpty) return;
    // Land on the playing channel in its own category when known,
    // else in 全部频道.
    var group = config.groups.indexWhere(
      (g) => g.name != '全部频道' && g.channels.any((c) => c.selected),
    );
    if (group < 0) {
      group = config.groups.indexWhere(
        (g) => g.channels.any((c) => c.selected),
      );
    }
    if (group < 0) group = 0;
    final channels = config.groups[group].channels;
    final index = channels.indexWhere((c) => c.selected);
    setState(() {
      _showChannelList = true;
      _showSettings = false;
      _listGroup = group;
      _listColumn = 1;
      _listChannel = index < 0 ? 0 : index;
    });
    _scrollListIntoView(jump: true);
  }

  void _closeChannelList() {
    if (!_showChannelList) return;
    setState(() => _showChannelList = false);
    _keyboardFocus.requestFocus();
  }

  void _scrollListIntoView({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showChannelList) return;
      void scroll(ScrollController controller, double offset) {
        if (!controller.hasClients) return;
        // Instant, like the reference TV apps: an animated scroll
        // queued behind every repeat press feels like lag.
        final target = offset.clamp(0.0, controller.position.maxScrollExtent);
        if ((controller.offset - target).abs() > 0.5) {
          controller.jumpTo(target);
        }
      }

      scroll(
        _groupScroll,
        _listGroup * TvLiveChannelOverlay.groupRowHeight - 104,
      );
      scroll(
        _channelScroll,
        _listChannel * TvLiveChannelOverlay.channelRowHeight - 192,
      );
    });
  }

  /// Keys while the channel overlay is open. Root keeps focus;
  /// selection is state, so it cannot be lost in traversal.
  KeyEventResult _handleChannelListKey(LogicalKeyboardKey key, bool repeat) {
    final config = _liveConfig!;
    final groups = config.groups;
    if (groups.isEmpty) {
      _closeChannelList();
      return KeyEventResult.handled;
    }
    final group = groups[_listGroup.clamp(0, groups.length - 1)];
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
      case LogicalKeyboardKey.arrowDown:
        final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        if (_listColumn == 0) {
          // 一级分类 column: up/down switches category, the
          // channel cursor lands on the playing channel there.
          final next = (_listGroup + delta) % groups.length;
          final channels = groups[next].channels;
          final selected = channels.indexWhere((c) => c.selected);
          setState(() {
            _listGroup = next;
            _listChannel = selected >= 0
                ? selected
                : _listChannel.clamp(
                    0,
                    channels.isEmpty ? 0 : channels.length - 1,
                  );
          });
        } else {
          if (group.channels.isEmpty) return KeyEventResult.handled;
          setState(() {
            _listChannel = (_listChannel + delta) % group.channels.length;
            if (_listChannel < 0) _listChannel += group.channels.length;
          });
        }
        _scrollListIntoView();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        if (_listColumn == 1) {
          setState(() => _listColumn = 0);
          _scrollListIntoView();
        } else {
          _closeChannelList();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        if (_listColumn == 0) {
          setState(() => _listColumn = 1);
          _scrollListIntoView();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.select:
      case LogicalKeyboardKey.enter:
        if (repeat) return KeyEventResult.handled;
        if (_listColumn == 0) {
          setState(() => _listColumn = 1);
          return KeyEventResult.handled;
        }
        if (group.channels.isNotEmpty) {
          final channel =
              group.channels[_listChannel.clamp(0, group.channels.length - 1)];
          config.onChannelSelected(channel.index);
          _showActionHint(
            '${channel.numberLabel}  ${channel.name}',
            LucideIcons.tv,
          );
        }
        _closeChannelList();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
      case LogicalKeyboardKey.goBack:
        _closeChannelList();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.contextMenu:
        if (!repeat) _openSettings();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.handled;
    }
  }

  /// Dedicated remote media keys, honored wherever focus sits inside
  /// the player. Returns true when the key was consumed.
  bool _handleMediaKey(LogicalKeyboardKey key, {required bool repeat}) {
    // TV detail page: media play / menu key from inside the preview
    // player enters fullscreen via the page (batch A), instead of
    // toggling pause/settings. Fullscreen, settings overlay and the
    // lock keep their original media-key behaviour.
    if (_isTv &&
        !_isLocked &&
        !_showSettings &&
        _chewieController?.isFullScreen != true &&
        widget.onTvMediaPlayKey != null &&
        (key == LogicalKeyboardKey.mediaPlay ||
            key == LogicalKeyboardKey.mediaPlayPause ||
            key == LogicalKeyboardKey.contextMenu)) {
      if (!repeat) widget.onTvMediaPlayKey!.call();
      return true;
    }
    final player = _videoPlayerController;
    switch (key) {
      case LogicalKeyboardKey.mediaPlay:
        if (!repeat && player != null && !player.value.isPlaying) {
          _togglePlayPause();
        }
        return true;
      case LogicalKeyboardKey.mediaPause:
        if (!repeat && player != null && player.value.isPlaying) {
          _togglePlayPause();
        }
        return true;
      case LogicalKeyboardKey.mediaPlayPause:
        if (!repeat) _togglePlayPause();
        return true;
      case LogicalKeyboardKey.mediaFastForward:
        if (!widget.isLive) _seekByKey(1, repeat: repeat);
        return true;
      case LogicalKeyboardKey.mediaRewind:
        if (!widget.isLive) _seekByKey(-1, repeat: repeat);
        return true;
      case LogicalKeyboardKey.mediaTrackNext:
        if (repeat) return true;
        if (widget.onNextEpisode != null) {
          widget.onNextEpisode!.call();
          return true;
        }
        return _changeChannel(1);
      case LogicalKeyboardKey.mediaTrackPrevious:
        if (repeat) return true;
        return _changeChannel(-1);
      case LogicalKeyboardKey.channelUp:
        return _changeChannel(1);
      case LogicalKeyboardKey.channelDown:
        return _changeChannel(-1);
      case LogicalKeyboardKey.contextMenu:
        // Remote menu key: opens settings (live settings on the
        // TV live page).
        if (!repeat) {
          if (_showSettings) {
            _closeSettingsLayer();
          } else {
            _openSettings();
          }
        }
        return true;
      default:
        return false;
    }
  }

  /// Keyboard handling for non-TV (desktop/phone). Returns true when
  /// consumed so the caller can mark the event handled — previously
  /// these keys also fell through to focus traversal, so one arrow
  /// press both seeked and moved focus on undetected TV boxes.
  bool _handleKeyEvent(KeyEvent event) {
    if (event is KeyUpEvent) {
      _seekRepeatCount = 0;
      return false;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final repeat = event is KeyRepeatEvent;
    final key = event.logicalKey;
    if (_isLocked && key != LogicalKeyboardKey.keyL) {
      return _handleMediaKey(key, repeat: repeat) ||
          key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.select ||
          _isArrowKey(key);
    }
    if (_handleMediaKey(key, repeat: repeat)) return true;
    switch (key) {
      case LogicalKeyboardKey.space:
      case LogicalKeyboardKey.select:
        if (!repeat) _togglePlayPause();
        return true;
      case LogicalKeyboardKey.arrowLeft:
        if (!widget.isLive) _seekByKey(-1, repeat: repeat);
        return true;
      case LogicalKeyboardKey.arrowRight:
        if (!widget.isLive) _seekByKey(1, repeat: repeat);
        return true;
      case LogicalKeyboardKey.arrowUp:
        _volumeByKey(1);
        return true;
      case LogicalKeyboardKey.arrowDown:
        _volumeByKey(-1);
        return true;
      case LogicalKeyboardKey.keyL:
        if (!repeat) {
          setState(() => _isLocked = !_isLocked);
          _showActionHint(
            _isLocked ? '已上锁' : '已解锁',
            _isLocked ? LucideIcons.lock : LucideIcons.unlock,
          );
          _cancelAndRestartTimer();
        }
        return true;
      default:
        return false;
    }
  }

  bool _exitDialogOpen = false;

  /// TV live back: ask first (Jason: one stray press dumped him
  /// back home). Default focus stays on 继续看.
  Future<void> _confirmExitLive() async {
    if (_exitDialogOpen || !mounted) return;
    // Fullscreen back just leaves fullscreen; the confirm guards
    // leaving the live page itself.
    if (_chewieController?.isFullScreen == true) {
      _chewieController?.exitFullScreen();
      return;
    }
    _exitDialogOpen = true;
    final exit = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('退出直播？'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续看'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('退出直播'),
          ),
        ],
      ),
    );
    _exitDialogOpen = false;
    if (exit == true && mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
  }

  KeyEventResult _handleRemoteKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      _seekRepeatCount = 0;
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final repeat = event is KeyRepeatEvent;
    final key = event.logicalKey;

    // TV remote volume keys adjust the system media volume (and the
    // slider/icon follow it). Consumed here so the system does not
    // also adjust it a second time; outside the player the native
    // volumeControlStream handles the same keys. Non-TV platforms
    // never reach this branch and keep their system handling.
    final volumeAction = _isTv ? tvVolumeActionForKey(key) : null;
    if (volumeAction != null) {
      if (!(repeat && volumeAction == TvVolumeAction.toggleMute)) {
        _adjustTvVolume(volumeAction);
      }
      return KeyEventResult.handled;
    }

    // TV live channel overlay owns the D-pad while open.
    if (_showChannelList && _tvLive) {
      return _handleChannelListKey(key, repeat);
    }

    // Settings overlay: back closes one layer instead of leaving the
    // page/fullscreen; other keys traverse the overlay items.
    if (_showSettings) {
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack) {
        return _closeSettingsLayer()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      return _handleMediaKey(key, repeat: repeat)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    if (!_isTv) {
      return _handleKeyEvent(event)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    // TV from here. Media/channel/menu keys work from any focus inside
    // the player; D-pad and confirm only act when the root player node
    // itself is focused, otherwise they traverse buttons/slider.
    if (_isLocked) {
      return _handleMediaKey(key, repeat: repeat) ||
              key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter ||
              _isArrowKey(key)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (_handleMediaKey(key, repeat: repeat)) {
      return KeyEventResult.handled;
    }
    if (!node.hasPrimaryFocus) {
      final primary = FocusManager.instance.primaryFocus;
      if (key == LogicalKeyboardKey.arrowDown &&
          primary != null &&
          _barFocus.values.contains(primary) &&
          _chewieController?.isFullScreen == true) {
        _hideControls();
        _keyboardFocus.requestFocus();
        return KeyEventResult.handled;
      }
      // Arrows traverse the visible buttons/slider geometrically and
      // confirm activates the focused button (RemoteAction/ListTile).
      return KeyEventResult.ignored;
    }

    final isFullScreen = _chewieController?.isFullScreen == true;
    switch (key) {
      case LogicalKeyboardKey.select:
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.space:
        if (!repeat) {
          if (_tvLive && key != LogicalKeyboardKey.space) {
            // Live picture (immersive, no sidebar): confirm shows
            // the channel list (Jason); pause stays on the media
            // play/pause key.
            _openChannelList();
          } else if (!isFullScreen) {
            _toggleFullScreen();
          } else {
            _togglePlayPause();
          }
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.arrowRight:
        if (_tvLive) {
          // Immersive live: left/right both summon the channel
          // list, there is no sidebar beside the picture any more.
          if (!repeat) _openChannelList();
          return KeyEventResult.handled;
        }
        if (!isFullScreen) {
          return KeyEventResult.ignored;
        }
        if (widget.isLive) {
          _cancelAndRestartTimer();
        } else {
          _seekByKey(
            key == LogicalKeyboardKey.arrowRight ? 1 : -1,
            repeat: repeat,
          );
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
      case LogicalKeyboardKey.arrowDown:
        if (_tvLive && widget.onChannelChange != null) {
          // Preview and fullscreen alike: up/down zaps directly,
          // direction per the user's 上下换台方向 preference.
          final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
          _changeChannel(_liveConfig?.zapInverted == true ? -delta : delta);
          return KeyEventResult.handled;
        }
        if (!isFullScreen) return KeyEventResult.ignored;
        if (widget.isLive &&
            widget.onChannelChange != null &&
            !_displayToggles) {
          // Fullscreen live with the bar hidden: up = previous
          // channel, down = next (list order), wrapping around.
          // Left/right summons the bar; once it is visible, up/down
          // moves focus into it like VOD.
          _changeChannel(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
        } else {
          // Enter the bottom bar so settings/episode/etc. can be
          // chosen with left/right and confirm. Left/right from the
          // root keeps seeking (+/-10s, hold to accelerate) whether
          // the bar is shown or hidden.
          _focusControlBar();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyL:
        if (!repeat) {
          setState(() => _isLocked = !_isLocked);
          _showActionHint(
            _isLocked ? '已上锁' : '已解锁',
            _isLocked ? LucideIcons.lock : LucideIcons.unlock,
          );
          _cancelAndRestartTimer();
        }
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild when native TV detection resolves so key handling and
    // layout switch to TV behavior without restarting playback.
    ref.watch(androidTvProvider);
    _ensureTvVolumeSync();
    if (widget.tvPreview) {
      // Ambient preview: buffering spinner only. No control bar
      // (it overflowed the small window) and nothing focusable.
      // The inline instance stays mounted behind the fullscreen
      // route with isFullScreen true, so width distinguishes the
      // preview box (<=560) from the fullscreen controls instance.
      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 640) {
            return _buildControls(context);
          }
          final buffering =
              _latestValue == null ||
              !_latestValue!.isInitialized ||
              _latestValue!.isBuffering;
          return buffering
              ? const Center(
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : const SizedBox.expand();
        },
      );
    }
    return _buildControls(context);
  }

  Widget _buildControls(BuildContext context) {
    if (_latestValue?.hasError ?? false) {
      _reclaimLiveFocus();
      return PopScope(
        canPop: !_showSettings && !_showChannelList && !_tvLive,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          if (_showChannelList) {
            _closeChannelList();
          } else if (_showSettings) {
            _closeSettingsLayer();
          } else if (_tvLive) {
            _confirmExitLive();
          }
        },
        child: Focus(
          focusNode: _keyboardFocus,
          onKeyEvent: _handleRemoteKey,
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      LucideIcons.alertCircle,
                      color: Colors.white70,
                      size: 32,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '播放出错',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Text(
                        describePlaybackError(_latestValue?.errorDescription),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: widget.onRetry,
                      child: const Text(
                        '点击重试',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                    if (_tvLive)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          '上下换台 · 确定频道列表 · 菜单设置',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              // Menu/channel overlays must open above the error
              // picture too, or a dead channel traps the remote.
              if (_showSettings && !_isLocked) _buildSettingsOverlay(),
              if (_showChannelList && widget.tvLiveConfig != null)
                TvLiveChannelOverlay(
                  groups: _liveConfig!.groups,
                  groupIndex: _listGroup,
                  channelIndex: _listChannel,
                  focusColumn: _listColumn,
                  groupScroll: _groupScroll,
                  channelScroll: _channelScroll,
                ),
            ],
          ),
        ),
      );
    }

    return TvFocusTraversalGroup(
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        },
        child: PopScope(
          // Back closes the settings overlay layer first; only then does
          // it exit fullscreen / leave the page.
          canPop: !_showSettings && !_showChannelList && !_tvLive,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            if (_showChannelList) {
              _closeChannelList();
            } else if (_showSettings) {
              _closeSettingsLayer();
            } else if (_tvLive) {
              _confirmExitLive();
            }
          },
          child: Focus(
            focusNode: _keyboardFocus,
            onKeyEvent: _handleRemoteKey,
            child: MouseRegion(
              // Windows playback: cursor hides after
              // cursorAutoHideDelay without movement (see
              // _startHideTimer); moving the mouse shows it again.
              cursor: _cursorHidden
                  ? SystemMouseCursors.none
                  : MouseCursor.defer,
              onHover: (_) => _cancelAndRestartTimer(),
              onExit: (_) {
                if (_cursorHidden) setState(() => _cursorHidden = false);
              },
              child: GestureDetector(
                onTap: () {
                  if (_isLocked) {
                    _cancelAndRestartTimer();
                    return;
                  }
                  if (_showSettings) {
                    _closeSettingsLayer();
                  } else if (_displayToggles) {
                    _hideControls();
                  } else {
                    _cancelAndRestartTimer();
                  }
                },
                child: AbsorbPointer(
                  absorbing:
                      widget.enhancedSettings == null &&
                      !_displayToggles &&
                      !_showSettings,
                  child: Stack(
                    children: [
                      if (_latestValue == null ||
                          !_latestValue!.isInitialized ||
                          _latestValue!.isBuffering)
                        const Center(
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        ),

                      _buildHitArea(),

                      // 中央提示
                      if (_showHint)
                        Center(
                          child: AnimatedOpacity(
                            opacity: _showHint ? 1.0 : 0.0,
                            duration: const Duration(milliseconds: 200),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    _hintIcon,
                                    color: Colors.white,
                                    size: 32,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _hintText,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      if (_showSettings && !_isLocked) _buildSettingsOverlay(),

                      if (_showChannelList && widget.tvLiveConfig != null)
                        TvLiveChannelOverlay(
                          groups: _liveConfig!.groups,
                          groupIndex: _listGroup,
                          channelIndex: _listChannel,
                          focusColumn: _listColumn,
                          groupScroll: _groupScroll,
                          channelScroll: _channelScroll,
                        ),

                      // TV live preview: picture + one hint strip,
                      // no control bars over the programme.
                      if (widget.tvLiveConfig != null &&
                          _isTv &&
                          _chewieController?.isFullScreen != true &&
                          !_showChannelList &&
                          !_showSettings)
                        _buildLivePreviewHint(),

                      if (!_showSettings &&
                          !(widget.tvLiveConfig != null &&
                              _isTv &&
                              _chewieController?.isFullScreen != true)) ...[
                        // Hidden bars must not be reachable by the remote:
                        // ExcludeFocus keeps focus off invisible buttons and
                        // the progress slider while opacity is 0.
                        ExcludeFocus(
                          excluding: !_displayToggles,
                          child: IgnorePointer(
                            ignoring: !_displayToggles,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: <Widget>[
                                _buildTopBar(context),
                                _buildBottomBar(context),
                              ],
                            ),
                          ),
                        ),
                        ExcludeFocus(
                          excluding: !_displayToggles,
                          child: IgnorePointer(
                            ignoring: !_displayToggles,
                            child: _buildLockButton(),
                          ),
                        ),
                      ],

                      // TV, embedded (not fullscreen): the whole player
                      // gets a strong frame while it holds remote focus,
                      // plus a hint of what confirm does. In fullscreen
                      // the root node is the resting state, so no frame.
                      if (_isTv &&
                          !_tvLive &&
                          _rootFocused &&
                          _chewieController?.isFullScreen != true)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              key: const ValueKey('tv-player-focus-frame'),
                              position: DecorationPosition.foreground,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: RemoteAction.focusBorderColor,
                                  width: 3.5,
                                ),
                              ),
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: Container(
                                  margin: const EdgeInsets.only(top: 12),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: .72),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: const Text(
                                    '播放器 · 确认键全屏',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLivePreviewHint() {
    final config = _liveConfig!;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 14),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      config.currentLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (config.currentProgramme != null)
                      Text(
                        config.currentProgramme!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
              const Text(
                '上下换台 · 确定频道列表 · 菜单设置 · 返回退出',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLockButton() {
    return AnimatedOpacity(
      opacity: _displayToggles ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 300),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(left: 24),
          child: _buildIconBtn(
            _isLocked ? LucideIcons.lock : LucideIcons.unlock,
            () {
              setState(() => _isLocked = !_isLocked);
              _showActionHint(
                _isLocked ? '已上锁' : '已解锁',
                _isLocked ? LucideIcons.lock : LucideIcons.unlock,
              );
              _cancelAndRestartTimer();
            },
            size: 26,
            focusKey: 'lock',
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsOverlay() {
    return Positioned(
      right: 0,
      top: 0,
      bottom: 0,
      child: GestureDetector(
        onTap: () {}, // 拦截点击，防止冒泡到顶层导致面板关闭
        behavior: HitTestBehavior.opaque,
        child: Theme(
          data: ThemeData(brightness: Brightness.dark),
          child: Container(
            width: widget.tvLiveConfig != null ? 300 : 220,
            color: Colors.black.withValues(alpha: 0.9),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      RemoteAction(
                        autofocus: _isTv,
                        onActivate: _closeSettingsLayer,
                        child: GestureDetector(
                          onTap: _closeSettingsLayer,
                          child: const Padding(
                            padding: EdgeInsets.all(4),
                            child: Icon(
                              LucideIcons.chevronLeft,
                              color: Colors.white70,
                              size: 16,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _showSpeedSubMenu
                            ? '播放倍速'
                            : _showAspectSubMenu
                            ? '画面比例'
                            : _showInfoSubMenu
                            ? '播放信息'
                            : _showKernelSubMenu
                            ? '切换播放器'
                            : _liveSubMenu == 'source'
                            ? '直播源'
                            : _liveSubMenu == 'line'
                            ? '线路'
                            : _liveSubMenu == 'kernel'
                            ? '播放器内核'
                            : widget.tvLiveConfig != null
                            ? '直播设置'
                            : '播放设置',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                Expanded(
                  child: _showSpeedSubMenu
                      ? _buildSpeedList()
                      : _showAspectSubMenu
                      ? _buildAspectList()
                      : _showKernelSubMenu
                      ? _buildKernelList()
                      : _showInfoSubMenu && _videoPlayerController != null
                      ? PlaybackInfoView(
                          video: _videoPlayerController!,
                          detailed: true,
                        )
                      : _liveSubMenu != null && widget.tvLiveConfig != null
                      ? _buildLiveSubMenuList()
                      : widget.tvLiveConfig != null
                      ? _buildLiveSettingsList()
                      : _buildMainSettingsList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// TV live menu (menu key): source, line, guide, favourite,
  /// aspect, mirror, kernel — everything live needs, remote-first.
  Widget _buildLiveSettingsList() {
    final config = _liveConfig!;
    final display = widget.displaySettings;
    var first = true;
    Widget item({
      required String title,
      String? subtitle,
      Widget? trailing,
      VoidCallback? onTap,
    }) {
      final node = first ? _settingsEntryFocus : null;
      first = false;
      return _buildSettingItem(
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        onTap: onTap,
        focusNode: node,
      );
    }

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (config.sourceNames.isNotEmpty)
          item(
            title: '直播源',
            subtitle:
                config.sourceNames[config.sourceIndex.clamp(
                  0,
                  config.sourceNames.length - 1,
                )],
            trailing: const Icon(
              LucideIcons.chevronRight,
              color: Colors.white38,
              size: 12,
            ),
            onTap: () => _openSubMenu(() => _liveSubMenu = 'source'),
          ),
        item(
          title: '线路',
          subtitle: config.lineCount > 1
              ? '线路${config.lineIndex + 1} / 共${config.lineCount}条'
              : '单线路',
          trailing: config.lineCount > 1
              ? const Icon(
                  LucideIcons.chevronRight,
                  color: Colors.white38,
                  size: 12,
                )
              : null,
          onTap: config.lineCount > 1
              ? () => _openSubMenu(() => _liveSubMenu = 'line')
              : null,
        ),
        if (config.onShowGuide != null)
          item(
            title: '节目单',
            onTap: () {
              _closeSettingsLayer();
              config.onShowGuide!(context);
            },
          ),
        if (config.onToggleFavorite != null)
          item(
            title: config.currentFavorite ? '取消收藏当前频道' : '收藏当前频道',
            trailing: Icon(
              config.currentFavorite ? Icons.favorite : Icons.favorite_border,
              size: 16,
              color: config.currentFavorite ? Colors.redAccent : Colors.white54,
            ),
            onTap: () {
              config.onToggleFavorite!();
              setState(() {});
            },
          ),
        if (display != null) ...[
          item(
            title: '画面比例',
            subtitle: display.aspectMode.label,
            onTap: () => _openSubMenu(() => _showAspectSubMenu = true),
          ),
          item(
            title: '画面反转',
            subtitle: display.mirror ? '已反转' : '正常',
            trailing: Transform.scale(
              scale: 0.7,
              child: ZenSwitch(
                value: display.mirror,
                onChanged: (value) => setState(() => display.setMirror(value)),
              ),
            ),
            onTap: () => setState(() => display.setMirror(!display.mirror)),
          ),
        ],
        if (config.kernelLabels.isNotEmpty)
          item(
            title: '播放器内核',
            subtitle:
                config.kernelLabels[config.kernelIndex.clamp(
                  0,
                  config.kernelLabels.length - 1,
                )],
            trailing: const Icon(
              LucideIcons.chevronRight,
              color: Colors.white38,
              size: 12,
            ),
            onTap: () => _openSubMenu(() => _liveSubMenu = 'kernel'),
          ),
        if (config.onToggleZapDirection != null)
          item(
            title: '上下换台方向',
            subtitle: config.zapInverted ? '上键下一台' : '上键上一台',
            trailing: Transform.scale(
              scale: 0.7,
              child: ZenSwitch(
                value: config.zapInverted,
                onChanged: (_) {
                  config.onToggleZapDirection!();
                  setState(() {});
                },
              ),
            ),
            onTap: () {
              config.onToggleZapDirection!();
              setState(() {});
            },
          ),
        item(
          title: '播放信息',
          onTap: () => setState(() => _showInfoSubMenu = true),
        ),
      ],
    );
  }

  Widget _buildLiveSubMenuList() {
    final config = _liveConfig!;
    final (labels, selected, onSelected) = switch (_liveSubMenu) {
      'source' => (
        config.sourceNames,
        config.sourceIndex,
        config.onSourceSelected,
      ),
      'line' => (
        [for (var i = 0; i < config.lineCount; i++) '线路${i + 1}'],
        config.lineIndex,
        config.onLineSelected,
      ),
      _ => (config.kernelLabels, config.kernelIndex, config.onKernelSelected),
    };
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        for (final (index, label) in labels.indexed)
          _buildSettingItem(
            focusNode: index == 0 ? _submenuEntryFocus : null,
            title: label,
            trailing: index == selected
                ? const Icon(
                    Icons.check,
                    size: 18,
                    color: Colors.lightBlueAccent,
                  )
                : null,
            onTap: () {
              onSelected?.call(index);
              setState(() => _liveSubMenu = null);
              _afterFrame(() {
                if (_showSettings) _settingsEntryFocus.requestFocus();
              });
            },
          ),
      ],
    );
  }

  /// Kernel switch: same list shape as the TV live
  /// kernel submenu — check marks the current kernel quietly,
  /// the strong focus frame stays unique.
  Widget _buildKernelList() {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        for (final (index, label) in widget.kernelLabels.indexed)
          _buildSettingItem(
            focusNode: index == 0 ? _submenuEntryFocus : null,
            title: label,
            trailing: index == widget.kernelIndex
                ? const Icon(
                    Icons.check,
                    size: 18,
                    color: Colors.lightBlueAccent,
                  )
                : null,
            onTap: () {
              widget.onKernelSelected?.call(index);
              setState(() => _showKernelSubMenu = false);
              _afterFrame(() {
                if (_showSettings) _settingsEntryFocus.requestFocus();
              });
            },
          ),
      ],
    );
  }

  Widget _buildMainSettingsList() {
    var first = true;
    Widget item({
      required String title,
      String? subtitle,
      Widget? trailing,
      VoidCallback? onTap,
      Color? textColor,
    }) {
      final node = first ? _settingsEntryFocus : null;
      first = false;
      return _buildSettingItem(
        title: title,
        subtitle: subtitle,
        trailing: trailing,
        onTap: onTap,
        textColor: textColor,
        focusNode: node,
      );
    }

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (widget.displaySettings case final display?) ...[
          item(
            title: '画面比例',
            subtitle: display.aspectMode.label,
            onTap: () => _openSubMenu(() => _showAspectSubMenu = true),
          ),
          item(
            title: '播放信息',
            onTap: () => setState(() => _showInfoSubMenu = true),
          ),
          item(
            title: '显示信息栏',
            onTap: () => setState(
              () => display.setShowPlaybackInfo(!display.showPlaybackInfo),
            ),
            trailing: Switch(
              value: display.showPlaybackInfo,
              onChanged: (value) =>
                  setState(() => display.setShowPlaybackInfo(value)),
            ),
          ),
        ],
        if (widget.onPlaybackEngineChanged != null &&
            widget.kernelLabels.isEmpty)
          item(
            title: '播放内核',
            subtitle: widget.playbackEngineLabel,
            onTap: _pickPlaybackEngine,
          ),
        if (widget.kernelLabels.isNotEmpty)
          item(
            title: '切换播放器',
            subtitle:
                widget.kernelLabels[widget.kernelIndex.clamp(
                  0,
                  widget.kernelLabels.length - 1,
                )],
            trailing: const Icon(
              LucideIcons.chevronRight,
              color: Colors.white38,
              size: 12,
            ),
            onTap: () => _openSubMenu(() => _showKernelSubMenu = true),
          ),
        if (widget.enhancedSettings case final settings?) ...[
          if (_videoPlayerController case final video?
              when IduanJuDevice.supportsPip &&
                  IduanJuDevice.playerId(video) >= 0)
            item(title: '系统画中画', onTap: _openPictureInPicture),
          if (supportsIduanJuSharpness)
            item(
              title: '实时锐化',
              subtitle: ['关闭', '标准', '强效'][settings.sharpness],
              onTap: () => settings.setSharpness((settings.sharpness + 1) % 3),
            ),
          item(title: '音轨', onTap: () => _pickTrack('audio')),
          item(title: '字幕', onTap: () => _pickTrack('subtitle')),
          if (_chewieController?.isLive != true)
            item(title: '弹幕与样式', onTap: _danmakuSettings),
        ],
        item(
          title: '播放倍速',
          subtitle: '${_latestValue?.playbackSpeed}x',
          trailing: const Icon(
            LucideIcons.chevronRight,
            color: Colors.white38,
            size: 12,
          ),
          onTap: () => _openSubMenu(() => _showSpeedSubMenu = true),
        ),
        item(
          title: '去广告',
          subtitle: widget.adBlockingStatus,
          onTap: () => widget.onAdBlockingToggle?.call(),
          trailing: Transform.scale(
            scale: 0.7,
            child: ZenSwitch(
              value: widget.isAdBlockingEnabled,
              onChanged: (val) => widget.onAdBlockingToggle?.call(),
            ),
          ),
        ),
        item(
          title: '跳过片头片尾',
          onTap: () {
            final newConfig = SkipConfig(
              enable: !_localSkipConfig.enable,
              introTime: _localSkipConfig.introTime,
              outroTime: _localSkipConfig.outroTime,
            );
            setState(() => _localSkipConfig = newConfig);
            widget.onSkipConfigChange?.call(newConfig);
          },
          trailing: Transform.scale(
            scale: 0.7,
            child: ZenSwitch(
              value: _localSkipConfig.enable,
              onChanged: (val) {
                final newConfig = SkipConfig(
                  enable: val,
                  introTime: _localSkipConfig.introTime,
                  outroTime: _localSkipConfig.outroTime,
                );
                setState(() => _localSkipConfig = newConfig);
                widget.onSkipConfigChange?.call(newConfig);
              },
            ),
          ),
        ),
        const Divider(color: Colors.white12, height: 10),
        item(
          title: '设当前为片头',
          subtitle: _localSkipConfig.introTime > 0
              ? '${_localSkipConfig.introTime}s'
              : '未设置',
          onTap: () {
            final currentPos =
                _videoPlayerController?.value.position.inSeconds ?? 0;
            final newConfig = SkipConfig(
              enable: true,
              introTime: currentPos,
              outroTime: _localSkipConfig.outroTime,
            );
            setState(() => _localSkipConfig = newConfig);
            widget.onSkipConfigChange?.call(newConfig);
          },
        ),
        item(
          title: '设当前为片尾',
          subtitle: _localSkipConfig.outroTime > 0
              ? '跳过最后 ${_localSkipConfig.outroTime}s'
              : '未设置',
          onTap: () {
            final currentPos =
                _videoPlayerController?.value.position.inSeconds ?? 0;
            final total = _videoPlayerController?.value.duration.inSeconds ?? 0;
            if (total > 0) {
              final newConfig = SkipConfig(
                enable: true,
                introTime: _localSkipConfig.introTime,
                outroTime: total - currentPos,
              );
              setState(() => _localSkipConfig = newConfig);
              widget.onSkipConfigChange?.call(newConfig);
            }
          },
        ),
        item(
          title: '重置跳过设置',
          onTap: () {
            const newConfig = SkipConfig(
              enable: false,
              introTime: 0,
              outroTime: 0,
            );
            setState(() => _localSkipConfig = newConfig);
            widget.onSkipConfigChange?.call(newConfig);
          },
          textColor: Colors.redAccent,
        ),
      ],
    );
  }

  Widget _buildAspectList() => ListView(
    padding: EdgeInsets.zero,
    children: [
      for (final (index, mode) in VideoAspectMode.values.indexed)
        _buildSettingItem(
          focusNode: index == 0 ? _submenuEntryFocus : null,
          title: mode.label,
          trailing: widget.displaySettings?.aspectMode == mode
              ? const Icon(Icons.check, size: 18, color: Colors.lightBlueAccent)
              : null,
          onTap: () => setState(() {
            widget.displaySettings?.setAspectMode(mode);
            _showAspectSubMenu = false;
          }),
        ),
    ],
  );

  Future<void> _pickPlaybackEngine() async {
    setState(() => _showSettings = false);
    final selected = await showDialog<IosPlaybackEngine>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('播放内核'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Text('高码率视频卡顿、音画不同步或格式不支持时，可切换播放器。切换会保留进度。'),
          ),
          for (final engine in IosPlaybackEngine.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, engine),
              child: Text(
                '${engine == widget.playbackEngine ? '✓ ' : ''}${engine.label}',
              ),
            ),
        ],
      ),
    );
    if (mounted && selected != null) {
      widget.onPlaybackEngineChanged?.call(selected);
    }
  }

  Future<void> _openPictureInPicture() async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _showSettings = false);
    if (await widget.onPictureInPicture?.call() != true && messenger.mounted) {
      messenger.showSnackBar(const SnackBar(content: Text('此设备或播放线路无法开启画中画')));
    }
  }

  Future<void> _pickTrack(String kind) async {
    final video = _videoPlayerController;
    if (video == null) return;
    final subtitle = kind == 'subtitle';
    try {
      final tracks = await IduanJuDevice.tracks(
        IduanJuDevice.playerId(video),
        kind,
      );
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(subtitle ? '字幕' : '音轨'),
          children: [
            for (final track in tracks)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, track['id']),
                child: Text(
                  '${track['selected'] == true ? '✓  ' : ''}${track['label']}',
                ),
              ),
            if (subtitle) ...[
              for (final (index, track) in widget.externalSubtitles.indexed)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, 'external:$index'),
                  child: Text(track.label),
                ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'off'),
                child: const Text('关闭字幕'),
              ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, 'import'),
                child: const Text('导入 SRT / VTT'),
              ),
            ] else if (tracks.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('当前线路没有可选音轨'),
              ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == 'import' || choice.startsWith('external:')) {
        final ClosedCaptionFile? captions;
        if (choice == 'import') {
          if (!mounted) return;
          captions = await pickCaptions(context, ref);
        } else {
          captions = await widget
              .externalSubtitles[int.parse(choice.split(':').last)]
              .load();
        }
        if (!mounted || captions == null) return;
        await widget.onTrackSelected?.call(kind, 'off');
        if (mounted) await video.setClosedCaptionFile(Future.value(captions));
      } else {
        await widget.onTrackSelected?.call(kind, choice);
      }
    } catch (error) {
      if (mounted) _showToolError(error);
    }
  }

  Future<void> _danmakuSettings() async {
    final settings = widget.enhancedSettings!;
    final import = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('弹幕与样式'),
        content: ListenableBuilder(
          listenable: settings,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                title: const Text('显示弹幕'),
                value: settings.showDanmaku,
                onChanged: (value) => settings.setDanmaku(enabled: value),
              ),
              const Text('字号'),
              Slider(
                value: settings.danmakuSize,
                min: 14,
                max: 34,
                divisions: 10,
                label: settings.danmakuSize.round().toString(),
                onChanged: (value) => settings.setDanmaku(size: value),
              ),
              const Text('透明度'),
              Slider(
                value: settings.danmakuOpacity,
                min: .25,
                max: 1,
                divisions: 15,
                label: '${(settings.danmakuOpacity * 100).round()}%',
                onChanged: (value) => settings.setDanmaku(opacity: value),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('导入 XML / JSON'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
    if (!mounted || import != true) return;
    try {
      final rows = await pickDanmaku(context, ref);
      if (mounted && rows != null) {
        widget.onDanmakuLoaded?.call(rows);
        settings.setDanmaku(enabled: true);
      }
    } catch (error) {
      if (mounted) _showToolError(error);
    }
  }

  void _showToolError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error is FormatException ? error.message : '无法完成当前播放操作'),
      ),
    );
  }

  Widget _buildSpeedList() {
    final List<double> speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
    return ListView(
      padding: EdgeInsets.zero,
      children: speeds.indexed.map((entry) {
        final (index, speed) = entry;
        final isSelected = _latestValue?.playbackSpeed == speed;
        return Container(
          color: isSelected
              ? Colors.greenAccent.withValues(alpha: 0.1)
              : Colors.transparent,
          child: _buildSettingItem(
            focusNode: index == 0 ? _submenuEntryFocus : null,
            title: '${speed}x',
            textColor: isSelected ? Colors.greenAccent : Colors.white,
            trailing: isSelected
                ? const Icon(
                    LucideIcons.check,
                    color: Colors.greenAccent,
                    size: 14,
                  )
                : null,
            onTap: () {
              _videoPlayerController?.setPlaybackSpeed(speed);
              widget.onPlaybackSpeedChanged?.call(speed);
              setState(() => _showSpeedSubMenu = false);
            },
          ),
        );
      }).toList(),
    );
  }

  Widget _buildSettingItem({
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    Color? textColor,
    FocusNode? focusNode,
  }) {
    return TvFocusBorder(
      borderRadius: 0,
      child: ListTile(
        focusNode: focusNode,
        // TV: blue outline only, no fill. Non-TV keeps the soft fill.
        focusColor: _isTv ? Colors.transparent : Colors.white24,
        title: Text(
          title,
          style: TextStyle(
            color: textColor ?? Colors.white,
            fontSize: widget.tvLiveConfig != null ? 16 : 12,
          ),
        ),
        subtitle: subtitle != null
            ? Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white54,
                  fontSize: widget.tvLiveConfig != null ? 12 : 9,
                ),
              )
            : null,
        trailing: trailing == null
            ? null
            : ExcludeFocus(excluding: onTap != null && _isTv, child: trailing),
        onTap: onTap,
        dense: true,
        visualDensity: VisualDensity.compact,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final isFullScreen = _chewieController?.isFullScreen ?? false;
    if (!isFullScreen) return const SizedBox.shrink();

    return AnimatedOpacity(
      opacity: _displayToggles ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 300),
      child: Container(
        height: _barHeight + 40,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Row(
          children: [
            _buildIconBtn(
              LucideIcons.chevronLeft,
              widget.onExitFullScreen,
              size: 28,
              focusKey: 'back',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context) {
    final isLive = _chewieController?.isLive ?? false;
    return AnimatedOpacity(
      opacity: _displayToggles ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 300),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Colors.black.withValues(alpha: 0.6), Colors.transparent],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_displayToggles &&
                widget.displaySettings?.showPlaybackInfo == true &&
                _videoPlayerController != null)
              Align(
                alignment: Alignment.centerLeft,
                child: PlaybackInfoView(video: _videoPlayerController!),
              ),
            _buildProgressBar(),
            const SizedBox(height: 8),
            if (!_isLocked)
              LayoutBuilder(
                builder: (context, constraints) {
                  final compact =
                      constraints.maxWidth <
                      (widget.onChooseEpisode == null ? 280 : 360);
                  final actions = [
                    if (_videoPlayerController != null)
                      _buildPlayPause(_videoPlayerController!),
                    if (widget.hasNextEpisode && widget.onNextEpisode != null)
                      _buildIconBtn(
                        LucideIcons.stepForward,
                        widget.onNextEpisode!,
                        focusKey: 'next',
                      ),
                    if (_videoPlayerController != null)
                      _buildVolumeButton(context),
                    const SizedBox(width: 8),
                    _buildPosition(context),
                    if (!compact) const Spacer(),
                    if (!isLive || widget.displaySettings != null)
                      _buildIconBtn(
                        LucideIcons.settings,
                        _openSettings,
                        focusKey: 'settings',
                      ),
                    if (widget.onChooseEpisode case final choose?)
                      TextButton(
                        focusNode: _barNode('episode'),
                        onPressed: choose,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(48, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        child: const Text('选集'),
                      ),
                    _buildIconBtn(
                      _chewieController?.isFullScreen == true
                          ? LucideIcons.shrink
                          : LucideIcons.expand,
                      _toggleFullScreen,
                      focusKey: 'fullscreen',
                    ),
                  ];
                  return compact
                      ? Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: actions,
                        )
                      : Row(children: actions);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _toggleFullScreen() {
    final controller = _chewieController;
    if (controller == null) return;
    if (controller.isFullScreen) {
      widget.onExitFullScreen();
    } else {
      controller.enterFullScreen();
    }
  }

  Widget _buildIconBtn(
    IconData icon,
    VoidCallback onTap, {
    double size = 18,
    String? focusKey,
  }) {
    return _HoverableIcon(
      icon: icon,
      onTap: onTap,
      size: size,
      focusNode: focusKey == null ? null : _barNode(focusKey),
    );
  }

  Widget _buildVolumeButton(BuildContext context) {
    // On TV this shows the system media volume, not the player's
    // internal gain (pinned to 1.0 there).
    final volume = _useSystemVolume
        ? (_tvVolume?.effectiveVolume ?? 1.0)
        : (_videoPlayerController?.value.volume ?? 1.0);
    IconData iconData = LucideIcons.volume2;
    if (volume == 0) {
      iconData = LucideIcons.volumeX;
    } else if (volume < 0.5) {
      iconData = LucideIcons.volume1;
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _volumeHovered = true),
      onExit: (_) => setState(() => _volumeHovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _HoverableIcon(
            icon: iconData,
            focusNode: _barNode('volume'),
            onTap: () {
              if (_useSystemVolume) {
                _adjustTvVolume(TvVolumeAction.toggleMute);
              } else if (volume > 0) {
                _lastVolume = volume;
                _videoPlayerController?.setVolume(0.0);
              } else {
                _videoPlayerController?.setVolume(_lastVolume);
              }
              _cancelAndRestartTimer();
            },
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: _showVolumeSlider ? 100 : 0,
            height: 30,
            // A collapsed (0-width) slider must not take remote focus.
            child: ExcludeFocus(
              // On TV the slider would trap left/right; the icon
              // button beside it toggles mute instead.
              excluding: !_showVolumeSlider || _isTv,
              child: Focus(
                canRequestFocus: false,
                onFocusChange: (focused) =>
                    setState(() => _volumeFocused = focused),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  child: SizedBox(
                    width: 100,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2.0,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6.0,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 12.0,
                        ),
                        activeTrackColor: Colors.white,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                      ),
                      child: Slider(
                        value: volume,
                        onChanged: (val) {
                          if (_useSystemVolume) {
                            // Slider writes the system volume; the
                            // player stays at full gain and nothing
                            // is persisted as an in-app volume.
                            _setTvVolume(val);
                          } else {
                            _videoPlayerController?.setVolume(val);
                            if (val > 0) {
                              _lastVolume = val;
                              widget.onVolumeChanged?.call(val);
                            }
                          }
                          _cancelAndRestartTimer();
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_videoPlayerController == null || _isLocked || _multitouch) return;

    final width = context.size?.width ?? MediaQuery.of(context).size.width;
    final delta = -details.primaryDelta! / 200; // 灵敏度调节

    _isDragging = true;
    if (_dragStartOffset.dx < width * 0.35) {
      // 增加判定范围
      // 左侧：亮度
      _dragHintType = 'brightness';
      _dragStartBrightness = (_dragStartBrightness + delta).clamp(0.0, 1.0);
      _brightness = _dragStartBrightness;
      widget.enhancedSettings?.setBrightness(_brightness);
      _showActionHint(
        '亮度: ${(_brightness * 100).toInt()}%',
        LucideIcons.sun,
        autoHide: false,
      );
    } else if (_dragStartOffset.dx > width * 0.65) {
      // 右侧：音量
      _dragHintType = 'volume';
      _dragStartVolume = (_dragStartVolume + delta).clamp(0.0, 1.0);
      if (_useSystemVolume) {
        _setTvVolume(_dragStartVolume);
      } else {
        _videoPlayerController!.setVolume(_dragStartVolume);
        if (widget.enhancedSettings != null) {
          widget.onVolumeChanged?.call(_dragStartVolume);
        }
      }
      if (_dragStartVolume > 0) _lastVolume = _dragStartVolume;
      _showActionHint(
        '音量: ${(_dragStartVolume * 100).toInt()}%',
        _dragStartVolume == 0
            ? LucideIcons.volumeX
            : (_dragStartVolume < 0.5
                  ? LucideIcons.volume1
                  : LucideIcons.volume2),
        autoHide: false,
      );
    }
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (_videoPlayerController == null || _isLocked || _multitouch) return;

    final width = MediaQuery.of(context).size.width;
    final totalDuration = _videoPlayerController!.value.duration;
    if (totalDuration == Duration.zero) return;

    final delta =
        details.primaryDelta! / width * totalDuration.inSeconds * 0.5; // 灵敏度

    _isDragging = true;
    _dragHintType = 'seek';
    final newSeconds = (_dragStartPosition.inSeconds + delta).clamp(
      0.0,
      totalDuration.inSeconds.toDouble(),
    );
    final newPosition = Duration(seconds: newSeconds.toInt());
    _dragStartPosition = newPosition;

    final isForward = delta > 0;
    _showActionHint(
      '进度: ${_formatDuration(newPosition)} / ${_formatDuration(totalDuration)}',
      isForward ? LucideIcons.fastForward : LucideIcons.rewind,
      autoHide: false,
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!_isDragging || _isLocked || _multitouch) return;

    if (_dragHintType == 'seek' && _videoPlayerController != null) {
      _seekTo(_dragStartPosition);
    }

    setState(() {
      _isDragging = false;
      _dragHintType = '';
      // 拖动结束，800ms 后隐藏提示
      _hintTimer?.cancel();
      _hintTimer = Timer(const Duration(milliseconds: 800), () {
        if (mounted) setState(() => _showHint = false);
      });
    });
    _cancelAndRestartTimer();
  }

  Widget _buildHitArea() {
    final hitArea = GestureDetector(
      onTap: () {
        if (_isLocked) {
          _cancelAndRestartTimer();
          return;
        }
        if (_showSettings) {
          _closeSettingsLayer();
        } else if (_displayToggles) {
          _hideControls();
        } else {
          _cancelAndRestartTimer();
        }
      },
      onDoubleTapDown: widget.enhancedGestures
          ? (details) {
              final width = context.size?.width ?? 0;
              _seekAhead = details.localPosition.dx >= width / 2;
            }
          : null,
      onDoubleTap: () {
        if (_isLocked || _multitouch || _videoPlayerController == null) return;
        final player = _videoPlayerController!;
        if (widget.enhancedGestures && player.value.isInitialized) {
          final offset = Duration(seconds: _seekAhead ? 10 : -10);
          final target = player.value.position + offset;
          unawaited(
            player.seekTo(
              target < Duration.zero
                  ? Duration.zero
                  : target > player.value.duration
                  ? player.value.duration
                  : target,
            ),
          );
          _showActionHint(
            _seekAhead ? '+10s' : '-10s',
            _seekAhead ? LucideIcons.fastForward : LucideIcons.rewind,
          );
          _cancelAndRestartTimer();
          return;
        }
        if (_videoPlayerController!.value.isPlaying) {
          _videoPlayerController!.pause();
          _showActionHint('已暂停', LucideIcons.pause);
        } else {
          _videoPlayerController!.play();
          _showActionHint('已播放', LucideIcons.play);
        }
        _cancelAndRestartTimer();
      },
      onLongPressStart: widget.enhancedGestures
          ? (_) {
              final controller = _videoPlayerController;
              if (_isLocked ||
                  _multitouch ||
                  controller == null ||
                  !controller.value.isPlaying) {
                return;
              }
              _heldSpeed = controller.value.playbackSpeed;
              unawaited(controller.setPlaybackSpeed(2));
              _showActionHint('2×', LucideIcons.fastForward, autoHide: false);
            }
          : null,
      onLongPressEnd: widget.enhancedGestures ? (_) => _releaseSpeed() : null,
      onLongPressCancel: widget.enhancedGestures ? _releaseSpeed : null,
      onVerticalDragStart: (details) {
        if (_isLocked) return;
        _dragStartOffset = details.localPosition;
        _dragStartVolume = _useSystemVolume
            ? (_tvVolume?.effectiveVolume ?? 1.0)
            : (_videoPlayerController?.value.volume ?? 0.0);
        _dragStartBrightness =
            widget.enhancedSettings?.brightness ?? _brightness;
      },
      onVerticalDragUpdate: _handleVerticalDragUpdate,
      onVerticalDragEnd: _handleDragEnd,
      onHorizontalDragStart: (details) {
        if (_isLocked) return;
        _dragStartPosition =
            _videoPlayerController?.value.position ?? Duration.zero;
      },
      onHorizontalDragUpdate: _handleHorizontalDragUpdate,
      onHorizontalDragEnd: _handleDragEnd,
      child: Container(color: Colors.transparent),
    );
    final settings = widget.enhancedSettings;
    if (settings == null) return hitArea;
    return Listener(
      onPointerDown: (event) {
        if (_touches.isEmpty) _multitouch = false;
        _touches[event.pointer] = event.position;
        if (_touches.length == 2) {
          _multitouch = true;
          _pinchStart = _pinchDistance;
          _isDragging = false;
          _releaseSpeed();
        }
      },
      onPointerMove: (event) {
        if (!_touches.containsKey(event.pointer)) return;
        _touches[event.pointer] = event.position;
        final start = _pinchStart;
        if (_isLocked || start == null || start < 1 || _touches.length != 2) {
          return;
        }
        final scale = _pinchDistance / start;
        if (scale > 1.18 || scale < .85) {
          settings.setFill(scale > 1.18);
          _showActionHint(settings.fill ? '铺满' : '适应', LucideIcons.expand);
          _pinchStart = null;
        }
      },
      onPointerUp: _endTouch,
      onPointerCancel: _endTouch,
      child: hitArea,
    );
  }

  double get _pinchDistance =>
      (_touches.values.first - _touches.values.last).distance;

  void _endTouch(PointerEvent event) {
    _touches.remove(event.pointer);
    if (_touches.length < 2) _pinchStart = null;
  }

  void _releaseSpeed() {
    final speed = _heldSpeed;
    final player = _videoPlayerController;
    _heldSpeed = null;
    if (speed == null || player == null) return;
    unawaited(player.setPlaybackSpeed(speed));
    if (mounted) setState(() => _showHint = false);
  }

  Widget _buildPlayPause(VideoPlayerController controller) {
    return _HoverableIcon(
      focusNode: _barNode('play'),
      icon: controller.value.isPlaying ? LucideIcons.pause : LucideIcons.play,
      onTap: () {
        if (controller.value.isPlaying) {
          controller.pause();
        } else {
          controller.play();
        }
        _cancelAndRestartTimer();
      },
      size: 20,
    );
  }

  Widget _buildPosition(BuildContext context) {
    final position = _latestValue?.position ?? Duration.zero;
    final duration = _latestValue?.duration ?? Duration.zero;
    return Text(
      '${_formatDuration(position)} / ${_formatDuration(duration)}',
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11,
        fontWeight: FontWeight.w400,
      ),
    );
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
    }
    return "$twoDigitMinutes:$twoDigitSeconds";
  }

  Future<void> _seekTo(Duration position) async {
    final controller = _videoPlayerController;
    if (controller == null) return;
    try {
      await controller.seekTo(position);
    } catch (_) {
      if (mounted && identical(_videoPlayerController, controller)) {
        _showActionHint('暂时无法跳到该位置', LucideIcons.alertCircle);
      }
    }
  }

  Widget _buildProgressBar() {
    if (_videoPlayerController == null) return const SizedBox.shrink();

    return MouseRegion(
      onEnter: (_) => setState(() => _isBarHovered = true),
      onExit: (_) => setState(() => _isBarHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: _isBarHovered ? 12 : 8,
        alignment: Alignment.center,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: _isBarHovered ? 4.0 : 2.0,
            thumbShape: RoundSliderThumbShape(
              enabledThumbRadius: (_isBarHovered || _progressFocused)
                  ? 6.0
                  : 0.0,
              elevation: 2,
              pressedElevation: 4,
            ),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 10.0),
            activeTrackColor: const Color(0xFF0A84FF),
            inactiveTrackColor: Colors.white.withValues(alpha: 0.2),
            thumbColor: Colors.white,
            trackShape: const RectangularSliderTrackShape(),
          ),
          // On TV the full-width slider would intercept horizontal
          // movement between bar buttons; seeking is left/right on
          // the player root instead.
          child: ExcludeFocus(
            excluding: _isTv,
            child: Focus(
              canRequestFocus: false,
              onFocusChange: (focused) =>
                  setState(() => _progressFocused = focused),
              child: Slider(
                value:
                    (_scrubPosition ??
                            _videoPlayerController!
                                .value
                                .position
                                .inMilliseconds
                                .toDouble())
                        .clamp(
                          0.0,
                          _videoPlayerController!.value.duration.inMilliseconds
                              .toDouble(),
                        ),
                max: _videoPlayerController!.value.duration.inMilliseconds
                    .toDouble(),
                // Remote left/right on the focused slider steps a fixed
                // ~10s instead of a duration-proportional jump.
                divisions: _videoPlayerController!.value.duration.inSeconds > 10
                    ? (_videoPlayerController!.value.duration.inSeconds / 10)
                          .ceil()
                    : null,
                onChanged: _isLocked
                    ? null
                    : (value) {
                        if (_scrubPosition == null) {
                          _seekTo(Duration(milliseconds: value.toInt()));
                        } else {
                          setState(() => _scrubPosition = value);
                        }
                      },
                onChangeStart: _isLocked
                    ? null
                    : (value) {
                        _hideTimer?.cancel();
                        setState(() => _scrubPosition = value);
                      },
                onChangeEnd: _isLocked
                    ? null
                    : (value) {
                        setState(() => _scrubPosition = null);
                        _seekTo(Duration(milliseconds: value.toInt()));
                        _cancelAndRestartTimer();
                      },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HoverableIcon extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final FocusNode? focusNode;

  const _HoverableIcon({
    required this.icon,
    required this.onTap,
    this.size = 18,
    this.focusNode,
  });

  @override
  State<_HoverableIcon> createState() => _HoverableIconState();
}

class _HoverableIconState extends State<_HoverableIcon> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return RemoteAction(
      onActivate: widget.onTap,
      focusNode: widget.focusNode,
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedScale(
            scale: _isHovered ? 1.15 : 1.0,
            duration: const Duration(milliseconds: 150),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Icon(
                widget.icon,
                color: _isHovered
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.85),
                size: widget.size,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
