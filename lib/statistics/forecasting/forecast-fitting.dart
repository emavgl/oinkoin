// Part of the forecast engine: fitting the model to the user's own history.
//
// Everything here answers "what does the past say", as opposed to
// `forecast-engine.dart`, which answers "what should the chart show". Split so
// the orchestration can be read on its own, and so the backtest — the part that
// sizes the interval — sits next to the contexts it replays.
part of 'forecast-engine.dart';

/// Cycles of history the training window covers.
///
/// Twelve, not six: a series with a bonus or a double salary in three of the last
/// six months has a median six-month total far above its normal level, and the
/// median of twelve lands on it.
const int _historyCycles = 12;

/// One training window: the daily series the pace and the models are fitted on,
/// plus the complete bins the seasonal layer compares against.
class _TrainContext {
  final DailySeries train;
  final PaceEstimate pace;
  final List<BinObservation> historyBins;

  const _TrainContext(this.train, this.pace, this.historyBins);
}

/// Fits the models to a history and replays them for the interval width.
///
/// Holds the two things every call needs — the settings and the model list — so
/// the orchestration can hand them over once instead of threading them through
/// a dozen private methods.
class _Fitting {
  final ForecastSettings settings;
  final List<VariableForecastModel> models;

  const _Fitting(this.settings, this.models);

  // ---------------------------------------------------------------------------
  // History depth
  // ---------------------------------------------------------------------------

  ///
  /// The backtest only sizes the interval, so the deep history the level needs
  /// is not needed here. Keeping it short stops the cost growing with the
  /// square of [_historyCycles].
  static const int _backtestHistoryCycles = 6;

  _TrainContext buildContext({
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

  VariableForecastContext variableContext(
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
  List<ForecastWindow> windows(
      List<ForecastRange> ranges, DateTime cutoff) {
    return [
      for (final range in ranges)
        ForecastWindow(
          range.start.isBefore(cutoff) ? cutoff : range.start,
          range.endExclusive,
        ),
    ];
  }

  Map<ForecastMethod, List<double>> forecastAllModels(
    _TrainContext context,
    ForecastGranularity granularity,
    List<ForecastRange> visibleBins, {
    List<ForecastWindow>? windows,
    Set<ForecastMethod>? only,
  }) {
    final ctx = variableContext(context, granularity, visibleBins,
        windows: windows);
    final out = <ForecastMethod, List<double>>{};
    for (final model in models) {
      if (only != null && !only.contains(model.method)) continue;
      if (!isApplicable(model, ctx)) continue;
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

  bool isApplicable(VariableForecastModel model, VariableForecastContext ctx) {
    if (!model.isApplicable(ctx)) return false;
    if (model is RecurringOnlyModel) return true;
    return ctx.train.variableActiveDays >= math.min(settings.minActiveDays, 3);
  }

  BacktestReport run({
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

      final context = buildContext(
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
      final ctx = variableContext(context, granularity, [origin]);
      var model = modelFor(granularity);
      // Mirror the fallback used when composing the bins, otherwise a forced
      // model that does not apply here would leave the interval at zero.
      if ((model == null || !isApplicable(model, ctx)) &&
          settings.forcedMethod != null) {
        model = modelFor(granularity, ignoreForced: true);
      }
      if (model == null || !isApplicable(model, ctx)) continue;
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
  List<ForecastRange> binUniverse(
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

  double sigma(BacktestReport report) {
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
  VariableForecastModel? modelFor(ForecastGranularity granularity,
      {bool ignoreForced = false}) {
    final method = methodFor(granularity, ignoreForced: ignoreForced);
    for (final model in models) {
      if (model.method == method) return model;
    }
    return null;
  }

  /// There is one model. [ForecastSettings.forcedMethod] and
  /// [ForecastSettings.pinnedMethods] survive only as the benchmark's and the
  /// tests' levers: a forced method the engine does not have resolves to the one
  /// it does (see the fallback in [forecastAll]).
  ForecastMethod methodFor(ForecastGranularity granularity,
          {bool ignoreForced = false}) =>
      (ignoreForced ? null : settings.forcedMethod) ??
      settings.pinnedMethods[granularity] ??
      ForecastMethod.emaForecasting;

  /// Interval width and confidence for the chosen model.
  ///
  /// There is no longer a race to run: the rolling backtest is kept only to
  /// measure how wrong this one model tends to be, which is what sizes the
  /// 80% band.
}
