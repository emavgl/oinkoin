// The contract every model implements, and the context it is given.
import 'dart:math' as math;

import 'bin-observation.dart';
import 'daily-series.dart';
import 'forecast-bins.dart';
import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'pace.dart';

/// The sub-range of a bin that still has to be estimated.
///
/// For a future bin this is the whole bin; for the bin that contains today it
/// is only the part after today, so the days that were already recorded are
/// never estimated twice.
class ForecastWindow {
  final DateTime from;
  final DateTime toExclusive;

  const ForecastWindow(this.from, this.toExclusive);

  int get days {
    final value = daysBetween(from, toExclusive);
    return value <= 0 ? 0 : value;
  }

  bool get isEmpty => days == 0;
}

/// Everything a variable model needs to produce a per-bin estimate.
class VariableForecastContext {
  final ForecastGranularity granularity;

  /// Variable daily series, ending *before* today.
  final DailySeries train;

  /// Bins the chart is going to display.
  final List<ForecastRange> visibleBins;

  /// Part of each visible bin that still has to be estimated.
  final List<ForecastWindow> windows;

  /// Complete bins observed before the visible range (or inside it), used by
  /// the seasonal layer.
  final List<BinObservation> historyBins;

  final ForecastSettings settings;
  final PaceEstimate pace;

  const VariableForecastContext({
    required this.granularity,
    required this.train,
    required this.visibleBins,
    required this.windows,
    required this.historyBins,
    required this.settings,
    required this.pace,
  });

  ForecastWindow windowFor(int index) {
    if (index < windows.length) return windows[index];
    final bin = visibleBins[index];
    return ForecastWindow(bin.start, bin.endExclusive);
  }
}

/// A model that estimates the *variable* part of each visible bin.
///
/// Returning the variable part (and not the final total) is what keeps the
/// recurring projection deterministic and free of double counting.
abstract class VariableForecastModel {
  ForecastMethod get method;

  /// One variable amount (magnitude) per entry of [VariableForecastContext.visibleBins].
  List<double> forecastBins(VariableForecastContext ctx);

  /// Whether the model has enough information to be evaluated at all.
  bool isApplicable(VariableForecastContext ctx) => true;
}

/// The median amount that landed in the same position of previous cycles, one
/// value per visible bin.
///
/// This is the analogue layer in its degenerate form — no decay, no weighting —
/// and it is the estimator for weekly bins (where a cycle is a month, so twelve
/// samples are available) and for a *sparse* daily series, where a flat rate
/// would invent a salary-sized slice every day. Empty bins stay in the sample:
/// a position that holds nothing in seven months out of twelve must estimate
/// near zero.
List<double> positionalMedianForecast(
  VariableForecastContext ctx, {
  int maxCycles = 12,
}) {
  final byPosition = <int, List<(int, double)>>{};
  for (final bin in ctx.historyBins) {
    final cycle = dayNumber(cycleStartOf(ctx.granularity, bin.start));
    byPosition
        .putIfAbsent(bin.positionInCycle, () => [])
        .add((cycle, bin.variable));
  }
  for (final list in byPosition.values) {
    list.sort((a, b) => a.$1.compareTo(b.$1));
  }

  return List<double>.generate(ctx.visibleBins.length, (i) {
    final target = ctx.visibleBins[i];
    final window = ctx.windowFor(i);
    if (window.days <= 0) return 0.0;

    final cycle = dayNumber(cycleStartOf(ctx.granularity, target.start));
    final samples = <double>[
      for (final entry
          in byPosition[positionInCycle(ctx.granularity, target.start)] ??
              const <(int, double)>[])
        if (entry.$1 < cycle) entry.$2,
    ];
    if (samples.length < 2) return ctx.pace.dailyRate * window.days;
    final kept = samples.length <= maxCycles
        ? samples
        : samples.sublist(samples.length - maxCycles);
    final amount = m.median(kept);
    if (!amount.isFinite) return ctx.pace.dailyRate * window.days;
    final fraction = target.days == 0 ? 0.0 : window.days / target.days;
    return math.max(0.0, amount * fraction);
  }, growable: false);
}

/// The model for a user who records no variable spending at all.
///
/// It wins the backtest whenever a user only tracks scheduled movements (rent,
/// subscriptions), and it is the honest answer for someone who just installed
/// the app.
class RecurringOnlyModel extends VariableForecastModel {
  @override
  ForecastMethod get method => ForecastMethod.recurringOnly;

  /// Only meaningful for users who do not record variable spending at all.
  ///
  /// When there *is* variable history, forecasting zero wins on per-bin MAE
  /// (the median of a bursty series is not far from zero) while making the
  /// projected total of the period 40% too low. The benchmark shows exactly
  /// that, so the null model is kept out of the race in that case.
  @override
  bool isApplicable(VariableForecastContext ctx) =>
      ctx.train.variableActiveDays < ctx.settings.minActiveDays;

  @override
  List<double> forecastBins(VariableForecastContext ctx) =>
      List<double>.filled(ctx.visibleBins.length, 0);
}
