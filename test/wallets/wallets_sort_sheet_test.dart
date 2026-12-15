import 'package:flutter/material.dart';
import 'package:flutter_floating_bottom_bar/flutter_floating_bottom_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/components/floating-bar/floating-bar-body.dart';
import 'package:piggybank/components/floating-bar/floating-bar-items.dart';
import 'package:piggybank/components/floating-bar/floating-bar-tuning.dart';
import 'package:piggybank/components/tab-route-tracker.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/wallets/wallets-tab-page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import '../helpers/test_database.dart';

/// Hosts one tab like the shell does, with the floating bar stepping aside
/// for modal bottom sheets opened on the tab's navigator.
class _TabHarness extends StatefulWidget {
  const _TabHarness({required this.controller});

  final BottomBarController controller;

  @override
  State<_TabHarness> createState() => _TabHarnessState();
}

class _TabHarnessState extends State<_TabHarness> {
  late final TabRouteTracker _tracker = TabRouteTracker(_onRoutesChanged);
  final ValueNotifier<bool> _hidden = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _hidden.dispose();
    super.dispose();
  }

  void _onRoutesChanged() {
    final bool hide = _tracker.hasModalSheet;
    if (_hidden.value != hide) _hidden.value = hide;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_tracker.hasModalSheet) {
        widget.controller.hide();
      } else {
        widget.controller.show();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: BottomBar(
        controller: widget.controller,
        layout: floatingBarLayout(FloatingBarTuning.oneUiMatte),
        theme: floatingBarThemeData(
          theme: theme,
          tuning: FloatingBarTuning.oneUiMatte,
        ),
        scrollBehavior: const BottomBarScrollBehavior(hideOnScroll: false),
        showIcon: false,
        body: ValueListenableBuilder<bool>(
          valueListenable: _hidden,
          builder: (context, hidden, _) => FloatingBarBodyInset(
            hidden: hidden,
            child: Navigator(
              observers: <NavigatorObserver>[_tracker],
              onGenerateRoute: (_) =>
                  MaterialPageRoute(builder: (_) => WalletsTabPage()),
            ),
          ),
        ),
        child: floatingBarItems(
          compact: false,
          tuning: FloatingBarTuning.oneUiMatte,
          colorScheme: theme.colorScheme,
          selectedIndex: 1,
          onSelected: (_) {},
          children: const [
            BottomBarItem(label: Text('Home'), icon: Icon(Icons.home)),
            BottomBarItem(label: Text('Wallets'), icon: Icon(Icons.wallet)),
          ],
        ),
      ),
    );
  }
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'Europe/Vienna';
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    await TestDatabaseHelper.setupTestDatabase();
    await ProfileService.instance.initialize();
  });

  Future<void> settle(WidgetTester tester, {int rounds = 40}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('the floating bar steps aside while the sort sheet is open', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600 * 3, 850 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final theme = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color.fromARGB(255, 255, 214, 91),
      ),
      useMaterial3: true,
    );
    final controller = BottomBarController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: _TabHarness(controller: controller),
      ),
    );
    await settle(tester);
    expect(controller.isVisible, isTrue);

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    expect(
      controller.isVisible,
      isFalse,
      reason: 'the bar must animate away while the sheet is open',
    );
    expect(
      find.byType(BottomBarItems).hitTestable(),
      findsNothing,
      reason: 'the bar must not be tappable over the sheet',
    );

    final apply = find.widgetWithText(ElevatedButton, 'Apply');
    expect(apply.hitTestable(), findsOneWidget);
    await tester.tap(apply);
    await tester.pump();
    expect(
      controller.isVisible,
      isFalse,
      reason: 'the bar waits for the sheet closing animation to finish',
    );

    await tester.pumpAndSettle();
    expect(find.text('Apply'), findsNothing);
    expect(controller.isVisible, isTrue);
  });
}
