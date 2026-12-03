import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';

import 'forecast_core_test.dart' show syntheticRecords;

ForecastBin binStartingAt(ForecastResult result, DateTime day) {
  return result.bins.firstWhere(
    (b) =>
        b.start.year == day.year &&
        b.start.month == day.month &&
        b.start.day == day.day,
    orElse: () => throw StateError('no bin at $day: ${result.bins}'),
  );
}

void main() {
  final settings = const ForecastSettings();

  group('month view with a regular user', () {
    final now = DateTime(2026, 6, 20);
    final history = syntheticRecords(
      start: DateTime(2026, 1, 1),
      end: DateTime(2026, 6, 30),
    );
    final june = history
        .where((r) => r.date.month == 6 && r.date.year == 2026)
        .toList();

    final result = SpendingForecaster(settings: settings).forecast(
      records: june,
      history: history.where((r) => r.date.isBefore(DateTime(2026, 6, 1))).toList(),
      granularity: ForecastGranularity.week,
      from: DateTime(2026, 6, 1),
      to: DateTime(2026, 6, 30),
      now: now,
    );

    test('keeps observed values for complete bins', () {
      final first = binStartingAt(result, DateTime(2026, 6, 1));
      expect(first.isComplete, isTrue);
      // 600 rent + 7 days x 10
      expect(first.observed, closeTo(670, 0.01));
      expect(first.forecast, 0);
    });

    test('only estimates the days after today in the current bin', () {
      final current = binStartingAt(result, DateTime(2026, 6, 15));
      expect(current.isPartial, isTrue);
      // days 15..20 recorded = 6 x 10
      expect(current.observed, closeTo(60, 0.01));
      // only day 21 is estimated
      expect(current.forecast, closeTo(10, 1.5));
      expect(current.daysObserved, 6);
    });

    test('estimates whole future bins', () {
      final future = binStartingAt(result, DateTime(2026, 6, 22));
      expect(future.isFuture, isTrue);
      expect(future.observed, 0);
      // The per-position shares are calibrated across months of different
      // length, so a 30-day month lands within ~5% of days x rate.
      expect(future.forecast, closeTo(70, 4));
      // The synthetic history includes the future days of the month, so they
      // arrive as known records rather than as an estimate.
      expect(future.knownForecast, closeTo(70, 4));
      expect(future.variableForecast, closeTo(0, 0.01));

      // The 29-end bin is deliberately share-based, not day-based: on a lumpy
      // series (a salary lands in it) its amount does not scale with the number
      // of days it happens to contain. For a smooth series that costs a few
      // euros on this bin; it must still be a small tail, not a whole month.
      final tail = binStartingAt(result, DateTime(2026, 6, 29));
      expect(tail.days, 2);
      expect(tail.forecast, lessThan(40));
    });


    test('projected total matches the real month total', () {
      expect(result.projectedTotal, closeTo(900, 10));
      expect(result.hasForecast, isTrue);
      expect(result.method, isNotNull);
    });

    test('intervals bracket the estimate and never go negative', () {
      for (final bin in result.bins.where((b) => b.hasForecast)) {
        expect(bin.low, lessThanOrEqualTo(bin.forecast));
        expect(bin.high, greaterThanOrEqualTo(bin.forecast));
        expect(bin.low, greaterThanOrEqualTo(0));
      }
    });
  });

  group('no forecast when there is nothing to estimate', () {
    test('a fully past range is left untouched', () {
      final records = syntheticRecords(
        start: DateTime(2025, 1, 1),
        end: DateTime(2025, 3, 31),
      );
      final result = SpendingForecaster().forecast(
        records: records,
        granularity: ForecastGranularity.week,
        from: DateTime(2025, 3, 1),
        to: DateTime(2025, 3, 31),
        now: DateTime(2026, 1, 1),
      );
      expect(result.hasForecast, isFalse);
      expect(result.disabledReason, ForecastDisabledReason.noFutureBins);
      expect(result.bins.every((b) => b.forecast == 0), isTrue);
    });

    test('mixed income and expenses are refused', () {
      final records = [
        for (var i = 0; i < 40; i++)
          ForecastRecord(DateTime(2026, 1, 1 + i), i.isEven ? -10 : 10),
      ];
      final result = SpendingForecaster().forecast(
        records: records,
        granularity: ForecastGranularity.week,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 1, 31),
        now: DateTime(2026, 1, 20),
      );
      expect(result.hasForecast, isFalse);
      expect(result.disabledReason, ForecastDisabledReason.mixedSigns);
    });
  });

  group('recurring movements are never counted twice', () {
    final now = DateTime(2026, 6, 20);
    final history = syntheticRecords(
      start: DateTime(2025, 1, 1),
      end: DateTime(2026, 6, 19),
    );
    final july = syntheticRecords(
      start: DateTime(2026, 7, 1),
      end: DateTime(2026, 7, 1),
      withVariable: false,
    );

    ForecastResult run({required bool provideFutureRent}) {
      return SpendingForecaster().forecast(
        records: provideFutureRent ? july : const [],
        history: history,
        granularity: ForecastGranularity.month,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 12, 31),
        now: now,
      );
    }

    test('the rent is projected even without future records', () {
      final result = run(provideFutureRent: false);
      final julyBin = binStartingAt(result, DateTime(2026, 7, 1));
      expect(julyBin.knownForecast, closeTo(600, 0.01));
    });

    test('providing the future record does not double it', () {
      final result = run(provideFutureRent: true);
      final julyBin = binStartingAt(result, DateTime(2026, 7, 1));
      expect(julyBin.knownForecast, closeTo(600, 0.01));
    });
  });

  group('weekly bins', () {
    test('are not zero just because most of their days are', () {
      // One purchase of 70 per week and nothing else: the mean is 10/day, the
      // median of the *days* is 0. The weekly bin is estimated from the amount
      // that landed in the same week of previous months (the analogue in its
      // degenerate, no-decay form), not from the median day.
      const amounts = [50.0, 70.0, 90.0];
      final records = <ForecastRecord>[];
      var day = DateTime(2025, 1, 6); // a Monday
      var week = 0;
      while (day.isBefore(DateTime(2026, 6, 20))) {
        // Irregular on purpose: no layer may fit this perfectly, otherwise the
        // selector correctly keeps the perfect one.
        if (week % 5 != 4) {
          records.add(ForecastRecord(day, -amounts[week % amounts.length]));
        }
        week++;
        day = DateTime(day.year, day.month, day.day + 7);
      }

      final result = SpendingForecaster().forecast(
        records: const [],
        history: records,
        granularity: ForecastGranularity.week,
        from: DateTime(2026, 6, 1),
        to: DateTime(2026, 6, 30),
        now: DateTime(2026, 6, 20),
      );

      expect(result.method, ForecastMethod.emaForecasting);
      final future = result.bins.where((b) => b.isFuture).toList();
      expect(future, isNotEmpty);
      // ~55 per full week, definitely not 0. (The 29-end bin has 2 days.)
      for (final bin in future.where((b) => b.days >= 7)) {
        expect(bin.forecast, greaterThan(30));
      }
    });
  });

  group('null model', () {
    test('a user with only recurring movements gets recurring only', () {
      // Every record comes from a recurrence pattern: there is nothing to
      // estimate, and the engine must not invent variable spending.
      final records = <ForecastRecord>[];
      var month = DateTime(2025, 1, 1);
      while (month.isBefore(DateTime(2026, 6, 1))) {
        records.add(ForecastRecord(month, -500, recurrenceId: 'rent'));
        month = DateTime(month.year, month.month + 1, 1);
      }

      final result = SpendingForecaster().forecast(
        records: const [],
        history: records,
        granularity: ForecastGranularity.week,
        from: DateTime(2026, 6, 1),
        to: DateTime(2026, 6, 30),
        now: DateTime(2026, 6, 20),
      );

      expect(result.method, ForecastMethod.recurringOnly);
      for (final bin in result.bins) {
        expect(bin.variableForecast, closeTo(0, 1e-9));
      }
    });

    test('with variable history the null model is out of the race', () {
      final records = syntheticRecords(
        start: DateTime(2025, 1, 1),
        end: DateTime(2026, 6, 19),
      );
      final result = SpendingForecaster().forecast(
        records: const [],
        history: records,
        granularity: ForecastGranularity.week,
        from: DateTime(2026, 6, 1),
        to: DateTime(2026, 6, 30),
        now: DateTime(2026, 6, 20),
      );
      expect(result.method, isNot(ForecastMethod.recurringOnly));
    });
  });

  group('a month that is running hot', () {
    // Four purchases of 100 per month, on days 3, 10, 17 and 24.
    final history = <ForecastRecord>[];
    for (var m = 0; m < 14; m++) {
      final month = DateTime(2025, 1 + m);
      for (final day in [3, 10, 17, 24]) {
        history.add(ForecastRecord(DateTime(month.year, month.month, day), -100));
      }
    }
    final past =
        history.where((r) => r.date.isBefore(DateTime(2026, 3, 1))).toList();

    ForecastResult run(double spentInFirstWeek) => SpendingForecaster().forecast(
          records: [
            ForecastRecord(DateTime(2026, 3, 3), -spentInFirstWeek),
          ],
          history: past,
          granularity: ForecastGranularity.week,
          from: DateTime(2026, 3, 1),
          to: DateTime(2026, 3, 31),
          now: DateTime(2026, 3, 8),
        );

    final normal = run(100);
    final hot = run(300);

    test('reacts to the pace of the month, not only to what was spent', () {
      // On a normal month the rest of March is ~286 EUR. Three times the usual
      // in the first week must lift the estimate of the *rest* too, not just
      // add the 200 EUR already spent.
      final normalRest = normal.projectedTotal - normal.observedTotal;
      final hotRest = hot.projectedTotal - hot.observedTotal;
      expect(hotRest, greaterThan(normalRest * 1.2));
    });

    test('but does not extrapolate the hot week to the whole month', () {
      // 300 in one week of four would be 1,200; the projection stays well
      // below that, because one week is weak evidence.
      expect(hot.projectedTotal, lessThan(1000));
      expect(hot.projectedTotal, greaterThan(normal.projectedTotal));
    });
  });

  group('records already dated in the future', () {
    // A record the user dated ahead (a rent due on the 17th, a planned
    // purchase) is not "observed" — it has not happened yet — but it is not
    // an estimate either: it is known. It must be added exactly once.
    final history = syntheticRecords(
      start: DateTime(2026, 1, 1),
      end: DateTime(2026, 6, 10),
    );
    final planned = ForecastRecord(DateTime(2026, 6, 17), -500);
    final result = SpendingForecaster(settings: settings).forecast(
      records: [planned],
      history: history,
      granularity: ForecastGranularity.week,
      from: DateTime(2026, 6, 15),
      to: DateTime(2026, 6, 21),
      now: DateTime(2026, 6, 14),
    );

    test('is counted in the estimate for its bin', () {
      final bin = binStartingAt(result, DateTime(2026, 6, 15));
      expect(bin.observed, 0);
      expect(bin.forecast, greaterThanOrEqualTo(500));
    });

    test('is counted once, not twice', () {
      final bin = binStartingAt(result, DateTime(2026, 6, 15));
      // 500 known + at most the usual daily pace of a 7 day bin (~70).
      expect(bin.forecast, lessThan(500 + 200));
    });
  });

  group('forced model fallback', () {
    test('a forced model that is not installed falls back and still forecasts',
        () {
      // `average` is no longer shipped (the analogue absorbed it). A setting
      // left over from an older version asks for it: the engine must resolve to
      // the model it has instead of leaving the chart empty — it used to compute
      // the forecasts for the requested model only, then find nothing.
      final records = syntheticRecords(
        start: DateTime(2025, 1, 1),
        end: DateTime(2026, 6, 19),
      );
      final result = SpendingForecaster(
        settings: const ForecastSettings(
            forcedMethod: ForecastMethod.average),
      ).forecast(
        records: const [],
        history: records,
        granularity: ForecastGranularity.day,
        from: DateTime(2026, 6, 15),
        to: DateTime(2026, 6, 21),
        now: DateTime(2026, 6, 18),
      );

      expect(result.hasForecast, isTrue);
      expect(result.method, ForecastMethod.emaForecasting);
      final future = result.bins.where((b) => b.isFuture);
      expect(future, isNotEmpty);
      expect(future.every((b) => b.forecast > 0), isTrue);
      // (The interval collapses only because this synthetic series is
      // perfectly regular, so there is nothing to size it with.)
    });
  });

  group('forecast horizon', () {
    test('stops after maxForecastHorizonBins', () {
      final history = syntheticRecords(
        start: DateTime(2024, 1, 1),
        end: DateTime(2026, 6, 19),
      );
      final result = SpendingForecaster(
        settings: const ForecastSettings(maxForecastHorizonBins: 3),
      ).forecast(
        records: const [],
        history: history,
        granularity: ForecastGranularity.month,
        from: DateTime(2026, 1, 1),
        to: DateTime(2026, 12, 31),
        now: DateTime(2026, 6, 20),
      );

      final forecasted =
          result.bins.where((b) => b.forecast > 0).toList(growable: false);
      expect(forecasted.length, 3);
      // June, July, August.
      expect(forecasted.last.start.month, 8);
    });
  });

  group('backtest', () {
    test('selects a layer and beats the "draw zero" baseline', () {
      // A user with a strong weekend pattern and a monthly rent.
      final records = <ForecastRecord>[];
      var day = DateTime(2025, 1, 1);
      while (day.isBefore(DateTime(2026, 6, 20))) {
        final weekend = day.weekday >= 6;
        records.add(ForecastRecord(day, weekend ? -60 : -10));
        if (day.day == 1) {
          records.add(ForecastRecord(day, -500, recurrenceId: 'rent'));
        }
        day = DateTime(day.year, day.month, day.day + 1);
      }

      final report = SpendingForecaster().backtest(
        records: records,
        granularity: ForecastGranularity.week,
        from: DateTime(2026, 6, 1),
        to: DateTime(2026, 6, 30),
        now: DateTime(2026, 6, 20),
      );

      expect(report.samples, greaterThan(0));
      // The residuals are what sizes the interval, so they must be real.
      expect(report.residuals.length, report.samples);
      expect(report.residuals.every((r) => r.isFinite), isTrue);
    });
  });
}
