import 'dart:math';

import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;
import 'package:flutter/material.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastBin, ForecastResult;
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';

import '../i18n.dart';
import '../models/category-type.dart';

class BarChartCard extends StatefulWidget {
  final List<Record?> records;
  final AggregationMethod? aggregationMethod;
  final DateTime? from, to;
  final Function(double?, DateTime?)? onSelectionChanged;
  final DateTime? selectedDate;
  final Map<int, String?> walletCurrencyMap;

  /// Records *before* [from], used to fit the forecast models. When empty the
  /// engine falls back to what is inside [records].
  final List<Record?> forecastHistory;

  /// Whether to draw the forecast segment.
  final bool showForecast;

  BarChartCard(this.from, this.to, this.records, this.aggregationMethod,
      {this.onSelectionChanged,
      this.selectedDate,
      this.walletCurrencyMap = const {},
      this.forecastHistory = const [],
      this.showForecast = true});

  @override
  _BarChartCardState createState() => _BarChartCardState();
}

class _BarChartCardState extends State<BarChartCard> {
  late List<DateTimeSeriesRecord> aggregatedRecords;
  late List<charts.Series<StringSeriesRecord, String>> seriesList;
  late List<charts.TickSpec<num>> ticksListY;
  late List<charts.TickSpec<String>> ticksListX;
  late String chartScope;
  double? average;
  int? _selectedIndex;
  late List<StringSeriesRecord> _chartData;

  /// Forecast for the displayed bins, or null when there is nothing to
  /// estimate (fully past range, no history, ...).
  ForecastResult? _forecast;

  bool _animate = true;

  @override
  void initState() {
    super.initState();
    _initializeData();
  }

  @override
  void didUpdateWidget(BarChartCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.records != oldWidget.records ||
        widget.aggregationMethod != oldWidget.aggregationMethod ||
        widget.from != oldWidget.from ||
        widget.to != oldWidget.to ||
        widget.forecastHistory != oldWidget.forecastHistory ||
        widget.showForecast != oldWidget.showForecast) {
      _animate = true;
      _initializeData();
    }

