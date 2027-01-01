import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:go_router/go_router.dart';
import '../providers/android_tv_provider.dart';
import '../services/catpaw_service.dart';
import '../services/hiker_service.dart';
import '../services/tvbox_service.dart';
import '../services/web_source_discovery.dart';
import '../services/media_server_service.dart';
import 'remote_action.dart';
import 'dtv_brandmark.dart';
import 'fm_audio_player.dart';
import 'bili_audio_player.dart';
import '../pages/live.dart';

class MainLayout extends ConsumerStatefulWidget {
  final Widget child;
  final String currentPath;

  const MainLayout({super.key, required this.child, required this.currentPath});

  @override
  ConsumerState<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends ConsumerState<MainLayout> {
  final _sidebar = FocusScopeNode(debugLabel: 'TV navigation');
  final _content = FocusScopeNode(debugLabel: 'TV content');
  final _navItems = <String, FocusNode>{};

  /// Sidebar paths in declared (screen) order, refreshed each
  /// build; directional sidebar movement walks this list.
  List<String> _navOrder = const [];
  bool _sidebarFocusInitialized = false;
  DateTime? _lastBackAtHome;

  bool get _isTv =>
      isTvMode(context, ref.read(androidTvProvider).value ?? false);

  FocusNode _navItem(String path) => _navItems.putIfAbsent(
    path,
    () => FocusNode(debugLabel: 'TV navigation $path'),
  );

  @override
  void dispose() {
    for (final item in _navItems.values) {
      item.dispose();
    }
    _sidebar.dispose();
    _content.dispose();
    super.dispose();
  }

  KeyEventResult _focusSidebar(FocusNode node, KeyEvent event) {
    if ((event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    // Text editing shortcuts run above this scope. Let them handle cursor
    // movement before using the same key to leave the content area.
    final editor = focused?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editor != null && !editor.widget.readOnly) {
      return KeyEventResult.ignored;
    }
    if (focused != null &&
        focused.context?.findRenderObject()?.attached == true) {
      final bounds = focused.rect;
      // A nested route may report directional traversal as handled at its
      // edge. Check for an actual item to the left before staying in content.
      final scope = focused.nearestScope ?? _content;
      final hasItemOnLeft = scope.traversalDescendants.any((item) {
        if (item == focused ||
            item is FocusScopeNode ||
            item.context?.findRenderObject()?.attached != true) {
          return false;
        }
        final target = item.rect;
        return target.center.dx < bounds.center.dx - 1 &&
            target.top < bounds.bottom &&
            target.bottom > bounds.top;
      });
      if (hasItemOnLeft && focused.focusInDirection(TraversalDirection.left)) {
        return KeyEventResult.handled;
      }
    }
    return _enterSidebar() ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  KeyEventResult _navigateSidebar(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      return _enterScope(_content)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key != LogicalKeyboardKey.arrowDown &&
        key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    // Walk the declared sidebar order, not rect positions:
    // after returning from Emby playback the sidebar is scrolled
    // to its tail and rect-based sorting/filtering left focus
    // stuck at WebDAV with up doing nothing (Jason 1.1.82).
    // Declared order is screen order by construction, and a
    // node whose item is currently built can always be focused
    // even when scrolled offscreen.
    final items = [
      for (final path in _navOrder)
        if (_navItems[path] case final item?
            when item.context != null && item.canRequestFocus)
          item,
    ];
    final index = items.indexWhere((item) => item.hasPrimaryFocus);
    final target = index + (key == LogicalKeyboardKey.arrowDown ? 1 : -1);
    if (index < 0) {
      _enterSidebar();
    } else if (target >= 0 && target < items.length) {
      FocusTraversalPolicy.defaultTraversalRequestFocusCallback(items[target]);
    }
    return KeyEventResult.handled;
  }

  /// TV live is immersive (Jason 1.1.69): tapping 直播 pushes the
  /// live picture on the root navigator, no sidebar categories;
  /// back returns here and focus lands back on the 直播 item.
  Future<void> _openTvLive() async {
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(builder: (_) => const LivePage()));
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final node = _navItems['/live'];
      if (mounted && node?.context != null && node!.canRequestFocus) {
        node.requestFocus();
      }
    });
  }

  bool _enterSidebar() {
    final target =
        _sidebar.focusedChild ??
        _navItems[widget.currentPath] ??
        _navItems['/'];
    if (target == null || target.context == null || !target.canRequestFocus) {
      return false;
    }
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(target);
    return true;
  }

