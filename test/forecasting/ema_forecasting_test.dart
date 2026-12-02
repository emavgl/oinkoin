import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';

BinObservation monthBin(
  DateTime start,
  double perDay, {
  double recurring = 0,
}) {
  final days = DateTime(start.year, start.month + 1, 0).day;
  return BinObservation(
    start: start,
    endExclusive: DateTime(start.year, start.month + 1),
    days: days,
    variable: perDay * days,
    recurring: recurring,
    cycleStart: DateTime(start.year),
    positionInCycle: start.month - 1,
  );
}

VariableForecastContext context({
  required List<BinObservation> history,
  required DateTime target,
}) {
  final range = ForecastRange(target, DateTime(target.year, target.month + 1));
  return VariableForecastContext(
    granularity: ForecastGranularity.month,
    train: DailySeries(startDayNumber: 0, variable: const []),
    visibleBins: [range],
    windows: [ForecastWindow(range.start, range.endExclusive)],
    historyBins: history,
    settings: const ForecastSettings(),
    pace: const PaceEstimate.neutral(dailyRate: 999),
  );
}

void main() {
  group('EmaForecasting', () {
    test('a month with no income counts as zero, it is not skipped', () {
      // December 2024 had 100/day of income, December 2025 had none at all.
      // Skipping the empty month would compare December 2026 with the last
      // *non-empty* December and predict 100/day — the salary that did not
      // arrive last year. With zeros counted, the weighted median is 0.
      final history = [
        monthBin(DateTime(2024, 12, 1), 100),
        monthBin(DateTime(2025, 12, 1), 0),
      ];

      // Only the same-phase group, so the empty month decides on its own.
      final model = EmaForecastingModel(maxRecentBins: 0);
      final result = model.forecastBins(
        context(history: history, target: DateTime(2026, 12, 1)),
      );

      expect(result.single, closeTo(0, 0.01));
    });

    test('weights December of the previous years more than the recent months',
        () {
      // December 2025 = 100/day (weight 0.6)
      // December 2024 = 200/day (weight 0.36)
      // November 2026 = 300/day (weight 0.30)
      // October  2026 = 400/day (weight 0.18)
      //
      // Sorted: 100(.6) 200(.36) 300(.30) 400(.18); half the weight is 0.72,
      // so the weighted median is 200 EUR/day.
      final history = [
        monthBin(DateTime(2024, 12, 1), 200),
        monthBin(DateTime(2025, 12, 1), 100),
        monthBin(DateTime(2026, 10, 1), 400),
        monthBin(DateTime(2026, 11, 1), 300),
      ];

      final model = EmaForecastingModel();
      final result = model.forecastBins(
        context(history: history, target: DateTime(2026, 12, 1)),
      );

      expect(result.single, closeTo(200 * 31, 0.01));
    });

    test('decays with distance inside the same cycle', () {
      // Only recent same-cycle bins: the closer one must dominate.
      final history = [
        monthBin(DateTime(2026, 10, 1), 10),
        monthBin(DateTime(2026, 11, 1), 500),
      ];
      final result = EmaForecastingModel().forecastBins(
        context(history: history, target: DateTime(2026, 12, 1)),
      );
      // Weights 0.18 (October) vs 0.30 (November): total 0.48, half 0.24, so
      // the first 0.18 is not enough and the median lands on 500.
      expect(result.single, closeTo(500 * 31, 0.01));
    });

    test('falls back to the pace when nothing is comparable', () {
      final result = EmaForecastingModel().forecastBins(
        context(history: const [], target: DateTime(2026, 12, 1)),
      );
      expect(result.single, closeTo(999 * 31, 0.01));
    });

    test('normalises per day so month lengths do not distort the median', () {
      // February 2025: 28 days, 2800 EUR  -> 100/day
      // February 2024: 29 days, 5800 EUR  -> 200/day
      // The naive comparison of totals (2800 vs 5800) would pick 5800.
      final history = [
        monthBin(DateTime(2024, 2, 1), 200),
        monthBin(DateTime(2025, 2, 1), 100),
      ];
      final result = EmaForecastingModel().forecastBins(
        context(history: history, target: DateTime(2026, 2, 1)),
      );
      // 100/day with weight 0.6 and 200/day with 0.36: median 100/day.
      expect(result.single, closeTo(100 * 28, 0.01));
    });

    test('counts empty history bins as zero', () {
      // Two Decembers with no income at all, one recent month with 50/day: the
      // same-phase evidence (weight 1.07) outweighs the single recent month
      // (0.8), so December is expected to be empty — not to repeat November.
      final history = [
        monthBin(DateTime(2024, 12, 1), 0),
        monthBin(DateTime(2025, 12, 1), 0),
        monthBin(DateTime(2026, 11, 1), 50),
      ];
      final result = EmaForecastingModel().forecastBins(
        context(history: history, target: DateTime(2026, 12, 1)),
      );
      expect(result.single, closeTo(0, 0.01));
    });
  });
}
