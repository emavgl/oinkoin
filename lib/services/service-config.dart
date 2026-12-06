import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'database/database-interface.dart';
import 'database/sqlite-database.dart';
import '../settings/constants/preferences-keys.dart';
import '../settings/preferences-utils.dart';

class ServiceConfig {
  /// ServiceConfig is a class that contains all the services
  /// used in different parts of the applications.

  static final DatabaseInterface database = SqliteDatabase.instance;

  /// Whether the Pro features are unlocked. Oinkoin is currently free for
  /// everyone, so this defaults to `true` and nothing turns it off. The gates
  /// that read it are kept in place so paid features can be restored by giving
  /// this flag real logic again (see `main.dart` for the startup hook).
  static bool isPremium = true;

  /// Mirrors [isPremium] for widgets that need to rebuild when it changes
  /// (the paywall used to listen to it). Nothing listens while the app is
  /// free; kept as the hook a future purchase service plugs into.
  static final ValueNotifier<bool> premiumNotifier = ValueNotifier(true);
  static SharedPreferences? sharedPreferences;
  static String localTimezone = "Europe/London"; // set in main

  static String? packageName; // set in main.dart
  static String? version; // set in main.dart
  static Locale? currencyLocale; // set in main.dart
  static NumberFormat? currencyNumberFormat; // set in main.dart
  static NumberFormat? currencyNumberFormatWithoutGrouping; // set in main.dart

  /// Cache of per-currency [NumberFormat] instances keyed by decimal digit
  /// count. Populated lazily by [formatCurrencyAmount], cleared whenever the
  /// global format is invalidated.
  static final Map<int, NumberFormat> perCurrencyNumberFormatCache = {};

  /// Notifies consumers (e.g. the shell bottom navigation) when the
  /// "Use wallets" preference changes, so wallet UI can appear/disappear
  /// without an app restart.
  static final ValueNotifier<bool> walletsEnabledNotifier = ValueNotifier(true);
  static final ValueNotifier<bool> budgetsEnabledNotifier = ValueNotifier(true);

  static bool get walletsEnabled =>
      sharedPreferences?.getBool(PreferencesKeys.walletsEnabled) ?? true;

  static bool get budgetsEnabled =>
      sharedPreferences?.getBool(PreferencesKeys.budgetsEnabled) ?? true;

  static bool get showWalletBarOnHomepage =>
      sharedPreferences?.getBool(PreferencesKeys.showWalletBarOnHomepage) ??
      true;

  static Future<void> setWalletsEnabled(bool value) async {
    final prefs = sharedPreferences;
    if (prefs != null) {
      await prefs.setBool(PreferencesKeys.walletsEnabled, value);
    }
    walletsEnabledNotifier.value = value;
    if (!value) {
      await _clearBudgetWalletFilters();
    }
  }

  static Future<void> _clearBudgetWalletFilters() async {
    final budgets = await database.getBudgets();
    for (final budget in budgets) {
      if (budget.id == null || budget.walletIds.isEmpty) continue;
      budget.walletIds = [];
      await database.updateBudget(budget);
    }
  }

  static void setBudgetsEnabled(bool value) {
    sharedPreferences?.setBool(PreferencesKeys.budgetsEnabled, value);
    budgetsEnabledNotifier.value = value;
  }

  /// Syncs [walletsEnabledNotifier] with the persisted "Use wallets"
  /// preference. Call once during startup, after [sharedPreferences] has been
  /// loaded, so the Wallets tab respects the saved state instead of the
  /// hard-coded default (`true`).
  static void initWalletsEnabled() {
    walletsEnabledNotifier.value = walletsEnabled;
  }

  static void initBudgetsEnabled() {
    budgetsEnabledNotifier.value = budgetsEnabled;
  }

  /// Updates the premium state and notifies [premiumNotifier] listeners.
  ///
  /// Nothing calls this while Oinkoin is free for everyone: it is kept next to
  /// [premiumNotifier] as the entry point a purchase service would use again.
  static void setPremium(bool value) {
    if (isPremium == value && premiumNotifier.value == value) return;
    isPremium = value;
    premiumNotifier.value = value;
  }

  /// Notifies consumers (e.g. the customization page) when the
  /// "Show homepage image" preference changes, so the monthly banner entry
  /// can be enabled/disabled without rebuilding the whole page.
  static final ValueNotifier<bool> showHomepageImageNotifier = ValueNotifier(
    true,
  );

  static bool get showHomepageImage =>
      sharedPreferences?.getBool(PreferencesKeys.showHomepageImage) ?? true;

  static final ValueNotifier<bool> navigationBarHapticsEnabledNotifier =
      ValueNotifier(true);

  static bool get navigationBarHapticsEnabled =>
      sharedPreferences?.getBool(PreferencesKeys.enableNavigationBarHaptics) ??
      true;

  static void setNavigationBarHapticsEnabled(bool value) {
    sharedPreferences?.setBool(
      PreferencesKeys.enableNavigationBarHaptics,
      value,
    );
    navigationBarHapticsEnabledNotifier.value = value;
  }

  static void initNavigationBarHapticsEnabled() {
    navigationBarHapticsEnabledNotifier.value = navigationBarHapticsEnabled;
  }

  /// Whether the bottom navigation bar floats over the pages, or is the
  /// classic Material navigation bar docked below them.
  static final ValueNotifier<bool> floatingBottomBarNotifier =
      ValueNotifier<bool>(true);

  static bool get floatingBottomBar =>
      sharedPreferences?.getBool(PreferencesKeys.enableFloatingBottomBar) ??
      true;

