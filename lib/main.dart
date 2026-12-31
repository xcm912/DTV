import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:flutter_single_instance/flutter_single_instance.dart';
import 'package:path_provider/path_provider.dart';
import 'core/theme.dart';
import 'core/tray_icon.dart';
import 'pages/favorites.dart';
import 'pages/fm_radio.dart';
import 'pages/bili_music.dart';
import 'pages/home.dart';
import 'pages/explore.dart';
import 'pages/live.dart';
import 'pages/play.dart';
import 'pages/settings.dart';
import 'pages/search.dart';
import 'pages/tvbox.dart';
import 'pages/catpaw.dart';
import 'pages/web_sources.dart';
import 'pages/hiker.dart';
import 'pages/media_servers.dart';
import 'providers/settings_provider.dart';
import 'providers/android_tv_provider.dart';
import 'services/ad_block_service.dart';
import 'services/crash_log.dart';
import 'services/config_service.dart';
import 'services/android_video_backend.dart';
import 'services/ios_video_backend.dart';
import 'services/player_kernel.dart';
import 'services/subscription_service.dart';
import 'services/windows_video_backend.dart';
import 'widgets/main_layout.dart';
import 'widgets/windows_fullscreen.dart';
import 'widgets/edit_dialog.dart';
import 'widgets/zen_ui.dart';
import 'widgets/remote_action.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  CrashLog.install();
  await PlayerKernelStore.load();
  if (Platform.isIOS) IosVideoBackend.initialize();
  if (Platform.isAndroid) AndroidVideoBackend.initialize();

  if (Platform.isWindows) {
    WindowsVideoBackend.initialize();
    final container = ProviderContainer();
    // The native runner shows the Windows window when Flutter produces its
    // first frame. Keep this path free of awaits so the first frame is the
    // real, opaque DTV UI instead of an unpainted window over the desktop.
    runApp(
      UncontrolledProviderScope(
        container: container,
        child: const EchoTVApp(),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initializeWindowsAfterFrame(container));
    });
    return;
  }

  if (Platform.isMacOS || Platform.isLinux) {
    // windowManager.ensureInitialized() MUST be called before isFirstInstance()
    // so that the secondary instance's window is hidden immediately on startup,
    // preventing the ghost transparent window in the top-left corner of macOS.
    await windowManager.ensureInitialized();

    // Set onFocus before isFirstInstance() to avoid a race where the gRPC server
    // starts (inside isFirstInstance) but the callback is not yet registered.
    FlutterSingleInstance.onFocus = (_) async {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    };

    if (Platform.isMacOS) {
      // Ensure cache directory exists for FlutterSingleInstance PID file
      final cacheDir = await getApplicationCacheDirectory();
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
    }

    final instance = FlutterSingleInstance();
    if (!(await instance.isFirstInstance())) {
      await instance.focus();
      exit(0);
    }

    final windowOptions = WindowOptions(
      minimumSize: const Size(1000, 700),
      size: const Size(1280, 720),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
    );
    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }

  final container = ProviderContainer();
  // 初始化广告拦截服务器
  await container.read(adBlockServiceProvider).init();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const EchoTVApp(),
    ),
  );
}

Future<void> _initializeWindowsAfterFrame(ProviderContainer container) async {
  final adBlock = container.read(adBlockServiceProvider).init();
  try {
    await windowManager.ensureInitialized();
    final windowOptions = WindowOptions(
      minimumSize: const Size(1000, 700),
      // Initial size and centering are done by the native runner after
      // clamping to the monitor work area. Passing size/center here would
      // undo that clamp on smaller displays.
      // window_manager maps Colors.transparent to an undocumented Windows
      // transparent-composition mode. That mode can leave a transparent window
      // that still intercepts every mouse click over the desktop.
      backgroundColor: null,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
    );
    // This runs only after the first real Flutter frame. Even if one of the
    // plugin calls below is slow or fails, no blank input-blocking window is
    // exposed over the desktop.
    await windowManager.waitUntilReadyToShow(windowOptions);
    if (!await windowManager.isVisible()) {
      await windowManager.show();
    }
    await windowManager.focus();
  } catch (error) {
    debugPrint('Windows window initialization failed: $error');
    try {
      if (!await windowManager.isVisible()) {
        await windowManager.show();
      }
      await windowManager.focus();
    } catch (_) {}
  } finally {
    try {
      await adBlock;
    } catch (_) {}
  }
}

class EchoTVApp extends ConsumerStatefulWidget {
  const EchoTVApp({super.key});

  @override
  ConsumerState<EchoTVApp> createState() => _EchoTVAppState();
}


