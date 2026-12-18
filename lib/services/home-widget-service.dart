import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:home_widget/home_widget.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/home_widgets/widget_views.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/logger.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android home screen widgets (overview, income, expenses, balance, and
/// one configurable widget per budget).
///
/// The native side renders text itself, so figures stay crisp at any widget
/// size; only the small sparkline charts are bitmaps. Values follow the
/// homepage time interval setting. Refresh happens on app events (record
/// and budget changes, launch) plus a manual refresh; Android additionally
/// redraws on its own schedule.
class HomeWidgetService {
  static final _logger = Logger.withClass(HomeWidgetService);

  static const String _providerPackage = 'com.example.piggybank.widget';
  static const String overviewProvider =
      '$_providerPackage.OinkoinOverviewWidgetProvider';
  static const String incomeProvider =
      '$_providerPackage.OinkoinIncomeWidgetProvider';
  static const String expensesProvider =
      '$_providerPackage.OinkoinExpensesWidgetProvider';
  static const String balanceProvider =
      '$_providerPackage.OinkoinBalanceWidgetProvider';
  static const String budgetProvider =
      '$_providerPackage.OinkoinBudgetWidgetProvider';

  /// Maps pinned budget widget instances to budget database ids.
  /// Managed from Settings > Home screen widgets (device-local).
  static const String budgetMappingKey = 'homeWidgetBudgetMap';

  /// Widgets are an Android-only feature in this app.
  static bool get isSupported => Platform.isAndroid;

  static DatabaseInterface get _database => ServiceConfig.database;

  /// Recomputes every widget's data and pushes an update. Best effort:
  /// failures only log so callers (UI event handlers) never break.
  static Future<void> refreshAll() async {
    if (!isSupported) return;
    try {
      final prefs = ServiceConfig.sharedPreferences ??
          await SharedPreferences.getInstance();
      final dark = _isDark(prefs);
      await HomeWidget.saveWidgetData<bool>('oinkoin_dark', dark);
      // App's own background so widgets blend in (dynamic seed theme:
      // read the live theme, fall back to the default seed scheme).
      final brightness = dark ? Brightness.dark : Brightness.light;
      final surface = MaterialThemeInstance.currentTheme?.colorScheme.surface ??
          ColorScheme.fromSeed(
                  seedColor: MaterialThemeInstance.defaultSeedColor,
                  brightness: brightness)
              .surface;
      await HomeWidget.saveWidgetData(
          'oinkoin_background_color', surface.toARGB32());
      final profileId = ProfileService.instance.activeProfileId;
      final interval = getHomepageTimeIntervalEnumSetting();
      final monthStartDay = getHomepageRecordsMonthStartDay();
      final wallets = await _database.getAllWallets(profileId: profileId);
      final walletCurrencyMap = {
        for (final w in wallets)
          if (w.id != null) w.id!: w.currency,
      };
      final records = await getRecordsByHomepageTimeInterval(
        _database,
        interval,
        monthStartDay: monthStartDay,
        profileId: profileId,
      );

      await _refreshTotals(dark, records, walletCurrencyMap);
      await _refreshBudgets(profileId);
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to refresh home screen widgets');
    }
  }

  /// Balance color when amount colorization is disabled: green when
  /// positive, red when negative.
  static Color _balanceFallback(double total) =>
      total >= 0 ? Colors.green : Colors.red;

  static Future<void> _refreshTotals(    bool dark,
    List<Record?> records,
    Map<int, String?> walletCurrencyMap,
  ) async {
    final brightness = dark ? Brightness.dark : Brightness.light;
    final incomeRecords = records.where((r) =>
        r?.category?.categoryType == CategoryType.income && !r!.isTransfer);
    final expenseRecords = records.where((r) =>
        r?.category?.categoryType == CategoryType.expense && !r!.isTransfer);
    final balanceRecords = records.where((r) => r != null && !r.isTransfer);

    String text(Iterable<Record?> rs, {required bool isBalance}) {
      final result = computeConvertedTotal(rs, walletCurrencyMap);
      if (isBalance) {
        return areOppositeSignAmountsEnabled()
            ? formatNetAmountForStatistics(
                result.total,
                currency: result.currency,
              )
            : formatRecordsTotalResult(result);
      }
      return formatNetAmountForStatistics(
        result.total,
        currency: result.currency,
        expectedSign: expectedSignForRecords(rs),
      );
    }

    Future<void> save(String key, Object value) =>
        HomeWidget.saveWidgetData(key, value);

    final incomeTotal =
        computeConvertedTotal(incomeRecords, walletCurrencyMap).total;
    final expenseTotal =
        computeConvertedTotal(expenseRecords, walletCurrencyMap).total;
    final balanceResult = computeConvertedTotal(
        balanceRecords, walletCurrencyMap,
        isAbsValue: false);

    await save('oinkoin_overview_label_income', "Income".i18n);
    await save('oinkoin_overview_label_expenses', "Expenses".i18n);
    await save('oinkoin_overview_label_balance', "Balance".i18n);
    await save(
        'oinkoin_overview_income', text(incomeRecords, isBalance: false));
    await save(
        'oinkoin_overview_expenses', text(expenseRecords, isBalance: false));
    await save(
        'oinkoin_overview_balance', text(balanceRecords, isBalance: true));
    await save('oinkoin_overview_income_color',
        (getAmountColor(incomeTotal, brightness) ?? Colors.green).toARGB32());
    await save('oinkoin_overview_expenses_color',
        (getAmountColor(expenseTotal, brightness) ?? Colors.red).toARGB32());
    await save('oinkoin_overview_balance_color',
        (getAmountColor(balanceResult.total, brightness) ??
                _balanceFallback(balanceResult.total))
            .toARGB32());
    final balanceSeries = dailySeries(balanceRecords,
        isBalance: true, walletCurrencyMap: walletCurrencyMap);
    if (balanceSeries.length > 1) {
      final overviewSpark = await _renderSparkline(
        prefix: 'oinkoin_overview',
        values: balanceSeries,
        color: getAmountColor(balanceResult.total, brightness) ??
            _balanceFallback(balanceResult.total),
      );
      if (overviewSpark != null) {
        await save('oinkoin_overview_spark', overviewSpark);
      }
    }
    await HomeWidget.updateWidget(qualifiedAndroidName: overviewProvider);

    await _refreshSingle(
      provider: incomeProvider,
      prefix: 'oinkoin_income',
      label: "Income".i18n,
      amount: text(incomeRecords, isBalance: false),
      color: getAmountColor(incomeTotal, brightness),
      sparkline: dailySeries(incomeRecords,
          isBalance: false, walletCurrencyMap: walletCurrencyMap),
    );
    await _refreshSingle(
      provider: expensesProvider,
      prefix: 'oinkoin_expenses',
      label: "Expenses".i18n,
      amount: text(expenseRecords, isBalance: false),
      color: getAmountColor(expenseTotal, brightness),
      sparkline: dailySeries(expenseRecords,
          isBalance: false, walletCurrencyMap: walletCurrencyMap),
    );
    await _refreshSingle(
      provider: balanceProvider,
      prefix: 'oinkoin_balance',
      label: "Balance".i18n,
      amount: text(balanceRecords, isBalance: true),
      color: getAmountColor(balanceResult.total, brightness) ??
          _balanceFallback(balanceResult.total),
      sparkline: dailySeries(balanceRecords,
          isBalance: true, walletCurrencyMap: walletCurrencyMap),
    );
  }

  static Future<void> _refreshSingle({
    required String provider,
    required String prefix,
    required String label,
    required String amount,
    required Color? color,
    required List<double> sparkline,
  }) async {
    await HomeWidget.saveWidgetData('${prefix}_label', label);
    await HomeWidget.saveWidgetData('${prefix}_value', amount);
    if (color != null) {
      await HomeWidget.saveWidgetData('${prefix}_color', color.toARGB32());
    }
    if (sparkline.length > 1 && color != null) {
      final path = await _renderSparkline(
          prefix: prefix, values: sparkline, color: color);
      if (path != null) {
        await HomeWidget.saveWidgetData('${prefix}_spark', path);
      }
    }
    await HomeWidget.updateWidget(qualifiedAndroidName: provider);
  }

  static Future<void> _refreshBudgets(int? profileId) async {
    final budgets = (await _database.getBudgets(profileId: profileId))
        .where((b) => !b.isArchived)
        .toList();
    if (budgets.isEmpty) return;
    final byId = {for (final b in budgets) b.id: b};

    List<HomeWidgetInfo> installed = const [];
    try {
      installed = await HomeWidget.getInstalledWidgets();
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to list installed widgets');
      return;
    }
    final mapping = await getBudgetMapping();
    // Auto-assign: with exactly one active budget, point every budget widget
    // that was never explicitly assigned at it. An explicit "None" (sentinel
    // 0) is never overwritten.
    if (budgets.length == 1) {
      final onlyBudgetId = budgets.first.id;
      if (onlyBudgetId != null) {
        var changed = false;
        for (final info in installed) {
          if (info.androidClassName != budgetProvider) continue;
          final widgetId = info.androidWidgetId;
          if (widgetId == null) continue;
          if (!mapping.containsKey(widgetId.toString())) {
            mapping[widgetId.toString()] = onlyBudgetId;
            changed = true;
          }
        }
        if (changed) await _saveBudgetMapping(mapping);
      }
    }
    final allRecords = await _database.getAllRecords(profileId: profileId);
    final wallets = await _database.getAllWallets(profileId: profileId);
    final walletCurrencyMap = buildWalletCurrencyMap(wallets);

    for (final info in installed) {
      if (info.androidClassName != budgetProvider) continue;
      final widgetId = info.androidWidgetId;
      if (widgetId == null) continue;
      final budget = byId[mapping[widgetId.toString()]];
      if (budget == null) continue;
      final cycle = budget.currentCycle();
      final amount = budgetProgressAmount(
          budget,
          matchingBudgetRecords(budget, allRecords.whereType<Record>(), cycle),
          walletCurrencyMap);
      final ratio =
          budget.targetAmount == 0 ? 0.0 : amount / budget.targetAmount;
      final color = budget.budgetType == BudgetType.expense
          ? Colors.red[600]!
          : Colors.green[600]!;
      final prefix = 'oinkoin_budget_$widgetId';
      final percent = '${(ratio * 100).round()}%';
      await HomeWidget.saveWidgetData('${prefix}_name', budget.name);
      await HomeWidget.saveWidgetData('${prefix}_cycle',
          'From %s to %s'.i18n.fill([
            getDateStr(cycle.start),
            getDateStr(cycle.end),
          ]));
      await HomeWidget.saveWidgetData('${prefix}_type',
          budget.budgetType == BudgetType.expense ? 'expense' : 'saving');
      await HomeWidget.saveWidgetData('${prefix}_progress',
          '${getCurrencyValueString(amount)} / ${getCurrencyValueString(budget.targetAmount)}');
      await HomeWidget.saveWidgetData('${prefix}_percent', percent);
      await HomeWidget.saveWidgetData(
          '${prefix}_ratio', (ratio.clamp(0.0, 1.0) * 100).round());
      await HomeWidget.saveWidgetData('${prefix}_color', color.toARGB32());
    }
    await HomeWidget.updateWidget(qualifiedAndroidName: budgetProvider);
  }

  /// Daily totals over the interval for sparklines (signed for balance,
  /// absolute otherwise), capped to the most recent 31 days.
  /// Values are converted to the default currency when [walletCurrencyMap]
  /// is provided, matching the converted headline totals.
  static List<double> dailySeries(
    Iterable<Record?> records, {
    required bool isBalance,
    Map<int, String?>? walletCurrencyMap,
  }) {
    final byDay = <DateTime, double>{};
    for (final record in records) {
      if (record?.value == null || record!.isTransfer) continue;
      final day = DateTime(
        record.localDateTime.year,
        record.localDateTime.month,
        record.localDateTime.day,
      );
      final signed = walletCurrencyMap == null
          ? record.value!
          : convertRecordValueToDefaultCurrency(record, walletCurrencyMap);
      byDay[day] = (byDay[day] ?? 0) + signed;
    }
    final days = byDay.keys.toList()..sort();
    final tail = days.length > 31 ? days.sublist(days.length - 31) : days;
    return [
      for (final day in tail)
        isBalance ? byDay[day]! : byDay[day]!.abs(),
    ];
  }

  /// Renders a transparent sparkline chart for [prefix], returning its path.
  static Future<String?> _renderSparkline({
    required String prefix,
    required List<double> values,
    required Color color,
  }) async {
    try {
      return await HomeWidget.renderFlutterWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 300,
            height: 60,
            child: HomeWidgetSparkline(values: values, color: color),
          ),
        ),
        key: '${prefix}_spark',
        logicalSize: const Size(300, 60),
        pixelRatio: 3.0,
      );
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to render widget sparkline');
      return null;
    }
  }

  static bool _isDark(SharedPreferences prefs) {
    final modeIndex = prefs.getInt(PreferencesKeys.themeMode) ?? 0;
    // "Black" is a dark theme as well, so the shared mapping covers it.
    final mode = MaterialThemeInstance.themeModeFromIndex(modeIndex);
    if (mode == ThemeMode.dark) return true;
    if (mode == ThemeMode.light) return false;
    return SchedulerBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark;
  }

  /// Budget database id per pinned budget-widget instance id.
  ///
  /// An explicit "None" choice is stored as the sentinel `0` (budget ids
  /// start at 1), so auto-assignment never resurrects it. Widgets never
  /// assigned have no entry at all.
  static Future<Map<String, int>> getBudgetMapping() async {
    final prefs = ServiceConfig.sharedPreferences ??
        await SharedPreferences.getInstance();
    final raw = prefs.getString(budgetMappingKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw) as Map<String, dynamic>;
      return {
        for (final entry in decoded.entries)
          if (entry.value is int) entry.key: entry.value as int,
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _saveBudgetMapping(Map<String, int> mapping) async {
    final prefs = ServiceConfig.sharedPreferences ??
        await SharedPreferences.getInstance();
    await prefs.setString(budgetMappingKey, json.encode(mapping));
  }

  /// Sets which budget [androidWidgetId] shows: a budget id, `0` for an
  /// explicit "None", or `null` to clear the assignment.
  static Future<void> setBudgetMapping(
      int androidWidgetId, int? budgetId) async {
    final mapping = await getBudgetMapping();
    final key = androidWidgetId.toString();
    if (budgetId == null) {
      mapping.remove(key);
    } else {
      mapping[key] = budgetId;
    }
    await _saveBudgetMapping(mapping);
  }
}
