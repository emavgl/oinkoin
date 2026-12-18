import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:intl/number_symbols.dart';
import 'package:intl/number_symbols_data.dart';
import 'package:piggybank/i18n.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/currency.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/records-per-day.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/homepage-time-interval.dart';
import 'package:piggybank/settings/constants/overview-time-interval.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/settings/currencies-page.dart';
import 'package:piggybank/settings/preferences-utils.dart';

import 'banner-image-service.dart';
import 'datetime-utility-functions.dart';
import 'intl-locale-utils.dart';

/// Placeholder shown instead of monetary amounts when privacy mode is on.
/// Bullets sit vertically centered in most fonts, unlike asterisks.
const String obscuredAmountText = '••••';

/// Which side of [record]'s transfer [budget] sees.
///
/// Returns:
/// - `-1` when the budget includes the source wallet only (money left it),
/// - `1` when the budget includes the destination wallet only (money entered
///   it),
/// - `0` when the budget sees both wallets, neither wallet, or has no wallet
///   filter at all.
///
/// A budget with no wallet filter spans every wallet, so it sees both sides
/// and the transfer nets out to zero.
int transferBudgetSide(Budget budget, Record record) {
  if (!record.isTransfer ||
      !ServiceConfig.walletsEnabled ||
      budget.walletIds.isEmpty) {
    return 0;
  }
  final sourceIncluded = budget.walletIds.contains(record.walletId);
  final destinationIncluded =
      budget.walletIds.contains(record.transferWalletId);
  if (sourceIncluded == destinationIncluded) return 0;
  return sourceIncluded ? -1 : 1;
}

/// Records of [records] counting toward [budget] in [cycle] (category,
/// tags, wallets, and transfer handling included).
List<Record> matchingBudgetRecords(
  Budget budget,
  Iterable<Record> records,
  BudgetCycle cycle,
) {
  // Read once: the getter goes to SharedPreferences, and asking it per record
  // cost a preferences lookup for every record of the history, on every call.
  final hasWalletFilter =
      ServiceConfig.walletsEnabled && budget.walletIds.isNotEmpty;
  return records.where((record) {
    if (!_isInBudgetCycle(record, cycle)) return false;

    // Transfers move money between the user's own wallets, so a budget that
    // sees both wallets must not count them at all. A budget that sees only
    // one side counts the money leaving (source) or entering (destination)
    // that wallet. The wallet side is not enough on its own: when the budget
    // also filters by categories or tags, the transfer must carry the
    // matching labels, otherwise a movement between wallets would show up in
    // a budget it was never tagged for.
    if (record.isTransfer) {
      return transferBudgetSide(budget, record) != 0 &&
          _matchesBudgetCategoriesAndTags(budget, record);
    }

    final matchesWallet =
        !hasWalletFilter || budget.walletIds.contains(record.walletId);
    // Saving budgets are net: they can count both income and expense records
    // so expenses can be subtracted from income.
    final matchesType = budget.budgetType == BudgetType.saving
        ? (record.category?.categoryType == CategoryType.income ||
            record.category?.categoryType == CategoryType.expense)
        : record.category?.categoryType == budget.recordCategoryType;
    if (!matchesType || !matchesWallet) {
      return false;
    }
    return _matchesBudgetCategoriesAndTags(budget, record);
  }).toList();
}

/// Whether [record] falls on one of [cycle]'s days, both ends included.
///
/// Extracted so the end-of-day boundary is decided in one place rather than
/// re-derived by every caller that slices a history by date.
bool _isInBudgetCycle(Record record, BudgetCycle cycle) {
  final recordDate = record.dateTime;
  final cycleEnd = DateTime(
    cycle.end.year,
    cycle.end.month,
    cycle.end.day,
    23,
    59,
    59,
  );
  return !recordDate.isBefore(cycle.start) && !recordDate.isAfter(cycleEnd);
}

/// Combines the category and tag filter results using the connector selected
/// by the user. When only one filter is active, that filter decides on its own.
bool combineCategoryAndTagFilters({
  required bool hasCategories,
  required bool hasTags,
  required bool matchesCategories,
  required bool matchesTags,
  required bool categoryTagOrLogic,
}) {
  if (hasCategories && hasTags) {
    return categoryTagOrLogic
        ? matchesCategories || matchesTags
        : matchesCategories && matchesTags;
  }
  return matchesCategories && matchesTags;
}

/// Whether [record] satisfies [budget]'s category and tag filters.
///
/// Category names are ORed. Selected tags follow [Budget.tagLogic]
/// (AND/OR/NOT/NOT ALL). Excluded tags from the earlier NOT filter are still
/// honoured for budgets saved before the current tag filter. Transfers have no
/// real category, but they can carry a category and tags as labels; the same
/// filter semantics apply to them.
bool _matchesBudgetCategoriesAndTags(Budget budget, Record record) {
  final hasCategories = budget.categoryNames.isNotEmpty;
  final hasSelectedTags = budget.tags.isNotEmpty;
  final hasExcludedTags = budget.legacyExcludedTags.isNotEmpty;
  final hasTags = hasSelectedTags || hasExcludedTags;
  final matchesCategories =
      !hasCategories || budget.categoryNames.contains(record.category?.name);

  final matchesSelectedTags = hasSelectedTags
      ? budget.tagLogic.matches(record.tags, budget.tags)
      : true;
  final matchesExcludedTags = !hasExcludedTags ||
      budget.legacyExcludedTagLogic.matches(
        record.tags,
        budget.legacyExcludedTags,
      );
  final matchesTags = matchesSelectedTags && matchesExcludedTags;

  return combineCategoryAndTagFilters(
    hasCategories: hasCategories,
    hasTags: hasTags,
    matchesCategories: matchesCategories,
    matchesTags: matchesTags,
    categoryTagOrLogic: budget.categoryTagOrLogic,
  );
}

/// Signed amount [record] contributes to [budget]'s progress.
///
/// The record's sign is its cash-flow direction: money leaving is negative,
/// money entering is positive. Expense budgets measure net spending, so the
/// signed value is negated (a refund with a positive value reduces progress).
/// Saving budgets are net: income adds to the progress and expenses subtract
/// from it, so they use the signed value as-is.
///
/// Budgets are denominated in the user's default (main) currency. When
/// [walletCurrencyMap] is provided, the record's value is converted from its
/// wallet currency to the default currency first (same as statistics);
/// without a map, or when no rate is available, the raw value is used.
double budgetRecordAmount(
  Budget budget,
  Record record, [
  Map<int, String?>? walletCurrencyMap,
]) {
  if (record.isTransfer) {
    final side = transferBudgetSide(budget, record);
    if (side == 0) return 0;
    final sent = (record.value ?? 0.0).abs();
    final received = (record.transferValue ?? sent).abs();
    if (side < 0) {
      return -_convertValueToDefaultCurrency(
        sent,
        record.walletId,
        walletCurrencyMap,
      );
    }
    return _convertValueToDefaultCurrency(
      received,
      record.transferWalletId,
      walletCurrencyMap,
    );
  }

  final raw = record.value ?? 0.0;
  final signed =
      walletCurrencyMap == null ? raw : _budgetRecordValueInDefaultCurrency(record, walletCurrencyMap);
  return budget.budgetType == BudgetType.saving ? signed : -signed;
}

