import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:window_manager/window_manager.dart';

final _windowFullscreen = _WindowFullscreen();

class _WindowFullscreen extends ChangeNotifier {
  Object? videoRoute;
  Future<void> _pending = Future.value();

  void enterVideo(Object route) {
    videoRoute = route;
    _updateWindow();
  }

  void leaveVideo(Object route) {
    if (videoRoute != route) return;
    videoRoute = null;
    _updateWindow();
  }

  void _updateWindow() {
    notifyListeners();
    _pending = _pending.then((_) async {
      try {
        final current = await windowManager.isFullScreen();
        final requested = videoRoute != null;
        if (current != requested) await windowManager.setFullScreen(requested);
      } on PlatformException catch (error) {
        debugPrint('Windows fullscreen: ${error.message}');
      }
    });
  }
}

class WindowsFullscreenFrame extends StatefulWidget {
  const WindowsFullscreenFrame({super.key, required this.child});

  final Widget child;

  @override
  State<WindowsFullscreenFrame> createState() => _WindowsFullscreenFrameState();
}

class _WindowsFullscreenFrameState extends State<WindowsFullscreenFrame>
    with WindowListener {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshMaximized());
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _refreshMaximized() async {
    try {
      await windowManager.ensureInitialized();
      final maximized = await windowManager.isMaximized();
      if (mounted) _setMaximized(maximized);
    } on PlatformException catch (error) {
      debugPrint('Windows window state: ${error.message}');
    }
  }

  void _setMaximized(bool maximized) {
    if (_isMaximized != maximized) setState(() => _isMaximized = maximized);
  }

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  @override
  void onWindowRestore() => unawaited(_refreshMaximized());

  @override
  void onWindowLeaveFullScreen() => unawaited(_refreshMaximized());

  Future<void> _toggleMaximized() async {
    try {
      await windowManager.ensureInitialized();
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } on PlatformException catch (error) {
      debugPrint('Windows maximize: ${error.message}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _windowFullscreen,
      child: widget.child,
      builder: (context, child) {
        return Column(
          children: [
            if (_windowFullscreen.videoRoute == null)
              Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      const Expanded(
                        child: DragToMoveArea(child: SizedBox.expand()),
                      ),
                      _CaptionButton(
                        label: '最小化',
                        icon: LucideIcons.minus,
                        onPressed: windowManager.minimize,
                      ),
                      _CaptionButton(
                        label: _isMaximized ? '还原窗口' : '最大化',
                        icon: _isMaximized
                            ? LucideIcons.copy
                            : LucideIcons.square,
                        onPressed: _toggleMaximized,
                      ),
                      _CaptionButton(
                        label: '关闭',
                        icon: LucideIcons.x,
                        onPressed: windowManager.close,
                        isClose: true,
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(key: const ValueKey('window-content'), child: child!),
          ],
        );
      },
    );
  }
}

class _CaptionButton extends StatelessWidget {
  const _CaptionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.isClose = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: 46,
      height: double.infinity,
      child: Semantics(
        label: label,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 14),
          style: ButtonStyle(
            padding: const WidgetStatePropertyAll(EdgeInsets.zero),
            shape: const WidgetStatePropertyAll(RoundedRectangleBorder()),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => isClose && states.contains(WidgetState.hovered)
                  ? Colors.white
                  : color,
            ),
            overlayColor: WidgetStateProperty.resolveWith(
              (states) =>
                  states.contains(WidgetState.hovered) ||
                      states.contains(WidgetState.pressed)
                  ? isClose
                        ? const Color(0xFFC42B1C)
                        : color.withValues(alpha: 0.1)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class WindowsFullscreenVideo extends StatefulWidget {
  const WindowsFullscreenVideo({
    super.key,
    required this.child,
    required this.onExit,
  });

  final Widget child;
  final VoidCallback onExit;

  @override
  State<WindowsFullscreenVideo> createState() => _WindowsFullscreenVideoState();
}

class _WindowsFullscreenVideoState extends State<WindowsFullscreenVideo>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleEscape);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _windowFullscreen.enterVideo(this);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_handleEscape);
    scheduleMicrotask(() => _windowFullscreen.leaveVideo(this));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden &&
        ModalRoute.of(context)?.isCurrent == true) {
      widget.onExit();
    }
  }

  bool _handleEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    widget.onExit();
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
