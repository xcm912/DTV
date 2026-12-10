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
import 'iduanju_video.dart';
import 'remote_action.dart';
import 'zen_ui.dart';
import 'video_presentation.dart';
import 'playback_info_view.dart';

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
  });

  @override
  ConsumerState<ZenVideoControls> createState() => _ZenVideoControlsState();
}

class _ZenVideoControlsState extends ConsumerState<ZenVideoControls> {
  final _keyboardFocus = FocusNode();
  VideoPlayerValue? _latestValue;
  Timer? _hideTimer;
  Timer? _hintTimer;
  bool _displayToggles = false;
  bool _showSettings = false;
  bool _showSpeedSubMenu = false;
  bool _showAspectSubMenu = false;
  bool _showInfoSubMenu = false;
  bool _isBarHovered = false;
  double? _scrubPosition;
  bool _isLocked = false;
  bool _showVolumeSlider = false;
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
    if (ref.read(androidTvProvider).value == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          _keyboardFocus.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(ZenVideoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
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
      _chewieController = newChewieController;
      _videoPlayerController = newChewieController.videoPlayerController;
      _latestValue = _videoPlayerController?.value;
      _videoPlayerController?.addListener(_updateState);
    }
  }

  @override
  void dispose() {
    _videoPlayerController?.removeListener(_updateState);
    _hideTimer?.cancel();
    _hintTimer?.cancel();
    _keyboardFocus.dispose();
    super.dispose();
  }

  void _updateState() {
    final value = _videoPlayerController?.value;
    if (!mounted || value == null) return;
    final previous = _latestValue;
    _latestValue = value;
    if (_displayToggles || _showSettings ||
        previous?.isInitialized != value.isInitialized ||
        previous?.isBuffering != value.isBuffering ||
        previous?.errorDescription != value.errorDescription) {
      setState(() {});
    }
  }

  void _cancelAndRestartTimer() {
    _hideTimer?.cancel();
    _startHideTimer();
    if (!_displayToggles) setState(() => _displayToggles = true);
  }

