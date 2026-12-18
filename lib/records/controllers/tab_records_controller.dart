import 'dart:developer';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:piggybank/utils/constants.dart';
import 'package:piggybank/statistics/statistics-page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../categories/categories-tab-page-view.dart';
import '../../helpers/alert-dialog-builder.dart';
import '../../helpers/datetime-utility-functions.dart';
import '../../helpers/records-utility-functions.dart';
import '../../i18n.dart';
import '../../models/accounting-calendar.dart';
import '../../models/category.dart';
import '../../models/record.dart';
import '../../models/tag-logic.dart';
import '../../models/wallet.dart';
import '../../premium/splash-screen.dart';
import '../../wallets/wallet-picker-page.dart';
import '../../services/backup-service.dart';
import '../../services/csv-service.dart';
import '../../services/database/database-interface.dart';
import '../../services/pdf-service.dart';
import '../../services/platform-file-service.dart';
import '../../services/profile-service.dart';
import '../../services/recurrent-record-service.dart';
import '../../services/service-config.dart';
import '../../settings/accounting-calendar-preferences.dart';
import '../../settings/constants/homepage-time-interval.dart';
import '../../settings/constants/overview-time-interval.dart';
import '../../settings/constants/preferences-keys.dart';
import '../../settings/preferences-utils.dart';
import '../components/filter_modal_content.dart';
import '../components/pdf_export_sections_dialog.dart';
import '../sankey-export-page.dart';

class TabRecordsController {
  final VoidCallback onStateChanged;
  final DatabaseInterface _database = ServiceConfig.database;
  final TextEditingController _searchController = TextEditingController();
  final GlobalKey<CategoryTabPageViewState> _categoryTabPageViewStateKey =
      GlobalKey();

  // State variables
  List<Record?> records = [];
  List<Record?>? overviewRecords;
  List<Record?>? _overviewBaseRecords;
  List<Record?> filteredRecords = [];
  List<Category?> categories = [];
  List<String> tags = [];

  // Filters state variable
  List<Category?> selectedCategories = [];
  List<String> selectedTags = [];
  bool categoryTagOrLogic = false;
  TagLogic tagLogic = TagLogic.and;

  // Wallet filter state
  List<Wallet> allWallets = [];
  List<Wallet> selectedWallets = [];

  /// Hidden wallets the user picked on purpose. A wallet hidden *after* being
  /// selected drops out of the filter on the next load, so hiding takes
  /// effect; hidden wallets the user selected while already hidden stay.
  Set<int?> _explicitlySelectedHiddenIds = {};
  bool _walletPrefsLoaded = false;
  int? _walletPrefsProfileId;

  // Future records state (for adjusting wallet balances)
  bool _showFutureRecords = true;
  List<Record> _futureRecords = [];

  // Point-in-time balance state: when the selected period has fully elapsed
  // (its end is before today), wallet balances are overridden to reflect
  // their value as of the end of that period, instead of the live total.
  DateTime? _balanceAsOfDate;

  String header = "";
  String _activeProfileName = '';
  int backgroundImageIndex = DateTime.now().month;
  DateTime? customIntervalFrom;
  DateTime? customIntervalTo;
  DateTime? _selectedAccountingMonth;
  DateTimeRange? _loadedRecordsRange;
  bool isSearchingEnabled = false;
  bool _isNavigating = false;

  TabRecordsController({required this.onStateChanged}) {
    _searchController.addListener(_onSearchChanged);
  }

  Future<void> initialize() async {
    await reloadProfileName();
    await _restoreRememberedTimePeriod();
    await updateRecurrentRecordsAndFetchRecords();
    await _fetchCategories();
    await _loadWallets();
  }

  /// Restores the last custom/navigated period when the preference is on.
  Future<void> _restoreRememberedTimePeriod() async {
    final prefs = ServiceConfig.sharedPreferences;
    if (prefs == null) return;
    if (!PreferencesUtils.getOrDefault<bool>(
        prefs, PreferencesKeys.rememberLastTimePeriod)!) {
      return;
    }
    final month = prefs.getInt(PreferencesKeys.lastTimePeriodAccountingMonth);
    if (month != null) {
      final year = month ~/ 100;
      final monthOfYear = month % 100;
      if (year >= 1 && year <= 9999 && monthOfYear >= 1 && monthOfYear <= 12) {
        _setAccountingMonth(DateTime(year, monthOfYear));
        return;
      }
    }

    final fromMs = prefs.getInt(PreferencesKeys.lastTimePeriodFrom);
    final toMs = prefs.getInt(PreferencesKeys.lastTimePeriodTo);
    if (fromMs == null || toMs == null) return;
    final from = DateTime.fromMillisecondsSinceEpoch(fromMs);
    final to = DateTime.fromMillisecondsSinceEpoch(toMs);
    customIntervalFrom = from;
    customIntervalTo = to;
    final savedHeader = prefs.getString(PreferencesKeys.lastTimePeriodHeader);
    header = (savedHeader != null && savedHeader.isNotEmpty)
        ? savedHeader
        : getDateRangeStr(from, to);
  }

