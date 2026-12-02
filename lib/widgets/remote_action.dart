import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class RemoteAction extends StatefulWidget {
  const RemoteAction({
    super.key,
    required this.onActivate,
    required this.child,
    this.autofocus = false,
    this.focusNode,
  });

  final VoidCallback onActivate;
  final Widget child;
  final bool autofocus;
  final FocusNode? focusNode;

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
              ? Border.all(
                  color: widget.focusNode == null
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurface,
                  width: 2,
                )
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}
