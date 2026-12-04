import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';

import '../i18n.dart';

const double _strokeWidth = 2.5;
const double _barHeight = 12;
const double _labelGap = 3;
const double _minLabelGap = 4;
const double _hatchSpacing = 5;

/// The three values share one scale, so they all fit inside the bar. It runs to
/// whichever is largest: scaling to the budget alone pushed the marker onto the
/// last pixel whenever the projection overshot it, where the rounded clip ate
/// half of it.
double budgetScaleEnd(double spent, double projected, double target) =>
    [spent, projected, target, 1.0].reduce(math.max);

/// Where [value] sits in pixels on a bar [width] wide. Kept a stroke away from
/// both ends so a mark at the extreme is drawn whole — and the count above it can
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

/// Where the projection sits in pixels: the position the dashed line and its count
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

/// The budget's progress bar: every value it shows has a vertical mark in the bar
/// and a count beside it.
///
/// | mark | means |
/// |---|---|
/// | solid fill | what has been spent |
/// | striped stretch | what is still to come, from today to the projection |
/// | solid tick | where today stands, and where the budget is |
/// | dashed tick | where the cycle is heading |
///
/// The count of the projection sits above the bar, the other two below: what will
/// be, over what is. The stripes cover exactly the part that is estimated, with the
/// geometry the charts use, so the pattern means one thing across the app.
class BudgetProgressBar extends StatelessWidget {
  final BudgetProjection projection;
  final Color color;

  /// Whether the share of the budget spent rides along with today's sum. Off
  /// where the screen already prints it next to the sum, as the detail header
  /// does, so the two do not say it twice.
  final bool withShare;

