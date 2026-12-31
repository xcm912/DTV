import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/live_service.dart';
import '../services/config_service.dart';
import '../services/player_kernel.dart';
import '../models/live.dart';
import '../widgets/zen_ui.dart';
import '../widgets/tv_live_overlay.dart';
import '../widgets/video_player.dart';
import '../widgets/remote_action.dart';
import '../providers/android_tv_provider.dart';

class LivePage extends ConsumerStatefulWidget {
  const LivePage({super.key});

  @override
  ConsumerState<LivePage> createState() => _LivePageState();
}

class _LivePageState extends ConsumerState<LivePage> {
  final _playerSlot = GlobalKey();
  List<LiveSource> _sources = [];
  LiveSource? _selectedSource;
  List<LiveChannel> _channels = [];
  LiveChannel? _currentChannel;
  bool _isLoading = false;
  String? _loadError;
  int _sourceRequest = 0;
  Map<String, List<LiveProgramme>> _guide = {};
  bool _loadingGuide = false;
  bool _guideFailed = false;
  Timer? _guideClock;
  final _currentChannelFocus = FocusNode(debugLabel: 'current live channel');
  // TV live: favourite channel names (persisted), kernel choice and
  // a revision bump to reopen the stream after a kernel switch.
  Set<String> _favoriteNames = {};
  // TV live defaults to MPV (ExoPlayer drops frames on Jason's TV
  // box); a manually picked kernel always wins. Resolved again
  // after the persisted choice loads in initState.
  PlayerKernel _kernel = effectiveTvLiveKernel(
    current: PlayerKernelStore.current,
    hasManualChoice: PlayerKernelStore.hasManualChoice,
  );
  int _playbackRevision = 0;
  // Automatic source fallback (Jason: several live sources set up,
  // the first invalid must not trap him): on entry, a source that
  // loads no channels — or whose first channel cannot play — moves
  // on to the next enabled source, each tried once. Any manual
  // source/channel choice disarms it.
  final Set<String> _triedSourceKeys = {};
  bool _autoFallbackArmed = false;
  DateTime? _sourceLoadedAt;
  // Zap debounce: rapid up/down only moves the pending channel and
  // the hint; the stream switches once the presses settle, like
  // the reference TV apps (reinitialising per press stuttered).
  LiveChannel? _pendingChannel;
  Timer? _zapTimer;
  // Cached overlay groups: rebuilding them on every player tick
  // made the channel list stutter on TV boxes.
  List<TvLiveGroup>? _cachedGroups;
  Object? _cachedGroupsKey;
  TvLiveConfig? _cachedConfig;
  Object? _cachedConfigKey;
  // Page-level remote fallback (Jason 1.1.71): while a channel is
  // still opening, the player controls are not mounted yet (they
  // are created only after the stream initializes), so the remote
  // had no focus target at all — up/down/confirm/menu/back were
  // all dead and a slow first channel looked like "no content".
  // This hardware-key handler owns the remote whenever focus has
  // fallen back to a scope (controls absent) or the page-level
  // channel list below is open; once the controls hold focus they
  // handle keys exactly as before.
  bool _isTvPage = false;
  bool _pageListOpen = false;
  int _pageListGroup = 0;
  int _pageListChannel = 0;
  int _pageListColumn = 1;
  final _pageGroupScroll = ScrollController();
  final _pageChannelScroll = ScrollController();
  String? _zapHint;
  Timer? _zapHintTimer;
  // First-channel failure walks to the next channels of the same
  // source before abandoning it: a source that returned channels
  // is not invalid just because its first stream is dead, and
  // switching away hid the whole list (Jason: added the built-in
  // source, entered live, saw nothing).
  int _firstChannelFailures = 0;
  bool _zapInverted = false;

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    _currentChannelFocus.dispose();
    _guideClock?.cancel();
    _zapTimer?.cancel();
    _zapHintTimer?.cancel();
    _pageGroupScroll.dispose();
    _pageChannelScroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
    _loadSources();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _favoriteNames =
            (prefs.getStringList('live_favorite_channels') ?? const []).toSet();
        _zapInverted = prefs.getBool('live_zap_inverted') ?? false;
      });
    });
    PlayerKernelStore.load().then((kernel) {
      if (!mounted) return;
      setState(
        () => _kernel = effectiveTvLiveKernel(
          current: kernel,
          hasManualChoice: PlayerKernelStore.hasManualChoice,
        ),
      );
    });
  }

  void _toggleFavorite() {
    final channel = _currentChannel;
    if (channel == null) return;
    setState(() {
      if (!_favoriteNames.remove(channel.name)) {
        _favoriteNames.add(channel.name);
      }
    });
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setStringList(
        'live_favorite_channels',
        _favoriteNames.toList(),
      ),
    );
  }

  void _loadSources() async {
    final configService = ref.read(configServiceProvider);
    final sources = await configService.getLiveSources();
    if (sources.isEmpty || !mounted) return;
    // Open the source the user last chose / just added, not always
    // the first one (a newly added source sits at the end and
    // looked like it had no content).
    final preferredKey = await configService.getSelectedLiveSourceKey();
    if (!mounted) return;
    final initial =
        sources.where((s) => s.key == preferredKey).firstOrNull ??
        sources.first;
    setState(() {
      _sources = sources;
      _selectedSource = initial;
    });
    _triedSourceKeys.clear();
    _autoFallbackArmed = true;
    _loadChannels(initial);
  }

  LiveSource? get _nextUntriedSource {
    for (final source in _sources) {
      if (!_triedSourceKeys.contains(source.key)) return source;
    }
    return null;
  }

  void _announceSourceSwitch(LiveSource from, LiveSource to, String why) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('直播源「${from.name}」$why，已自动切换到「${to.name}」'),
          duration: const Duration(seconds: 4),
        ),
      );
  }

  /// Move to the next untried enabled source. Returns false when the
  /// fallback chain is exhausted or disarmed.
  bool _fallbackToNextSource(String why) {
    if (!_autoFallbackArmed || !mounted) return false;
    final from = _selectedSource;
    final next = _nextUntriedSource;
    if (from == null || next == null) return false;
    _announceSourceSwitch(from, next, why);
    _loadChannels(next);
    return true;
  }

  /// Manual source choice: exactly that source, no auto fallback.
  void _manualLoadChannels(LiveSource source) {
    _autoFallbackArmed = false;
    _triedSourceKeys
      ..clear()
      ..add(source.key);
    _loadChannels(source);
  }

  void _loadChannels(LiveSource source) async {
    _firstChannelFailures = 0;
    _pageListOpen = false;
    _zapTimer?.cancel();
    _pendingChannel = null;
    _cachedGroups = null;
    _triedSourceKeys.add(source.key);
    final request = ++_sourceRequest;
    _guideClock?.cancel();
    setState(() {
      _selectedSource = source;
      _isLoading = true;
      _loadError = null;
      _currentChannel = null;
      _channels = [];
      _guide = {};
      _guideFailed = false;
      _loadingGuide = source.epg?.trim().isNotEmpty == true;
    });
    final service = ref.read(liveServiceProvider);
    final channels = await service.fetchChannels(source);
    if (!mounted || request != _sourceRequest) return;
    if (channels.isEmpty && _fallbackToNextSource('没有可用频道')) return;
    _sourceLoadedAt = DateTime.now();
    if (channels.isNotEmpty) {
      ref.read(configServiceProvider).setSelectedLiveSourceKey(source.key);
    }
    setState(() {
      _channels = channels;
      _isLoading = false;
      _loadError = channels.isEmpty
          ? (_sources.length > 1 && _autoFallbackArmed
                ? '所有直播源都没有返回频道。${service.lastError ?? ''}'
                : service.lastError)
          : null;
      _currentChannel = channels.firstOrNull;
    });
    // TV: the player controls claim remote focus on the picture
    // itself (see ZenVideoControls tvLiveConfig); the channel list
    // is an overlay now, not a focus target.
    if (!_loadingGuide) return;
    try {
      final guide = await service.fetchGuide(source, channels);
      if (!mounted || request != _sourceRequest) return;
      setState(() {
        _guide = guide;
        _loadingGuide = false;
      });
      if (guide.isNotEmpty) {
        _guideClock = Timer.periodic(const Duration(minutes: 1), (_) {
          if (mounted) setState(() {});
        });
      }
    } catch (_) {
      if (!mounted || request != _sourceRequest) return;
      setState(() {
        _guideFailed = true;
        _loadingGuide = false;
      });
    }
  }

  /// First channel of the current source cannot play shortly after
  /// loading (and the user has not chosen anything yet): fall back
  /// to the next enabled source instead of leaving a dead picture.
  void _onPlaybackFailed() {
    if (!_autoFallbackArmed || _currentChannel == null) return;
    if (_channels.isEmpty) return;
    final loadedAt = _sourceLoadedAt;
    if (loadedAt == null ||
        DateTime.now().difference(loadedAt) > const Duration(seconds: 90)) {
      return;
    }
    // Same channel, next line first: the built-in list carries a
    // verified public line plus carrier IPTV lines per channel, and
    // which one plays depends on the viewer's network (carrier
    // streams answer 403 off their own network). Switching line
    // keeps the channel the user is looking at.
    final lines = liveLineIndices(_channels, _currentChannel!);
    final linePos = lines.indexOf(_channels.indexOf(_currentChannel!));
    if (linePos >= 0 && linePos + 1 < lines.length) {
      _sourceLoadedAt = DateTime.now();
      setState(() => _currentChannel = _channels[lines[linePos + 1]]);
      return;
    }
    // The source returned channels, so it is not invalid: walk to
    // the next channels first (the built-in list's first stream is
    // a carrier IPTV address that is dead on some networks while
    // the rest of the list is fine). Only a source whose first
    // channels all fail is abandoned for the next source.
    if (_firstChannelFailures < 2) {
      _firstChannelFailures++;
      final unique = uniqueLiveChannels(_channels);
      final index = unique.indexWhere((c) => c.name == _currentChannel!.name);
      if (index >= 0 && index + 1 < unique.length) {
        _sourceLoadedAt = DateTime.now();
        setState(() => _currentChannel = unique[index + 1]);
        return;
      }
    }
    _fallbackToNextSource('首个频道无法播放');
  }

  /// TV source picker, reachable from the empty/loading state where
  /// there is no player to hold remote focus (menu / confirm / right
  /// key). Manual choice: no auto fallback afterwards.
  Future<void> _showSourcePicker() async {
    if (_sources.isEmpty) return;
    final picked = await showDialog<LiveSource>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('切换直播源'),
        content: SizedBox(
          width: 420,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: _sources.length,
            itemBuilder: (context, index) {
              final source = _sources[index];
              final current = source.key == _selectedSource?.key;
              return ListTile(
                autofocus: current || index == 0,
                leading: Icon(current ? Icons.check_circle : Icons.tv_outlined),
                title: Text(source.name, style: const TextStyle(fontSize: 17)),
                subtitle: current ? const Text('当前直播源') : null,
                onTap: () => Navigator.pop(context, source),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (picked != null && mounted) _manualLoadChannels(picked);
  }

  /// Fullscreen-remote channel change: wraps around the channel list
  /// and returns the new channel name for the on-screen hint. The
  /// player widget is not keyed by URL, so the fullscreen route and
  /// remote focus survive the switch.
  String? _changeChannel(int delta) {
    if (_channels.isEmpty || _currentChannel == null) return null;
    // Zap across unique channel names; same-name entries are
    // alternate lines of one channel (menu → 线路), not channels.
    final unique = uniqueLiveChannels(_channels);
    final from = _pendingChannel ?? _currentChannel!;
    final index = unique.indexWhere((channel) => channel.name == from.name);
    if (index < 0) return null;
    var nextIndex = (index + delta) % unique.length;
    if (nextIndex < 0) nextIndex += unique.length;
    final next = unique[nextIndex];
    _autoFallbackArmed = false;
    _pendingChannel = next;
    _zapTimer?.cancel();
    _zapTimer = Timer(const Duration(milliseconds: 200), () {
      final pending = _pendingChannel;
      _pendingChannel = null;
      if (!mounted || pending == null || pending == _currentChannel) return;
      setState(() => _currentChannel = pending);
    });
    final number = (nextIndex + 1).toString().padLeft(4, '0');
    return '$number  ${next.name}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    _isTvPage = isTv;
    // A 960-wide TV viewport is exactly at the old breakpoint; TV gets
    // the side-by-side layout from 800 logical px up.
    final isPC = screenWidth > 960 || (isTv && screenWidth >= 800);

    if (isTv) return _buildTvLayout(theme);

    return ZenScaffold(
      body: CustomScrollView(
        physics: const NeverScrollableScrollPhysics(), // 直播页内部自滚动，防止双滚动条
        slivers: [
          ZenSliverAppBar(
            title: '电视直播',
            subtitle: _selectedSource?.name ?? '全球高清直播频道',
            actions: [
              if (_selectedSource?.epg?.trim().isNotEmpty == true)
                IconButton(
                  tooltip: '节目单',
                  icon: const Icon(LucideIcons.calendarDays, size: 20),
                  onPressed: _currentChannel == null ? null : _showGuide,
                ),
              if (_sources.length > 1)
                PopupMenuButton<LiveSource>(
                  icon: const Icon(LucideIcons.listVideo, size: 20),
                  onSelected: _manualLoadChannels,
                  tooltip: '切换直播源',
                  itemBuilder: (context) => _sources
                      .map(
                        (s) => PopupMenuItem(
                          value: s,
                          child: Text(
                            s.name,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      )
                      .toList(),
                ),
            ],
          ),
          SliverFillRemaining(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                isPC ? 48 : 16,
                0,
                isPC ? 48 : 16,
                isPC ? 48 : 16,
              ),
              child: isPC ? _buildPCLayout(theme) : _buildMobileLayout(theme),
            ),
          ),
        ],
      ),
    );
  }

  /// TV live (Jason 1.1.66): right of the sidebar is the live
  /// picture, full-bleed. Confirm = fullscreen, up/down zaps,
  /// right/confirm-in-fullscreen = channel overlay, menu = live
  /// settings. All key handling lives in the player controls.

  void _showZapHint(String text) {
    _zapHintTimer?.cancel();
    setState(() => _zapHint = text);
    _zapHintTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _zapHint = null);
    });
  }

  void _openPageList() {
    if (_channels.isEmpty || _currentChannel == null) return;
    final config = _tvLiveConfig();
    var group = config.groups.indexWhere(
      (g) => g.name != '全部频道' && g.channels.any((c) => c.selected),
    );
    if (group < 0) {
      group = config.groups.indexWhere(
        (g) => g.channels.any((c) => c.selected),
      );
    }
    if (group < 0) group = 0;
    final index = config.groups[group].channels.indexWhere((c) => c.selected);
    setState(() {
      _pageListOpen = true;
      _pageListGroup = group;
      _pageListColumn = 1;
      _pageListChannel = index < 0 ? 0 : index;
    });
    _scrollPageList();
  }

  void _scrollPageList() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageListOpen) return;
      void scroll(ScrollController controller, double offset) {
        if (!controller.hasClients) return;
        final target = offset.clamp(0.0, controller.position.maxScrollExtent);
        if ((controller.offset - target).abs() > 0.5) {
          controller.jumpTo(target);
        }
      }

      scroll(
        _pageGroupScroll,
        _pageListGroup * TvLiveChannelOverlay.groupRowHeight - 104,
      );
      scroll(
        _pageChannelScroll,
        _pageListChannel * TvLiveChannelOverlay.channelRowHeight - 192,
      );
    });
  }

  bool _pageListKey(LogicalKeyboardKey key, bool repeat) {
    final config = _tvLiveConfig();
    final groups = config.groups;
    if (groups.isEmpty) {
      setState(() => _pageListOpen = false);
      return true;
    }
    final group = groups[_pageListGroup.clamp(0, groups.length - 1)];
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
      case LogicalKeyboardKey.arrowDown:
        final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
        if (_pageListColumn == 0) {
          var next = (_pageListGroup + delta) % groups.length;
          if (next < 0) next += groups.length;
          final channels = groups[next].channels;
          final selected = channels.indexWhere((c) => c.selected);
          setState(() {
            _pageListGroup = next;
            _pageListChannel = selected >= 0
                ? selected
                : _pageListChannel.clamp(
                    0,
                    channels.isEmpty ? 0 : channels.length - 1,
                  );
          });
        } else if (group.channels.isNotEmpty) {
          setState(() {
            _pageListChannel =
                (_pageListChannel + delta) % group.channels.length;
            if (_pageListChannel < 0) {
              _pageListChannel += group.channels.length;
            }
          });
        }
        _scrollPageList();
        return true;
      case LogicalKeyboardKey.arrowLeft:
        if (_pageListColumn == 1) {
          setState(() => _pageListColumn = 0);
          _scrollPageList();
        } else {
          setState(() => _pageListOpen = false);
        }
        return true;
      case LogicalKeyboardKey.arrowRight:
        if (_pageListColumn == 0) {
          setState(() => _pageListColumn = 1);
          _scrollPageList();
        }
        return true;
      case LogicalKeyboardKey.select:
      case LogicalKeyboardKey.enter:
        if (repeat) return true;
        if (_pageListColumn == 0) {
          setState(() => _pageListColumn = 1);
          return true;
        }
        if (group.channels.isNotEmpty) {
          final channel = group
              .channels[_pageListChannel.clamp(0, group.channels.length - 1)];
          config.onChannelSelected(channel.index);
          _showZapHint('${channel.numberLabel}  ${channel.name}');
        }
        setState(() => _pageListOpen = false);
        return true;
      case LogicalKeyboardKey.escape:
      case LogicalKeyboardKey.goBack:
        setState(() => _pageListOpen = false);
        return true;
      case LogicalKeyboardKey.contextMenu:
        if (!repeat) {
          setState(() => _pageListOpen = false);
          _showPageSettings();
        }
        return true;
      default:
        return true;
    }
  }

  /// Live settings while the player controls are not mounted yet
  /// (channel still opening): same entries the menu key offers
  /// during playback, through the same config callbacks.
  Future<void> _showPageSettings() async {
    if (_currentChannel == null) return;
    final config = _tvLiveConfig();
    Future<void> pick(
      String title,
      List<String> labels,
      int current,
      ValueChanged<int>? onPick,
    ) async {
      if (onPick == null || labels.isEmpty) return;
      final picked = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: labels.length,
              itemBuilder: (context, index) => ListTile(
                autofocus: index == current,
                leading: Icon(
                  index == current ? Icons.check_circle : Icons.circle_outlined,
                ),
                title: Text(labels[index]),
                onTap: () => Navigator.pop(context, index),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      );
      if (picked != null && mounted) onPick(picked);
    }

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('直播设置'),
        content: SizedBox(
          width: 420,
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                autofocus: true,
                title: const Text('直播源'),
                subtitle: Text(
                  config.sourceNames.isEmpty
                      ? ''
                      : config.sourceNames[config.sourceIndex.clamp(
                          0,
                          config.sourceNames.length - 1,
                        )],
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await pick(
                    '直播源',
                    config.sourceNames,
                    config.sourceIndex,
                    config.onSourceSelected,
                  );
                },
              ),
              ListTile(
                title: const Text('线路'),
                subtitle: Text(
                  '线路 ${config.lineIndex + 1} / ${config.lineCount}',
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await pick(
                    '线路',
                    [for (var i = 0; i < config.lineCount; i++) '线路 ${i + 1}'],
                    config.lineIndex,
                    config.onLineSelected,
                  );
                },
              ),
              ListTile(
                title: const Text('播放器内核'),
                subtitle: Text(
                  config.kernelLabels.isEmpty
                      ? ''
                      : config.kernelLabels[config.kernelIndex.clamp(
                          0,
                          config.kernelLabels.length - 1,
                        )],
                ),
                onTap: () async {
                  Navigator.pop(context);
                  await pick(
                    '播放器内核',
                    config.kernelLabels,
                    config.kernelIndex,
                    config.onKernelSelected,
                  );
                },
              ),
              ListTile(
                title: const Text('上下换台方向'),
                subtitle: Text(config.zapInverted ? '上键下一台' : '上键上一台'),
                onTap: () {
                  Navigator.pop(context);
                  config.onToggleZapDirection?.call();
                },
              ),
              ListTile(
                title: Text(config.currentFavorite ? '取消收藏频道' : '收藏当前频道'),
                onTap: () {
                  Navigator.pop(context);
                  config.onToggleFavorite?.call();
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  /// Remote fallback while the player controls do not hold focus
  /// (channel opening / dead stream / focus lost). Returns false
  /// whenever the controls own the remote, so playback key
  /// handling is unchanged.
  bool _onHardwareKey(KeyEvent event) {
    if (!_isTvPage || !mounted) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (_channels.isEmpty || _currentChannel == null) return false;
    final primary = FocusManager.instance.primaryFocus;
    final controlsOwnRemote = primary != null && primary is! FocusScopeNode;
    if (controlsOwnRemote && !_pageListOpen) return false;
    final repeat = event is KeyRepeatEvent;
    final key = event.logicalKey;
    if (_pageListOpen) return _pageListKey(key, repeat);
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        final name = _changeChannel(_zapInverted ? 1 : -1);
        if (name != null) _showZapHint(name);
        return true;
      case LogicalKeyboardKey.channelUp:
        final name = _changeChannel(1);
        if (name != null) _showZapHint(name);
        return true;
      case LogicalKeyboardKey.arrowDown:
        final name = _changeChannel(_zapInverted ? -1 : 1);
        if (name != null) _showZapHint(name);
        return true;
      case LogicalKeyboardKey.channelDown:
        final name = _changeChannel(-1);
        if (name != null) _showZapHint(name);
        return true;
      case LogicalKeyboardKey.select:
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.arrowRight:
        if (!repeat) _openPageList();
        return true;
      case LogicalKeyboardKey.contextMenu:
        if (!repeat) _showPageSettings();
        return true;
      case LogicalKeyboardKey.escape:
      case LogicalKeyboardKey.goBack:
        if (!repeat) _confirmExitLive();
        return true;
      default:
        return false;
    }
  }

  Widget _buildTvLayout(ThemeData theme) {
    final playing = _currentChannel != null && !_isLoading;
    return Scaffold(
      backgroundColor: Colors.black,
      // Placeholder (loading / no channels): back asks first, like
      // the playing state does in the player controls, so one
      // stray press cannot dump the user back home.
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (playing)
            _buildPlayer(tv: true)
          else
            PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, result) {
                if (!didPop) _confirmExitLive();
              },
              child: _buildTvPlaceholder(),
            ),
          // Page-level channel list + zap hint for the loading
          // state, when the player controls are not mounted yet.
          if (_pageListOpen && _currentChannel != null)
            TvLiveChannelOverlay(
              groups: _tvLiveConfig().groups,
              groupIndex: _pageListGroup,
              channelIndex: _pageListChannel,
              focusColumn: _pageListColumn,
              groupScroll: _pageGroupScroll,
              channelScroll: _pageChannelScroll,
            ),
          if (_zapHint != null && !_pageListOpen)
            Positioned(
              left: 28,
              bottom: 28,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _zapHint!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  bool _exitDialogOpen = false;

  Future<void> _confirmExitLive() async {
    if (_exitDialogOpen || !mounted) return;
    _exitDialogOpen = true;
    final exit = await showDialog<bool>(
      context: context,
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
    if (exit == true && mounted) Navigator.of(context).pop();
  }

  /// Loading / no-channel TV state. This MUST hold remote focus:
  /// with no focusable in the content area, arrow-right from the
  /// sidebar found no target and was swallowed, so an invalid first
  /// source trapped the user (Jason, 1.1.66 real device). Menu,
  /// confirm and right all open the source picker; left still
  /// returns to the sidebar through the shell scope.
  Widget _buildTvPlaceholder() {
    final message = _isLoading
        ? '正在加载直播频道…'
        : _sources.isEmpty
        ? '还没有直播源\n请到 设置 → 直播源管理 添加直播源（支持 M3U / TXT）'
        : '暂无频道\n${_loadError ?? '直播源没有返回频道，请检查直播源或切换直播源'}';
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.goBack) {
          if (event is KeyDownEvent) _confirmExitLive();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.contextMenu ||
            key == LogicalKeyboardKey.select ||
            key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.arrowRight ||
            key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown) {
          if (event is KeyDownEvent) _showSourcePicker();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isLoading) ...[
                const CircularProgressIndicator(color: Colors.white),
                const SizedBox(height: 20),
              ],
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 18,
                  height: 1.6,
                ),
              ),
              if (_sources.isNotEmpty) ...[
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white54, width: 1.5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _selectedSource == null
                        ? '按菜单键或确定键切换直播源'
                        : '当前直播源：${_selectedSource!.name}\n按菜单键或确定键切换直播源',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  TvLiveConfig _tvLiveConfig() {
    final current = _currentChannel!;
    final unique = uniqueLiveChannels(_channels);
    final number = (unique.indexWhere((c) => c.name == current.name) + 1)
        .toString()
        .padLeft(4, '0');
    final lines = liveLineIndices(_channels, current);
    final kernels = playerKernelsFor(defaultTargetPlatform);
    final now = DateTime.now();
    final groupsKey = (
      identityHashCode(_channels),
      identityHashCode(_guide),
      identityHashCode(_favoriteNames),
      current.name,
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
    );
    if (_cachedGroups == null || _cachedGroupsKey != groupsKey) {
      _cachedGroupsKey = groupsKey;
      _cachedGroups = buildTvLiveGroups(
        channels: _channels,
        current: current,
        guide: _guide,
        favoriteNames: _favoriteNames,
        now: now,
      );
    }
    final configKey = (
      groupsKey,
      identityHashCode(_sources),
      _selectedSource?.key,
      _kernel,
      _favoriteNames.contains(current.name),
      _channels.indexOf(current),
      _zapInverted,
    );
    if (_cachedConfig != null && _cachedConfigKey == configKey) {
      return _cachedConfig!;
    }
    _cachedConfigKey = configKey;
    return _cachedConfig = TvLiveConfig(
      groups: _cachedGroups!,
      currentLabel: '$number  ${current.name}',
      currentProgramme: _guide[current.guideKey]
          ?.where((item) => item.isOnAir(now))
          .firstOrNull
          ?.title,
      onChannelSelected: (index) {
        if (index >= 0 && index < _channels.length) {
          _zapTimer?.cancel();
          _pendingChannel = null;
          setState(() {
            _autoFallbackArmed = false;
            _currentChannel = _channels[index];
          });
        }
      },
      sourceNames: _sources.map((s) => s.name).toList(),
      sourceIndex: _sources.indexOf(_selectedSource ?? _sources.first),
      onSourceSelected: (index) {
        if (index >= 0 && index < _sources.length) {
          _manualLoadChannels(_sources[index]);
        }
      },
      lineCount: lines.length,
      lineIndex: lines.indexOf(_channels.indexOf(current)).clamp(0, 1 << 30),
      onLineSelected: (index) {
        if (index >= 0 && index < lines.length) {
          _zapTimer?.cancel();
          _pendingChannel = null;
          setState(() {
            _autoFallbackArmed = false;
            _currentChannel = _channels[lines[index]];
          });
        }
      },
      kernelLabels: [
        for (final k in kernels)
          k == PlayerKernel.mpv ? '${k.label}（直播推荐）' : k.label,
      ],
      kernelIndex: kernels.indexOf(_kernel).clamp(0, kernels.length - 1),
      onKernelSelected: (index) {
        if (index < 0 || index >= kernels.length) return;
        final kernel = kernels[index];
        if (kernel == _kernel) return;
        PlayerKernelStore.save(kernel);
        // Reopen the same channel on the new kernel right away.
        setState(() {
          _kernel = kernel;
          _playbackRevision++;
        });
      },
      currentFavorite: _favoriteNames.contains(current.name),
      onToggleFavorite: _toggleFavorite,
      onShowGuide: _selectedSource?.epg?.trim().isNotEmpty == true
          ? (context) => _showGuide(context)
          : null,
      zapInverted: _zapInverted,
      onToggleZapDirection: () {
        setState(() => _zapInverted = !_zapInverted);
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setBool('live_zap_inverted', _zapInverted),
        );
      },
    );
  }

  Widget _buildPCLayout(ThemeData theme) {
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: theme.dividerColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          // 左侧播放区域
          Expanded(
            flex: 7,
            child: Container(color: Colors.black, child: _buildPlayer()),
          ),
          // 右侧列表区域
          Container(
            width: 350,
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(left: BorderSide(color: theme.dividerColor)),
            ),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: theme.dividerColor),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.tv,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _currentChannel?.name ?? '选择频道',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${_channels.length} 频道',
                        style: TextStyle(
                          fontSize: 11,
                          color: theme.colorScheme.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildChannelList(theme)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(ThemeData theme) {
    return Column(
      children: [
        // 上方播放器
        Container(
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: AspectRatio(aspectRatio: 16 / 9, child: _buildPlayer()),
        ),
        const SizedBox(height: 16),
        // 下方列表
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: theme.dividerColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: _buildChannelList(theme),
          ),
        ),
      ],
    );
  }

  Widget _buildPlayer({bool tv = false}) {
    if (_currentChannel == null) {
      return const Center(
        child: Text('请选择频道', style: TextStyle(color: Colors.white54)),
      );
    }

    return KeyedSubtree(
      key: _playerSlot,
      child: EchoVideoPlayer(
        url: _currentChannel!.url,
        title: _currentChannel!.name,
        isLive: true,
        onChannelChange: _changeChannel,
        onPlaybackFailed: _onPlaybackFailed,
        playbackRevision: _playbackRevision,
        tvLiveConfig: tv ? _tvLiveConfig : null,
        // TV live kernel (MPV by default, manual choice wins);
        // VOD and non-TV live keep the global kernel untouched.
        kernelOverride: tv ? _kernel : null,
        httpHeaders: {
          ...?_selectedSource?.requestHeaders,
          ..._currentChannel!.requestHeaders,
        },
      ),
    );
  }

  void _showGuide([BuildContext? sheetContext]) {
    final channel = _currentChannel!;
    final now = DateTime.now();
    final programmes = (_guide[channel.guideKey] ?? const <LiveProgramme>[])
        .where((programme) => programme.stop.isAfter(now))
        .toList();
    showModalBottomSheet<void>(
      // From the TV live menu the sheet must open above the
      // fullscreen route, so it uses the controls' context.
      context: sheetContext ?? context,
      useRootNavigator: sheetContext != null,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              '${channel.name} · 节目单',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (programmes.isEmpty)
              ListTile(
                title: Text(
                  _loadingGuide
                      ? '正在加载节目单…'
                      : _guideFailed
                      ? '节目单加载失败'
                      : '暂无节目',
                ),
              ),
            for (final programme in programmes)
              ListTile(
                // Focusable so the remote can scroll the guide; autofocus
                // lands on the programme currently on air.
                autofocus: programme.isOnAir(now),
                onTap: () {},
                contentPadding: EdgeInsets.zero,
                title: Text(programme.title),
                subtitle: Text(
                  MaterialLocalizations.of(context).formatTimeOfDay(
                    TimeOfDay.fromDateTime(programme.start.toLocal()),
                    alwaysUse24HourFormat: true,
                  ),
                ),
                trailing: programme.isOnAir(now) ? const Text('正在播出') : null,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildChannelList(ThemeData theme) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_channels.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _loadError == null ? '暂无频道' : '暂无频道\n$_loadError',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final now = DateTime.now();
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: _channels.length,
      itemBuilder: (context, index) {
        final channel = _channels[index];
        final isSelected = _currentChannel == channel;
        final programme = _guide[channel.guideKey]
            ?.where((item) => item.isOnAir(now))
            .firstOrNull;

        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TvFocusBorder(
            child: InkWell(
              focusNode: isSelected ? _currentChannelFocus : null,
              onTap: () => setState(() {
                _autoFallbackArmed = false;
                _currentChannel = channel;
              }),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isSelected
                      ? theme.colorScheme.primary.withValues(alpha: 0.1)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected
                        ? theme.colorScheme.primary.withValues(alpha: 0.3)
                        : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    if (channel.logo != null && channel.logo!.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.network(
                          channel.logo!,
                          width: 32,
                          height: 32,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) => Icon(
                            LucideIcons.tv,
                            size: 20,
                            color: theme.colorScheme.secondary,
                          ),
                        ),
                      )
                    else
                      Icon(
                        LucideIcons.tv,
                        size: 20,
                        color: theme.colorScheme.secondary,
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            channel.name,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: isSelected
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurface,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (programme != null || channel.group != null)
                            Text(
                              programme?.title ?? channel.group!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: theme.colorScheme.secondary.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (isSelected)
                      Icon(
                        LucideIcons.play,
                        size: 14,
                        color: theme.colorScheme.primary,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
