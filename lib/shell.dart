import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:local_auth/local_auth.dart';
import 'package:piggybank/comms/announcement-dialog.dart';
import 'package:piggybank/components/animated-navigation-icon.dart';
import 'package:piggybank/components/classic-navigation-bar.dart';
import 'package:piggybank/components/floating-bar/floating-bottom-navigation-bar.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/components/floating-bar/floating-bar-items.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';
import 'package:piggybank/components/tab-destination.dart';
import 'package:piggybank/components/tab-route-tracker.dart';
import 'package:piggybank/debug/floating-bar-playground.dart';
import 'package:piggybank/helpers/amount-input-utils.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/records/records-page.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/preferences-utils.dart';
import 'package:piggybank/settings/settings-page.dart';
import 'package:piggybank/style.dart';
import 'package:piggybank/budgets/budgets-page.dart';
import 'package:piggybank/categories/categories-tab-page-view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'categories/categories-tab-page-edit.dart';
import 'wallets/wallets-tab-page.dart';

class Shell extends StatefulWidget {
  @override
  ShellState createState() => ShellState();
}

class ShellState extends State<Shell> with WidgetsBindingObserver {
  static const MethodChannel _widgetActionChannel =
      MethodChannel('oinkoin/widget_action');

  /// Drives the bar hide/show for the in-app numeric keypad.
  final BottomBarController _bottomBarController = BottomBarController();

  /// Base look of the floating bottom bar. The blur, opacity, corner radius
  /// and edge margin come from the settings on top of it, and the playground
  /// (long-press any tab outside release builds) can change all of them live.
  FloatingBarTuning _bottomBarTuning = FloatingBarTuning.oneUiMatte;

  /// [_bottomBarTuning] with the shape the user picked in the settings.
  FloatingBarTuning get _barTuning => _bottomBarTuning.copyWith(
        blur: ServiceConfig.bottomBarBlur.toDouble(),
        fillOpacity: ServiceConfig.bottomBarFillOpacity / 100,
        radius: ServiceConfig.bottomBarRadius.toDouble(),
        offset: ServiceConfig.bottomBarEdgeMargin.toDouble(),
      );

  /// Whether the bar drops its labels (like Revolut's dock). Driven by the
  /// scroll direction of the visible page.
  final ValueNotifier<bool> _barCompact = ValueNotifier<bool>(false);

  /// Whether the floating bar has to stay out of the way: a keyboard is up, or
  /// the current tab is showing a page on top of its root. The bar is the tab
  /// bar, so it belongs to the tab roots; forms, lists of settings and editors
  /// get the full height.
  final ValueNotifier<bool> _barHidden = ValueNotifier<bool>(false);

  bool _systemKeyboardOpen = false;

  /// One per tab navigator, counting the full-screen pages pushed on it.
  late final List<TabRouteTracker> _tabRoutes = <TabRouteTracker>[
    for (int i = 0; i < 5; i++) TabRouteTracker(_updateBarVisibility),
  ];

