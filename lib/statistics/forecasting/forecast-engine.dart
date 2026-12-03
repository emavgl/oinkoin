import 'dart:math' as math;

import 'daily-series.dart';
import 'ema-forecasting.dart';
import 'forecast-bins.dart';
import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'variable-forecaster.dart';

/// Residuals of the rolling-origin backtest: how wrong the chosen model was on
/// the most recent complete bins.
///
/// That is all the engine needs from the backtest now that the model is fixed
/// per interval: the residuals size the 80% interval. Ranking the layers was
/// removed, so their individual scores are not computed either.
class BacktestReport {
  /// `forecast - actual` per replayed bin.
  final List<double> residuals;

  const BacktestReport(this.residuals);

  static const BacktestReport empty = BacktestReport([]);

  int get samples => residuals.length;

  @override
  String toString() => 'BacktestReport(n=$samples)';
}

/// Everything one chart needs, plus the per-layer results for the benchmark.
class ForecastBundle {
  /// The result the chart should draw.
  final ForecastResult selected;

  /// One result per layer, computed on first access.
  ///
  /// The app only needs [selected]; rebuilding every layer on each chart
  /// refresh would be wasted work. The benchmark reads this to compare them.
  Map<ForecastMethod, ForecastResult> get byMethod => _byMethodBuilder();
  final Map<ForecastMethod, ForecastResult> Function() _byMethodBuilder;

  /// Observed values only, used when the parent disables forecasts.
  final ForecastResult observedOnly;

  ForecastBundle({
    required this.selected,
    required this.observedOnly,
    required Map<ForecastMethod, ForecastResult> Function() byMethodBuilder,
  }) : _byMethodBuilder = byMethodBuilder;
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

  static _RecurringAmounts build(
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

    return _RecurringAmounts(byDay);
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
  /// How many cycles of history the window covers.
  ///
  /// Twelve, not six: a series with a bonus or a double salary in three of the
  /// last six months has a median six-month total far above its normal level,
  /// and the median of twelve lands on it.
  static const int _historyCycles = 12;

  /// Cycles of history each backtest origin replays.
  ///
  /// The backtest only sizes the interval, so the deep history the level needs
  /// is not needed here. Keeping it short stops the cost growing with the
  /// square of [_historyCycles].
  static const int _backtestHistoryCycles = 6;

  final ForecastSettings settings;
  final List<VariableForecastModel> models;

  SpendingForecaster({
    this.settings = const ForecastSettings(),
    List<VariableForecastModel>? models,
  }) : models = models ?? defaultModels();

  static List<VariableForecastModel> defaultModels() => [
        RecurringOnlyModel(),
        AverageModel(),
        EmaForecastingModel(),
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
        byMethodBuilder: () => const {},
        observedOnly: observedOnly,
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

    final windows = _windows(visibleRanges, cutoff);
    var method = _methodFor(granularity);
    var variableForecasts = _forecastAllModels(
      context,
      granularity,
      visibleRanges,
      windows: windows,
      only: {method},
    );

    // The user forced a model that does not apply to this interval: fall back
    // to the built-in choice for the interval, and *recompute* for it. Only
    // resolving the name here would leave the map holding the forced model.
    if (!variableForecasts.containsKey(method) &&
        settings.forcedMethod != null) {
      method = _methodFor(granularity, ignoreForced: true);
      variableForecasts = _forecastAllModels(
        context,
        granularity,
        visibleRanges,
        windows: windows,
        only: {method},
      );
    }

    final selection = _selectionFor(
      report,
      method,
      usable: variableForecasts.containsKey(method),
    );

    final selected = _compose(
      granularity: granularity,
      sign: sign,
      visible: visible,
      variable:
          variableForecasts[selection.method] ?? _zeros(visibleRanges.length),
      recurring: recurringFull,
      method: selection.method,
      sigma: selection.sigma,
      pace: context.pace,
    );

    return ForecastBundle(
      selected: selected,
      observedOnly: observedOnly,
      byMethodBuilder: () {
        final all = _forecastAllModels(
          context,
          granularity,
          visibleRanges,
          windows: windows,
        );
        return {
          for (final entry in all.entries)
            entry.key: _compose(
              granularity: granularity,
              sign: sign,
              visible: visible,
              variable: entry.value,
              recurring: recurringFull,
              method: entry.key,
              sigma: _sigmaFor(report),
              pace: context.pace,
            ),
        };
      },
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

      final remainingDays = daysBetween(
        range.start.isBefore(observedUntil) ? observedUntil : range.start,
        range.endExclusive,
      );

      // The estimate covers the same days the known amounts already sit on, so
      // shrink it by the covered share: a known 500 EUR rent on the 17th is
      // that day's spending, not 500 more on top of the average day.
      final coveredDays = recurring.daysInRange(
        range.start.isBefore(observedUntil) ? observedUntil : range.start,
        range.endExclusive,
      );
      final coverage = remainingDays <= 0
          ? 0.0
          : (coveredDays / remainingDays).clamp(0.0, 1.0);
      final rawVariable =
          (i < variable.length && variable[i].isFinite && variable[i] > 0)
              ? variable[i]
              : 0.0;
      final variableAmount = rawVariable * (1 - coverage);
      final total = recurringAmount + variableAmount;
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
        knownForecast: recurringAmount,
        variableForecast: variableAmount,
        days: range.days,
        daysObserved: vb.daysObserved,
        isFuture: vb.isFuture,
        isPartial: vb.isPartial,
      ));
    }