  static void setFloatingBottomBar(bool value) {
    sharedPreferences?.setBool(PreferencesKeys.enableFloatingBottomBar, value);
    floatingBottomBarNotifier.value = value;
  }

  static void initFloatingBottomBar() {
    floatingBottomBarNotifier.value = floatingBottomBar;
  }

  /// When the floating bar hides its labels: 0 automatic (follows the scroll
  /// direction), 1 always shown, 2 always hidden.
  static final ValueNotifier<int> bottomBarLabelsModeNotifier =
      ValueNotifier<int>(0);

  static int get bottomBarLabelsMode =>
      sharedPreferences?.getInt(PreferencesKeys.bottomBarLabelsMode) ?? 0;

  static void setBottomBarLabelsMode(int value) {
    sharedPreferences?.setInt(PreferencesKeys.bottomBarLabelsMode, value);
    bottomBarLabelsModeNotifier.value = value;
  }

  static void initBottomBarLabelsMode() {
    bottomBarLabelsModeNotifier.value = bottomBarLabelsMode;
  }

  /// Bumped whenever one of the floating bar's shape preferences changes, so
  /// listeners can rebuild without tracking four notifiers.
  static final ValueNotifier<int> bottomBarStyleNotifier = ValueNotifier<int>(
    0,
  );

  static int get bottomBarBlur =>
      PreferencesUtils.getOrDefault<int>(
        sharedPreferences!,
        PreferencesKeys.bottomBarBlur,
      )!;

  static int get bottomBarFillOpacity =>
      PreferencesUtils.getOrDefault<int>(
        sharedPreferences!,
        PreferencesKeys.bottomBarFillOpacity,
      )!;

  static int get bottomBarRadius =>
      PreferencesUtils.getOrDefault<int>(
        sharedPreferences!,
        PreferencesKeys.bottomBarRadius,
      )!;

  static int get bottomBarEdgeMargin =>
      PreferencesUtils.getOrDefault<int>(
        sharedPreferences!,
        PreferencesKeys.bottomBarEdgeMargin,
      )!;

  static void setBottomBarBlur(int value) {
    sharedPreferences?.setInt(PreferencesKeys.bottomBarBlur, value);
    bottomBarStyleNotifier.value++;
  }

  static void setBottomBarFillOpacity(int value) {
    sharedPreferences?.setInt(PreferencesKeys.bottomBarFillOpacity, value);
    bottomBarStyleNotifier.value++;
  }

  static void setBottomBarRadius(int value) {
    sharedPreferences?.setInt(PreferencesKeys.bottomBarRadius, value);
    bottomBarStyleNotifier.value++;
  }

  static void setBottomBarEdgeMargin(int value) {
    sharedPreferences?.setInt(PreferencesKeys.bottomBarEdgeMargin, value);
    bottomBarStyleNotifier.value++;
  }

  static void setShowHomepageImage(bool value) {
    sharedPreferences?.setBool(PreferencesKeys.showHomepageImage, value);
    showHomepageImageNotifier.value = value;
  }

  /// Syncs [showHomepageImageNotifier] with the persisted "Show homepage
  /// image" preference. Call once during startup, after [sharedPreferences]
  /// has been loaded.
  static void initShowHomepageImage() {
    showHomepageImageNotifier.value = showHomepageImage;
  }

  /// Whether the privacy feature is armed: the eye button is shown and
  /// tapping amounts hides them. The switch in settings controls this;
  /// it never hides anything by itself.
  static final ValueNotifier<bool> privacyModeEnabledNotifier =
      ValueNotifier(false);

  static bool get privacyModeEnabled =>
      sharedPreferences?.getBool(PreferencesKeys.privacyMode) ?? false;

  static void setPrivacyModeEnabled(bool value) {
    sharedPreferences?.setBool(PreferencesKeys.privacyMode, value);
    privacyModeEnabledNotifier.value = value;
    if (!value) {
      // Disarming reveals everything and clears the hidden state.
      setPrivacyModeHidden(false);
    }
  }

  /// Whether amounts are currently hidden. Only meaningful while the
  /// feature is armed; hide requests made while disarmed are ignored so
  /// re-arming always starts from visible amounts.
  static final ValueNotifier<bool> privacyModeHiddenNotifier =
      ValueNotifier(false);

  static bool get privacyModeHidden =>
      sharedPreferences?.getBool(PreferencesKeys.privacyModeHidden) ?? false;

  static void setPrivacyModeHidden(bool value) {
    if (value && !privacyModeEnabled) return;
    sharedPreferences?.setBool(PreferencesKeys.privacyModeHidden, value);
    privacyModeHiddenNotifier.value = value;
  }

  static bool get privacyModeOnStart =>
      sharedPreferences?.getBool(PreferencesKeys.privacyModeOnStart) ?? false;

  static void setPrivacyModeOnStart(bool value) {
    sharedPreferences?.setBool(PreferencesKeys.privacyModeOnStart, value);
  }

  /// Syncs both privacy notifiers with the persisted preferences. When
  /// "start with privacy mode on" is enabled, amounts start hidden (the
  /// persisted hidden state is aligned). A disarmed feature always starts
  /// visible. Call once during startup, after [sharedPreferences] has been
  /// loaded.
  static void initPrivacyMode() {
    final enabled = privacyModeEnabled;
    privacyModeEnabledNotifier.value = enabled;
    final hidden = enabled && (privacyModeOnStart || privacyModeHidden);
    sharedPreferences?.setBool(PreferencesKeys.privacyModeHidden, hidden);
    privacyModeHiddenNotifier.value = hidden;
  }
}
