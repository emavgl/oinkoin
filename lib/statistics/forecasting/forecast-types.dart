/// Forecast engine types.
///
/// This library is intentionally **pure Dart**: it does not import Flutter, the
/// app's `Record` model, `intl` or the database. That keeps the statistical
/// core unit-testable and lets it be executed by a plain `dart run` benchmark
/// script (see `tool/forecast_benchmark.dart`).
///
/// The adapter that converts app data into [ForecastRecord]s lives in
/// `lib/statistics/forecast-adapter.dart`.
library;

/// Granularity of the statistics bar chart. Mirrors
/// `AggregationMethod`/`ChartDateRangeConfig` semantics but stays independent
/// of them so the engine has no app dependencies.
enum ForecastGranularity { day, week, month, year }

/// The statistical model used to build the forecast.
///
/// Ordered from simplest to most complex; the ordering is also used as a
/// tie-break when two methods are equally accurate (simpler wins).
enum ForecastMethod {
  /// Only deterministic recurring records are projected; variable spending is
  /// assumed to be zero.
  recurringOnly,

  /// Flat winsorized average of the recent daily variable spending.
  average,

  /// Flat median of the recent daily variable spending (robust to one-offs).
  median,

  /// Average multiplied by day-of-week factors (weekend/weekday profile).
  profile,

  /// "Same bin in the previous cycles" (seasonal naive).
  seasonalNaive,

  /// Weighted median of the same phase in previous cycles plus the previous
  /// bins of the current cycle ("EmaForecasting").
  emaForecasting,

  /// Damped Holt-Winters with weekly seasonality.
  holtWinters,

  /// Croston-SBA / TSB for sparse, intermittent bin series.
  croston,

  /// Per-bin median of the simple layers (robust combination).
  ensemble,

  /// Inverse-error weighted blend of every layer, with the weights estimated
  /// by the rolling-origin backtest.
  weighted,
}

extension ForecastMethodLabel on ForecastMethod {
  String get name => switch (this) {
        ForecastMethod.recurringOnly => 'recurring',
        ForecastMethod.average => 'average',
        ForecastMethod.median => 'median',
        ForecastMethod.profile => 'profile',
        ForecastMethod.seasonalNaive => 'seasonalNaive',
        ForecastMethod.emaForecasting => 'emaForecasting',
        ForecastMethod.holtWinters => 'holtWinters',
        ForecastMethod.croston => 'croston',
        ForecastMethod.ensemble => 'ensemble',
        ForecastMethod.weighted => 'weighted',
      };
}

/// Statistic used to rank the layers during model selection.
enum ForecastSelectionStatistic {
  /// Mean absolute error. Minimises the expected error but is dominated by a
  /// single huge bin.
  meanAbsolute,

  /// Median absolute error. Robust to one-off purchases, which are exactly the
  /// events no model can predict.
  medianAbsolute,
}

/// How much the forecast can be trusted, derived from the rolling-origin
/// backtest rather than declared.
enum ForecastConfidence {
  /// Not enough data, or the model is not better than guessing.
  none,
  low,
  medium,
  high,
}

/// A single movement, reduced to what the forecaster needs.
class ForecastRecord {
  /// Local calendar day. The time component is ignored (the app aggregates
  /// statistics by local day).
  final DateTime date;

  /// Signed amount: expenses are negative, income positive.
  final double value;

  /// Recurrence pattern the record was generated from, when known. Recurring
  /// records are modelled separately (they are deterministic) so they are
  /// excluded from the "variable" spending series.
  final String? recurrenceId;

  const ForecastRecord(this.date, this.value, {this.recurrenceId});

  bool get isRecurring => recurrenceId != null;

  @override
  String toString() => 'ForecastRecord($date, $value, $recurrenceId)';
}

/// One bar of the chart, together with its estimate.
///
/// All amounts are **magnitudes** (always >= 0). The sign of the underlying
/// series is carried by [ForecastResult.sign]; use [ForecastResult.signed] to
/// turn a magnitude back into an app amount.
class ForecastBin {
  /// First day of the bin (inclusive, local midnight).
  final DateTime start;

  /// Day after the last day of the bin (exclusive, local midnight).
  final DateTime endExclusive;