/// Signed total of [records] counting toward [budget]'s progress.
/// Pass [walletCurrencyMap] (wallet ID → currency ISO code) so foreign
/// currencies are converted to the default currency before summing.
double budgetProgressAmount(
  Budget budget,
  Iterable<Record> records, [
  Map<int, String?>? walletCurrencyMap,
]) {
  return records.fold<double>(
    0,
    (sum, record) => sum + budgetRecordAmount(budget, record, walletCurrencyMap),
  );
}

/// Returns [record]'s signed value expressed in the default currency,
/// mirroring statistics aggregation. Falls back to the raw value when there
/// is no default currency, no wallet currency, or no conversion rate.
double convertRecordValueToDefaultCurrency(
  Record record,
  Map<int, String?> walletCurrencyMap,
) =>
    _convertValueToDefaultCurrency(
      record.value ?? 0.0,
      record.walletId,
      walletCurrencyMap,
    );

/// Converts [raw] from [walletId]'s currency to the default currency when a
/// [walletCurrencyMap] is given; otherwise returns [raw] unchanged.
double _convertValueToDefaultCurrency(
  double raw,
  int? walletId,
  Map<int, String?>? walletCurrencyMap,
) {
  if (walletCurrencyMap == null) return raw;
  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency == null || defaultCurrency.isEmpty) return raw;
  final currency = walletId != null ? walletCurrencyMap[walletId] : null;
  if (currency == null || currency.isEmpty || currency == defaultCurrency) {
    return raw;
  }
  return convertAmount(raw, currency, defaultCurrency) ?? raw;
}

double _budgetRecordValueInDefaultCurrency(
  Record record,
  Map<int, String?> walletCurrencyMap,
) =>
    convertRecordValueToDefaultCurrency(record, walletCurrencyMap);

/// Masked amount widget for privacy mode, centered where the amount was.
Widget obscuredAmountTextWidget(TextStyle? style) {
  return Text(
    obscuredAmountText,
    style: style,
    textAlign: TextAlign.center,
    overflow: TextOverflow.ellipsis,
  );
}

List<RecordsPerDay> groupRecordsByDay(List<Record?> records) {
  /// Groups the records by days using a Map<DateTime, List<Record>>.
  /// It returns a list of RecordsPerDay objects, each containing at least 1 record.
  Map<DateTime, List<Record?>> movementsGroups = {};

  // Iterate over each record and group them by date (year, month, day).
  for (var record in records) {
    if (record != null) {
      DateTime dateKey = DateTime(
          record.dateTime.year, record.dateTime.month, record.dateTime.day);

      if (!movementsGroups.containsKey(dateKey)) {
        movementsGroups[dateKey] = [];
      }
      movementsGroups[dateKey]!.add(record);
    }
  }

  // Convert the map to a queue of RecordsPerDay objects.
  Queue<RecordsPerDay> movementsPerDay = Queue();
  movementsGroups.forEach((date, groupedMovements) {
    if (groupedMovements.isNotEmpty) {
      groupedMovements.sort((a, b) {
        if (a == null || b == null) return 0;
        final timeCmp = b.dateTime.compareTo(a.dateTime);
        if (timeCmp != 0) return timeCmp;
        // Same datetime: newer records first. Record ids are uuids, so the
        // insertion order (database rowid) is used as tie-break instead.
        final orderCmp =
            (b.creationOrder ?? 0).compareTo(a.creationOrder ?? 0);
        if (orderCmp != 0) return orderCmp;
        return (b.id ?? '').compareTo(a.id ?? '');
      });
      movementsPerDay.addFirst(RecordsPerDay(date, records: groupedMovements));
    }
  });

  // Convert the queue to a list and sort it in descending order by date.
  var movementsDayList = movementsPerDay.toList();
  movementsDayList.sort((b, a) => a.dateTime!.compareTo(b.dateTime!));

  return movementsDayList;
}

String getGroupingSeparator() {
  return PreferencesUtils.getOrDefault<String>(
      ServiceConfig.sharedPreferences!, PreferencesKeys.groupSeparator)!;
}

String getDecimalSeparator() {
  return PreferencesUtils.getOrDefault<String>(
      ServiceConfig.sharedPreferences!, PreferencesKeys.decimalSeparator)!;
}

bool getOverwriteDotValue() {
  if (getDecimalSeparator() == ".") return false;
  return PreferencesUtils.getOrDefault<bool>(ServiceConfig.sharedPreferences!,
      PreferencesKeys.overwriteDotValueWithComma)!;
}

bool getOverwriteCommaValue() {
  if (getDecimalSeparator() == ",") return false;
  return PreferencesUtils.getOrDefault<bool>(ServiceConfig.sharedPreferences!,
      PreferencesKeys.overwriteCommaValueWithDot)!;
}

int getNumberDecimalDigits() {
  return PreferencesUtils.getOrDefault<int>(
    ServiceConfig.sharedPreferences!,
    PreferencesKeys.numberDecimalDigits,
  )!;
}

/// Resolves the effective decimal-digit count for an amount field.
///
/// Priority: [fieldOverride] (an explicit per-field value) wins first, then
/// the per-currency override configured for [currencyCode] (see
/// [getCurrencyDecimalDigitsOverride]), then the global
/// [getNumberDecimalDigits] preference. Centralizes the fallback so every
/// amount-input call site (formatters, hint text, rounding, display
/// formatting) agrees on the same value.
int resolveDecimalDigits(int? fieldOverride, {String? currencyCode}) {
  if (fieldOverride != null) return fieldOverride;
  final currencyOverride = getCurrencyDecimalDigitsOverride(currencyCode);
  if (currencyOverride != null) return currencyOverride;
  return getNumberDecimalDigits();
}

bool getAmountInputAutoDecimalShift() {
  if (getNumberDecimalDigits() <= 0) return false;
  return PreferencesUtils.getOrDefault<bool>(
    ServiceConfig.sharedPreferences!,
    PreferencesKeys.amountInputAutoDecimalShift,
  )!;
}

Locale getCurrencyLocale() {
  return ServiceConfig.currencyLocale!;
}

bool usesWesternArabicNumerals(Locale locale) {
  // intl has no number data for every locale we support (Tibetan "bo", for
  // instance) and throws ArgumentError instead of falling back. Without data
  // the numerals of the locale are unknown, so report false: callers then
  // fall back to the default locale rather than crashing.
  if (findNumberFormatLocaleTag(locale.toString()) == null) {
    return false;
  }

  NumberFormat numberFormat = new NumberFormat.currency(
      locale: locale.toString(), symbol: "", decimalDigits: 2);

  numberFormat.turnOffGrouping();

  return numberFormat.format(1234).contains("1234");
}

