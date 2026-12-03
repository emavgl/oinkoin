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

/// One line: swatch + "Forecast: 1.850,00 EUR".
///
/// Used for a whole period and for a single selected bar, with the same wording
/// and the same place (right under the big number): both say where that thing is
/// heading, recorded amounts included. The interval around the estimate stays
/// available in the data but is not printed — two numbers in different formats
/// for the same idea was the confusion.
///
/// Deliberately a *secondary* line: the recorded total stays the only big number,
/// and this one is styled like the other small statistics. It answers "where is
/// this heading?" without pretending to be money already spent (Claus Wilke,
/// Fundamentals of Data Visualization, ch. on uncertainty; NN/g on progressive
/// disclosure).
class ForecastLine extends StatelessWidget {
  /// What the thing is heading to: recorded plus the estimate.
  final double projectedTotal;

  final TextStyle? style;
  final bool showSwatch;

  const ForecastLine({
    super.key,
    required this.projectedTotal,
    this.style,
    this.showSwatch = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = getDefaultCurrency();
    final amountText = currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(projectedTotal, currency)
        : getCurrencyValueString(projectedTotal);
    final text = "${'Forecast'.i18n}: $amountText";

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSwatch) ...[
          ForecastSwatch(
            fill: theme.colorScheme.onSurface.withAlpha(28),
            stripe: theme.colorScheme.onSurface.withAlpha(110),
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            text,
            style: (style ?? theme.textTheme.bodySmall)?.copyWith(
                color: theme.textTheme.bodySmall?.color?.withAlpha(179)),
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
