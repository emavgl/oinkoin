import 'dart:math' as math;

import 'daily-series.dart';
import 'ema-forecasting.dart';
import 'ets-forecaster.dart';
import 'forecast-bins.dart';
import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'intermittent-forecaster.dart';
import 'variable-forecaster.dart';

/// One rolling-origin backtest observation.
///
/// Every past bin is forecast using **only** information available before it
/// started, then compared with what actually happened. This is the only honest
/// way to pick a model: fitting on the whole history and scoring on the same
/// history always looks good.
class BacktestRow {
  final DateTime start;
  final DateTime endExclusive;
  final int days;

  /// Actual amounts (magnitudes) recorded in the bin.
  final double actualTotal;
  final double actualRecurring;
  final double actualVariable;

  /// Variable estimate per candidate model.
  final Map<ForecastMethod, double> variableForecast;

  /// Recurring amount projected forward for the bin (deterministic part).
  final double recurringForecast;

  BacktestRow({
    required this.start,
    required this.endExclusive,
    required this.days,
    required this.actualTotal,
    required this.actualRecurring,
    required this.actualVariable,
    required this.variableForecast,
    required this.recurringForecast,
  });

  double totalForecastFor(ForecastMethod method) =>
      (variableForecast[method] ?? 0) + recurringForecast;

  double errorFor(ForecastMethod method) =>
      totalForecastFor(method) - actualTotal;

  @override
  String toString() => 'BacktestRow($start, actual=$actualTotal, '
      'forecasts=$variableForecast, recurring=$recurringForecast)';
}

/// Aggregated accuracy of every candidate model.
class BacktestReport {
  final List<BacktestRow> rows;
  final Map<ForecastMethod, double> maeByMethod;
  final Map<ForecastMethod, double> rmseByMethod;
  final Map<ForecastMethod, double> biasByMethod;
  final Map<ForecastMethod, double> maseByMethod;

  /// Median absolute error per layer: the ranking statistic that is robust to
  /// one-off purchases.
  final Map<ForecastMethod, double> medianAbsErrorByMethod;

  /// Mean actual bin total, used for the relative-error thresholds.
  final double meanActual;

  /// Combination weights (normalised). Empty when combination is disabled.
  final Map<ForecastMethod, double> weights;

  const BacktestReport({
    required this.rows,
    required this.maeByMethod,
    required this.rmseByMethod,
    required this.biasByMethod,
    required this.maseByMethod,
    required this.meanActual,
    this.medianAbsErrorByMethod = const {},
    this.weights = const {},
  });

  int get samples => rows.length;

  static const BacktestReport empty = BacktestReport(
    rows: [],
    maeByMethod: {},
    rmseByMethod: {},
    biasByMethod: {},
    maseByMethod: {},
    medianAbsErrorByMethod: {},
    meanActual: 0,
  );

  @override
  String toString() => 'BacktestReport(n=$samples, MAE=$maeByMethod)';
}

/// Everything one chart needs: the engine's own choice plus every layer, so
/// debug views and the benchmark can compare them without recomputing the
/// backtest.
class ForecastBundle {
  /// The result the chart should draw.
  final ForecastResult selected;

  /// One result per candidate layer (same bins, same recurring part).
  final Map<ForecastMethod, ForecastResult> byMethod;

  /// Observed values only, used when the parent disables forecasts.
  final ForecastResult observedOnly;

  /// Rolling-origin accuracy of the layers.
  final BacktestReport report;

  const ForecastBundle({
    required this.selected,
    required this.byMethod,
    required this.observedOnly,
    required this.report,
  });
}

class _VisibleBin {
  final ForecastRange range;
  final DateTime observedUntil;
  final double observed;
  final int daysObserved;
  final bool isFuture;
  final bool isPartial;
  final bool needsForecast;

  const _VisibleBin({
    required this.range,
    required this.observedUntil,
    required this.observed,
    required this.daysObserved,
    required this.isFuture,
    required this.isPartial,
    required this.needsForecast,
  });
}

class _TrainContext {
  final DailySeries train;
  final PaceEstimate pace;
  final List<BinObservation> historyBins;

  const _TrainContext(this.train, this.pace, this.historyBins);
}

class _Split {
  final double variable;
  final double recurring;
  final int days;

  const _Split(this.variable, this.recurring, this.days);

  double get total => variable + recurring;

  bool get isEmpty => variable == 0 && recurring == 0;
}

/// Day -> amortised amounts, built once per forecast so bin sums never scan the
/// whole record list again (that would be O(bins x records)).
class _DayIndex {
  final Map<int, double> variable = {};
  final Map<int, double> recurring = {};

