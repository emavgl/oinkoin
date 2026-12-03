import 'dart:math';

import 'package:community_charts_common/community_charts_common.dart'
    as common;
import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;
import 'package:flutter/material.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastBin, ForecastResult;
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';

import '../i18n.dart';
import '../models/category-type.dart';

/// Series id of the estimated segment, also used to attach its custom renderer.
const String forecastSeriesId = 'Forecast';

typedef BarChartSelectionCallback = void Function(
    double? amount, DateTime? date, double? forecast);

class BarChartCard extends StatefulWidget {
  final List<Record?> records;
  final AggregationMethod? aggregationMethod;
  final DateTime? from, to;
  /// Reports the tapped bar: [amount] is what is recorded in it, [forecast] the
  /// estimated part (null when the bar has none). The two are reported
  /// separately so the caller never has to guess which of them the chart drew.
  final BarChartSelectionCallback? onSelectionChanged;
  final DateTime? selectedDate;
  final Map<int, String?> walletCurrencyMap;

  /// Estimate for the part of the range that has not happened yet.
  ///
  /// Computed once by the parent so the chart and the overview card always show
  /// the same number.
  final ForecastResult? forecast;

  BarChartCard(this.from, this.to, this.records, this.aggregationMethod,
      {this.onSelectionChanged,
      this.selectedDate,
      this.walletCurrencyMap = const {},
      this.forecast});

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

