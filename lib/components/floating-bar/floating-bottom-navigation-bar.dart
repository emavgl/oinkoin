import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:piggybank/components/animated-navigation-icon.dart';
import 'package:piggybank/components/tab-destination.dart';
import 'package:piggybank/i18n.dart';

import 'floating-bar-body.dart';
import 'floating-bar-items.dart';
import 'floating-bar-tuning.dart';

/// The floating bottom bar, over the pages, plus the body plumbing it needs.
///
/// Everything that makes the bar *look* and *behave* lives in the helpers this
/// widget wires together; it only assembles them for the shell, which owns the
/// state (selected tab, hidden/compact flags, tuning).
class FloatingBottomNavigationBar extends StatelessWidget {
  const FloatingBottomNavigationBar({
    super.key,
    required this.controller,
    required this.body,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.onLongPressed,
    required this.onScroll,
    required this.compact,
    required this.insetHidden,
    required this.tuning,
    required this.theme,
    required this.hapticsEnabled,
  });

  /// Imperative handle used to hide the bar while a keyboard is up.
  final BottomBarController controller;

  /// The pages the bar floats over.
  final Widget body;

  /// The tabs, in bar order.
  final List<TabDestination> destinations;

  /// Index of the selected tab in [destinations].
  final int selectedIndex;

  /// Called with the index in [destinations] of the tab that was tapped.
  final ValueChanged<int> onSelected;

  /// Called with the same index on a long press (the debug panel).
  final ValueChanged<int> onLongPressed;

  /// Sees the pages' scroll notifications; returns false so the bar can see
  /// them too.
  final ValueChanged<ScrollNotification> onScroll;

  /// Whether the tabs drop their labels and the bar shrinks to its compact
  /// shape.
  final bool compact;

  /// Whether the bar is out of the way, so the body stops reserving room for
  /// it.
  final bool insetHidden;

  final FloatingBarTuning tuning;
  final ThemeData theme;
  final bool hapticsEnabled;

  @override
  Widget build(BuildContext context) {
    return BottomBar(
      controller: controller,
      layout: floatingBarLayout(tuning),
      theme: floatingBarThemeData(
        theme: theme,
        tuning: tuning,
        hapticsEnabled: hapticsEnabled,
      ),
      motion: const BottomBarMotion(),
      // A docked, always-visible bar: scrolling never hides it. The keyboard
      // hides it through the controller.
      scrollBehavior: const BottomBarScrollBehavior(hideOnScroll: false),
      showIcon: false,
      body: FloatingBarBodyInset(
        hidden: insetHidden,
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            onScroll(notification);
            return false;
          },
          child: SafeArea(
            // The top inset is handled by each page's app bar; the bottom one
            // by FloatingBarBodyInset.
            top: false,
            bottom: false,
            child: body,
          ),
        ),
      ),
      child: floatingBarItems(
        key: const ValueKey<String>('bar-items'),
        compact: compact,
        tuning: tuning,
        colorScheme: theme.colorScheme,
        selectedIndex: selectedIndex,
        onSelected: onSelected,
        onLongPressed: onLongPressed,
        children: <Widget>[
          for (int i = 0; i < destinations.length; i++)
            _item(destinations[i], isSelected: i == selectedIndex),
        ],
      ),
    );
  }

  Widget _item(TabDestination destination, {required bool isSelected}) {
    return Semantics(
      identifier: isSelected
          ? '${destination.semanticsIdentifier}-selected'
          : destination.semanticsIdentifier,
      child: BottomBarItem(
        // The label folds itself away instead of being removed, so the items
        // animate through the collapse and the expand.
        label: FloatingBarLabel(
          visible: !compact,
          // One line, like the bar's own labels: the fold wrapper is not a
          // plain Text, so the single-line ellipsis has to be explicit.
          child: Text(
            destination.label.i18n,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
          ),
        ),
        icon: AnimatedNavigationIcon(
          key: ValueKey<String>(destination.semanticsIdentifier),
          isSelected: isSelected,
          icon: destination.icon,
          selectedIcon: destination.selectedIcon,
          motion: destination.motion,
        ),
      ),
    );
  }
}
