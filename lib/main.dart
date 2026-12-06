import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:piggybank/categories/categories-tab-page-view.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:piggybank/services/home-widget-service.dart';
import 'package:piggybank/services/locale-service.dart';
import 'package:piggybank/services/logger.dart';
import 'package:piggybank/services/backup-service.dart';
import 'package:piggybank/services/database/sqlite-database.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/shell.dart';
import 'package:piggybank/style.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:quick_actions/quick_actions.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import 'i18n.dart';

final logger = Logger.withContext("main");

Timer? _widgetRefreshDebounce;

/// Debounced home-widget refresh so rapid consecutive database writes
/// (e.g. a restore) coalesce into one update.
void _scheduleWidgetRefresh() {
  _widgetRefreshDebounce?.cancel();
  _widgetRefreshDebounce = Timer(
    const Duration(milliseconds: 600),
    () => HomeWidgetService.refreshAll(),
  );
}

/// Pending quick action that arrived before the navigator was ready.
String? _pendingQuickAction;

/// Initializes quick actions for the app home screen.
void _setupQuickActions() {
  const QuickActions quickActions = QuickActions();

  quickActions.initialize((shortcutType) {
    _pendingQuickAction = shortcutType;
    _handlePendingQuickAction();
  });

  quickActions.setShortcutItems(<ShortcutItem>[
    ShortcutItem(
      type: 'add_expense',
      localizedTitle: 'Add expense'.i18n,
      icon: 'ic_quick_add_expense',
    ),
    ShortcutItem(
      type: 'add_income',
      localizedTitle: 'Add income'.i18n,
      icon: 'ic_quick_add_income',
    ),
  ]);
}

/// Handles a pending quick action by navigating to the appropriate screen.
/// Refreshes the home tab after the record is saved and the user returns.
void _handlePendingQuickAction() {
  final action = _pendingQuickAction;
  if (action == null) return;

  final navigator = AppCore.navigatorKey.currentState;
  if (navigator == null) return;

  _pendingQuickAction = null;

  final int tabIndex = (action == 'add_expense') ? 0 : 1;
  navigator
      .push(
        MaterialPageRoute(
          builder: (_) => CategoryTabPageView(
            goToEditMovementPage: true,
            initialTabIndex: tabIndex,
          ),
        ),
      )
      .then((_) {
        // After the record is saved and the user returns to Shell, refresh home tab
        ShellState.instance?.refreshHomeTab();
      });
}

/// Forwards errors that would otherwise be invisible to the app log (the
/// Logs page only shows what is explicitly passed to [globalTalker]).
///
/// Nothing is suppressed or rethrown: the previous/default handlers still run,
/// so console output and crash reporting behave exactly as before. Messages are
/// written with [Logger.error], which does not raise a `TalkerException` and
/// therefore does not add a snackbar to the UI.
void _installErrorLogging() {
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    logger.error(
      'Uncaught Flutter error: ${details.exceptionAsString()}\n'
      '${details.stack ?? ''}',
    );
    if (previousOnError != null) {
      previousOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    logger.error('Uncaught asynchronous error: $error\n$stack');
    // Keep the default handling (debug console, crash reporting).
    return false;
  };
}

main() async {
  DartPluginRegistrant.ensureInitialized();
  WidgetsFlutterBinding.ensureInitialized();
  _installErrorLogging();

  logger.info('App initialization started');

  try {
    tz_data.initializeTimeZones();

    // Get the IANA timezone name (e.g. "Europe/Vienna").
    // DateTime.now().timeZoneName returns abbreviations like "CEST" on some
    // Linux distributions, which the timezone package cannot resolve.
    // FlutterTimezone.getLocalTimezone() returns the proper IANA name on
    // all supported platforms.
    try {
      final timezoneInfo = await FlutterTimezone.getLocalTimezone();
      ServiceConfig.localTimezone = timezoneInfo.identifier;
    } catch (_) {
      // Fallback for platforms where flutter_timezone does not work.
      // On Linux, try to read /etc/timezone which contains the IANA name.
      if (Platform.isLinux) {
        try {
          final tzFile = File('/etc/timezone');
          if (await tzFile.exists()) {
            final contents = await tzFile.readAsString();
            ServiceConfig.localTimezone = contents.trim();
          }
        } catch (_) {}
      }
    }
    logger.info('Timezone initialized: ${ServiceConfig.localTimezone}');

    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    ServiceConfig.packageName = packageInfo.packageName;
    ServiceConfig.version = packageInfo.version;

    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    // Oinkoin is free for everyone: everything runs unlocked (see
    // ServiceConfig.isPremium). When paid features come back, resolve the
    // entitlement here from PremiumLicenseStore and the store.

    logger.info(
      'Package: ${ServiceConfig.packageName} v${ServiceConfig.version} (Premium: ${ServiceConfig.isPremium})',
    );
    ServiceConfig.initWalletsEnabled();
    ServiceConfig.initBudgetsEnabled();
    ServiceConfig.initShowHomepageImage();
    ServiceConfig.initNavigationBarHapticsEnabled();
    ServiceConfig.initFloatingBottomBar();
    ServiceConfig.initBottomBarLabelsMode();
    ServiceConfig.initPrivacyMode();
    // Keep the automatic database copy fresh: every database write
    // schedules a best-effort snapshot (only when the switch is on).
    // Also refresh home widgets (debounced) so they track new entries.
    SqliteDatabase.onDatabaseChanged = () {
      BackupService.scheduleDatabaseCopy();
      _scheduleWidgetRefresh();
    };
    await MyI18n.loadTranslations();
    await ProfileService.instance.initialize();

    // Display mode is only available on Android
    if (Platform.isAndroid) {
      await FlutterDisplayMode.setHighRefreshRate();
      logger.debug('High refresh rate enabled (Android)');
    }

    final languageLocale = LocaleService.resolveLanguageLocale();
    final currencyLocale = LocaleService.resolveCurrencyLocale();
    LocaleService.setCurrencyLocale(currencyLocale);
    logger.info(
      'Locale configured: language=$languageLocale, currency=$currencyLocale',
    );

    final lightTheme = await MaterialThemeInstance.getLightTheme();
    final darkTheme = await MaterialThemeInstance.getDarkTheme();
    final themeMode = await MaterialThemeInstance.getThemeMode();
    logger.info('Theme loaded: $themeMode');

    // Initialize quick actions after translations are loaded
    _setupQuickActions();

    logger.info('App initialization completed successfully');

    runApp(
      TalkerWrapper(
        talker: globalTalker,
        child: MyApp(
          languageLocale: languageLocale,
          lightTheme: lightTheme,
          darkTheme: darkTheme,
          themeMode: themeMode,
        ),
      ),
    );

    // Handle any pending quick action that arrived before navigation was ready
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handlePendingQuickAction();
    });
  } catch (e, st) {
    logger.handle(e, st, 'Critical error during app initialization');
    rethrow;
  }
}

