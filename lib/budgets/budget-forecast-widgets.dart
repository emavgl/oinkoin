import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';

import '../i18n.dart';

/// The three values share one scale, so they all fit inside the bar. It runs to
/// whichever is largest: scaling to the budget alone pushed the marker onto the
/// last pixel whenever the projection overshot it, where the rounded clip ate
/// half of it.
double budgetScaleEnd(double spent, double projected, double target) =>
    [spent, projected, target, 1.0].reduce(math.max);

/// Where the projection sits in pixels, for a bar [width] wide. Kept a stroke
/// away from both ends so a marker at the extreme is drawn whole — and the label
/// under it can be centred on the same number.
double budgetMarkerX({
  required double spent,
  required double projected,
  required double target,
  required double width,
}) {
  final share =
      (projected / budgetScaleEnd(spent, projected, target)).clamp(0.0, 1.0);
  return (width * share).clamp(_strokeWidth, math.max(_strokeWidth, width - _strokeWidth));
}

const double _strokeWidth = 2.5;
const double _barHeight = 16;
const double _labelGap = 2;

/// The budget's progress bar: the fill is what has been spent, a grey tick marks
/// the budget, a dashed line where the cycle is heading, and the projected amount
/// sits under the dashed line rather than floating at the left — so the count and
/// the mark cannot be read as two unrelated things.
///
/// A striped area was the first version and read wrongly: the bar looked already
/// spent up to the projection. The fill means what happened, the marker what will.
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
    final theme = Theme.of(context);
    final overBudget = projection.projected > projection.target;
    final label = theme.textTheme.bodySmall?.copyWith(
      color: overBudget
          ? theme.colorScheme.error
          : theme.colorScheme.onSurface.withAlpha(179),
      fontWeight: overBudget ? FontWeight.w600 : null,
    );
    final text = _forecastLabel(projection);

    return LayoutBuilder(
      builder: (context, constraints) {
        // The painter has no child and would collapse without a width, and the
        // label needs the same width to be placed under the marker.
        final width = constraints.maxWidth;
        final markerX = budgetMarkerX(
          spent: projection.spent,
          projected: projection.projected,
          target: projection.target,
          width: width,
        );
        final painter = TextPainter(
          text: TextSpan(text: text, style: label),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final left = (markerX - painter.width / 2)
            .clamp(0.0, math.max(0.0, width - painter.width))
            .toDouble();

        return SizedBox(
          height: _barHeight + _labelGap + painter.height,
          child: Stack(
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: _barHeight,
                child: CustomPaint(
                  painter: _BudgetBarPainter(
                    spent: projection.spent,
                    projected: projection.projected,
                    target: projection.target,
                    color: color,
                    overColor: theme.colorScheme.error,
                    trackColor: theme.colorScheme.onSurface.withAlpha(28),
                    budgetColor: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Positioned(
                top: _barHeight + _labelGap,
                left: left,
                child: Text(text, style: label, maxLines: 1),
              ),
            ],
          ),
        );
      },
    );
  }

  String _forecastLabel(BudgetProjection projection) {
    final currency = getDefaultCurrency();
    final amount = currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(projection.projected, currency)
        : getCurrencyValueString(projection.projected);
    return "${'Forecast'.i18n}: $amount";
  }
}

class _BudgetBarPainter extends CustomPainter {
  static const double _trackHeight = 9;
  static const double _trackTop = (_barHeight - _trackHeight) / 2;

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

  double _x(double value, double width) =>
      (width * (value / budgetScaleEnd(spent, projected, target)).clamp(0.0, 1.0))
          .clamp(_strokeWidth, math.max(_strokeWidth, width - _strokeWidth));

  @override
  void paint(Canvas canvas, Size size) {
    final spentX = _x(spent, size.width);
    final projectedX = budgetMarkerX(
      spent: spent,
      projected: projected,
      target: target,
      width: size.width,
    );
    final targetX = _x(target, size.width);
    final overBudget = projected > target;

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
    if (spent > target) {
      // Spent past the budget, in the error colour.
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

    canvas.drawLine(
      Offset(targetX, _trackTop - 1),
      Offset(targetX, _trackTop + _trackHeight + 1),
      Paint()
        ..color = budgetColor
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.butt,
    );

    // Flat caps: rounded ones grow each dash by half the stroke at both ends and
    // close the gaps, turning a dashed marker into a solid bar.
    final dash = Paint()
      ..color = overBudget ? overColor : color
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.butt;
    for (var y = 1.0; y < _barHeight - 1; y += 6) {
      canvas.drawLine(
        Offset(projectedX, y),
        Offset(projectedX, math.min(y + 3, _barHeight - 1)),
        dash,
      );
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
