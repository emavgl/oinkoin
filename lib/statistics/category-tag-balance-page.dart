import 'package:flutter/material.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/statistics/balance-tab-page.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';

class CategoryTagBalancePage extends StatefulWidget {
  final String title;
  final List<Record?> records;
  final DateTime from;
  final DateTime to;
  final AggregationMethod? aggregationMethod;
  final Category? category;
  final String? walletName;
  final DateTime? selectedDate;
  final Map<int, String?> walletCurrencyMap;

  /// Rebuilds [records] from their original source so this page can refresh
  /// after a record is edited or deleted from its list.
  final RecordsLoader? recordsLoader;

  CategoryTagBalancePage({
    required this.title,
    required this.records,
    required this.from,
    required this.to,
    required this.aggregationMethod,
    this.category,
    this.walletName,
    this.selectedDate,
    this.walletCurrencyMap = const {},
    this.recordsLoader,
  });

  @override
  _CategoryTagBalancePageState createState() => _CategoryTagBalancePageState();
}

class _CategoryTagBalancePageState extends State<CategoryTagBalancePage> {
  late List<Record?> _currentRecords;
  String? _selectedIntervalTitle;
  DateTime? _selectedIntervalDate;
  Map<int, String?> _effectiveCurrencyMap = {};
  Map<int, Wallet> _effectiveWalletMap = {};

  @override
  void initState() {
    super.initState();
    _currentRecords = List.from(widget.records);
    _selectedIntervalDate = widget.selectedDate;

    _currentRecords.sort((a, b) => b!.dateTime.compareTo(a!.dateTime));

    if (widget.walletCurrencyMap.isEmpty) {
      _loadWalletData();
    } else {
      _effectiveCurrencyMap = widget.walletCurrencyMap;
    }
  }

  Future<void> _loadWalletData() async {
    final db = ServiceConfig.database;
    final wallets = await db.getAllWallets(
        profileId: ProfileService.instance.activeProfileId);
    if (!mounted) return;
    setState(() {
      _effectiveCurrencyMap = buildWalletCurrencyMap(wallets);
      _effectiveWalletMap = {
        for (final w in wallets)
          if (w.id != null) w.id!: w
      };
    });
  }

  /// Reloads the records from [CategoryTagBalancePage.recordsLoader], keeping
  /// the list, charts and summary in sync after an edit/delete.
  Future<List<Record?>> _loadFreshRecords() async {
    final loader = widget.recordsLoader;
    if (loader == null) return _currentRecords;
    final fresh = await loader();
    if (!mounted) return fresh;
    setState(() {
      _currentRecords = List.from(fresh)
        ..sort((a, b) => b!.dateTime.compareTo(a!.dateTime));
    });
    return fresh;
  }

  Future<void> _refreshRecords() async {
    await _loadFreshRecords();
  }

  RecordsLoader? _tabLoader() {
    if (widget.recordsLoader == null) return null;
    return _loadFreshRecords;
  }

  @override
  Widget build(BuildContext context) {
    String title = _selectedIntervalTitle ?? widget.title;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          title,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: BalanceTabPage(
        widget.from,
        widget.to,
        _currentRecords,
        selectedDate: _selectedIntervalDate,
        showRecordsToggle: true,
        forceGroupByType: GroupByType.records,
        hideCategorySelection: widget.category != null,
        hideTagsSelection: widget.category == null && widget.walletName == null,
        hideWalletsSelection: widget.walletName != null,
        walletCurrencyMap: _effectiveCurrencyMap,
        walletMap: _effectiveWalletMap,
        onRecordsRefresh: _refreshRecords,
        recordsLoader: _tabLoader(),
        onIntervalSelected: (newTitle, date) {
          setState(() {
            _selectedIntervalTitle =
                newTitle != null ? "${widget.title} - $newTitle" : null;
            _selectedIntervalDate = date;
          });
        },
      ),
    );
  }
}
