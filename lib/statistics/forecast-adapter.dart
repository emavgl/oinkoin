import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart' as fc;
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';

/// Bridge between the app's models and the pure-Dart forecast engine.
///
/// Keeps every `Record`-specific concern (currency conversion, transfers,
/// timezone-aware dates, aggregation enum) in one thin file, so the engine in
/// `lib/statistics/forecasting/` stays testable without Flutter.

/// Maps the chart's aggregation to the engine granularity.
fc.ForecastGranularity forecastGranularityOf(AggregationMethod? method) {
  switch (method) {
    case AggregationMethod.DAY:
      return fc.ForecastGranularity.day;
    case AggregationMethod.WEEK:
      return fc.ForecastGranularity.week;
    case AggregationMethod.MONTH:
      return fc.ForecastGranularity.month;
    case AggregationMethod.YEAR:
      return fc.ForecastGranularity.year;
    case AggregationMethod.NOT_AGGREGATED:
    case null:
      return fc.ForecastGranularity.week;
  }
}

/// Converts app records into engine records, in the user's default currency.
///
/// Transfers and zero-value records are dropped: they are not part of
/// income/expense statistics (see `isCountedInStatistics`).
List<fc.ForecastRecord> toForecastRecords(
  Iterable<Record?> records, {
  Map<int, String?> walletCurrencyMap = const {},
}) {
  final out = <fc.ForecastRecord>[];
  for (final record in records) {
    if (record == null || !isCountedInStatistics(record)) continue;
    final dateTime = record.dateTime;
    out.add(fc.ForecastRecord(
      DateTime(dateTime.year, dateTime.month, dateTime.day),
      getRecordValueInDefaultCurrency(record, walletCurrencyMap),
      recurrenceId: record.recurrencePatternId,
    ));
  }
  return out;
}

/// Runs the forecast for one chart.
///
/// [records] are the records shown in the range (they may include the future
/// recurring records the app generates). [history] should reach back far
/// enough for the seasonal layer and the rolling backtest; when it is empty the
/// engine falls back to what is inside [records].
///
/// [include] must be the same filter that produced [records] (expenses only,
/// income only, ...). Without it a mixed [history] decides the sign of the
/// series: on the income tab the engine would read an expense-dominated window,
/// classify the series as negative and silently forecast nothing.
fc.ForecastResult forecastStatisticsChart({
  required List<Record?> records,
  List<Record?> history = const [],
  required AggregationMethod? aggregationMethod,
  required DateTime? from,
  required DateTime? to,
  required DateTime now,
  Map<int, String?> walletCurrencyMap = const {},
  fc.ForecastSettings settings = const fc.ForecastSettings(),
  bool Function(Record? record)? include,
  fc.ForecastMethod? forcedMethod,
}) {
  final granularity = forecastGranularityOf(aggregationMethod);
  final visibleAppRecords =
      include == null ? records : records.where(include).toList();
  final historyAppRecords =
      include == null ? history : history.where(include).toList();
  // Opposite-sign records in a category tab (refunds in expenses, paybacks in
  // income) are treated as noise by the forecast: exclude them before sign
  // detection so they cannot make the series look mixed or flip its direction.
  final expectedSign = include == null
      ? expectedSignForRecords(<Record?>[
          ...historyAppRecords,
          ...visibleAppRecords,
        ])
      : expectedSignForRecords(visibleAppRecords) ??
          expectedSignForRecords(historyAppRecords);
  bool followsDirection(Record? record) {
    if (expectedSign == null) return true;
    final value = record?.value ?? 0;
    if (value == 0) return true;
    return (value > 0 ? 1 : -1) == expectedSign;
  }

  final visible = toForecastRecords(
      visibleAppRecords.where(followsDirection),
      walletCurrencyMap: walletCurrencyMap);
  final past = historyAppRecords.isEmpty
      ? const <fc.ForecastRecord>[]
      : toForecastRecords(
          historyAppRecords.where(followsDirection),
          walletCurrencyMap: walletCurrencyMap);

  final today = DateTime(now.year, now.month, now.day);
  final effectiveSettings = forcedMethod == null
      ? settings
      : settings.copyWith(forcedMethod: forcedMethod);
  return fc.ChartForecaster(settings: effectiveSettings).forecast(
    records: visible,
    history: past,
    granularity: granularity,
    from: from ?? today,
    to: to ?? today,
    now: now,
  );
}
