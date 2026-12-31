import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
  int _sourceRequest = 0;
  Map<String, List<LiveProgramme>> _guide = {};
  bool _loadingGuide = false;
  bool _guideFailed = false;
  Timer? _guideClock;
  final _currentChannelFocus = FocusNode(debugLabel: 'current live channel');
  // TV live: favourite channel names (persisted), kernel choice and
  // a revision bump to reopen the stream after a kernel switch.
  Set<String> _favoriteNames = {};
  PlayerKernel _kernel = PlayerKernelStore.current;
  int _playbackRevision = 0;

  @override
  void dispose() {
    _currentChannelFocus.dispose();
    _guideClock?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadSources();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        _favoriteNames =
            (prefs.getStringList('live_favorite_channels') ?? const []).toSet();
      });
    });
    PlayerKernelStore.load().then((kernel) {
      if (mounted) setState(() => _kernel = kernel);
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
    if (sources.isNotEmpty && mounted) {
      setState(() {
        _sources = sources;
        _selectedSource = sources.first;
      });
      _loadChannels(sources.first);
    }
  }

  void _loadChannels(LiveSource source) async {
    final request = ++_sourceRequest;
    _guideClock?.cancel();
    setState(() {
      _selectedSource = source;
      _isLoading = true;
      _currentChannel = null;
      _channels = [];
      _guide = {};
      _guideFailed = false;
      _loadingGuide = source.epg?.trim().isNotEmpty == true;
    });
    final service = ref.read(liveServiceProvider);
    final channels = await service.fetchChannels(source);
    if (!mounted || request != _sourceRequest) return;
    setState(() {
      _channels = channels;
      _isLoading = false;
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

  /// Fullscreen-remote channel change: wraps around the channel list
  /// and returns the new channel name for the on-screen hint. The
  /// player widget is not keyed by URL, so the fullscreen route and
  /// remote focus survive the switch.
  String? _changeChannel(int delta) {
    if (_channels.isEmpty || _currentChannel == null) return null;
    // Zap across unique channel names; same-name entries are
    // alternate lines of one channel (menu → 线路), not channels.
    final unique = uniqueLiveChannels(_channels);
    final index = unique.indexWhere(
      (channel) => channel.name == _currentChannel!.name,
    );
    if (index < 0) return null;
    final next = unique[(index + delta) % unique.length];
    setState(() => _currentChannel = next);
    final number = (unique.indexOf(next) + 1).toString().padLeft(4, '0');
    return '$number  ${next.name}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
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
                  onSelected: _loadChannels,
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
  Widget _buildTvLayout(ThemeData theme) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: _isLoading
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Colors.white),
                  SizedBox(height: 16),
                  Text(
                    '正在加载直播频道…',
                    style: TextStyle(color: Colors.white70, fontSize: 16),
                  ),
                ],
              ),
            )
          : _currentChannel == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  _sources.isEmpty
                      ? '还没有直播源\n请到 设置 → 直播源管理 添加 M3U 直播源'
                      : '暂无频道\n直播源没有返回频道，请检查直播源或在菜单里切换直播源',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 18,
                    height: 1.6,
                  ),
                ),
              ),
            )
          : _buildPlayer(tv: true),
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
    return TvLiveConfig(
      groups: buildTvLiveGroups(
        channels: _channels,
        current: current,
        guide: _guide,
        favoriteNames: _favoriteNames,
      ),
      currentLabel: '$number  ${current.name}',
      currentProgramme: _guide[current.guideKey]
          ?.where((item) => item.isOnAir(now))
          .firstOrNull
          ?.title,
      onChannelSelected: (index) {
        if (index >= 0 && index < _channels.length) {
          setState(() => _currentChannel = _channels[index]);
        }
      },
      sourceNames: _sources.map((s) => s.name).toList(),
      sourceIndex: _sources.indexOf(_selectedSource ?? _sources.first),
      onSourceSelected: (index) {
        if (index >= 0 && index < _sources.length) {
          _loadChannels(_sources[index]);
        }
      },
      lineCount: lines.length,
      lineIndex: lines.indexOf(_channels.indexOf(current)).clamp(0, 1 << 30),
      onLineSelected: (index) {
        if (index >= 0 && index < lines.length) {
          setState(() => _currentChannel = _channels[lines[index]]);
        }
      },
      kernelLabels: kernels.map((k) => k.label).toList(),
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
        playbackRevision: _playbackRevision,
        tvLiveConfig: tv ? _tvLiveConfig : null,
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
      return const Center(child: Text('暂无频道'));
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
              onTap: () => setState(() => _currentChannel = channel),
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
