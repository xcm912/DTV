import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class RemoteAction extends StatefulWidget {
  /// Focus ring color. The theme primary is black/white monochrome, so a
  /// primary/onSurface ring disappears on selected sidebar items, primary
  /// buttons and active filter chips. This blue stays visible on black,
  /// white and photo backgrounds alike.
  static const Color focusBorderColor = Color(0xFF0A84FF);

  const RemoteAction({
    super.key,
    required this.onActivate,
    required this.child,
    this.autofocus = false,
    this.focusNode,
    this.onFocusChange,
  });

  final VoidCallback onActivate;
  final Widget child;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<RemoteAction> createState() => _RemoteActionState();
}

class _RemoteActionState extends State<RemoteAction> {
  bool _highlight = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onShowFocusHighlight: (value) => setState(() => _highlight = value),
      onFocusChange: (focused) {
        widget.onFocusChange?.call(focused);
        if (!focused) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Scrollable.ensureVisible(context, alignment: 0.35);
        });
      },
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: _highlight
              ? Border.all(color: RemoteAction.focusBorderColor, width: 2.5)
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}
