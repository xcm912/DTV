
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Horizontal chip rows that a mouse can actually move (Jason
/// 1.1.47: Win 选集面板源站很多时溢出截断、没办法移动).
///
/// Flutter's default ScrollBehavior only lets touch drag a
/// scrollable, and a vertical mouse wheel does nothing on a
/// horizontal list, so on Windows an overflowing source/line row
/// was simply unreachable past the fold. This wrapper adds mouse
/// drag, wheel-to-horizontal scrolling and an interactive
/// scrollbar; touch and TV remote behaviour are unchanged.
class HorizontalMouseScroll extends StatefulWidget {
  const HorizontalMouseScroll({super.key, required this.builder});

  final Widget Function(BuildContext context, ScrollController controller)
  builder;

  @override
  State<HorizontalMouseScroll> createState() => _HorizontalMouseScrollState();
}

class _HorizontalMouseScrollState extends State<HorizontalMouseScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final delta = event.scrollDelta.dy != 0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    if (delta == 0) return;
    final position = _controller.position;
    final target = (_controller.offset + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target != _controller.offset) _controller.jumpTo(target);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          dragDevices: {
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.trackpad,
            PointerDeviceKind.stylus,
          },
        ),
        child: Scrollbar(
          controller: _controller,
          interactive: true,
          child: widget.builder(context, _controller),
        ),
      ),
    );
  }
}