  bool _enterScope(FocusScopeNode scope) {
    if (scope.context == null || !scope.canRequestFocus) return false;
    var previous = scope.focusedChild;
    while (previous is FocusScopeNode) {
      scope = previous;
      previous = scope.focusedChild;
    }
    if (previous != null && previous.canRequestFocus) {
      previous.requestFocus();
      return true;
    }
    // Enter the content at the element visually nearest to the focused
    // sidebar item, not the first in reading order: on the home page
    // reading order starts with the far-right header action, while the
    // first history card is what sits next to the sidebar.
    final focused = FocusManager.instance.primaryFocus;
    // Geometric landing is TV-only; other platforms enter at the first
    // focusable in reading order, as before.
    final target =
        (_isTv &&
                focused != null &&
                focused.context?.findRenderObject()?.attached == true
            ? GeometricDirectionalTraversalPolicy.geometricTarget(
                scope.traversalDescendants,
                focused.rect,
                TraversalDirection.right,
                // Entering a page should land near its top (first
                // setting/filter), while still preferring the first
                // card over a far-right header action on home.
                topBias: 2.5,
              )
            : null) ??
        scope.traversalDescendants
            .where((item) => item is! FocusScopeNode)
            .firstOrNull;
    if (target == null) return false;
    FocusTraversalPolicy.defaultTraversalRequestFocusCallback(target);
    return true;
  }

