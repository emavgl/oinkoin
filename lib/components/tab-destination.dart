import 'package:flutter/widgets.dart';

import 'animated-navigation-icon.dart';

/// One entry of the bottom navigation: where it goes, what it says, and which
/// icon transition it uses.
///
/// The shell builds these once per build and hands the same list to whichever
/// bar is in use, so the floating and the classic bar can never drift apart.
@immutable
class TabDestination {
  const TabDestination({
    required this.logicalIndex,
    required this.semanticsIdentifier,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.motion,
  });

  /// Index of the tab in the shell's own tab list, before disabled tabs are
  /// filtered out.
  final int logicalIndex;

  /// Identifier put on the tab's semantics node, with `-selected` appended
  /// while it is the current tab.
  final String semanticsIdentifier;

  /// English key, translated where it is shown.
  final String label;

  final IconData icon;
  final IconData selectedIcon;

  /// How the icon morphs from [icon] to [selectedIcon].
  final NavigationIconMotion motion;
}
