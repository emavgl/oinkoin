import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Gap the layout keeps between two counts before it gives up on one of them.
const double _minGap = 4;

/// A count, the place on the bar it belongs to, and the left edge it ended up at.
class BarLabel {
  /// Where the value sits, in pixels from the bar's left edge.
  final double x;

  final String text;
  final TextStyle style;

  /// Where the text was placed, in pixels from the bar's left edge.
  final double left;

  const BarLabel({
    required this.x,
    required this.text,
    required this.style,
    this.left = 0,
  });

  BarLabel at(double left) =>
      BarLabel(x: x, text: text, style: style, left: left);

  double width(TextScaler scaler) => measureBarLabel(this, scaler).width;

  double height(TextScaler scaler) => measureBarLabel(this, scaler).height;
}

TextPainter measureBarLabel(BarLabel label, TextScaler scaler) => TextPainter(
  text: TextSpan(text: label.text, style: label.style),
  textDirection: TextDirection.ltr,
  textScaler: scaler,
  maxLines: 1,
)..layout();

/// Centres each count on its mark and pushes them apart where they would touch,
/// left to right, keeping everything inside the bar.
///
/// They are sorted by place rather than by meaning because the counts of a
/// spending cycle can arrive in any order: a saving budget headed under what it
/// already has puts the projection left of today's total.
///
/// [labels] is in priority order. When not all of them fit, the last ones are
/// dropped, so the caller puts the count it would keep first.
List<BarLabel> layoutBarLabels(
  List<BarLabel> labels,
  double width,
  TextScaler scaler,
) {
  for (var keep = labels.length; keep > 0; keep--) {
    final placed = _place(labels.take(keep).toList(), width, scaler);
    if (placed != null) return placed;
  }
  return [_centre(labels.first, width, scaler)];
}

List<BarLabel>? _place(List<BarLabel> labels, double width, TextScaler scaler) {
  final sorted = List<BarLabel>.from(labels)
    ..sort((a, b) => a.x.compareTo(b.x));
  final widths = [for (final label in sorted) label.width(scaler)];
  final total =
      widths.fold(0.0, (sum, w) => sum + w) + _minGap * (sorted.length - 1);
  if (total > width) return null;

  final placed = <BarLabel>[];
  var cursor = 0.0;
  for (var i = 0; i < sorted.length; i++) {
    // Staying inside the bar beats keeping the gap: a count pressed against its
    // neighbour is still readable, one cut by the edge is not.
    final centred = math.max(cursor, sorted[i].x - widths[i] / 2);
    final left = math.min(centred, math.max(0.0, width - widths[i]));
    placed.add(sorted[i].at(left));
    cursor = left + widths[i] + _minGap;
  }
  return placed;
}

BarLabel _centre(BarLabel label, double width, TextScaler scaler) {
  final w = label.width(scaler);
  return label.at(
    (label.x - w / 2).clamp(0.0, math.max(0.0, width - w)).toDouble(),
  );
}