class _EchoTVAppState extends ConsumerState<EchoTVApp> with WindowListener, TrayListener {
  bool get _isDesktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  @override
  void initState() {
    super.initState();
    if (_isDesktop) {
      if (!Platform.isWindows) windowManager.setPreventClose(true);
      windowManager.addListener(this);
      trayManager.addListener(this);
      _initTray();
    }
  }

  Future<void> _initTray() async {
    // Windows LoadImage(IMAGE_ICON, LR_LOADFROMFILE) needs a real .ico
    // file path; a PNG asset key loads nothing and leaves a blank tray
    // slot. macOS/Linux tray backends accept the PNG asset as before.
    await trayManager.setIcon(
      Platform.isWindows
          ? windowsTrayIconPath(Platform.resolvedExecutable)
          : 'assets/icon/app_icon.png',
    );
    await trayManager.setToolTip('DTV');
    
    final menu = Menu(
      items: [
        MenuItem(key: 'show_window', label: '显示窗口'),
        MenuItem.separator(),
        MenuItem(key: 'exit_app', label: '退出应用'),
      ],
    );
    await trayManager.setContextMenu(menu);
  }


  @override
  void dispose() {
    if (_isDesktop) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }

  @override
  void onWindowClose() async {
    if (_isDesktop) {
      bool isPreventClose = await windowManager.isPreventClose();
      if (isPreventClose) {
        await windowManager.hide();
      }
    }
  }


