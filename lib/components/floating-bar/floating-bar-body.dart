import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';

// Everything about how the floating bar and the pages' bodies cooperate:
// the clearance scroll views reserve for it, the safe-area bookkeeping the
// body does, and the flags that decide whether the bar is on screen at all.
///
/// Two things happen here:
///
/// * the body is padded by the system bottom inset, so no page ever paints
///   behind the home/back/recent buttons;
/// * the pages' `MediaQuery` gets what is left of the bar's footprint as bottom
///   padding, so scroll views reserve room for the bar, `SafeArea`s keep their
///   content above it, and a page's FAB or bottom bar sits above it.
///
/// Between the two, page content scrolls *under the glass* but never under the
/// system bar.
class FloatingBarBodyInset extends StatelessWidget {
  /// Creates the bottom inset for the bar's body subtree.
  const FloatingBarBodyInset({
    super.key,
    required this.child,
    this.hidden = false,
  });

  /// The subtree below the bar.
  final Widget child;

  /// Whether the bar is out of the way, for example while a keyboard is open.
  /// The body then stops reserving room for it.
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final BottomBarScope scope = BottomBarScope.of(context);
    final MediaQueryData media = MediaQuery.of(context);
    final double systemInset = media.padding.bottom;
    return ValueListenableBuilder<double>(
      valueListenable: scope.barHeight,
      builder: (context, footprint, child) {
        // The footprint already counts the system inset once; the page stops
        // above the system bar, so only the bar itself is left to clear. While
        // the bar is away there is nothing to clear.
        final double barSpace = hidden
            ? 0
            : math.max(0, footprint - systemInset);
        return MediaQuery(
          data: media.copyWith(
            padding: media.padding.copyWith(bottom: barSpace),
            viewPadding: media.viewPadding.copyWith(bottom: barSpace),
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: systemInset),
            child: child!,
          ),
        );
      },
      child: child,
    );
  }
}

/// Keeps a hidden bar hidden while [shouldStayHidden] holds.
///
/// A [BottomBar] shows itself again whenever a list scrolls up or comes to rest
/// at its start, whatever the controller last asked for, so anything that hides
/// it for its own reasons (a keyboard, for instance) needs this guard attached
/// to [BottomBarController.visibility].
///
/// Returns the listener, to remove it from `controller.visibility` on dispose.
VoidCallback keepBottomBarHiddenWhile(
  BottomBarController controller,
  bool Function() shouldStayHidden,
) {
  void guard() {
    if (shouldStayHidden() && controller.isVisible) controller.hide();
  }

  controller.visibility.addListener(guard);
  return guard;
}

/// While true, the floating bar stays on screen even on a page pushed over a
/// tab's root.
///
/// Only the settings page that tunes the bar raises it: the bar is the thing
/// being edited there, so hiding it would hide the result.
final ValueNotifier<bool> floatingBarKeepVisible = ValueNotifier<bool>(false);

/// Bottom clearance for the floating bottom bar.
///
/// Inside the shell's body the pages' `MediaQuery` carries exactly the space
/// the floating bar needs, so a scroll view that reserves
/// [bottomBarClearance] at the bottom of its content keeps its last item above
/// the bar while still letting the rest scroll under the glass.
///
/// It is `0` when the classic navigation bar is in use, so the same code works
/// with both bars.
double bottomBarClearance(BuildContext context) =>
    MediaQuery.maybePaddingOf(context)?.bottom ?? 0;

/// [padding] with the floating bar's clearance added at the bottom.
EdgeInsets withBottomBarClearance(
  BuildContext context, [
  EdgeInsets padding = EdgeInsets.zero,
]) {
  return padding.copyWith(bottom: padding.bottom + bottomBarClearance(context));
}

/// Space a page with a floating action button has to leave at the bottom of
/// its scrollable, so the last item does not end under the button.
///
/// Add it to [bottomBarClearance]: the button sits above the bar, and this is
/// how much room it takes.
const double bottomBarFabSpace = 75;

/// Space to drop at the end of a scrollable's content, under [extra] custom
/// space (a FAB, a page action bar, and so on).
class BottomBarSpacer extends StatelessWidget {
  /// Creates the spacer.
  const BottomBarSpacer({super.key, this.extra = 0});

  /// Custom space to add on top of the bar's clearance.
  final double extra;

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: extra + bottomBarClearance(context));
}
