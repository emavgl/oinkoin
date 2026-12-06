import 'package:flutter/material.dart';
import 'package:piggybank/helpers/amount-input-utils.dart';
import 'package:piggybank/i18n.dart';

import 'animated-navigation-icon.dart';
import 'tab-destination.dart';

/// The Material navigation bar the app had before the floating one.
///
/// It is docked at the bottom of the shell's Scaffold, so it stays on screen on
/// every page, whatever is pushed on top, and it does not care about the
/// keyboard beyond tucking itself away while the app's own numeric keypad is
/// open.
class ClassicNavigationBar extends StatelessWidget {
  const ClassicNavigationBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    required this.theme,
  });

  /// The tabs, in bar order.
  final List<TabDestination> destinations;

  /// Index of the selected tab in [destinations].
  final int selectedIndex;

  /// Called with the index in [destinations] of the tab that was tapped.
  final ValueChanged<int> onSelected;

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: inAppKeyboardOpen,
      builder: (context, keypadOpen, child) => AnimatedSize(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
        // Collapse the bar while the keypad covers it, keeping a spacer equal
        // to the system navigation bar inset so the body never extends behind
        // it.
        child: keypadOpen
            ? SizedBox(height: MediaQuery.paddingOf(context).bottom)
            : child!,
      ),
      child: NavigationBar(
        animationDuration: const Duration(milliseconds: 220),
        selectedIndex: selectedIndex,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStatePropertyAll<TextStyle?>(
          theme.textTheme.labelSmall?.copyWith(fontSize: 10),
        ),
        onDestinationSelected: onSelected,
        destinations: <Widget>[
          for (int i = 0; i < destinations.length; i++)
            NavigationDestination(
              label: destinations[i].label.i18n,
              icon: Semantics(
                identifier: i == selectedIndex
                    ? '${destinations[i].semanticsIdentifier}-selected'
                    : destinations[i].semanticsIdentifier,
                child: AnimatedNavigationIcon(
                  key: ValueKey<String>(destinations[i].semanticsIdentifier),
                  isSelected: i == selectedIndex,
                  icon: destinations[i].icon,
                  selectedIcon: destinations[i].selectedIcon,
                  motion: destinations[i].motion,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
