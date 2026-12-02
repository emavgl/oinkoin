import 'package:flutter/material.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/components/category_icon_circle.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';
import 'package:piggybank/statistics/category-tag-records-page.dart';
import 'package:piggybank/statistics/category-tag-balance-page.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';

/// Base widget for summary rows displaying aggregated data.
///
/// Provides common layout with label, amount, percentage, and progress bar.
/// Subclasses must implement [buildLeading] and [onTap].
abstract class SummaryRow extends StatelessWidget {
  final String label;
  final double value;
  final double maxSum;
  final double totalSum;
  final List<Record?> records;
  final DateTime? from;
  final DateTime? to;
  final DateTime? selectedDate;
  final AggregationMethod? aggregationMethod;
  final bool showPercentage;
  final bool showProgressBar;
  final String? currency;

  /// Rebuilds [records] from their original source. When set, the drill-down
  /// pages opened from this row can refresh after an edit/delete.
  final RecordsLoader? recordsLoader;

  final double originalValue;
  final String? originalCurrency;

  /// Signed (non-absolute) values used to color the amounts by sign.
  ///
  /// [value]/[originalValue] may be absolute magnitudes for display; when the
  /// totals carry their sign already (e.g. category sums) these stay null and
  /// the signed values fall back to [value]/[originalValue].
  final double? signedValue;
  final double? signedOriginalValue;

  const SummaryRow({
    Key? key,
    required this.label,
    required this.value,
    required this.maxSum,
    required this.totalSum,
    required this.records,
    this.from,
    this.to,
    this.selectedDate,
    this.aggregationMethod,
    this.showPercentage = true,
    this.showProgressBar = true,
    this.currency,
    this.recordsLoader,
    this.originalValue = 0.0,
    this.originalCurrency,
    this.signedValue,
    this.signedOriginalValue,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final percentage = (100 * value.abs()) / totalSum;
    final percentageBar = value.abs() / maxSum;
    final percentageStr = percentage.toStringAsFixed(2);
    final biggerFont = const TextStyle(fontSize: 16.0);
    final secondaryFont = const TextStyle(fontSize: 14.0, color: Colors.grey);

    final bool hasCurrencyConversion = currency != null &&
        currency!.isNotEmpty &&
        originalCurrency != null &&
        originalCurrency!.isNotEmpty &&
        originalCurrency != currency;

    Widget amountWidget;
    if (hasCurrencyConversion) {
      final originalStr =
          formatCurrencyAmount(originalValue.abs(), originalCurrency!);
      final convertedStr = formatCurrencyAmount(value.abs(), currency!);
      final primaryText =
          showPercentage ? '$convertedStr ($percentageStr%)' : convertedStr;
      final primaryColor = getAmountColor(
          signedValue ?? value, Theme.of(context).brightness);
      final secondaryColor = getAmountColor(
          signedOriginalValue ?? originalValue, Theme.of(context).brightness);
      amountWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(primaryText,
              style: primaryColor != null
                  ? biggerFont.copyWith(color: primaryColor)
                  : biggerFont,
              textAlign: TextAlign.right),
          Text(originalStr,
              style: secondaryColor != null
                  ? secondaryFont.copyWith(color: secondaryColor)
                  : secondaryFont,
              textAlign: TextAlign.right),
        ],
      );
    } else {
      String valueStr;
      if (currency != null && currency!.isNotEmpty) {
        valueStr = formatCurrencyAmount(value.abs(), currency!);
      } else {
        valueStr = getCurrencyValueString(value.abs());
      }
      // Colorize by sign (red for expenses, green for income) using the real
      // signed value, matching the rest of the colorized amounts in the app.
      final amountColor = getAmountColor(
          signedValue ?? value, Theme.of(context).brightness);
      amountWidget = Text(
        showPercentage ? '$valueStr ($percentageStr%)' : valueStr,
        style: amountColor != null
            ? biggerFont.copyWith(color: amountColor)
            : biggerFont,
      );
    }

    final List<Widget> columnChildren = [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              style: biggerFont,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            margin: EdgeInsets.only(left: 5),
            child: amountWidget,
          ),
        ],
      ),
    ];

    if (showProgressBar) {
      columnChildren.add(
        Container(
          padding: EdgeInsets.fromLTRB(0, 8, 0, 0),
          child: SizedBox(
            height: 2,
            child: LinearProgressIndicator(
              value: percentageBar,
              backgroundColor: Colors.transparent,
            ),
          ),
        ),
      );
    }

    return ListTile(
      onTap: () => onTap(context),
      contentPadding: EdgeInsets.symmetric(horizontal: 16.0),
      horizontalTitleGap: 16.0,
      minLeadingWidth: 40.0,
      title: Column(
        children: columnChildren,
      ),
      leading: buildLeading(context),
    );
  }

  /// Builds the leading widget (icon). Must be implemented by subclasses.
  Widget buildLeading(BuildContext context);

  /// Builds a loader for the drill-down records matching [matches], keeping
  /// the same date range as this row. Returns null when the parent did not
  /// provide a source loader.
  RecordsLoader? detailRecordsLoader(bool Function(Record) matches) {
    final loader = recordsLoader;
    if (loader == null) return null;
    return () async {
      final fresh = await loader();
      DateTime? detailFrom = from;
      DateTime? detailTo = to;
      if (selectedDate != null) {
        detailFrom = selectedDate;
        detailTo = getEndOfInterval(selectedDate!, aggregationMethod);
      }
      return fresh.where((record) {
        if (record == null || !matches(record)) return false;
        final recordDate = record.dateTime;
        if (detailFrom != null && recordDate.isBefore(detailFrom)) {
          return false;
        }
        if (detailTo != null && recordDate.isAfter(detailTo)) return false;
        return true;
      }).toList();
    };
  }

  /// Called when the row is tapped. Must be implemented by subclasses.
  void onTap(BuildContext context);
}

