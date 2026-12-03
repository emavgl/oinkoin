import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/balance-comparison-chart.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/unified-balance-card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final _salary = Category('Salary', color: Colors.green, categoryType: CategoryType.income);
final _food = Category('Food', color: Colors.red, categoryType: CategoryType.expense);

Record _income(DateTime day, double value) => Record(value, 'x', _salary,
    DateTime.utc(day.year, day.month, day.day), timeZoneName: 'UTC');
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

  testWidgets('the balance chart receives per-period forecast values',
      (tester) async {
    final now = DateTime.now();
    final from = DateTime(now.year, 1, 1);
    final to = DateTime(now.year, 12, 31);
    // A year and a bit of history, and spending through the current year up to
    // today: without this year's records the model correctly says "you spend
    // nothing", which would tell us nothing about the wiring.
    final history = <Record>[];
    var day = DateTime(from.year - 1, from.month, from.day);
    while (!day.isAfter(now)) {
      history.add(_expense(day, 20));
      if (day.day == 25) history.add(_income(day, 2000));
      day = day.add(const Duration(days: 1));
    }
    final visible =
        history.where((r) => !r.dateTime.isBefore(from)).toList(growable: false);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: UnifiedBalanceCard(
            from,
            to,
            visible,
            AggregationMethod.MONTH,
            forecastHistory: history
                .where((r) => r.dateTime.isBefore(from))
                .toList(growable: false),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final chart = tester.widget<BalanceComparisonChart>(
        find.byType(BalanceComparisonChart));
    final withEstimate =
        chart.data.values.where((d) => d.expensesForecast > 0).toList();
    expect(withEstimate, isNotEmpty,
        reason: 'no period received an expense estimate');
  });
}
