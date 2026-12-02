import 'package:flutter/material.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-tab-page.dart';
import 'package:piggybank/statistics/balance-tab-page.dart';
import 'package:piggybank/i18n.dart';

class StatisticsPage extends StatefulWidget {
  final List<Record?> records;
  final DateTime? from;
  final DateTime? to;
  final RecordsLoader? recordsLoader;
  final Map<int, String?> walletCurrencyMap;
  final Map<int, Wallet> walletMap;
  StatisticsPage(this.from, this.to, this.records,
      {this.recordsLoader,
      this.walletCurrencyMap = const {},
      this.walletMap = const {}});

  @override
  _StatisticsPageState createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage>
    with SingleTickerProviderStateMixin {
  String? _selectedIntervalTitle;
  DateTime? _selectedDate;
  late TabController _tabController;
  late List<Record?> _records;

  @override
  void initState() {
    super.initState();
    _records = widget.records;
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(_handleTabSelection);
  }

  @override
  void didUpdateWidget(StatisticsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.records, oldWidget.records)) {
      _records = widget.records;
    }
  }

  /// Reloads the displayed records through [StatisticsPage.recordsLoader].
  ///
  /// Returns the fresh list so callers (record list refresh, drill-down
  /// loaders) can use it immediately. Falls back to the current snapshot when
  /// no loader was provided.
  Future<List<Record?>> _loadFreshRecords() async {
    final loader = widget.recordsLoader;
    if (loader == null) return _records;
    final fresh = await loader();
    if (mounted && !identical(fresh, _records)) {
      setState(() {
        _records = fresh;
      });
    }
    return fresh;
  }

  Future<void> _refreshRecords() async {
    await _loadFreshRecords();
  }

  /// Builds a loader for one tab's filtered view, so drill-down pages opened
  /// from inside the tab can rebuild their records from the same source.
  RecordsLoader? _tabLoader(bool Function(Record?) predicate) {
    if (widget.recordsLoader == null) return null;
    return () async {
      final fresh = await _loadFreshRecords();
      return fresh.where((r) => r != null && predicate(r)).toList();
    };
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
              _records
                  .where((element) =>
                      isCountedInStatistics(element) &&
                      isExpenseRecordForStatistics(element))
                  .toList(),
              selectedDate: _selectedDate,
              showRecordsToggle: true,
              onRecordsRefresh: _refreshRecords,
              recordsLoader: _tabLoader((element) =>
                  isCountedInStatistics(element) &&
                  isExpenseRecordForStatistics(element)),
              walletCurrencyMap: widget.walletCurrencyMap,
              walletMap: widget.walletMap,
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
              _records
                  .where((element) =>
                      isCountedInStatistics(element) &&
                      isIncomeRecordForStatistics(element))
                  .toList(),
              selectedDate: _selectedDate,
              showRecordsToggle: true,
              onRecordsRefresh: _refreshRecords,
              recordsLoader: _tabLoader((element) =>
                  isCountedInStatistics(element) &&
                  isIncomeRecordForStatistics(element)),
              walletCurrencyMap: widget.walletCurrencyMap,
              walletMap: widget.walletMap,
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
              _records
                  .where((element) => isCountedInStatistics(element))
                  .toList(),
              selectedDate: _selectedDate,
              showRecordsToggle: true,
              onRecordsRefresh: _refreshRecords,
              recordsLoader: _tabLoader(isCountedInStatistics),
              walletCurrencyMap: widget.walletCurrencyMap,
              walletMap: widget.walletMap,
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
