import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/statistics/forecast-hatch.dart';
import 'package:piggybank/statistics/forecast-summary.dart';

import '../i18n.dart';

/// "Forecast: 1.160 EUR" for a budget, in the same words and with the same
/// swatch as the statistics charts, so an estimate reads the same everywhere.
///
/// Red when the cycle is heading past the target: the colour is the warning, and
/// it costs no new string in twenty-five locales.
class BudgetForecastLine extends StatelessWidget {
  final BudgetProjection projection;

  /// The budget's own colour: red for spending, green for savings.
  final Color tint;

  final TextStyle? style;

  const BudgetForecastLine({
    super.key,
    required this.projection,
    required this.tint,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final currency = getDefaultCurrency();
    final amount = currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(projection.projected, currency)
        : getCurrencyValueString(projection.projected);
    final over = projection.willExceedTarget;
    final amountColor =
        over ? theme.colorScheme.error : theme.colorScheme.onSurface;
    final baseStyle = style ?? theme.textTheme.bodySmall;

    final swatchColor = over ? theme.colorScheme.error : tint;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ForecastSwatch.tinted(tint: swatchColor, neutral: swatchColor),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            "${'Forecast'.i18n}: $amount",
            style: baseStyle?.copyWith(
              color: amountColor.withAlpha(over ? 255 : 179),
                  fontWeight: over ? FontWeight.w600 : null,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// The budget's progress bar, with the estimate drawn as a hatched extension.
///
/// Solid up to what has been recorded, striped from there to where the cycle is
/// heading, and red past the target. The stripes are the same ones the charts
/// use, so "estimated" means one thing in the whole app.
class BudgetProgressBar extends StatelessWidget {
  final BudgetProjection projection;
  final Color color;

  const BudgetProgressBar({
    super.key,
    required this.projection,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    // The painter has no child, so it needs an explicit width: inside a column
    // that starts its children at the left it would otherwise be laid out with
    // loose constraints and collapse to zero.
    return SizedBox(
      height: 9,
      width: double.infinity,
      child: CustomPaint(
        painter: _BudgetBarPainter(
          spentShare: projection.spentShare,
          projectedShare: projection.projectedShare,
          color: color,
          overColor: Theme.of(context).colorScheme.error,
          trackColor: Theme.of(context).colorScheme.onSurface.withAlpha(28),
        ),
      ),
    );
  }
}

class _BudgetBarPainter extends CustomPainter {
  final double spentShare;
  final double projectedShare;
  final Color color;
  final Color overColor;
  final Color trackColor;

  const _BudgetBarPainter({
    required this.spentShare,
    required this.projectedShare,
    required this.color,
    required this.overColor,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final track = RRect.fromRectAndRadius(
        Offset.zero & size, Radius.circular(size.height / 2));
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(Offset.zero & size, Paint()..color = trackColor);

    final spentWidth = size.width * spentShare;
    final projectedWidth = size.width * projectedShare;

    canvas.drawRect(
      Rect.fromLTWH(0, 0, math.min(spentWidth, size.width), size.height),
      Paint()..color = color,
    );

    if (projectedWidth > spentWidth) {
      final bounds = math.Rectangle<int>(
        spentWidth.round(),
        0,
        (projectedWidth - spentWidth).round(),
        size.height.round(),
      );
      canvas.drawRect(
        Rect.fromLTWH(bounds.left.toDouble(), 0, bounds.width.toDouble(), size.height),
        Paint()..color = (projectedShare >= 1 ? overColor : color).withAlpha(60),
      );
      final stripe = Paint()
        ..color = (projectedShare >= 1 ? overColor : color).withAlpha(190)
        ..strokeWidth = 1;
      for (final segment in forecastHatchSegments(bounds, 5)) {
        canvas.drawLine(
          Offset(segment.$1.x.toDouble(), segment.$1.y.toDouble()),
          Offset(segment.$2.x.toDouble(), segment.$2.y.toDouble()),
          stripe,
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_BudgetBarPainter old) =>
      old.spentShare != spentShare ||
      old.projectedShare != projectedShare ||
      old.color != color ||
      old.overColor != overColor ||
      old.trackColor != trackColor;
}
