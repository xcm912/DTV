import 'package:flutter/material.dart';
import '../models/live.dart';

/// TV live (Jason 1.1.66): the live page is a picture, not a list.
/// Confirm in fullscreen (or right in preview) opens this channel
/// overlay — categories on the left, numbered channels with the
/// current programme in the middle, live picture still visible on
/// the right — and the menu key opens live settings (source, line,
/// aspect, mirror, kernel). Data + callbacks only; key handling and
/// overlay state live in ZenVideoControls so preview and the
/// fullscreen route share one implementation.

class TvLiveChannelOption {
  const TvLiveChannelOption({
    required this.index,
    required this.number,
    required this.name,
    this.programme,
    this.selected = false,
    this.favorite = false,
  });

  /// Index into the page's flat channel list.
  final int index;

  /// 1-based display number across unique channel names.
  final int number;
  final String name;
  final String? programme;
  final bool selected;
  final bool favorite;

  String get numberLabel => number.toString().padLeft(4, '0');
}

class TvLiveGroup {
  const TvLiveGroup(this.name, this.channels);
  final String name;
  final List<TvLiveChannelOption> channels;
}

class TvLiveConfig {
  const TvLiveConfig({
    required this.groups,
    required this.currentLabel,
    required this.onChannelSelected,
    this.currentProgramme,
    this.sourceNames = const [],
    this.sourceIndex = 0,
    this.onSourceSelected,
    this.lineCount = 1,
    this.lineIndex = 0,
    this.onLineSelected,
    this.kernelLabels = const [],
    this.kernelIndex = 0,
    this.onKernelSelected,
    this.currentFavorite = false,
    this.onToggleFavorite,
    this.onShowGuide,
    this.zapInverted = false,
    this.onToggleZapDirection,
  });

  final List<TvLiveGroup> groups;

  /// e.g. '0001  CCTV-1综合' for the preview hint strip.
  final String currentLabel;
  final String? currentProgramme;
  final ValueChanged<int> onChannelSelected;

  final List<String> sourceNames;
  final int sourceIndex;
  final ValueChanged<int>? onSourceSelected;

  /// Same-name entries in the source are alternate lines.
  final int lineCount;
  final int lineIndex;
  final ValueChanged<int>? onLineSelected;

  final List<String> kernelLabels;
  final int kernelIndex;
  final ValueChanged<int>? onKernelSelected;

  final bool currentFavorite;
  final VoidCallback? onToggleFavorite;

  /// EPG sheet; receives the controls' context so it opens above
  /// the fullscreen route too.
  final ValueChanged<BuildContext>? onShowGuide;

  /// Up/down zap direction preference (Jason: habits differ).
  /// false = up is previous channel, down is next (list order);
  /// true flips the arrow keys. The channel list itself always
  /// moves in list order, and dedicated channel+/− keys are
  /// never flipped.
  final bool zapInverted;
  final VoidCallback? onToggleZapDirection;
}

/// Unique channel names in first-seen order. Duplicate names are
/// alternate lines of one channel, not separate channels, so the
/// overlay, numbering and up/down zapping all work on this list.
List<LiveChannel> uniqueLiveChannels(List<LiveChannel> channels) {
  final seen = <String>{};
  return [
    for (final channel in channels)
      if (seen.add(channel.name)) channel,
  ];
}

/// Flat indices of every line (same-name entry) of [channel].
List<int> liveLineIndices(List<LiveChannel> channels, LiveChannel channel) => [
  for (var i = 0; i < channels.length; i++)
    if (channels[i].name == channel.name) i,
];

