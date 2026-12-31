import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../models/movie.dart';
import '../models/site.dart';
import '../providers/android_tv_provider.dart';
import '../providers/favorites_provider.dart';
import '../services/catpaw_service.dart';
import '../services/hiker_service.dart';
import '../services/iduanju_service.dart';
import '../services/media_server_service.dart';
import '../services/tvbox_service.dart';
import '../services/web_source_discovery.dart';
import '../widgets/cover_image.dart';
import '../widgets/remote_action.dart';
import '../widgets/zen_ui.dart';
import 'hiker.dart';
import 'iduanju.dart';
import 'media_servers.dart';
import 'tvbox.dart';
import 'video_detail.dart';
import 'web_sources.dart';

/// 我的收藏 (Jason 1.1.63): sidebar entry under 直播 (bottom nav
/// on phones), poster wall of every favorited title/folder.
/// Tap plays: WebDAV = whole folder queue, Emby = season queue,
/// other sources reopen their detail with all episodes (VOD
/// detail resumes last episode/progress from play history).
class FavoritesPage extends ConsumerStatefulWidget {
  const FavoritesPage({super.key});

  @override
  ConsumerState<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends ConsumerState<FavoritesPage> {
  Future<void> _openFavorite(Favorite favorite) async {
    try {
      switch (favorite.kind) {
        case 'webdav':
          final server = await _mediaServer(
            ref.read(webDavStoreProvider),
            favorite,
          );
          if (!mounted) return;
          await playWebDavFavoriteFolder(context, server, favorite);
        case 'emby':
          final server = await _mediaServer(
            ref.read(embyStoreProvider),
            favorite,
          );
          if (!mounted) return;
          await playEmbyFavorite(context, server, favorite);
        case 'tvbox':
        case 'catpaw':
          final catPaw = favorite.kind == 'catpaw';
          final sources = catPaw
              ? await ref.read(catPawServiceProvider).sources()
              : await ref.read(tvBoxServiceProvider).sources();
          final source = sources
              .where((s) => s.id == favorite.sourceId && s.enabled)
              .firstOrNull;
          if (source == null) {
            throw const FavoriteUnavailable('这个收藏的源已被删除或停用');
          }
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TvBoxVideoPage(
                source: source,
                catPaw: catPaw,
                video: VideoDetail(
                  id: favorite.itemId,
                  title: favorite.title,
                  poster: favorite.cover,
                  playGroups: const [],
                  source: source.id,
                  sourceName: source.name,
                  year: favorite.year.isEmpty ? null : favorite.year,
                  isTvBox: !catPaw,
                  isCatPaw: catPaw,
                ),
              ),
            ),
          );
        case 'hiker':
          final sources = await ref.read(hikerServiceProvider).sources();
          final source = sources
              .where((s) => s.id == favorite.sourceId && s.enabled)
              .firstOrNull;
          if (source == null) {
            throw const FavoriteUnavailable('这个收藏的源已被删除或停用');
          }
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => HikerVideoPage(
                source: source,
                video: VideoDetail(
                  id: favorite.itemId,
                  title: favorite.title,
                  poster: favorite.cover,
                  playGroups: const [],
                  source: source.id,
                  sourceName: source.name,
                  year: favorite.year.isEmpty ? null : favorite.year,
                  isHiker: true,
                ),
              ),
            ),
          );
        case 'web':
          final service = ref.read(webSourceServiceProvider);
          final sources = await service.sources();
          final source = sources
              .where((s) => s.id == favorite.sourceId && s.enabled)
              .firstOrNull;
          if (source == null) {
            throw const FavoriteUnavailable('这个收藏的源已被删除或停用');
          }
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => WebSourceViewPage(source, service),
            ),
          );
        case 'iduanju':
          final plugins = await ref.read(iduanjuServiceProvider).plugins();
          final plugin = plugins
              .where((p) => p.id == favorite.sourceId && p.enabled)
              .firstOrNull;
          if (plugin == null) {
            throw const FavoriteUnavailable('这个收藏的源已被删除或停用');
          }
          if (!mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => IduanJuPluginPage(
                plugin: plugin,
                detailId: favorite.itemId,
                detailTitle: favorite.title,
              ),
            ),
          );
        default: // vod + legacy title favorites
          openVideoDetailPage(
            context,
            ref,
            subject: DoubanSubject(
              id: favorite.payload['doubanId'] ?? '',
              title: favorite.searchTitle,
              rate: '0.0',
              cover: favorite.cover,
              year: favorite.year.isEmpty ? null : favorite.year,
              description: favorite.payload['description'],
            ),
          );
      }
    } on FavoriteUnavailable catch (error) {
      if (mounted) _favoriteUnavailable(favorite, error.message);
    } catch (_) {
      if (mounted) {
        _favoriteUnavailable(favorite, '这个收藏暂时打不开，源可能已失效');
      }
    }
  }

  Future<MediaServer> _mediaServer(
    MediaServerStore store,
    Favorite favorite,
  ) async {
    final servers = await store.servers();
    final server = servers
        .where((s) => s.id == favorite.sourceId && s.enabled)
        .firstOrNull;
    if (server == null) {
      throw const FavoriteUnavailable('这个收藏的服务器已被删除或停用');
    }
    return server;
  }

  void _favoriteUnavailable(Favorite favorite, String message) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(favorite.title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
          ZenButton(
            backgroundColor: Colors.redAccent,
            onPressed: () {
              ref.read(favoritesProvider.notifier).remove(favorite);
              Navigator.pop(dialogContext);
            },
            child: const Text('移除收藏'),
          ),
        ],
      ),
    );
  }

  void _favoriteMenu(Favorite favorite) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          favorite.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: Text(
          favorite.sourceName.isEmpty ? '我的收藏' : favorite.sourceName,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          ZenButton(
            backgroundColor: Colors.redAccent,
            onPressed: () {
              ref.read(favoritesProvider.notifier).remove(favorite);
              Navigator.pop(dialogContext);
            },
            child: const Text('取消收藏'),
          ),
          ZenButton(
            // TV remote needs a starting focus; the safe action.
            autofocus: isTvMode(
              context,
              ref.read(androidTvProvider).value ?? false,
            ),
            onPressed: () {
              Navigator.pop(dialogContext);
              _openFavorite(favorite);
            },
            child: const Text('打开'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favorites = ref.watch(favoritesProvider).value ?? const [];
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final width = MediaQuery.sizeOf(context).width;
    final posterWidth = MovieCard.posterWidth(context, isTv: isTv);
    final columns = (width / (posterWidth + MovieCard.posterSpacing))
        .floor()
        .clamp(2, 10);
    return ZenScaffold(
      body: CustomScrollView(
        slivers: [
          ZenSliverAppBar(
            title: '我的收藏',
            subtitle: favorites.isEmpty
                ? '喜欢的剧收在这里'
                : '共 ${favorites.length} 个 · 长按可取消收藏',
          ),
          if (favorites.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        LucideIcons.heart,
                        size: 48,
                        color: Colors.redAccent,
                      ),
                      SizedBox(height: 16),
                      Text(
                        '还没有收藏',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        '在采集源、WebDAV 文件夹、TVBox/猫爪/海阔/网页源、Emby 里\n点心形收藏喜欢的剧，就会收在这里，点开即可播放。',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  crossAxisSpacing: MovieCard.posterSpacing,
                  mainAxisSpacing: 16,
                  // Poster (1.5x width) + caption, exact so the
                  // title/subtitle never overflow the cell.
                  mainAxisExtent:
                      ((width - 48 - (columns - 1) * MovieCard.posterSpacing) /
                              columns) /
                          MovieCard.posterAspectRatio +
                      MovieCard.captionHeightFor(isTv: isTv) +
                      8,
                ),
                itemCount: favorites.length,
                itemBuilder: (context, index) {
                  final favorite = favorites[index];
                  return _FavoriteCard(
                    key: ValueKey('favorite-card-${favorite.identity}'),
                    favorite: favorite,
                    isTv: isTv,
                    onTap: () => _openFavorite(favorite),
                    onMenu: () => _favoriteMenu(favorite),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// One favorite poster card. Tap plays/opens, long-press
/// (touch), right-click (mouse) or the corner menu opens
/// 取消收藏. On TV the menu button skips directional traversal
/// (reached with up from its own card, down returns) so
/// left/right walks cards only — same pattern as the home
/// continue-watching delete button.
class _FavoriteCard extends StatefulWidget {
  const _FavoriteCard({
    super.key,
    required this.favorite,
    required this.isTv,
    required this.onTap,
    required this.onMenu,
  });

  final Favorite favorite;
  final bool isTv;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  State<_FavoriteCard> createState() => _FavoriteCardState();
}

class _FavoriteCardState extends State<_FavoriteCard> {
  final _cardFocus = FocusNode();
  final _menuFocus = FocusNode();

  @override
  void dispose() {
    _cardFocus.dispose();
    _menuFocus.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!widget.isTv) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
        _cardFocus.hasPrimaryFocus) {
      _menuFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
        _menuFocus.hasPrimaryFocus) {
      _cardFocus.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String get _subtitle {
    final favorite = widget.favorite;
    final parts = [
      if (favorite.sourceName.isNotEmpty) favorite.sourceName,
      if (favorite.totalEpisodes > 0) '共 ${favorite.totalEpisodes} 集',
      if (favorite.year.isNotEmpty) favorite.year,
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final favorite = widget.favorite;
    _menuFocus.skipTraversal = widget.isTv;
    // Align loosens grid-cell height so the TV focus ring hugs the
    // card (same fix as MovieCard).
    return Align(
      alignment: Alignment.topLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: Focus(
      canRequestFocus: false,
      onKeyEvent: _handleKey,
      child: RemoteAction(
        focusNode: _cardFocus,
        onActivate: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: widget.onTap,
            onLongPress: widget.onMenu,
            onSecondaryTap: widget.onMenu,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CoverImage(
                        imageUrl: favorite.cover,
                        aspectRatio: MovieCard.posterAspectRatio,
                        errorWidget: ColoredBox(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? const Color(0xFF22303C)
                              : const Color(0xFFE8EDF2),
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.favorite,
                                  color: Colors.redAccent,
                                  size: 30,
                                ),
                                const SizedBox(height: 6),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: Text(
                                    favorite.title,
                                    maxLines: 2,
                                    textAlign: TextAlign.center,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.35),
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          focusNode: _menuFocus,
                          tooltip: '收藏菜单',
                          iconSize: 18,
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.more_vert,
                            color: Colors.white,
                          ),
                          onPressed: widget.onMenu,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  favorite.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: widget.isTv ? 15 : 13,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                if (_subtitle.isNotEmpty)
                  Text(
                    _subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.secondary,
                      fontSize: widget.isTv ? 12.5 : 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ));
  }
}
