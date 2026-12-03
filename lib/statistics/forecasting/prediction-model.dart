import 'dart:math' as math;

import 'forecast-bins.dart';
import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'bin-observation.dart';
import 'variable-model.dart';

/// The shipped model: one estimate per bin, for every interval.
///
/// It predicts by analogy with the same position in previous cycles — a December
/// is compared with the previous Decembers — and degenerates where there is no
/// position to compare: a per-position median on weekly bins, the pace on daily
/// and yearly ones.
///
/// For a target bin it takes a weighted median of two groups of past bins:
///
/// 1. **Same phase, previous cycles** — December 2026 is compared with
///    December 2025 (weight 1), December 2024 (0.6), December 2023 (0.36).
///    The decay is chosen for the *per-bin* error, not the range total: a month
///    of the year chart has to be believable on its own.
/// 2. **Previous bins of the same cycle** — once the same-phase archives are
///    exhausted the model also looks at November 2026, October 2026, ... A bin
///    of the current cycle weighs 0.8 of a same-phase bin of the last cycle,
///    because on a user whose level has moved it is the more relevant
///    evidence: the sweep in `docs/statistics-forecast.md` shows 0.8 cutting
///    the typical yearly error from 3,065 to 2,558 EUR.
///
/// The median instead of the mean makes it robust to a single anomalous month;
/// all amounts are normalised per day, so bins with a different number of days
/// (a 2-day "29-end" week versus a 7-day one) stay comparable.
///
/// Group 1 alone is a seasonal naive model — the same period of previous cycles,
/// geometrically decayed. Group 2 is what makes it usable on the current period,
/// where the same-phase history can be short, and lets it follow a level shift.
class PredictionModel extends VariableForecastModel {
  /// Decay per cycle back in group 1.
  final double cycleDecay;

  /// Decay per bin back in group 2.
  final double recentDecay;

  /// Weight of group 2 relative to a same-phase bin of the previous cycle.
  ///
  /// 0.5 means November 2026 weighs half of December 2025, which is the
  /// priority the model is specified with.
  final double sameCycleFactor;

  /// How many previous cycles group 1 looks at.
  final int maxCycles;

  /// How many previous bins of the same cycle group 2 looks at.
  final int maxRecentBins;

  /// How many months the weekly branch compares (a cycle is a month there, so
  /// three cycles would be three months).
  final int weeklyCycles;

  /// Bounds on how far a month may be scaled by its own pace.
  ///
  /// A single purchase can make a week ten times the usual; letting that become
  /// a month ten times the usual would turn one anomaly into a projection. The
  /// clamp is what keeps the reaction honest, and the measured cost of the whole
  /// mechanism is 9% on the month total (see docs/statistics-forecast.md).
  static const double _minLevelRatio = 0.4;
  static const double _maxLevelRatio = 2.5;

  /// How much of the current month's pace is applied to what is left of it.
  ///
  /// Spending correlates within a month: a user who has already spent three
  /// times the usual in the first week is likely to end the month above the
  /// median. This scales the remaining weeks by how the month is running, so
  /// the projection reacts instead of only growing by the extra already spent.
  final double weeklyLevelWeight;

  PredictionModel({
    this.cycleDecay = 0.6,
    this.recentDecay = 0.6,
    this.sameCycleFactor = 0.8,
    this.maxCycles = 6,
    this.maxRecentBins = 12,
    this.weeklyCycles = 12,
    this.weeklyLevelWeight = 0.3,
  });

  @override
  ForecastMethod get method => ForecastMethod.prediction;

  @override
  bool isApplicable(VariableForecastContext ctx) => true;

  /// Weekly bins use the same idea in its degenerate form.
  ///
  /// Three things break the monthly construction there: group 2 compares
  /// *different positions* of the month (the first week holds ~30% of it, the
  /// third ~13%); a per-day rate makes the 29-end bin (1 to 3 days)
  /// incomparable with itself from month to month; and three cycles is three
  /// *months*, where the median of three values is one of them.
  ///
  /// So: raw amounts of the same position over twelve months, plain median, no
  /// decay. Measured, the decay that helps across *years* costs 58 EUR of error
  /// per bin across months (73.7 -> 82.1 median and 183 -> 241 on the total),
  /// and injecting the current month's level as a multiplier buys a smaller
  /// bias (-445 -> -415) at a worse error (183 -> 213). The analogue therefore
  /// *is* the median on this interval, which is where the median belongs.
  List<double> _weeklyBins(
      VariableForecastContext ctx, Map<int, List<BinObservation>> byPosition) {
    final level = _levelScale(ctx);
    return List<double>.generate(ctx.visibleBins.length, (index) {
      final target = ctx.visibleBins[index];
      final window = ctx.windowFor(index);
      if (window.days <= 0) return 0.0;

      final position = positionInCycle(ctx.granularity, target.start);
      final cycleDay = dayNumber(cycleStartOf(ctx.granularity, target.start));
      final samePhase = (byPosition[position] ?? const <BinObservation>[])
          .where((o) =>
              dayNumber(cycleStartOf(ctx.granularity, o.start)) < cycleDay)
          .toList(growable: false);
      // One cycle is not a sample of a position.
      if (samePhase.length < 2) return ctx.pace.dailyRate * window.days;

      final kept = samePhase.length <= weeklyCycles
          ? samePhase
          : samePhase.sublist(samePhase.length - weeklyCycles);
      final amount = m.median([for (final bin in kept) bin.variable]);
      final fraction = target.days == 0 ? 0.0 : window.days / target.days;
      return math.max(0.0, amount * level * fraction);
    }, growable: false);
  }