/// Builds a [NumberFormat] using the user's locale/separator customizations.
///
/// If [decimalDigits] is provided, it overrides the global
/// [PreferencesKeys.numberDecimalDigits] preference for this format only.
NumberFormat getNumberFormatWithCustomizations(
    {turnOffGrouping = false, locale, int? decimalDigits}) {
  NumberFormat? numberFormat;

  String? userDefinedGroupSeparator = PreferencesUtils.getOrDefault<String?>(
      ServiceConfig.sharedPreferences!, PreferencesKeys.groupSeparator);

  decimalDigits ??= PreferencesUtils.getOrDefault<int>(
      ServiceConfig.sharedPreferences!, PreferencesKeys.numberDecimalDigits)!;

  try {
    if (locale == null) {
      locale = getCurrencyLocale();
    }

    // Redirect to a locale intl knows about, so unsupported locales (e.g. "bo")
    // fall back to the default symbols instead of throwing ArgumentError.
    final localeTag = resolveNumberFormatLocaleTag(locale.toString());

    NumberFormat referenceNumberFormat = new NumberFormat.currency(
        locale: localeTag, symbol: "", decimalDigits: decimalDigits);

    numberFormatSymbols['custom_locale'] = new NumberSymbols(
        NAME: "c",
        DECIMAL_SEP: getDecimalSeparator(),
        GROUP_SEP: getGroupingSeparator(),
        PERCENT: referenceNumberFormat.symbols.PERCENT,
        ZERO_DIGIT: referenceNumberFormat.symbols.ZERO_DIGIT,
        PLUS_SIGN: referenceNumberFormat.symbols.PLUS_SIGN,
        MINUS_SIGN: referenceNumberFormat.symbols.MINUS_SIGN,
        EXP_SYMBOL: referenceNumberFormat.symbols.EXP_SYMBOL,
        PERMILL: referenceNumberFormat.symbols.PERMILL,
        INFINITY: referenceNumberFormat.symbols.INFINITY,
        NAN: referenceNumberFormat.symbols.NAN,
        DECIMAL_PATTERN: referenceNumberFormat.symbols.DECIMAL_PATTERN,
        SCIENTIFIC_PATTERN: referenceNumberFormat.symbols.SCIENTIFIC_PATTERN,
        PERCENT_PATTERN: referenceNumberFormat.symbols.PERCENT_PATTERN,
        CURRENCY_PATTERN: referenceNumberFormat.symbols.CURRENCY_PATTERN,
        DEF_CURRENCY_CODE: referenceNumberFormat.symbols.DEF_CURRENCY_CODE);

    numberFormat = new NumberFormat.currency(
        locale: "custom_locale", symbol: "", decimalDigits: decimalDigits);

    // Copy over some properties
    numberFormat.maximumIntegerDigits =
        referenceNumberFormat.maximumIntegerDigits;
    numberFormat.minimumIntegerDigits =
        referenceNumberFormat.minimumIntegerDigits;

    numberFormat.minimumExponentDigits =
        referenceNumberFormat.minimumExponentDigits;

    numberFormat.maximumFractionDigits =
        referenceNumberFormat.maximumFractionDigits;
    numberFormat.minimumFractionDigits =
        referenceNumberFormat.minimumFractionDigits;

    numberFormat.maximumSignificantDigits =
        referenceNumberFormat.maximumSignificantDigits;
    numberFormat.minimumSignificantDigits =
        referenceNumberFormat.minimumSignificantDigits;
  } on Exception catch (_) {
    numberFormat = new NumberFormat.currency(
        locale: "en_US", symbol: "", decimalDigits: decimalDigits);
  } on ArgumentError catch (_) {
    numberFormat = new NumberFormat.currency(
        locale: "en_US", symbol: "", decimalDigits: decimalDigits);
  }

  bool mustRemoveGrouping = (userDefinedGroupSeparator != null &&
          userDefinedGroupSeparator.isEmpty) ||
      turnOffGrouping;

  if (mustRemoveGrouping) {
    numberFormat.turnOffGrouping();
  }

  return numberFormat;
}

void setNumberFormatCache() {
  Locale toSet = ServiceConfig.currencyLocale!;
  ServiceConfig.currencyNumberFormat =
      getNumberFormatWithCustomizations(locale: toSet);
  ServiceConfig.currencyNumberFormatWithoutGrouping =
      getNumberFormatWithCustomizations(locale: toSet, turnOffGrouping: true);
}

String getCurrencyValueString(double? value, {turnOffGrouping = false}) {
  if (value == null) return "";
  NumberFormat? numberFormat;
  if (turnOffGrouping) {
    numberFormat = ServiceConfig.currencyNumberFormatWithoutGrouping;
  } else {
    numberFormat = ServiceConfig.currencyNumberFormat;
  }
  if (numberFormat == null) {
    setNumberFormatCache();
    if (turnOffGrouping) {
      numberFormat = ServiceConfig.currencyNumberFormatWithoutGrouping!;
    } else {
      numberFormat = ServiceConfig.currencyNumberFormat!;
    }
  }
  // The format is built with an empty symbol, but locales whose currency
  // pattern places the symbol after the number (e.g. it, de, fr) keep the
  // space reserved for it, yielding a trailing space. The symbol is inserted
  // separately, so strip any stray leading/trailing whitespace.
  return numberFormat.format(value).trim();
}

/// Like [tryParseCurrencyString] but preserves a leading minus sign.
/// Use this when the input may legitimately be negative (e.g. wallet balance).
double? tryParseSignedCurrencyString(String toParse) {
  final isNegative = toParse.trimLeft().startsWith('-');
  final result = tryParseCurrencyString(toParse.replaceFirst('-', ''));
  if (result == null) return null;
  return isNegative ? -result : result;
}

double? tryParseCurrencyString(String toParse) {
  try {
    // Apparently numberFormat.parse is very fragile if for some reason
    // the string contains characters which are not the decimal or the
    // group separator, for this reason, it is better to strip those characters
    // in advance.
    toParse = stripUnknownPatternCharacters(toParse);
    NumberFormat? numberFormat = ServiceConfig.currencyNumberFormat;
    if (numberFormat == null) {
      setNumberFormatCache();
      numberFormat = ServiceConfig.currencyNumberFormat!;
    }
    double r = numberFormat.parse(toParse).toDouble();
    return r;
  } catch (e) {
    return null;
  }
}

String stripUnknownPatternCharacters(String toParse) {
  String decimalSeparator = getDecimalSeparator();
  String groupingSeparator = getGroupingSeparator();
  // Use a regular expression to keep only digits,
  // the decimal separator, and the grouping separator
  String pattern = '[0-9' +
      RegExp.escape(decimalSeparator) +
      RegExp.escape(groupingSeparator) +
      ']';
  RegExp regex = RegExp(pattern);
  String result =
      toParse.split('').where((char) => regex.hasMatch(char)).join();
  return result;
}

// -1 for default
ImageProvider getBackgroundImage(int monthIndex) {
  return BannerImageService.getBannerImage(monthIndex);
}

Future<List<Record?>> getAllRecords(DatabaseInterface database,
    {int? profileId}) async {
  return await database.getAllRecords(profileId: profileId);
}

Future<DateTime?> getDateTimeFirstRecord(DatabaseInterface database) async {
  return await database.getDateTimeFirstRecord();
}