/// Category columns for the overlay: 收藏频道 (when any), 全部频道,
/// then the source's group-title groups in first-seen order.
/// Channels without a group only appear under 全部/收藏.
List<TvLiveGroup> buildTvLiveGroups({
  required List<LiveChannel> channels,
  required LiveChannel? current,
  required Map<String, List<LiveProgramme>> guide,
  required Set<String> favoriteNames,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  final unique = uniqueLiveChannels(channels);
  final numbers = {
    for (var i = 0; i < unique.length; i++) unique[i].name: i + 1,
  };

  final firstIndex = <String, int>{};
  for (var i = 0; i < channels.length; i++) {
    firstIndex.putIfAbsent(channels[i].name, () => i);
  }
  final currentIndex = current == null ? -1 : channels.indexOf(current);
  TvLiveChannelOption option(LiveChannel channel) => TvLiveChannelOption(
    index: current?.name == channel.name && currentIndex >= 0
        ? currentIndex
        : firstIndex[channel.name]!,
    number: numbers[channel.name]!,
    name: channel.name,
    programme: guide[channel.guideKey]
        ?.where((item) => item.isOnAir(at))
        .firstOrNull
        ?.title,
    selected: current?.name == channel.name,
    favorite: favoriteNames.contains(channel.name),
  );

  final favorites = unique
      .where((channel) => favoriteNames.contains(channel.name))
      .toList();
  final groupNames = <String>[];
  for (final channel in unique) {
    final group = channel.group?.trim();
    if (group != null && group.isNotEmpty && !groupNames.contains(group)) {
      groupNames.add(group);
    }
  }
  return [
    if (favorites.isNotEmpty)
      TvLiveGroup('收藏频道', favorites.map(option).toList()),
    TvLiveGroup('全部频道', unique.map(option).toList()),
    for (final group in groupNames)
      TvLiveGroup(
        group,
        unique
            .where((channel) => channel.group?.trim() == group)
            .map(option)
            .toList(),
      ),
  ];
}

/// Migu-style channel overlay. Selection is drawn, not focused:
/// the player root keeps remote focus and the controls move
/// [groupIndex]/[channelIndex], so exactly one strong highlight
/// exists and it can never be lost in traversal.
class TvLiveChannelOverlay extends StatelessWidget {
  const TvLiveChannelOverlay({
    super.key,
    required this.groups,
    required this.groupIndex,
    required this.channelIndex,
    this.focusColumn = 1,
    required this.groupScroll,
    required this.channelScroll,
  });

  final List<TvLiveGroup> groups;
  final int groupIndex;
  final int channelIndex;

  /// 0 = 一级分类 column holds the strong highlight, 1 = channel
  /// column. Exactly one column is strongly highlighted (Jason:
  /// 一级分类也要能选）.
  final int focusColumn;
  final ScrollController groupScroll;
  final ScrollController channelScroll;

  static const double groupWidth = 168;
  static const double channelWidth = 360;
  static const double groupRowHeight = 52;
  static const double channelRowHeight = 64;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) return const SizedBox.shrink();
    final group = groups[groupIndex.clamp(0, groups.length - 1)];
    return Positioned(
      left: 0,
      top: 0,
      bottom: 0,
      child: RepaintBoundary(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: groupWidth,
              color: Colors.black.withValues(alpha: 0.94),
              child: ListView.builder(
                controller: groupScroll,
                padding: const EdgeInsets.symmetric(vertical: 12),
                itemCount: groups.length,
                itemExtent: groupRowHeight,
                itemBuilder: (context, index) {
                  final active = index == groupIndex;
                  final focused = active && focusColumn == 0;
                  return Container(
                    alignment: Alignment.centerLeft,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: focused
                          ? const Color(0xFF1E9BF0)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      groups[index].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: focused
                            ? Colors.white
                            : active
                            ? const Color(0xFF3FA9F5)
                            : Colors.white70,
                        fontSize: 17,
                        fontWeight: active ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                  );
                },
              ),
            ),
            Container(
              width: channelWidth,
              color: Colors.black.withValues(alpha: 0.9),
              child: ListView.builder(
                controller: channelScroll,
                padding: const EdgeInsets.symmetric(
                  vertical: 12,
                  horizontal: 10,
                ),
                itemCount: group.channels.length,
                itemExtent: channelRowHeight,
                itemBuilder: (context, index) {
                  final channel = group.channels[index];
                  final active = index == channelIndex && focusColumn == 1;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: active
                          ? const Color(0xFF1E9BF0)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Text(
                          channel.numberLabel,
                          style: TextStyle(
                            color: active ? Colors.white : Colors.white60,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      channel.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (channel.favorite) ...[
                                    const SizedBox(width: 6),
                                    Icon(
                                      Icons.favorite,
                                      size: 14,
                                      color: active
                                          ? Colors.white
                                          : Colors.redAccent,
                                    ),
                                  ],
                                  if (channel.selected) ...[
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.bar_chart,
                                      size: 16,
                                      color: active
                                          ? Colors.white
                                          : const Color(0xFF3FA9F5),
                                    ),
                                  ],
                                ],
                              ),
                              if (channel.programme != null)
                                Text(
                                  channel.programme!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: active
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : Colors.white54,
                                    fontSize: 13,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