  Future<void> _saveTimePeriod() async {
    final prefs = ServiceConfig.sharedPreferences;
    if (prefs == null) return;
    final month = _selectedAccountingMonth;
    if (month != null) {
      await prefs.setInt(PreferencesKeys.lastTimePeriodAccountingMonth,
          AccountingCalendar.monthKey(month));
    } else {
      await prefs.remove(PreferencesKeys.lastTimePeriodAccountingMonth);
    }

    if (month == null &&
        customIntervalFrom != null &&
        customIntervalTo != null) {
      await prefs.setInt(PreferencesKeys.lastTimePeriodFrom,
          customIntervalFrom!.millisecondsSinceEpoch);
      await prefs.setInt(
          PreferencesKeys.lastTimePeriodTo, customIntervalTo!.millisecondsSinceEpoch);
      await prefs.setString(PreferencesKeys.lastTimePeriodHeader, header);
    } else {
      await prefs.remove(PreferencesKeys.lastTimePeriodFrom);
      await prefs.remove(PreferencesKeys.lastTimePeriodTo);
      await prefs.remove(PreferencesKeys.lastTimePeriodHeader);
    }
  }

  Future<void> reloadProfileName() async {
    final profileId = ProfileService.instance.activeProfileId;
    if (profileId == null) {
      _activeProfileName = '';
      return;
    }
    final profile = await _database.getProfileById(profileId);
    _activeProfileName = profile?.name ?? '';
    onStateChanged();
  }

  Future<void> onResume() async {
    await updateRecurrentRecordsAndFetchRecords();
    await _loadWallets();
    runAutomaticBackup(null);
  }

  Future<void> onTabChange() async {
    await updateRecurrentRecordsAndFetchRecords();
    await _loadWallets();
    await _categoryTabPageViewStateKey.currentState?.refreshCategories();
  }

  void dispose() {
    _searchController.dispose();
  }

  // Search functionality
  void _onSearchChanged() => filterRecords();

  void startSearch() {
    isSearchingEnabled = true;
    _searchController.clear();
    selectedCategories = [];
    selectedTags = [];
    filterRecords();
    onStateChanged();
  }

  void stopSearch() {
    isSearchingEnabled = false;
    _searchController.clear();
    selectedCategories = [];
    selectedTags = [];
    filterRecords();
    onStateChanged();
  }

  /// Applies the active search, category, tag and wallet filters to [source].
  ///
  /// Shared by the visible records list and by the forecast history, so the
  /// estimate is fitted on the same subset of records the statistics show.
  List<Record?> _applyActiveFilters(List<Record?> source) {
    List<Record?> tempRecords;

    final hasSearch = _searchController.text.isNotEmpty;
    final hasCategories = selectedCategories.isNotEmpty;
    final hasTags = selectedTags.isNotEmpty;

    if (!hasSearch && !hasCategories && !hasTags) {
      tempRecords = source;
    } else {
      final query = _searchController.text.toLowerCase().trim();

      tempRecords = source.where((record) {
        bool matchesSearch = !hasSearch;
        if (hasSearch) {
          matchesSearch = matchesSmartSearch(record?.title, query) ||
              matchesSmartSearch(record?.description, query) ||
              matchesSmartSearch(record?.category?.name, query) ||
              matchesSmartSearch(record?.tags.join(" "), query);
        }

        final matchesCategories = !hasCategories ||
            selectedCategories.contains(record?.category);
        final matchesTags = !hasTags ||
            (record != null &&
                tagLogic.matches(record.tags, selectedTags));

        final matchesCategoryTagCombo = combineCategoryAndTagFilters(
          hasCategories: hasCategories,
          hasTags: hasTags,
          matchesCategories: matchesCategories,
          matchesTags: matchesTags,
          categoryTagOrLogic: categoryTagOrLogic,
        );

        // Final check includes search
        return matchesSearch && matchesCategoryTagCombo;
      }).toList();
    }

    // Wallet filter
    if (selectedWallets.isNotEmpty) {
      final selectedIds = selectedWallets.map((w) => w.id).toSet();
      tempRecords = applyTransferAwareWalletFilter(tempRecords, selectedIds);
    }

    return tempRecords;
  }

  void filterRecords() {
    final tempRecords = _applyActiveFilters(records);

    if (!const DeepCollectionEquality().equals(filteredRecords, tempRecords)) {
      filteredRecords = tempRecords;
      onStateChanged();
    }
  }