  ForecastResult? get _forecast => widget.forecast;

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
        widget.forecast != oldWidget.forecast) {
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
        widget.onSelectionChanged?.call(null, null, null);
      } else {
        final selectedDatum = model.selectedDatum.first;
        final data = selectedDatum.datum as StringSeriesRecord;

        if (_selectedIndex == selectedDatum.index) {
          // Toggle off if already selected
          _selectedIndex = null;
          widget.onSelectionChanged?.call(null, null, null);
        } else {
          _selectedIndex = selectedDatum.index;
          // A bar that is only an estimate has nothing recorded: reporting
          // `value` would show 0 EUR next to a bar that visibly reaches
          // 1.300 EUR. The estimate travels as its own argument instead.
          widget.onSelectionChanged?.call(
            data.observedValue,
            data.timestamp,
            data.hasForecast && data.forecastValue > 0
                ? data.forecastValue
                : null,
          );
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

  /// Colour of the real bars: red for expenses, green for income.
  charts.Color _baseColor() {
    final allExpenses = widget.records.isNotEmpty &&
        widget.records
            .every((r) => r?.category?.categoryType == CategoryType.expense);
    final allIncome = widget.records.isNotEmpty &&
        widget.records
            .every((r) => r?.category?.categoryType == CategoryType.income);

    if (allExpenses) return charts.MaterialPalette.red.shadeDefault;
    if (allIncome) return charts.MaterialPalette.green.shadeDefault;
    return charts.MaterialPalette.blue.shadeDefault;
  }

  List<charts.Series<StringSeriesRecord, String>> _createSeriesList() {
    final baseColor = _baseColor();

    charts.Color colorFor(int? index) {
      if (_selectedIndex == null || index == _selectedIndex) {
        return baseColor;
      }
      return baseColor.lighter.lighter;
    }

    // The estimate goes *above* the recorded amount, and in this library the
    // last series in the list is the one stacked at the bottom — measured, not
    // assumed: with the recorded series first the stripes ended up under the
    // solid segment.
    return [
      // Estimated amounts: the part of the bin that has not happened yet.
      // Faded hue of the real series plus diagonal stripes, so an estimate can
      // never be mistaken for recorded spending.
      new charts.Series<StringSeriesRecord, String>(
        id: forecastSeriesId,
        colorFn: (StringSeriesRecord record, int? index) =>
            _forecastFill(baseColor, index),
        domainFn: (StringSeriesRecord entries, _) => entries.key!,
        measureFn: (StringSeriesRecord entries, _) => entries.forecastValue,
        data: _chartData,
      ),
      // Recorded amounts: what really happened, anchored at zero.
      new charts.Series<StringSeriesRecord, String>(
        id: 'Recorded',
        colorFn: (StringSeriesRecord record, int? index) => colorFor(index),
        domainFn: (StringSeriesRecord entries, _) => entries.key!,
        measureFn: (StringSeriesRecord entries, _) => entries.observedValue,
        data: _chartData,
      ),
    ];
  }

  /// Faded version of the bar colour: same hue, much lower opacity.
  charts.Color _forecastFill(charts.Color baseColor, int? index) {
    final dimmed = (_selectedIndex != null && index != _selectedIndex);
    return charts.Color(
      r: baseColor.r,
      g: baseColor.g,
      b: baseColor.b,
      a: dimmed ? 35 : 80,
    );
  }

  charts.Color _forecastStroke(charts.Color baseColor) {
    return charts.Color(
      r: baseColor.r,
      g: baseColor.g,
      b: baseColor.b,
      a: 190,
    );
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
          defaultRenderer: new charts.BarRendererConfig(
            // Must be set here, not on BarChart: the chart-level
            // `barGroupingType` is only applied when no defaultRenderer is
            // given. Without it the recorded and estimated segments render
            // side by side, which also shifts the single bar off its tick.
            groupingType: charts.BarGroupingType.stacked,
            stackedBarPaddingPx: 0,
            cornerStrategy: const charts.ConstCornerStrategy(0),
            // The decorator paints the stripes over the estimated segments
            // only. It lives on the default renderer on purpose: a custom
            // renderer would take the forecast series out of the stack and the
            // segment would be drawn from the baseline instead of on top of
            // the recorded part.
            barRendererDecorator: _ForecastHatchDecorator(
              _forecastStroke(_baseColor()),
            ),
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
    return Container(
        height: 250,
        child: Column(
          children: <Widget>[
            Expanded(
              child: _buildLineChart(context),
            ),
          ],
        ));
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
/// Draws diagonal stripes over the estimated bar segments.
///
/// The built-in `FillPatternType.forwardHatch` fills the bar with a hard-coded
/// white background first, which looks wrong in dark mode; painting the stripes
/// ourselves keeps the bar's own (faded) colour underneath.
class _ForecastHatchDecorator extends common.BarRendererDecorator<String> {
  static const double _spacingPx = 6;
  static const double _strokeWidthPx = 1;

  final charts.Color stroke;

  const _ForecastHatchDecorator(this.stroke);

  @override
  void decorate(
    Iterable<common.ImmutableBarRendererElement<String>> barElements,
    common.ChartCanvas canvas,
    common.GraphicsFactory graphicsFactory, {
    required Rectangle<int> drawBounds,
    required double animationPercent,
    required bool renderingVertically,
    bool rtl = false,
  }) {
    // No animation guard on purpose: the stripes are clipped to the element
    // bounds, so drawing them while the bar grows is correct at every frame.

    for (final element in barElements) {
      // Recorded and estimated bars share the renderer, so skip the ones that
      // are not the estimate.
      if (element.series?.id != forecastSeriesId) continue;
      final bounds = element.bounds;
      if (bounds == null) continue;
      if (bounds.height < 6 || bounds.width < 2) continue;

      for (final segment in forecastHatchSegments(bounds, _spacingPx)) {
        canvas.drawLine(
          points: [segment.$1, segment.$2],
          clipBounds: bounds,
          stroke: stroke,
          strokeWidthPx: _strokeWidthPx,
        );
      }
    }
  }
}

/// 45-degree stripes covering [bounds], spaced [spacing] pixels apart.
///
/// Kept as a pure function so the geometry (which is the part that can be
/// wrong: stripes outside the bar, zero-length lines) is unit-testable without
/// a canvas.
@visibleForTesting
List<(Point<num>, Point<num>)> forecastHatchSegments(
  Rectangle<int> bounds,
  double spacing,
) {
  final segments = <(Point<num>, Point<num>)>[];
  if (spacing <= 0 || bounds.height <= 0 || bounds.width <= 0) return segments;

  final bottom = bounds.bottom.toDouble();
  final top = bounds.top.toDouble();
  final height = bounds.height.toDouble();

  for (var offset = -height; offset < bounds.width; offset += spacing) {
    segments.add((
      Point<num>(bounds.left + offset, bottom),
      Point<num>(bounds.left + offset + height, top),
    ));
  }
  return segments;
}
