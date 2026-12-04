import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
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

/// The budget's progress bar, with the estimate as a dashed marker.
///
/// Solid up to what has been recorded, and a dashed line where the cycle is
/// heading. A dashed area was the first version, but stripes stoped the bar from
/// reading as "spent": the fill means what has happened, the marker means what
/// will. Past the target the marker sits at the end in the error colour and the
/// runway is tinted, so overspending is visible as well as written.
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

    final over = projectedShare >= 1;

    // A projection past the target fills the runway to the end and then cannot
    // be drawn any further: the marker stops at the edge, red, and the coloured
    // "Forecast" line underneath carries the amount of the overshoot.
    if (over && spentWidth < size.width) {
      canvas.drawRect(
        Rect.fromLTWH(spentWidth, 0, size.width - spentWidth, size.height),
        Paint()..color = overColor.withAlpha(70),
      );
    }

    // The marker: a dashed vertical line where the cycle is heading.
    final markerColor = over ? overColor : color;
    final markerX = projectedWidth.clamp(0.0, size.width);
    // Flat caps: rounded ones grow the dash by half the stroke at each end and
    // close the gaps, which turns a dashed marker into a solid bar.
    final dash = Paint()
      ..color = markerColor
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.butt;
    for (var y = 1.0; y < size.height; y += 6) {
      canvas.drawLine(
        Offset(markerX, y),
        Offset(markerX, math.min(y + 3, size.height)),
        dash,
      );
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
