import 'dart:math';
import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';

/// Series ids of the estimated segments, so the chart can tell which ones get
/// the diagonal stripes.
const String expensesForecastSeriesId = 'ExpensesForecast';
const String incomeForecastSeriesId = 'IncomeForecast';
const String netForecastSeriesId = 'NetForecast';

/// Data model for comparison chart entries.
/// Tracks income, expenses, and cumulative savings for a time period.
class ComparisonData {
  final String period;
  final DateTime dateTime;
  double expenses;
  double income;
  double cumulativeSavings = 0;

  /// Estimated part of [expenses] / [income] for the days of the period that
  /// have not happened yet. Zero for periods entirely in the past.
  double expensesForecast = 0;
  double incomeForecast = 0;

  ComparisonData(this.period, this.dateTime, this.expenses, this.income);

  /// Returns the net savings (income - expenses) for this period.
  double get netSavings => income - expenses;

  /// Estimated part of [netSavings].
  double get netForecast => incomeForecast - expensesForecast;
}

// ChartDateRangeConfig is now imported from statistics-utils.dart
// and is shared between bar-chart and balance-chart for consistency.

/// Aggregates records by time period for comparison chart display.
class ComparisonDataAggregator {
  final AggregationMethod aggregationMethod;
  final Map<int, String?> walletCurrencyMap;

  ComparisonDataAggregator(this.aggregationMethod,
      {this.walletCurrencyMap = const {}});

  /// Aggregates records into comparison data points.
  Map<String, ComparisonData> aggregate(
    List<Record?> records,
    ChartDateRangeConfig config,
  ) {
    final data = <String, ComparisonData>{};

    // Initialize all time periods with zero values
    var current = config.start;
    while (current.isBefore(config.end)) {
      final key = config.getKey(current);
      data[key] = ComparisonData(key, current, 0, 0);
      current = config.advance(current);
    }

    // Keep each side's net signed relative to its usual direction: spending
    // is positive for an expense-category net outflow, negative for a net
    // refund; income is positive for a net inflow, negative for a payback.
    // `netSavings = income - expenses` then stays correct even when a side
    // flips sign.
    for (var record in records) {
      if (record == null) continue;

      final truncated = truncateDateTime(record.dateTime, aggregationMethod);
      final key = config.getKey(truncated);

      if (data.containsKey(key) && isCountedInStatistics(record)) {
        final value =
            getRecordValueInDefaultCurrency(record, walletCurrencyMap);
        if (isExpenseRecordForStatistics(record)) {
          data[key]!.expenses -= value;
        } else if (isIncomeRecordForStatistics(record)) {
          data[key]!.income += value;
        }
      }
    }

    // Calculate cumulative savings
    _calculateCumulativeSavings(data);

    return data;
  }

  /// Calculates cumulative savings across all periods.
  void _calculateCumulativeSavings(Map<String, ComparisonData> data) {
    final sortedValues = data.values.toList()
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));

    var runningSum = 0.0;
    for (var item in sortedValues) {
      runningSum += item.netSavings;
      item.cumulativeSavings = runningSum;
    }
  }
}

// ChartTickGenerator for Y-axis is specific to balance chart
// X-axis ticks are generated using the shared ChartTickGenerator from statistics-utils.dart
class BalanceChartTickGenerator {
  final AggregationMethod aggregationMethod;

  BalanceChartTickGenerator(this.aggregationMethod);

  /// Creates Y-axis ticks based on data values.
  List<charts.TickSpec<num>> createYTicks(Map<String, ComparisonData> data) {
    var maxValue = 0.0;
    var minValue = 0.0;

    for (var entry in data.values) {
      final net = entry.netSavings;
      maxValue = max(maxValue,
          max(entry.income, max(entry.expenses, entry.cumulativeSavings)));
      minValue = min(minValue, min(net, entry.cumulativeSavings));
    }

    minValue = min(minValue, 0);
    maxValue = max(maxValue, 0);

    const maxNumberOfTicks = 5;
    final range = maxValue - minValue;
    var interval = max(10, (range / (maxNumberOfTicks * 10)).round() * 10);

    if (interval == 0) interval = 10;

    final ticks = <charts.TickSpec<num>>[];
    final start = (minValue / interval).floor() * interval.toDouble();
    for (var i = start; i <= maxValue + interval; i += interval.toDouble()) {
      ticks.add(charts.TickSpec<num>(i.toInt()));
    }
    return ticks;
  }

  /// Creates X-axis ticks using the shared ChartTickGenerator.
  List<charts.TickSpec<String>> createXTicks(ChartDateRangeConfig config) {
    final labels = ChartTickGenerator.generateTicks(config);
    return labels.map((label) => charts.TickSpec<String>(label)).toList();
  }
}

