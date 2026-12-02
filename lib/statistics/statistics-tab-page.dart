import 'package:flutter/material.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/statistics/forecast-adapter.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastMethod, ForecastResult;
import 'package:piggybank/statistics/overview-card.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-summary-card.dart';
import 'package:piggybank/statistics/statistics-utils.dart';

import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/statistics/bar-chart-card.dart';
import 'package:piggybank/statistics/categories-pie-chart.dart';
import 'package:piggybank/statistics/tags-pie-chart.dart';
import 'package:piggybank/statistics/wallets-pie-chart.dart';
import 'package:piggybank/records/components/records-day-list.dart';

class StatisticsTabPage extends StatefulWidget {
  final List<Record?> records;
  final DateTime? from;
  final DateTime? to;
  final Function(String?, DateTime?, double?)? onIntervalSelected;
  final DateTime? selectedDate;
  final Widget? footer;
  final GroupByType? forceGroupByType;
  final bool showRecordsToggle;
  final bool hideTagsSelection;
  final bool hideCategorySelection;
  final bool hideWalletsSelection;
  final Function? onListBackCallback;

  final Map<int, String?> walletCurrencyMap;
  final Map<int, Wallet> walletMap;

  /// Records before [from], used to fit the forecast models.
  final List<Record?> forecastHistory;

  /// Same filter that produced [records] (expenses / income). The engine needs
  /// it to read [forecastHistory] consistently, otherwise a mixed history
  /// decides the sign of the series and the estimate is silently wrong.
  final bool Function(Record? record)? forecastRecordFilter;

  /// Whether the bar chart may draw the estimated part of the bins.
  final bool showForecast;

  StatisticsTabPage(this.from, this.to, this.records,
      {this.onIntervalSelected,
      this.selectedDate,
      this.footer,
      this.forceGroupByType,
      this.showRecordsToggle = false,
      this.hideTagsSelection = false,
      this.hideCategorySelection = false,
      this.hideWalletsSelection = false,
      this.onListBackCallback,
      this.walletCurrencyMap = const {},
      this.walletMap = const {},
      this.forecastHistory = const [],
      this.forecastRecordFilter,
      this.showForecast = true})
      : super();

  @override
  StatisticsTabPageState createState() => StatisticsTabPageState();
}

class StatisticsTabPageState extends State<StatisticsTabPage> {
  int? indexTab;
  AggregationMethod? aggregationMethod;
  double? selectedAmount;
  double? selectedForecast;
  DateTime? selectedDate;
  String? selectedCategory;
  List<String>? topCategories;
  bool showPieChart = false;
  late GroupByType groupByType;
  GroupByType? filterGroupByType;

  // Forecast cache: computed once per (records, range, aggregation, grouping)
  // so the chart, the overview card and the caption share the same number.
  ForecastResult? _cachedForecast;
  List<Record?>? _forecastRecords;
  DateTime? _forecastFrom;
  DateTime? _forecastTo;
  AggregationMethod? _forecastMethod;
  GroupByType? _forecastGroupBy;
  ForecastMethod? _forecastMethodOverride;

  @override
  void initState() {
    super.initState();
    indexTab = 0; // index identifying the tab
    this.aggregationMethod =
        getAggregationMethodGivenTheTimeRange(widget.from!, widget.to!);
    this.selectedDate = widget.selectedDate;
    this.groupByType = widget.forceGroupByType ?? GroupByType.category;
  }