  static _DayIndex build(List<ForecastRecord> records, double sign) {
    final index = _DayIndex();
    for (final r in records) {
      final magnitude = r.value * sign;
      if (magnitude < 0) continue;
      final day = dayNumber(r.date);
      final target = r.isRecurring ? index.recurring : index.variable;
      target[day] = (target[day] ?? 0) + magnitude;
    }
    return index;
  }

  _Split splitRange(DateTime start, DateTime endExclusive) {
    final from = dayNumber(start);
    final to = dayNumber(endExclusive);
    if (to <= from) return const _Split(0, 0, 0);
    var variableSum = 0.0;
    var recurringSum = 0.0;
    for (var d = from; d < to; d++) {
      final v = variable[d];
      if (v != null) variableSum += v;
      final r = recurring[d];
      if (r != null) recurringSum += r;
    }
    return _Split(variableSum, recurringSum, to - from);
  }
}

/// Recurring amounts for every future day: the ones the app already generated
/// plus the ones inferred from the past pattern. Built once per horizon.
class _RecurringAmounts {
  final Map<int, double> byDay;

  const _RecurringAmounts(this.byDay);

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

  static _RecurringAmounts build(
    List<ForecastRecord> records,
    DateTime cutoff,
    DateTime horizonEndExclusive,
    double sign,
    ForecastSettings settings,
  ) {
    final cutoffDay = dayNumber(cutoff);
    final byDay = <int, double>{};

    // Deterministic: occurrences the app already generated and the caller
    // passed in as future records.
    for (final r in records) {
      if (!r.isRecurring) continue;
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

    return _RecurringAmounts(byDay);
  }
}

/// Combines the layers with a per-bin median instead of picking one.
///
/// Forecast combination is the most robust choice when the models fail in
/// different ways, and a *median* also rejects a single layer going wild on an
/// unusual window.
class EnsembleModel extends VariableForecastModel {
  final List<VariableForecastModel> members;

  EnsembleModel([List<VariableForecastModel>? members])
      : members = members ??
            [
              AverageModel(),
              ProfileModel(),
              SeasonalNaiveModel(),
              CrostonTsbModel(),
            ];

  @override
  ForecastMethod get method => ForecastMethod.ensemble;

  @override
  bool isApplicable(VariableForecastContext ctx) =>
      members.where((m) => m.isApplicable(ctx)).length >= 2;

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    final active = members.where((m) => m.isApplicable(ctx)).toList();
    if (active.isEmpty) return List<double>.filled(ctx.visibleBins.length, 0);
    final forecasts = active.map((m) => m.forecastBins(ctx)).toList();
    return List<double>.generate(
      ctx.visibleBins.length,
      (i) => m.median([for (final f in forecasts) f[i]]),
    );
  }
}

/// Layer 1 + 3: average multiplied by the day-of-week profile.
class ProfileModel extends VariableForecastModel {
  @override
  ForecastMethod get method => ForecastMethod.profile;

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    return ctx.visibleBins.map((bin) {
      var sum = 0.0;
      for (var d = dayNumber(bin.start);
          d < dayNumber(bin.endExclusive);
          d++) {
        sum += ctx.pace.dailyRate *
            ctx.pace.weekdayFactors[weekdayOfDayNumber(d) - 1];
      }
      return sum;
    }).toList(growable: false);
  }
}

/// Layer 2: "the same bin in the previous cycles".
///
/// For a weekly bin this is "the 22-28 bin of the previous months", which
/// automatically captures salary-day and rent-day effects without modelling
/// them. Estimates are computed on the per-day rate so bins with a different
/// number of days (a 2-day "29-end" bin vs a 3-day one) stay comparable.
class SeasonalNaiveModel extends VariableForecastModel {
  @override
  ForecastMethod get method => ForecastMethod.seasonalNaive;

  @override
  bool isApplicable(VariableForecastContext ctx) => ctx.historyBins.isNotEmpty;

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    final cycles = ctx.settings.seasonalCycles;
    final byPosition = <int, List<BinObservation>>{};
    for (final bin in ctx.historyBins) {
      byPosition.putIfAbsent(bin.positionInCycle, () => []).add(bin);
    }
    for (final list in byPosition.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }

    return ctx.visibleBins.map((bin) {
      final pos = positionInCycle(ctx.granularity, bin.start);
      final cycle = cycleStartOf(ctx.granularity, bin.start);
      final candidates = (byPosition[pos] ?? const <BinObservation>[])
          .where((o) => o.start.isBefore(cycle))
          .toList(growable: false);

      if (candidates.isEmpty) {
        // No previous cycle: fall back to the flat profile.
        return ctx.pace.dailyRate * bin.days;
      }

      final recent = candidates.length <= cycles
          ? candidates
          : candidates.sublist(candidates.length - cycles);

      final values = <double>[];
      final weights = <double>[];
      var weight = 1.0;
      for (var i = recent.length - 1; i >= 0; i--) {
        values.add(recent[i].variablePerDay);
        weights.add(weight);
        weight *= 0.6;
      }

      final rate = m.weightedMedian(values, weights);
      if (rate <= 0) {
        return ctx.pace.dailyRate * bin.days;
      }
      return rate * bin.days;
    }).toList(growable: false);
  }
}

