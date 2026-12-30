import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../models/site.dart';
import '../providers/favorites_provider.dart';
import 'remote_action.dart';

/// Heart toggle shared by every source entry point (Jason
/// 1.1.63): collection detail, WebDAV folder, Emby item,
/// TVBox/py, CatPaw, Hiker, web source. State comes from the
/// unified favorites store, so the home row and every entry
/// point always agree. Focusable for the TV remote (blue ring
/// via [TvFocusBorder]); touch/mouse on other platforms.
class FavoriteButton extends ConsumerWidget {
  const FavoriteButton({
    super.key,
    required this.favorite,
    this.labeled = false,
    this.iconSize = 22,
  });

  /// The favorite to toggle. Identity decides the state; the
  /// rest is stored when favoriting.
  final Favorite favorite;

  /// Show a 收藏/已收藏 text button instead of a bare heart.
  final bool labeled;
  final double iconSize;

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    final added = await ref.read(favoritesProvider.notifier).toggle(favorite);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(added ? '已收藏到首页' : '已取消收藏'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoritesProvider).value ?? const [];
    final active = favorites.any((f) => f.identity == favorite.identity);
    final icon = Icon(
      active ? Icons.favorite : LucideIcons.heart,
      size: iconSize,
      color: active ? Colors.redAccent : null,
    );
    if (labeled) {
      return TvFocusBorder(
        borderRadius: 20,
        child: OutlinedButton.icon(
          key: ValueKey('favorite-${favorite.identity}'),
          onPressed: () => unawaited(_toggle(context, ref)),
          icon: icon,
          label: Text(active ? '已收藏' : '收藏'),
        ),
      );
    }
    return TvFocusBorder(
      borderRadius: 999,
      child: IconButton(
        key: ValueKey('favorite-${favorite.identity}'),
        tooltip: active ? '取消收藏' : '收藏',
        onPressed: () => unawaited(_toggle(context, ref)),
        icon: icon,
      ),
    );
  }
}