  /// Day after the last *observed* day of the bin.
  ///
  /// For a complete past bin this equals [endExclusive]. For the bin that
  /// contains "today" it splits the bin into the part that already happened and
  /// the part that is being forecast.
  final DateTime observedUntilExclusive;

  /// Magnitude already recorded in the bin.
  final double observed;

  /// Estimated additional magnitude for the days that are not recorded yet.
  /// Zero for complete past bins.
  final double forecast;

  /// Lower bound of [forecast] (80% interval), clipped at zero.
  final double low;

  /// Upper bound of [forecast] (80% interval).
  final double high;

  /// Part of [forecast] that comes from recurring records projected forward.
  final double recurringForecast;

  /// Part of [forecast] that comes from the statistical model.
  final double variableForecast;

  final int days;
  final int daysObserved;

  /// True when the whole bin is in the future (nothing recorded yet).
  final bool isFuture;

  /// True when the bin straddles "today".
  final bool isPartial;

  final ForecastConfidence confidence;

  const ForecastBin({
    required this.start,
    required this.endExclusive,
    required this.observedUntilExclusive,
    required this.observed,
    this.forecast = 0,
    double? low,
    double? high,
    this.recurringForecast = 0,
    this.variableForecast = 0,
    required this.days,
    required this.daysObserved,
    required this.isFuture,
    required this.isPartial,
    this.confidence = ForecastConfidence.none,
  })  : low = low ?? forecast,
        high = high ?? forecast;

  /// Total the bin is expected to end at.
  double get total => observed + forecast;

  /// True when this bin carries a statistical estimate.
  bool get hasForecast => forecast > 0;

  /// True when the bin is entirely in the past and nothing was estimated.
  bool get isComplete => !isFuture && !isPartial;

  @override
  String toString() => 'ForecastBin(${start.toIso8601String().split('T').first}, '
      'observed=${observed.toStringAsFixed(2)}, '
      'forecast=${forecast.toStringAsFixed(2)}, '
      'future=$isFuture, partial=$isPartial)';
}

/// Result of backtesting the candidate models on the recent history.
///
/// These numbers are what allows the UI to say "±20%" instead of pretending to
/// be precise, and what makes the method choice data-driven.
class ForecastQuality {
  final ForecastMethod method;
  final int samples;

  /// Mean absolute error of the final bin total, in the user's currency.
  final double mae;

  /// Root mean squared error of the final bin total.
  final double rmse;

  /// Mean absolute scaled error against the in-sample seasonal naive.
  final double mase;

  /// Mean signed error. Positive means the forecast is too high.
  final double bias;

  /// Fraction of past bins whose actual total fell inside the 80% interval.
  final double coverage;

  /// Absolute error of every candidate method, so the UI/debug tools can
  /// explain why a method won.
  final Map<ForecastMethod, double> maeByMethod;

  /// Weights of the combined forecast (normalised, sum to 1). Empty when the
  /// combination is disabled.
  final Map<ForecastMethod, double> weights;

  const ForecastQuality({
    required this.method,
    required this.samples,
    required this.mae,
    required this.rmse,
    required this.mase,
    required this.bias,
    required this.coverage,
    required this.maeByMethod,
    this.weights = const {},
  });

  @override
  String toString() => 'ForecastQuality(${method.name}, n=$samples, '
      'MAE=${mae.toStringAsFixed(2)}, RMSE=${rmse.toStringAsFixed(2)}, '
      'MASE=${mase.toStringAsFixed(3)}, bias=${bias.toStringAsFixed(2)}, '
      'coverage=${(coverage * 100).toStringAsFixed(0)}%)';
}

/// Why the engine did not produce (or produced a limited) forecast.
enum ForecastDisabledReason {
  /// There are no future or partially observed bins in the displayed range.
  noFutureBins,

  /// Not enough history to fit anything.
  insufficientHistory,

  /// The series mixes income and expenses, so a single additive model is not
  /// meaningful.
  mixedSigns,

  /// Everything recorded has zero value.
  noData,
}

/// Tuning knobs. Defaults are what the app ships with; the benchmark script
/// overrides some of them to compare variants.
class ForecastSettings {
  /// Days of history used to fit the daily variable model.
  final int trainWindowDays;