class MyApp extends StatefulWidget {
  final Locale languageLocale;
  final ThemeData lightTheme;
  final ThemeData darkTheme;
  final ThemeMode themeMode;

  MyApp({
    required this.languageLocale,
    required this.lightTheme,
    required this.darkTheme,
    required this.themeMode,
  });

  /// Reloads the theme from SharedPreferences without restarting the app.
  static Future<void> reloadTheme() async {
    MaterialThemeInstance.lightTheme = null;
    MaterialThemeInstance.darkTheme = null;
    final light = await MaterialThemeInstance.getLightTheme();
    final dark = await MaterialThemeInstance.getDarkTheme();
    final mode = await MaterialThemeInstance.getThemeMode();
    _MyAppState._instance?._applyNewTheme(light, dark, mode);
  }

  /// Reloads the app locale from SharedPreferences without restarting the app.
  static void reloadLocale() {
    final locale = LocaleService.resolveLanguageLocale();
    _MyAppState._instance?._applyNewLocale(locale);
  }

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static _MyAppState? _instance;

  late ThemeData _lightTheme;
  late ThemeData _darkTheme;
  late ThemeMode _themeMode;

  @override
  void initState() {
    super.initState();
    _instance = this;
    _lightTheme = widget.lightTheme;
    _darkTheme = widget.darkTheme;
    _themeMode = widget.themeMode;
  }

  @override
  void dispose() {
    if (_instance == this) _instance = null;
    super.dispose();
  }

  void _applyNewTheme(ThemeData light, ThemeData dark, ThemeMode mode) {
    setState(() {
      _lightTheme = light;
      _darkTheme = dark;
      _themeMode = mode;
    });
  }

  Future<void> _applyNewLocale(Locale locale) async {
    // I18n.define is the only context-free API for setting the locale at runtime.
    // I18n.of(context) cannot be used here because _MyAppState's context is the
    // parent of the I18n widget, not a descendant.
    // ignore: invalid_use_of_visible_for_testing_member
    I18n.define(locale);
    // Rebuild the themes so the CJK font fallback matches the new locale.
    MaterialThemeInstance.lightTheme = null;
    MaterialThemeInstance.darkTheme = null;
    final light = await MaterialThemeInstance.getLightTheme();
    final dark = await MaterialThemeInstance.getDarkTheme();
    _applyNewTheme(light, dark, _themeMode);
  }

  @override
  Widget build(BuildContext context) {
    return I18n(
      initialLocale: widget.languageLocale,
      supportedLocales: LocaleService.supportedLocales,
      localizationsDelegates: [
        DefaultMaterialLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        DefaultCupertinoLocalizations.delegate,
      ],
      child: AppCore(
        lightTheme: _lightTheme,
        darkTheme: _darkTheme,
        themeMode: _themeMode,
      ),
    );
  }
}

class AppCore extends StatelessWidget {
  /// Global navigator key used for quick actions navigation from outside the widget tree.
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  // Declare languageLocale as a final instance variable
  final ThemeData lightTheme;
  final ThemeData darkTheme;
  final ThemeMode themeMode;

  // Constructor to initialize the instance variables
  AppCore({
    required this.lightTheme,
    required this.darkTheme,
    required this.themeMode,
  });

  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: AppCore.navigatorKey,
      locale: I18n.locale,
      localizationsDelegates: I18n.localizationsDelegates,
      supportedLocales: I18n.supportedLocales,
      debugShowCheckedModeBanner: false,
      onNavigationNotification: _defaultOnNavigationNotification,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: themeMode,
      title: "Oinkoin",
      home: Shell(),
    );
  }
}

bool _defaultOnNavigationNotification(NavigationNotification _) {
  // https://github.com/flutter/flutter/issues/153672#issuecomment-2583262294
  switch (WidgetsBinding.instance.lifecycleState) {
    case null:
    case AppLifecycleState.detached:
    case AppLifecycleState.inactive:
      // Avoid updating the engine when the app isn't ready.
      return true;
    case AppLifecycleState.resumed:
    case AppLifecycleState.hidden:
    case AppLifecycleState.paused:
      SystemNavigator.setFrameworkHandlesBack(true);

      /// This must be `true` instead of `notification.canHandlePop`, otherwise application closes on back gesture.
      return true;
  }
}