    return ForecastResult(
      granularity: granularity,
      bins: bins,
      sign: sign,
      method: method,
      variableDailyRate: pace.dailyRate,
    );
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  List<double> _zeros(int n) => List<double>.filled(n, 0);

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
      // A bin that ended before the first record is not a zero, it is "no data
      // yet": the history starts one bin early so the seasonal layers have a
      // comparable bin, and that phantom bin must not enter the samples.
      if (firstRecordDay != null &&
          dayNumber(bin.endExclusive) <= firstRecordDay) {
        continue;
      }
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
    Set<ForecastMethod>? only,
  }) {
    final ctx = _variableContext(context, granularity, visibleBins,
        windows: windows);
    final out = <ForecastMethod, List<double>>{};
    for (final model in models) {
      if (only != null && !only.contains(model.method)) continue;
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

    final residuals = <double>[];

    for (final origin in selectedOrigins) {
      final originDay = dayNumber(origin.start);
      if (firstRecordDay != null && originDay <= firstRecordDay) continue;

      var windowStart = cycleStartOf(granularity, origin.start);
      for (var i = 0; i < _backtestHistoryCycles; i++) {
        windowStart = previousCycleStart(granularity, windowStart);
      }
      final originUniverse = universe
          .where((b) => !b.start.isBefore(windowStart))
          .toList(growable: false);

      final context = _buildContext(
        all: all,
        granularity: granularity,
        cutoff: origin.start,
        universeBins: originUniverse,
        sign: sign,
        dayIndex: dayIndex,
      );

      if (context.train.variableActiveDays < settings.minActiveDays) {
        // Not enough variable history to replay this origin.
        continue;
      }

      // Only the model that will actually be used needs to be replayed: the
      // backtest exists to size the interval, not to rank the layers.
      final ctx = _variableContext(context, granularity, [origin]);
      var model = _modelFor(granularity);
      // Mirror the fallback used when composing the bins, otherwise a forced
      // model that does not apply here would leave the interval at zero.
      if ((model == null || !_isApplicable(model, ctx)) &&
          settings.forcedMethod != null) {
        model = _modelFor(granularity, ignoreForced: true);
      }
      if (model == null || !_isApplicable(model, ctx)) continue;
      final values = model.forecastBins(ctx);
      final variableForecast = values.isEmpty ? 0.0 : values.first;

      final recurring = _RecurringAmounts.build(
        all.where((r) => dayNumber(r.date) < originDay).toList(growable: false),
        origin.start,
        origin.endExclusive,
        sign,
        settings,
      ).sumInRange(origin.start, origin.endExclusive);

      final actual = dayIndex.splitRange(origin.start, origin.endExclusive).total;

      residuals.add(recurring + variableForecast - actual);
    }

    return BacktestReport(residuals);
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

    // Six cycles back: enough for the rolling backtest and for the three
    // same-phase analogues EmaForecasting looks at.
    var start = cycleStartOf(granularity, firstRange.start);
    for (var i = 0; i < _historyCycles; i++) {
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

  double _sigmaFor(BacktestReport report) {
    if (report.samples < 3) return 0;
    return m.robustSigma(report.residuals);
  }

  /// The one model used for each interval.
  ///
  /// Derived on the first half of a real history and confirmed on the second:
  /// a weekly bin is a 7-day sum over a 1-5 week horizon, where the recent
  /// level is the signal; a monthly bin looks a year ahead, where the
  /// same-month analogue plus the recent months (EmaForecasting) does better;
  /// a daily bin is mostly zeros, where the median is the right point
  /// estimate. Racing the layers instead was measurably worse on the projected
  /// total in every view.
  VariableForecastModel? _modelFor(ForecastGranularity granularity,
      {bool ignoreForced = false}) {
    final method = _methodFor(granularity, ignoreForced: ignoreForced);
    for (final model in models) {
      if (model.method == method) return model;
    }
    return null;
  }

  ForecastMethod _methodFor(ForecastGranularity granularity,
          {bool ignoreForced = false}) =>
      (ignoreForced ? null : settings.forcedMethod) ??
      settings.pinnedMethods[granularity] ??
      switch (granularity) {
        // Daily bins used to use the median, which halves the estimate: the
        // median day is ~30% of the mean day, and a projected total built from
        // medians is systematically low. Measured on the reference history,
        // the average is also better on the week total (MAE 197 vs 215).
        ForecastGranularity.day => ForecastMethod.average,
        // Weekly bins: the analogue in its degenerate form, which is the
        // per-position median. Measured equal on the projected total (183
        // against 189) and it is one model instead of two.
        ForecastGranularity.week => ForecastMethod.emaForecasting,
        ForecastGranularity.month => ForecastMethod.emaForecasting,
        ForecastGranularity.year => ForecastMethod.average,
      };

  /// Interval width and confidence for the chosen model.
  ///
  /// There is no longer a race to run: the rolling backtest is kept only to
  /// measure how wrong this one model tends to be, which is what sizes the
  /// 80% band.
  _Selection _selectionFor(
    BacktestReport report,
    ForecastMethod method, {
    required bool usable,
  }) {
    if (!usable) {
      // No variable history at all: the recurring projection is the answer.
      return const _Selection(
        method: ForecastMethod.recurringOnly,
        sigma: 0,
      );
    }
    return _Selection(method: method, sigma: _sigmaFor(report));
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

  /// Width driver for the 80% interval.
  final double sigma;

  const _Selection({required this.method, required this.sigma});
}