  const BudgetProgressBar({
    super.key,
    required this.projection,
    required this.color,
    this.withShare = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overBudget = projection.projected > projection.target;
    final base = theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    // Merged exactly as `Text` merges it, or the measured width is short by the
    // letter spacing and the counts are placed for a size they do not have.
    final defaultStyle = DefaultTextStyle.of(context).style;
    TextStyle resolved(TextStyle style) => defaultStyle.merge(style);
    final forecastStyle = resolved(base.copyWith(
      color: overBudget ? theme.colorScheme.error : theme.colorScheme.onSurface,
      fontWeight: overBudget ? FontWeight.w600 : null,
    ));
    final spentStyle = resolved(base.copyWith(color: theme.colorScheme.onSurface));
    final targetStyle =
        resolved(base.copyWith(color: theme.colorScheme.onSurfaceVariant));
    final scaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        double xOf(double value) => budgetValueX(
              value: value,
              spent: projection.spent,
              projected: projection.projected,
              target: projection.target,
              width: width,
            );

        // Above: where the cycle is heading. Below: today and the budget, the
        // projection first in the list so it is the last to be dropped when the
        // counts cannot all fit.
        final above = _layOut([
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
        ], width, scaler);
        final below = _layOut([
          _Mark(
            x: xOf(projection.spent),
            // The share of the budget spent, next to the sum it describes.
            text: withShare
                ? "${_money(projection.spent)} (${_percent(projection)}%)"
                : _money(projection.spent),
            style: spentStyle,
          ),
          _Mark(
            x: xOf(projection.target),
            text: _money(projection.target),
            style: targetStyle,
          ),
        ], width, scaler);

        final labelHeight = [
          for (final mark in [...above, ...below]) _measure(mark, scaler).height,
        ].fold(0.0, math.max);
        final barTop = labelHeight + _labelGap;

        return SizedBox(
          height: barTop + _barHeight + _labelGap + labelHeight,
          child: Stack(
            children: [
              for (final mark in above)
                Positioned(
                  top: 0,
                  left: mark.left,
                  child: Text(mark.text, style: mark.style, maxLines: 1),
                ),
              Positioned(
                top: barTop,
                left: 0,
                right: 0,
                height: _barHeight,
                child: CustomPaint(
                  key: const Key('budget-bar-canvas'),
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
              for (final mark in below)
                Positioned(
                  top: barTop + _barHeight + _labelGap,
                  left: mark.left,
                  child: Text(mark.text, style: mark.style, maxLines: 1),
                ),
            ],
          ),
        );
      },
    );
  }

  String _percent(BudgetProjection projection) =>
      (projection.spentShare * 100).round().toString();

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

  _Mark at(double left) => _Mark(x: x, text: text, style: style, left: left);
}

TextPainter _measure(_Mark mark, TextScaler scaler) => TextPainter(
      text: TextSpan(text: mark.text, style: mark.style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();

/// Centres each count on its mark and pushes them apart where they would touch,
/// left to right, keeping everything inside the bar. The counts of a spending
/// cycle can arrive in any order — a saving budget headed under what it already
/// has puts the projection left of today's total — so they are sorted by place,
/// not by meaning.
///
/// [marks] is in priority order: when not all of them fit, the last ones go.
List<_Mark> _layOut(List<_Mark> marks, double width, TextScaler scaler) {
  for (var keep = marks.length; keep > 0; keep--) {
    final placed = _place(marks.take(keep).toList(), width, scaler);
    if (placed != null) return placed;
  }
  return [_centre(marks.first, width, scaler)];
}

List<_Mark>? _place(List<_Mark> marks, double width, TextScaler scaler) {
  final sorted = List<_Mark>.from(marks)..sort((a, b) => a.x.compareTo(b.x));
  final widths = [for (final mark in sorted) _measure(mark, scaler).width];
  final total =
      widths.fold(0.0, (sum, w) => sum + w) + _minLabelGap * (sorted.length - 1);
  if (total > width) return null;

  final placed = <_Mark>[];
  var cursor = 0.0;
  for (var i = 0; i < sorted.length; i++) {
    // Staying inside the bar beats keeping the gap: a count pressed against its
    // neighbour is still readable, one cut by the edge is not.
    final centred = math.max(cursor, sorted[i].x - widths[i] / 2);
    final left = math.min(centred, math.max(0.0, width - widths[i]));
    placed.add(sorted[i].at(left));
    cursor = left + widths[i] + _minLabelGap;
  }
  return placed;
}

_Mark _centre(_Mark mark, double width, TextScaler scaler) {
  final w = _measure(mark, scaler).width;
  return mark.at(
      (mark.x - w / 2).clamp(0.0, math.max(0.0, width - w)).toDouble());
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

  double _x(double value, double width) => budgetValueX(
        value: value,
        spent: spent,
        projected: projected,
        target: target,
        width: width,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final spentX = _x(spent, size.width);
    final projectedX = _x(projected, size.width);
    final targetX = _x(target, size.width);
    final overBudget = projected > target;

    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, _trackTop, size.width, _trackHeight),
      const Radius.circular(_trackHeight / 2),
    );
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(track.outerRect, Paint()..color = trackColor);

    // What has been spent: solid. What is still to come, from today to the
    // projection: striped, the pattern the charts use for an estimate.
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

    final estimateColor = overBudget ? overColor : color;
    final estimateStart = math.min(spentX, projectedX);
    final estimateEnd = math.max(spentX, projectedX);
    if (estimateEnd - estimateStart > 0.5) {
      canvas.drawRect(
        Rect.fromLTRB(
          estimateStart,
          _trackTop,
          estimateEnd,
          _trackTop + _trackHeight,
        ),
        Paint()..color = estimateColor.withAlpha(70),
      );
      _stripe(canvas, estimateStart, estimateEnd, estimateColor.withAlpha(200));
    }
    canvas.restore();

    // A tick for each value, so a count is never far from what it stands for.
    _tick(canvas, spentX, Paint()..color = color, width: 2);
    _tick(canvas, targetX, Paint()..color = budgetColor, width: 2);
    _tick(canvas, projectedX, Paint()..color = overBudget ? overColor : color,
        width: _strokeWidth, dashed: true);
  }

  /// 45-degree stripes over [from, to], clipped to it.
  ///
  /// The phase starts a diagonal exactly at [from], and the canvas is clipped to
  /// the region. The shared helper in the charts takes its phase from the
  /// rectangle's left edge instead, which here left the first four pixels after
  /// the fill unpainted — the hatching looked as if it began after a gap.
  void _stripe(Canvas canvas, double from, double to, Color stripe) {
    if (to - from <= 0) return;
    final paint = Paint()
      ..color = stripe
      ..strokeWidth = 1;
    final top = _trackTop;
    final bottom = _trackTop + _trackHeight;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(from, top, to, bottom));
    for (var x = from; x < to; x += _hatchSpacing) {
      canvas.drawLine(Offset(x, bottom), Offset(x + _trackHeight, top), paint);
    }
    canvas.restore();
  }

  void _tick(Canvas canvas, double x, Paint paint,
      {required double width, bool dashed = false}) {
    paint
      ..strokeWidth = width
      // Flat caps: rounded ones grow each dash by half the stroke at both ends and
      // close the gaps, turning a dashed tick into a solid one.
      ..strokeCap = StrokeCap.butt;
    final top = _trackTop - 1;
    final bottom = _trackTop + _trackHeight + 1;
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
