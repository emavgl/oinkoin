import 'package:flutter/material.dart';
import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;
import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastResult;
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';
import 'package:piggybank/statistics/balance-chart-models.dart';
import 'package:piggybank/statistics/balance-comparison-chart.dart';
import 'package:piggybank/statistics/record-filters.dart';
import '../helpers/records-utility-functions.dart';
import '../i18n.dart';

/// A card displaying balance overview with an interactive comparison chart.
///
/// Features:
/// - Toggle between net savings view and separate income/expense bars
/// - Optional cumulative savings line overlay
/// - Interactive period selection
/// - Overview card integration showing totals for selected period
class UnifiedBalanceCard extends StatefulWidget {
  final List<Record?> records;
  final AggregationMethod? aggregationMethod;
  final DateTime? from;
  final DateTime? to;
  final Function(DateTime?)? onSelectionChanged;
  final DateTime? selectedDate;
  final Map<int, String?> walletCurrencyMap;

  /// Records before [from], used to fit the forecast models.
  final List<Record?> forecastHistory;

  /// Whether the card may show a projected closing balance.
  final bool showForecast;

  const UnifiedBalanceCard(
    this.from,
    this.to,
    this.records,
    this.aggregationMethod, {
    this.onSelectionChanged,
    this.selectedDate,
    this.walletCurrencyMap = const {},
    this.forecastHistory = const [],
    this.showForecast = true,
  }) : super();

  @override
  _UnifiedBalanceCardState createState() => _UnifiedBalanceCardState();
}

class _UnifiedBalanceCardState extends State<UnifiedBalanceCard> {
  late Map<String, ComparisonData> comparisonData;
  late ChartDateRangeConfig dateConfig;
  late BalanceChartTickGenerator tickGenerator;

  late ForecastResult? _netForecast;
  (ForecastResult, ForecastResult)? _forecasts;
  String? _selectedPeriodKey;
  bool _animate = true;
  bool _showNetView = true;
  bool _showCumulativeLine = false;

  @override
  void initState() {
    super.initState();
    _initializeData();
    _refreshForecast();
  }

  @override
  void didUpdateWidget(UnifiedBalanceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldReinitializeData(oldWidget)) {
      _animate = true;
      _initializeData();
    }

    final forecastInputsChanged = widget.records != oldWidget.records ||
        widget.from != oldWidget.from ||
        widget.to != oldWidget.to ||
        widget.aggregationMethod != oldWidget.aggregationMethod ||
        widget.showForecast != oldWidget.showForecast;
    if (forecastInputsChanged) _refreshForecast();

