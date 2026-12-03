import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/unified-balance-card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final _food = Category('Food', color: Colors.red, categoryType: CategoryType.expense);

Record _expense(DateTime day, double value) => Record(-value, 'x', _food,
    DateTime.utc(day.year, day.month, day.day), timeZoneName: 'UTC');

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  testWidgets('a selected week reaches the card, estimate included',
      (tester) async {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, 1);
    final to = DateTime(now.year, now.month + 1, 0);
    final history = <Record>[];
    // A year of daily spending before the displayed month.
    var day = DateTime(now.year - 1, now.month, 1);
    while (day.isBefore(from)) {
      history.add(_expense(day, 20));
      day = day.add(const Duration(days: 1));
    }
    // The displayed month has a couple of records; the selected week does not.
    final visible = <Record>[
      _expense(from, 30),
      _expense(from.add(const Duration(days: 1)), 30),
    ];

    // The last week of the month, entirely in the future: no records at all.
    final futureWeek = DateTime(now.year, now.month, 22);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: UnifiedBalanceCard(
            from,
            to,
            visible,
            AggregationMethod.WEEK,
            selectedDate: futureWeek,
            forecastHistory: history,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final card = tester.widget<OverviewCard>(find.byType(OverviewCard));
    expect(card.selectedAmount, isNotNull,
        reason: 'the card cannot tell a selection from the whole period');
    expect(card.selectedForecast, isNotNull,
        reason: 'the selected week has an estimate that never reached the card');
    // Nothing recorded there: the estimate is the number, not zero.
    expect(find.byType(ForecastSwatch), findsOneWidget);
    // And the period's statistics do not vanish: they describe the period, as on
    // the other tabs.
    expect(find.textContaining('Average of'), findsOneWidget);
    expect(find.textContaining('Median of'), findsOneWidget);
  });
}
