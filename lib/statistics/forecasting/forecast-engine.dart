import 'dart:math' as math;

import 'daily-series.dart';
import 'record-sets.dart';
import 'prediction-model.dart';
import 'forecast-bins.dart';
import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-bundle.dart';
import 'forecast-types.dart';
import 'bin-observation.dart';
import 'pace.dart';
import 'recurring-projection.dart';
import 'variable-model.dart';

part 'forecast-compose.dart';
part 'forecast-fitting.dart';
part 'forecast-known-amounts.dart';


/// Forecast engine for the statistics bar chart.
///
/// Two parts, and the order matters:
///
/// 1. **Known movements**: records the user already dated in the future, plus the
///    recurring patterns projected forward. Added as they are.
/// 2. **Variable spending**: one model, from `defaultModels()`. Its estimate is
///    scaled down over the days the known amounts already cover, so a known rent
///    replaces that day's average instead of being added to it.
///
/// The interval comes from a rolling-origin backtest of the same model on the
/// user's own history: it sizes the uncertainty, it does not choose the model.
class ChartForecaster {
  final ForecastSettings settings;
  final List<VariableForecastModel> models;

  /// Fitting is stateless apart from these two, so it is rebuilt on demand
  /// rather than kept in a field the caller could mutate.
  _Fitting get _fitting => _Fitting(settings, models);

  ChartForecaster({
    this.settings = const ForecastSettings(),
    List<VariableForecastModel>? models,
  }) : models = models ?? defaultModels();

  static List<VariableForecastModel> defaultModels() => [
        RecurringOnlyModel(),
        PredictionModel(),
      ];

  /// Forecasts the bins of a statistics chart (the engine's own choice).
  ForecastResult forecast({
    required List<ForecastRecord> records,
    List<ForecastRecord> history = const [],
    required ForecastGranularity granularity,
    required DateTime from,
    required DateTime to,
    required DateTime now,
    ForecastMethod? methodOverride,
  }) {
    return forecastWithModels(
      records: records,
      history: history,
      granularity: granularity,
      from: from,
      to: to,
      now: now,
      methodOverride: methodOverride,
    ).selected;
  }

  /// Runs the backtest once and composes every model on the same bins.
  ForecastBundle forecastWithModels({
    required List<ForecastRecord> records,
    List<ForecastRecord> history = const [],
    required ForecastGranularity granularity,
    required DateTime from,
    required DateTime to,
    required DateTime now,
    ForecastMethod? methodOverride,
  }) {
    final all = dedupeRecords([...history, ...records]);
    final today = dayStart(now);
    final cutoff = addDays(today, 1);

    final visibleRanges = buildForecastRanges(granularity, from, to);
    final signResolution = determineSign(all);
    final sign = signResolution == SignResolution.negative ? -1.0 : 1.0;

    final visible = <_ObservedBin>[
      for (final range in visibleRanges)
        _observeRange(all, range, today, sign, signResolution, cutoff),
    ];

    final observedOnly = _observedOnly(
      granularity,
      visible,
      sign,
      switch (signResolution) {
        SignResolution.empty => ForecastDisabledReason.noData,
        SignResolution.mixed => ForecastDisabledReason.mixedSigns,
        _ => ForecastDisabledReason.noFutureBins,
      },
    );

    if (visibleRanges.isEmpty ||
        signResolution == SignResolution.empty ||
        signResolution == SignResolution.mixed ||
        !visible.any((b) => b.needsForecast)) {
      return ForecastBundle(
        selected: observedOnly,
        byMethodBuilder: () => const {},
        observedOnly: observedOnly,
      );
    }

    final dayIndex = _DailyTotals.build(all, sign);
    final universe = _fitting.binUniverse(all, granularity, visible, today);
    final horizonEnd = visibleRanges.last.endExclusive;
    final recurringFull = _KnownAmounts.build(
      all,
      cutoff,
      horizonEnd,
      sign,
      settings,
    );

    final context = _fitting.buildContext(
      all: all,
      granularity: granularity,
      cutoff: cutoff,
      universeBins: universe,
      sign: sign,
      dayIndex: dayIndex,
    );

    final report = _fitting.replay(
      all: all,
      granularity: granularity,
      today: today,
      sign: sign,
      universe: universe,
      dayIndex: dayIndex,
    );

    final windows = _fitting.windows(visibleRanges, cutoff);
    final forecasts = _estimatesByInterval(
      context,
      granularity,
      visibleRanges,
      windows,
    );

    final selection = _selectionFor(
      report,
      forecasts.method,
      usable: forecasts.values.containsKey(forecasts.method),
    );

    final selected = _compose(
      settings: settings,
      granularity: granularity,
      sign: sign,
      visible: visible,
      variable: forecasts.values[selection.method] ??
          _zeros(visibleRanges.length),
      recurring: recurringFull,
      method: selection.method,
      sigma: selection.sigma,
      pace: context.pace,
    );

    return ForecastBundle(
      selected: selected,
      observedOnly: observedOnly,
      byMethodBuilder: () {
        final perModel = _fitting.estimatesByModel(
          context,
          granularity,
          visibleRanges,
          windows: windows,
        );
        return {
          for (final entry in perModel.entries)
            entry.key: _compose(
              settings: settings,
              granularity: granularity,
              sign: sign,
              visible: visible,
              variable: entry.value,
              recurring: recurringFull,
              method: entry.key,
              sigma: _fitting.intervalSigma(report),
              pace: context.pace,
            ),
        };
      },
    );
  }