Future<List<Record?>> getRecordsByInterval(
    DatabaseInterface database, DateTime? _from, DateTime? _to,
    {int? profileId}) async {
  return await database.getAllRecordsInInterval(_from, _to,
      profileId: profileId);
}

Future<List<Record?>> getRecordsByMonth(
    DatabaseInterface database, int year, int month,
    {int? profileId}) async {
  /// Returns the list of movements of a given month identified by
  /// :year and :month integers.
  DateTime _from = new DateTime(year, month, 1);
  DateTime _to = getEndOfMonth(year, month);
  return await getRecordsByInterval(database, _from, _to, profileId: profileId);
}

Future<List<Record?>> getRecordsByYear(DatabaseInterface database, int year,
    {int? profileId}) async {
  /// Returns the list of movements of a given year identified by
  /// :year integer.
  DateTime _from = new DateTime(year, 1, 1);
  DateTime _to = new DateTime(year, 12, 31, 23, 59);
  return await getRecordsByInterval(database, _from, _to, profileId: profileId);
}

HomepageTimeInterval getHomepageTimeIntervalEnumSetting() {
  var userDefinedHomepageIntervalIndex = PreferencesUtils.getOrDefault<int>(
      ServiceConfig.sharedPreferences!, PreferencesKeys.homepageTimeInterval)!;
  return HomepageTimeInterval.values[userDefinedHomepageIntervalIndex];
}

/// Whether the statistics bar chart should draw the estimated part of the
/// bins (future weeks/months). Defaults to true.
bool getShowStatisticsForecast() {
  final prefs = ServiceConfig.sharedPreferences;
  if (prefs == null) return true;
  return PreferencesUtils.getOrDefault<bool>(
          prefs, PreferencesKeys.showStatisticsForecast) ??
      true;
}

OverviewTimeInterval getHomepageOverviewWidgetTimeIntervalEnumSetting() {
  var userDefinedHomepageIntervalIndex = PreferencesUtils.getOrDefault<int>(
      ServiceConfig.sharedPreferences!,
      PreferencesKeys.homepageOverviewWidgetTimeInterval)!;
  return OverviewTimeInterval.values[userDefinedHomepageIntervalIndex];
}

int getHomepageRecordsMonthStartDay() {
  return PreferencesUtils.getOrDefault<int>(ServiceConfig.sharedPreferences!,
      PreferencesKeys.homepageRecordsMonthStartDay)!;
}

// 'MMMd' provides the localized month name and day (e.g., "Jan 15")
String getShortDateStr(DateTime date) {
  return DateFormat.MMMd().format(date);
}

String getHeaderFromHomepageTimeInterval(HomepageTimeInterval timeInterval) {
  DateTime _now = DateTime.now();
  switch (timeInterval) {
    case HomepageTimeInterval.CurrentMonth:
      return getMonthStr(_now);
    case HomepageTimeInterval.CurrentYear:
      return getYearStr(_now);
    case HomepageTimeInterval.All:
      return "All records".i18n;
    case HomepageTimeInterval.CurrentWeek:
      return getWeekStr(_now);
  }
}

Future<List<DateTime>> getTimeIntervalFromHomepageTimeInterval(
    DatabaseInterface database, HomepageTimeInterval timeInterval,
    {int monthStartDay = 1}) async {
  DateTime now = DateTime.now();

  if (timeInterval == HomepageTimeInterval.All) {
    DateTime? firstRecord = await database.getDateTimeFirstRecord();
    if (firstRecord == null) {
      // Fallback to current month if no records exist
      return calculateInterval(HomepageTimeInterval.CurrentMonth, now,
          monthStartDay: monthStartDay);
    }
    return [firstRecord, now];
  }

  return calculateInterval(timeInterval, now, monthStartDay: monthStartDay);
}

HomepageTimeInterval mapOverviewTimeIntervalToHomepageTimeInterval(
    OverviewTimeInterval overviewTimeInterval) {
  if (overviewTimeInterval == OverviewTimeInterval.FixAllRecords) {
    return HomepageTimeInterval.All;
  }
  if (overviewTimeInterval == OverviewTimeInterval.FixCurrentYear) {
    return HomepageTimeInterval.CurrentYear;
  }
  if (overviewTimeInterval == OverviewTimeInterval.FixCurrentMonth) {
    return HomepageTimeInterval.CurrentMonth;
  }
  return HomepageTimeInterval.CurrentMonth;
}

Future<List<Record?>> getRecordsByHomepageTimeInterval(
    DatabaseInterface database, HomepageTimeInterval timeInterval,
    {int monthStartDay = 1, int? profileId}) async {
  DateTime _now = DateTime.now();
  switch (timeInterval) {
    case HomepageTimeInterval.CurrentMonth:
      var cycle = calculateMonthCycle(DateTime.now(), monthStartDay);
      return await getRecordsByInterval(database, cycle[0], cycle[1],
          profileId: profileId);
    case HomepageTimeInterval.CurrentYear:
      return await getRecordsByYear(database, _now.year, profileId: profileId);
    case HomepageTimeInterval.All:
      return await getAllRecords(database, profileId: profileId);
    case HomepageTimeInterval.CurrentWeek:
      return await getRecordsByInterval(
          database, getStartOfWeek(_now), getEndOfWeek(_now),
          profileId: profileId);
  }
}

/// Maps wallet IDs to their effective currency codes.
/// Wallets without an assigned currency are treated as having the predefined
/// user currency (if any). Returns null for wallets when no currency is set
/// anywhere, which signals callers to omit currency signs.
Map<int, String?> buildWalletCurrencyMap(List<Wallet> wallets) {
  final defaultCurrency = getDefaultCurrency();
  final effectiveDefault =
      (defaultCurrency != null && defaultCurrency.isNotEmpty)
          ? defaultCurrency
          : null;
  return {
    for (final w in wallets)
      if (w.id != null)
        w.id!: (w.currency != null && w.currency!.isNotEmpty)
            ? w.currency
            : effectiveDefault
  };
}

/// Returns a raw per-currency breakdown of record values (unconverted).
/// Key = ISO currency code (empty string for wallets with no currency).
///
/// Values are summed with their signs first, so a refund in an expense
/// category reduces that currency's expense total. When [isAbsValue] is true,
/// the magnitude of each currency's net total is returned; it never takes the
/// absolute value of individual records.
Map<String, double> buildCurrencyBreakdown(
  Iterable<Record?> records,
  Map<int, String?> walletCurrencyMap, {
  bool isAbsValue = false,
}) {
  final breakdown = <String, double>{};
  for (final r in records.where((r) => r != null).cast<Record>()) {
    final walletId = recordCurrencyWalletId(r);
    final currency =
        (walletId != null ? walletCurrencyMap[walletId] : null) ?? '';
    breakdown[currency] = (breakdown[currency] ?? 0.0) + r.value!;
  }
  if (isAbsValue) {
    for (final currency in breakdown.keys.toList()) {
      breakdown[currency] = breakdown[currency]!.abs();
    }
  }
  return breakdown;
}