  /// Filters [records] to those belonging to [selectedWalletIds], treating
  /// transfers as visible from both source and destination perspectives.
  ///
  /// - Source match: include the record unchanged (negative value, money out).
  /// - Destination-only match: include a copy with [value] set to the received
  ///   amount ([transferValue] for cross-currency, otherwise `value.abs()`).
  ///   [isDestinationTransferView] is set to true so the UI resolves the
  ///   display currency from [transferWalletId] instead of [walletId].
  /// - Both wallets selected: include once via the source match (no duplicate).
  ///
  /// For a transfer, [isSingleSideTransferView] is set to true exactly when
  /// only one of its two wallets is in [selectedWalletIds] - i.e. the source
  /// match above did NOT also match the destination, or vice versa. The UI
  /// uses this to color the amount by sign (this side's perspective) instead
  /// of the neutral color a fully-visible (or unfiltered) transfer gets.
  @visibleForTesting
  static List<Record?> applyTransferAwareWalletFilter(
    List<Record?> records,
    Set<int?> selectedWalletIds,
  ) {
    final result = <Record?>[];
    for (final r in records) {
      final matchesSource = selectedWalletIds.contains(r?.walletId);
      final matchesDest = r?.isTransfer == true &&
          selectedWalletIds.contains(r?.transferWalletId);

      if (matchesSource) {
        result.add(r?.isTransfer == true
            ? r!.copyWith(isSingleSideTransferView: !matchesDest)
            : r);
      } else if (matchesDest) {
        // Show from destination perspective: use the received amount as value.
        // transferValue holds the destination-currency amount for cross-currency
        // transfers; fall back to value.abs() for same-currency ones.
        final receivedAmount =
            r!.transferValue ?? (r.value != null ? r.value!.abs() : null);
        result.add(r.copyWith(
          value: receivedAmount,
          sourceTransferValue: r.value,
          isDestinationTransferView: true,
          // matchesDest-only (this branch) means the source wallet was not
          // selected, so by construction only one side is visible here.
          isSingleSideTransferView: true,
        ));
      }
    }
    return result;
  }

  /// Returns true when [intervalTo] (the end of a viewed period) falls
  /// entirely before the start of [now]'s calendar day — i.e. the period has
  /// fully elapsed and its wallet balance should be a point-in-time snapshot
  /// rather than the live total.
  @visibleForTesting
  static bool isPastPeriodEnd(DateTime intervalTo, DateTime now) {
    final startOfToday = DateTime(now.year, now.month, now.day);
    return intervalTo.isBefore(startOfToday);
  }

  @visibleForTesting
  bool matchesSmartSearch(String? text, String query) {
    if (text == null || text.isEmpty || query.isEmpty) return false;

    final textLower = text.toLowerCase();
    final queryLower = query.toLowerCase();

    // Split both the text and query into words (handling multiple spaces, punctuation, etc.)
    final words = textLower
        .split(RegExp(r'[\s\-_.,;:!?()]+'))
        .where((word) => word.isNotEmpty)
        .toList();

    final queryTerms = queryLower
        .split(RegExp(r'[\s\-_.,;:!?()]+'))
        .where((term) => term.isNotEmpty)
        .toList();

    if (words.isEmpty || queryTerms.isEmpty) return false;

    // All query terms must match at least one word (AND logic)
    return queryTerms
        .every((term) => words.any((word) => word.startsWith(term)));
  }

