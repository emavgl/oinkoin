import 'package:flutter/material.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:piggybank/statistics/statistics-utils.dart';
import 'package:piggybank/statistics/statistics-calculator.dart';
import 'package:piggybank/statistics/forecast-summary.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastResult;
import '../helpers/records-utility-functions.dart';
import '../helpers/currency_breakdown_sheet.dart';
import 'package:piggybank/i18n.dart';

class OverviewCardAction {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  final String? tooltip;

  OverviewCardAction({
    required this.icon,
    required this.onTap,
    this.color,
    this.tooltip,
  });
}

class OverviewCard extends StatelessWidget {
  final List<Record?> records;
  final AggregationMethod? aggregationMethod;
  final DateTime? from;
  final DateTime? to;
  final List<DateTimeSeriesRecord> aggregatedRecords;
  final double? selectedAmount;
  final DateTime? selectedDate;

  /// The records underlying the current selection (e.g. the pie slice or bar
  /// period). Used to detect the currencies involved so the selected amount is
  /// shown converted to the primary currency (with the original secondary
  /// currency as a second line when the selection is a single non-default
  /// currency). When empty, the selection is derived from [selectedDate].
  final List<Record?> selectedRecords;

  final bool isBalance;
  final List<OverviewCardAction> actions;

  /// Estimate for the period, shown as a secondary line under the recorded
  /// total. Null when there is nothing to estimate or forecasts are disabled.
  final ForecastResult? forecast;

  /// Estimated part of the selected bar, when the bar carries one.
  final double? selectedForecast;
  final Map<int, String?> walletCurrencyMap;
  final RecordsTotalResult _signedResult;
  final int? _expectedSign;

  double get _signedTotal => _signedResult.total;

  bool get _isNetOpposite =>
      !isBalance && isNetSignOpposite(_signedTotal, _expectedSign);

  OverviewCard(this.from, this.to, this.records, this.aggregationMethod,
      {this.selectedAmount,
      this.selectedDate,
      this.selectedRecords = const [],
      this.isBalance = false,
      this.actions = const [],
      this.walletCurrencyMap = const {},
      this.forecast,
      this.selectedForecast})
      : aggregatedRecords = aggregateRecordsByDate(records, aggregationMethod),
        _signedResult = computeConvertedTotal(records, walletCurrencyMap),
        _expectedSign =
            isBalance ? null : expectedSignForRecords(records);

  double get averageValue {
    switch (aggregationMethod) {
      case AggregationMethod.WEEK:
        // For WEEK: show daily average instead of weekly bin average
        return StatisticsCalculator.calculateDailyAverage(records, from, to,
            isBalance: isBalance, walletCurrencyMap: walletCurrencyMap);

      default:
        // DAY, MONTH, and YEAR: keep existing period-based calculation
        return StatisticsCalculator.calculateAverage(
            records, aggregationMethod, from, to,
            isBalance: isBalance, walletCurrencyMap: walletCurrencyMap);
    }
  }

  double get medianValue {
    switch (aggregationMethod) {
      case AggregationMethod.WEEK:
        // For WEEK: show daily median for consistency with daily average
        return StatisticsCalculator.calculateDailyMedian(records, from, to,
            isBalance: isBalance, walletCurrencyMap: walletCurrencyMap);

      default:
        // DAY, MONTH, and YEAR: keep existing period-based calculation
        return StatisticsCalculator.calculateMedian(
            records, aggregationMethod, from, to,
            isBalance: isBalance, walletCurrencyMap: walletCurrencyMap);
    }
  }

  /// Returns the records that belong to the selected bar (filtered by [selectedDate]).
  List<Record?> _getSelectedRecords() {
    if (selectedDate == null) return [];
    return records.where((r) {
      if (r == null) return false;
      final recordDate = truncateDateTime(r.localDateTime, aggregationMethod);
      return recordDate == selectedDate;
    }).toList();
  }

  /// Hue of the forecast swatch, taken from the series' own direction: red for
  /// spending, green for income, and the neutral one for a net balance, which is
  /// a difference and has no single hue.
  ///
  /// Deliberately not from [getAmountColor]: that returns null unless the user
  /// enabled coloured amounts, and the swatch would turn neutral for everyone
  /// else.
  Color? get _swatchTint {
    if (isBalance) return null;
    return (forecast?.sign ?? 1) < 0 ? Colors.redAccent : Colors.green;
  }