/// Returns [records] excluding transfers between the user's own wallets:
/// they net to zero and shouldn't count toward a balance total. Transfers
/// shown from a single side (wallet-filtered view) are kept: they move money
/// in or out of the viewed wallet, so they count toward its balance.
List<Record?> balanceRelevantRecords(List<Record?> records) => records
    .where((r) => r != null && (!r.isTransfer || r.isSingleSideTransferView))
    .toList();

/// Wallet that owns [record]'s value. A destination-view transfer copy
/// ([Record.isDestinationTransferView]) carries the received amount in the
/// destination wallet's currency, so it resolves through
/// [Record.transferWalletId] instead of [Record.walletId].
int? recordCurrencyWalletId(Record record) =>
    record.isDestinationTransferView ? record.transferWalletId : record.walletId;

/// Returns true when [record] should be counted in statistics: a non-zero
/// record that is either a normal movement or a transfer seen from one side
/// only. Fully-visible transfers net to zero and stay excluded, and zero-amount
/// records would only create empty rows or skew counts and averages.
bool isCountedInStatistics(Record? record) =>
    record != null &&
    (!record.isTransfer || record.isSingleSideTransferView) &&
    (record.value ?? 0) != 0;

/// True when [record] contributes to the income side of statistics: a normal
/// income record, or a single-side transfer arriving into the viewed wallet.
bool isIncomeRecordForStatistics(Record? record) {
  if (record == null) return false;
  if (record.isTransfer) {
    return record.isSingleSideTransferView && (record.value ?? 0) > 0;
  }
  return record.category?.categoryType == CategoryType.income;
}

/// True when [record] contributes to the expense side of statistics: a normal
/// expense record, or a single-side transfer leaving the viewed wallet.
bool isExpenseRecordForStatistics(Record? record) {
  if (record == null) return false;
  if (record.isTransfer) {
    return record.isSingleSideTransferView && (record.value ?? 0) < 0;
  }
  return record.category?.categoryType == CategoryType.expense;
}

/// Returns true when [records] span more than one currency group,
/// meaning a per-currency breakdown is meaningful.
bool hasMixedCurrencies(
  Iterable<Record?> records,
  Map<int, String?> walletCurrencyMap,
) =>
    buildCurrencyBreakdown(records, walletCurrencyMap).length > 1;

/// Result of a currency-aware records total computation.
class RecordsTotalResult {
  final double total;
  final String? currency; // ISO code, or null if no currency context

  const RecordsTotalResult(this.total, this.currency);
}

/// Computes the total of [records], converting values to the default currency
/// when multiple wallet currencies are involved.
///
/// [walletCurrencyMap]: maps wallet ID → currency ISO code.
/// [isAbsValue]: if true, return the magnitude of the net converted total
/// (`abs(sum(converted signed values))`) rather than the sum of per-record
/// magnitudes. This is what makes refunds net out of expense totals.
RecordsTotalResult computeConvertedTotal(
  Iterable<Record?> records,
  Map<int, String?> walletCurrencyMap, {
  bool isAbsValue = false,
}) {
  double finish(double total) => isAbsValue ? total.abs() : total;
  final nonNull = records.where((r) => r != null).cast<Record>().toList();
  if (nonNull.isEmpty) {
    // Show the zero total in the default currency when one is configured, so a
    // zero amount is formatted like every other amount instead of losing its
    // currency symbol.
    final defaultCurrency = getDefaultCurrency();
    return RecordsTotalResult(
      0.0,
      (defaultCurrency != null && defaultCurrency.isNotEmpty)
          ? defaultCurrency
          : null,
    );
  }

  // Determine unique non-null currencies among the wallets used by these records
  final usedWalletIds =
      nonNull.map(recordCurrencyWalletId).whereType<int>().toSet();
  final uniqueCurrencies = usedWalletIds
      .map((id) => walletCurrencyMap[id])
      .where((c) => c != null && c.isNotEmpty)
      .cast<String>()
      .toSet();

  final defaultCurrency = getDefaultCurrency();

  if (uniqueCurrencies.isEmpty) {
    final total = finish(
        nonNull.fold<double>(0.0, (sum, r) => sum + r.value!));
    // If a default currency is set, treat no-currency records as being in that currency
    final currency = (defaultCurrency != null && defaultCurrency.isNotEmpty)
        ? defaultCurrency
        : null;
    return RecordsTotalResult(total, currency);
  }

  if (uniqueCurrencies.length == 1) {
    final walletCurrency = uniqueCurrencies.first;
    // If a default currency is set and it differs from the wallet currency, convert
    if (defaultCurrency != null && defaultCurrency != walletCurrency) {
      final entries = nonNull.map((r) {
        final walletId = recordCurrencyWalletId(r);
        return _CurrencyAmount(
          walletId != null ? walletCurrencyMap[walletId] : null,
          r.value!,
        );
      });
      final total = finish(_convertAmountsToDefaultCurrency(
          entries, defaultCurrency, getConversionRates()));
      return RecordsTotalResult(total, defaultCurrency);
    }
    final total = finish(
        nonNull.fold<double>(0.0, (sum, r) => sum + r.value!));
    return RecordsTotalResult(total, walletCurrency);
  }

  if (defaultCurrency == null) {
    // Multiple currencies but no default set — return null currency
    final total = finish(
        nonNull.fold<double>(0.0, (sum, r) => sum + r.value!));
    return RecordsTotalResult(total, null);
  }
  final entries = nonNull.map((r) {
    final walletId = recordCurrencyWalletId(r);
    return _CurrencyAmount(
      walletId != null ? walletCurrencyMap[walletId] : null,
      r.value!,
    );
  });
  final total = finish(_convertAmountsToDefaultCurrency(
      entries, defaultCurrency, getConversionRates()));
  return RecordsTotalResult(total, defaultCurrency);
}

/// Computes the total of [records] expressed in [targetCurrency],
/// converting each record's value from its wallet currency as needed.
/// Falls back to raw sum if no conversion rate is available for a record.
///
/// When [isAbsValue] is true, the magnitude of the converted net total is
/// returned, so refunds reduce the total before its sign is dropped.
RecordsTotalResult computeTotalInCurrency(
  Iterable<Record?> records,
  Map<int, String?> walletCurrencyMap,
  String targetCurrency, {
  bool isAbsValue = false,
}) {
  final nonNull = records.where((r) => r != null).cast<Record>().toList();
  if (nonNull.isEmpty) return RecordsTotalResult(0.0, targetCurrency);

  final entries = nonNull.map((r) {
    final walletId = recordCurrencyWalletId(r);
    return _CurrencyAmount(
      walletId != null ? walletCurrencyMap[walletId] : null,
      r.value!,
    );
  });
  var total = _convertAmountsToDefaultCurrency(
      entries, targetCurrency, getConversionRates());
  if (isAbsValue) total = total.abs();
  return RecordsTotalResult(total, targetCurrency);
}

/// Expected sign of statistics for a category type: expenses normally net to a
/// negative cash flow, income to a positive one.
int? expectedSignForCategoryType(CategoryType? type) {
  if (type == null) return null;
  return type == CategoryType.income ? 1 : -1;
}