/// Forecast engine for the statistics bar chart.
///
/// The pipeline is layered, from deterministic to statistical:
///
/// 0. **Recurring projection** — rent, salary, subscriptions are *known*, not
///    estimated.
/// 1. **Pace** — robust per-day rate of variable spending.
/// 2. **Seasonal naive** — the same bin position in the previous cycles.
/// 3. **Weekday profile** — multiplicative day-of-week factors.
/// 4. **Holt-Winters** — damped trend + weekly seasonality.
/// 5. **Croston/TSB** — for sparse series.
///
/// The deterministic part is always added; the variable part comes from a
/// single layer, chosen per user by a rolling-origin backtest on that user's
/// own history.
class SpendingForecaster {
  final ForecastSettings settings;
  final List<VariableForecastModel> models;

  SpendingForecaster({
    this.settings = const ForecastSettings(),
    List<VariableForecastModel>? models,
  }) : models = models ?? defaultModels();

  static List<VariableForecastModel> defaultModels() => [
        RecurringOnlyModel(),
        AverageModel(),
        MedianModel(),
        ProfileModel(),
        SeasonalNaiveModel(),
        EmaForecastingModel(),
        HoltWintersModel(),
        CrostonTsbModel(),
        EnsembleModel(),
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
    return forecastAll(
      records: records,
      history: history,
      granularity: granularity,
      from: from,
      to: to,
      now: now,
      methodOverride: methodOverride,
    ).selected;
  }

  /// Runs the backtest once and composes every layer on the same bins.
  ForecastBundle forecastAll({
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

    final visible = <_VisibleBin>[
      for (final range in visibleRanges)
        _observeAll(all, range, today, sign, signResolution, cutoff),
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
        byMethod: const {},
        observedOnly: observedOnly,
        report: BacktestReport.empty,
      );
    }

    final dayIndex = _DayIndex.build(all, sign);
    final universe = _binUniverse(all, granularity, visible, today);
    final horizonEnd = visibleRanges.last.endExclusive;
    final recurringFull = _RecurringAmounts.build(
      all,
      cutoff,
      horizonEnd,
      sign,
      settings,
    );

    final context = _buildContext(
      all: all,
      granularity: granularity,
      cutoff: cutoff,
      universeBins: universe,
      sign: sign,
      dayIndex: dayIndex,
    );

    final report = _runBacktest(
      all: all,
      granularity: granularity,
      today: today,
      sign: sign,
      universe: universe,
      dayIndex: dayIndex,
    );

    final selection = _selectModel(report, context,
        force: methodOverride, granularity: granularity);
    final variableForecasts = _forecastAllModels(
      context,
      granularity,
      visibleRanges,
      windows: _windows(visibleRanges, cutoff),
    );

    final blended =
        _blend(report.weights, variableForecasts, visibleRanges.length);
    if (blended != null) {
      variableForecasts[ForecastMethod.weighted] = blended;
    }

    final byMethod = <ForecastMethod, ForecastResult>{};
    for (final entry in variableForecasts.entries) {
      byMethod[entry.key] = _compose(
        granularity: granularity,
        sign: sign,
        visible: visible,
        variable: entry.value,
        recurring: recurringFull,
        method: entry.key,
        sigma: _sigmaFor(report, entry.key),
        confidence:
            selection.method == entry.key ? selection.confidence : ForecastConfidence.none,
        quality: selection.method == entry.key ? selection.quality : null,
        pace: context.pace,
      );
    }
    if (blended != null) {
      byMethod[ForecastMethod.weighted] = _compose(
        granularity: granularity,
        sign: sign,
        visible: visible,
        variable: blended,
        recurring: recurringFull,
        method: ForecastMethod.weighted,
        sigma: _sigmaFor(report, ForecastMethod.weighted),
        confidence: selection.method == ForecastMethod.weighted
            ? selection.confidence
            : ForecastConfidence.none,
        quality: selection.method == ForecastMethod.weighted
            ? selection.quality
            : null,
        pace: context.pace,
      );
    }

    final selectedVariable =
        variableForecasts[selection.method] ?? _zeros(visibleRanges.length);
    final selected = _compose(
      granularity: granularity,
      sign: sign,
      visible: visible,
      variable: selectedVariable,
      recurring: recurringFull,
      method: selection.method,
      sigma: selection.sigma,
      confidence: selection.confidence,
      quality: selection.quality,
      pace: context.pace,
    );

    return ForecastBundle(
      selected: selected,
      byMethod: byMethod,
      observedOnly: observedOnly,
      report: report,
    );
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

    final visible = <_VisibleBin>[
      for (final range in buildForecastRanges(granularity, from, to))
        _observeAll(all, range, today, sign, signResolution, addDays(today, 1)),
    ];
    final universe = _binUniverse(all, granularity, visible, today);
    final dayIndex = _DayIndex.build(all, sign);

    return _runBacktest(
      all: all,
      granularity: granularity,
      today: today,
      sign: sign,
      universe: universe,
      dayIndex: dayIndex,
    );
  }

