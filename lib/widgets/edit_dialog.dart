import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/android_tv_provider.dart';
import 'remote_action.dart';

/// A shared edit dialog component used for both adding and editing items.
class EditDialog extends ConsumerStatefulWidget {
  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final double? width;
  final bool scrollContent;

  const EditDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.width,
    this.scrollContent = false,
  });

  @override
  ConsumerState<EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends ConsumerState<EditDialog> {
  final _scope = FocusScopeNode(debugLabel: 'EditDialog');

  @override
  void initState() {
    super.initState();
    // TV remote users need a starting focus inside the dialog; on
    // Windows/iOS/phone don't steal focus (on iOS focusing the first
    // text field would pop the keyboard uninvited). Wait two
    // frames so an explicit autofocus child (e.g. the terms dialog's
    // agree button, which is not the first focusable) wins; only when
    // nothing inside took focus do we focus the first focusable node.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _scope.focusedChild != null) return;
        if (!isTvMode(context, ref.read(androidTvProvider).value ?? false)) {
          return;
        }
        // Prefer a non-text control (QR input button / actions):
        // claiming a text field pops the system keyboard on dialog
        // open and traps D-pad up/down, making the QR button below
        // the field unreachable.
        final candidates = _scope.traversalDescendants.where(
          (node) => node is! FocusScopeNode && node.canRequestFocus,
        );
        final first =
            candidates.where((node) => !isTextInputFocusNode(node)).firstOrNull ??
            candidates.firstOrNull;
        first?.requestFocus();
      });
    });
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.of(context).size.width;

    final minHorizontalMargin = screenWidth <= 360
        ? 12.0
        : screenWidth <= 480
        ? 16.0
        : 32.0;
    final maxDialogWidth = math.max(
      0.0,
      screenWidth - (minHorizontalMargin * 2),
    );
    final dialogWidth = widget.width ?? math.min(500, maxDialogWidth);

    return FocusScope(
      node: _scope,
      child: Center(
      child: Container(
        width: dialogWidth,
        margin: const EdgeInsets.symmetric(vertical: 24),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: theme.brightness == Brightness.light
                ? Colors.black.withValues(alpha: 0.05)
                : Colors.white.withValues(alpha: 0.1),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 48,
              offset: const Offset(0, 24),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(28),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 标题栏 - 显式设置样式确保可见性
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 28, 28, 0),
                child: DefaultTextStyle(
                  style: theme.textTheme.titleLarge!.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.5,
                  ),
                  child: widget.title,
                ),
              ),
              // 内容区
              if (widget.scrollContent)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(28),
                    child: widget.content,
                  ),
                )
              else
                Padding(padding: const EdgeInsets.all(28), child: widget.content),
              // 操作按钮区
              Container(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: widget.actions.map((action) {
                    return Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: action,
                    );
                  }).toList(),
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
