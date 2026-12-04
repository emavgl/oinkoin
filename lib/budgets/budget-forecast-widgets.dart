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
      height: _BudgetBarPainter.height,
      width: double.infinity,
      child: CustomPaint(
        painter: _BudgetBarPainter(
          spent: projection.spent,
          projected: projection.projected,
          target: projection.target,
          color: color,
          overColor: Theme.of(context).colorScheme.error,
          trackColor: Theme.of(context).colorScheme.onSurface.withAlpha(28),
          budgetColor: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Three things on one line: what has been spent (the fill), where the budget is
/// (a solid tick) and where the cycle is heading (a dashed marker).
///
/// The scale runs to whichever of the three is largest, so nothing is drawn
/// outside the bar. Scaling to the target alone pushed the marker onto the last
/// pixel when the projection overshot it, where the rounded clip cut it in half
/// and it disappeared.
class _BudgetBarPainter extends CustomPainter {
  static const double height = 16;
  static const double _trackHeight = 9;
  static const double _trackTop = (height - _trackHeight) / 2;
  static const double _strokeWidth = 2.5;

  final double spent;
  final double projected;
  final double target;
  final Color color;
  final Color overColor;
  final Color trackColor;
  final Color budgetColor;

  const _BudgetBarPainter({
    required this.spent,
    required this.projected,
    required this.target,
    required this.color,
    required this.overColor,
    required this.trackColor,
    required this.budgetColor,
  });

  /// Where a value sits along the bar, kept a stroke away from both ends so a
  /// marker at the extreme is still drawn whole.
  double _x(double value, double domain, double width) {
    final share = (value / domain).clamp(0.0, 1.0);
    return (width * share).clamp(_strokeWidth, width - _strokeWidth);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final domain = [spent, projected, target, 1.0].reduce(math.max);
    final spentX = _x(spent, domain, size.width);
    final projectedX = _x(projected, domain, size.width);
    final targetX = _x(target, domain, size.width);
    final overBudget = projected > target;
    final alreadyOver = spent > target;

    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, _trackTop, size.width, _trackHeight),
      const Radius.circular(_trackHeight / 2),
    );
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(track.outerRect, Paint()..color = trackColor);

    canvas.drawRect(
      Rect.fromLTRB(0, _trackTop, spentX, _trackTop + _trackHeight),
      Paint()..color = color,
    );
    if (alreadyOver) {
      // What was actually spent past the budget, in the error colour.
      canvas.drawRect(
        Rect.fromLTRB(targetX, _trackTop, spentX, _trackTop + _trackHeight),
        Paint()..color = overColor,
      );
    }
    if (overBudget) {
      // The stretch still to come, between today and the projection.
      canvas.drawRect(
        Rect.fromLTRB(
          math.max(spentX, targetX),
          _trackTop,
          projectedX,
          _trackTop + _trackHeight,
        ),
        Paint()..color = overColor.withAlpha(70),
      );
    }
    canvas.restore();

    _drawMarker(
      canvas,
      targetX,
      top: _trackTop - 1,
      bottom: _trackTop + _trackHeight + 1,
      paint: Paint()
        ..color = budgetColor
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.butt,
      dashed: false,
    );

    // Flat caps: rounded ones grow each dash by half the stroke at both ends and
    // close the gaps, turning a dashed marker into a solid bar.
    _drawMarker(
      canvas,
      projectedX,
      top: 1,
      bottom: height - 1,
      paint: Paint()
        ..color = overBudget ? overColor : color
        ..strokeWidth = _strokeWidth
        ..strokeCap = StrokeCap.butt,
      dashed: true,
    );
  }

  void _drawMarker(
    Canvas canvas,
    double x, {
    required double top,
    required double bottom,
    required Paint paint,
    required bool dashed,
  }) {
    if (!dashed) {
      canvas.drawLine(Offset(x, top), Offset(x, bottom), paint);
      return;
    }
    for (var y = top; y < bottom; y += 6) {
      canvas.drawLine(Offset(x, y), Offset(x, math.min(y + 3, bottom)), paint);
    }
  }

  @override
  bool shouldRepaint(_BudgetBarPainter old) =>
      old.spent != spent ||
      old.projected != projected ||
      old.target != target ||
      old.color != color ||
      old.overColor != overColor ||
      old.trackColor != trackColor ||
      old.budgetColor != budgetColor;
}
