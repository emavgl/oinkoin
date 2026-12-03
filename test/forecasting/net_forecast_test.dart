import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';

ForecastBin bin(
  DateTime start, {
  required double observed,
  required double forecast,
  double low = 0,
  double high = 0,
}) {
  final end = DateTime(start.year, start.month + 1);
  return ForecastBin(
    start: start,
    endExclusive: end,
    observedUntilExclusive: end,
    observed: observed,
    forecast: forecast,
    low: low,
    high: high,
    days: end.difference(start).inDays,
    daysObserved: end.difference(start).inDays,
    isFuture: true,
    isPartial: false,
  );
}

ForecastResult result(List<ForecastBin> bins) => ForecastResult(
      granularity: ForecastGranularity.month,
      bins: bins,
      sign: 1,
      method: ForecastMethod.emaForecasting,
    );

void main() {
  group('net balance forecast', () {
    final expenses = result([
      bin(DateTime(2026, 11, 1), observed: 100, forecast: 40, low: 10, high: 70),
      bin(DateTime(2026, 12, 1), observed: 0, forecast: 200, low: 150, high: 250),
    ]);
    final income = result([
      bin(DateTime(2026, 11, 1), observed: 300, forecast: 60, low: 20, high: 90),
      bin(DateTime(2026, 12, 1), observed: 0, forecast: 500, low: 420, high: 600),
    ]);
    final net = netForecast(expenses, income);

    test('is income minus expenses, bin by bin', () {
      expect(net.bins, hasLength(2));
      expect(net.bins[0].observed, 200); // 300 - 100
      expect(net.bins[0].forecast, 20); // 60 - 40
      expect(net.bins[1].observed, 0);
      expect(net.bins[1].forecast, 300); // 500 - 200
    });

    test('pairs the bounds instead of subtracting them', () {
      // The interval of a difference is not the difference of the intervals:
      // the low pairs the income low with the expense high (20 - 70) and the
      // high pairs the income high with the expense low (90 - 10).
      expect(net.bins[0].low, 20 - 70);
      expect(net.bins[0].high, 90 - 10);
      expect(net.bins[1].low, 420 - 250);
      expect(net.bins[1].high, 600 - 150);
    });

    test('the totals are the difference of the totals', () {
      expect(net.observedTotal, income.observedTotal - expenses.observedTotal);
      expect(net.projectedTotal, income.projectedTotal - expenses.projectedTotal);
    });

    test('a negative net month keeps its sign', () {
      final dear = result([
        bin(DateTime(2026, 11, 1), observed: 50, forecast: 500, low: 400, high: 600),
      ]);
      final poor = result([
        bin(DateTime(2026, 11, 1), observed: 50, forecast: 100, low: 80, high: 120),
      ]);
      final r = netForecast(dear, poor);
      expect(r.bins.single.forecast, -400);
      expect(r.bins.single.low, 80 - 600);
      expect(r.bins.single.high, 120 - 400);
    });
  });
}
