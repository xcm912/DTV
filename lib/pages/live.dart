import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../services/live_service.dart';
import '../services/config_service.dart';
import '../models/live.dart';
import '../widgets/zen_ui.dart';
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
  bool _channelFocusClaimed = false;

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
    // On TV, land the remote on the current channel once channels first
    // load (not on every rebuild/source switch afterwards).
    if (!_channelFocusClaimed && channels.isNotEmpty) {
      _channelFocusClaimed = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            isTvMode(context, ref.read(androidTvProvider).value ?? false) &&
            ModalRoute.of(context)?.isCurrent == true) {
          _currentChannelFocus.requestFocus();
        }
      });
    }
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
    final index = _channels.indexOf(_currentChannel!);
    if (index < 0) return null;
    final next = _channels[(index + delta) % _channels.length];
    setState(() => _currentChannel = next);
    return next.name;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    // A 960-wide TV viewport is exactly at the old breakpoint; TV gets
    // the side-by-side layout from 800 logical px up.
    final isPC = screenWidth > 960 || (isTv && screenWidth >= 800);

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
                    itemBuilder: (context) => _sources.map((s) => PopupMenuItem(
                      value: s,
                      child: Text(s.name, style: const TextStyle(fontSize: 13)),
                    )).toList(),
                  ),
              ],
            ),
            SliverFillRemaining(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  isPC ? 48 : 16, 
                  0, 
                  isPC ? 48 : 16, 
                  isPC ? 48 : 16
                ),
                child: isPC ? _buildPCLayout(theme) : _buildMobileLayout(theme),
              ),
            ),
          ],
        ),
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
            child: Container(
              color: Colors.black,
              child: _buildPlayer(),
            ),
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
                    border: Border(bottom: BorderSide(color: theme.dividerColor)),
                  ),
                  child: Row(
                    children: [
                      Icon(LucideIcons.tv, size: 18, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _currentChannel?.name ?? '选择频道',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${_channels.length} 频道',
                        style: TextStyle(fontSize: 11, color: theme.colorScheme.secondary),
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
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: _buildPlayer(),
          ),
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

  Widget _buildPlayer() {
    if (_currentChannel == null) {
      return const Center(child: Text('请选择频道', style: TextStyle(color: Colors.white54)));
    }

    return KeyedSubtree(
      key: _playerSlot,
      child: EchoVideoPlayer(
        url: _currentChannel!.url,
        title: _currentChannel!.name,
        isLive: true,
        onChannelChange: _changeChannel,
        httpHeaders: {...?_selectedSource?.requestHeaders, ..._currentChannel!.requestHeaders},
      ),
    );
  }

  void _showGuide() {
    final channel = _currentChannel!;
    final now = DateTime.now();
    final programmes = (_guide[channel.guideKey] ?? const <LiveProgramme>[])
        .where((programme) => programme.stop.isAfter(now)).toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Text('${channel.name} · 节目单', style: Theme.of(context).textTheme.titleLarge),
          if (programmes.isEmpty)
            ListTile(title: Text(_loadingGuide ? '正在加载节目单…' : _guideFailed ? '节目单加载失败' : '暂无节目')),
          for (final programme in programmes)
            ListTile(
              // Focusable so the remote can scroll the guide; autofocus
              // lands on the programme currently on air.
              autofocus: programme.isOnAir(now),
              onTap: () {},
              contentPadding: EdgeInsets.zero,
              title: Text(programme.title),
              subtitle: Text(MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(programme.start.toLocal()), alwaysUse24HourFormat: true)),
              trailing: programme.isOnAir(now) ? const Text('正在播出') : null,
            ),
        ],
      )),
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
        final programme = _guide[channel.guideKey]?.where((item) => item.isOnAir(now)).firstOrNull;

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
                color: isSelected ? theme.colorScheme.primary.withValues(alpha: 0.1) : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected ? theme.colorScheme.primary.withValues(alpha: 0.3) : Colors.transparent,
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
                        errorBuilder: (_, __, ___) => Icon(LucideIcons.tv, size: 20, color: theme.colorScheme.secondary),
                      ),
                    )
                  else
                    Icon(LucideIcons.tv, size: 20, color: theme.colorScheme.secondary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          channel.name,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            color: isSelected ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (programme != null || channel.group != null)
                          Text(
                            programme?.title ?? channel.group!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: theme.colorScheme.secondary.withValues(alpha: 0.6)),
                          ),
                      ],
                    ),
                  ),
                  if (isSelected)
                    Icon(LucideIcons.play, size: 14, color: theme.colorScheme.primary),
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