  @override
  void didUpdateWidget(StatisticsTabPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedDate != oldWidget.selectedDate) {
      setState(() {
        selectedDate = widget.selectedDate;
        if (selectedDate == null) {
          selectedAmount = null;
          selectedForecast = null;
        }
      });
    }
  }

  /// Estimate for the displayed range, or null when forecasts are disabled or
  /// there is nothing left to estimate.
  ForecastResult? _forecastFor(List<Record?> records) {
    if (!widget.showForecast) return null;
    final method = getForcedForecastMethod();
    final unchanged = identical(records, _forecastRecords) &&
        method == _forecastMethodOverride &&
        _forecastFrom == widget.from &&
        _forecastTo == widget.to &&
        _forecastMethod == aggregationMethod &&
        _forecastGroupBy == groupByType;
    if (unchanged) return _cachedForecast;

    _forecastRecords = records;
    _forecastFrom = widget.from;
    _forecastTo = widget.to;
    _forecastMethod = aggregationMethod;
    _forecastGroupBy = groupByType;
    _forecastMethodOverride = method;

    try {
      _cachedForecast = forecastStatisticsChart(
        records: records,
        history: widget.forecastHistory,
        aggregationMethod: aggregationMethod,
        from: widget.from,
        to: widget.to,
        now: DateTime.now(),
        walletCurrencyMap: widget.walletCurrencyMap,
        include: widget.forecastRecordFilter,
        forcedMethod: method,
      );
    } catch (_) {
      // A forecast must never break the statistics page.
      _cachedForecast = null;
    }
    return _cachedForecast;
  }

  List<Widget> _buildNoRecordSlivers() {
    return [
      SliverFillRemaining(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Image.asset(
              'assets/images/no_entry_3.png',
              width: 200,
            ),
            Text(
              "No entries to show.".i18n,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22.0,
              ),
            )
          ],
        ),
      )
    ];
  }

  /// Records the charts draw, filtered by the tag grouping mode.
  ///
  /// Cached: the forecast memo compares the list by identity, and rebuilding
  /// the filtered list on every setState (every tap) would recompute the whole
  /// forecast each time.
  List<Record?>? _visualizedCache;
  List<Record?>? _visualizedSource;
  GroupByType? _visualizedGroupBy;

  List<Record?> _recordsToVisualize() {
    if (!(widget.footer == null && groupByType == GroupByType.tag)) {
      return widget.records;
    }
    if (_visualizedCache != null &&
        identical(_visualizedSource, widget.records) &&
        _visualizedGroupBy == groupByType) {
      return _visualizedCache!;
    }
    _visualizedSource = widget.records;
    _visualizedGroupBy = groupByType;
    _visualizedCache =
        widget.records.where((r) => r!.tags.isNotEmpty).toList();
    return _visualizedCache!;
  }

  List<Widget> _buildContentSlivers() {
    final List<Record?> recordsToVisualize = _recordsToVisualize();

    final List<Widget> slivers = [];
    final forecast = _forecastFor(recordsToVisualize);

    Widget chartWidget = Container();
    if (showPieChart) {
      if (groupByType == GroupByType.tag) {
        chartWidget = TagsPieChart(
          recordsToVisualize,
          selectedTag: selectedCategory,
          walletCurrencyMap: widget.walletCurrencyMap,
          onSelectionChanged: (amount, tag, topTags) {
            setState(() {
              selectedAmount = amount;
              selectedForecast = null;
              selectedCategory = tag;
              topCategories = topTags;
              filterGroupByType = groupByType;
            });
          },
        );
      } else if (groupByType == GroupByType.wallet) {
        chartWidget = WalletsPieChart(
          recordsToVisualize,
          walletMap: widget.walletMap,
          selectedWalletId: selectedCategory,
          walletCurrencyMap: widget.walletCurrencyMap,
          onSelectionChanged: (amount, walletId, topWallets) {
            setState(() {
              selectedAmount = amount;
              selectedForecast = null;
              selectedCategory = walletId;
              topCategories = topWallets;
              filterGroupByType = groupByType;
            });
          },
        );
      } else {
        chartWidget = CategoriesPieChart(
          recordsToVisualize,
          selectedCategory: selectedCategory,
          walletCurrencyMap: widget.walletCurrencyMap,
          onSelectionChanged: (amount, category, topCats) {
            setState(() {
              selectedAmount = amount;
              selectedForecast = null;
              selectedCategory = category;
              topCategories = topCats;
              filterGroupByType = groupByType;
            });
          },
        );
      }
    } else {
      chartWidget = BarChartCard(
        widget.from!,
        widget.to!,
        recordsToVisualize,
        aggregationMethod,
        selectedDate: selectedDate,
        walletCurrencyMap: widget.walletCurrencyMap,
        forecast: forecast,
        onSelectionChanged: (double? amount, DateTime? date,
            double? forecast) {
          setState(() {
            selectedAmount = amount;
            selectedForecast = forecast;
            selectedDate = date;

            if (widget.onIntervalSelected != null) {
              if (date == null) {
                widget.onIntervalSelected!(null, null, null);
              } else {
                String title;
                switch (aggregationMethod!) {
                  case AggregationMethod.DAY:
                    title = getDateStr(date);
                    break;
                  case AggregationMethod.WEEK:
                    title = getWeekStr(date);
                    break;
                  case AggregationMethod.MONTH:
                    title = getMonthStr(date);
                    break;
                  case AggregationMethod.YEAR:
                    title = getYearStr(date);
                    break;
                  default:
                    title = getDateRangeStr(widget.from!, widget.to!);
                }
                widget.onIntervalSelected!(title, date, amount);
              }
            }
          });
        },
      );
    }

    final OverviewCard ov = OverviewCard(
      widget.from,
      widget.to,
      recordsToVisualize,
      aggregationMethod,
      selectedAmount: selectedAmount,
      selectedForecast: selectedForecast,
      selectedDate: selectedDate,
      selectedRecords: (selectedDate != null || selectedCategory != null)
          ? _getSelectionRecords()
          : const [],
      walletCurrencyMap: widget.walletCurrencyMap,
      forecast: forecast,
      actions: <OverviewCardAction>[
        OverviewCardAction(
          icon: showPieChart ? Icons.bar_chart : Icons.pie_chart,
          onTap: () {
            setState(() {
              showPieChart = !showPieChart;
              selectedAmount = null;
              selectedForecast = null;
              selectedDate = null;
              selectedCategory = null;
              topCategories = null;
              filterGroupByType = null;
              if (widget.onIntervalSelected != null) {
                widget.onIntervalSelected!(null, null, null);
              }
            });
          },
          tooltip: showPieChart
              ? "Switch to bar chart".i18n
              : "Switch to pie chart".i18n,
        ),
      ],
    );

    slivers.add(SliverToBoxAdapter(child: ov));
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 10)));
    slivers.add(SliverToBoxAdapter(child: chartWidget));
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 10)));

    // Summary Section
    if (!(groupByType == GroupByType.records && !widget.showRecordsToggle)) {
      slivers.add(SliverToBoxAdapter(
        child: StatisticsSummaryCard(
          records: recordsToVisualize,
          aggregationMethod: aggregationMethod,
          from: widget.from,
          to: widget.to,
          selectedDate: selectedDate,
          selectedCategoryOrTag: selectedCategory,
          topCategories: topCategories,
          groupByType: groupByType,
          showHeaders: true,
          showRecordsToggle: widget.showRecordsToggle,
          hideTagsSelection: widget.hideTagsSelection,
          hideCategorySelection: widget.hideCategorySelection,
          hideWalletsSelection: widget.hideWalletsSelection,
          walletCurrencyMap: widget.walletCurrencyMap,
          walletMap: widget.walletMap,
          onGroupByTypeChanged: (newType) {
            setState(() {
              groupByType = newType;
              // Don't clear selectedCategory/topCategories when switching to Records
              // We need them to filter the records list
              if (newType != GroupByType.records) {
                selectedCategory = null;
                topCategories = null;
                filterGroupByType = null;
                selectedAmount = null;
                selectedForecast = null;
                if (widget.onIntervalSelected != null) {
                  widget.onIntervalSelected!(null, null, null);
                }
              }
            });
          },
        ),
      ));
    }

    if (groupByType == GroupByType.records) {
      if (widget.footer != null) {
        slivers.add(SliverToBoxAdapter(child: widget.footer!));
      } else {
        List<Record?> recordsForList =
            List.from(_getSelectionRecords())
              ..sort((a, b) => b!.dateTime.compareTo(a!.dateTime));

        if (recordsForList.isEmpty) {
          slivers.add(SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(32.0),
              child: Column(
                children: [
                  Icon(Icons.inbox_outlined, size: 64, color: Colors.grey[400]),
                  SizedBox(height: 16),
                  Text(
                    "No entries found".i18n,
                    style: TextStyle(
                      fontSize: 18,
                      color: Colors.grey[600],
                    ),
                  ),
                ],
              ),
            ),
          ));
        }
        slivers.add(RecordsDayList(
          recordsForList,
          isSliver: true,
          onListBackCallback: widget.onListBackCallback,
          walletCurrencyMap: widget.walletCurrencyMap,
        ));
        slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 75)));
      }
    }

    return slivers;
  }

  /// Returns the records matching the current selection: the records of the
  /// selected date/bar period and/or the records of the selected category, tag
  /// or wallet slice (including the "Others" bucket). Shared by the records
  /// list and the overview card so the selected amount reflects exactly the
  /// records that were selected.
  List<Record?> _getSelectionRecords() {
    final bool hasSelection = selectedDate != null ||
        (selectedCategory != null && topCategories != null);
    if (!hasSelection) return widget.records;

    List<Record?> recordsForList = widget.records;

    // Filter by selected date (bar selection)
    if (selectedDate != null) {
      recordsForList = recordsForList.where((r) {
        return truncateDateTime(r!.dateTime, aggregationMethod) ==
            selectedDate;
      }).toList();
    }

    // Filter by selected category/tag/wallet (pie selection)
    if (selectedCategory != null && topCategories != null) {
      if (selectedCategory == "Others".i18n) {
        // Show records for items not in topCategories
        recordsForList = recordsForList.where((r) {
          if (filterGroupByType == GroupByType.tag) {
            return r?.tags.any((tag) => !topCategories!.contains(tag)) ?? false;
          } else if (filterGroupByType == GroupByType.wallet) {
            final recordWalletId =
                r == null ? null : recordCurrencyWalletId(r);
            if (recordWalletId == null) return false;
            return !topCategories!.contains(recordWalletId.toString());
          }
          return !topCategories!.contains(r?.category?.name);
        }).toList();
      } else {
        // Show records for the selected category, tag or wallet
        recordsForList = recordsForList.where((r) {
          if (filterGroupByType == GroupByType.tag) {
            return r?.tags.contains(selectedCategory) ?? false;
          } else if (filterGroupByType == GroupByType.wallet) {
            return r != null &&
                recordCurrencyWalletId(r)?.toString() == selectedCategory;
          }
          return r?.category?.name == selectedCategory;
        }).toList();
      }
    }

    return recordsForList;
  }

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: widget.records.length > 0
          ? _buildContentSlivers()
          : _buildNoRecordSlivers(),
    );
  }
}
