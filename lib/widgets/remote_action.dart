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
  final _boxKey = GlobalKey();

  /// Small icon-like targets (history delete ×, clear ×) get a
  /// restrained pill highlight instead of the thick card ring and
  /// scale-up, which looked exaggerated around a tiny icon (Jason).
  bool _compact = false;

  @override
  void didUpdateWidget(RemoteAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    // List items get reused for a different row when data reorders
    // (source chips re-sort as speed probes land, poster grids
    // refilter). Without resyncing, the old row's ring stays lit on
    // the new row and several bright rings show at once, so nobody
    // can tell where the remote focus is (Jason's screenshot).
    if (oldWidget.focusNode != widget.focusNode) {
      _focused = widget.focusNode?.hasFocus ?? false;
      _highlight = false;
    }
  }

  void _measure() {
    final box = _boxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final compact = box.size.width <= 64 && box.size.height <= 48;
    if (compact != _compact && mounted) {
      setState(() => _compact = compact);
    }
  }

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
      // TV focus must be unmistakable from across the room: a blue
      // ring (2.5px — Jason asked for thinner than the old 3.5) and
      // a slight scale-up, with a transparent interior. The scale
      // stays small (1.02) so the ring's top/bottom edges are not
      // clipped by fixed-height poster rows.
      // No glow shadow: a BoxShadow on a transparent decoration shows
      // through the whole box and tints the poster blue (Jason's TV
      // screenshot). Non-TV keeps the original ring only.
      child: AnimatedScale(
        scale: isTv && !_compact && (_highlight || _focused) ? 1.02 : 1,
        duration: const Duration(milliseconds: 120),
        child: DecoratedBox(
          key: _boxKey,
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_compact ? 999 : 12),
            color: isTv && _compact && _focused
                ? RemoteAction.focusBorderColor.withValues(alpha: 0.15)
                : null,
            border: (_highlight || (isTv && _focused))
                ? Border.all(
                    color: isTv
                        ? RemoteAction.focusBorderColor
                        : widget.focusNode == null
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurface,
                    width: isTv ? (_compact ? 2 : 2.5) : 2,
                  )
                : null,
          ),
          child: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
              return widget.child;
            },
          ),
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
              ? Border.all(color: RemoteAction.focusBorderColor, width: 2.5)
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Whether [node]'s widget is (inside) a text input. Text fields
/// must never be a page/dialog first focus on TV: focusing one pops
/// the system keyboard uninvited and D-pad up/down then does nothing
/// (Flutter's default directional intent ignores text fields).
/// Marks a subtree that paints its own TV focus style, so the
/// overlay fallback must not draw over it (e.g. the search bar,
/// whose own border turns blue).
class TvOwnFocusStyle extends StatelessWidget {
  const TvOwnFocusStyle({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

bool isTextInputFocusNode(FocusNode node) =>
    node.context?.findAncestorWidgetOfExactType<EditableText>() != null;

/// Global TV focus ring fallback, deliberately restrained. The TV
/// theme focus fill is transparent by design, so some Material
/// controls (ListTile/InkWell rows) show no focus at all; this
/// overlay outlines only those. Anything that already paints its
/// own focus is left alone: RemoteAction/TvFocusBorder rings,
/// buttons and icon buttons (theme focused border — drawing the
/// fallback over the top-right "+" buttons too was the exaggerated
/// double ring Jason flagged), text fields (own border + cursor;
/// the fallback turned the search box into a huge blue hoop),
/// switches/checkboxes/radios/sliders/chips (own state visuals).
/// The fallback itself is a thin 2px outline following the
/// control's shape, with a soft fill only on small targets.
/// TV only; other platforms render the child untouched.
class TvFocusOverlay extends ConsumerStatefulWidget {
  const TvFocusOverlay({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<TvFocusOverlay> createState() => _TvFocusOverlayState();
}

class _TvFocusOverlayState extends ConsumerState<TvFocusOverlay> {
  Rect? _rect;

  // `is` checks, not exact-type lookup: OutlinedButton etc. are
  // ButtonStyleButton subclasses, ChoiceChip a RawChip subclass.
  static bool _hasOwnFocusStyle(BuildContext context) {
    var own = false;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      own = widget is RemoteAction ||
          widget is TvFocusBorder ||
          widget is TvOwnFocusStyle ||
          widget is EditableText ||
          widget is ButtonStyleButton ||
          widget is IconButton ||
          widget is Switch ||
          widget is Checkbox ||
          widget is Radio ||
          widget is Slider ||
          widget is RawChip;
      return !own;
    });
    return own;
  }

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final isTv = isTvMode(context, ref.read(androidTvProvider).value ?? false);
      final focused = FocusManager.instance.primaryFocus;
      Rect? rect;
      if (isTv &&
          focused != null &&
          focused is! FocusScopeNode &&
          focused.context?.findRenderObject()?.attached == true &&
          !_hasOwnFocusStyle(focused.context!)) {
        final box = context.findRenderObject() as RenderBox?;
        final target = focused.context!.findRenderObject() as RenderBox?;
        if (box != null && target != null && box.hasSize && target.hasSize) {
          final offset = target.localToGlobal(Offset.zero, ancestor: box);
          rect = offset & target.size;
          // Skip full-screen focus nodes (player surface etc.).
          if (rect.width > box.size.width * .92 &&
              rect.height > box.size.height * .92) {
            rect = null;
          }
        }
      }
      if (rect != _rect) setState(() => _rect = rect);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isTv =
        isTvMode(context, ref.watch(androidTvProvider).value ?? false);
    _refresh();
    final rect = _rect;
    final small = rect != null && rect.width <= 64 && rect.height <= 56;
    Widget content = NotificationListener<ScrollNotification>(
      onNotification: (_) {
        _refresh();
        return false;
      },
      child: Stack(
        children: [
          widget.child,
          if (rect != null)
            Positioned.fromRect(
              // Wide rows: outline just inside the row instead of a
              // hoop around it; small targets: pill hugging the icon.
              rect: small ? rect.inflate(1) : rect.deflate(1),
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey('tv-focus-overlay-ring'),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      rect.height <= 56 ? 999 : 12,
                    ),
                    color: small
                        ? RemoteAction.focusBorderColor.withValues(alpha: 0.15)
                        : null,
                    border: Border.all(
                      color: RemoteAction.focusBorderColor,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (isTv) {
      // D-pad up/down must escape a text field. Flutter's default
      // directional intent ignores text fields, so after the system
      // keyboard is dismissed focus was trapped in the field and the
      // QR-input button below it was unreachable (Jason's search
      // screenshot). While the keyboard is open the IME consumes
      // D-pad for its own keys; these shortcuts only see the keys
      // once it is closed. Trade-off: multiline fields lose
      // cursor up/down on TV in favour of focus movement.
      content = Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowDown):
              DirectionalFocusIntent(
                TraversalDirection.down,
                ignoreTextFields: false,
              ),
          SingleActivator(LogicalKeyboardKey.arrowUp): DirectionalFocusIntent(
            TraversalDirection.up,
            ignoreTextFields: false,
          ),
        },
        child: content,
      );
    }
    return content;
  }
}

/// Claims an explicit first focus for a pushed TV page: when the page
/// appears and focus is still on the previous page (or nowhere), focus
/// moves to the first focusable element in reading order. Retries for
/// a short window so async lists get a first focus too, but never
/// steals focus once the user is inside the page. No-op off TV.
class TvFirstFocus extends ConsumerStatefulWidget {
  const TvFirstFocus({super.key, required this.child});
  final Widget child;
  @override
  ConsumerState<TvFirstFocus> createState() => _TvFirstFocusState();
}

class _TvFirstFocusState extends ConsumerState<TvFirstFocus> {
  final _scope = FocusScopeNode(debugLabel: 'TV page first focus');
  bool _claimed = false;
  int _attempts = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryClaim());
  }

  @override
  void dispose() {
    _scope.dispose();
    super.dispose();
  }

  void _tryClaim() {
    if (!mounted || _claimed) return;
    final isTv = isTvMode(context, ref.read(androidTvProvider).value ?? false);
    if (!isTv) return;
    if (_scope.focusedChild != null) {
      _claimed = true;
      return;
    }
    final candidates = _scope.traversalDescendants.where(
      (node) =>
          node is! FocusScopeNode &&
          node.canRequestFocus &&
          !node.skipTraversal &&
          node.context?.findRenderObject()?.attached == true,
    );
    // Never claim a text field first: that pops the system keyboard
    // on page entry (TMDB settings, iDuanJu filter, hiker search)
    // and traps D-pad up/down. Prefer the first non-text control
    // (QR button, list row, action button); only if a page has
    // nothing but text fields do we leave focus where it was.
    final target = candidates
        .where((node) => !isTextInputFocusNode(node))
        .firstOrNull;
    if (target != null) {
      _claimed = true;
      target.requestFocus();
      return;
    }
    if (++_attempts < 20) {
      Future<void>.delayed(const Duration(milliseconds: 150), _tryClaim);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(androidTvProvider);
    return FocusScope(node: _scope, child: widget.child);
  }
}
