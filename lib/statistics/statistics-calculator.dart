import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';

/// Utility class for calculating statistics from records.
///
/// Provides methods for calculating average and median values
/// based on aggregation periods (day, week, month, year).
class StatisticsCalculator {
  StatisticsCalculator._(); // Private constructor to prevent instantiation

  /// Calculates daily average: total spending / number of days in range.
  ///
  /// This is used for WEEK aggregation to show a more intuitive "per day" average
  /// instead of the artificial week-bin average.
  ///
  /// Parameters:
  /// - [records]: List of records to calculate from
  /// - [from]: Start date of the range
  /// - [to]: End date of the range
  /// - [isBalance]: If true, preserves sign (income positive, expense negative).
  ///                If false, uses absolute values.
  static double calculateDailyAverage(
    List<Record?> records,
    DateTime? from,
    DateTime? to, {
    bool isBalance = false,
    Map<int, String?> walletCurrencyMap = const {},
  }) {
    if (records.isEmpty || from == null || to == null) return 0.0;

    // Sum all record values (real signed values; abs is only applied to the
    // final magnitude for non-balance display)
    double total = 0.0;
    for (var record in records) {
      if (record == null) continue;
      double value = isBalance
          ? record.value!
          : getRecordValueInDefaultCurrency(record, walletCurrencyMap);
      total += value;
    }

    // Divide by number of days
    int days = computeNumberOfDays(from, to);
    double result = days > 0 ? total / days : 0.0;
    return isBalance ? result : result.abs();
  }

  /// Calculates daily median: median of daily spending values (excluding zeros).
  ///
  /// This is used for WEEK aggregation to show a "per day" median that excludes
  /// days with no spending, giving a more useful metric than including all zeros.
  ///
  /// Parameters:
  /// - [records]: List of records to calculate from
  /// - [from]: Start date of the range
  /// - [to]: End date of the range
  /// - [isBalance]: If true, preserves sign (income positive, expense negative).
  ///                If false, uses absolute values.
  static double calculateDailyMedian(
    List<Record?> records,
    DateTime? from,
    DateTime? to, {
    bool isBalance = false,
    Map<int, String?> walletCurrencyMap = const {},
  }) {
    if (records.isEmpty || from == null || to == null) return 0.0;

    // Get daily values
    final dailyValues = _getPeriodValues(
      records,
      AggregationMethod.DAY,
      from,
      to,
      isBalance: isBalance,
      walletCurrencyMap: walletCurrencyMap,
    );

    // Filter out zero values. Non-balance views show magnitudes, so each
    // day's net is made positive before taking the median.
    final nonZeroValues = dailyValues
        .where((v) => v != 0.0)
        .map((v) => isBalance ? v : v.abs())
        .toList();

    if (nonZeroValues.isEmpty) return 0.0;

    nonZeroValues.sort();
    final middle = nonZeroValues.length ~/ 2;

    final double result;
    if (nonZeroValues.length % 2 == 0) {
      result = (nonZeroValues[middle - 1] + nonZeroValues[middle]) / 2;
    } else {
      result = nonZeroValues[middle];
    }
    return isBalance ? result : result.abs();
  }

  /// Calculates the average value from records grouped by aggregation period.
  ///
  /// For example, with monthly aggregation, calculates the average of monthly totals.
  ///
  /// Parameters:
  /// - [records]: List of records to calculate from
  /// - [aggregationMethod]: The aggregation method (DAY, WEEK, MONTH, YEAR)
  /// - [from]: Start date of the range
  /// - [to]: End date of the range
  /// - [isBalance]: If true, preserves sign (income positive, expense negative).
  ///                If false, uses absolute values.
  static double calculateAverage(
    List<Record?> records,
    AggregationMethod? aggregationMethod,
    DateTime? from,
    DateTime? to, {
    bool isBalance = false,
    Map<int, String?> walletCurrencyMap = const {},
  }) {
    final values = _getPeriodValues(
      records,
      aggregationMethod,
      from,
      to,
      isBalance: isBalance,
      walletCurrencyMap: walletCurrencyMap,
    );

    if (values.isEmpty) return 0.0;

    final sum = values.fold<double>(0.0, (acc, v) => acc + v);
    final result = sum / values.length;
    // Real signed values are averaged; only the returned magnitude is
    // abs()ed for non-balance display.
    return isBalance ? result : result.abs();
  }

  /// Calculates the median value from records grouped by aggregation period.
  ///
  /// For example, with monthly aggregation, calculates the median of monthly totals.
  /// Zero values are excluded by default to provide a more meaningful metric that
  /// represents typical spending periods rather than all periods.
  ///
  /// Parameters:
  /// - [records]: List of records to calculate from
  /// - [aggregationMethod]: The aggregation method (DAY, WEEK, MONTH, YEAR)
  /// - [from]: Start date of the range
  /// - [to]: End date of the range
  /// - [isBalance]: If true, preserves sign (income positive, expense negative).
  ///                If false, uses absolute values.
  static double calculateMedian(
    List<Record?> records,
    AggregationMethod? aggregationMethod,
    DateTime? from,
    DateTime? to, {
    bool isBalance = false,
    Map<int, String?> walletCurrencyMap = const {},
  }) {
    final values = _getPeriodValues(
      records,
      aggregationMethod,
      from,
      to,
      isBalance: isBalance,
      walletCurrencyMap: walletCurrencyMap,
    );

    // Filter out zero values for more meaningful median. Non-balance views
    // show magnitudes, so each period's net is made positive before sorting.
    final nonZeroValues = values
        .where((v) => v != 0.0)
        .map((v) => isBalance ? v : v.abs())
        .toList();

    if (nonZeroValues.isEmpty) return 0.0;

    nonZeroValues.sort();
    final middle = nonZeroValues.length ~/ 2;

    final double result;
    if (nonZeroValues.length % 2 == 0) {
      result = (nonZeroValues[middle - 1] + nonZeroValues[middle]) / 2;
    } else {
      result = nonZeroValues[middle];
    }
    return isBalance ? result : result.abs();
  }

  /// Groups records by aggregation period and sums values for each period.
  ///
  /// Returns a list of period totals. Empty periods are included with value 0.
  static List<double> _getPeriodValues(
    List<Record?> records,
    AggregationMethod? aggregationMethod,
    DateTime? from,
    DateTime? to, {
    required bool isBalance,
    Map<int, String?> walletCurrencyMap = const {},
  }) {
    // Group records by aggregation period and sum values
    // Use string keys (YYYY-MM-DD) to avoid timezone issues with DateTime objects
    final Map<String, double> periodSums = {};

    String dateKey(DateTime dt) =>
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

    for (var record in records) {
      if (record == null) continue;

      final period = truncateDateTime(record.dateTime, aggregationMethod);
      final key = dateKey(period);
      double value = isBalance
          ? record.value!
          : getRecordValueInDefaultCurrency(record, walletCurrencyMap);

      periodSums[key] = (periodSums[key] ?? 0.0) + value;
    }

    // Include empty periods (0 value) for complete range
    if (aggregationMethod != null && from != null && to != null) {
      final numPeriods = computeNumberOfIntervals(from, to, aggregationMethod);
      var current = from;

      for (var i = 0; i < numPeriods; i++) {
        final period = truncateDateTime(current, aggregationMethod);
        final key = dateKey(period);
        if (!periodSums.containsKey(key)) {
          periodSums[key] = 0.0;
        }
        current =
            getEndOfInterval(current, aggregationMethod).add(Duration(days: 1));
      }
    }

    return periodSums.values.toList();
  }
}
