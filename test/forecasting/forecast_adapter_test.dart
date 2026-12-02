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
  });
}

String _key(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';
