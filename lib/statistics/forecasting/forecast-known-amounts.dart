// Part of the forecast engine: what the app already knows about the future.
//
// Split out of `forecast-engine.dart` because it answers a different question
// from the statistical model — "which amounts are already certain, and on which
// days do they fall" — and it is the piece that has to stay free of double
// counting.
part of 'forecast-engine.dart';

class _BinSplit {
  final double variable;
  final double recurring;
  final int days;

  const _BinSplit(this.variable, this.recurring, this.days);

  double get total => variable + recurring;

  bool get isEmpty => variable == 0 && recurring == 0;
}

/// Day -> amortised amounts, built once per forecast so bin sums never scan the
/// whole record list again (that would be O(bins x records)).
class _DailyTotals {
  final Map<int, double> variable = {};
  final Map<int, double> recurring = {};

  static _DailyTotals build(List<ForecastRecord> records, double sign) {
    final index = _DailyTotals();
    for (final r in records) {
      final magnitude = r.value * sign;
      if (magnitude < 0) continue;
      final day = dayNumber(r.date);
      final target = r.isRecurring ? index.recurring : index.variable;
      target[day] = (target[day] ?? 0) + magnitude;
    }
    return index;
  }

  _BinSplit splitRange(DateTime start, DateTime endExclusive) {
    final from = dayNumber(start);
    final to = dayNumber(endExclusive);
    if (to <= from) return const _BinSplit(0, 0, 0);
    var variableSum = 0.0;
    var recurringSum = 0.0;
    for (var d = from; d < to; d++) {
      final v = variable[d];
      if (v != null) variableSum += v;
      final r = recurring[d];
      if (r != null) recurringSum += r;
    }
    return _BinSplit(variableSum, recurringSum, to - from);
  }
}

/// Recurring amounts for every future day: the ones the app already generated
/// plus the ones inferred from the past pattern. Built once per horizon.
class _KnownAmounts {
  final Map<int, double> byDay;

  const _KnownAmounts(this.byDay);

  double sumInRange(DateTime start, DateTime endExclusive) {
    if (byDay.isEmpty) return 0;
    final from = dayNumber(start);
    final to = dayNumber(endExclusive);
    var sum = 0.0;
    for (var d = from; d < to; d++) {
      final value = byDay[d];
      if (value != null) sum += value;
    }
    return sum;
  }

  /// Days of the range that already carry a known amount.
  ///
  /// The variable models are fitted on *all* spending, so their estimate for
  /// those days already contains this money: adding both would count it twice.
  int daysInRange(DateTime start, DateTime endExclusive) {
    if (byDay.isEmpty) return 0;
    final from = dayNumber(start);
    final to = dayNumber(endExclusive);
    var days = 0;
    for (var d = from; d < to; d++) {
      if (byDay.containsKey(d)) days++;
    }
    return days;
  }

  static _KnownAmounts build(
    List<ForecastRecord> records,
    DateTime cutoff,
    DateTime horizonEndExclusive,
    double sign,
    ForecastSettings settings,
  ) {
    final cutoffDay = dayNumber(cutoff);
    final byDay = <int, double>{};

    // Deterministic: every record dated after the cutoff is *known*, not
    // estimated — a rent the user scheduled for the 17th, a recurring
    // occurrence the app already generated, and so on. It is absent from
    // `observed` (that stops at the cutoff), so leaving it out here would drop
    // it from the chart entirely.
    for (final r in records) {
      final day = dayNumber(r.date);
      if (day < cutoffDay) continue;
      final magnitude = r.value * sign;
      if (magnitude <= 0) continue;
      byDay[day] = (byDay[day] ?? 0) + magnitude;
    }

    // Inferred: project the historical pattern forward (the projector skips
    // the days above, so nothing is counted twice).
    final projected = RecurringProjector.build(
      records,
      addDays(cutoff, -1),
      horizonEndExclusive,
      sign,
      enabled: settings.enableRecurringProjection,
    );
    projected.occurrences.forEach((day, amount) {
      byDay[day] = (byDay[day] ?? 0) + amount;
    });

    return _KnownAmounts(byDay);
  }
}
