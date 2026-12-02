import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:go_router/go_router.dart';
import '../providers/android_tv_provider.dart';
import 'remote_action.dart';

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
  bool _tvFocusInitialized = false;

  @override
  void dispose() {
    _sidebar.dispose();
    _content.dispose();
    super.dispose();
  }

  KeyEventResult _focusSidebar(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused?.focusInDirection(TraversalDirection.left) == true) {
      return KeyEventResult.handled;
    }
    return _enterScope(_sidebar) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  KeyEventResult _focusContent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    return _enterScope(_content) ? KeyEventResult.handled : KeyEventResult.ignored;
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
    final target = FocusTraversalGroup.of(scope.context!).findFirstFocus(scope, ignoreCurrentFocus: true);
    if (target == null || target == scope || target is FocusScopeNode) return false;
    target.requestFocus();
    return true;
  }

  void _restoreSidebarFocus(bool focused) {
    if (!focused) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_content.hasFocus) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary is! FocusScopeNode) return;
      final routeContext = primary.context;
      if (routeContext != null && Navigator.maybeOf(routeContext)?.canPop() == true) return;
      _enterScope(_sidebar);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = ref.watch(androidTvProvider).value ?? false;
    if (isTv && !_tvFocusInitialized) {
      _tvFocusInitialized = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final focus = FocusManager.instance.primaryFocus;
        if (focus is FocusScopeNode || (!_sidebar.hasFocus && !_content.hasFocus)) {
          _enterScope(_sidebar);
        }
      });
    }
    _sidebar.directionalTraversalEdgeBehavior = isTv ? TraversalEdgeBehavior.stop : TraversalEdgeBehavior.parentScope;
    _content.directionalTraversalEdgeBehavior = _sidebar.directionalTraversalEdgeBehavior;
    final currentPath = widget.currentPath;
    
    return LayoutBuilder(
      builder: (context, constraints) {
        final isPC = isTv || constraints.maxWidth > 800;

        final coreNavItems = [
          {'path': '/', 'label': '首页', 'icon': LucideIcons.home},
          {'path': '/movies', 'label': '电影', 'icon': LucideIcons.film},
          {'path': '/series', 'label': '剧集', 'icon': LucideIcons.clapperboard},
          {'path': '/anime', 'label': '动漫', 'icon': LucideIcons.ghost},
          {'path': '/variety', 'label': '综艺', 'icon': LucideIcons.sparkles},
          {'path': '/live', 'label': '直播', 'icon': LucideIcons.tv},
        ];

        final pcNavItems = [
          {'path': '/', 'label': '首页', 'icon': LucideIcons.home},
          {'path': '/search', 'label': '搜索', 'icon': LucideIcons.search},
          {'path': '/movies', 'label': '电影', 'icon': LucideIcons.film},
          {'path': '/series', 'label': '剧集', 'icon': LucideIcons.clapperboard},
          {'path': '/anime', 'label': '动漫', 'icon': LucideIcons.ghost},
          {'path': '/variety', 'label': '综艺', 'icon': LucideIcons.sparkles},
          {'path': '/live', 'label': '直播', 'icon': LucideIcons.tv},
        ];

        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          body: Row(
            children: [
              if (isPC)
                FocusScope(
                  key: const ValueKey('pc_sidebar'),
                  node: _sidebar,
                  onKeyEvent: isTv ? _focusContent : null,
                  child: Container(
                  width: isTv && constraints.maxWidth < 800 ? 165 : 220,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    border: Border(right: BorderSide(color: theme.dividerColor, width: 0.5)),
                  ),
                  child: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!isTv || constraints.maxHeight >= 530)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(28, 40, 24, 32),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'DTV',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2.0,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: 12,
                                height: 2,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary.withValues(alpha: 0.3),
                                  borderRadius: BorderRadius.circular(1),
                                ),
                              ),
                            ],
                          ),
                        ),
                        
                        Expanded(
                          child: ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), // 隐藏滚动条
                            child: ListView.builder(
                              itemCount: pcNavItems.length,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              physics: const BouncingScrollPhysics(), // 恢复滚动并增加弹性
                              itemBuilder: (context, index) {
                                final item = pcNavItems[index];
                                final isActive = currentPath == item['path'];
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: _SidebarItem(
                                    icon: item['icon'] as IconData,
                                    label: item['label'] as String,
                                    isActive: isActive,
                                    autofocus: isActive && (isTv || theme.platform == TargetPlatform.android),
                                    onTap: () => context.go(item['path'] as String),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                        
                        // 底部设置区域
                        Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: _SidebarItem(
                            icon: LucideIcons.settings,
                            label: '系统设置',
                            isActive: currentPath == '/settings',
                            autofocus: isTv && currentPath == '/settings',
                            onTap: () => context.go('/settings'),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                )),
              
              Expanded(
                key: const ValueKey('main_content_area'), 
                child: FocusScope(
                  node: _content,
                  onKeyEvent: isTv ? _focusSidebar : null,
                  onFocusChange: isTv ? _restoreSidebarFocus : null,
                  child: widget.child,
                ),
              ),
            ],
          ),
          
          bottomNavigationBar: isPC ? null : Container(
            key: const ValueKey('mobile_bottom_nav'),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              border: Border(top: BorderSide(color: theme.dividerColor, width: 0.5)),
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: coreNavItems.map((item) {
                    final isActive = currentPath == item['path'];
                    void activate() => context.go(item['path'] as String);
                    return RemoteAction(
                      onActivate: activate,
                      autofocus: isActive && theme.platform == TargetPlatform.android,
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
                                : theme.colorScheme.secondary.withValues(alpha: 0.5),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item['label'] as String,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                              color: isActive 
                                  ? theme.colorScheme.primary 
                                  : theme.colorScheme.secondary.withValues(alpha: 0.5),
                            ),
                          ),
                        ],
                      ),
                    ));
                  }).toList(),
                ),
              ),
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
  final bool autofocus;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.onTap,
    this.autofocus = false,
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
                : (_isHovered ? theme.colorScheme.onSurface.withValues(alpha: 0.05) : Colors.transparent),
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
                    fontWeight: widget.isActive ? FontWeight.w900 : FontWeight.w500,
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