  /// Minimum number of days with data required to show a forecast at all.
  final int minActiveDays;

  /// Half-life (days) of the exponentially weighted average used for the rate.
  final double rateHalfLifeDays;

  /// How many previous cycles the seasonal-naive model looks at.
  final int seasonalCycles;

  /// Shrinkage strength of the day-of-week factors (in "equivalent days").
  final double weekdayShrinkage;

  /// Quantile at which the daily amounts are capped before averaging.
  ///
  /// Personal spending is heavy-tailed: a single laptop or a deposit would
  /// otherwise dominate a 6-month average. 1.0 disables the cap.
  final double winsorUpperQuantile;

  /// Number of complete past bins used for the rolling-origin backtest.
  final int backtestBins;

  /// Minimum backtest samples required to enable the forecast.
  final int minBacktestSamples;

  /// Minimum relative improvement over the next simpler method required to
  /// switch away from it.
  final double methodSwitchMargin;

  /// Same margin, for **weekly bins** (the "month" view).
  ///
  /// Measured on real data split in two halves: on weekly bins the plain
  /// robust average beats the per-user selection in both halves (median absolute
  /// error of the projected month total: 181 vs 194 early, 243 vs 294 late),
  /// while on monthly and daily bins the winner flips between periods. So
  /// weekly bins get a lazy selector: they leave the average only when another
  /// layer is at least twice as accurate, which keeps an escape hatch for a
  /// user with a genuine weekly pattern without letting the race add noise.
  ///
  /// `double.infinity` means "never leave the average".
  final double weekBinSwitchMargin;

  /// z multiplier for the 80% interval.
  final double intervalZ;

  /// Hard cap on how far ahead a bin is forecast, in bins.
  final int maxForecastHorizonBins;

  /// Enable the Holt-Winters layer (needs >= 8 weeks of daily data).
  final bool enableHoltWinters;

  /// Enable the Croston/TSB layer (needs a sparse bin series).
  final bool enableCroston;

  /// Add the recurring projector on top of the future records provided by the
  /// caller.
  final bool enableRecurringProjection;

  /// Blend the layers with backtest-derived weights instead of letting a single
  /// layer produce the number.
  final bool enableCombination;

  /// Layers worse than this multiple of the best one are excluded from the
  /// blend, so a broken model cannot drag the result down.
  final double blendCutoff;

  /// Statistic used to rank the layers.
  final ForecastSelectionStatistic selectionStatistic;

  /// Weight of the systematic bias in the ranking score.
  ///
  /// A layer can have a good per-bin MAE while being 40% low on average, which
  /// makes the projected total of the period useless. `score = error + k *
  /// |bias|` keeps the choice honest.
  final double biasPenalty;

  const ForecastSettings({
    this.trainWindowDays = 180,
    this.minActiveDays = 15,
    this.rateHalfLifeDays = 45,
    this.seasonalCycles = 3,
    this.weekdayShrinkage = 3,
    this.winsorUpperQuantile = 0.95,
    this.backtestBins = 8,
    this.minBacktestSamples = 4,
    this.methodSwitchMargin = 0.02,
    this.weekBinSwitchMargin = double.infinity,
    this.intervalZ = 1.2816, // 80% two-sided normal
    this.maxForecastHorizonBins = 12,
    this.enableHoltWinters = true,
    this.enableCroston = true,
    this.enableRecurringProjection = true,
    this.enableCombination = true,
    this.blendCutoff = 1.25,
    this.selectionStatistic = ForecastSelectionStatistic.medianAbsolute,
    this.biasPenalty = 0.0,
  });