  /// The variable estimate for the interval, with the fallback that keeps the
  /// chart alive when a forced model is not installed.
  ///
  /// Recomputing for the fallback method matters: resolving only the *name*
  /// would leave the map holding the model that was never fitted.
  _IntervalForecast _estimatesByInterval(
    _TrainContext context,
    ForecastGranularity granularity,
    List<ForecastRange> visibleRanges,
    List<ForecastWindow> windows,
  ) {
    var method = _fitting.methodFor(granularity);
    var values = _fitting.estimatesByModel(
      context,
      granularity,
      visibleRanges,
      windows: windows,
      only: {method},
    );
    if (!values.containsKey(method) && settings.forcedMethod != null) {
      method = _fitting.methodFor(granularity, ignoreForced: true);
      values = _fitting.estimatesByModel(
        context,
        granularity,
        visibleRanges,
        windows: windows,
        only: {method},
      );
    }
    return _IntervalForecast(method, values);
  }

  /// Rolling-origin backtest of every candidate model.
  ///
  /// The origins are the most recent complete bins before [now]. Each origin is
  /// forecast using only the records that precede it.
  BacktestReport backtest({
    required List<ForecastRecord> records,
    List<ForecastRecord> history = const [],
    required ForecastGranularity granularity,
    required DateTime from,
    required DateTime to,
    required DateTime now,
  }) {
    final all = dedupeRecords([...history, ...records]);
    final today = dayStart(now);
    final signResolution = determineSign(all);
    final sign = signResolution == SignResolution.negative ? -1.0 : 1.0;

    final visible = <_ObservedBin>[
      for (final range in buildForecastRanges(granularity, from, to))
        _observeRange(all, range, today, sign, signResolution, addDays(today, 1)),
    ];
    final universe = _fitting.binUniverse(all, granularity, visible, today);
    final dayIndex = _DailyTotals.build(all, sign);

    return _fitting.replay(
      all: all,
      granularity: granularity,
      today: today,
      sign: sign,
      universe: universe,
      dayIndex: dayIndex,
    );
  }

  _IntervalChoice _selectionFor(
    BacktestReport report,
    ForecastMethod method, {
    required bool usable,
  }) {
    if (!usable) {
      // No variable history at all: the recurring projection is the answer.
      return const _IntervalChoice(
        method: ForecastMethod.recurringOnly,
        sigma: 0,
      );
    }
    return _IntervalChoice(method: method, sigma: _fitting.intervalSigma(report));
  }

  ForecastResult _observedOnly(
    ForecastGranularity granularity,
    List<_ObservedBin> visible,
    double sign,
    ForecastDisabledReason reason,
  ) {
    return ForecastResult.observedOnly(
      granularity: granularity,
      sign: sign,
      reason: reason,
      bins: visible
          .map((vb) => ForecastBin(
                start: vb.range.start,
                endExclusive: vb.range.endExclusive,
                observedUntilExclusive: vb.range.endExclusive,
                observed: vb.observed,
                days: vb.range.days,
                daysObserved: vb.daysObserved,
                isFuture: vb.isFuture,
                isPartial: vb.isPartial,
              ))
          .toList(growable: false),
    );
  }
}

class _IntervalChoice {
  final ForecastMethod method;

  /// Width driver for the 80% interval.
  final double sigma;

  const _IntervalChoice({required this.method, required this.sigma});
}

/// The model an interval resolved to, and its per-model estimates.
class _IntervalForecast {
  final ForecastMethod method;
  final Map<ForecastMethod, List<double>> values;

  const _IntervalForecast(this.method, this.values);
}