  void _startHideTimer() {
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_showSettings &&
          !(ref.read(androidTvProvider).value == true &&
              _keyboardFocus.hasFocus && !_keyboardFocus.hasPrimaryFocus)) {
        setState(() {
          _displayToggles = false;
        });
      }
    });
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

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent || _videoPlayerController == null) return;
    
    final key = event.logicalKey;
    if (_isLocked && key != LogicalKeyboardKey.keyL) return;

    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (_videoPlayerController!.value.isPlaying) {
        _videoPlayerController!.pause();
        _showActionHint('已暂停', LucideIcons.pause);
      } else {
        _videoPlayerController!.play();
        _showActionHint('已播放', LucideIcons.play);
      }
      _cancelAndRestartTimer();
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      final newPos = _videoPlayerController!.value.position - const Duration(seconds: 10);
      _seekTo(newPos);
      _showActionHint('-10s', LucideIcons.rewind);
      _cancelAndRestartTimer();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      final newPos = _videoPlayerController!.value.position + const Duration(seconds: 10);
      _seekTo(newPos);
      _showActionHint('+10s', LucideIcons.fastForward);
      _cancelAndRestartTimer();
    } else if (key == LogicalKeyboardKey.arrowUp) {
      final newVol = (_videoPlayerController!.value.volume + 0.1).clamp(0.0, 1.0);
      _videoPlayerController!.setVolume(newVol);
      if (newVol > 0) _lastVolume = newVol;
      _showActionHint('音量: ${(newVol * 100).toInt()}%', newVol == 0 ? LucideIcons.volumeX : (newVol < 0.5 ? LucideIcons.volume1 : LucideIcons.volume2));
      _cancelAndRestartTimer();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      final newVol = (_videoPlayerController!.value.volume - 0.1).clamp(0.0, 1.0);
      _videoPlayerController!.setVolume(newVol);
      if (newVol > 0) _lastVolume = newVol;
      _showActionHint('音量: ${(newVol * 100).toInt()}%', newVol == 0 ? LucideIcons.volumeX : (newVol < 0.5 ? LucideIcons.volume1 : LucideIcons.volume2));
      _cancelAndRestartTimer();
    } else if (key == LogicalKeyboardKey.keyL) {
      setState(() => _isLocked = !_isLocked);
      _showActionHint(_isLocked ? '已上锁' : '已解锁', _isLocked ? LucideIcons.lock : LucideIcons.unlock);
      _cancelAndRestartTimer();
    }
  }

  KeyEventResult _handleRemoteKey(FocusNode node, KeyEvent event) {
    if (ref.read(androidTvProvider).value != true) {
      _handleKeyEvent(event);
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
      if (_isLocked) return KeyEventResult.handled;
      if (_chewieController?.isFullScreen == false) {
        _toggleFullScreen();
      } else if (key == LogicalKeyboardKey.enter) {
        _videoPlayerController?.value.isPlaying == true
            ? _videoPlayerController?.pause()
            : _videoPlayerController?.play();
        _cancelAndRestartTimer();
      } else {
        _handleKeyEvent(event);
      }
      return KeyEventResult.handled;
    }
    if (_chewieController?.isFullScreen == true && !_displayToggles &&
        (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp)) {
      _cancelAndRestartTimer();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (_latestValue?.hasError ?? false) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(LucideIcons.alertCircle, color: Colors.white70, size: 32),
            const SizedBox(height: 12),
            const Text('播放出错', style: TextStyle(color: Colors.white70, fontSize: 12)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Text(
                describePlaybackError(_latestValue?.errorDescription),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
            TextButton(
              onPressed: widget.onRetry,
              child: const Text('点击重试', style: TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ],
        ),
      );
    }

    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _handleRemoteKey,
      child: MouseRegion(
        onHover: (_) => _cancelAndRestartTimer(),
        child: GestureDetector(
          onTap: () {
            if (_isLocked) {
              _cancelAndRestartTimer();
              return;
            }
            if (_showSettings) {
              setState(() {
                _showSettings = false;
                _showSpeedSubMenu = false;
                _showAspectSubMenu = false;
                _showInfoSubMenu = false;
                _startHideTimer();
              });
            } else if (_displayToggles) {
              setState(() => _displayToggles = false);
            } else {
              _cancelAndRestartTimer();
            }
          },
          child: AbsorbPointer(
            absorbing: widget.enhancedSettings == null && !_displayToggles && !_showSettings,
            child: Stack(
              children: [
                if (_latestValue == null || !_latestValue!.isInitialized || _latestValue!.isBuffering)
                  const Center(child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2)),
                
                _buildHitArea(),

                // 中央提示
                if (_showHint)
                  Center(
                    child: AnimatedOpacity(
                      opacity: _showHint ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 200),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_hintIcon, color: Colors.white, size: 32),
                            const SizedBox(height: 8),
                            Text(_hintText, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                  ),
                
                if (_showSettings && !_isLocked) _buildSettingsOverlay(),

                if (!_showSettings) ...[
                  IgnorePointer(
                    ignoring: !_displayToggles,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        _buildTopBar(context),
                        _buildBottomBar(context),
                      ],
                    ),
                  ),
                  IgnorePointer(ignoring: !_displayToggles, child: _buildLockButton()),
                ],
              ],
            ),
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
              _showActionHint(_isLocked ? '已上锁' : '已解锁', _isLocked ? LucideIcons.lock : LucideIcons.unlock);
              _cancelAndRestartTimer();
            },
            size: 26,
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
            width: 220,
            color: Colors.black.withValues(alpha: 0.9),
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      InkWell(
                        onTap: () {
                          if (_showSpeedSubMenu || _showAspectSubMenu || _showInfoSubMenu) {
                            setState(() {
                              _showSpeedSubMenu = false;
                              _showAspectSubMenu = false;
                              _showInfoSubMenu = false;
                            });
                          } else {
                            setState(() {
                              _showSettings = false;
                              _startHideTimer();
                            });
                          }
                        },
                        child: const Icon(LucideIcons.chevronLeft, color: Colors.white70, size: 16),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _showSpeedSubMenu ? '播放倍速' : _showAspectSubMenu ? '画面比例'
                            : _showInfoSubMenu ? '播放信息' : '播放设置',
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white12, height: 1),
                Expanded(
                  child: _showSpeedSubMenu ? _buildSpeedList()
                      : _showAspectSubMenu ? _buildAspectList()
                      : _showInfoSubMenu && _videoPlayerController != null
                          ? PlaybackInfoView(video: _videoPlayerController!, detailed: true)
                          : _buildMainSettingsList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainSettingsList() {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        if (widget.displaySettings case final display?) ...[
          _buildSettingItem(title: '画面比例', subtitle: display.aspectMode.label,
            onTap: () => setState(() => _showAspectSubMenu = true)),
          _buildSettingItem(title: '播放信息',
            onTap: () => setState(() => _showInfoSubMenu = true)),
          _buildSettingItem(title: '显示信息栏', trailing: Switch(
            value: display.showPlaybackInfo,
            onChanged: (value) => setState(() => display.setShowPlaybackInfo(value)),
          )),
        ],
        if (widget.onPlaybackEngineChanged != null)
          _buildSettingItem(title: '播放内核', subtitle: widget.playbackEngineLabel,
            onTap: _pickPlaybackEngine),
        if (widget.enhancedSettings case final settings?) ...[
          if (_videoPlayerController case final video? when
              IduanJuDevice.supportsPip && IduanJuDevice.playerId(video) >= 0)
            _buildSettingItem(title: '系统画中画', onTap: _openPictureInPicture),
          if (supportsIduanJuSharpness)
            _buildSettingItem(title: '实时锐化', subtitle: ['关闭', '标准', '强效'][settings.sharpness],
              onTap: () => settings.setSharpness((settings.sharpness + 1) % 3)),
          _buildSettingItem(title: '音轨', onTap: () => _pickTrack('audio')),
          _buildSettingItem(title: '字幕', onTap: () => _pickTrack('subtitle')),
          if (_chewieController?.isLive != true)
            _buildSettingItem(title: '弹幕与样式', onTap: _danmakuSettings),
        ],
        _buildSettingItem(
          title: '播放倍速',
          subtitle: '${_latestValue?.playbackSpeed}x',
          trailing: const Icon(LucideIcons.chevronRight, color: Colors.white38, size: 12),
          onTap: () => setState(() => _showSpeedSubMenu = true),
        ),
        _buildSettingItem(
          title: '去广告',
          subtitle: widget.adBlockingStatus,
          trailing: Transform.scale(
            scale: 0.7,
            child: ZenSwitch(
              value: widget.isAdBlockingEnabled,
              onChanged: (val) => widget.onAdBlockingToggle?.call(),
            ),
          ),
        ),
        _buildSettingItem(
          title: '跳过片头片尾',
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
        _buildSettingItem(
          title: '设当前为片头',
          subtitle: _localSkipConfig.introTime > 0 ? '${_localSkipConfig.introTime}s' : '未设置',
          onTap: () {
            final currentPos = _videoPlayerController?.value.position.inSeconds ?? 0;
            final newConfig = SkipConfig(
              enable: true,
              introTime: currentPos,
              outroTime: _localSkipConfig.outroTime,
            );
            setState(() => _localSkipConfig = newConfig);
            widget.onSkipConfigChange?.call(newConfig);
          },
        ),
        _buildSettingItem(
          title: '设当前为片尾',
          subtitle: _localSkipConfig.outroTime > 0 ? '跳过最后 ${_localSkipConfig.outroTime}s' : '未设置',
          onTap: () {
            final currentPos = _videoPlayerController?.value.position.inSeconds ?? 0;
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
        _buildSettingItem(
          title: '重置跳过设置',
          onTap: () {
            const newConfig = SkipConfig(enable: false, introTime: 0, outroTime: 0);
            setState(() => _localSkipConfig = newConfig);
            widget.onSkipConfigChange?.call(newConfig);
          },
          textColor: Colors.redAccent,
        ),
      ],
    );
  }

  Widget _buildAspectList() => ListView(padding: EdgeInsets.zero, children: [
    for (final mode in VideoAspectMode.values)
      _buildSettingItem(title: mode.label,
        trailing: widget.displaySettings?.aspectMode == mode
            ? const Icon(Icons.check, size: 18, color: Colors.lightBlueAccent) : null,
        onTap: () => setState(() {
          widget.displaySettings?.setAspectMode(mode);
          _showAspectSubMenu = false;
        }),
      ),
  ]);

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
              child: Text('${engine == widget.playbackEngine ? '✓ ' : ''}${engine.label}'),
            ),
        ],
      ),
    );
    if (mounted && selected != null) widget.onPlaybackEngineChanged?.call(selected);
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
      final tracks = await IduanJuDevice.tracks(IduanJuDevice.playerId(video), kind);
      if (!mounted) return;
      final choice = await showDialog<String>(context: context, builder: (context) => SimpleDialog(
        title: Text(subtitle ? '字幕' : '音轨'),
        children: [
          for (final track in tracks)
            SimpleDialogOption(onPressed: () => Navigator.pop(context, track['id']),
              child: Text('${track['selected'] == true ? '✓  ' : ''}${track['label']}')),
          if (subtitle) ...[
            for (final (index, track) in widget.externalSubtitles.indexed)
              SimpleDialogOption(onPressed: () => Navigator.pop(context, 'external:$index'),
                child: Text(track.label)),
            SimpleDialogOption(onPressed: () => Navigator.pop(context, 'off'), child: const Text('关闭字幕')),
            SimpleDialogOption(onPressed: () => Navigator.pop(context, 'import'), child: const Text('导入 SRT / VTT')),
          ] else if (tracks.isEmpty)
            const Padding(padding: EdgeInsets.all(16), child: Text('当前线路没有可选音轨')),
        ],
      ));
      if (!mounted || choice == null) return;
      if (choice == 'import' || choice.startsWith('external:')) {
        final captions = choice == 'import' ? await pickCaptions() :
          await widget.externalSubtitles[int.parse(choice.split(':').last)].load();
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
    final import = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('弹幕与样式'),
      content: ListenableBuilder(listenable: settings, builder: (context, _) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(title: const Text('显示弹幕'), value: settings.showDanmaku,
            onChanged: (value) => settings.setDanmaku(enabled: value)),
          const Text('字号'),
          Slider(value: settings.danmakuSize, min: 14, max: 34, divisions: 10,
            label: settings.danmakuSize.round().toString(),
            onChanged: (value) => settings.setDanmaku(size: value)),
          const Text('透明度'),
          Slider(value: settings.danmakuOpacity, min: .25, max: 1, divisions: 15,
            label: '${(settings.danmakuOpacity * 100).round()}%',
            onChanged: (value) => settings.setDanmaku(opacity: value)),
        ],
      )),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('导入 XML / JSON')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('完成')),
      ],
    ));
    if (!mounted || import != true) return;
    try {
      final rows = await pickDanmaku();
      if (mounted && rows != null) {
        widget.onDanmakuLoaded?.call(rows);
        settings.setDanmaku(enabled: true);
      }
    } catch (error) {
      if (mounted) _showToolError(error);
    }
  }

  void _showToolError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      error is FormatException ? error.message : '无法完成当前播放操作',
    )));
  }

  Widget _buildSpeedList() {
    final List<double> speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
    return ListView(
      padding: EdgeInsets.zero,
      children: speeds.map((speed) {
        final isSelected = _latestValue?.playbackSpeed == speed;
        return Container(
          color: isSelected ? Colors.greenAccent.withValues(alpha: 0.1) : Colors.transparent,
          child: _buildSettingItem(
            title: '${speed}x',
            textColor: isSelected ? Colors.greenAccent : Colors.white,
            trailing: isSelected ? const Icon(LucideIcons.check, color: Colors.greenAccent, size: 14) : null,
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

  Widget _buildSettingItem({required String title, String? subtitle, Widget? trailing, VoidCallback? onTap, Color? textColor}) {
    return ListTile(
      title: Text(title, style: TextStyle(color: textColor ?? Colors.white, fontSize: 12)),
      subtitle: subtitle != null ? Text(subtitle, style: const TextStyle(color: Colors.white38, fontSize: 9)) : null,
      trailing: trailing,
      onTap: onTap,
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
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
            _buildIconBtn(LucideIcons.chevronLeft, widget.onExitFullScreen, size: 28),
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
            if (_displayToggles && widget.displaySettings?.showPlaybackInfo == true &&
                _videoPlayerController != null)
              Align(alignment: Alignment.centerLeft,
                child: PlaybackInfoView(video: _videoPlayerController!)),
            _buildProgressBar(),
            const SizedBox(height: 8),
            if (!_isLocked)
              LayoutBuilder(builder: (context, constraints) {
                final compact = constraints.maxWidth < (widget.onChooseEpisode == null ? 280 : 360);
                final actions = [
                  if (_videoPlayerController != null) _buildPlayPause(_videoPlayerController!),
                  if (widget.hasNextEpisode && widget.onNextEpisode != null)
                    _buildIconBtn(LucideIcons.stepForward, widget.onNextEpisode!),
                  if (_videoPlayerController != null) _buildVolumeButton(context),
                  const SizedBox(width: 8),
                  _buildPosition(context),
                  if (!compact) const Spacer(),
                  if (!isLive || widget.displaySettings != null)
                    _buildIconBtn(LucideIcons.settings, () {
                      setState(() {
                        _showSettings = true;
                        _showSpeedSubMenu = false;
                        _showAspectSubMenu = false;
                        _showInfoSubMenu = false;
                        _displayToggles = true;
                      });
                    }),
                  if (widget.onChooseEpisode case final choose?)
                    TextButton(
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
                  ),
                ];
                return compact
                    ? Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: actions)
                    : Row(children: actions);
              }),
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

  Widget _buildIconBtn(IconData icon, VoidCallback onTap, {double size = 18}) {
    return _HoverableIcon(icon: icon, onTap: onTap, size: size);
  }

  Widget _buildVolumeButton(BuildContext context) {
    final volume = _videoPlayerController?.value.volume ?? 1.0;
    IconData iconData = LucideIcons.volume2;
    if (volume == 0) {
      iconData = LucideIcons.volumeX;
    } else if (volume < 0.5) {
      iconData = LucideIcons.volume1;
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _showVolumeSlider = true),
      onExit: (_) => setState(() => _showVolumeSlider = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _HoverableIcon(
            icon: iconData,
            onTap: () {
              if (volume > 0) {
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
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: 100,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.0,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.0),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 12.0),
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: volume,
                    onChanged: (val) {
                      _videoPlayerController?.setVolume(val);
                      if (val > 0) {
                        _lastVolume = val;
                        widget.onVolumeChanged?.call(val);
                      }
                      _cancelAndRestartTimer();
                    },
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
    if (_dragStartOffset.dx < width * 0.35) { // 增加判定范围
      // 左侧：亮度
      _dragHintType = 'brightness';
      _dragStartBrightness = (_dragStartBrightness + delta).clamp(0.0, 1.0);
      _brightness = _dragStartBrightness;
      widget.enhancedSettings?.setBrightness(_brightness);
      _showActionHint('亮度: ${(_brightness * 100).toInt()}%', LucideIcons.sun, autoHide: false);
    } else if (_dragStartOffset.dx > width * 0.65) {
      // 右侧：音量
      _dragHintType = 'volume';
      _dragStartVolume = (_dragStartVolume + delta).clamp(0.0, 1.0);
      _videoPlayerController!.setVolume(_dragStartVolume);
      if (widget.enhancedSettings != null) widget.onVolumeChanged?.call(_dragStartVolume);
      if (_dragStartVolume > 0) _lastVolume = _dragStartVolume;
      _showActionHint('音量: ${(_dragStartVolume * 100).toInt()}%', _dragStartVolume == 0 ? LucideIcons.volumeX : (_dragStartVolume < 0.5 ? LucideIcons.volume1 : LucideIcons.volume2), autoHide: false);
    }
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (_videoPlayerController == null || _isLocked || _multitouch) return;
    
    final width = MediaQuery.of(context).size.width;
    final totalDuration = _videoPlayerController!.value.duration;
    if (totalDuration == Duration.zero) return;

    final delta = details.primaryDelta! / width * totalDuration.inSeconds * 0.5; // 灵敏度
    
    _isDragging = true;
    _dragHintType = 'seek';
    final newSeconds = (_dragStartPosition.inSeconds + delta).clamp(0.0, totalDuration.inSeconds.toDouble());
    final newPosition = Duration(seconds: newSeconds.toInt());
    _dragStartPosition = newPosition;
    
    final isForward = delta > 0;
    _showActionHint(
      '进度: ${_formatDuration(newPosition)} / ${_formatDuration(totalDuration)}', 
      isForward ? LucideIcons.fastForward : LucideIcons.rewind,
      autoHide: false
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
        if (_isLocked) { _cancelAndRestartTimer(); return; }
        if (_showSettings) {
          setState(() {
            _showSettings = false;
            _showSpeedSubMenu = false;
          });
        } else if (_displayToggles) {
          setState(() => _displayToggles = false);
        } else {
          _cancelAndRestartTimer();
        }
      },
      onDoubleTapDown: widget.enhancedGestures ? (details) {
        final width = context.size?.width ?? 0;
        _seekAhead = details.localPosition.dx >= width / 2;
      } : null,
      onDoubleTap: () {
        if (_isLocked || _multitouch || _videoPlayerController == null) return;
        final player = _videoPlayerController!;
        if (widget.enhancedGestures && player.value.isInitialized) {
          final offset = Duration(seconds:_seekAhead ? 10 : -10);
          final target = player.value.position + offset;
          unawaited(player.seekTo(target < Duration.zero ? Duration.zero
              : target > player.value.duration ? player.value.duration : target));
          _showActionHint(_seekAhead ? '+10s' : '-10s',_seekAhead ? LucideIcons.fastForward : LucideIcons.rewind);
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
      onLongPressStart: widget.enhancedGestures ? (_) {
        final controller = _videoPlayerController;
        if (_isLocked || _multitouch || controller == null || !controller.value.isPlaying) return;
        _heldSpeed = controller.value.playbackSpeed;
        unawaited(controller.setPlaybackSpeed(2));
        _showActionHint('2×',LucideIcons.fastForward,autoHide:false);
      } : null,
      onLongPressEnd: widget.enhancedGestures ? (_) => _releaseSpeed() : null,
      onLongPressCancel: widget.enhancedGestures ? _releaseSpeed : null,
      onVerticalDragStart: (details) {
        if (_isLocked) return;
        _dragStartOffset = details.localPosition;
        _dragStartVolume = _videoPlayerController?.value.volume ?? 0.0;
        _dragStartBrightness = widget.enhancedSettings?.brightness ?? _brightness;
      },
      onVerticalDragUpdate: _handleVerticalDragUpdate,
      onVerticalDragEnd: _handleDragEnd,
      onHorizontalDragStart: (details) {
        if (_isLocked) return;
        _dragStartPosition = _videoPlayerController?.value.position ?? Duration.zero;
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
        if (_isLocked || start == null || start < 1 || _touches.length != 2) return;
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

  double get _pinchDistance => (_touches.values.first - _touches.values.last).distance;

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
      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w400),
    );
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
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
              enabledThumbRadius: _isBarHovered ? 6.0 : 0.0,
              elevation: 2,
              pressedElevation: 4,
            ),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 10.0),
            activeTrackColor: const Color(0xFF0A84FF),
            inactiveTrackColor: Colors.white.withValues(alpha: 0.2),
            thumbColor: Colors.white,
            trackShape: const RectangularSliderTrackShape(),
          ),
          child: Slider(
            value: (_scrubPosition ?? _videoPlayerController!.value.position.inMilliseconds.toDouble()).clamp(
              0.0, 
              _videoPlayerController!.value.duration.inMilliseconds.toDouble()
            ),
            max: _videoPlayerController!.value.duration.inMilliseconds.toDouble(),
            onChanged: _isLocked ? null : (value) {
              if (_scrubPosition == null) {
                _seekTo(Duration(milliseconds: value.toInt()));
              } else {
                setState(() => _scrubPosition = value);
              }
            },
            onChangeStart: _isLocked ? null : (value) {
              _hideTimer?.cancel();
              setState(() => _scrubPosition = value);
            },
            onChangeEnd: _isLocked ? null : (value) {
              setState(() => _scrubPosition = null);
              _seekTo(Duration(milliseconds: value.toInt()));
              _cancelAndRestartTimer();
            },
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

  const _HoverableIcon({
    required this.icon,
    required this.onTap,
    this.size = 18,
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
              color: _isHovered ? Colors.white : Colors.white.withValues(alpha: 0.85),
              size: widget.size,
            ),
          ),
        ),
      ),
      ),
    );
  }
}
