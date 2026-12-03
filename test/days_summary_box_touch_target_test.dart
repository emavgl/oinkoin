import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/records/components/days-summary-box-card.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

/// The "All accounts" selector on the homepage summary card must stay
/// comfortably tappable: its visual row is compact, but the interactive area
/// has to keep the 48dp minimum required by the Android guidelines and
/// WCAG 2.5.5 (Target Size).
void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'Europe/Vienna';
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
  });

  Widget buildSummary({required double textScale}) {
    return MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: SizedBox(
              height: 130,
              child: DaysSummaryBox(
                const [],
                walletLabel: 'All accounts',
                walletBalanceString: '0.00',
                walletBalance: 0,
                onWalletRowTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  for (final scale in [0.8, 1.0]) {
    testWidgets(
        'the wallet selector keeps a 48dp touch target at text scale $scale',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(buildSummary(textScale: scale));

      final target = find.byType(InkWell);
      expect(target, findsOneWidget);
      final size = tester.getSize(target);
      expect(size.height, greaterThanOrEqualTo(48.0));
      expect(size.width, greaterThanOrEqualTo(48.0));

      // The taller target must not overflow the fixed-height summary card.
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the wallet selector still opens the picker when tapped',
      (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 130,
            child: DaysSummaryBox(
              const [],
              walletLabel: 'All accounts',
              walletBalanceString: '0.00',
              walletBalance: 0,
              onWalletRowTap: () => tapped++,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('All accounts'));
    await tester.pump();

    expect(tapped, 1);
  });

  testWidgets('hiding the wallet row leaves the summary layout untouched',
      (tester) async {
    // Users who turn off "Show wallet bar on the homepage" (or disable
    // wallets) get the 75dp card without the header row. The touch-target
    // change must not apply there: no extra 48dp area and no layout shift.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 75,
            child: DaysSummaryBox(
              const [],
              walletLabel: 'All accounts',
              walletBalanceString: '0.00',
              walletBalance: 0,
              showWalletRow: false,
            ),
          ),
        ),
      ),
    );

    expect(find.text('All accounts'), findsNothing);
    expect(find.byType(InkWell), findsNothing);
    // The stats row still fills the card, as it did before the change.
    expect(tester.getSize(find.byType(Row)).height, 75.0 - 12.0);
    expect(tester.takeException(), isNull);
  });
}