  void _restoreSidebarFocus(bool focused) {
    if (!focused) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_content.hasFocus) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary is! FocusScopeNode) return;
      final routeContext = primary.context;
      if (routeContext != null &&
          Navigator.maybeOf(routeContext)?.canPop() == true) {
        return;
      }
      _enterSidebar();
    });
  }

  /// Layered back behavior for the shell: from any tab other than home,
  /// back returns home (and lands focus on the sidebar home item); on
  /// home, back needs a second press within 2s to exit, so a stray
  /// remote press never drops the user out of the app. Pushed routes
  /// above the shell pop normally before this is consulted.
  void _handleShellBack() {
    if (widget.currentPath != '/') {
      _lastBackAtHome = null;
      context.go('/');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _enterSidebar();
      });
      return;
    }
    final now = DateTime.now();
    if (_lastBackAtHome != null &&
        now.difference(_lastBackAtHome!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackAtHome = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('再按一次返回退出 DTV'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    final currentPath = widget.currentPath;
    final viewport = MediaQuery.sizeOf(context);
    final tabletLandscape =
        viewport.shortestSide >= 600 && viewport.width > viewport.height;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isPC =
            isTv ||
            constraints.maxWidth > 800 &&
                (theme.platform != TargetPlatform.iOS || tabletLandscape);
        // Some TV boxes report a normal Android device. A visible sidebar must
        // support directional input regardless of the native TV classification.
        _sidebar.directionalTraversalEdgeBehavior = isPC
            ? TraversalEdgeBehavior.stop
            : TraversalEdgeBehavior.parentScope;
        _content.directionalTraversalEdgeBehavior =
            _sidebar.directionalTraversalEdgeBehavior;
        if (!isPC) _sidebarFocusInitialized = false;
        if (isPC && !_sidebarFocusInitialized) {
          _sidebarFocusInitialized = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            final focus = FocusManager.instance.primaryFocus;
            if (focus is FocusScopeNode ||
                (!_sidebar.hasFocus && !_content.hasFocus)) {
              _enterSidebar();
            }
          });
        }

        final coreNavItems = [
          {'path': '/', 'label': '首页', 'icon': LucideIcons.home},
          {'path': '/movies', 'label': '电影', 'icon': LucideIcons.film},
          {'path': '/series', 'label': '剧集', 'icon': LucideIcons.clapperboard},
          {'path': '/anime', 'label': '动漫', 'icon': LucideIcons.ghost},
          {'path': '/variety', 'label': '综艺', 'icon': LucideIcons.sparkles},
          {'path': '/live', 'label': '直播', 'icon': LucideIcons.tv},
          // Phone bottom nav mirrors the sidebar order: 收藏
          // directly under 直播 (Jason 1.1.63).
          {'path': '/favorites', 'label': '收藏', 'icon': LucideIcons.heart},
        ];

        // TV: once the user has added (enabled) enhanced sources, the
        // category appears under 直播; tapping it opens that
        // category's source list to pick which source to enter.
        // No sources, no entry. Windows/iOS keep their sidebar.
        final enhancedNavItems = <Map<String, Object>>[];
        if (isTv) {
          bool hasEnabled<T>(
            AsyncValue<List<T>> value,
            bool Function(T) enabled,
          ) => value.value?.any(enabled) ?? false;
          if (hasEnabled(ref.watch(tvBoxSourcesProvider), (s) => s.enabled)) {
            enhancedNavItems.add({
              'path': '/sources/tvbox',
              'label': 'TVBox源',
              'icon': LucideIcons.fileCode,
            });
          }
          if (hasEnabled(ref.watch(catPawSourcesProvider), (s) => s.enabled)) {
            enhancedNavItems.add({
              'path': '/sources/catpaw',
              'label': '猫爪JS源',
              'icon': LucideIcons.fileCode2,
            });
          }
          if (hasEnabled(ref.watch(webSourcesProvider), (s) => s.enabled)) {
            enhancedNavItems.add({
              'path': '/sources/web',
              'label': '网页源',
              'icon': LucideIcons.globe,
            });
          }
          if (hasEnabled(ref.watch(hikerSourcesProvider), (s) => s.enabled)) {
            enhancedNavItems.add({
              'path': '/sources/hiker',
              'label': '海阔小程序',
              'icon': LucideIcons.layers,
            });
          }
          if (hasEnabled(ref.watch(webDavServersProvider), (s) => s.enabled)) {
            enhancedNavItems.add({
              'path': '/sources/webdav',
              'label': 'WebDAV',
              'icon': LucideIcons.folderOpen,
            });
          }
          if (hasEnabled(ref.watch(embyServersProvider), (s) => s.enabled)) {
            enhancedNavItems.add({
              'path': '/sources/emby',
              'label': 'Emby',
              'icon': LucideIcons.clapperboard,
            });
          }
        }
        final pcNavItems = [
          {'path': '/', 'label': '首页', 'icon': LucideIcons.home},
          {'path': '/search', 'label': '搜索', 'icon': LucideIcons.search},
          {'path': '/movies', 'label': '电影', 'icon': LucideIcons.film},
          {'path': '/series', 'label': '剧集', 'icon': LucideIcons.clapperboard},
          {'path': '/anime', 'label': '动漫', 'icon': LucideIcons.ghost},
          {'path': '/variety', 'label': '综艺', 'icon': LucideIcons.sparkles},
          {'path': '/live', 'label': '直播', 'icon': LucideIcons.tv},
          // 收藏 directly under 直播, before the TV enhanced
          // source entries (Jason 1.1.63).
          {'path': '/favorites', 'label': '收藏', 'icon': LucideIcons.heart},
          // Bili音乐 directly under 收藏 in the sidebar on
          // Windows/tablet/iPad (Jason 1.1.73); TV has no entry,
          // phones use the bili logo beside FM on home.
          if (!isTv &&
              (theme.platform == TargetPlatform.windows ||
                  viewport.shortestSide >= 600))
            {'path': '/bili', 'label': 'Bili音乐', 'icon': LucideIcons.music},
          // FM 电台 under 收藏 on tablet/iPad only (Jason 1.1.67):
          // mobile platforms, never TV or Windows.
          if (!isTv &&
              (theme.platform == TargetPlatform.iOS ||
                  theme.platform == TargetPlatform.android))
            {'path': '/fm', 'label': 'FM电台', 'icon': LucideIcons.radio},
          ...enhancedNavItems,
        ];
        if (isPC) {
          for (final item in pcNavItems) {
            _navItem(item['path'] as String);
          }
          _navItem('/settings');
          _navOrder = [
            for (final item in pcNavItems) item['path'] as String,
            '/settings',
          ];
        }

        return TvFocusTraversalGroup(
          child: PopScope(
            // Layered back (tab -> home -> double-press exit) is TV remote
            // behaviour. Windows/iOS/phone keep the platform default pop.
            canPop: !isTv,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop && isTv) _handleShellBack();
            },
            child: Scaffold(
              backgroundColor: theme.scaffoldBackgroundColor,
              body: Row(
                children: [
                  if (isPC)
                    FocusScope(
                      key: const ValueKey('pc_sidebar'),
                      node: _sidebar,
                      onKeyEvent: _navigateSidebar,
                      child: Container(
                        width: isTv && constraints.maxWidth < 800 ? 165 : 220,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          border: Border(
                            right: BorderSide(
                              color: theme.dividerColor,
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: SafeArea(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!isTv || constraints.maxHeight >= 530)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    24,
                                    24,
                                    20,
                                    22,
                                  ),
                                  child: DtvBrandmark(
                                    height: isTv && constraints.maxWidth < 800
                                        ? 30
                                        : 36,
                                  ),
                                ),

                              Expanded(
                                child: ScrollConfiguration(
                                  behavior: ScrollConfiguration.of(
                                    context,
                                  ).copyWith(scrollbars: false), // 隐藏滚动条
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    physics:
                                        const BouncingScrollPhysics(), // 恢复滚动并增加弹性
                                    child: Column(
                                      children: pcNavItems.map((item) {
                                        final isActive =
                                            currentPath == item['path'];
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            bottom: 4,
                                          ),
                                          child: _SidebarItem(
                                            key: ValueKey(
                                              'sidebar-${item['path']}',
                                            ),
                                            icon: item['icon'] as IconData,
                                            label: item['label'] as String,
                                            isActive: isActive,
                                            focusNode: _navItem(
                                              item['path'] as String,
                                            ),
                                            autofocus: isActive,
                                            onTap: () =>
                                                isTv && item['path'] == '/live'
                                                ? _openTvLive()
                                                : context.go(
                                                    item['path'] as String,
                                                  ),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                ),
                              ),

                              // 底部设置区域
                              Padding(
                                padding: const EdgeInsets.all(16.0),
                                child: _SidebarItem(
                                  key: const ValueKey('sidebar-/settings'),
                                  icon: LucideIcons.settings,
                                  label: '系统设置',
                                  isActive: currentPath == '/settings',
                                  focusNode: _navItem('/settings'),
                                  autofocus: currentPath == '/settings',
                                  onTap: () => context.go('/settings'),
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                          ),
                        ),
                      ),
                    ),

                  Expanded(
                    key: const ValueKey('main_content_area'),
                    child: FocusScope(
                      node: _content,
                      onKeyEvent: isPC ? _focusSidebar : null,
                      onFocusChange: isPC ? _restoreSidebarFocus : null,
                      child: widget.child,
                    ),
                  ),
                ],
              ),

              bottomNavigationBar:
                  (!isTv &&
                      (theme.platform == TargetPlatform.iOS ||
                          theme.platform == TargetPlatform.android ||
                          theme.platform == TargetPlatform.windows))
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const BiliAudioPlayerBar(),
                        const FmAudioPlayerBar(),
                        if (!isPC &&
                            (theme.platform == TargetPlatform.iOS ||
                                theme.platform == TargetPlatform.android))
                          Container(
                            key: const ValueKey('mobile_bottom_nav'),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface,
                              border: Border(
                                top: BorderSide(
                                  color: theme.dividerColor,
                                  width: 0.5,
                                ),
                              ),
                            ),
                            child: SafeArea(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 12,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: coreNavItems.map((item) {
                                    final isActive =
                                        currentPath == item['path'];
                                    void activate() =>
                                        context.go(item['path'] as String);
                                    return RemoteAction(
                                      onActivate: activate,
                                      autofocus:
                                          isActive &&
                                          theme.platform ==
                                              TargetPlatform.android,
                                      child: GestureDetector(
                                        onTap: activate,
                                        behavior: HitTestBehavior.opaque,
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              item['icon'] as IconData,
                                              size: 22,
                                              color: isActive
                                                  ? theme.colorScheme.primary
                                                  : theme.colorScheme.secondary
                                                        .withValues(alpha: 0.5),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              item['label'] as String,
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: isActive
                                                    ? FontWeight.bold
                                                    : FontWeight.normal,
                                                color: isActive
                                                    ? theme.colorScheme.primary
                                                    : theme
                                                          .colorScheme
                                                          .secondary
                                                          .withValues(
                                                            alpha: 0.5,
                                                          ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : null,
            ),
          ),
        );
      },
    );
  }
}

class _SidebarItem extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final bool autofocus;

  const _SidebarItem({
    super.key,
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
    this.autofocus = false,
    this.focusNode,
  });

  @override
  State<_SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<_SidebarItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return RemoteAction(
      onActivate: widget.onTap,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: widget.isActive
                  ? theme.colorScheme.primary
                  : (_isHovered
                        ? theme.colorScheme.onSurface.withValues(alpha: 0.05)
                        : Colors.transparent),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  widget.icon,
                  size: 18,
                  color: widget.isActive
                      ? (isDark ? Colors.black : Colors.white)
                      : theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: widget.isActive
                          ? FontWeight.w900
                          : FontWeight.w500,
                      color: widget.isActive
                          ? (isDark ? Colors.black : Colors.white)
                          : theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
