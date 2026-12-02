import 'package:flutter/material.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart' show ForecastResult;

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