/// Expected sign of the net for [records], inferred when every categorised
/// record belongs to the same category type. Returns null for mixed or
/// uncategorised records (for example the Balance view).
int? expectedSignForRecords(Iterable<Record?> records) {
  int? expected;
  for (final record in records) {
    final type = record?.category?.categoryType;
    if (type == null) continue;
    final sign = expectedSignForCategoryType(type)!;
    if (expected == null) {
      expected = sign;
    } else if (expected != sign) {
      return null;
    }
  }
  return expected;
}

/// Whether the user enabled opposite-sign amounts (refunds/paybacks).
bool areOppositeSignAmountsEnabled() {
  final prefs = ServiceConfig.sharedPreferences;
  if (prefs == null) return false;
  return PreferencesUtils.getOrDefault<bool>(
          prefs, PreferencesKeys.allowOppositeSignAmounts) ??
      false;
}

/// Whether a non-zero net goes against the expected direction of its section
/// (for example a positive net in an expense category).
bool isNetSignOpposite(double value, int? expectedSign) {
  if (expectedSign == null || value == 0) return false;
  return (value > 0 ? 1 : -1) != expectedSign;
}

/// Formats a statistics net amount.
///
/// Normal nets keep the app convention of showing a positive magnitude (the
/// section/colour gives the direction). When the net sign is opposite to
/// [expectedSign], the sign is kept and a leading '+' is added for positive
/// values, so a net refund cannot be mistaken for a normal expense.
String formatNetAmountForStatistics(
  double value, {
  String? currency,
  int? expectedSign,
}) {
  final hasCurrency = currency != null && currency.isNotEmpty;
  final signedMode = areOppositeSignAmountsEnabled();
  final showSign =
      signedMode ? value != 0 : isNetSignOpposite(value, expectedSign);
  if (!showSign) {
    final magnitude = value.abs();
    return hasCurrency
        ? formatCurrencyAmount(magnitude, currency)
        : getCurrencyValueString(magnitude);
  }
  final formatted = hasCurrency
      ? formatCurrencyAmount(value, currency)
      : getCurrencyValueString(value);
  return value > 0 ? '+$formatted' : formatted;
}

/// Formats [value] with currency symbol, position, and locale-appropriate
/// separators using the customized number format.
///
/// Uses [currencyCode]'s per-currency decimal digits override when
/// configured (see [getCurrencyDecimalDigitsOverride]), otherwise falls back
/// to the global decimal digits setting.
String formatCurrencyAmount(double value, String currencyCode) {
  final decDigits = resolveDecimalDigits(null, currencyCode: currencyCode);
  final numberFormat = _numberFormatForDecimalDigits(decDigits);
  final currencySymbol = getCurrencySymbol(currencyCode);
  // Strip the locale's symbol-placeholder space before adding the symbol.
  final formatted = numberFormat.format(value).trim();
  return insertCurrencySymbol(formatted, currencySymbol);
}

/// Formats [value] in the default currency, or as a plain amount when none is
/// configured.
///
/// The guard around it is written wherever an amount is shown; a missing currency
/// must not drop the amount, and every amount on one screen must come out in the
/// same shape.
String formatDefaultCurrencyAmount(double value) {
  final currency = getDefaultCurrency();
  return currency != null && currency.isNotEmpty
      ? formatCurrencyAmount(value, currency)
      : getCurrencyValueString(value);
}

/// Returns a [NumberFormat] for [decDigits], reusing the cached global format
/// when it already uses that many digits, otherwise reading/populating
/// [ServiceConfig.perCurrencyNumberFormatCache].
NumberFormat _numberFormatForDecimalDigits(int decDigits) {
  if (decDigits == getNumberDecimalDigits()) {
    var numberFormat = ServiceConfig.currencyNumberFormat;
    if (numberFormat == null) {
      setNumberFormatCache();
      numberFormat = ServiceConfig.currencyNumberFormat;
    }
    return numberFormat!;
  }
  return ServiceConfig.perCurrencyNumberFormatCache.putIfAbsent(
    decDigits,
    () => getNumberFormatWithCustomizations(decimalDigits: decDigits),
  );
}

/// Gets the currency symbol for a given currency code.
String getCurrencySymbol(String currencyCode) {
  final currencyInfo = CurrencyInfo.byCode(currencyCode);
  if (currencyInfo != null) return currencyInfo.symbol;

  try {
    return NumberFormat.simpleCurrency(name: currencyCode).currencySymbol;
  } catch (_) {
    return currencyCode;
  }
}

int getCurrencySymbolPosition() {
  return PreferencesUtils.getOrDefault<int>(
    ServiceConfig.sharedPreferences!,
    PreferencesKeys.currencySymbolPosition,
  )!;
}

bool getCurrencySymbolSpacing() {
  return PreferencesUtils.getOrDefault<int>(
        ServiceConfig.sharedPreferences!,
        PreferencesKeys.currencySymbolSpacing,
      ) ==
      0;
}

/// Inserts the currency symbol into a formatted number string.
/// The symbol is placed at the beginning or end based on the user's preference.
/// Adds a space between the symbol and the digits for left/right positions.
/// Respects the [PreferencesKeys.showCurrencySymbol] setting.
String insertCurrencySymbol(String formattedValue, String symbol) {
  if (!getShowCurrencySymbol()) return formattedValue;
  if (symbol.isEmpty || formattedValue.isEmpty) return formattedValue;
  if (formattedValue.startsWith(symbol) || formattedValue.endsWith(symbol)) {
    return formattedValue;
  }

  int position = getCurrencySymbolPosition();
  bool useSpace = getCurrencySymbolSpacing();
  String space = useSpace ? ' ' : '';

  if (position == 1) {
    // Left position: symbol before number
    return '$symbol$space$formattedValue';
  } else if (position == 2) {
    // Right position: symbol after number
    return '$formattedValue$space$symbol';
  }
  // Default: use locale default (symbol at start)
  return '$symbol$space$formattedValue';
}

/// Formats a [RecordsTotalResult] for display, adding the currency symbol if known.
String formatRecordsTotalResult(RecordsTotalResult result) {
  if (result.currency != null && result.currency!.isNotEmpty) {
    return formatCurrencyAmount(result.total, result.currency!);
  }
  return getCurrencyValueString(result.total);
}

/// Returns the display label for [wallet] in a record form field.
/// Shows "Name · ISO" when the wallet has a currency, otherwise just "Name".
/// Falls back to [emptyLabel] when [wallet] is null.
String formatWalletDisplay(Wallet? wallet, {String emptyLabel = ''}) {
  if (wallet == null) return emptyLabel;
  if (wallet.currency != null && wallet.currency!.isNotEmpty) {
    return '${wallet.name} · ${wallet.currency!}';
  }
  return wallet.name;
}

/// Formats a wallet's balance with its currency symbol if set.
String formatWalletBalance(Wallet wallet) {
  final balance = wallet.balance ?? 0.0;
  if (wallet.currency == null || wallet.currency!.isEmpty) {
    return getCurrencyValueString(balance);
  }
  return formatCurrencyAmount(balance, wallet.currency!);
}

