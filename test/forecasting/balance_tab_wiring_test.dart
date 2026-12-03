import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/balance-tab-page.dart';
import 'package:piggybank/statistics/statistics-page.dart';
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

  testWidgets('the balance tab is given the history the forecast needs',
      (tester) async {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, 1);
    final to = DateTime(now.year, now.month + 1, 0);
    final history = <Record>[];
    var day = DateTime(now.year - 1, now.month, 1);
    while (!day.isAfter(now)) {
      history.add(_expense(day, 20));
      day = day.add(const Duration(days: 1));
    }
    final visible =
        history.where((r) => !r.dateTime.isBefore(from)).toList(growable: false);

    await tester.pumpWidget(MaterialApp(
      home: StatisticsPage(
        from,
        to,
        visible,
        forecastHistory: history.where((r) => r.dateTime.isBefore(from)).toList(),
        showForecast: true,
      ),
    ));
    await tester.pumpAndSettle();

    // The third tab is built lazily: switch to it.
    await tester.tap(find.text('BALANCE'));
    await tester.pumpAndSettle();

    final balance = tester.widget<BalanceTabPage>(find.byType(BalanceTabPage));
    expect(balance.forecastHistory, isNotEmpty,
        reason: 'without the history the balance forecast has nothing to fit');
    expect(balance.showForecast, isTrue);
  });
}
