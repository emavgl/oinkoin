import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

ForecastBin _bin() => ForecastBin(
      start: DateTime(2026, 12, 1),
      endExclusive: DateTime(2027, 1, 1),
      observedUntilExclusive: DateTime(2026, 12, 3),
      observed: 100,
      forecast: 200,
      low: 150,
      high: 260,
      days: 31,
      daysObserved: 2,
      isFuture: false,
      isPartial: true,
    );

ForecastResult _result(double sign) => ForecastResult(
      granularity: ForecastGranularity.week,
      bins: [_bin()],
      sign: sign,
      method: ForecastMethod.prediction,
    );

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  Future<ForecastSwatch> swatchFor(WidgetTester tester,
      {required double sign, required bool isBalance}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OverviewCard(
          DateTime(2026, 12, 1),
          DateTime(2026, 12, 31),
          <Record?>[],
          AggregationMethod.WEEK,
          isBalance: isBalance,
          forecast: _result(sign),
          selectedAmount: 0,
          selectedDate: DateTime(2026, 12, 15),
          selectedForecast: 200,
          selectedRecords: const [],
        ),
      ),
    ));
    return tester.widget<ForecastSwatch>(find.byType(ForecastSwatch));
  }

  testWidgets('spending gets a red swatch, income green, balance neutral',
      (tester) async {
    // Colourised amounts are off by default; the swatch must still be coloured.
    // A tinted fill is the series hue at 45/255, the neutral one is at 28/255.
    final spending = await swatchFor(tester, sign: -1, isBalance: false);
    final income = await swatchFor(tester, sign: 1, isBalance: false);
    final balance = await swatchFor(tester, sign: 1, isBalance: true);

    expect(spending.fill.r, greaterThan(spending.fill.b), reason: 'red-dominant');
    expect(income.fill.g, greaterThan(income.fill.r), reason: 'green-dominant');
    expect(spending.fill.a, greaterThan(0.15));
    expect(balance.fill.a, lessThan(0.15), reason: 'a net balance has no hue');
  });
}