/// Widget that displays a row for a single category in the summary list.
class CategorySummaryRow extends SummaryRow {
  final Category category;

  CategorySummaryRow({
    Key? key,
    required this.category,
    required double value,
    required double maxSum,
    required double totalSum,
    required List<Record?> records,
    DateTime? from,
    DateTime? to,
    DateTime? selectedDate,
    AggregationMethod? aggregationMethod,
    String? currency,
    RecordsLoader? recordsLoader,
    double originalValue = 0.0,
    String? originalCurrency,
  }) : super(
          key: key,
          label: category.name!,
          value: value,
          maxSum: maxSum,
          totalSum: totalSum,
          records: records,
          recordsLoader: recordsLoader,
          from: from,
          to: to,
          selectedDate: selectedDate,
          aggregationMethod: aggregationMethod,
          currency: currency,
          originalValue: originalValue,
          originalCurrency: originalCurrency,
        );

  @override
  Widget buildLeading(BuildContext context) {
    return CategoryIconCircle(
      iconEmoji: category.iconEmoji,
      iconDataFromDefaultIconSet: category.icon,
      backgroundColor: category.color,
      overlayIcon: category.isArchived ? Icons.archive : null,
    );
  }

  @override
  void onTap(BuildContext context) {
    final categoryRecords = records
        .where((element) => element?.category?.name == category.name)
        .toList();

    DateTime? detailFrom = from;
    DateTime? detailTo = to;
    List<Record?> detailRecords = categoryRecords;
    DateTime? detailSelectedDate = selectedDate;

    if (selectedDate != null) {
      detailFrom = selectedDate;
      detailTo = getEndOfInterval(selectedDate!, aggregationMethod);

      // Include all category records within the date range, not just the single selected date
      // Use inclusive range check: not before start AND not after end
      detailRecords = categoryRecords.where((r) {
        final recordDate = r!.dateTime;
        return !recordDate.isBefore(detailFrom!) &&
            !recordDate.isAfter(detailTo!);
      }).toList();

      detailSelectedDate = null;
    }
    String intervalTitle = getDateRangeStr(detailFrom!, detailTo!);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => CategoryTagRecordsPage(
          title: "$intervalTitle: ${category.name}",
          records: detailRecords,
          recordsLoader: detailRecordsLoader(
              (record) => record.category?.name == category.name),
          from: detailFrom,
          to: detailTo,
          aggregationMethod: aggregationMethod,
          category: category,
          headerColor: category.color,
          selectedDate: detailSelectedDate,
        ),
      ),
    );
  }
}

/// Widget that displays a row for a single tag in the summary list.
class TagSummaryRow extends SummaryRow {
  final bool isBalance;

  TagSummaryRow({
    Key? key,
    required String tag,
    required double value,
    required double maxSum,
    required double totalSum,
    required List<Record?> records,
    DateTime? from,
    DateTime? to,
    DateTime? selectedDate,
    AggregationMethod? aggregationMethod,
    this.isBalance = false,
    String? currency,
    RecordsLoader? recordsLoader,
    double originalValue = 0.0,
    String? originalCurrency,
    double? signedValue,
    double? signedOriginalValue,
  }) : super(
          key: key,
          label: tag,
          value: value,
          maxSum: maxSum,
          totalSum: totalSum,
          records: records,
          recordsLoader: recordsLoader,
          from: from,
          to: to,
          selectedDate: selectedDate,
          aggregationMethod: aggregationMethod,
          currency: currency,
          originalValue: originalValue,
          originalCurrency: originalCurrency,
          signedValue: signedValue,
          signedOriginalValue: signedOriginalValue,
        );