  ForecastSettings copyWith({
    int? trainWindowDays,
    int? minActiveDays,
    double? rateHalfLifeDays,
    int? seasonalCycles,
    double? weekdayShrinkage,
    double? winsorUpperQuantile,
    int? backtestBins,
    int? minBacktestSamples,
    double? methodSwitchMargin,
    double? weekBinSwitchMargin,
    double? intervalZ,
    int? maxForecastHorizonBins,
    bool? enableHoltWinters,
    bool? enableCroston,
    bool? enableRecurringProjection,
    bool? enableCombination,
    double? blendCutoff,
    ForecastSelectionStatistic? selectionStatistic,
    double? biasPenalty,
  }) {
    return ForecastSettings(
      trainWindowDays: trainWindowDays ?? this.trainWindowDays,
      minActiveDays: minActiveDays ?? this.minActiveDays,
      rateHalfLifeDays: rateHalfLifeDays ?? this.rateHalfLifeDays,
      seasonalCycles: seasonalCycles ?? this.seasonalCycles,
      weekdayShrinkage: weekdayShrinkage ?? this.weekdayShrinkage,
      winsorUpperQuantile: winsorUpperQuantile ?? this.winsorUpperQuantile,
      backtestBins: backtestBins ?? this.backtestBins,
      minBacktestSamples: minBacktestSamples ?? this.minBacktestSamples,
      methodSwitchMargin: methodSwitchMargin ?? this.methodSwitchMargin,
      weekBinSwitchMargin: weekBinSwitchMargin ?? this.weekBinSwitchMargin,
      intervalZ: intervalZ ?? this.intervalZ,
      maxForecastHorizonBins:
          maxForecastHorizonBins ?? this.maxForecastHorizonBins,
      enableHoltWinters: enableHoltWinters ?? this.enableHoltWinters,
      enableCroston: enableCroston ?? this.enableCroston,
      enableRecurringProjection:
          enableRecurringProjection ?? this.enableRecurringProjection,
      enableCombination: enableCombination ?? this.enableCombination,
      blendCutoff: blendCutoff ?? this.blendCutoff,
      selectionStatistic: selectionStatistic ?? this.selectionStatistic,
      biasPenalty: biasPenalty ?? this.biasPenalty,
    );
  }
}

/// Everything a chart needs to render observed and forecast bars.
class ForecastResult {
  final ForecastGranularity granularity;
  final List<ForecastBin> bins;

  /// +1 when the underlying series is income-like, -1 when it is expense-like.
  final double sign;

  /// Selected model, or null when no forecast is shown.
  final ForecastMethod? method;

  final ForecastConfidence confidence;

  /// Backtest metrics, when enough samples were available.
  final ForecastQuality? quality;

  /// Set when no forecast was produced.
  final ForecastDisabledReason? disabledReason;

  /// Robust daily rate of variable spending (magnitude) used by the pace
  /// estimate, when available.
  final double? variableDailyRate;

  const ForecastResult({
    required this.granularity,
    required this.bins,
    required this.sign,
    this.method,
    this.confidence = ForecastConfidence.none,
    this.quality,
    this.disabledReason,
    this.variableDailyRate,
  });

  /// A result that carries observed values only.
  factory ForecastResult.observedOnly({
    required ForecastGranularity granularity,
    required List<ForecastBin> bins,
    required double sign,
    ForecastDisabledReason? reason,
  }) {
    return ForecastResult(
      granularity: granularity,
      bins: bins,
      sign: sign,
      disabledReason: reason,
    );
  }

  bool get hasForecast => bins.any((b) => b.hasForecast);

  /// Total already recorded in the range.
  double get observedTotal =>
      bins.fold<double>(0, (acc, b) => acc + b.observed);

  /// Total the range is expected to reach (observed + estimates).
  double get projectedTotal => bins.fold<double>(0, (acc, b) => acc + b.total);

  /// Lower bound of the projected total (sum of the bin lower bounds).
  double get projectedTotalLow =>
      bins.fold<double>(0, (acc, b) => acc + b.observed + b.low);

  double get projectedTotalHigh =>
      bins.fold<double>(0, (acc, b) => acc + b.observed + b.high);

  /// Turns a magnitude back into an app amount.
  double signed(double magnitude) => sign * magnitude;

  @override
  String toString() => 'ForecastResult(${granularity.name}, '
      '${method?.name ?? 'none'}, bins=${bins.length}, '
      'observed=${observedTotal.toStringAsFixed(2)}, '
      'projected=${projectedTotal.toStringAsFixed(2)}'
      '${disabledReason != null ? ', disabled=${disabledReason!.name}' : ''})';
}
