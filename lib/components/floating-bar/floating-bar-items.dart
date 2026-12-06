import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';

import 'floating-bar-tuning.dart';

/// What the floating bar's labels do.
enum FloatingBarLabels {
  /// Labels fold away while the page scrolls down and come back scrolling up.
  automatic,

  /// Labels are always there.
  alwaysShown,

  /// The bar always shows the compact, icon-only shape.
  alwaysHidden;

  /// Maps the persisted preference value (its [index]) back to a mode.
  static FloatingBarLabels fromIndex(int? value) {
    if (value == null || value < 0 || value >= values.length) {
      return FloatingBarLabels.automatic;
    }
    return values[value];
  }

  /// Whether the bar shows no labels with this mode, given that the page has
  /// ([scrolledDown]) or has not scrolled down.
  bool hidesLabels({required bool scrolledDown}) => switch (this) {
    FloatingBarLabels.alwaysShown => false,
    FloatingBarLabels.alwaysHidden => true,
    FloatingBarLabels.automatic => scrolledDown,
  };
}

/// Air the label carries above itself. It lives inside the label's own box,
/// which folds with it, so a collapsed item is exactly as tall as its icon and
/// the selection pill stays centred.
const double _labelTopGap = 3;

/// How long the bar's labels take to fold away when the bar collapses.
const Duration _barCollapseDuration = Duration(milliseconds: 170);

/// How long the bar's labels take to unfold when the bar expands.
const Duration _barExpandDuration = Duration(milliseconds: 240);

/// A bar item's label, which folds away when the bar collapses instead of
/// popping in and out.
///
/// Collapsing is the shorter move and eases in; expanding takes a little
/// longer and eases out, so the bar unfolds rather than jumps. The label's
/// box shrinks with it, which is what makes the whole bar animate its height.
class FloatingBarLabel extends StatefulWidget {
  /// Wraps [child] so it can be folded away.
  const FloatingBarLabel({
    super.key,
    required this.visible,
    required this.child,
  });

  /// Whether the label is shown. Animates on every change.
  final bool visible;


  /// The label itself, usually a [Text].
  final Widget child;

  @override
  State<FloatingBarLabel> createState() => _FloatingBarLabelState();
}

class _FloatingBarLabelState extends State<FloatingBarLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _barExpandDuration,
    reverseDuration: _barCollapseDuration,
    value: widget.visible ? 1 : 0,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void didUpdateWidget(covariant FloatingBarLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible == widget.visible) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = widget.visible ? 1 : 0;
      return;
    }
    if (widget.visible) {
      _controller.forward(from: 0);
    } else {
      _controller.reverse(from: 1);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The gap under the icon belongs to the label, not to the item, so it
    // folds away with it. The text scale is capped here because the bar can no
    // longer do it for a label it does not recognise as a plain Text.
    final Widget padded = Padding(
      padding: const EdgeInsets.only(top: _labelTopGap),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: widget.child,
      ),
    );
    return AnimatedBuilder(
      animation: _progress,
      builder: (context, child) {
        final double t = _progress.value;
        return ClipRect(
          child: Align(
            // The top edge stays against the icon and the label folds under it.
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, (1 - t) * -4),
                child: child,
              ),
            ),
          ),
        );
      },
      child: padded,
    );
  }
}

/// Padding of a bar item around its icon and label.
const EdgeInsets _itemPadding = EdgeInsets.symmetric(
  horizontal: 6,
  vertical: 14,
);

/// Air the selection pill keeps from the item's own box, on every side.
///
/// Revolut's proportions: the pill is the item's height minus this air above
/// and below, and twice the distance from the bar's edge to the item's centre
/// minus this air across, so it fills the item and stays symmetric in both
/// directions. Kept small enough that a full-width label still clears the
/// capsule's edges.
const double _pillAir = 2;

/// Widest slot the pill is sized against, so a tablet bar does not end up with
/// a pill far wider than any label.
const double _pillMaxSlotWidth = 110;

/// Key of the selection pill, so tests can measure it.
@visibleForTesting
const Key selectionPillKey = Key('floating-bar-selection-pill');

/// The wash drawn behind the selected item of [floatingBarItems]: one size for
/// every item, filling the item's box with the same air on all four sides.
///
/// [slotWidth] is one item's width. The pill is that minus [_pillAir] on each
/// side, and its height is the item's content plus whatever the item's own
/// padding leaves once the air is taken out, so it grows and shrinks with the
/// labels instead of being a separate capsule.
BottomBarIndicator floatingBarIndicator(
  FloatingBarTuning tuning,
  ColorScheme colorScheme, {
  required double? slotWidth,
}) {
  final bool isDark = colorScheme.brightness == Brightness.dark;
  final double alpha = tuning.pillAlpha.clamp(0.0, 1.0);
  if (alpha <= 0) return const BottomBarIndicator.none();
  // A hair of the content colour in light, a hair of white in dark: the pill
  // reads as a raised slot on the glass rather than as an accent fill.
  final Color fill = isDark
      ? Colors.white.withValues(alpha: alpha)
      : colorScheme.onSurface.withValues(alpha: alpha);
  // How far the pill reaches past the item's content, on each side.
  final double outY = _itemPadding.top - _pillAir;
  return BottomBarIndicator.builder((context, rect, settled) {
    // The item's own box, then the same air taken off every side: the pill is
    // the item's height minus the air, which is the whole bar tall, and twice
    // the distance from the bar's edge to the item's centre minus the air.
    final double itemWidth = slotWidth ?? rect.width + _itemPadding.left * 2;
    final double itemHeight = rect.height + _itemPadding.top * 2;
    final double width = itemWidth - _pillAir * 2;
    final double height = itemHeight - _pillAir * 2;
    final double radius = height / 2;
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        // Centred on the item, painted outside its box: the bar does not clip
        // its row, so the pill can reach the item's edges.
        Positioned(
          left: (rect.width - width) / 2,
          top: -outY,
          width: width,
          height: height,
          child: DecoratedBox(
            key: selectionPillKey,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.all(Radius.circular(radius)),
            ),
          ),
        ),
      ],
    );
  });
}

/// A row of bar items for [tuning], with the labels dropped while [compact].
Widget floatingBarItems({
  Key? key,
  required List<Widget> children,
  required int selectedIndex,
  required ValueChanged<int> onSelected,
  required ValueChanged<int> onLongPressed,
  required FloatingBarTuning tuning,
  required ColorScheme colorScheme,
  required bool compact,
}) {
  final int itemCount = children.isEmpty ? 1 : children.length;
  return LayoutBuilder(
    key: key,
    builder: (context, constraints) {
      final double slotWidth = math.min(
        constraints.maxWidth / itemCount,
        _pillMaxSlotWidth,
      );
      return BottomBarItems(
        selectedIndex: selectedIndex,
        onSelected: onSelected,
        onLongPressed: onLongPressed,
        // The labels are always in the tree: each one folds itself away when
        // the bar collapses, so the items animate instead of being swapped.
        labelBehavior: BottomBarLabelBehavior.alwaysShow,
        indicator: floatingBarIndicator(
          tuning,
          colorScheme,
          slotWidth: constraints.hasBoundedWidth ? slotWidth : null,
        ),
        children: children,
      );
    },
  );
}