  /// How fast the current cycle runs compared with the same positions in
  /// previous cycles, as a per-day ratio scaled by [weeklyLevelWeight].
  ///
  /// Compared **per position**: this month's first week against the first weeks
  /// of previous months. Then a single completed bin is already evidence, which
  /// matters because the month is exactly when the answer is wanted — waiting
  /// for two bins would leave the projection blind in the first half of every
  /// month.
  double _levelScale(VariableForecastContext ctx) {
    if (weeklyLevelWeight == 0 || ctx.visibleBins.isEmpty) return 1.0;
    final cycle = cycleStartOf(ctx.granularity, ctx.visibleBins.first.start);

    final byPosition = <int, List<double>>{};
    for (final bin in ctx.historyBins) {
      if (bin.days <= 0 || bin.cycleStart == cycle) continue;
      byPosition
          .putIfAbsent(bin.positionInCycle, () => [])
          .add(bin.variablePerDay);
    }

    final ratios = <double>[];
    for (final bin in ctx.historyBins) {
      if (bin.days <= 0 || bin.cycleStart != cycle) continue;
      final past = byPosition[bin.positionInCycle];
      if (past == null || past.isEmpty) continue;
      final before = m.median(past);
      if (before <= 0) continue;
      ratios.add(bin.variablePerDay / before);
    }
    if (ratios.isEmpty) return 1.0;

    final ratio = m.median(ratios).clamp(_minLevelRatio, _maxLevelRatio);
    return 1 + weeklyLevelWeight * (ratio - 1);
  }

  /// The pace: the winsorized average daily rate over the days that still have
  /// to happen. What daily and yearly bins fall back to.
  List<double> _pace(VariableForecastContext ctx) {
    final rate = ctx.pace.dailyRate;
    return List<double>.generate(
      ctx.visibleBins.length,
      (i) => rate * ctx.windowFor(i).days,
      growable: false,
    );
  }

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    // A bin that spans a whole year is one number per year: there is no
    // position to compare and no analogue short of "last year", so the pace is
    // the honest estimate.
    if (ctx.granularity == ForecastGranularity.year) return _pace(ctx);

    // A sparse daily series (income arrives once or twice a month) cannot be
    // described by a rate: it would invent a salary-sized slice every day. There
    // the estimate is the median of the same day of previous months, most of
    // which are empty — which is the answer. On a dense series the day of the
    // month carries little signal and the pace measures better.
    if (ctx.granularity == ForecastGranularity.day) {
      final density = ctx.train.length == 0
          ? 1.0
          : ctx.train.variableActiveDays / ctx.train.length;
      return density < 0.5 ? medianByPositionForecast(ctx) : _pace(ctx);
    }

    // Index the history once: by position inside the cycle (group 1) and in
    // chronological order per cycle (group 2).
    final byPosition = <int, List<BinObservation>>{};
    for (final bin in ctx.historyBins) {
      // An empty bin is a zero, not a gap: dropping it would compare a target
      // with the last *non-empty* cycles and quietly bias the estimate up.
      byPosition.putIfAbsent(bin.positionInCycle, () => []).add(bin);
    }
    for (final list in byPosition.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }

    if (ctx.granularity == ForecastGranularity.week) {
      return _weeklyBins(ctx, byPosition);
    }

    double rateOf(BinObservation bin) => bin.variablePerDay;

    return List<double>.generate(ctx.visibleBins.length, (index) {
      final target = ctx.visibleBins[index];
      final windowDays = ctx.windowFor(index).days;
      if (windowDays <= 0) return 0;

      final position = positionInCycle(ctx.granularity, target.start);
      final cycleDay = dayNumber(cycleStartOf(ctx.granularity, target.start));
      final targetDay = dayNumber(target.start);

      final values = <double>[];
      final weights = <double>[];

      // Group 1: the same phase in the previous cycles, most recent first.
      final samePhase = (byPosition[position] ?? const <BinObservation>[])
          .where((o) =>
              dayNumber(cycleStartOf(ctx.granularity, o.start)) < cycleDay)
          .toList(growable: false);
      final previousCycles = samePhase.length <= maxCycles
          ? samePhase
          : samePhase.sublist(samePhase.length - maxCycles);
      for (var k = 0; k < previousCycles.length; k++) {
        final rankFromMostRecent = previousCycles.length - 1 - k;
        values.add(rateOf(previousCycles[k]));
        weights.add(math.pow(cycleDecay, rankFromMostRecent + 1).toDouble());
      }

      // Group 2: the bins already observed in the target's own cycle.
      final sameCycle = ctx.historyBins
          .where((o) =>
              dayNumber(cycleStartOf(ctx.granularity, o.start)) == cycleDay &&
              dayNumber(o.start) < targetDay)
          .toList(growable: false)
        ..sort((a, b) => a.start.compareTo(b.start));
      final recent = sameCycle.length <= maxRecentBins
          ? sameCycle
          : sameCycle.sublist(sameCycle.length - maxRecentBins);
      for (var j = 0; j < recent.length; j++) {
        final rankFromMostRecent = recent.length - 1 - j;
        values.add(rateOf(recent[j]));
        weights.add(sameCycleFactor *
            math.pow(recentDecay, rankFromMostRecent + 1).toDouble());
      }

      if (values.isEmpty) {
        // Nothing comparable yet: fall back to the flat profile.
        return ctx.pace.dailyRate * windowDays;
      }

      // A zero here is evidence, not a missing answer: if the same phase was
      // empty, the estimate is empty. Only "no comparable bin at all" falls
      // back to the flat profile (handled above).
      final rate = m.weightedMedian(values, weights);
      if (!rate.isFinite) {
        return ctx.pace.dailyRate * windowDays;
      }
      return rate * windowDays;
    }, growable: false);
  }
}
