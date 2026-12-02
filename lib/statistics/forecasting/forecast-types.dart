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

  /// Winsorized average of the recent daily variable spending.
  ///
  /// This is the pinned model for weekly bins and the best single layer on the
  /// reference data set.
  average,

  /// Median of the recent daily variable spending.
  ///
  /// Kept because daily bins are mostly zeros, where the median is the only
  /// sensible point estimate.
  median,

  /// Weighted median of the same phase in previous cycles plus the previous
  /// bins of the current cycle ("EmaForecasting").
  emaForecasting,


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

  /// Part of [forecast] that is *known*, not estimated: records the user
  /// already dated in the future plus the recurring occurrences projected
  /// forward.
  final double knownForecast;

  /// Part of [forecast] that comes from the statistical model.
  final double variableForecast;

  final int days;
  final int daysObserved;

  /// True when the whole bin is in the future (nothing recorded yet).
  final bool isFuture;

  /// True when the bin straddles "today".
  final bool isPartial;

  const ForecastBin({
    required this.start,
    required this.endExclusive,
    required this.observedUntilExclusive,
    required this.observed,
    this.forecast = 0,
    double? low,
    double? high,
    this.knownForecast = 0,
    this.variableForecast = 0,
    required this.days,
    required this.daysObserved,
    required this.isFuture,
    required this.isPartial,
  })  : low = low ?? forecast,
        high = high ?? forecast;

  /// Total the bin is expected to end at.
  double get total => observed + forecast;

  /// True when this bin carries an estimate. Not "> 0": a projected net
  /// balance (income minus expenses) can be negative and must still show.
  bool get hasForecast => forecast != 0;

  /// True when the bin is entirely in the past and nothing was estimated.
  bool get isComplete => !isFuture && !isPartial;

  @override
  String toString() => 'ForecastBin(${start.toIso8601String().split('T').first}, '
      'observed=${observed.toStringAsFixed(2)}, '
      'forecast=${forecast.toStringAsFixed(2)}, '
      'future=$isFuture, partial=$isPartial)';
}

/// Why the engine did not produce (or produced a limited) forecast.
enum ForecastDisabledReason {
  /// There are no future or partially observed bins in the displayed range.
  noFutureBins,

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

  /// Quantile at which the daily amounts are capped before averaging.
  ///
  /// Personal spending is heavy-tailed: a single laptop or a deposit would
  /// otherwise dominate a 6-month average. 1.0 disables the cap.
  final double winsorUpperQuantile;

  /// Number of complete past bins used for the rolling-origin backtest.
  final int backtestBins;

  /// z multiplier for the 80% interval.
  final double intervalZ;

  /// Hard cap on how far ahead a bin is forecast, in bins.
  final int maxForecastHorizonBins;

  /// Add the recurring projector on top of the future records provided by the
  /// caller.
  final bool enableRecurringProjection;

  /// Model forced by the user, for every interval.
  ///
  /// Null keeps the built-in per-interval choice. Set from the settings
  /// dropdown: some users trust one model more than the default mix, and the
  /// benchmark is public enough that they can check.
  final ForecastMethod? forcedMethod;

  /// Model pinned per granularity, bypassing the race.
  ///
  /// Empty means "let the backtest decide". Used by the benchmark to compare a
  /// fixed per-interval choice with the per-user race.
  final Map<ForecastGranularity, ForecastMethod> pinnedMethods;

  const ForecastSettings({
    this.trainWindowDays = 180,
    this.minActiveDays = 15,
    this.rateHalfLifeDays = 45,
    this.winsorUpperQuantile = 0.95,
    this.backtestBins = 8,
    this.intervalZ = 1.2816, // 80% two-sided normal
    this.maxForecastHorizonBins = 12,
    this.enableRecurringProjection = true,
    this.forcedMethod,
    this.pinnedMethods = const {},
  });

  ForecastSettings copyWith({
    int? trainWindowDays,
    int? minActiveDays,
    double? rateHalfLifeDays,
    double? winsorUpperQuantile,
    int? backtestBins,
    double? intervalZ,
    int? maxForecastHorizonBins,
    bool? enableRecurringProjection,
    ForecastMethod? forcedMethod,
    Map<ForecastGranularity, ForecastMethod>? pinnedMethods,
  }) {
    return ForecastSettings(
      trainWindowDays: trainWindowDays ?? this.trainWindowDays,
      minActiveDays: minActiveDays ?? this.minActiveDays,
      rateHalfLifeDays: rateHalfLifeDays ?? this.rateHalfLifeDays,
      winsorUpperQuantile: winsorUpperQuantile ?? this.winsorUpperQuantile,
      backtestBins: backtestBins ?? this.backtestBins,
      intervalZ: intervalZ ?? this.intervalZ,
      maxForecastHorizonBins:
          maxForecastHorizonBins ?? this.maxForecastHorizonBins,
      enableRecurringProjection:
          enableRecurringProjection ?? this.enableRecurringProjection,
      forcedMethod: forcedMethod ?? this.forcedMethod,
      pinnedMethods: pinnedMethods ?? this.pinnedMethods,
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

  /// Lower bound of [projectedTotal] (sum of the bin lower bounds).
  double get projectedTotalLow =>
      bins.fold<double>(0, (acc, b) => acc + b.observed + b.low);

  /// Upper bound of [projectedTotal] (sum of the bin upper bounds).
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
