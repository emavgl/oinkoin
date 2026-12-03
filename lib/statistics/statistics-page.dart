import 'package:flutter/material.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/statistics/statistics-tab-page.dart';
import 'package:piggybank/statistics/balance-tab-page.dart';
import 'package:piggybank/i18n.dart';

class StatisticsPage extends StatefulWidget {
  final List<Record?> records;
  final DateTime? from;
  final DateTime? to;
  final Map<int, String?> walletCurrencyMap;
  final Map<int, Wallet> walletMap;

  /// Records before [from], used to fit the forecast models. Optional: without
  /// it the engine only sees the records of the displayed range.
  final List<Record?> forecastHistory;

  /// Whether the charts may draw the estimated part of the bins.
  final bool showForecast;

  StatisticsPage(this.from, this.to, this.records,
      {this.walletCurrencyMap = const {},
      this.walletMap = const {},
      this.forecastHistory = const [],
      this.showForecast = true});

  @override
  _StatisticsPageState createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage>
    with SingleTickerProviderStateMixin {
  String? _selectedIntervalTitle;
  DateTime? _selectedDate;
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabSelection);
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    super.dispose();
  }

  void _handleTabSelection() {
    if (_tabController.indexIsChanging) {
      setState(() {
        _selectedIntervalTitle = null;
        _selectedDate = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String title =
        _selectedIntervalTitle ?? getDateRangeStr(widget.from!, widget.to!);

    return Scaffold(
      body: NestedScrollView(
        headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
          return <Widget>[
            SliverAppBar(
              title: Text(title),
              pinned: false,
              floating: false,
              snap: false,
              forceElevated: innerBoxIsScrolled,
              bottom: TabBar(
                controller: _tabController,
                tabs: [
                  Tab(text: "Expenses".i18n.toUpperCase()),
                  Tab(text: "Income".i18n.toUpperCase()),
                  Tab(text: "Balance".i18n.toUpperCase()),
                ],
              ),
            ),
          ];
        },
        body: TabBarView(
          controller: _tabController,
          children: [
            StatisticsTabPage(
              widget.from,
              widget.to,
              widget.records
                  .where((element) =>
                      isCountedInStatistics(element) &&
                      isExpenseRecordForStatistics(element))
                  .toList(),
              selectedDate: _selectedDate,
              showRecordsToggle: true,
              walletCurrencyMap: widget.walletCurrencyMap,
              walletMap: widget.walletMap,
              forecastHistory: widget.forecastHistory,
              forecastRecordFilter: (record) =>
                  record != null && isExpenseRecordForStatistics(record),
              showForecast: widget.showForecast,
              onIntervalSelected: (newTitle, date, amount) {
                setState(() {
                  _selectedIntervalTitle = newTitle;
                  _selectedDate = date;
                });
              },
            ),
            StatisticsTabPage(
              widget.from,
              widget.to,
              widget.records
                  .where((element) =>
                      isCountedInStatistics(element) &&
                      isIncomeRecordForStatistics(element))
                  .toList(),
              selectedDate: _selectedDate,
              showRecordsToggle: true,
              walletCurrencyMap: widget.walletCurrencyMap,
              walletMap: widget.walletMap,
              forecastHistory: widget.forecastHistory,
              forecastRecordFilter: (record) =>
                  record != null && isIncomeRecordForStatistics(record),
              showForecast: widget.showForecast,
              onIntervalSelected: (newTitle, date, amount) {
                setState(() {
                  _selectedIntervalTitle = newTitle;
                  _selectedDate = date;
                });
              },
            ),
            BalanceTabPage(
              widget.from,
              widget.to,
              widget.records
                  .where((element) => isCountedInStatistics(element))
                  .toList(),
              selectedDate: _selectedDate,
              showRecordsToggle: true,
              walletCurrencyMap: widget.walletCurrencyMap,
              walletMap: widget.walletMap,
              // Without the history and the switch the balance tab had no
              // forecast to draw: the model fell back to the few records of the
              // displayed period.
              forecastHistory: widget.forecastHistory,
              showForecast: widget.showForecast,
              onIntervalSelected: (newTitle, date) {
                setState(() {
                  _selectedIntervalTitle = newTitle;
                  _selectedDate = date;
                });
              },
            ),
          ],
        ),
      ),
    );
  }
}
