import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/android_tv_provider.dart';
import '../services/douban_explore_filters.dart';
import 'horizontal_mouse_scroll.dart';
import 'remote_action.dart';
import 'package:lucide_icons/lucide_icons.dart';

/// Preset chips plus always-visible type/region/year/sort filters.
///
/// Selections are owned by the parent page so preset and filter choices
/// compose (and survive preset switches) instead of resetting each other.
class DoubanSelector extends ConsumerWidget {
  final String type;
  final String primarySelection;
  final Map<String, String> multiSelections;
  final Function(String) onPrimaryChange;
  final Function(Map<String, String>) onMultiLevelChange;

  const DoubanSelector({
    super.key,
    required this.type,
    required this.primarySelection,
    required this.multiSelections,
    required this.onPrimaryChange,
    required this.onMultiLevelChange,
  });

  int get _activeFilterCount =>
      [
        multiSelections['type'],
        multiSelections['region'],
        multiSelections['year'],
      ].where((value) => value != null && value != 'all').length +
      ((multiSelections['sort'] ?? 'T') != 'T' ? 1 : 0);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isPC =
        screenWidth > 800 ||
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);

    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    return isPC
        ? _buildPCLayout(context, isTv: isTv)
        : _buildMobileLayout(context);
  }

  Widget _primaryRow({required double spacing}) {
    final options = DoubanExploreFilters.primaryOptions(type);
    return SizedBox(
      height: 36,
      child: HorizontalMouseScroll(
        builder: (context, controller) => ListView.builder(
        controller: controller,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: options.length,
        itemBuilder: (context, index) {
          final (label, value) = options[index];
          return Padding(
            padding: EdgeInsets.only(right: spacing),
            child: _FilterChip(
              label: label,
              isActive: primarySelection == value,
              onTap: () => onPrimaryChange(value),
            ),
          );
        },
        ),
      ),
    );
  }

  // --- PC/TV：主分类行 + 四个下拉筛选，始终可见 ---
  Widget _buildPCLayout(BuildContext context, {required bool isTv}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _primaryRow(spacing: 12),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: _categories()
              .map((cat) => _buildPCMenuButton(context, cat, isTv: isTv))
              .toList(),
        ),
      ],
    );
  }

  Widget _buildPCMenuButton(
    BuildContext context,
    _Category cat, {
    required bool isTv,
  }) {
    final currentVal = multiSelections[cat.key] ?? cat.defaultValue;
    final currentLabel = cat.options
        .firstWhere((o) => o.value == currentVal)
        .label;
    final isDefault = currentVal == cat.defaultValue;
    final theme = Theme.of(context);

    if (isTv) {
      // TV: PopupMenuItem highlight relies on theme focusColor,
      // which is transparent on TV, so D-pad movement showed no
      // visible focus (Jason真机反馈). Use a custom menu whose
      // items are RemoteActions with the blue focus ring.
      return _TvFilterMenuButton(
        label: isDefault ? cat.label : '${cat.label} · $currentLabel',
        isDefault: isDefault,
        options: cat.options,
        currentValue: currentVal,
        onSelected: (val) =>
            onMultiLevelChange({...multiSelections, cat.key: val}),
      );
    }

    return TvFocusBorder(
      borderRadius: 10,
      child: PopupMenuButton<String>(
        tooltip: '',
        offset: const Offset(0, 42),
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        constraints: const BoxConstraints(maxHeight: 420),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onSelected: (val) =>
            onMultiLevelChange({...multiSelections, cat.key: val}),
        itemBuilder: (context) => cat.options
            .map(
              (opt) => PopupMenuItem(
                value: opt.value,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        opt.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: opt.value == currentVal
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (opt.value == currentVal)
                      Icon(
                        LucideIcons.check,
                        size: 14,
                        color: theme.colorScheme.primary,
                      ),
                  ],
                ),
              ),
            )
            .toList(),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isDefault
                ? theme.colorScheme.onSurface.withValues(alpha: 0.05)
                : theme.colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDefault
                  ? Colors.transparent
                  : theme.colorScheme.primary.withValues(alpha: 0.2),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isDefault ? cat.label : '${cat.label} · $currentLabel',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isDefault ? FontWeight.normal : FontWeight.bold,
                  color: isDefault
                      ? theme.colorScheme.secondary
                      : theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                LucideIcons.chevronDown,
                size: 14,
                color: isDefault
                    ? theme.colorScheme.secondary
                    : theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- 移动端：主分类行 + 始终可见的筛选按钮 ---
  Widget _buildMobileLayout(BuildContext context) {
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(child: _primaryRow(spacing: 8)),
          const VerticalDivider(width: 16, indent: 8, endIndent: 8),
          _buildMobileDrawerButton(context),
        ],
      ),
    );
  }

  Widget _buildMobileDrawerButton(BuildContext context) {
    final theme = Theme.of(context);
    final active = _activeFilterCount;
    return RemoteAction(
      onActivate: () => _showMobileFilterDrawer(context),
      child: GestureDetector(
        onTap: () => _showMobileFilterDrawer(context),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.filter,
                size: 14,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 6),
              Text(
                active > 0 ? '筛选 · $active' : '筛选',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showMobileFilterDrawer(BuildContext context) {
    final selections = Map<String, String>.of(multiSelections);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setDrawerState) => _MobileFilterDrawer(
          categories: _categories(),
          selections: selections,
          onUpdate: (key, val) {
            setDrawerState(() => selections[key] = val);
            onMultiLevelChange(Map.of(selections));
          },
        ),
      ),
    );
  }

  List<_Category> _categories() {
    final genres = [
      ...DoubanExploreFilters.genres,
      if (type == 'show') ...DoubanExploreFilters.showGenres,
    ].where((genre) => !(type == 'anime' && genre == '动画')).toList();
    return [
      _Category(
        key: 'type',
        label: '类型',
        defaultValue: 'all',
        options: [
          const _Option(label: '全部', value: 'all'),
          for (final genre in genres) _Option(label: genre, value: genre),
        ],
      ),
      _Category(
        key: 'region',
        label: '地区',
        defaultValue: 'all',
        options: [
          const _Option(label: '全部', value: 'all'),
          for (final region in DoubanExploreFilters.regions)
            _Option(label: region, value: region),
        ],
      ),
      _Category(
        key: 'year',
        label: '年代',
        defaultValue: 'all',
        options: [
          const _Option(label: '全部', value: 'all'),
          for (final year in DoubanExploreFilters.yearValues())
            _Option(label: year, value: year),
        ],
      ),
      _Category(
        key: 'sort',
        label: '排序',
        defaultValue: 'T',
        options: [
          for (final entry in DoubanExploreFilters.sortOptions.entries)
            _Option(label: entry.value, value: entry.key),
        ],
      ),
    ];
  }
}