    if (widget.selectedDate != oldWidget.selectedDate) {
      _animate = false;
      _updateSelectionFromDate();
    }
  }

  bool _shouldReinitializeData(UnifiedBalanceCard oldWidget) {
    return widget.records != oldWidget.records ||
        widget.aggregationMethod != oldWidget.aggregationMethod ||
        widget.from != oldWidget.from ||
        widget.to != oldWidget.to;
  }

  void _initializeData() {
    dateConfig = ChartDateRangeConfig.create(
      widget.aggregationMethod!,
      widget.from,
      widget.to,
    );

    final aggregator = ComparisonDataAggregator(widget.aggregationMethod!,
        walletCurrencyMap: widget.walletCurrencyMap);
    comparisonData = aggregator.aggregate(widget.records, dateConfig);
    _applyForecastToPeriods();
    tickGenerator = BalanceChartTickGenerator(widget.aggregationMethod!);

    _updateSelectionFromDate();
  }

  void _updateSelectionFromDate() {
    if (widget.selectedDate == null) {
      _selectedPeriodKey = null;
    } else {
      _selectedPeriodKey = dateConfig.getKey(widget.selectedDate!);
      if (!comparisonData.containsKey(_selectedPeriodKey)) {
        _selectedPeriodKey = null;
      }
    }
  }

  void _onSelectionChanged(charts.SelectionModel<dynamic> model) {
    setState(() {
      _animate = false;

      if (!model.hasDatumSelection) {
        _clearSelection();
        return;
      }

      // Filter out the cumulative line series from selection
      final barDatums = model.selectedDatum
          .where((d) => d.series.id != 'CumulativeBalance')
          .toList();

      if (barDatums.isEmpty) return;

      final selectedDatum = barDatums.first;
      final data = selectedDatum.datum as ComparisonData;

      if (_selectedPeriodKey == data.period) {
        // Toggle off if already selected
        _clearSelection();
      } else {
        _selectedPeriodKey = data.period;
        widget.onSelectionChanged?.call(data.dateTime);
      }
    });
  }

  void _clearSelection() {
    _selectedPeriodKey = null;
    widget.onSelectionChanged?.call(null);
  }

  void _toggleViewMode() {
    setState(() {
      _showNetView = !_showNetView;
      _initializeData();
    });
  }

  void _toggleCumulativeLine() {
    setState(() {
      _showCumulativeLine = !_showCumulativeLine;
    });
  }

  /// Filters records based on the currently selected period.
  List<Record?> _getFilteredRecords() {
    if (_selectedPeriodKey == null) {
      return widget.records;
    }

    final selectedDate = comparisonData[_selectedPeriodKey!]!.dateTime;
    return RecordFilters.byDate(
      widget.records,
      selectedDate,
      widget.aggregationMethod,
    );
  }

  /// Recomputes both sides of the balance forecast and pushes the per-bin
  /// estimates into the chart data.
  void _refreshForecast() {
    _forecasts = _computeForecasts();
    final pair = _forecasts;
    _netForecast = pair == null ? null : netForecast(pair.$1, pair.$2);
    _applyForecastToPeriods();
  }

  /// The expense and income forecasts the balance is built from.
  (ForecastResult, ForecastResult)? _computeForecasts() {
    if (!widget.showForecast) return null;
    if (widget.from == null || widget.to == null) return null;
    try {
      final expenses = forecastStatisticsChart(
        records: widget.records,
        history: widget.forecastHistory,
        aggregationMethod: widget.aggregationMethod,
        from: widget.from,
        to: widget.to,
        now: DateTime.now(),
        walletCurrencyMap: widget.walletCurrencyMap,
        include: (r) => r != null && isExpenseRecordForStatistics(r),
      );
      final income = forecastStatisticsChart(
        records: widget.records,
        history: widget.forecastHistory,
        aggregationMethod: widget.aggregationMethod,
        from: widget.from,
        to: widget.to,
        now: DateTime.now(),
        walletCurrencyMap: widget.walletCurrencyMap,
        include: (r) => r != null && isIncomeRecordForStatistics(r),
      );
      return (expenses, income);
    } catch (_) {
      return null;
    }
  }

  /// Puts the estimate of each period's bin next to the recorded amounts, so the
  /// chart can draw both halves of every bar.
  void _applyForecastToPeriods() {
    final pair = _forecasts;
    for (final entry in comparisonData.entries) {
      if (pair == null) {
        entry.value.expensesForecast = 0;
        entry.value.incomeForecast = 0;
        continue;
      }
      entry.value.expensesForecast =
          _forecastOfBinAt(pair.$1, entry.value.dateTime);
      entry.value.incomeForecast =
          _forecastOfBinAt(pair.$2, entry.value.dateTime);
    }
  }

  double _forecastOfBinAt(ForecastResult result, DateTime periodStart) {
    for (final bin in result.bins) {
      if (bin.start.year == periodStart.year &&
          bin.start.month == periodStart.month &&
          bin.start.day == periodStart.day) {
        return bin.forecast;
      }
    }
    return 0;
  }

  /// The period the user tapped, or null when nothing is selected.
  ComparisonData? get _selectedPeriod =>
      _selectedPeriodKey == null ? null : comparisonData[_selectedPeriodKey!];

  @override
  Widget build(BuildContext context) {
    final selected = _selectedPeriod;
    return Column(
      children: [
        OverviewCard(
          widget.from,
          widget.to,
          // The whole period, like the other tabs: the card derives the
          // selection's amount from `selectedRecords`, and the period's average
          // and median stay meaningful while a bar is selected.
          widget.records,
          widget.aggregationMethod,
          isBalance: true,
          walletCurrencyMap: widget.walletCurrencyMap,
          forecast: _netForecast,
          // Without these the card cannot tell a selected period from a whole
          // one, and a bar that holds only an estimate read as 0 EUR.
          selectedAmount: selected?.netSavings,
          selectedDate: selected?.dateTime,
          selectedForecast: selected == null || selected.netForecast == 0
              ? null
              : selected.netForecast,
          selectedRecords: selected == null ? const [] : _getFilteredRecords(),
          actions: [
            OverviewCardAction(
              icon: _showNetView
                  ? Icons.compare_arrows
                  : Icons.account_balance_wallet,
              onTap: _toggleViewMode,
              tooltip: _showNetView
                  ? "Switch to separate income and expense bars".i18n
                  : "Switch to net savings view".i18n,
            ),
            OverviewCardAction(
              icon: _showCumulativeLine
                  ? Icons.horizontal_rule
                  : Icons.show_chart,
              onTap: _toggleCumulativeLine,
              tooltip: _showCumulativeLine
                  ? "Hide cumulative balance line".i18n
                  : "Show cumulative balance line".i18n,
            ),
          ],
        ),
        const Divider(height: 1, indent: 24, endIndent: 24),
        Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          height: 300,
          child: BalanceComparisonChart(
            data: comparisonData,
            showNetView: _showNetView,
            showCumulativeLine: _showCumulativeLine,
            selectedPeriodKey: _selectedPeriodKey,
            animate: _animate,
            onSelectionChanged: _onSelectionChanged,
          ),
        ),
      ],
    );
  }
}
