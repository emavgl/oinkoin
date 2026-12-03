import 'package:flutter/material.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'dart:math' as math;

import 'package:piggybank/statistics/forecasting/forecasting.dart'
    show ForecastBin, ForecastResult;

import '../i18n.dart';

/// Small swatch that marks estimated values.
///
/// Same shape and colour as the hatched segment of the chart, so the number in
/// the overview card and the stripes in the chart read as the same thing.
class ForecastSwatch extends StatelessWidget {
  final double size;
  final Color fill;
  final Color stripe;

  const ForecastSwatch({
    super.key,
    this.size = 11,
    required this.fill,
    required this.stripe,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _SwatchPainter(fill: fill, stripe: stripe),
      ),
    );
  }
}

class _SwatchPainter extends CustomPainter {
  final Color fill;
  final Color stripe;

  const _SwatchPainter({required this.fill, required this.stripe});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.width * 0.22);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()..color = fill,
    );
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, radius));
    final paint = Paint()
      ..color = stripe
      ..strokeWidth = 1;
    // 45 degree stripes, same direction as the chart.
    for (var offset = -size.height; offset < size.width; offset += 4) {
      canvas.drawLine(
        Offset(offset, size.height),
        Offset(offset + size.height, 0),
        paint,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SwatchPainter oldDelegate) =>
      oldDelegate.fill != fill || oldDelegate.stripe != stripe;
}

/// One line: swatch + "Forecast: 1.850,00 EUR (1.600,00 - 2.100,00)".
///
/// Deliberately a *secondary* line: the recorded total stays the only big
/// number, and this one is styled like the other small statistics. It answers
/// "where is this period heading?" without pretending to be money already
/// spent (Claus Wilke, Fundamentals of Data Visualization, ch. on uncertainty;
/// NN/g on progressive disclosure).
class ForecastSummaryLine extends StatelessWidget {
  final ForecastResult forecast;
  final TextStyle? style;
  final bool showSwatch;

  const ForecastSummaryLine({
    super.key,
    required this.forecast,
    this.style,
    this.showSwatch = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = getDefaultCurrency();

    String fmt(double value) => currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(value, currency)
        : getCurrencyValueString(value);

    final text = "${'Forecast'.i18n}: ${fmt(forecast.projectedTotal)} "
        "(${fmt(forecast.projectedTotalLow)} - "
        "${fmt(forecast.projectedTotalHigh)})";

    final baseStyle = style ?? theme.textTheme.bodySmall;
    final color = theme.textTheme.bodySmall?.color?.withAlpha(179);

    final swatch = ForecastSwatch(
      fill: theme.colorScheme.onSurface.withAlpha(28),
      stripe: theme.colorScheme.onSurface.withAlpha(110),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSwatch) ...[
          swatch,
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            text,
            style: baseStyle?.copyWith(color: color),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// One line for a *single selected bin*: swatch + "Forecast: 1.087,00 EUR".
///
/// Used when the user taps a bar: the big number stays what was recorded, and
/// this line says how much of what the bar shows is an estimate. Without it the
/// card reads 0 EUR for a bar that visibly reaches 1.300 EUR.
class ForecastBinLine extends StatelessWidget {
  /// Estimate for the days of the bin that have not happened yet.
  final double estimate;

  /// Recorded amount plus [estimate]: what the bin is heading to.
  final double projectedTotal;

  final TextStyle? style;

  const ForecastBinLine({
    super.key,
    required this.estimate,
    required this.projectedTotal,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = getDefaultCurrency();
    String fmt(double value) => currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(value, currency)
        : getCurrencyValueString(value);
    // Both halves, because one alone is misleading: the estimate covers only the
    // days that have not happened, while the bin already holds recorded money.
    final text = "${'Forecast'.i18n}: ${fmt(estimate)}"
        " · ${'Total'.i18n}: ${fmt(projectedTotal)}";

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ForecastSwatch(
          fill: theme.colorScheme.onSurface.withAlpha(28),
          stripe: theme.colorScheme.onSurface.withAlpha(110),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: (style ?? theme.textTheme.bodySmall)
                ?.copyWith(color: theme.textTheme.bodySmall?.color?.withAlpha(179)),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Combines the expense and income forecasts into a projected **net balance**,
/// per bin.
///
/// The interval of a difference is not the difference of the intervals: the low
/// bound pairs the income low with the expense high, and vice versa. That keeps
/// the range honest when the two are uncertain in opposite directions.
ForecastResult netForecast(ForecastResult expenses, ForecastResult income) {
  final count = math.min(expenses.bins.length, income.bins.length);
  final bins = <ForecastBin>[];

  for (var i = 0; i < count; i++) {
    final expense = expenses.bins[i];
    final earning = income.bins[i];

    var low = earning.low - expense.high;
    var high = earning.high - expense.low;
    if (low > high) {
      final swap = low;
      low = high;
      high = swap;
    }

    bins.add(ForecastBin(
      start: earning.start,
      endExclusive: earning.endExclusive,
      observedUntilExclusive: earning.observedUntilExclusive,
      observed: earning.observed - expense.observed,
      forecast: earning.forecast - expense.forecast,
      low: low,
      high: high,
      knownForecast: earning.knownForecast - expense.knownForecast,
      variableForecast: earning.variableForecast - expense.variableForecast,
      days: earning.days,
      daysObserved: earning.daysObserved,
      isFuture: earning.isFuture,
      isPartial: earning.isPartial,
    ));
  }

  return ForecastResult(
    granularity: income.granularity,
    bins: bins,
    sign: 1,
    method: income.hasForecast ? income.method : expenses.method,
  );
}
