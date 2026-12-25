import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/android_tv_provider.dart';

/// Directional focus policy for TV: the target is the visually nearest
/// operable element in that direction, scored by distance along the
/// direction plus a weighted perpendicular offset. Flutter's default
/// band algorithm prefers anything in the same horizontal/vertical band
/// no matter how far away (e.g. pressing right from the sidebar landed
/// on the far-right "清空" header button instead of the first history
/// card below it). Small controls nested inside the focused card (its
/// delete button) are penalised so horizontal movement reaches the next
/// card, while they stay reachable with up/down.
class GeometricDirectionalTraversalPolicy extends ReadingOrderTraversalPolicy {
  GeometricDirectionalTraversalPolicy({super.requestFocusCallback});

  static FocusNode? geometricTarget(
    Iterable<FocusNode> candidates,
    Rect from,
    TraversalDirection direction, {
    double topBias = 0,
  }) {
    FocusNode? best;
    var bestScore = double.infinity;
    for (final node in candidates) {
      if (node is FocusScopeNode ||
          !node.canRequestFocus ||
          node.skipTraversal ||
          node.context?.findRenderObject()?.attached != true) {
        continue;
      }
      final rect = node.rect;
      if (rect.isEmpty || !rect.center.isFinite) continue;
      final dx = rect.center.dx - from.center.dx;
      final dy = rect.center.dy - from.center.dy;
      final (primary, perpendicular) = switch (direction) {
        TraversalDirection.right => (dx, dy.abs()),
        TraversalDirection.left => (-dx, dy.abs()),
        TraversalDirection.down => (dy, dx.abs()),
        TraversalDirection.up => (-dy, dx.abs()),
      };
      if (primary <= 1) continue;
      var score = primary + perpendicular * 2.5 + rect.top * topBias;
      // A control nested inside (or containing) the focused element is
      // not the "next" element in a direction unless nothing else is.
      if (from.contains(rect.center) || rect.contains(from.center)) {
        score += 1000;
      }
      if (score < bestScore) {
        bestScore = score;
        best = node;
      }
    }
    return best;
  }

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final scope = currentNode.nearestScope;
    final focused = scope?.focusedChild;
    if (scope == null || focused == null || focused is FocusScopeNode) {
      return super.inDirection(currentNode, direction);
    }
    final target = geometricTarget(
      scope.traversalDescendants.where((node) => node != focused),
      focused.rect,
      direction,
    );
    if (target == null) return false;
    requestFocusCallback(
      target,
      alignmentPolicy:
          direction == TraversalDirection.up ||
              direction == TraversalDirection.left
          ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
          : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    return true;
  }
}

/// Focus traversal group that uses the geometric D-pad policy only on
/// Android TV. Windows/iOS/Android phone keep Flutter's default
/// reading-order traversal, so keyboard Tab/arrow behaviour there is
/// exactly what it was before the TV remote work.
class TvFocusTraversalGroup extends ConsumerWidget {
  const TvFocusTraversalGroup({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    return FocusTraversalGroup(
      policy: isTv
          ? GeometricDirectionalTraversalPolicy()
          : ReadingOrderTraversalPolicy(),
      child: child,
    );
  }
}

class RemoteAction extends ConsumerStatefulWidget {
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
  ConsumerState<RemoteAction> createState() => _RemoteActionState();
}

class _RemoteActionState extends ConsumerState<RemoteAction> {
  bool _highlight = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    // The high-contrast blue ring is a TV-distance affordance. On
    // Windows/iOS/phone keep the original monochrome focus ring.
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onShowFocusHighlight: (value) => setState(() => _highlight = value),
      onFocusChange: (focused) {
        // Some TV boxes stay in touch highlight mode, so
        // onShowFocusHighlight never fires and the ring never
        // shows (Jason: 继续观看/筛选焦点靠猜). On TV the ring
        // follows actual focus instead.
        if (focused != _focused) setState(() => _focused = focused);
        widget.onFocusChange?.call(focused);
        if (!focused) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Scrollable.ensureVisible(context, alignment: 0.35);
        });
      },
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            ActivateIntent(),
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
      // TV focus must be unmistakable from across the room: a thick
      // blue ring and a slight scale-up, with a transparent interior.
      // No glow shadow: a BoxShadow on a transparent decoration shows
      // through the whole box and tints the poster blue (Jason's TV
      // screenshot). Non-TV keeps the original ring only.
      child: AnimatedScale(
        scale: isTv && (_highlight || _focused) ? 1.04 : 1,
        duration: const Duration(milliseconds: 120),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: (_highlight || (isTv && _focused))
                ? Border.all(
                    color: isTv
                        ? RemoteAction.focusBorderColor
                        : widget.focusNode == null
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurface,
                    width: isTv ? 3.5 : 2,
                  )
                : null,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

/// Blue outline around a Material widget (InkWell/ListTile row) while
/// it holds remote focus on TV, transparent interior, no fill. Adds
/// no focus stop of its own: it only observes descendant focus, so
/// traversal order is unchanged on every platform. On Windows/iOS/
/// phone it renders the child untouched (their focus fill comes from
/// the default theme, as before).
class TvFocusBorder extends ConsumerStatefulWidget {
  const TvFocusBorder({super.key, required this.child, this.borderRadius = 12});

  final Widget child;
  final double borderRadius;

  @override
  ConsumerState<TvFocusBorder> createState() => _TvFocusBorderState();
}

class _TvFocusBorderState extends ConsumerState<TvFocusBorder> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final isTv = isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused != _focused) setState(() => _focused = focused);
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          border: isTv && _focused
              ? Border.all(color: RemoteAction.focusBorderColor, width: 3.5)
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}