/// Factory for creating chart series from comparison data.
class BalanceChartSeriesFactory {
  final bool showNetView;
  final String? selectedPeriodKey;

  BalanceChartSeriesFactory({
    required this.showNetView,
    this.selectedPeriodKey,
  });

  /// Creates all series for the balance chart.
  List<charts.Series<ComparisonData, String>> createSeries(
    Map<String, ComparisonData> data,
    bool showCumulativeLine,
  ) {
    final sortedData = data.values.toList()
      ..sort((a, b) => a.dateTime.compareTo(b.dateTime));

    // The estimate is listed *before* the recorded series: this library stacks
    // the last series at the bottom, so the hatched segment ends up above.
    final series = <charts.Series<ComparisonData, String>>[];

    if (showNetView) {
      series.add(_createNetForecastSeries(sortedData));
      series.add(_createNetSavingsSeries(sortedData));
    } else {
      series.add(_createExpensesForecastSeries(sortedData));
      series.add(_createExpensesSeries(sortedData));
      series.add(_createIncomeForecastSeries(sortedData));
      series.add(_createIncomeSeries(sortedData));
    }

    if (showCumulativeLine) {
      series.add(_createCumulativeSeries(sortedData));
    }

    return series;
  }

  charts.Series<ComparisonData, String> _createExpensesSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: 'Expenses',
      seriesCategory: 'expenses',
      colorFn: (d, _) => _getSelectedColor(
        d.period == selectedPeriodKey,
        d.expenses < 0
            ? charts.MaterialPalette.green.shadeDefault
            : charts.MaterialPalette.red.shadeDefault,
      ),
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.expenses,
      data: data,
    );
  }

  charts.Series<ComparisonData, String> _createIncomeSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: 'Income',
      seriesCategory: 'income',
      colorFn: (d, _) => _getSelectedColor(
        d.period == selectedPeriodKey,
        d.income < 0
            ? charts.MaterialPalette.red.shadeDefault
            : charts.MaterialPalette.green.shadeDefault,
      ),
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.income,
      data: data,
    );
  }

  charts.Series<ComparisonData, String> _createNetSavingsSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: 'NetSavings',
      seriesCategory: 'net',
      colorFn: (d, _) {
        final isPositive = d.netSavings >= 0;
        final baseColor = isPositive
            ? charts.MaterialPalette.green.shadeDefault
            : charts.MaterialPalette.red.shadeDefault;
        return _getSelectedColor(d.period == selectedPeriodKey, baseColor);
      },
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.netSavings,
      data: data,
    );
  }

  charts.Series<ComparisonData, String> _createExpensesForecastSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: expensesForecastSeriesId,
      seriesCategory: 'expenses',
      colorFn: (d, _) => _forecastFill(
        _getSelectedColor(d.period == selectedPeriodKey,
            charts.MaterialPalette.red.shadeDefault),
      ),
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.expensesForecast,
      data: data,
    );
  }

  charts.Series<ComparisonData, String> _createIncomeForecastSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: incomeForecastSeriesId,
      seriesCategory: 'income',
      colorFn: (d, _) => _forecastFill(
        _getSelectedColor(d.period == selectedPeriodKey,
            charts.MaterialPalette.green.shadeDefault),
      ),
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.incomeForecast,
      data: data,
    );
  }

  charts.Series<ComparisonData, String> _createNetForecastSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: netForecastSeriesId,
      seriesCategory: 'net',
      colorFn: (d, _) {
        final baseColor = d.netForecast >= 0
            ? charts.MaterialPalette.green.shadeDefault
            : charts.MaterialPalette.red.shadeDefault;
        return _forecastFill(
            _getSelectedColor(d.period == selectedPeriodKey, baseColor));
      },
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.netForecast,
      data: data,
    );
  }

  charts.Series<ComparisonData, String> _createCumulativeSeries(
    List<ComparisonData> data,
  ) {
    return charts.Series<ComparisonData, String>(
      id: 'CumulativeBalance',
      colorFn: (_, __) => charts.MaterialPalette.blue.shadeDefault,
      domainFn: (d, _) => d.period,
      measureFn: (d, _) => d.cumulativeSavings,
      data: data,
    )..setAttribute(charts.rendererIdKey, 'customLine');
  }

  /// Faded hue of the series it belongs to, so a hatched segment reads as the
  /// same quantity continued rather than as a new category.
  charts.Color _forecastFill(charts.Color baseColor) => charts.Color(
        r: baseColor.r,
        g: baseColor.g,
        b: baseColor.b,
        a: 80,
      );

  charts.Color _getSelectedColor(bool isSelected, charts.Color baseColor) {
    if (selectedPeriodKey == null || isSelected) {
      return baseColor;
    }
    return baseColor.lighter.lighter;
  }
}