  @override
  void onWindowRestore() async {
    if (Platform.isWindows) return;
    await windowManager.show();
    await windowManager.focus();
  }
  // Tray restore must go through restore() when minimized: show() alone is
  // ShowWindow(SW_SHOW), which can bring the window rectangle back over the
  // desktop without a restore/repaint, leaving an invisible click-blocker.
  Future<void> _showWindowFromTray() async {
    if (await windowManager.isMinimized()) {
      await windowManager.restore();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(_showWindowFromTray());
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    if (menuItem.key == 'show_window') {
      await _showWindowFromTray();
    } else if (menuItem.key == 'exit_app') {
      await windowManager.setPreventClose(false);
      await windowManager.close();
      exit(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModelProvider);
    // Blue focus/hover theme colors are TV-only (see ZenTheme).
    final view = View.of(context);
    final isTv = resolveTvMode(
      nativeDetected: ref.watch(androidTvProvider).value ?? false,
      platform: defaultTargetPlatform,
      viewport: view.physicalSize / view.devicePixelRatio,
    );

    
    return MaterialApp.router(
      title: 'DTV',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      theme: ZenTheme.lightTheme(tvFocus: isTv),
      darkTheme: ZenTheme.darkTheme(tvFocus: isTv),
      themeMode: themeMode,
      routerConfig: _router,
      builder: (context, child) {
        final content = TvFocusOverlay(child: TermsGate(child: child!));
        if (Platform.isAndroid) {
          return Shortcuts(
            shortcuts: const {SingleActivator(LogicalKeyboardKey.select): ActivateIntent()},
            child: content,
          );
        }
        return Platform.isWindows
            ? WindowsFullscreenFrame(child: content)
            : content;
      },
    );
  }
}

/// 协议拦截门禁组件
class TermsGate extends ConsumerStatefulWidget {
  final Widget child;
  const TermsGate({super.key, required this.child});

  @override
  ConsumerState<TermsGate> createState() => _TermsGateState();
}

class _TermsGateState extends ConsumerState<TermsGate> {
  final _termsFocus = FocusScopeNode(
    debugLabel: 'Terms dialog',
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.stop,
  );
  bool _hasAgreed = false;
  bool _isChecking = true;

  @override
  void initState() {
    super.initState();
    _checkTerms();
  }

  @override
  void dispose() {
    _termsFocus.dispose();
    super.dispose();
  }

  Future<void> _checkTerms() async {
    final agreed = await ref.read(configServiceProvider).getHasAgreedTerms();
    if (mounted) {
      setState(() {
        _hasAgreed = agreed;
        _isChecking = false;
      });
      if (agreed) {
        ref.read(subscriptionServiceProvider).checkAndRefreshAutoUpdateSubscriptions();
      }
    }
  }

  void _onAgree() async {
    await ref.read(configServiceProvider).setHasAgreedTerms(true);
    if (mounted) {
      setState(() => _hasAgreed = true);
      ref.read(subscriptionServiceProvider).checkAndRefreshAutoUpdateSubscriptions();
    }
  }

  Widget _buildTermsOverlay(BuildContext context) {
    return Container(
      color: Colors.black.withValues(alpha: 0.5),
      child: FocusScope(
        node: _termsFocus,
        autofocus: true,
        child: Center(
        child: EditDialog(
          title: const Text('用户条款'),
          width: 460,
          scrollContent: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '欢迎使用 DTV。在您开始之前，请务必阅读并理解以下条款：',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 16),
              _buildTermsItem('1. 工具性质', 'DTV 仅作为一个本地/远程资源管理工具，不内置、不提供、不分发任何影视或直播内容。'),
              _buildTermsItem('2. 数据来源', '应用内展示的所有资源均由用户自行配置，用户需对所配置资源的合法性承担全部法律责任。'),
              _buildTermsItem('3. 隐私声明', '我们不会收集您的个人隐私数据，您的配置信息仅存储在您的设备本地或您指定的云端。'),
              const SizedBox(height: 16),
              Text(
                '点击"同意"即代表您已阅读并同意上述条款。若您不同意，请选择"退出应用"。',
                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.secondary),
              ),
            ],
          ),
          actions: [
            ZenButton(
              onPressed: () => exit(0),
              backgroundColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.05),
              foregroundColor: Theme.of(context).colorScheme.secondary,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              height: 44,
              borderRadius: 16,
              child: const Text('退出应用', style: TextStyle(fontSize: 14)),
            ),
            const SizedBox(width: 8),
            ZenButton(
              onPressed: _onAgree,
              autofocus: true,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              height: 44,
              borderRadius: 16,
              child: const Text('同意并继续', style: TextStyle(fontSize: 14)),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildTermsItem(String title, String content) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 4),
          Text(content, style: const TextStyle(fontSize: 13, height: 1.4)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_hasAgreed) return widget.child;
    if (_isChecking) {
      return Container(color: Theme.of(context).scaffoldBackgroundColor);
    }
    // Mount the router only once the dialog releases focus, so its autofocus
    // requests run with the main layout connected to the focus tree.
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: _buildTermsOverlay(context),
    );
  }
}

final _router = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/play',
      pageBuilder: (context, state) {
        final params = state.uri.queryParameters;
        return _buildPageWithPlatformTransition(
          state,
          PlayPage(
            videoUrl: params['url'] ?? '',
            title: params['title'] ?? '正在播放',
          ),
        );
      },
    ),
    ShellRoute(
      builder: (context, state, child) {
        return MainLayout(
          currentPath: state.matchedLocation,
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const HomePage(),
          ),
        ),
        GoRoute(
          path: '/movies',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const ExplorePage(title: '电影', type: 'movie'),
          ),
        ),
        GoRoute(
          path: '/series',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const ExplorePage(title: '剧集', type: 'tv'),
          ),
        ),
        GoRoute(
          path: '/anime',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const ExplorePage(title: '动漫', type: 'anime'),
          ),
        ),
        GoRoute(
          path: '/variety',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const ExplorePage(title: '综艺', type: 'show'),
          ),
        ),
        GoRoute(
          path: '/live',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const LivePage(),
          ),
        ),
        // 我的收藏: sidebar entry under 直播 (bottom nav on
        // phones), Jason 1.1.63.
        // FM 电台: phone header 字标 / tablet sidebar under 收藏
        // (mobile only, Jason 1.1.67); no TV/Windows entry.
        GoRoute(
          path: '/fm',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const FmRadioPage(),
          ),
        ),
        // Bili音乐: sidebar under 收藏 on Windows/tablet/iPad,
        // bili logo beside FM on phones; no TV entry (Jason 1.1.73).
        GoRoute(
          path: '/bili',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const BiliMusicPage(),
          ),
        ),
        GoRoute(
          path: '/favorites',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const FavoritesPage(),
          ),
        ),
        // Enhanced-source entries: the TV sidebar shows each category
        // under 直播 once the user has added (enabled) sources of that
        // kind. Tapping an entry opens that category's source list
        // first (pick which source to enter), never a source directly.
        GoRoute(
          path: '/sources/tvbox',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const TvBoxSourcesPage(),
          ),
        ),
        GoRoute(
          path: '/sources/catpaw',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const CatPawSourcesPage(),
          ),
        ),
        GoRoute(
          path: '/sources/web',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const WebSourcesPage(),
          ),
        ),
        GoRoute(
          path: '/sources/hiker',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const HikerSourcesPage(),
          ),
        ),
        GoRoute(
          path: '/sources/webdav',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const WebDavSourcesPage(),
          ),
        ),
        GoRoute(
          path: '/sources/emby',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const EmbySourcesPage(),
          ),
        ),
        GoRoute(
          path: '/search',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const SearchPage(),
          ),
        ),
        GoRoute(
          path: '/settings',
          pageBuilder: (context, state) => _buildPageWithPlatformTransition(
            state,
            const SettingsPage(),
          ),
        ),
      ],
    ),
  ],
);

Page _buildPageWithPlatformTransition(GoRouterState state, Widget child) {
  return MaterialPage(
    key: state.pageKey,
    child: child,
  );
}
