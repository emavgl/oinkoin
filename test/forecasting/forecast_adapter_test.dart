import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final _food = Category('Food', color: Colors.red,
    categoryType: CategoryType.expense);

Record _expense(DateTime date, double value, {String? recurrenceId}) {
  return Record(-value, 'x', _food, date,
      timeZoneName: 'UTC', recurrencePatternId: recurrenceId);
}

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
  });

  group('chart bins match the drawn bars', () {
    // The forecast is aligned to the bars by bin start, so the two bin
    // enumerations must agree exactly.
    void expectSameBins(ForecastGranularity granularity, AggregationMethod method,
        DateTime from, DateTime to) {
      final config = ChartDateRangeConfig.create(method, from, to);
      final expected = <String>[];
      var cursor = config.start;
      while (!cursor.isAfter(config.end)) {
        expected.add(_key(cursor));
        cursor = config.advance(cursor);
      }
      final actual = buildForecastRanges(granularity, from, to)
          .map((r) => _key(r.start))
          .toList();
      expect(actual, expected, reason: '$granularity $from..$to');
    }

    test('day', () {
      expectSameBins(ForecastGranularity.day, AggregationMethod.DAY,
          DateTime(2026, 3, 2), DateTime(2026, 3, 8));
    });

    test('week', () {
      expectSameBins(ForecastGranularity.week, AggregationMethod.WEEK,
          DateTime(2026, 2, 1), DateTime(2026, 2, 28));
      expectSameBins(ForecastGranularity.week, AggregationMethod.WEEK,
          DateTime(2024, 2, 1), DateTime(2024, 2, 29));
    });

    test('month', () {
      expectSameBins(ForecastGranularity.month, AggregationMethod.MONTH,
          DateTime(2026, 4, 1), DateTime(2026, 9, 30));
    });

    test('year', () {
      expectSameBins(ForecastGranularity.year, AggregationMethod.YEAR,
          DateTime(2022, 1, 1), DateTime(2026, 12, 31));
    });
  });

  group('record conversion', () {
    test('drops transfers and zero-value records', () {
      final transfer = Record(-50, 't', _food, DateTime.utc(2026, 1, 2),
          timeZoneName: 'UTC', transferWalletId: 2);
      final records = <Record?>[
        _expense(DateTime.utc(2026, 1, 1), 10),
        Record(0, 'zero', _food, DateTime.utc(2026, 1, 3),
            timeZoneName: 'UTC'),
        transfer,
        null,
      ];
      final converted = toForecastRecords(records);
      expect(converted.length, 1);
      expect(converted.first.value, -10);
    });

    test('keeps the recurrence id', () {
      final converted = toForecastRecords([
        _expense(DateTime.utc(2026, 1, 1), 10, recurrenceId: 'r1'),
      ]);
      expect(converted.first.recurrenceId, 'r1');
      expect(converted.first.isRecurring, isTrue);
    });
  });

  group('per-tab history', () {
    // The income tab used to receive the whole history, so a window dominated
    // by expenses made the engine read the series as negative and forecast
    // nothing at all for income.
    final income = Category('Salary',
        color: Colors.green, categoryType: CategoryType.income);

    Record incomeRecord(DateTime day, double value) =>
        Record(value, 'salary', income, DateTime.utc(day.year, day.month, day.day),
            timeZoneName: 'UTC');

    test('a mixed history needs the tab filter', () {
      // ~11% income records: enough for the engine to see a genuinely mixed
      // series, which is what the real history looks like.
      final mixedHistory = [
        for (var i = 0; i < 300; i += 3)
          _expense(DateTime.utc(2025, 1, 1).add(Duration(days: i)), 30),
        for (var m = 1; m <= 12; m++)
          incomeRecord(DateTime.utc(2025, m, 5), 2500),
      ];
      final visible = [
        incomeRecord(DateTime.utc(2026, 1, 5), 2500),
        incomeRecord(DateTime.utc(2026, 2, 5), 2500),
      ];

      final withoutFilter = forecastStatisticsChart(
        records: visible,
        history: mixedHistory,
        aggregationMethod: AggregationMethod.MONTH,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 12, 31),
        now: DateTime(2026, 3, 15),
      );
      expect(withoutFilter.hasForecast, isFalse,
          reason: 'an expense-dominated window makes the income series look '
              'negative, which is exactly the bug this guards against');

      final withFilter = forecastStatisticsChart(
        records: visible,
        history: mixedHistory,
        aggregationMethod: AggregationMethod.MONTH,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 12, 31),
        now: DateTime(2026, 3, 15),
        include: (r) => r != null && r.category?.categoryType == CategoryType.income,
      );
      expect(withFilter.hasForecast, isTrue);
      expect(withFilter.sign, 1);
      final december = withFilter.bins.last;
      expect(december.start.month, 12);
      expect(december.total, closeTo(2500, 300));
    });
  });

  group('end to end', () {
    test('a flat spender gets the expected estimate for the rest of the month',
        () {
      final records = <Record?>[];
      var day = DateTime(2026, 1, 1);
      while (!day.isAfter(DateTime(2026, 6, 30))) {
        records.add(_expense(day, 10));
        day = DateTime(day.year, day.month, day.day + 1);
      }

      final result = forecastStatisticsChart(
        records: records
            .where((r) => r!.dateTime.month == 6 && r.dateTime.year == 2026)
            .toList(),
        history: records
            .where((r) => r!.dateTime.isBefore(DateTime(2026, 6, 1)))
            .toList(),
        aggregationMethod: AggregationMethod.WEEK,
        from: DateTime(2026, 6, 1),
        to: DateTime(2026, 6, 30),
        now: DateTime(2026, 6, 20),
      );

      expect(result.hasForecast, isTrue);
      // 10 per day for the 10 remaining days of June.
      expect(result.projectedTotal, closeTo(300, 5));
    });

    test('opposite-sign refunds are excluded as forecast noise', () {
      final history = <Record?>[];
      var day = DateTime(2026, 1, 1);
      while (!day.isAfter(DateTime(2026, 5, 31))) {
        history.add(_expense(day, 10));
        // One refund every three days: a large enough share that it used to
        // make the series mixed and disable the forecast.
        if (day.day % 3 == 0) {
          history.add(Record(50, 'refund', _food, DateTime.utc(day.year, day.month, day.day),
              timeZoneName: 'UTC'));
        }
        day = DateTime(day.year, day.month, day.day + 1);
      }
      final visible = <Record?>[];
      day = DateTime(2026, 6, 1);
      while (!day.isAfter(DateTime(2026, 6, 20))) {
        visible.add(_expense(day, 10));
        if (day.day % 3 == 0) {
          visible.add(Record(50, 'refund', _food, DateTime.utc(day.year, day.month, day.day),
              timeZoneName: 'UTC'));
        }
        day = DateTime(day.year, day.month, day.day + 1);
      }

      final result = forecastStatisticsChart(
        records: visible,
        history: history,
        aggregationMethod: AggregationMethod.WEEK,
        from: DateTime(2026, 6, 1),
        to: DateTime(2026, 6, 30),
        now: DateTime(2026, 6, 20),
        include: (r) => r != null && r.category?.categoryType == CategoryType.expense,
      );

      expect(result.disabledReason, isNot(ForecastDisabledReason.mixedSigns));
      expect(result.hasForecast, isTrue);
      expect(result.sign, -1);
      // Refunds excluded: the remaining June days still project at 10/day.
      expect(result.projectedTotal, closeTo(300, 5));
    });
  });
}

String _key(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
