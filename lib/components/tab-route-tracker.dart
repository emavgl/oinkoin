import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Counts the full-screen pages pushed on one tab's navigator.
///
/// The floating bar is the tab bar, so it only shows on a tab's root: a page
/// pushed on top of it (a form, an editor, a list of settings) gets the full
/// height instead of sharing it with the bar.
class TabRouteTracker extends NavigatorObserver {
  TabRouteTracker(this.onChanged);

  /// Called whenever the number of full-screen pages changes.
  final VoidCallback onChanged;

  int _pages = 0;

  /// Whether anything is open on top of the tab's root.
  bool get hasSubPage => _pages > 1;

  /// Dialogs and bottom sheets are `PopupRoute`s (`opaque == false`), so they
  /// leave the bar in place; only a real page takes the screen.
  static bool _isPage(Route<dynamic>? route) =>
      route is PageRoute && route.opaque;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!_isPage(route)) return;
    _pages++;
    onChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!_isPage(route)) return;
    _pages = math.max(0, _pages - 1);
    onChanged();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (!_isPage(route)) return;
    _pages = math.max(0, _pages - 1);
    onChanged();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final bool before = _isPage(oldRoute);
    final bool after = _isPage(newRoute);
    if (before == after) return;
    _pages = math.max(0, _pages + (after ? 1 : -1));
    onChanged();
  }
}