class _TvFilterMenuButton extends StatefulWidget {
  final String label;
  final bool isDefault;
  final List<_Option> options;
  final String currentValue;
  final ValueChanged<String> onSelected;

  const _TvFilterMenuButton({
    required this.label,
    required this.isDefault,
    required this.options,
    required this.currentValue,
    required this.onSelected,
  });

  @override
  State<_TvFilterMenuButton> createState() => _TvFilterMenuButtonState();
}

class _TvFilterMenuButtonState extends State<_TvFilterMenuButton> {
  final _focusNode = FocusNode(debugLabel: 'douban-filter-button');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _openMenu() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => _TvFilterMenuDialog(
        options: widget.options,
        currentValue: widget.currentValue,
      ),
    );
    if (!mounted) return;
    if (selected != null) widget.onSelected(selected);
    // Focus returns to the filter button either way (select/back).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RemoteAction(
      focusNode: _focusNode,
      onActivate: _openMenu,
      child: GestureDetector(
        onTap: _openMenu,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: widget.isDefault
                ? theme.colorScheme.onSurface.withValues(alpha: 0.05)
                : theme.colorScheme.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: widget.isDefault
                  ? Colors.transparent
                  : theme.colorScheme.primary.withValues(alpha: 0.2),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: widget.isDefault
                      ? FontWeight.normal
                      : FontWeight.bold,
                  color: widget.isDefault
                      ? theme.colorScheme.secondary
                      : theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                LucideIcons.chevronDown,
                size: 14,
                color: widget.isDefault
                    ? theme.colorScheme.secondary
                    : theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// TV filter menu: every option is a RemoteAction, so the blue
/// focus ring visibly follows the D-pad. Opens focused on the
/// current value; confirm selects, back closes.
class _TvFilterMenuDialog extends StatefulWidget {
  final List<_Option> options;
  final String currentValue;

  const _TvFilterMenuDialog({
    required this.options,
    required this.currentValue,
  });

  @override
  State<_TvFilterMenuDialog> createState() => _TvFilterMenuDialogState();
}

class _TvFilterMenuDialogState extends State<_TvFilterMenuDialog> {
  late final List<FocusNode> _nodes = [
    for (final opt in widget.options)
      FocusNode(debugLabel: 'tv-filter-option-${opt.value}'),
  ];

  @override
  void initState() {
    super.initState();
    // Autofocus alone does not reliably claim focus inside a fresh
    // dialog route on TV boxes; request it explicitly so the ring
    // starts on the current value and follows the D-pad from there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final index = widget.options.indexWhere(
        (o) => o.value == widget.currentValue,
      );
      if (index >= 0) _nodes[index].requestFocus();
    });
  }

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final currentValue = widget.currentValue;
    final theme = Theme.of(context);
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 460),
        child: TvFocusTraversalGroup(
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: options.length,
            itemBuilder: (context, index) {
              final opt = options[index];
              final isCurrent = opt.value == currentValue;
              return RemoteAction(
                key: ValueKey('tv-filter-option-${opt.value}'),
                focusNode: _nodes[index],
                onActivate: () => Navigator.of(context).pop(opt.value),
                child: GestureDetector(
                  onTap: () => Navigator.of(context).pop(opt.value),
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            opt.label,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: isCurrent
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                        if (isCurrent)
                          Icon(
                            LucideIcons.check,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return RemoteAction(
      onActivate: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          height: 32,
          decoration: BoxDecoration(
            color: isActive
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurface.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
              color: isActive
                  ? (theme.brightness == Brightness.dark
                        ? Colors.black
                        : Colors.white)
                  : theme.colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileFilterDrawer extends StatelessWidget {
  final List<_Category> categories;
  final Map<String, String> selections;
  final Function(String, String) onUpdate;

  const _MobileFilterDrawer({
    required this.categories,
    required this.selections,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '高级筛选',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(LucideIcons.x, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: categories.map((cat) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cat.label,
                          style: TextStyle(
                            color: theme.colorScheme.secondary,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: cat.options.map((opt) {
                            final isActive = selections[cat.key] == opt.value;
                            return _FilterChip(
                              label: opt.label,
                              isActive: isActive,
                              onTap: () => onUpdate(cat.key, opt.value),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: theme.brightness == Brightness.dark
                    ? Colors.black
                    : Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              child: const Text(
                '应用筛选',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _Category {
  final String key;
  final String label;
  final String defaultValue;
  final List<_Option> options;
  _Category({
    required this.key,
    required this.label,
    required this.defaultValue,
    required this.options,
  });
}

class _Option {
  final String label;
  final String value;
  const _Option({required this.label, required this.value});
}