/// Splits [amount] (denominated in [currency]) into its original and converted
/// (default currency) display strings so callers can color each part
/// independently with [getAmountColor], matching the sign-based coloring used
/// for non-converted amounts.
///
/// Returns null when [currency] is empty, matches the default currency, or no
/// conversion rate is available — i.e. when the `<original> (<converted>)`
/// display does not apply.
({String original, String converted, double convertedValue})?
    splitAmountConversion(double amount, String currency) {
  if (currency.isEmpty) return null;
  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency == null || currency == defaultCurrency) return null;
  final converted = convertAmount(amount, currency, defaultCurrency);
  if (converted == null) return null;
  return (
    original: formatCurrencyAmount(amount, currency),
    converted: formatCurrencyAmount(converted, defaultCurrency),
    convertedValue: converted,
  );
}

/// Formats an amount with currency-aware display.
///
/// When [currency] differs from the user's default currency,
/// shows: `<original> (<converted>)` — original amount first,
/// converted to default currency in parentheses.
///
/// When [currency] matches the default (or no default is set),
/// shows just the formatted amount with its currency symbol.
String formatAmountWithCurrency(double amount, String currency) {
  if (currency.isEmpty) {
    return getCurrencyValueString(amount);
  }

  final parts = splitAmountConversion(amount, currency);
  if (parts != null) {
    return '${parts.original} (${parts.converted})';
  }

  return formatCurrencyAmount(amount, currency);
}

bool _colorizeEnabled() {
  final prefs = ServiceConfig.sharedPreferences;
  if (prefs == null) return false;
  return PreferencesUtils.getOrDefault<bool>(
      prefs, PreferencesKeys.colorizeAmounts)!;
}

Color _greenShade(Brightness brightness) => brightness == Brightness.dark
    ? Colors.green.shade400
    : Colors.green.shade700;

Color _redShade(Brightness brightness) =>
    brightness == Brightness.dark ? Colors.red.shade400 : Colors.red.shade700;

/// Returns the color used to display [amount], based on its sign: green when
/// positive, red when negative. Zero is neutral (null) - it is neither income
/// nor an expense. Returns null when amount colorization is disabled.
Color? getAmountColor(double amount, Brightness brightness) {
  if (!_colorizeEnabled()) return null;
  if (amount == 0) return null;
  return amount > 0 ? _greenShade(brightness) : _redShade(brightness);
}

/// Returns the color to use for [record]'s amount.
///
/// A transfer between the user's own wallets nets to zero overall, so it's
/// colored neutrally (returns null) when both its wallets - or no wallet
/// filter at all - are currently visible. When exactly one side is visible
/// ([Record.isSingleSideTransferView], set by a wallet-filtered records
/// list), it's colored by sign like a normal record instead: red when
/// leaving the visible wallet, green when arriving into it - [record.value]
/// is already signed for that perspective by the filter that produced it.
/// Non-transfer records are colored by sign; a zero amount is neutral.
Color? getRecordAmountColor(Record record, Brightness brightness) {
  if (record.isTransfer && !record.isSingleSideTransferView) return null;
  return getAmountColor(record.value ?? 0.0, brightness);
}

/// Returns a Widget displaying [amount] in [currency].
///
/// When [currency] differs from the user's default currency and a conversion
/// exists, shows the converted amount (in the default currency) on the first
/// line and the original amount on a second line in a slightly smaller font.
/// The original line is colored by sign via [getAmountColor] (using
/// [brightness]) when colorization is enabled, otherwise grey.
/// Otherwise returns a single-line [Text].
///
/// When [amount] is an absolute (sign-less) value but the color should reflect
/// the sign of the underlying data, pass that signed value as [colorValue]; it
/// is used only for coloring, never for the displayed text.
///
/// Pass [neutralColor] when the caller has already decided the amount should
/// not be colored by sign at all (e.g. a transfer between the user's own
/// wallets, which [mainStyle] already renders neutrally) - otherwise the
/// second line would still color itself by sign independently, producing a
/// red/green secondary amount underneath a neutral primary one.
Widget buildAmountWithCurrencyWidget(
  double amount,
  String currency, {
  TextStyle? mainStyle,
  Brightness? brightness,
  double? colorValue,
  bool neutralColor = false,
}) {
  if (currency.isEmpty) {
    return Text(getCurrencyValueString(amount),
        style: mainStyle, textAlign: TextAlign.right);
  }

  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency != null && currency != defaultCurrency) {
    final converted = convertAmount(amount, currency, defaultCurrency);
    if (converted != null) {
      final originalStr = formatCurrencyAmount(amount, currency);
      final convertedStr = formatCurrencyAmount(converted, defaultCurrency);
      final baseFontSize = mainStyle?.fontSize ?? 14.0;
      final primaryStyle =
          (mainStyle ?? const TextStyle()).copyWith(height: 1.1);
      final secondaryColor = !neutralColor && brightness != null
          ? getAmountColor(colorValue ?? amount, brightness)
          : null;
      final secondaryStyle = primaryStyle.copyWith(
        fontSize: (baseFontSize - 2).clamp(10.0, double.infinity),
        color: secondaryColor ?? Colors.grey,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(convertedStr, style: primaryStyle, textAlign: TextAlign.right),
          Text(originalStr, style: secondaryStyle, textAlign: TextAlign.right),
        ],
      );
    }
  }

  return Text(formatCurrencyAmount(amount, currency),
      style: mainStyle, textAlign: TextAlign.right);
}

/// Displays the actual sent and received amounts of a cross-currency transfer.
/// The visible wallet's side comes first; global conversion rates are not used.
/// Returns null when the record has no complete cross-currency amount pair.
Widget? buildTransferAmountWidget(
  Record record,
  Map<int, String?> walletCurrencies, {
  TextStyle? mainStyle,
}) {
  if (!record.isTransfer) return null;
  final sourceCurrency = walletCurrencies[record.walletId];
  final destinationCurrency = walletCurrencies[record.transferWalletId];
  final sent = record.isDestinationTransferView
      ? record.sourceTransferValue
      : record.value;
  // Legacy transfers without transferValue credit abs(value) to the other
  // wallet; display the same fallback as the wallet balance calculation.
  final received = record.transferValue ?? sent?.abs();
  if (sourceCurrency == null || sourceCurrency.isEmpty ||
      destinationCurrency == null || destinationCurrency.isEmpty ||
      sourceCurrency == destinationCurrency || sent == null || received == null ||
      !sent.isFinite || !received.isFinite) {
    return null;
  }
  final sourceText = formatCurrencyAmount(-sent.abs(), sourceCurrency);
  final destinationText = formatCurrencyAmount(received.abs(), destinationCurrency);
  final primaryStyle = (mainStyle ?? const TextStyle()).copyWith(height: 1.1);
  final secondaryStyle = primaryStyle.copyWith(
    fontSize: ((mainStyle?.fontSize ?? 14) - 2).clamp(10.0, double.infinity),
    color: mainStyle?.color ?? Colors.grey,
  );
  return Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(record.isDestinationTransferView ? destinationText : sourceText,
          style: primaryStyle, textAlign: TextAlign.right),
      Text(record.isDestinationTransferView ? sourceText : destinationText,
          style: secondaryStyle, textAlign: TextAlign.right),
    ],
  );
}

