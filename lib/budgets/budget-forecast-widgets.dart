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

/// Where [value] sits in pixels on a bar [width] wide. Kept a stroke away from
/// both ends so a mark at the extreme is drawn whole — and the label under it can
/// be centred on the same number.
double budgetValueX({
  required double value,
  required double spent,
  required double projected,
  required double target,
  required double width,
}) {
  final share =
      (value / budgetScaleEnd(spent, projected, target)).clamp(0.0, 1.0);
  return (width * share)
      .clamp(_strokeWidth, math.max(_strokeWidth, width - _strokeWidth));
}

/// Where the projection sits in pixels: the mark the dashed line and its label
/// share.
double budgetMarkerX({
  required double spent,
  required double projected,
  required double target,
  required double width,
}) =>
    budgetValueX(
      value: projected,
      spent: spent,
      projected: projected,
      target: target,
      width: width,
    );

const double _strokeWidth = 2.5;
const double _barHeight = 16;
const double _labelGap = 2;

/// The budget's progress bar, with a count under each of its three marks: what
/// has been spent, the budget, and where the cycle is heading. The numbers sit
/// under what they describe, so a mark and a figure cannot be read as two
/// unrelated things.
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
    final base = theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    final forecastStyle = base.copyWith(
      color: overBudget
          ? theme.colorScheme.error
          : theme.colorScheme.onSurface,
      fontWeight: overBudget ? FontWeight.w600 : null,
    );
    final spentStyle = base.copyWith(color: theme.colorScheme.onSurface);
    final targetStyle = base.copyWith(color: theme.colorScheme.onSurfaceVariant);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final marks = <_Mark>[
          _Mark(
            x: budgetValueX(
              value: projection.spent,
              spent: projection.spent,
              projected: projection.projected,
              target: projection.target,
              width: width,
            ),
            text: _money(projection.spent),
            style: spentStyle,
          ),
          _Mark(
            x: budgetValueX(
              value: projection.target,
              spent: projection.spent,
              projected: projection.projected,
              target: projection.target,
              width: width,
            ),
            text: _money(projection.target),
            style: targetStyle,
          ),
          _Mark(
            x: budgetMarkerX(
              spent: projection.spent,
              projected: projection.projected,
              target: projection.target,
              width: width,
            ),
            text: "${'Forecast'.i18n}: ${_money(projection.projected)}",
            style: forecastStyle,
          ),
        ];
        final laid = _layOut(marks, width);
        final labelHeight = laid.isEmpty
            ? 0.0
            : _measure(laid.first.text, laid.first.style).height;

        return SizedBox(
          height: _barHeight + _labelGap + labelHeight,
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
              for (final mark in laid)
                Positioned(
                  top: _barHeight + _labelGap,
                  left: mark.left,
                  child: Text(mark.text, style: mark.style, maxLines: 1),
                ),
            ],
          ),
        );
      },
    );
  }

  String _money(double value) {
    final currency = getDefaultCurrency();
    return currency != null && currency.isNotEmpty
        ? formatCurrencyAmount(value, currency)
        : getCurrencyValueString(value);
  }
}

/// A count, its place on the bar, and the left edge it ended up at.
class _Mark {
  final double x;
  final String text;
  final TextStyle style;
  final double left;

  const _Mark({
    required this.x,
    required this.text,
    required this.style,
    this.left = 0,
  });

  _Mark at(double left) =>
      _Mark(x: x, text: text, style: style, left: left);
}

const double _minLabelGap = 4;

TextPainter _measure(String text, TextStyle? style) => TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

/// Centres each count on its mark and pushes them apart where they would touch,
/// left to right, keeping everything inside the bar. The counts of a spending
/// cycle can arrive in any order — a saving budget headed under what it already
/// has puts the projection left of today's total — so they are sorted by place,
/// not by meaning.
List<_Mark> _layOut(List<_Mark> marks, double width) {
  // Fewer counts beat overlapping ones: first everything, then the two that
  // matter — where the cycle is heading and where today stands — and the forecast
  // alone, since the tick already shows where the budget is.
  for (final subset in [
    marks,
    [marks[0], marks[2]],
    [marks[2]],
  ]) {
    final placed = _place(subset, width);
    if (placed != null) return placed;
  }
  return [_centre(marks[2], width)];
}

List<_Mark>? _place(List<_Mark> marks, double width) {
  final sorted = List<_Mark>.from(marks)..sort((a, b) => a.x.compareTo(b.x));
  final widths = [for (final mark in sorted) _measure(mark.text, mark.style).width];
  final total =
      widths.fold(0.0, (sum, w) => sum + w) + _minLabelGap * (sorted.length - 1);
  if (total > width) return null;

  final placed = <_Mark>[];
  var cursor = 0.0;
  for (var i = 0; i < sorted.length; i++) {
    // Staying inside the bar beats keeping the gap: a count pushed against its
    // neighbour is still readable, one cut by the edge is not.
    final centred = math.max(cursor, sorted[i].x - widths[i] / 2);
    final left = math.min(centred, math.max(0.0, width - widths[i]));
    placed.add(sorted[i].at(left));
    cursor = left + widths[i] + _minLabelGap;
  }
  return placed;
}

_Mark _centre(_Mark mark, double width) {
  final w = _measure(mark.text, mark.style).width;
  return mark.at((mark.x - w / 2).clamp(0.0, math.max(0.0, width - w)).toDouble());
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
