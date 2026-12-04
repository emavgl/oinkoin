import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:piggybank/budgets/budget-bar-layout.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';

import '../i18n.dart';

const double _strokeWidth = 2.5;
const double _barHeight = 12;
const double _labelGap = 3;
const double _hatchSpacing = 5;

/// The values share one scale, so they all fit inside the bar. It runs to
/// whichever is largest: scaling to the budget alone pushed the marker onto the
/// last pixel whenever the projection overshot it, where the rounded clip ate
/// half of it.
double budgetScaleEnd({
  required double spent,
  required double target,
  double? projected,
}) =>
    [spent, target, projected ?? 0, 1.0].reduce(math.max);

/// Where [value] sits in pixels on a bar [width] wide. Kept a stroke away from
/// both ends so a mark at the extreme is drawn whole — and the count above it can
/// be centred on the same number.
double budgetValueX({
  required double value,
  required double spent,
  required double target,
  required double width,
  double? projected,
}) {
  final end = budgetScaleEnd(spent: spent, target: target, projected: projected);
  final share = (value / end).clamp(0.0, 1.0);
  return (width * share)
      .clamp(_strokeWidth, math.max(_strokeWidth, width - _strokeWidth));
}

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
/// The projection's count sits above the bar, the other two below: what will be,
/// over what is. The stripes cover exactly the part that is estimated, with the
/// geometry the charts use, so the pattern means one thing across the app.
///
/// The forecast is optional. A budget with nothing spent and no history behind it
/// has nothing to project, and the bar still shows where today stands and where
/// the budget is — the progress is a fact and does not wait for a prediction.
class BudgetProgressBar extends StatelessWidget {
  /// Recorded in the cycle, in the default currency.
  final double spent;

  /// The budget's target for the cycle.
  final double target;

  /// Where the cycle is heading. Null when there is nothing honest to say.
  final BudgetProjection? forecast;

  /// The budget's colour: red for spending, green for savings.
  final Color color;

  /// Whether the share of the budget spent rides along with today's sum. Off
  /// where the screen already prints it next to the sum, as the detail header
  /// does, so the two do not say it twice.
  final bool withShare;