/// Sums [currencyAmountPairs] into a single total expressed in [defaultCurrency],
/// applying stored conversion [rates].
double _convertAmountsToDefaultCurrency(
  Iterable<_CurrencyAmount> currencyAmountPairs,
  String defaultCurrency,
  Map<String, double> rates,
) {
  double total = 0.0;
  for (final pair in currencyAmountPairs) {
    final currency = pair.currency;
    final amount = pair.amount;
    if (currency == null || currency.isEmpty || currency == defaultCurrency) {
      total += amount;
    } else {
      final rate = rates['${currency}_$defaultCurrency'];
      total += rate != null ? amount * rate : amount;
    }
  }
  return total;
}

class _CurrencyAmount {
  final String? currency;
  final double amount;
  const _CurrencyAmount(this.currency, this.amount);
}

/// Returns stored currency conversion rates as a Map<String, double>.
/// Keys are in "FROM_TO" format (e.g. "USD_EUR").
Map<String, double> getConversionRates() {
  final prefs = ServiceConfig.sharedPreferences;
  if (prefs == null) return {};
  final raw = prefs.getString(PreferencesKeys.currencyConversionRates);
  if (raw == null || raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map((k, v) => MapEntry(k, (v as num).toDouble()));
  } catch (_) {
    return {};
  }
}

/// Returns whether the currency symbol should be shown next to amounts.
bool getShowCurrencySymbol() {
  final prefs = ServiceConfig.sharedPreferences;
  if (prefs == null) return false;
  return PreferencesUtils.getOrDefault<bool>(
      prefs, PreferencesKeys.showCurrencySymbol)!;
}

/// Returns the default currency ISO code from preferences, or null if not set.
String? getDefaultCurrency() {
  final prefs = ServiceConfig.sharedPreferences;
  if (prefs == null) return null;
  final val = prefs.getString(PreferencesKeys.defaultCurrency);
  return (val == null || val.isEmpty) ? null : val;
}

/// Converts [amount] from [fromCurrency] to [toCurrency] using stored rates.
/// Returns null if no conversion rate is available.
double? convertAmount(double amount, String fromCurrency, String toCurrency) {
  if (fromCurrency == toCurrency) return amount;
  final rates = getConversionRates();
  // Direct rate: FROM_TO
  final directRate = rates['${fromCurrency}_$toCurrency'];
  if (directRate != null) return amount * directRate;
  // Inverse rate: TO_FROM
  final inverseRate = rates['${toCurrency}_$fromCurrency'];
  if (inverseRate != null && inverseRate != 0) return amount / inverseRate;
  // Via default currency
  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency != null &&
      defaultCurrency != fromCurrency &&
      defaultCurrency != toCurrency) {
    final toDefault = rates['${fromCurrency}_$defaultCurrency'];
    final fromDefault = rates['${toCurrency}_$defaultCurrency'];
    if (toDefault != null && fromDefault != null && fromDefault != 0) {
      return amount * toDefault / fromDefault;
    }
  }
  return null;
}

/// Returns a human-readable rate string like "1 USD = 0.92 EUR".
/// Returns null if no conversion rate is available.
String? getConversionRateString(String fromCurrency, String toCurrency) {
  if (fromCurrency == toCurrency) return null;
  final rates = getConversionRates();
  final directRate = rates['${fromCurrency}_$toCurrency'];
  if (directRate != null)
    return '1 $fromCurrency = ${directRate.toStringAsFixed(4)} $toCurrency';
  final inverseRate = rates['${toCurrency}_$fromCurrency'];
  if (inverseRate != null && inverseRate != 0) {
    return '1 $fromCurrency = ${(1 / inverseRate).toStringAsFixed(4)} $toCurrency';
  }
  final defaultCurrency = getDefaultCurrency();
  if (defaultCurrency != null &&
      defaultCurrency != fromCurrency &&
      defaultCurrency != toCurrency) {
    final toDefault = rates['${fromCurrency}_$defaultCurrency'];
    final fromDefault = rates['${toCurrency}_$defaultCurrency'];
    if (toDefault != null && fromDefault != null && fromDefault != 0) {
      final crossRate = toDefault / fromDefault;
      return '1 $fromCurrency = ${crossRate.toStringAsFixed(4)} $toCurrency';
    }
  }
  return null;
}

/// Computes a display string for the combined balance of [wallets].
/// Returns a plain formatted number when all wallets share no currency.
/// Returns a currency-formatted total when all share one currency.
/// For mixed currencies, converts to the default currency using stored rates.
String computeCombinedBalanceString(List<Wallet> wallets) {
  final result = computeCombinedBalanceResult(wallets);
  if (result.currency == null || result.currency!.isEmpty) {
    return getCurrencyValueString(result.total);
  }
  return formatCurrencyAmount(result.total, result.currency!);
}

/// Computes the combined balance of [wallets] as a [RecordsTotalResult].
/// Returns total in the shared currency when all wallets share one currency.
/// For mixed currencies, converts to the default currency.
RecordsTotalResult computeCombinedBalanceResult(List<Wallet> wallets) {
  if (wallets.isEmpty) return const RecordsTotalResult(0.0, null);

  final uniqueCurrencies = wallets
      .map((w) => w.currency)
      .where((c) => c != null && c.isNotEmpty)
      .toSet()
      .cast<String>();

  final defaultCurrency = getDefaultCurrency();

  if (uniqueCurrencies.isEmpty) {
    final total =
        wallets.fold<double>(0.0, (sum, w) => sum + (w.balance ?? 0.0));
    // If a default currency is set, treat no-currency wallets as being in that currency
    final currency = (defaultCurrency != null && defaultCurrency.isNotEmpty)
        ? defaultCurrency
        : null;
    return RecordsTotalResult(total, currency);
  }

  if (uniqueCurrencies.length == 1) {
    final walletCurrency = uniqueCurrencies.first;
    // If a default currency is set and it differs from the wallet currency, convert
    if (defaultCurrency != null && defaultCurrency != walletCurrency) {
      final entries =
          wallets.map((w) => _CurrencyAmount(w.currency, w.balance ?? 0.0));
      final total = _convertAmountsToDefaultCurrency(
          entries, defaultCurrency, getConversionRates());
      return RecordsTotalResult(total, defaultCurrency);
    }
    final total =
        wallets.fold<double>(0.0, (sum, w) => sum + (w.balance ?? 0.0));
    return RecordsTotalResult(total, walletCurrency);
  }

  if (defaultCurrency == null) {
    // Multiple currencies but no default set — return null currency
    final total =
        wallets.fold<double>(0.0, (sum, w) => sum + (w.balance ?? 0.0));
    return RecordsTotalResult(total, null);
  }
  final entries =
      wallets.map((w) => _CurrencyAmount(w.currency, w.balance ?? 0.0));
  final total = _convertAmountsToDefaultCurrency(
      entries, defaultCurrency, getConversionRates());
  return RecordsTotalResult(total, defaultCurrency);
}