  /// Set on the bar controller to undo its own show-on-scroll while typing.
  VoidCallback? _keyboardHideGuard;

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final bool open = (View.maybeOf(context)?.viewInsets.bottom ?? 0) > 0;
    if (open == _systemKeyboardOpen) return;
    _systemKeyboardOpen = open;
    _syncBottomBarVisibility();
  }

  /// Rebuilds the shell when a navigation bar setting changes, so switching
  /// between the floating and the classic bar, the label mode or the haptics
  /// takes effect immediately.
  void _listenToNavBarSettings() {
    for (final Listenable listenable in <Listenable>[
      ServiceConfig.floatingBottomBarNotifier,
      ServiceConfig.bottomBarLabelsModeNotifier,
      ServiceConfig.bottomBarStyleNotifier,
      ServiceConfig.bottomBarStyleNotifier,
      ServiceConfig.navigationBarHapticsEnabledNotifier,
    ]) {
      listenable.addListener(_onNavBarSettingsChanged);
    }
  }

  void _onNavBarSettingsChanged() {
    if (mounted) setState(() {});
  }

  /// Singleton-like access for external refresh calls (e.g., quick actions).
  static ShellState? _instance;

  /// Returns the current ShellState instance, if mounted.
  static ShellState? get instance => _instance;

  int _currentIndex = 0;
  final LocalAuthentication auth = LocalAuthentication();
  Future<bool>? authFuture = null;

  /// Ensures the startup announcement dialog is checked only once per app run,
  /// after authentication has succeeded and the main UI is on screen.
  bool _announcementDialogChecked = false;

  final GlobalKey<TabRecordsState> _tabRecordsKey = GlobalKey();
  final GlobalKey<TabCategoriesState> _tabCategoriesKey = GlobalKey();
  final GlobalKey<WalletsTabPageState> _tabWalletsKey = GlobalKey();
  final GlobalKey<BudgetsPageState> _tabBudgetsKey = GlobalKey();

  final GlobalKey<NavigatorState> _homeNavigatorKey =
      GlobalKey<NavigatorState>();
  final GlobalKey<NavigatorState> _categoriesNavigatorKey =
      GlobalKey<NavigatorState>();
  final GlobalKey<NavigatorState> _walletsNavigatorKey =
      GlobalKey<NavigatorState>();
  final GlobalKey<NavigatorState> _budgetsNavigatorKey =
      GlobalKey<NavigatorState>();
  final GlobalKey<NavigatorState> _settingsNavigatorKey =
      GlobalKey<NavigatorState>();

  Future<bool> _authenticate() async {
    // Skip biometric authentication on desktop platforms
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      return true;
    }

    var pref = await SharedPreferences.getInstance();
    var enableAppLock = PreferencesUtils.getOrDefault<bool>(
      pref,
      PreferencesKeys.enableAppLock,
    )!;
    if (enableAppLock) {
      try {
        final authResult = await auth.authenticate(
          localizedReason: 'Authenticate to access the app'.i18n,
          persistAcrossBackgrounding: true,
        );
        return authResult;
      } on LocalAuthException catch (e) {
        print('Authentication error: ${e.code}');
        return false;
      }
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _instance = this;
    authFuture = _authenticate();
    // The in-app numeric keypad is drawn in an overlay above the shell, so the
    // floating bar hides itself while that keypad is open instead of sitting
    // behind it.
    inAppKeyboardOpen.addListener(_syncBottomBarVisibility);
    // The bar's own scroll handling shows it again when a list scrolls up or
    // settles at its start; while a keyboard is up it has to stay away.
    _keyboardHideGuard = keepBottomBarHiddenWhile(
      _bottomBarController,
      () => _barHidden.value,
    );
    floatingBarKeepVisible.addListener(_updateBarVisibility);
    WidgetsBinding.instance.addObserver(this);
    _listenToNavBarSettings();
  }

  @override
  void dispose() {
    inAppKeyboardOpen.removeListener(_syncBottomBarVisibility);
    floatingBarKeepVisible.removeListener(_updateBarVisibility);
    if (_keyboardHideGuard != null) {
      _bottomBarController.visibility.removeListener(_keyboardHideGuard!);
    }
    WidgetsBinding.instance.removeObserver(this);
    _barHidden.dispose();
    for (final Listenable listenable in <Listenable>[
      ServiceConfig.floatingBottomBarNotifier,
      ServiceConfig.bottomBarLabelsModeNotifier,
      ServiceConfig.navigationBarHapticsEnabledNotifier,
    ]) {
      listenable.removeListener(_onNavBarSettingsChanged);
    }
    _barCompact.dispose();
    _bottomBarController.dispose();
    if (_instance == this) _instance = null;
    super.dispose();
  }

  /// Opens the floating bar variant panel. Debug and profile builds only, so
  /// a release build keeps a plain long-press.
  void _openBottomBarPlayground(int _) {
    if (kReleaseMode) return;
    showFloatingBarPlayground(
      context,
      tuning: _barTuning,
      onChanged: (tuning) {
        if (!mounted) return;
        setState(() => _bottomBarTuning = tuning);
        // The four knobs the settings also expose are written back, so what
        // the playground shows survives a restart.
        ServiceConfig.setBottomBarBlur(tuning.blur.round());
        ServiceConfig.setBottomBarFillOpacity(
          (tuning.fillOpacity * 100).round(),
        );
        ServiceConfig.setBottomBarRadius(tuning.radius.round());
        ServiceConfig.setBottomBarEdgeMargin(tuning.offset.round());
      },
    );
  }

  /// Drops the labels while the page scrolls down, and brings them back only
  /// when it scrolls up again. Standing still, reaching either end of the list
  /// and flinging all leave the bar as it is, like Revolut's dock.
  bool _handleShellScroll(ScrollNotification notification) {
    if (FloatingBarLabels.fromIndex(
          ServiceConfig.bottomBarLabelsModeNotifier.value,
        ) !=
        FloatingBarLabels.automatic) {
      return false;
    }
    if (notification is! ScrollUpdateNotification) return false;
    if (notification.metrics.axis != Axis.vertical) return false;
    final double delta = notification.scrollDelta ?? 0;
    if (delta == 0) return false;
    _setBarCompact(delta > 0);
    return false;
  }

  void _setBarCompact(bool compact) {
    if (_barCompact.value == compact) return;
    _barCompact.value = compact;
  }

  /// Keeps [_barHidden] in step with the keyboard and the current tab.
  ///
  /// Everything that can change the answer (a keyboard opening or closing, a
  /// page pushed or popped, a settings change) funnels through here, so there
  /// is one place to reason about when the bar is on screen.
  void _syncBottomBarVisibility() => _updateBarVisibility();

  /// Whether the tab the user is looking at is showing a page on top of its
  /// root.
  bool get _currentTabHasSubPage =>
      _tabRoutes[_currentIndex].hasSubPage && !floatingBarKeepVisible.value;

  /// Puts the bar away while a keyboard is up or the current tab is deeper than
  /// its root, and back otherwise.
  ///
  /// Safe to call from a layout or navigation callback: it only touches the
  /// notifier and moves the bar on the next frame.
  void _updateBarVisibility() {
    if (!mounted) return;
    final bool hide =
        inAppKeyboardOpen.value ||
        _systemKeyboardOpen ||
        _currentTabHasSubPage;
    if (_barHidden.value != hide) _barHidden.value = hide;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (hide) {
        _bottomBarController.hide();
      } else {
        _bottomBarController.show();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Shows the pending startup announcement dialog (if any) once the main UI
  /// has been laid out. Runs a single time per app launch and only after the
  /// user has passed authentication.
  void _scheduleAnnouncementDialog() {
    if (_announcementDialogChecked) return;
    _announcementDialogChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeShowAnnouncementDialog(context);
    });
  }

  /// Handles home screen widget quick-add taps (add expense/income). The
  /// action arrives either pushed while running or stashed for cold starts;
  /// both run only after authentication, like the announcement dialog.
  void _handleWidgetQuickAction() {
    _widgetActionChannel.setMethodCallHandler((call) async {
      if (call.method == 'openAddFlow') {
        _openAddFlow(call.arguments as String?);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      String? action;
      try {
        action =
            await _widgetActionChannel.invokeMethod<String>('getInitialAction');
      } catch (_) {
        return;
      }
      if (action != null && mounted) _openAddFlow(action);
    });
  }

  /// Opens the add-record flow on the expense (0) or income (1) tab.
  void _openAddFlow(String? action) {
    final tabIndex = action == 'add_income' ? 1 : 0;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CategoryTabPageView(
          goToEditMovementPage: true,
          initialTabIndex: tabIndex,
        ),
      ),
    );
  }

  /// Refreshes the home tab's records list (e.g., after a quick action added a record).
  void refreshHomeTab() {
    _tabRecordsKey.currentState?.onTabChange();
  }

  /// Returns the fixed logical indexes currently represented in the
  /// NavigationBar, preserving the indexes used by the tab navigators.
  List<int> _visibleLogicalIndexes({
    required bool walletsEnabled,
    required bool budgetsEnabled,
  }) {
    return [
      0,
      if (walletsEnabled) 1,
      2,
      if (budgetsEnabled) 3,
      4,
    ];
  }

  /// Maps a logical tab index to the visual NavigationBar index.
  int _visualIndex(
    int logicalIndex,
    bool walletsEnabled,
    bool budgetsEnabled,
  ) {
    final index = _visibleLogicalIndexes(
      walletsEnabled: walletsEnabled,
      budgetsEnabled: budgetsEnabled,
    ).indexOf(logicalIndex);
    return index < 0 ? 0 : index;
  }

  /// Maps a visual NavigationBar index to the logical tab index.
  int _logicalIndex(
    int visualIndex,
    bool walletsEnabled,
    bool budgetsEnabled,
  ) {
    final indexes = _visibleLogicalIndexes(
      walletsEnabled: walletsEnabled,
      budgetsEnabled: budgetsEnabled,
    );
    final safeVisualIndex =
        visualIndex.clamp(0, indexes.length - 1).toInt();
    return indexes[safeVisualIndex];
  }

  /// The tabs the floating bar shows, in the same order as the tab navigators,
  /// skipping the ones whose feature is disabled.
  List<TabDestination> _bottomBarDestinations(
    bool walletsEnabled,
    bool budgetsEnabled,
  ) {
    return <TabDestination>[
      const TabDestination(
        logicalIndex: 0,
        semanticsIdentifier: 'home-tab',
        label: "Home",
        icon: Icons.home_outlined,
        selectedIcon: Icons.home,
        motion: NavigationIconMotion.bounce,
      ),
      if (walletsEnabled)
        const TabDestination(
          logicalIndex: 1,
          semanticsIdentifier: 'wallets-tab',
          label: "Wallets",
          icon: Icons.account_balance_wallet_outlined,
          selectedIcon: Icons.account_balance_wallet,
          motion: NavigationIconMotion.mirror,
        ),
      const TabDestination(
        logicalIndex: 2,
        semanticsIdentifier: 'categories-tab',
        label: "Categories",
        icon: Icons.category_outlined,
        selectedIcon: Icons.category,
        motion: NavigationIconMotion.rotateAndStay,
      ),
      if (budgetsEnabled)
        const TabDestination(
          logicalIndex: 3,
          semanticsIdentifier: 'budgets-tab',
          label: "Budgets",
          icon: Icons.savings_outlined,
          selectedIcon: Icons.savings,
          motion: NavigationIconMotion.mirror,
        ),
      const TabDestination(
        logicalIndex: 4,
        semanticsIdentifier: 'settings-tab',
        label: "Settings",
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings,
        motion: NavigationIconMotion.rotate,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: authFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          // Show a loading spinner while authenticating
          return Scaffold(body: Center(child: CircularProgressIndicator()));
        } else if (snapshot.hasError || !(snapshot.data ?? false)) {
          // Show lock icon with a retry button if authentication failed
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock, size: 80, color: Colors.grey),
                  SizedBox(height: 20),
                  Text(
                    "Authentication Failed",
                    style: TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                  SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: () {
                      setState(() {
                        // Trigger a new authentication attempt
                        authFuture = _authenticate();
                      });
                    },
                    child: Text("Retry"),
                  ),
                ],
              ),
            ),
          );
        } else {
          // Authentication successful, build the main UI
          _scheduleAnnouncementDialog();
          _handleWidgetQuickAction();
          return _buildMainUI(context);
        }
      },
    );
  }

  Widget _buildMainUI(BuildContext context) {
    ThemeData themeData = Theme.of(context);
    MaterialThemeInstance.currentTheme = themeData;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) async {
        if (didPop) {
          return;
        }

        final NavigatorState? currentNavigator = _currentNavigator;

        // Check if the current tab's navigator can pop.
        // Use maybePop so inner PopScopes (e.g., in-app keyboard) can intercept first.
        if (currentNavigator != null && currentNavigator.canPop()) {
          await currentNavigator.maybePop();
          return;
        }

        // At the root of the current tab's navigator.
        // Use maybePop to respect inner PopScopes (e.g., select mode in records).
        if (currentNavigator != null) {
          final bool handled = await currentNavigator.maybePop();
          if (handled) return;
        }

        if (_currentIndex != 0) {
          // If we're at the root of a non-Home tab, navigate to Home
          setState(() {
            _currentIndex = 0;
          });
        } else {
          // We're at the root of Home tab - exit the app
          SystemNavigator.pop();
        }
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: ServiceConfig.walletsEnabledNotifier,
        builder: (context, walletsEnabled, _) {
          return ValueListenableBuilder<bool>(
            valueListenable: ServiceConfig.budgetsEnabledNotifier,
            builder: (context, budgetsEnabled, _) {
              // Defensively reset to the Home tab if the currently selected
              // tab no longer exists after a feature is disabled.
              if ((!walletsEnabled && _currentIndex == 1) ||
                  (!budgetsEnabled && _currentIndex == 3)) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(() => _currentIndex = 0);
                });
              }

              final List<TabDestination> destinations =
                  _bottomBarDestinations(walletsEnabled, budgetsEnabled);
              // Rebuilt on every settings change (see _listenToNavBarSettings).
              final bool floatingBar =
                  ServiceConfig.floatingBottomBarNotifier.value;
              final FloatingBarLabels labelsMode =
                  FloatingBarLabels.fromIndex(
                    ServiceConfig.bottomBarLabelsModeNotifier.value,
                  );

              if (!floatingBar) {
                return Scaffold(
                  // The classic bar already reserves its own space, so pages
                  // get no bottom clearance to add on top of it.
                  body: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(padding: MediaQuery.of(context).padding.copyWith(bottom: 0)),
                    child: SafeArea(
                      // In landscape the system navigation bar (3-button mode)
                      // sits on the side of the screen. Pad horizontally so
                      // body content never extends behind it.
                      top: false,
                      bottom: false,
                      child: _buildTabStack(),
                    ),
                  ),
                  bottomNavigationBar: ClassicNavigationBar(
                    destinations: destinations,
                    selectedIndex: _visualIndex(
                      _currentIndex,
                      walletsEnabled,
                      budgetsEnabled,
                    ),
                    onSelected: (visualIndex) => _selectDestination(
                      visualIndex,
                      walletsEnabled,
                      budgetsEnabled,
                    ),
                    theme: themeData,
                  ),
                );
              }

              return Scaffold(
                body: ValueListenableBuilder<bool>(
                  valueListenable: _barCompact,
                  builder: (context, scrolledDown, _) =>
                      ValueListenableBuilder<bool>(
                        valueListenable: _barHidden,
                        builder: (context, hidden, _) =>
                            FloatingBottomNavigationBar(
                              controller: _bottomBarController,
                              body: _buildTabStack(),
                              destinations: destinations,
                              selectedIndex: _visualIndex(
                                _currentIndex,
                                walletsEnabled,
                                budgetsEnabled,
                              ),
                              onSelected: (visualIndex) => _selectDestination(
                                visualIndex,
                                walletsEnabled,
                                budgetsEnabled,
                              ),
                              onLongPressed: _openBottomBarPlayground,
                              onScroll: _handleShellScroll,
                              compact: labelsMode.hidesLabels(
                                scrolledDown: scrolledDown,
                              ),
                              insetHidden: hidden,
                              tuning: _barTuning,
                              theme: themeData,
                              hapticsEnabled: ServiceConfig
                                  .navigationBarHapticsEnabledNotifier
                                  .value,
                            ),
                      ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// The navigator of the tab the user is looking at.
  NavigatorState? get _currentNavigator {
    final GlobalKey<NavigatorState> key = switch (_currentIndex) {
      1 => _walletsNavigatorKey,
      2 => _categoriesNavigatorKey,
      3 => _budgetsNavigatorKey,
      4 => _settingsNavigatorKey,
      _ => _homeNavigatorKey,
    };
    return key.currentState;
  }

  /// The five tab navigators, kept alive so each tab keeps its scroll and
  /// navigation state. Only the current one is painted and ticked, and each one
  /// reports its route depth so the floating bar knows when to step aside.
  Widget _buildTabStack() {
    return Stack(
      children: <Widget>[
        _tab(0, _homeNavigatorKey, TabRecords(key: _tabRecordsKey)),
        _tab(1, _walletsNavigatorKey, WalletsTabPage(key: _tabWalletsKey)),
        _tab(2, _categoriesNavigatorKey, TabCategories(key: _tabCategoriesKey)),
        _tab(3, _budgetsNavigatorKey, BudgetsPage(key: _tabBudgetsKey)),
        _tab(4, _settingsNavigatorKey, TabSettings()),
      ],
    );
  }

  /// One tab of [_buildTabStack].
  Widget _tab(int index, GlobalKey<NavigatorState> navigatorKey, Widget page) {
    return Offstage(
      offstage: _currentIndex != index,
      child: TickerMode(
        enabled: _currentIndex == index,
        child: Navigator(
          key: navigatorKey,
          observers: <NavigatorObserver>[_tabRoutes[index]],
          onGenerateRoute: (settings) =>
              MaterialPageRoute(builder: (_) => page),
        ),
      ),
    );
  }

  /// Switches the visible tab, refreshes its data and expands the floating
  /// bar, so a freshly opened tab starts with its labels.
  Future<void> _selectDestination(
    int visualIndex,
    bool walletsEnabled,
    bool budgetsEnabled,
  ) async {
    setState(() {
      _currentIndex = _logicalIndex(
        visualIndex,
        walletsEnabled,
        budgetsEnabled,
      );
    });
    _setBarCompact(false);
    _updateBarVisibility();
    // refresh data whenever changing the tab
    if (_currentIndex == 0) {
      await _tabRecordsKey.currentState?.onTabChange();
    }
    if (_currentIndex == 1) {
      await _tabWalletsKey.currentState?.onTabChange();
    }
    if (_currentIndex == 2) {
      await _tabCategoriesKey.currentState?.onTabChange();
    }
    if (_currentIndex == 3) {
      await _tabBudgetsKey.currentState?.onTabChange();
    }
  }
}