  // Data fetching
  Future<void> updateRecurrentRecordsAndFetchRecords() async {
    final activeProfileId = ProfileService.instance.activeProfileId;
    var recurrentRecordService =
        RecurrentRecordService(profileId: activeProfileId);
    final hti = getHomepageTimeIntervalEnumSetting();
    final selectedMonth = _selectedAccountingMonth;
    if (selectedMonth != null) _setAccountingMonth(selectedMonth);

    DateTime intervalFrom;
    DateTime intervalTo;

    if (customIntervalFrom != null) {
      // If the user has manual navigation (Forward/Back), respect it
      intervalFrom = customIntervalFrom!;
      intervalTo = customIntervalTo!;
    } else {
      var interval =
          await getTimeIntervalFromHomepageTimeInterval(_database, hti);
      intervalFrom = interval[0];
      intervalTo = interval[1];
      header = hti == HomepageTimeInterval.CurrentMonth
          ? _accountingMonthHeader(intervalFrom, intervalTo)
          : getHeaderFromHomepageTimeInterval(hti);
    }

    // Wallet balance display mode preference:
    //   - 0 ("Always the latest value", default): never snapshot. Wallet
    //     balances always show the live total, even for past periods.
    //   - 1 ("Value at the end of the time interval"): past periods show a
    //     point-in-time snapshot as of the end of the period (see _loadWallets).
    final prefs = await SharedPreferences.getInstance();
    final walletBalanceMode = PreferencesUtils.getOrDefault<int>(
            prefs, PreferencesKeys.walletBalanceMode) ??
        0;
    if (walletBalanceMode == 1) {
      _balanceAsOfDate =
          isPastPeriodEnd(intervalTo, DateTime.now()) ? intervalTo : null;
    } else {
      _balanceAsOfDate = null;
    }

    // Check if future records should be shown
    final showFutureRecords = PreferencesUtils.getOrDefault<bool>(
            prefs, PreferencesKeys.showFutureRecords) ??
        true;

    final overviewSetting = getHomepageOverviewWidgetTimeIntervalEnumSetting();
    final overviewInterval =
        overviewSetting == OverviewTimeInterval.DisplayedRecords
            ? null
            : await getTimeIntervalFromHomepageTimeInterval(
                _database,
                mapOverviewTimeIntervalToHomepageTimeInterval(overviewSetting),
              );

    // Calculate the view end date based on the current interval and preference
    DateTime viewEndDate;
    if (showFutureRecords) {
      final overviewEnd = overviewInterval?[1];
      viewEndDate = overviewEnd != null && overviewEnd.isAfter(intervalTo)
          ? overviewEnd
          : intervalTo;
    } else {
      // If future records are disabled, only generate up to end of today
      final nowUtc = DateTime.now().toUtc();
      viewEndDate = DateTime.utc(nowUtc.year, nowUtc.month, nowUtc.day)
          .add(DateTimeConstants.END_OF_DAY)
          .add(const Duration(milliseconds: 999));
    }

    // Update recurrent records and get future records
    List<Record> futureRecords =
        await recurrentRecordService.updateRecurrentRecords(viewEndDate);

    // Fetch records from database
    List<Record?> newRecords;
    newRecords = await getRecordsByInterval(_database, intervalFrom, intervalTo,
        profileId: activeProfileId);
    backgroundImageIndex = isFullYear(intervalFrom, intervalTo)
        ? DateTime.now().month
        : intervalFrom.month;

    // Filter future records to only include those within the current time interval.
    // Use calendar-date comparison in the record's own timezone to avoid cross-timezone
    // bleed (e.g. a Vienna-timezone May 1 record appearing in the April London view).
    final fromDate =
        DateTime(intervalFrom.year, intervalFrom.month, intervalFrom.day);
    final toDate = DateTime(intervalTo.year, intervalTo.month, intervalTo.day);

    List<Record> filteredFutureRecords = futureRecords.where((record) {
      final recordLocal = record.dateTime;
      final recordDate =
          DateTime(recordLocal.year, recordLocal.month, recordLocal.day);
      return !recordDate.isBefore(fromDate) && !recordDate.isAfter(toDate);
    }).toList();

    // Store future records within the current view interval for wallet balance
    // adjustment. We use filteredFutureRecords (only those visible in the current
    // interval) rather than the full futureRecords list, so the wallet balance
    // at the top of the summary card stays consistent with the records shown
    // in the income/expenses/balance section below.
    _showFutureRecords = showFutureRecords;
    _futureRecords = filteredFutureRecords;

    // Merge future records with database records (only if enabled)
    List<Record?> allRecords = showFutureRecords
        ? [...newRecords, ...filteredFutureRecords]
        : newRecords;

    records = allRecords;
    _loadedRecordsRange = intervalFrom.isAfter(intervalTo)
        ? null
        : DateTimeRange(start: intervalFrom, end: intervalTo);
    filteredRecords = allRecords;
    _extractTags(allRecords);
    _extractCategories(allRecords);
    filterRecords();

    // Handle overview records
    if (overviewInterval == null) {
      // When set to DisplayedRecords, use the filtered records
      _overviewBaseRecords = null;
      overviewRecords = null;
    } else {
      var overviewFrom = overviewInterval[0];
      var overviewTo = overviewInterval[1];
      var overviewDbRecords = await getRecordsByInterval(
          _database, overviewFrom, overviewTo,
          profileId: activeProfileId);

      // When showFutureRecords is enabled, also merge future records
      // that fall within the overview interval, keeping the wallet balance
      // consistent with the income/expenses displayed in the summary card.
      if (showFutureRecords && futureRecords.isNotEmpty) {
        final fromDate =
            DateTime(overviewFrom.year, overviewFrom.month, overviewFrom.day);
        final toDate =
            DateTime(overviewTo.year, overviewTo.month, overviewTo.day);
        final matchingFuture = futureRecords.where((record) {
          final recordLocal = record.dateTime;
          final recordDate =
              DateTime(recordLocal.year, recordLocal.month, recordLocal.day);
          return !recordDate.isBefore(fromDate) && !recordDate.isAfter(toDate);
        }).toList();
        _overviewBaseRecords = [...overviewDbRecords, ...matchingFuture];
      } else {
        _overviewBaseRecords = overviewDbRecords;
      }
      overviewRecords = _overviewBaseRecords;
    }

    // Refresh wallet balances since records have changed
    await _loadWallets();
    _refreshOverviewRecords();

    onStateChanged();
  }

  void _extractTags(List<Record?> records) {
    final Set<String> uniqueTags = {};
    for (var record in records) {
      if (record != null) {
        uniqueTags.addAll(record.tags);
      }
    }
    tags = uniqueTags.toList();
  }

  void _extractCategories(List<Record?> records) {
    final Set<Category?> uniqueCategories = {};
    for (var record in records) {
      if (record != null && record.category != null) {
        uniqueCategories.add(record.category);
      }
    }
    categories = uniqueCategories.toList();
  }

  Future<void> _fetchCategories() async {
    categories = await _database.getAllCategories();
    onStateChanged();
  }