  @override
  Widget buildLeading(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.blue.shade100,
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.label, color: Colors.blue, size: 20),
    );
  }

  @override
  void onTap(BuildContext context) {
    final tagRecords = records
        .where((element) => element?.tags.contains(label) ?? false)
        .toList();

    DateTime? detailFrom = from;
    DateTime? detailTo = to;
    List<Record?> detailRecords = tagRecords;
    DateTime? detailSelectedDate = selectedDate;

    if (selectedDate != null) {
      detailFrom = selectedDate;
      detailTo = getEndOfInterval(selectedDate!, aggregationMethod);
      detailRecords = tagRecords.where((r) {
        final recordDate = r!.dateTime;
        return !recordDate.isBefore(detailFrom!) &&
            !recordDate.isAfter(detailTo!);
      }).toList();
      detailSelectedDate = null;
    }
    String intervalTitle = getDateRangeStr(detailFrom!, detailTo!);

    if (isBalance) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CategoryTagBalancePage(
            title: "$intervalTitle: #$label",
            records: detailRecords,
            recordsLoader: detailRecordsLoader(
                (record) => record.tags.contains(label)),
            from: detailFrom!,
            to: detailTo!,
            aggregationMethod: aggregationMethod,
            selectedDate: detailSelectedDate,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CategoryTagRecordsPage(
            title: "$intervalTitle: #$label",
            records: detailRecords,
            recordsLoader: detailRecordsLoader(
                (record) => record.tags.contains(label)),
            from: detailFrom,
            to: detailTo,
            aggregationMethod: aggregationMethod,
            headerColor: Colors.blue,
            selectedDate: detailSelectedDate,
          ),
        ),
      );
    }
  }
}

/// Widget that displays a row for viewing all records in the selection.
/// Shows as a special row with yellow star icon, used when a date interval is selected.
class ViewAllSummaryRow extends SummaryRow {
  final VoidCallback onTapCallback;

  ViewAllSummaryRow({
    required String label,
    required double totalAmount,
    required this.onTapCallback,
    List<Record?> records = const [],
    String? currency,
    double originalValue = 0.0,
    String? originalCurrency,
  }) : super(
          label: label,
          value: totalAmount,
          maxSum: totalAmount,
          totalSum: totalAmount,
          records: records,
          showPercentage: false,
          showProgressBar: false,
          currency: currency,
          originalValue: originalValue,
          originalCurrency: originalCurrency,
        );

  @override
  Widget buildLeading(BuildContext context) {
    return CategoryIconCircle(
      iconEmoji: null,
      iconDataFromDefaultIconSet: Icons.align_horizontal_left,
      backgroundColor: Colors.yellow.shade700,
    );
  }

  @override
  void onTap(BuildContext context) => onTapCallback();
}

/// Widget that displays a row for a single wallet in the summary list.
class WalletSummaryRow extends SummaryRow {
  final Wallet wallet;
  final bool isBalance;

  WalletSummaryRow({
    Key? key,
    required this.wallet,
    required double value,
    required double maxSum,
    required double totalSum,
    required List<Record?> records,
    DateTime? from,
    DateTime? to,
    DateTime? selectedDate,
    AggregationMethod? aggregationMethod,
    this.isBalance = false,
    String? currency,
    RecordsLoader? recordsLoader,
    double originalValue = 0.0,
    String? originalCurrency,
    double? signedValue,
    double? signedOriginalValue,
  }) : super(
          key: key,
          label: wallet.name,
          value: value,
          maxSum: maxSum,
          totalSum: totalSum,
          records: records,
          recordsLoader: recordsLoader,
          from: from,
          to: to,
          selectedDate: selectedDate,
          aggregationMethod: aggregationMethod,
          currency: currency,
          originalValue: originalValue,
          originalCurrency: originalCurrency,
          signedValue: signedValue,
          signedOriginalValue: signedOriginalValue,
        );

  @override
  Widget buildLeading(BuildContext context) {
    return CategoryIconCircle(
      iconEmoji: wallet.iconEmoji,
      iconDataFromDefaultIconSet: wallet.icon,
      backgroundColor: wallet.color,
    );
  }

  @override
  void onTap(BuildContext context) {
    final walletRecords = records
        .where((element) =>
            element != null && recordCurrencyWalletId(element) == wallet.id)
        .toList();

    DateTime? detailFrom = from;
    DateTime? detailTo = to;
    List<Record?> detailRecords = walletRecords;
    DateTime? detailSelectedDate = selectedDate;

    if (selectedDate != null) {
      detailFrom = selectedDate;
      detailTo = getEndOfInterval(selectedDate!, aggregationMethod);
      detailRecords = walletRecords.where((r) {
        final recordDate = r!.dateTime;
        return !recordDate.isBefore(detailFrom!) &&
            !recordDate.isAfter(detailTo!);
      }).toList();
      detailSelectedDate = null;
    }
    String intervalTitle = getDateRangeStr(detailFrom!, detailTo!);

    if (isBalance) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CategoryTagBalancePage(
            title: "$intervalTitle: ${wallet.name}",
            records: detailRecords,
            recordsLoader: detailRecordsLoader(
                (record) => recordCurrencyWalletId(record) == wallet.id),
            from: detailFrom!,
            to: detailTo!,
            aggregationMethod: aggregationMethod,
            selectedDate: detailSelectedDate,
            walletName: wallet.name,
          ),
        ),
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CategoryTagRecordsPage(
            title: "$intervalTitle: ${wallet.name}",
            records: detailRecords,
            recordsLoader: detailRecordsLoader(
                (record) => recordCurrencyWalletId(record) == wallet.id),
            from: detailFrom,
            to: detailTo,
            aggregationMethod: aggregationMethod,
            headerColor: wallet.color,
            selectedDate: detailSelectedDate,
            walletName: wallet.name,
          ),
        ),
      );
    }
  }
}
