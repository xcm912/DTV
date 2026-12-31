import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../services/fm_radio_service.dart';
import '../widgets/fm_audio_player.dart';
import '../widgets/zen_ui.dart';

/// FM 电台 (Jason 1.1.67, phone/tablet only — TV/Windows have no
/// entry). Subscriptions are user-added JSON (iPlayr shape) or
/// m3u playlists; stations show logo + name, tap to play in the
/// bottom bar, which keeps playing after leaving this page.
class FmRadioPage extends StatefulWidget {
  const FmRadioPage({super.key});

  @override
  State<FmRadioPage> createState() => _FmRadioPageState();
}

class _FmRadioPageState extends State<FmRadioPage> {
  final _store = FmRadioStore();
  List<FmSubscription> _subs = const [];
  FmSubscription? _current;
  List<FmStation> _stations = const [];
  bool _loading = true;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final subs = await _store.subscriptions();
      final selectedId = await _store.selectedId();
      final current =
          subs.where((s) => s.id == selectedId).firstOrNull ?? subs.firstOrNull;
      if (!mounted) return;
      setState(() {
        _subs = subs;
        _current = current;
      });
      if (current == null) {
        setState(() {
          _stations = const [];
          _loading = false;
        });
        return;
      }
      final stations = await _store.fetchStations(current);
      if (!mounted) return;
      setState(() {
        _stations = stations;
        _loading = false;
      });
    } on FmRadioException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '加载 FM 订阅失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _switchTo(FmSubscription sub) async {
    await _store.select(sub.id);
    if (!mounted) return;
    setState(() => _current = sub);
    await _load(refresh: true);
  }

  Future<void> _addSubscription() async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();
    final added = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('添加 FM 订阅'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: '名称（可留空）',
                hintText: '例如：国内电台',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '订阅链接',
                hintText: 'https://…/国内电台.json 或 .m3u',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await _store.add(nameController.text, urlController.text);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext, true);
                }
              } on FormatException catch (error) {
                if (!dialogContext.mounted) return;
                ScaffoldMessenger.of(
                  dialogContext,
                ).showSnackBar(SnackBar(content: Text(error.message)));
              }
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
    nameController.dispose();
    urlController.dispose();
    if (added == true && mounted) await _load(refresh: true);
  }

  Future<void> _removeSubscription(FmSubscription sub) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这个 FM 订阅？'),
        content: Text('「${sub.name}」会被删除，电台列表随之清空。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _store.remove(sub.id);
    if (mounted) await _load(refresh: true);
  }

  List<FmStation> get _visible {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _stations;
    return [
      for (final station in _stations)
        if (station.name.toLowerCase().contains(query) ||
            (station.group ?? '').toLowerCase().contains(query))
          station,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = _visible;
    // Group headers only when the playlist actually carries groups.
    final hasGroups = visible.any(
      (s) => s.group != null && s.group!.isNotEmpty,
    );
    return ZenScaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            backgroundColor: Colors.transparent,
            floating: true,
            title: const Text(
              'FM 电台',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            actions: [
              if (_current != null)
                IconButton(
                  icon: const Icon(LucideIcons.refreshCw),
                  tooltip: '刷新订阅',
                  onPressed: _loading ? null : () => _load(refresh: true),
                ),
              IconButton(
                icon: const Icon(LucideIcons.plus),
                tooltip: '添加 FM 订阅',
                onPressed: _addSubscription,
              ),
              const SizedBox(width: 4),
            ],
          ),
          if (_subs.isNotEmpty)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 48,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: _subs.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final sub = _subs[index];
                    final selected = sub.id == _current?.id;
                    return InputChip(
                      label: Text(sub.name),
                      selected: selected,
                      onPressed: () => unawaited(_switchTo(sub)),
                      onDeleted: () => unawaited(_removeSubscription(sub)),
                    );
                  },
                ),
              ),
            ),
          if (_stations.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  decoration: InputDecoration(
                    hintText: '搜索电台（共 ${_stations.length} 台）',
                    prefixIcon: const Icon(LucideIcons.search, size: 20),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
            ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_subs.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.radio,
                        size: 52,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        '还没有 FM 订阅',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '点右上角 + 添加订阅链接\n支持 JSON 和 m3u 电台订阅，添加后点电台即可播放。',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: _addSubscription,
                        icon: const Icon(LucideIcons.plus),
                        label: const Text('添加订阅'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (_error != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(LucideIcons.radio, size: 48),
                      const SizedBox(height: 16),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: () => _load(refresh: true),
                        icon: const Icon(LucideIcons.refreshCw),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (visible.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Text('没有找到这个电台')),
            )
          else
            SliverList.builder(
              itemCount: visible.length,
              itemBuilder: (context, index) {
                final station = visible[index];
                final showGroup =
                    hasGroups &&
                    station.group != null &&
                    station.group!.isNotEmpty &&
                    (index == 0 || visible[index - 1].group != station.group);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showGroup)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                        child: Text(
                          station.group!,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ListenableBuilder(
                      listenable: FmAudioPlayerController.instance,
                      builder: (context, _) {
                        final player = FmAudioPlayerController.instance;
                        final current = player.isCurrent(station);
                        return ListTile(
                          leading: FmStationLogo(station: station),
                          title: Text(
                            station.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: current
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: current ? theme.colorScheme.primary : null,
                            ),
                          ),
                          subtitle:
                              station.group == null || station.group!.isEmpty
                              ? null
                              : Text(station.group!, maxLines: 1),
                          trailing: current
                              ? ValueListenableBuilder<bool>(
                                  valueListenable: player.playing,
                                  builder: (context, isPlaying, _) => Icon(
                                    player.loading
                                        ? LucideIcons.loader
                                        : isPlaying
                                        ? LucideIcons.pause
                                        : LucideIcons.play,
                                    color: theme.colorScheme.primary,
                                  ),
                                )
                              : const Icon(LucideIcons.play, size: 20),
                          onTap: () {
                            if (current) {
                              unawaited(player.toggle());
                            } else {
                              // Queue = the full (unfiltered) list so
                              // prev/next walk every station.
                              final queueIndex = _stations.indexWhere(
                                (s) => s.identity == station.identity,
                              );
                              unawaited(
                                player.playQueue(
                                  _stations,
                                  queueIndex < 0 ? 0 : queueIndex,
                                ),
                              );
                            }
                          },
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}