  const BudgetProgressBar({
    super.key,
    required this.spent,
    required this.target,
    required this.color,
    this.forecast,
    this.withShare = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12);
    // Merged exactly as `Text` merges it, or the measured width is short by the
    // letter spacing and the counts are placed for a size they do not have.
    final defaultStyle = DefaultTextStyle.of(context).style;
    TextStyle resolved(TextStyle style) => defaultStyle.merge(style);
    final overBudget = forecast?.willExceedTarget ?? false;
    final forecastStyle = resolved(
      base.copyWith(
        color:
            overBudget ? theme.colorScheme.error : theme.colorScheme.onSurface,
        fontWeight: overBudget ? FontWeight.w600 : null,
      ),
    );
    final spentStyle =
        resolved(base.copyWith(color: theme.colorScheme.onSurface));
    final targetStyle =
        resolved(base.copyWith(color: theme.colorScheme.onSurfaceVariant));
    final scaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        double xOf(double value) => budgetValueX(
              value: value,
              spent: spent,
              target: target,
              projected: forecast?.projected,
              width: width,
            );

        // Above: where the cycle is heading, when that is known. Below: today and
        // the budget, today first so it is the last to be dropped when the counts
        // cannot all fit.
        final above = forecast == null
            ? const <BarLabel>[]
            : layoutBarLabels([
                BarLabel(
                  x: xOf(forecast!.projected),
                  text:
                      "${'Forecast'.i18n}: "
                      "${formatDefaultCurrencyAmount(forecast!.projected)}",
                  style: forecastStyle,
                ),
              ], width, scaler);
        final below = layoutBarLabels([
          BarLabel(
            x: xOf(spent),
            text: withShare
                ? "${formatDefaultCurrencyAmount(spent)} (${_share(spent, target)}%)"
                : formatDefaultCurrencyAmount(spent),
            style: spentStyle,
          ),
          BarLabel(
            x: xOf(target),
            text: formatDefaultCurrencyAmount(target),
            style: targetStyle,
          ),
        ], width, scaler);

        final labelHeight = [
          for (final label in [...above, ...below]) label.height(scaler),
        ].fold(0.0, math.max);
        final barTop = labelHeight + _labelGap;

        return SizedBox(
          height: barTop + _barHeight + _labelGap + labelHeight,
          child: Stack(
            children: [
              for (final label in above)
                Positioned(
                  top: 0,
                  left: label.left,
                  child: Text(label.text, style: label.style, maxLines: 1),
                ),
              Positioned(
                top: barTop,
                left: 0,
                right: 0,
                height: _barHeight,
                child: CustomPaint(
                  key: const Key('budget-bar-canvas'),
                  painter: _BudgetBarPainter(
                    spent: spent,
                    target: target,
                    projected: forecast?.projected,
                    palette: BudgetBarPalette(
                      fill: color,
                      over: theme.colorScheme.error,
                      track: theme.colorScheme.onSurface.withAlpha(28),
                      budgetTick: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              for (final label in below)
                Positioned(
                  top: barTop + _barHeight + _labelGap,
                  left: label.left,
                  child: Text(label.text, style: label.style, maxLines: 1),
                ),
            ],
          ),
        );
      },
    );
  }

  /// Share of the target already spent, as a whole percentage.
  String _share(double spent, double target) =>
      target <= 0 ? '0' : '${(spent / target * 100).round()}';
}

/// The four colours the bar is drawn with, compared as a whole.
class BudgetBarPalette {
  final Color fill;
  final Color over;
  final Color track;
  final Color budgetTick;

  const BudgetBarPalette({
    required this.fill,
    required this.over,
    required this.track,
    required this.budgetTick,
  });

  @override
  bool operator ==(Object other) =>
      other is BudgetBarPalette &&
      other.fill == fill &&
      other.over == over &&
      other.track == track &&
      other.budgetTick == budgetTick;

  @override
  int get hashCode => Object.hash(fill, over, track, budgetTick);
}

class _BudgetBarPainter extends CustomPainter {
  static const double _trackHeight = 9;
  static const double _trackTop = (_barHeight - _trackHeight) / 2;

  final double spent;
  final double target;
  final double? projected;
  final BudgetBarPalette palette;

  const _BudgetBarPainter({
    required this.spent,
    required this.target,
    required this.projected,
    required this.palette,
  });

  bool get _overBudget => projected != null && projected! > target;

  double _x(double value, double width) => budgetValueX(
        value: value,
        spent: spent,
        target: target,
        projected: projected,
        width: width,
      );

  @override
  void paint(Canvas canvas, Size size) {
    final spentX = _x(spent, size.width);
    final targetX = _x(target, size.width);
    final projectedX =
        projected == null ? null : _x(projected!, size.width);

    final track = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, _trackTop, size.width, _trackHeight),
      const Radius.circular(_trackHeight / 2),
    );
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRect(track.outerRect, Paint()..color = palette.track);

    // What has been spent: solid. What is still to come, from today to the
    // projection: striped, the pattern the charts use for an estimate.
    final spentEnd = math.min(spentX, size.width);
    canvas.drawRect(
      Rect.fromLTRB(0, _trackTop, spentEnd, _trackTop + _trackHeight),
      Paint()..color = palette.fill,
    );
    if (spent > target) {
      // Spent past the budget, in the error colour.
      canvas.drawRect(
        Rect.fromLTRB(targetX, _trackTop, spentEnd, _trackTop + _trackHeight),
        Paint()..color = palette.over,
      );
    }

    if (projectedX != null) {
      final estimateColor = _overBudget ? palette.over : palette.fill;
      final estimateStart = math.min(spentX, projectedX);
      final estimateEnd = math.min(math.max(spentX, projectedX), size.width);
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
    }
    canvas.restore();

    // A tick for each value, so a count is never far from what it stands for.
    _tick(canvas, spentX, palette.fill, width: 2);
    _tick(canvas, targetX, palette.budgetTick, width: 2);
    if (projectedX != null) {
      _tick(
        canvas,
        projectedX,
        _overBudget ? palette.over : palette.fill,
        width: _strokeWidth,
        dashed: true,
      );
    }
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

  void _tick(Canvas canvas, double x, Color color,
      {required double width, bool dashed = false}) {
    final paint = Paint()
      ..color = color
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
      old.target != target ||
      old.projected != projected ||
      old.palette != palette;
}
