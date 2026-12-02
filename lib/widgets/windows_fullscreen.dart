import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:window_manager/window_manager.dart';

final _windowFullscreen = _WindowFullscreen();

class _WindowFullscreen extends ChangeNotifier {
  bool appFullscreen = false;
  Object? videoRoute;
  Future<void> _pending = Future.value();

  void toggleApp() {
    appFullscreen = !appFullscreen;
    _updateWindow();
  }

  void minimize() {
    if (appFullscreen) {
      appFullscreen = false;
      _updateWindow();
    }
    _pending = _pending.then((_) async {
      try {
        await windowManager.minimize();
      } on PlatformException catch (error) {
        debugPrint('Windows minimize: ${error.message}');
      }
    });
  }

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
        final requested = appFullscreen || videoRoute != null;
        if (current != requested) await windowManager.setFullScreen(requested);
      } on PlatformException catch (error) {
        debugPrint('Windows fullscreen: ${error.message}');
      }
    });
  }
}

class WindowsFullscreenFrame extends StatelessWidget {
  const WindowsFullscreenFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _windowFullscreen,
      child: child,
      builder: (context, child) {
        final fullscreen = _windowFullscreen.appFullscreen;
        return Column(
          children: [
            if (_windowFullscreen.videoRoute == null)
              Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: SizedBox(
                  height: 36,
                  child: Row(
                    children: [
                      Expanded(
                        child: fullscreen
                            ? const SizedBox.expand()
                            : const DragToMoveArea(child: SizedBox.expand()),
                      ),
                      _CaptionButton(
                        label: '最小化',
                        icon: LucideIcons.minus,
                        onPressed: _windowFullscreen.minimize,
                      ),
                      _CaptionButton(
                        label: fullscreen ? '退出全屏' : '全屏',
                        icon: fullscreen
                            ? LucideIcons.copy
                            : LucideIcons.square,
                        onPressed: _windowFullscreen.toggleApp,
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

class _WindowsFullscreenVideoState extends State<WindowsFullscreenVideo> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleEscape);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _windowFullscreen.enterVideo(this);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleEscape);
    scheduleMicrotask(() => _windowFullscreen.leaveVideo(this));
    super.dispose();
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