  String _formatAmount(double value) {
    final currency = getDefaultCurrency();
    return currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(value, currency)
        : getCurrencyValueString(value);
  }

  /// True when the selection holds no recorded amount, so the projection *is*
  /// the number to show: printing 0 next to an estimate says nothing.
  bool get _selectionIsOnlyAnEstimate =>
      selectedAmount != null &&
      (selectedForecast ?? 0) != 0 &&
      selectedRecords.isEmpty &&
      _getSelectedRecords().isEmpty;

  /// Where the big number is heading: the selected bar's projection when a bar
  /// is selected, the period's otherwise. Null when there is nothing to project.
  double? get _projectionForSelectionOrPeriod {
    if (selectedAmount != null) {
      // A balance estimate is a net and can be negative: only "no estimate" is
      // zero, so the sign must not be used as the test.
      final estimate = selectedForecast;
      if (estimate == null || estimate == 0) return null;
      return selectedAmount! + estimate;
    }
    final whole = forecast;
    if (whole == null || !whole.hasForecast) return null;
    return whole.projectedTotal;
  }

  Widget _buildMainAmountWidget(BuildContext context, {Color? amountColor}) {
    final defaultCurrency = getDefaultCurrency();
    final mainStyle = Theme.of(context).textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.bold,
          color: amountColor ?? Theme.of(context).colorScheme.onSurface,
        );
    final secondaryStyle = TextStyle(
      fontSize:
          ((mainStyle?.fontSize ?? 24.0) * 0.65).clamp(12.0, double.infinity),
      color: Colors.grey,
    );

    String? convertedAmountText;
    String? originalAmountText;
    double? originalAmountValue;

