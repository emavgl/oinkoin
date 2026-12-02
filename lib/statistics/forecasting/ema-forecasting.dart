import 'dart:math' as math;

import 'forecast-bins.dart';
import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'variable-forecaster.dart';

/// Weighted-median analogue forecaster ("EmaForecasting").
///
/// For a target bin it takes a weighted median of two groups of past bins:
///
/// 1. **Same phase, previous cycles** — December 2026 is compared with
///    December 2025 (weight 1), December 2024 (0.65), December 2023 (0.42).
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
/// Relationship with the other layers: [SeasonalNaiveModel] is exactly group 1
/// with the same geometric decay. This model is `SeasonalNaive` plus group 2,
/// which is what makes it usable on the current period (where the same-phase
/// history can be short) and lets it follow a level shift.
class EmaForecastingModel extends VariableForecastModel {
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

  EmaForecastingModel({
    this.cycleDecay = 0.65,
    this.recentDecay = 0.6,
    this.sameCycleFactor = 0.8,
    this.maxCycles = 3,
    this.maxRecentBins = 8,
  });

  @override
  ForecastMethod get method => ForecastMethod.emaForecasting;

  @override
  bool isApplicable(VariableForecastContext ctx) {
    // On daily bins "the same day of the month in previous months" plus "the
    // previous days of this month" is too noisy: the benchmark shows it losing
    // to a flat average there, while it is the best layer on weekly/monthly
    // bins. Only enable it where a bin averages several days.
    if (ctx.granularity == ForecastGranularity.day) return false;
    // On weekly bins the shaped average already models the position, and the
    // analogue layer is unstable there (a salary that sometimes lands in the
    // 22-28 bin and sometimes in 29-end makes the median jump between them).
    if (ctx.granularity == ForecastGranularity.week) return false;
    return ctx.historyBins.isNotEmpty;
  }

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    // Weekly bins are compared as a **share of their month**, not as a per-day
    // rate: a salary in the "29-end" bin would otherwise look like 2,600 EUR
    // per day when the bin has one day and 867 when it has three.
    final useShares = ctx.granularity == ForecastGranularity.week;
    final cycles = useShares
        ? CycleTotals.fromBins(
            ctx.historyBins,
            (start) => cycleStartOf(ctx.granularity, start),
            nextMonthStart,
          )
        : null;

    // Index the history once: by position inside the cycle (group 1) and in
    // chronological order per cycle (group 2).
    final byPosition = <int, List<BinObservation>>{};
    for (final bin in ctx.historyBins) {
      if (bin.isEmpty) continue;
      if (cycles != null &&
          !cycles.contains(cycleStartOf(ctx.granularity, bin.start))) {
        // A month still in progress would distort the shares.
        continue;
      }
      byPosition.putIfAbsent(bin.positionInCycle, () => []).add(bin);
    }
    for (final list in byPosition.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }

    double rateOf(BinObservation bin) {
      if (cycles == null) return bin.variablePerDay;
      final total = cycles.total(cycleStartOf(ctx.granularity, bin.start));
      return total <= 0 ? 0 : bin.variable / total;
    }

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
              !o.isEmpty &&
              (cycles == null ||
                  cycles.contains(cycleStartOf(ctx.granularity, o.start))) &&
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

      final rate = m.weightedMedian(values, weights);
      if (rate <= 0) {
        return ctx.pace.dailyRate * windowDays;
      }
      if (cycles == null) {
        return rate * windowDays;
      }

      // rate is a share of the month: turn it into an amount for this bin.
      final monthStart = cycleStartOf(ctx.granularity, target.start);
      final daysInMonth = daysBetween(monthStart, nextMonthStart(monthStart));
      final monthTotal = ctx.pace.dailyRate * daysInMonth;
      final lengths = [
        7,
        7,
        7,
        7,
        daysInMonth > 28 ? daysInMonth - 28 : 0,
      ];
      // Renormalise over the positions this month actually has.
      var norm = 0.0;
      for (var p = 0; p < lengths.length; p++) {
        if (lengths[p] > 0) {
          final share = (byPosition[p] ?? const <BinObservation>[])
              .where((o) => cycles.contains(
                  cycleStartOf(ctx.granularity, o.start)))
              .map(rateOf)
              .toList();
          if (share.isNotEmpty) norm += m.median(share);
        }
      }
      if (norm <= 0) norm = 1;
      final fraction =
          target.days == 0 ? 0.0 : windowDays / target.days;
      return monthTotal * rate / norm * fraction;
    }, growable: false);
  }
}