  void _refreshOverviewRecords() {
    final base = _overviewBaseRecords;
    if (base == null) {
      overviewRecords = null;
      return;
    }
    if (!ServiceConfig.walletsEnabled) {
      overviewRecords = base;
      return;
    }
    if (selectedWallets.isNotEmpty) {
      final selectedIds =
          selectedWallets.map((w) => w.id).whereType<int>().toSet();
      overviewRecords = applyTransferAwareWalletFilter(base, selectedIds);
    } else {
      overviewRecords = base;
    }
  }

  Future<void> _loadWallets() async {
    if (!ServiceConfig.walletsEnabled) {
      // Wallets feature is disabled: clear wallet state so the homepage shows
      // no wallet-related UI and no wallet-based record filtering.
      allWallets = [];
      selectedWallets = [];
      _explicitlySelectedHiddenIds = {};
      _walletPrefsLoaded = false;
      filterRecords();
      _refreshOverviewRecords();
      onStateChanged();
      return;
    }

    final wallets = await _database.getAllWallets(
        profileId: ProfileService.instance.activeProfileId);
    allWallets = wallets.where((w) => !w.isArchived).toList();

    // When showFutureRecords is enabled, adjust wallet balances to include
    // future (planned) record amounts that are generated in-memory but not
    // persisted to the database. This ensures the wallet balance displayed
    // on the homepage matches what users see in the record list.
    if (_showFutureRecords && _futureRecords.isNotEmpty) {
      // Compute future record sums per wallet
      final futureSumByWallet = <int, double>{};
      for (final record in _futureRecords) {
        if (record.walletId != null) {
          futureSumByWallet.update(
            record.walletId!,
            (sum) => sum + (record.value ?? 0.0),
            ifAbsent: () => (record.value ?? 0.0),
          );
        }
        // For transfers, also credit the destination wallet. Same-currency
        // transfers store no transferValue, so fall back to abs(value). This
        // mirrors the persisted-balance query
        // (ABS(COALESCE(transfer_value, value))) and
        // applyTransferAwareWalletFilter, and keeps an internal transfer
        // neutral in the combined "All accounts" balance.
        if (record.transferWalletId != null) {
          final received = record.transferValue ?? record.value?.abs();
          if (received != null) {
            futureSumByWallet.update(
              record.transferWalletId!,
              (sum) => sum + received.abs(),
              ifAbsent: () => received.abs(),
            );
          }
        }
      }

      // Apply future record adjustments to wallet balances
      for (final wallet in allWallets) {
        if (wallet.id != null && futureSumByWallet.containsKey(wallet.id)) {
          wallet.balance =
              (wallet.balance ?? 0.0) + futureSumByWallet[wallet.id]!;
        }
      }
    }

    // For a fully-elapsed period, replace the live balance with a
    // point-in-time snapshot as of the end of that period. Future records
    // never apply here: a future record is by definition dated after "end of
    // today", which can't fall inside a period that already ended before
    // today, so the adjustment above is always a no-op in this branch.
    if (_balanceAsOfDate != null) {
      final asOfWallets = await _database.getWalletsBalanceAsOf(
          _balanceAsOfDate!,
          profileId: ProfileService.instance.activeProfileId);
      final asOfBalanceById = {
        for (final w in asOfWallets)
          if (w.id != null) w.id!: w.balance
      };
      for (final wallet in allWallets) {
        if (wallet.id != null && asOfBalanceById.containsKey(wallet.id)) {
          wallet.balance = asOfBalanceById[wallet.id];
        }
      }
    }

    if (selectedWallets.isNotEmpty) {
      // Re-sync selectedWallets so balances stay fresh after external edits.
      // A wallet hidden after it had been selected leaves the filter, while
      // hidden wallets the user deliberately picked stay selected.
      final selectedIds = selectedWallets.map((w) => w.id).toSet();
      selectedWallets = allWallets
          .where((w) =>
              selectedIds.contains(w.id) &&
              (!w.isHidden || _explicitlySelectedHiddenIds.contains(w.id)))
          .toList();
    } else if (!_walletPrefsLoaded ||
        _walletPrefsProfileId != ProfileService.instance.activeProfileId) {
      // First load, or profile switched: restore saved selection for this profile
      _walletPrefsLoaded = true;
      _walletPrefsProfileId = ProfileService.instance.activeProfileId;
      selectedWallets = [];
      final profileId = ProfileService.instance.activeProfileId;
      if (profileId == null) {
        onStateChanged();
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final savedIds = prefs
              .getStringList(PreferencesKeys.homePageWalletFilter(profileId)) ??
          [];
      if (savedIds.isNotEmpty) {
        final idSet = savedIds.map(int.tryParse).toSet();
        selectedWallets =
            allWallets.where((w) => idSet.contains(w.id)).toList();
        // A saved selection is an explicit choice, hidden wallets included.
        _explicitlySelectedHiddenIds = selectedWallets
            .where((w) => w.isHidden)
            .map((w) => w.id)
            .toSet();
        // Apply the wallet filter to already-fetched records
        filterRecords();
        _refreshOverviewRecords();
        return;
      }
    }
    filterRecords();
    _refreshOverviewRecords();
    onStateChanged();
  }

  Future<void> navigateToWalletPicker(BuildContext context) async {
    final result = await Navigator.push<List<Wallet>>(
      context,
      MaterialPageRoute(
        builder: (_) => WalletPickerPage(
          multiSelect: true,
          initiallySelected: selectedWallets,
          preferencesKey: PreferencesKeys.homePageWalletFilter(
              ProfileService.instance.activeProfileId!),
          asOfDate: _balanceAsOfDate,
        ),
      ),
    );
    if (result != null) {
      // Collapse to "All accounts" only when every wallet is selected and no
      // hidden wallet is involved. With a hidden wallet around, selecting all
      // the listed (visible) wallets stays an explicit selection: that keeps
      // the hidden wallet out of the filter instead of implicitly including
      // it through "All accounts", and an explicitly picked hidden wallet
      // still counts.
      final allWalletsSelected =
          result.length == allWallets.length && !result.any((w) => w.isHidden);
      selectedWallets = allWalletsSelected ? [] : result;
      _explicitlySelectedHiddenIds = selectedWallets
          .where((w) => w.isHidden)
          .map((w) => w.id)
          .toSet();
      filterRecords();
      _refreshOverviewRecords();
      onStateChanged();
    }
  }

  // Navigation methods
  Future<void> navigateToAddNewRecord(BuildContext context,
      {DateTime? initialDate}) async {
    if (_isNavigating) return;
    _isNavigating = true;
    try {
      var categoryIsSet = await _isThereSomeCategory();
      // Transfers do not require a category, but they do require the wallets
      // feature to be available. Let the add flow open when wallets exist even
      // if the user has not created any categories yet.
      if (categoryIsSet || ServiceConfig.walletsEnabled) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => CategoryTabPageView(
              goToEditMovementPage: true,
              key: _categoryTabPageViewStateKey,
              initialDate: initialDate,
            ),
          ),
        );
        await updateRecurrentRecordsAndFetchRecords();
        await _loadWallets();
      } else {
        await _showNoCategoryDialog(context);
      }
    } finally {
      _isNavigating = false;
    }
  }

  Future<void> navigateToStatisticsPage(BuildContext context) async {
    final currencyMap = walletCurrencyMap;
    final wallets = walletMap;

    // One year of history: enough for the seasonal layer and for the rolling
    // backtest the forecast engine uses to pick a model.
    final forecastHistory = await loadForecastHistory();
    final showForecast = getShowStatisticsForecast();
    final range = await _currentRecordsRange();

    if (!context.mounted) return;

    // Statistics follow the homepage wallet filter, which has already been
    // applied to filteredRecords.
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => StatisticsPage(
            range.start, range.end, filteredRecords,
            walletCurrencyMap: currencyMap,
            walletMap: wallets,
            forecastHistory: forecastHistory,
            showForecast: showForecast),
      ),
    );
  }

  /// Records of the last year, used by the statistics forecast, with the same
  /// active filters as [filteredRecords].
  ///
  /// Failures are not fatal: without history the chart simply falls back to
  /// what is inside the displayed range.
  @visibleForTesting
  Future<List<Record?>> loadForecastHistory() async {
    try {
      final now = DateTime.now();
      final from = DateTime(now.year - 1, now.month, now.day);
      final history = await getRecordsByInterval(_database, from, now,
          profileId: ProfileService.instance.activeProfileId);
      return _applyActiveFilters(history);
    } catch (_) {
      return const [];
    }
  }

  // Menu and modal actions
  Future<void> handleMenuAction(BuildContext context, int index) async {
    if (index == 1) {
      await _exportToCSV();
    } else if (index == 2) {
      await _exportToPDF(context);
    } else if (index == 3) {
      await _exportToSankey(context);
    }
  }

  /// The date range shown by the records page, shared by statistics and exports.
  Future<DateTimeRange> _currentRecordsRange() async {
    final loadedRange = _loadedRecordsRange;
    if (loadedRange != null) return loadedRange;
    if (customIntervalTo == null) {
      final interval = await getTimeIntervalFromHomepageTimeInterval(
          _database, getHomepageTimeIntervalEnumSetting());
      return DateTimeRange(start: interval[0], end: interval[1]);
    }
    return DateTimeRange(
      start: customIntervalFrom!,
      end: customIntervalTo!,
    );
  }

  Future<void> showFilterModal(BuildContext context) async {
    List<Category?> usedCategories =
        records.map((record) => record?.category).toSet().toList();
    List<String> usedTags = records
        .expand((record) => record?.tags ?? {})
        .cast<String>()
        .toSet()
        .toList();
    await showModalBottomSheet(
      isScrollControlled: true, // This allows the modal to take more space
      context: context,
      builder: (context) {
        return FilterModalContent(
          categories: usedCategories,
          tags: usedTags,
          currentlySelectedCategories: selectedCategories,
          currentlySelectedTags: selectedTags,
          currentCategoryTagOrLogic: categoryTagOrLogic,
          currentTagLogic: tagLogic,
          onApplyFilters:
              (selectedCategories, selectedTags, categoryTagOrLogic, tagLogic) {
            this.selectedCategories = selectedCategories;
            this.selectedTags = selectedTags;
            this.categoryTagOrLogic = categoryTagOrLogic;
            this.tagLogic = tagLogic;
            filterRecords();
          },
        );
      },
    );
  }

  // Helper methods
  Future<bool> _isThereSomeCategory() async {
    var categories = await _database.getAllCategories();
    return categories.isNotEmpty;
  }

  Future<void> _showNoCategoryDialog(BuildContext context) async {
    AlertDialogBuilder noCategoryDialog = AlertDialogBuilder(
            "No Category is set yet.".i18n)
        .addTrueButtonName("OK")
        .addSubtitle(
            "You need to set a category first. Go to Category tab and add a new category."
                .i18n);

    await showDialog(
      context: context,
      builder: (context) => noCategoryDialog.build(context),
    );
  }

  Future<void> _exportToCSV() async {
    // Build wallet name lookup: ID → name
    final allWallets = await _database.getAllWallets(
        profileId: ProfileService.instance.activeProfileId);
    final walletNames = <int, String>{};
    for (final w in allWallets) {
      walletNames[w.id!] = w.name;
    }

    var csvStr = CSVExporter.createCSVFromRecordList(
      filteredRecords,
      walletNames: walletNames,
    );
    final path = await getApplicationDocumentsDirectory();
    var csvFile = File(path.path + "/records.csv");
    await csvFile.writeAsString(csvStr);

    // Use platform-aware service (share on mobile, save-as on desktop)
    await PlatformFileService.shareOrSaveFile(
      filePath: csvFile.path,
      suggestedName: 'oinkoin_records.csv',
    );
  }

  Future<void> _exportToPDF(BuildContext context) async {
    // PDF export is a Pro feature.
    if (!ServiceConfig.isPremium) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => PremiumSplashScreen()),
      );
      return;
    }

    // Let the user pick which sections to include before generating.
    final sections = await showDialog<Set<PdfSection>>(
      context: context,
      builder: (context) => const PdfExportSectionsDialog(),
    );
    if (sections == null || sections.isEmpty) {
      return;
    }

    // Build wallet lookups: ID → name and ID → currency
    final allWallets = await _database.getAllWallets(
        profileId: ProfileService.instance.activeProfileId);
    final walletNames = <int, String>{};
    for (final w in allWallets) {
      walletNames[w.id!] = w.name;
    }

    // Determine the currently viewed date range, mirroring the statistics page
    final range = await _currentRecordsRange();
    final from = range.start;
    final to = range.end;

    final bytes = await PDFExporter.createPdfFromRecordList(
      filteredRecords,
      from: from,
      to: to,
      walletNames: walletNames,
      walletCurrencyMap: walletCurrencyMap,
      sections: sections,
    );
    final path = await getApplicationDocumentsDirectory();
    var pdfFile = File(path.path + "/records.pdf");
    await pdfFile.writeAsBytes(bytes);

    // Use platform-aware service (share on mobile, save-as on desktop)
    await PlatformFileService.shareOrSaveFile(
      filePath: pdfFile.path,
      suggestedName: 'oinkoin_records.pdf',
    );
  }

  Future<void> _exportToSankey(BuildContext context) async {
    // Sankey export is a Pro feature.
    if (!ServiceConfig.isPremium) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => PremiumSplashScreen()),
      );
      return;
    }

    final range = await _currentRecordsRange();
    final allWallets = await _database
        .getAllWallets(profileId: ProfileService.instance.activeProfileId);

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => SankeyExportPage(
          records: filteredRecords,
          wallets: allWallets,
          from: range.start,
          to: range.end,
          walletsEnabled: ServiceConfig.walletsEnabled,
        ),
      ),
    );
  }

  void runAutomaticBackup(BuildContext? context) {
    log("Checking if automatic backup should be fired!");
    Future.wait([
      BackupService.shouldCreateAutomaticBackup(),
      BackupService.shouldCreateAutomaticDatabaseCopy(),
    ]).then((results) {
      if (results.any((shouldRun) => shouldRun)) {
        log("Automatic backup fired!");
        BackupService.createAutomaticBackup().then((operationSuccess) {
          if (!operationSuccess && context != null) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(BackupService.ERROR_MSG)),
            );
          } else {
            BackupService.removeOldAutomaticBackups();
          }
        });
      } else {
        log("Automatic backup not needed.");
      }
    });
  }

  // Date manipulation methods
  Future<void> updateCustomInterval(
      DateTime from, DateTime to, String newHeader) async {
    _selectedAccountingMonth = null;
    customIntervalFrom = from;
    customIntervalTo = to;
    header = newHeader;
    await _saveTimePeriod();
  }

  /// TODO Resets the homepage navigation to the default "Current" view.
  /// Call this whenever preferences (like Start Day or Interval) are changed.
  Future<void> resetHomepageInterval() async {
    _selectedAccountingMonth = null;
    customIntervalFrom = null;
    customIntervalTo = null;
    await _saveTimePeriod();
  }

  DateTime get accountingMonthLabel {
    final calendar = getAccountingCalendar();
    final startMonth = _selectedAccountingMonth ??
        calendar.startMonthContaining(customIntervalFrom ?? DateTime.now());
    return calendar.labelFor(startMonth);
  }

  Future<void> selectAccountingMonth(DateTime label) async {
    _setAccountingMonth(getAccountingCalendar().startMonthForLabel(label));
    await _saveTimePeriod();
    await updateRecurrentRecordsAndFetchRecords();
  }

  void _setAccountingMonth(DateTime startMonth) {
    _selectedAccountingMonth = startMonth;
    final range = getAccountingCalendar().periodStartingIn(startMonth);
    customIntervalFrom = range[0];
    customIntervalTo = range[1];
    header = _accountingMonthHeader(range[0], range[1]);
  }

  String _accountingMonthHeader(DateTime from, DateTime to) =>
      isFullMonth(from, to)
          ? getMonthStr(from)
          : "${getShortDateStr(from)} - ${getShortDateStr(to)}";

  /// Navigates the homepage view forward or backward by a specific number of intervals.
  ///
  /// [shift] - An integer representing the number of periods to move.
  /// Positive moves forward in time, negative moves backward.
  ///
  /// This method:
  /// 1. Determines the current viewing period (defaults to 'now' if first load).
  /// 2. Calculates the new target period using [calculateInterval].
  /// 3. Updates the global [customIntervalFrom], [customIntervalTo], and [header].
  /// 4. Triggers a database fetch for the new date range.
  Future<void> shiftInterval(int shift) async {
    final hti = getHomepageTimeIntervalEnumSetting();
    final baseDate = customIntervalFrom ?? DateTime.now();
    if (_selectedAccountingMonth != null ||
        hti == HomepageTimeInterval.CurrentMonth) {
      final startMonth = _selectedAccountingMonth ??
          (customIntervalFrom == null
              ? getAccountingCalendar().startMonthContaining(baseDate)
              : baseDate);
      _setAccountingMonth(DateTime(startMonth.year, startMonth.month + shift));
    } else {
      final isYear = hti == HomepageTimeInterval.CurrentYear;
      final targetRef = isYear
          ? DateTime(baseDate.year + shift)
          : DateTime(baseDate.year, baseDate.month, baseDate.day + 7 * shift);
      final range = calculateInterval(hti, targetRef);
      customIntervalFrom = range[0];
      customIntervalTo = range[1];
      header = isYear ? getYearStr(range[0]) : getWeekStr(range[0]);
    }

    await _saveTimePeriod();

    backgroundImageIndex = isFullYear(customIntervalFrom!, customIntervalTo!)
        ? DateTime.now().month
        : customIntervalFrom!.month;

    // Fetch records (now sees customIntervalFrom is not null and uses it)
    await updateRecurrentRecordsAndFetchRecords();
  }

  // Computed properties
  double getHeaderFontSize() => header.length > 13 ? 18.0 : 22.0;
  double getHeaderPaddingBottom() => header.length > 13 ? 15.0 : 13.0;

  bool canShiftBack() => isNavigable;

  bool canShiftForward() => isNavigable;

  /// Shifting is disabled only for the [HomepageTimeInterval.All] view.
  bool get isNavigable =>
      _selectedAccountingMonth != null ||
      getHomepageTimeIntervalEnumSetting() != HomepageTimeInterval.All;

  TextEditingController get searchController => _searchController;

  DatabaseInterface get database => _database;

  String get activeProfileName => _activeProfileName;

  get hasActiveFilters =>
      selectedTags.isNotEmpty || selectedCategories.isNotEmpty;

  // Wallet computed properties
  // Hidden wallets are excluded by default, and only count once the user has
  // selected one explicitly (selectedWallets) or revealed it in the list.
  double get totalWalletsBalance => allWallets
      .where((w) => !w.isHidden)
      .fold(0.0, (sum, w) => sum + (w.balance ?? 0.0));

  double get selectedWalletsBalance {
    if (selectedWallets.isEmpty) return totalWalletsBalance;
    return selectedWallets.fold(0.0, (sum, w) => sum + (w.balance ?? 0.0));
  }

  String get selectedWalletsBalanceString {
    final wallets = selectedWallets.isEmpty
        ? allWallets.where((w) => !w.isArchived && !w.isHidden).toList()
        : selectedWallets;
    return computeCombinedBalanceString(wallets);
  }

  Map<int, String?> get walletCurrencyMap => buildWalletCurrencyMap(allWallets);

  Map<int, Wallet> get walletMap => {
        for (final w in allWallets)
          if (w.id != null) w.id!: w
      };

  /// The end-of-period date wallet balances are currently snapshotted to, or
  /// null when showing the live balance (current/future period).
  DateTime? get balanceAsOfDate => _balanceAsOfDate;

  String get walletRowLabel {
    if (selectedWallets.isEmpty) return "All accounts".i18n;
    if (selectedWallets.length == 1) return selectedWallets.first.name;
    return "%s Wallets".i18n.fill([selectedWallets.length.toString()]);
  }
}