  // ---------------------------------------------------------------------------
  // Bin composition
  // ---------------------------------------------------------------------------

  ForecastResult _compose({
    required ForecastGranularity granularity,
    required double sign,
    required List<_VisibleBin> visible,
    required List<double> variable,
    required _RecurringAmounts recurring,
    required ForecastMethod method,
    required double sigma,
    required ForecastConfidence confidence,
    required ForecastQuality? quality,
    required PaceEstimate pace,
  }) {
    final bins = <ForecastBin>[];
    var forecastIndex = 0;

    for (var i = 0; i < visible.length; i++) {
      final vb = visible[i];
      final range = vb.range;
      final observedUntil = vb.observedUntil;

      if (!vb.needsForecast) {
        bins.add(ForecastBin(
          start: range.start,
          endExclusive: range.endExclusive,
          observedUntilExclusive: range.endExclusive,
          observed: vb.observed,
          days: range.days,
          daysObserved: range.days,
          isFuture: false,
          isPartial: false,
        ));
        continue;
      }

      forecastIndex++;
      if (forecastIndex > settings.maxForecastHorizonBins) {
        bins.add(ForecastBin(
          start: range.start,
          endExclusive: range.endExclusive,
          observedUntilExclusive: observedUntil,
          observed: vb.observed,
          days: range.days,
          daysObserved: vb.daysObserved,
          isFuture: vb.isFuture,
          isPartial: vb.isPartial,
        ));
        continue;
      }

      final recurringAmount =
          recurring.sumInRange(range.start, range.endExclusive);
      final variableAmount =
          (i < variable.length && variable[i].isFinite && variable[i] > 0)
              ? variable[i]
              : 0.0;
      final total = recurringAmount + variableAmount;

      final remainingDays = daysBetween(
        range.start.isBefore(observedUntil) ? observedUntil : range.start,
        range.endExclusive,
      );
      final horizon = vb.isFuture
          ? forecastIndex.toDouble()
          : math.max(0.15, remainingDays / math.max(1, range.days));

      final halfWidth = sigma * math.sqrt(horizon) * settings.intervalZ;

      bins.add(ForecastBin(
        start: range.start,
        endExclusive: range.endExclusive,
        observedUntilExclusive: observedUntil,
        observed: vb.observed,
        forecast: total,
        low: math.max(0.0, total - halfWidth),
        high: total + halfWidth,
        recurringForecast: recurringAmount,
        variableForecast: variableAmount,
        days: range.days,
        daysObserved: vb.daysObserved,
        isFuture: vb.isFuture,
        isPartial: vb.isPartial,
        confidence: confidence,
      ));
    }

    return ForecastResult(
      granularity: granularity,
      bins: bins,
      sign: sign,
      method: method,
      confidence: confidence,
      quality: quality,
      variableDailyRate: pace.dailyRate,
    );
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  List<double> _zeros(int n) => List<double>.filled(n, 0);

  /// Weighted blend of the layers, renormalised over the ones that are
  /// available for the final window (a layer can be applicable during the
  /// backtest but not for the window being drawn).
  List<double>? _blend(
    Map<ForecastMethod, double> weights,
    Map<ForecastMethod, List<double>> forecasts,
    int length,
  ) {
    if (weights.isEmpty) return null;
    var available = 0.0;
    for (final entry in weights.entries) {
      if (forecasts.containsKey(entry.key)) available += entry.value;
    }
    if (available <= 0) return null;

    final out = List<double>.filled(length, 0);
    for (final entry in weights.entries) {
      final series = forecasts[entry.key];
      if (series == null) continue;
      final weight = entry.value / available;
      for (var i = 0; i < length; i++) {
        out[i] += weight * series[i];
      }
    }
    return out;
  }

  _VisibleBin _observeAll(
    List<ForecastRecord> all,
    ForecastRange range,
    DateTime today,
    double sign,
    SignResolution signResolution,
    DateTime cutoff,
  ) {
    if (signResolution == SignResolution.empty) {
      return _VisibleBin(
        range: range,
        observedUntil: range.start,
        observed: 0,
        daysObserved: 0,
        isFuture: dayNumber(range.start) > dayNumber(today),
        isPartial: false,
        needsForecast: false,
      );
    }

    final observedUntil =
        range.endExclusive.isBefore(cutoff) ? range.endExclusive : cutoff;
    final from = dayNumber(range.start);
    final to = dayNumber(observedUntil);
    var observed = 0.0;
    for (final r in all) {
      final d = dayNumber(r.date);
      if (d < from || d >= to) continue;
      final magnitude = r.value * sign;
      if (magnitude > 0) observed += magnitude;
    }

    final isFuture = dayNumber(range.start) > dayNumber(today);
    final isPartial = !isFuture &&
        dayNumber(range.endExclusive) > dayNumber(today) + 1;

    return _VisibleBin(
      range: range,
      observedUntil: observedUntil,
      observed: observed,
      daysObserved: math.max(0, to - from),
      isFuture: isFuture,
      isPartial: isPartial,
      needsForecast: dayNumber(range.endExclusive) > dayNumber(today) + 1,
    );
  }

  _TrainContext _buildContext({
    required List<ForecastRecord> all,
    required ForecastGranularity granularity,
    required DateTime cutoff,
    required List<ForecastRange> universeBins,
    required double sign,
    required _DayIndex dayIndex,
  }) {
    final cutoffDay = dayNumber(cutoff);
    final firstRecordDay = all.isEmpty
        ? null
        : all.map((r) => dayNumber(r.date)).reduce(math.min);

    var trainStartDay = cutoffDay - settings.trainWindowDays;
    if (firstRecordDay != null && firstRecordDay > trainStartDay) {
      trainStartDay = firstRecordDay;
    }

    final before =
        all.where((r) => dayNumber(r.date) < cutoffDay).toList(growable: false);
    final train = buildDailySeries(
      before,
      dateFromDayNumber(trainStartDay),
      cutoff,
      sign,
    );
    final pace = estimatePace(train, settings);

    final historyBins = <BinObservation>[];
    for (final bin in universeBins) {
      if (dayNumber(bin.endExclusive) > cutoffDay) continue;
      final split = dayIndex.splitRange(bin.start, bin.endExclusive);
      historyBins.add(BinObservation(
        start: bin.start,
        endExclusive: bin.endExclusive,
        days: bin.days,
        variable: split.variable,
        recurring: split.recurring,
        cycleStart: cycleStartOf(granularity, bin.start),
        positionInCycle: positionInCycle(granularity, bin.start),
      ));
    }

    return _TrainContext(train, pace, historyBins);
  }

  VariableForecastContext _variableContext(
    _TrainContext context,
    ForecastGranularity granularity,
    List<ForecastRange> visibleBins, {
    List<ForecastWindow>? windows,
  }) {
    return VariableForecastContext(
      granularity: granularity,
      train: context.train,
      visibleBins: visibleBins,
      windows: windows ??
          [
            for (final bin in visibleBins)
              ForecastWindow(bin.start, bin.endExclusive),
          ],
      historyBins: context.historyBins,
      settings: settings,
      pace: context.pace,
    );
  }

  /// Part of each visible bin that still has to be estimated.
  List<ForecastWindow> _windows(
      List<ForecastRange> ranges, DateTime cutoff) {
    return [
      for (final range in ranges)
        ForecastWindow(
          range.start.isBefore(cutoff) ? cutoff : range.start,
          range.endExclusive,
        ),
    ];
  }

  Map<ForecastMethod, List<double>> _forecastAllModels(
    _TrainContext context,
    ForecastGranularity granularity,
    List<ForecastRange> visibleBins, {
    List<ForecastWindow>? windows,
  }) {
    final ctx = _variableContext(context, granularity, visibleBins,
        windows: windows);
    final out = <ForecastMethod, List<double>>{};
    for (final model in models) {
      if (!_isApplicable(model, ctx)) continue;
      final values = model.forecastBins(ctx);
      out[model.method] = List<double>.generate(
        visibleBins.length,
        (i) => i < values.length && values[i].isFinite && values[i] > 0
            ? values[i]
            : 0,
      );
    }
    return out;
  }

  bool _isApplicable(VariableForecastModel model, VariableForecastContext ctx) {
    if (!model.isApplicable(ctx)) return false;
    if (model is RecurringOnlyModel) return true;
    return ctx.train.variableActiveDays >= math.min(settings.minActiveDays, 3);
  }

  BacktestReport _runBacktest({
    required List<ForecastRecord> all,
    required ForecastGranularity granularity,
    required DateTime today,
    required double sign,
    required List<ForecastRange> universe,
    required _DayIndex dayIndex,
  }) {
    final todayDay = dayNumber(today);
    final origins = universe
        .where((b) => dayNumber(b.endExclusive) <= todayDay)
        .toList(growable: false);
    if (origins.isEmpty) return BacktestReport.empty;

    final selectedOrigins = origins.length <= settings.backtestBins
        ? origins
        : origins.sublist(origins.length - settings.backtestBins);

    final firstRecordDay =
        all.isEmpty ? null : all.map((r) => dayNumber(r.date)).reduce(math.min);

    final rows = <BacktestRow>[];

    for (final origin in selectedOrigins) {
      final originDay = dayNumber(origin.start);
      if (firstRecordDay != null && originDay <= firstRecordDay) continue;

      final context = _buildContext(
        all: all,
        granularity: granularity,
        cutoff: origin.start,
        universeBins: universe,
        sign: sign,
        dayIndex: dayIndex,
      );

      if (context.train.variableActiveDays < settings.minActiveDays) {
        // Not enough variable history to evaluate the statistical layers for
        // this origin; recurring-only would win by accident.
        continue;
      }

      final ctx = _variableContext(context, granularity, [origin]);
      final forecastByModel = <ForecastMethod, double>{};
      for (final model in models) {
        if (!_isApplicable(model, ctx)) continue;
        final values = model.forecastBins(ctx);
        forecastByModel[model.method] = values.isEmpty ? 0 : values.first;
      }
      forecastByModel.putIfAbsent(ForecastMethod.recurringOnly, () => 0);

      final recurring = _RecurringAmounts.build(
        all.where((r) => dayNumber(r.date) < originDay).toList(growable: false),
        origin.start,
        origin.endExclusive,
        sign,
        settings,
      ).sumInRange(origin.start, origin.endExclusive);

      final split = dayIndex.splitRange(origin.start, origin.endExclusive);

      rows.add(BacktestRow(
        start: origin.start,
        endExclusive: origin.endExclusive,
        days: origin.days,
        actualTotal: split.total,
        actualRecurring: split.recurring,
        actualVariable: split.variable,
        variableForecast: forecastByModel,
        recurringForecast: recurring,
      ));
    }

    return _aggregate(rows);
  }

  /// Window of bins used both as training history and as backtest origins:
  /// enough previous cycles for the seasonal layer, enough bins for the
  /// rolling backtest.
  List<ForecastRange> _binUniverse(
    List<ForecastRecord> all,
    ForecastGranularity granularity,
    List<_VisibleBin> visible,
    DateTime today,
  ) {
    if (visible.isEmpty) return const [];
    final firstRange = visible.first.range;
    final horizonEnd = visible.last.range.endExclusive;

    var start = cycleStartOf(granularity, firstRange.start);
    for (var i = 0; i < settings.seasonalCycles; i++) {
      start = previousCycleStart(granularity, start);
    }

    var backtestStart = firstRange.start;
    for (var i = 0; i < settings.backtestBins; i++) {
      backtestStart = previousBinStart(granularity, backtestStart);
    }
    if (backtestStart.isBefore(start)) start = backtestStart;

    if (all.isNotEmpty) {
      final firstRecordDay = all.map((r) => dayNumber(r.date)).reduce(math.min);
      final firstRecord = dateFromDayNumber(firstRecordDay);
      if (firstRecord.isAfter(start)) {
        start = previousBinStart(granularity, firstRecord);
      }
    }

    return enumerateBins(granularity, start, horizonEnd);
  }

  double _sigmaFor(BacktestReport report, ForecastMethod method) {
    if (report.rows.length < 3) return 0;
    final residuals = report.rows
        .map((row) => row.errorFor(method))
        .toList(growable: false);
    return m.robustSigma(residuals);
  }

  _Selection _selectModel(
    BacktestReport report,
    _TrainContext context, {
    ForecastMethod? force,
    ForecastGranularity? granularity,
  }) {
    // Without a backtest the reported method must still describe what produced
    // the number: with no variable history that is the recurring projection.
    final fallback = context.train.variableActiveDays < settings.minActiveDays
        ? ForecastMethod.recurringOnly
        : ForecastMethod.average;

    if (report.samples == 0) {
      return _Selection(
        method: fallback,
        confidence: ForecastConfidence.none,
        sigma: 0,
        quality: null,
      );
    }

    // A layer is only a candidate if it could run on most of the backtest
    // origins. The recurring null model, for instance, is applicable only
    // while the user has no variable history: scored on those few origins it
    // gets a near-zero error and would win every race.
    final minimumCoverage = report.rows.length * 0.6;
    final mae = <ForecastMethod, double>{
      for (final method in report.maeByMethod.keys)
        if (_applicableRows(report.rows, method).length >= minimumCoverage &&
            _selectionScore(report.rows, method).isFinite)
          method: _selectionScore(report.rows, method),
    };
    if (mae.isEmpty) {
      return _Selection(
        method: fallback,
        confidence: ForecastConfidence.none,
        sigma: 0,
        quality: null,
      );
    }

    final chosen = force ?? _pickMethod(mae, granularity);
    final sigma = _sigmaFor(report, chosen);
    final meanActual = report.meanActual;
    final relativeMae = meanActual > 0
        ? (report.maeByMethod[chosen] ?? 0) / meanActual
        : 1.0;

    ForecastConfidence confidence;
    if (report.samples < settings.minBacktestSamples || sigma <= 0) {
      confidence = ForecastConfidence.none;
    } else if (relativeMae <= 0.2 && report.samples >= 6) {
      confidence = ForecastConfidence.high;
    } else if (relativeMae <= 0.4) {
      confidence = ForecastConfidence.medium;
    } else {
      confidence = ForecastConfidence.low;
    }

    return _Selection(
      method: chosen,
      confidence: confidence,
      sigma: sigma,
      quality: ForecastQuality(
        method: chosen,
        samples: report.samples,
        mae: report.maeByMethod[chosen] ?? 0,
        rmse: report.rmseByMethod[chosen] ?? 0,
        mase: report.maseByMethod[chosen] ?? 0,
        bias: report.biasByMethod[chosen] ?? 0,
        coverage: _coverage(report, chosen, sigma),
        maeByMethod: report.maeByMethod,
      ),
    );
  }

  /// Lowest MAE wins; a simpler layer is preferred when it is within
  /// [ForecastSettings.methodSwitchMargin] of the best one.
  ForecastMethod _pickMethod(
    Map<ForecastMethod, double> mae,
    ForecastGranularity? granularity,
  ) {
    final sorted = mae.entries.toList()
      ..sort((a, b) {
        final byMae = a.value.compareTo(b.value);
        if (byMae != 0) return byMae;
        return a.key.index.compareTo(b.key.index);
      });

    final best = sorted.first;

    // On weekly bins the plain robust average is measurably better than the
    // per-user race, in both halves of the validation period (median absolute
    // error of the projected month total: 181 vs 194 early, 243 vs 294 late).
    // So weekly bins get a lazy selector: they only leave the average when
    // another layer is clearly better. This check runs before the generic one
    // because that one returns the first *simple* layer within a small margin,
    // which would decide the question before we get here.
    if (granularity == ForecastGranularity.week) {
      final average = mae[ForecastMethod.average];
      // A layer with a zero score found a perfect fit (typically the recurring
      // null model before the user had any variable spending); keep it instead
      // of forcing an average that would invent spending. Note that
      // `0 * double.infinity` is NaN, hence the explicit branch.
      final limit = best.value <= 1e-9
          ? -1.0
          : best.value * (1 + settings.weekBinSwitchMargin);
      if (average != null && average <= limit) {
        return ForecastMethod.average;
      }
    }

    final threshold = best.value * (1 + settings.methodSwitchMargin);
    for (final model in models) {
      final value = mae[model.method];
      if (value == null) continue;
      if (value <= threshold) return model.method;
    }
    return best.key;
  }

  double _coverage(BacktestReport report, ForecastMethod method, double sigma) {
    if (report.rows.isEmpty || sigma <= 0) return 0;
    final halfWidth = sigma * settings.intervalZ;
    var hits = 0;
    for (final row in report.rows) {
      if (row.errorFor(method).abs() <= halfWidth) hits++;
    }
    return hits / report.rows.length;
  }

  BacktestReport _aggregate(List<BacktestRow> rows) {
    if (rows.isEmpty) return BacktestReport.empty;

    final methods = <ForecastMethod>{};
    for (final row in rows) {
      methods.addAll(row.variableForecast.keys);
    }

    // Provisional per-layer accuracy, used to derive the combination weights.
    // The median is used so that a single 10k purchase cannot decide the
    // weights for every other bin.
    final provisionalScore = <ForecastMethod, double>{
      for (final method in methods) method: _selectionScore(rows, method),
    };

    final weights = settings.enableCombination
        ? _weightsFromScore(provisionalScore)
        : <ForecastMethod, double>{};

    if (weights.isNotEmpty) {
      for (final row in rows) {
        var blend = 0.0;
        weights.forEach((method, weight) {
          blend += weight * (row.variableForecast[method] ?? 0);
        });
        row.variableForecast[ForecastMethod.weighted] = blend;
      }
      methods.add(ForecastMethod.weighted);
    }

    final mae = <ForecastMethod, double>{};
    final rmse = <ForecastMethod, double>{};
    final bias = <ForecastMethod, double>{};

    for (final method in methods) {
      var absSum = 0.0;
      var sqSum = 0.0;
      var biasSum = 0.0;
      for (final row in rows) {
        final error = row.errorFor(method);
        absSum += error.abs();
        sqSum += error * error;
        biasSum += error;
      }
      final n = rows.length;
      mae[method] = absSum / n;
      rmse[method] = math.sqrt(sqSum / n);
      bias[method] = biasSum / n;
    }

    final medianAbs = <ForecastMethod, double>{
      for (final method in methods) method: _medianAbsErrorFor(rows, method),
    };

    // MASE is scaled by the seasonal naive error, the standard benchmark for
    // seasonal series.
    final benchmark = mae[ForecastMethod.seasonalNaive] ?? 0;
    final scale = benchmark > 1e-9 ? benchmark : 1e-9;
    final mase = <ForecastMethod, double>{
      for (final entry in mae.entries) entry.key: entry.value / scale,
    };

    final meanActual =
        rows.fold<double>(0, (acc, row) => acc + row.actualTotal) / rows.length;

    return BacktestReport(
      rows: rows,
      maeByMethod: mae,
      rmseByMethod: rmse,
      biasByMethod: bias,
      maseByMethod: mase,
      meanActual: meanActual,
      medianAbsErrorByMethod: medianAbs,
      weights: weights,
    );
  }

  /// Ranking score: robustness to one-offs plus a penalty for systematic bias.
  /// Rows where [method] could actually run.
  ///
  /// A layer that is only applicable on a handful of origins (the recurring
  /// null model before the user had any variable history) must not be scored
  /// on the origins where it was skipped: `errorFor` would read a missing
  /// entry as "forecast zero" and make it look like a competitor.
  List<BacktestRow> _applicableRows(
      List<BacktestRow> rows, ForecastMethod method) {
    return rows
        .where((row) => row.variableForecast.containsKey(method))
        .toList(growable: false);
  }

  double _selectionScore(List<BacktestRow> rows, ForecastMethod method) {
    final applicable = _applicableRows(rows, method);
    if (applicable.isEmpty) return double.infinity;
    final errors = applicable.map((row) => row.errorFor(method)).toList();
    final base = settings.selectionStatistic ==
            ForecastSelectionStatistic.meanAbsolute
        ? errors.fold<double>(0, (a, e) => a + e.abs()) / errors.length
        : m.median(errors.map((e) => e.abs()).toList());
    final bias = errors.fold<double>(0, (a, e) => a + e) / errors.length;
    return base + settings.biasPenalty * bias.abs();
  }

  double _medianAbsErrorFor(List<BacktestRow> rows, ForecastMethod method) {
    final applicable = _applicableRows(rows, method);
    if (applicable.isEmpty) return double.infinity;
    return m.median(
        applicable.map((row) => row.errorFor(method).abs()).toList());
  }

  /// Inverse squared error weights over the layers that are not hopeless.
  ///
  /// Combining forecasts is more robust than picking one: the layers fail in
  /// different ways (the seasonal layer is unstable on noisy series, the flat
  /// average lags a trend), and a weighted blend cancels part of the variance.
  /// Layers worse than 2.5x the best one get zero weight so a broken model
  /// cannot poison the blend.
  Map<ForecastMethod, double> _weightsFromScore(
      Map<ForecastMethod, double> score) {
    final candidates = score.entries
        .where((e) => e.value.isFinite && e.value > 1e-9)
        .toList(growable: false);
    if (candidates.length < 2) return const {};

    final best = candidates.map((e) => e.value).reduce(math.min);
    final cutoff = best * settings.blendCutoff + 1e-9;
    final kept = candidates.where((e) => e.value <= cutoff).toList();
    if (kept.isEmpty) return const {};
    if (kept.length == 1) return {kept.first.key: 1.0};

    var total = 0.0;
    final weights = <ForecastMethod, double>{};
    for (final entry in kept) {
      final weight = 1.0 / (entry.value * entry.value);
      weights[entry.key] = weight;
      total += weight;
    }
    if (total <= 0) return const {};
    return {
      for (final entry in weights.entries) entry.key: entry.value / total,
    };
  }

  ForecastResult _observedOnly(
    ForecastGranularity granularity,
    List<_VisibleBin> visible,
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

class _Selection {
  final ForecastMethod method;
  final ForecastConfidence confidence;
  final double sigma;
  final ForecastQuality? quality;

  const _Selection({
    required this.method,
    required this.confidence,
    required this.sigma,
    required this.quality,
  });
}
