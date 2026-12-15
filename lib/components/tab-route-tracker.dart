import 'package:flutter/material.dart';

/// Tracks what is open on one tab's navigator that the floating bar must not
/// cover.
///
/// The floating bar is the tab bar, so it only shows on a tab's root: a page
/// pushed on top of it (a form, an editor, a list of settings) gets the full
/// height instead of sharing it with the bar. A modal bottom sheet slides in
/// from the bottom edge where the bar sits, so the bar steps aside until the
/// sheet has finished closing.
class TabRouteTracker extends NavigatorObserver {
  TabRouteTracker(this.onChanged);

  /// Called whenever the set of pages or modal sheets changes.
  final VoidCallback onChanged;

  final Set<Route<dynamic>> _pages = <Route<dynamic>>{};
  final Set<Route<dynamic>> _modalSheets = <Route<dynamic>>{};

  /// Whether anything is open on top of the tab's root.
  bool get hasSubPage => _pages.length > 1;

  /// Whether a modal bottom sheet is open (including its closing animation).
  bool get hasModalSheet => _modalSheets.isNotEmpty;

  /// Dialogs are `PopupRoute`s (`opaque == false`) too, but they are pushed on
  /// the root navigator and already cover the bar.
  static bool _isPage(Route<dynamic>? route) =>
      route is PageRoute && route.opaque;

  static bool _isModalSheet(Route<dynamic>? route) =>
      route is ModalBottomSheetRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_isPage(route)) {
      _pages.add(route);
    } else if (route is ModalBottomSheetRoute) {
      _modalSheets.add(route);
      // Popping a route does not fire didRemove; `completed` resolves once the
      // sheet's closing animation is over (or the route is disposed).
      route.completed.whenComplete(() {
        if (_modalSheets.remove(route)) onChanged();
      });
    } else {
      return;
    }
    onChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // A page reveals the bar as it leaves. A modal sheet keeps the bar away
    // until it is gone, so the bar does not slide over the closing sheet.
    if (!_isPage(route) || !_pages.remove(route)) return;
    onChanged();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final bool removedPage = _pages.remove(route);
    final bool removedSheet = _modalSheets.remove(route);
    if (removedPage || removedSheet) onChanged();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    bool changed = false;
    if (_isPage(oldRoute)) changed |= _pages.remove(oldRoute);
    if (_isModalSheet(oldRoute)) changed |= _modalSheets.remove(oldRoute);
    if (_isPage(newRoute)) changed |= _pages.add(newRoute!);
    if (_isModalSheet(newRoute)) changed |= _modalSheets.add(newRoute!);
    if (changed) onChanged();
  }
}
