import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final _food = Category('Food',
    color: Colors.red, categoryType: CategoryType.expense);

Record _expense(DateTime day, double value) => Record(
    -value,
    'x',
    _food,
    DateTime.utc(day.year, day.month, day.day),
    timeZoneName: 'UTC');

/// A week bin of the statistics chart is a *month* week: 1-7, 8-14, 15-21,
/// 22-28, 29-end. December 2026 starts on a Tuesday, which is exactly the case
/// where a calendar week and the bin disagree — the calendar week of
/// 1 December 2026 starts on 30 November.
void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
  });

  test('30 November lands in the November bin, not in the December one', () {
    expect(truncateDateTime(DateTime(2026, 11, 30), AggregationMethod.WEEK),
        DateTime(2026, 11, 29));
    expect(truncateDateTime(DateTime(2026, 12, 1), AggregationMethod.WEEK),
        DateTime(2026, 12, 1));
    expect(truncateDateTime(DateTime(2026, 12, 7), AggregationMethod.WEEK),
        DateTime(2026, 12, 1));
    expect(truncateDateTime(DateTime(2026, 12, 8), AggregationMethod.WEEK),
        DateTime(2026, 12, 8));
  });

  test('the chart bar of 1-7 December holds only 1-7 December', () {
    final records = <Record>[
      _expense(DateTime(2026, 11, 30), 100), // must not appear
      _expense(DateTime(2026, 12, 1), 10),
      _expense(DateTime(2026, 12, 7), 1),
      _expense(DateTime(2026, 12, 8), 2),
    ];
    final aggregated =
        aggregateRecordsByDate(records, AggregationMethod.WEEK);
    final first =
        aggregated.firstWhere((r) => r.time == DateTime(2026, 12, 1));
    expect(first.value.abs(), 11); // 10 + 1, without the November record
  });

  test('the forecast bins use the same boundaries as the chart', () {
    final records = <Record>[
      _expense(DateTime(2026, 11, 30), 100),
      _expense(DateTime(2026, 12, 1), 10),
      _expense(DateTime(2026, 12, 7), 1),
    ];
    final forecast = forecastStatisticsChart(
      records: records,
      aggregationMethod: AggregationMethod.WEEK,
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 31),
      now: DateTime(2026, 12, 8),
    );
    final first = forecast.bins.first;
    expect(first.start, DateTime(2026, 12, 1));
    expect(first.endExclusive, DateTime(2026, 12, 8));
    // 10 + 1 observed: the 30 November amount is not in this bin.
    expect(first.observed, 11);
  });
}
