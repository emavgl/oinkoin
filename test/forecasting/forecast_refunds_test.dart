import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final food = Category('Food', categoryType: CategoryType.expense);

Record expense(DateTime day, double value, {String? id, String? refundOf}) =>
    Record(
      -value,
      'x',
      food,
      DateTime.utc(day.year, day.month, day.day),
      id: id,
      refundOfRecordId: refundOf,
      timeZoneName: 'UTC',
    );

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    setNumberFormatCache();
  });

  test('forecast ignores refunds and the original they settle', () {
    final history = <Record?>[];
    for (var d = DateTime(2026, 1, 1);
        d.isBefore(DateTime(2026, 7, 1));
        d = DateTime(d.year, d.month, d.day + 1)) {
      history.add(expense(d, 10));
    }
    // Big expense and refund that would distort the fit if either counted.
    history.add(expense(DateTime(2026, 5, 10), 500, id: 'orig'));
    history.add(Record(
      500,
      'Refund',
      food,
      DateTime.utc(2026, 5, 11),
      id: 'ref',
      refundOfRecordId: 'orig',
      timeZoneName: 'UTC',
    ));

    final visible = <Record?>[
      for (var d = DateTime(2026, 6, 1);
          d.isBefore(DateTime(2026, 6, 21));
          d = DateTime(d.year, d.month, d.day + 1))
        expense(d, 10),
    ];

    final result = forecastStatisticsChart(
      records: visible,
      history: history,
      aggregationMethod: AggregationMethod.WEEK,
      from: DateTime(2026, 6, 1),
      to: DateTime(2026, 6, 30),
      now: DateTime(2026, 6, 20),
    );

    expect(result.hasForecast, isTrue);
    expect(result.sign, -1);
    expect(result.projectedTotal, closeTo(300, 5));
  });
}
