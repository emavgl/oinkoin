import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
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

  testWidgets('a bar with only an estimate keeps the card visible',
      (tester) async {
    final from = DateTime(2026, 12, 1);
    final to = DateTime(2026, 12, 31);
    // The balance card filters its records to the selected period, so a bar that
    // is entirely in the future arrives here with no records at all.
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OverviewCard(
          from,
          to,
          const [],
          AggregationMethod.WEEK,
          isBalance: true,
          selectedAmount: 0,
          selectedDate: from,
          selectedForecast: 250,
          selectedRecords: const [],
        ),
      ),
    ));

    expect(tester.takeException(), isNull);
    expect(find.byType(OverviewCard), findsOneWidget);
    // The estimate becomes the big number, written the same way as the small
    // line — swatch, then "Forecast: amount" — so the two read alike.
    expect(find.byType(ForecastSwatch), findsOneWidget);
    expect(find.textContaining('Forecast'), findsOneWidget);
    expect(find.textContaining('250'), findsOneWidget);
    // Nothing recorded: no "Average of 0" / "Median of 0" invented for it.
    expect(find.textContaining('Average of'), findsNothing);
    expect(find.textContaining('Median of'), findsNothing);
  });

  testWidgets('and a card with neither records nor projection stays hidden',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OverviewCard(
          DateTime(2026, 12, 1),
          DateTime(2026, 12, 31),
          const [],
          AggregationMethod.WEEK,
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.byType(Card), findsNothing);
    expect(find.textContaining('Forecast'), findsNothing);
  });

  testWidgets('records still show their statistics', (tester) async {
    final from = DateTime(2026, 12, 1);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: OverviewCard(
          from,
          DateTime(2026, 12, 31),
          [_expense(DateTime(2026, 12, 1), 40)],
          AggregationMethod.WEEK,
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Average of'), findsOneWidget);
  });
}