    if (_selectionIsOnlyAnEstimate) {
      final projection = _projectionForSelectionOrPeriod ?? 0;
      // The sign comes from the series, not from the (empty) records: expenses
      // are negative, income positive, and a net balance carries its own.
      // The swatch says "estimate" on its own; the word would leave little room
      // for the number at this size.
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ForecastSwatch.tinted(
            size: 14,
            tint: _swatchTint,
            neutral: Theme.of(context).colorScheme.onSurface,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              _formatAmount(projection),
              style: mainStyle,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }

    if (selectedAmount != null) {
      // Selected bar or pie slice: derive the display from the actual records
      // of the selection so mixed currencies are converted correctly and a
      // single secondary currency is shown alongside the primary one.
      final List<Record?> selectionRecords = selectedRecords.isNotEmpty
          ? selectedRecords
          : (selectedDate != null ? _getSelectedRecords() : const []);
      final breakdown = selectionRecords.isNotEmpty
          ? buildCurrencyBreakdown(selectionRecords, walletCurrencyMap,
              isAbsValue: false)
          : <String, double>{};
      final nonEmpty =
          breakdown.entries.where((e) => e.key.isNotEmpty).toList();

      if (nonEmpty.length == 1 &&
          defaultCurrency != null &&
          defaultCurrency.isNotEmpty &&
          nonEmpty.first.key != defaultCurrency) {
        // Single secondary currency: show the converted (primary) amount on
        // the main line and the original (secondary) amount below it.
        final selOriginalAmount = nonEmpty.first.value;
        final converted =
            convertAmount(selOriginalAmount, nonEmpty.first.key, defaultCurrency);
        if (converted != null) {
          convertedAmountText = formatNetAmountForStatistics(
            converted,
            currency: defaultCurrency,
            expectedSign: _expectedSign,
          );
          originalAmountText = formatNetAmountForStatistics(
            selOriginalAmount,
            currency: nonEmpty.first.key,
            expectedSign: _expectedSign,
          );
          originalAmountValue = selOriginalAmount;
        } else {
          convertedAmountText = formatNetAmountForStatistics(
            selOriginalAmount,
            currency: nonEmpty.first.key,
            expectedSign: _expectedSign,
          );
        }
      } else if (selectionRecords.isNotEmpty) {
        // Multiple currencies (or a single currency matching the default):
        // show just the total expressed in the primary currency.
        final total = computeConvertedTotal(selectionRecords, walletCurrencyMap);
        convertedAmountText = formatNetAmountForStatistics(
          total.total,
          currency: total.currency,
          expectedSign: _expectedSign,
        );
      } else if (_signedResult.currency != null &&
          _signedResult.currency!.isNotEmpty) {
        convertedAmountText = formatNetAmountForStatistics(
          selectedAmount!,
          currency: _signedResult.currency,
          expectedSign: _expectedSign,
        );
      } else {
        convertedAmountText = formatNetAmountForStatistics(
          selectedAmount!,
          expectedSign: _expectedSign,
        );
      }
    } else {
      // Overall total
      final breakdown = buildCurrencyBreakdown(records, walletCurrencyMap,
          isAbsValue: false);
      final nonEmpty =
          breakdown.entries.where((e) => e.key.isNotEmpty).toList();
      if (nonEmpty.length == 1 &&
          defaultCurrency != null &&
          defaultCurrency.isNotEmpty &&
          nonEmpty.first.key != defaultCurrency) {
        convertedAmountText = formatNetAmountForStatistics(
          _signedResult.total,
          currency: defaultCurrency,
          expectedSign: _expectedSign,
        );
        originalAmountText = formatNetAmountForStatistics(
          nonEmpty.first.value,
          currency: nonEmpty.first.key,
          expectedSign: _expectedSign,
        );
        originalAmountValue = nonEmpty.first.value;
      } else {
        convertedAmountText = formatNetAmountForStatistics(
          _signedResult.total,
          currency: _signedResult.currency,
          expectedSign: _expectedSign,
        );
      }
    }

    // The amount may be shown as absolute (expenses/income tabs), so color it
    // by the sign of the underlying data (the signed total) instead: expenses
    // must render red even though the value is displayed without a minus sign.
    final originalColor = originalAmountValue != null
        ? getAmountColor(
            isBalance ? originalAmountValue : _signedTotal,
            Theme.of(context).brightness)
        : null;

    Widget amountWidget;
    if (originalAmountText != null) {
      amountWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(convertedAmountText, style: mainStyle),
          Text(originalAmountText,
              style: originalColor != null
                  ? secondaryStyle.copyWith(color: originalColor)
                  : secondaryStyle),
        ],
      );
    } else {
      amountWidget = Text(convertedAmountText, style: mainStyle);
    }

    if (selectedAmount != null ||
        !hasMixedCurrencies(records, walletCurrencyMap)) return amountWidget;

    return GestureDetector(
      onTap: () => showCurrencyBreakdownSheet(
          context, records, walletCurrencyMap,
          isAbsValue: !isBalance,
          expectedSign: _expectedSign),
      child: amountWidget,
    );
  }

  /// Builds a labeled stat line (e.g. "Average of %s a day") where the amount
  /// is colored by sign via [getAmountColor], matching the coloring of the
  /// main total above it.
  ///
  /// On the expenses/income tabs [value] is an absolute (positive) amount, so
  /// the color is driven by the sign of the underlying data (the signed total)
  /// to keep expenses red and income green.
  Widget _buildStatAmountLine(
      BuildContext context, String labelKey, double value, String? currency) {
    final brightness = Theme.of(context).brightness;
    final baseStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: Theme.of(context)
              .textTheme
              .bodySmall
              ?.color
              ?.withAlpha(179),
        );
    final idx = labelKey.indexOf('%s');
    final prefix = idx >= 0 ? labelKey.substring(0, idx) : labelKey;
    final suffix = idx >= 0 ? labelKey.substring(idx + 2) : '';

    final colorValue = isBalance ? value : _signedTotal;
    final amountColor = getAmountColor(colorValue, brightness);
    final amountStyle =
        amountColor == null ? null : TextStyle(color: amountColor);

    final signedMode = areOppositeSignAmountsEnabled();
    final showSigned = signedMode || _isNetOpposite;
    final displayValue = isBalance
        ? value
        : (showSigned ? (_signedTotal < 0 ? -value : value) : value);
    final amountSpans = <InlineSpan>[];
    if (showSigned) {
      final original = formatNetAmountForStatistics(
        displayValue,
        currency: currency,
        expectedSign: _expectedSign,
      );
      amountSpans.add(TextSpan(text: original, style: amountStyle));
      final defaultCurrency = getDefaultCurrency();
      if (currency != null &&
          currency.isNotEmpty &&
          defaultCurrency != null &&
          defaultCurrency != currency) {
        final converted = convertAmount(displayValue, currency, defaultCurrency);
        if (converted != null) {
          amountSpans.add(TextSpan(
            text: ' (${formatNetAmountForStatistics(
              converted,
              currency: defaultCurrency,
              expectedSign: _expectedSign,
            )})',
            style: amountStyle,
          ));
        }
      }
    } else {
      final parts = currency != null && currency.isNotEmpty
          ? splitAmountConversion(value, currency)
          : null;
      if (parts != null) {
        amountSpans.add(TextSpan(text: parts.original, style: amountStyle));
        amountSpans.add(
            TextSpan(text: ' (${parts.converted})', style: amountStyle));
      } else {
        amountSpans.add(TextSpan(
          text: currency != null && currency.isNotEmpty
              ? formatCurrencyAmount(value, currency)
              : getCurrencyValueString(value),
          style: amountStyle,
        ));
      }
    }

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [TextSpan(text: prefix), ...amountSpans, TextSpan(text: suffix)],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // An empty record list is not enough to hide the card: a bar that is only an
    // estimate has no records at all, and it is exactly the bar whose projection
    // the reader just asked for.
    final hasRecords = records.isNotEmpty;
    final hasSelectionOrProjection =
        selectedAmount != null || forecast != null || selectedRecords.isNotEmpty;
    if (!hasRecords && !hasSelectionOrProjection) return SizedBox.shrink();

    // Cache computed values — getters iterate over all records each call
    final average = averageValue;
    final median = medianValue;

    final breakdown = buildCurrencyBreakdown(records, walletCurrencyMap,
        isAbsValue: !isBalance);
    final nonEmptyCurrencies =
        breakdown.entries.where((e) => e.key.isNotEmpty).toList();
    final originalCurrency =
        nonEmptyCurrencies.length == 1 ? nonEmptyCurrencies.first.key : null;

    String averageLabelKey;
    String medianLabelKey;
    switch (aggregationMethod) {
      // WEEK intentionally uses daily labels for intuitive comparison
      case AggregationMethod.WEEK:
      case AggregationMethod.DAY:
        averageLabelKey = "Average of %s a day".i18n;
        medianLabelKey = "Median of %s a day".i18n;
        break;
      case AggregationMethod.MONTH:
        averageLabelKey = "Average of %s a month".i18n;
        medianLabelKey = "Median of %s a month".i18n;
        break;
      case AggregationMethod.YEAR:
        averageLabelKey = "Average of %s a year".i18n;
        medianLabelKey = "Median of %s a year".i18n;
        break;
      default:
        averageLabelKey = "Average of %s".i18n;
        medianLabelKey = "Median of %s".i18n;
    }

    final brightness = Theme.of(context).brightness;
    final amountColor = getAmountColor(_signedTotal, brightness);
    final color =
        amountColor ?? (_signedTotal >= 0 ? Colors.green : Colors.redAccent);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16.0, horizontal: 24.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildMainAmountWidget(context, amountColor: amountColor),
                // Where the big number is heading, before the period's own
                // statistics: the same line and the same place whether a bar is
                // selected or not, describing respectively that bar and the
                // whole period.
                if (_projectionForSelectionOrPeriod != null &&
                    !_selectionIsOnlyAnEstimate) ...[
                  const SizedBox(height: 2),
                  Padding(
                    padding: const EdgeInsets.only(left: 1),
                    child: ForecastLine(
                      projectedTotal: _projectionForSelectionOrPeriod!,
                      tint: _swatchTint,
                    ),
                  ),
                ],
                // The period's own statistics only mean something when there
                // are records; for a projected bar they would read "0 a day".
                if (hasRecords) ...[
                  const SizedBox(height: 2),
                  _buildStatAmountLine(
                      context, averageLabelKey, average, originalCurrency),
                  const SizedBox(height: 2),
                  _buildStatAmountLine(
                      context, medianLabelKey, median, originalCurrency),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          if (actions.isNotEmpty)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Tooltip(
                    message: actions[i].tooltip ?? '',
                    child: InkWell(
                      onTap: actions[i].onTap,
                      borderRadius: BorderRadius.circular(30),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: (actions[i].color ?? color).withAlpha(26),
                          shape: BoxShape.circle,
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          transitionBuilder:
                              (Widget child, Animation<double> animation) {
                            return ScaleTransition(
                                scale: animation, child: child);
                          },
                          child: Icon(
                            actions[i].icon,
                            key: ValueKey<int>(i),
                            color: actions[i].color ?? color,
                            size: 36,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}