    if (widget.selectedDate != oldWidget.selectedDate) {
      _animate = false;
      _updateSelectedIndexFromDate();
    }
  }

  void _initializeData() {
    // Use shared ChartDateRangeConfig for consistent date range handling
    final config = ChartDateRangeConfig.create(
      widget.aggregationMethod!,
      widget.from,
      widget.to,
    );

    // Restrict to records that fall within the (possibly clamped, e.g. for
    // YEAR aggregation over a very wide range) chart window, so the average
    // line, Y-axis scale, and bars all agree with what the x-axis ticks show.
    final visibleRecords = widget.records
        .where((r) =>
            r != null &&
            !r.dateTime.isBefore(config.start) &&
            !r.dateTime.isAfter(config.end))
        .toList();

    this.aggregatedRecords = aggregateRecordsByDate(visibleRecords,
        widget.aggregationMethod,
        walletCurrencyMap: widget.walletCurrencyMap);

    chartScope = config.scopeLabel;

    // Use shared ChartTickGenerator for consistent tick generation
    final tickLabels = ChartTickGenerator.generateTicks(config);
    ticksListX =
        tickLabels.map((label) => charts.TickSpec<String>(label)).toList();

    _chartData = _prepareData(visibleRecords, config);
    _computeForecast();
    _applyForecast();
    ticksListY = _createYTicksFromChartData(_chartData);
    seriesList = _createSeriesList();

    double sumValues = (this
        .aggregatedRecords
        .fold(0.0, (dynamic acc, e) => acc + e.value)).abs();
    average =
        sumValues / (aggregatedRecords.isEmpty ? 1 : aggregatedRecords.length);
    _selectedIndex = null;

    _updateSelectedIndexFromDate();
  }

  /// Runs the forecast engine for the visible bins.
  ///
  /// Failures must never break the chart: any problem silently degrades to the
  /// current behaviour (future bins drawn as zero).
  void _computeForecast() {
    _forecast = null;
    if (!widget.showForecast) return;
    if (widget.from == null || widget.to == null) return;
    try {
      final result = forecastStatisticsChart(
        records: widget.records,
        history: widget.forecastHistory,
        aggregationMethod: widget.aggregationMethod,
        from: widget.from,
        to: widget.to,
        now: DateTime.now(),
        walletCurrencyMap: widget.walletCurrencyMap,
      );
      if (result.hasForecast) _forecast = result;
    } catch (_) {
      _forecast = null;
    }
  }

  /// Splits each bar into the recorded part and the estimated part.
  void _applyForecast() {
    final forecast = _forecast;
    for (final datum in _chartData) {
      datum.observedValue = datum.value.abs();
      datum.forecastValue = 0;
      datum.hasForecast = false;
    }
    if (forecast == null || forecast.bins.isEmpty) return;

    final byStart = <int, ForecastBin>{};
    for (final bin in forecast.bins) {
      byStart[DateTime(bin.start.year, bin.start.month, bin.start.day)
          .millisecondsSinceEpoch] = bin;
    }

    for (final datum in _chartData) {
      final timestamp = datum.timestamp;
      if (timestamp == null) continue;
      final key = DateTime(timestamp.year, timestamp.month, timestamp.day)
          .millisecondsSinceEpoch;
      final bin = byStart[key];
      if (bin == null || !bin.hasForecast) continue;
      datum.observedValue = bin.observed;
      datum.forecastValue = bin.forecast;
      datum.hasForecast = true;
    }
  }

  void _updateSelectedIndexFromDate() {
    if (widget.selectedDate == null) {
      _selectedIndex = null;
    } else {
      for (int i = 0; i < _chartData.length; i++) {
        if (truncateDateTime(
                _chartData[i].timestamp!, widget.aggregationMethod) ==
            widget.selectedDate) {
          _selectedIndex = i;
          break;
        }
      }
    }
    seriesList = _createSeriesList();
  }

  void _onSelectionChanged(charts.SelectionModel model) {
    setState(() {
      _animate = false;
      if (!model.hasDatumSelection) {
        _selectedIndex = null;
        if (widget.onSelectionChanged != null)
          widget.onSelectionChanged!(null, null);
      } else {
        final selectedDatum = model.selectedDatum.first;
        final data = selectedDatum.datum as StringSeriesRecord;

        if (_selectedIndex == selectedDatum.index) {
          // Toggle off if already selected
          _selectedIndex = null;
          if (widget.onSelectionChanged != null)
            widget.onSelectionChanged!(null, null);
        } else {
          _selectedIndex = selectedDatum.index;
          if (widget.onSelectionChanged != null) {
            widget.onSelectionChanged!(data.value.abs(), data.timestamp);
          }
        }
      }
      seriesList = _createSeriesList();
    });
  }

  List<StringSeriesRecord> _prepareData(
      List<Record?> records, ChartDateRangeConfig config) {
    List<DateTimeSeriesRecord> dateTimeSeriesRecords = aggregateRecordsByDate(
        records, widget.aggregationMethod,
        walletCurrencyMap: widget.walletCurrencyMap);
    Map<DateTime?, StringSeriesRecord> aggregatedByDay = new Map();
    for (var d in dateTimeSeriesRecords) {
      DateTime truncated = truncateDateTime(d.time!, widget.aggregationMethod);
      StringSeriesRecord record =
          StringSeriesRecord(truncated, d.value, config.formatter);
      // Use the shared config keys so bars and axis ticks always match.
      record.key = config.getKey(truncated);
      aggregatedByDay.putIfAbsent(truncated, () => record);
    }

    // Add a zero-value placeholder for every period in the range, including
    // trailing periods with no records, so the chart keeps a slot for them.
    DateTime currentStart = config.start;
    while (!currentStart.isAfter(config.end)) {
      DateTime truncated =
          truncateDateTime(currentStart, widget.aggregationMethod);
      if (!aggregatedByDay.containsKey(truncated)) {
        StringSeriesRecord record =
            StringSeriesRecord(currentStart, 0, config.formatter);
        record.key = config.getKey(truncated);
        aggregatedByDay[truncated] = record;
      }
      currentStart = config.advance(currentStart);
    }

    List<StringSeriesRecord> data = aggregatedByDay.values.toList();
    data.sort((a, b) => a.timestamp!.compareTo(b.timestamp!));

    return data;
  }

  List<charts.Series<StringSeriesRecord, String>> _createSeriesList() {
    bool allExpenses = widget.records.isNotEmpty &&
        widget.records
            .every((r) => r?.category?.categoryType == CategoryType.expense);
    bool allIncome = widget.records.isNotEmpty &&
        widget.records
            .every((r) => r?.category?.categoryType == CategoryType.income);

    charts.Color baseColor = charts.MaterialPalette.blue.shadeDefault;
    if (allExpenses) baseColor = charts.MaterialPalette.red.shadeDefault;
    if (allIncome) baseColor = charts.MaterialPalette.green.shadeDefault;

    charts.Color colorFor(int? index) {
      if (_selectedIndex == null || index == _selectedIndex) {
        return baseColor;
      }
      return baseColor.lighter.lighter;
    }

    return [
      // Recorded amounts: what really happened.
      new charts.Series<StringSeriesRecord, String>(
        id: 'Recorded',
        colorFn: (StringSeriesRecord record, int? index) => colorFor(index),
        domainFn: (StringSeriesRecord entries, _) => entries.key!,
        measureFn: (StringSeriesRecord entries, _) => entries.observedValue,
        data: _chartData,
      ),
      // Estimated amounts: the part of the bin that has not happened yet.
      // Drawn stacked on top of the recorded part, in a neutral colour so it
      // can never be mistaken for real spending.
      new charts.Series<StringSeriesRecord, String>(
        id: 'Forecast',
        colorFn: (StringSeriesRecord record, int? index) =>
            _forecastColor(baseColor, index),
        domainFn: (StringSeriesRecord entries, _) => entries.key!,
        measureFn: (StringSeriesRecord entries, _) => entries.forecastValue,
        data: _chartData,
      ),
    ];
  }

  charts.Color _forecastColor(charts.Color baseColor, int? index) {
    final color = charts.MaterialPalette.gray.shade400;
    if (_selectedIndex == null || index == _selectedIndex) {
      return color;
    }
    return color.lighter.lighter;
  }

  bool animate = true;

  // Draw the graph
  Widget _buildLineChart(BuildContext context) {
    var isDarkMode = Theme.of(context).brightness == Brightness.dark;
    charts.Color labelAxesColor =
        isDarkMode ? charts.Color.white : charts.Color.black;
    charts.Color gridLineColor = charts.MaterialPalette.gray.shade400;

    return new Container(
        padding: EdgeInsets.fromLTRB(5, 0, 5, 5),
        child: new charts.BarChart(
          seriesList,
          animate: _animate,
          barGroupingType: charts.BarGroupingType.stacked,
          defaultRenderer: new charts.BarRendererConfig(
            cornerStrategy: const charts.ConstCornerStrategy(0),
          ),
          behaviors: [
            charts.RangeAnnotation([
              new charts.LineAnnotationSegment(
                average!,
                charts.RangeAnnotationAxisType.measure,
                color: labelAxesColor,
                endLabel: 'Average'.i18n,
                labelStyleSpec: new charts.TextStyleSpec(
                    fontSize: 12, // size in Pts.
                    color: labelAxesColor),
              ),
            ], layoutPaintOrder: 100),
          ],
          selectionModels: [
            charts.SelectionModelConfig(
              type: charts.SelectionModelType.info,
              changedListener: _onSelectionChanged,
            )
          ],
          domainAxis: new charts.OrdinalAxisSpec(
              tickProviderSpec:
                  new charts.StaticOrdinalTickProviderSpec(ticksListX),
              renderSpec: new charts.SmallTickRendererSpec(
                  // Tick and Label styling here.
                  labelStyle: new charts.TextStyleSpec(
                      fontSize: 14, // size in Pts.
                      color: labelAxesColor),

                  // Change the line colors to match text color.
                  lineStyle: new charts.LineStyleSpec(color: labelAxesColor))),
          primaryMeasureAxis: new charts.NumericAxisSpec(
              renderSpec: new charts.GridlineRendererSpec(
                  // Tick and Label styling here.
                  labelStyle: new charts.TextStyleSpec(
                      fontSize: 14, // size in Pts.
                      color: labelAxesColor),

                  // Change the line colors to match text color with grid lines
                  lineStyle: new charts.LineStyleSpec(
                      color: gridLineColor, thickness: 1)),
              tickProviderSpec:
                  new charts.StaticNumericTickProviderSpec(ticksListY)),
        ));
  }

  Widget _buildCard(BuildContext context) {
    final hasForecast = _forecast != null;
    return Container(
        height: hasForecast ? 282 : 250,
        child: Column(
          children: <Widget>[
            Expanded(
              child: _buildLineChart(context),
            ),
            if (hasForecast) _buildForecastCaption(context),
          ],
        ));
  }

  /// Legend + total of the estimated part.
  ///
  /// The estimated amount is shown explicitly because bars alone make it hard
  /// to read "how much is still missing".
  Widget _buildForecastCaption(BuildContext context) {
    final forecast = _forecast;
    if (forecast == null) return const SizedBox.shrink();

    final bins = forecast.bins.where((b) => b.hasForecast).toList();
    if (bins.isEmpty) return const SizedBox.shrink();

    final estimated =
        bins.fold<double>(0, (acc, b) => acc + b.forecast);
    final low = bins.fold<double>(0, (acc, b) => acc + b.low);
    final high = bins.fold<double>(0, (acc, b) => acc + b.high);

    final currency = getDefaultCurrency();
    String fmt(double value) => currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(value, currency)
        : getCurrencyValueString(value);

    final theme = Theme.of(context);
    final textStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Row(
        children: [
          _legendDot(charts.MaterialPalette.gray.shade400),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              "${'Forecast'.i18n}: ${fmt(estimated)} "
              "(${fmt(low)} - ${fmt(high)})",
              style: textStyle,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _legendDot(charts.Color color) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: charts.ColorUtil.toDartColor(color),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _buildCard(context);
  }

  // Ticks creation utils
  List<charts.TickSpec<num>> _createYTicksFromChartData(
      List<StringSeriesRecord> data) {
    if (data.isEmpty) {
      return [charts.TickSpec<num>(0)];
    }

    double maxRecord = 0;
    for (final datum in data) {
      final total = datum.observedValue + datum.forecastValue;
      if (total > maxRecord) maxRecord = total;
    }
    if (maxRecord <= 0) {
      return [charts.TickSpec<num>(0)];
    }

    int maxNumberOfTicks = 4;
    var interval = max(10, (maxRecord / (maxNumberOfTicks * 10)).round() * 10);
    List<charts.TickSpec<num>> ticksNumber = [];
    for (double i = 0; i <= maxRecord + interval; i = i + interval) {
      ticksNumber.add(charts.TickSpec<num>(i.toInt()));
    }
    return ticksNumber;
  }
}