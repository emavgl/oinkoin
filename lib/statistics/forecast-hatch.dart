import 'package:flutter/foundation.dart' show visibleForTesting;
import 'dart:math';

import 'package:community_charts_common/community_charts_common.dart'
    as common;

/// Diagonal stripes over an estimated bar segment.
///
/// The built-in `FillPatternType.forwardHatch` fills the bar with a hard-coded
/// white background first, which looks wrong in dark mode; painting the stripes
/// here keeps the bar's own (faded) colour underneath.
///
/// Shared by the statistics bar chart and the balance chart so an estimate looks
/// the same wherever it appears. Which series are estimates is the caller's
/// decision, because the two charts name them differently.
class ForecastHatchDecorator extends common.BarRendererDecorator<String> {
  static const double _spacingPx = 6;
  static const double _strokeWidthPx = 1;

  final common.Color stroke;
  final bool Function(String? seriesId) isEstimated;

  const ForecastHatchDecorator({
    required this.stroke,
    required this.isEstimated,
  });

  @override
  void decorate(
    Iterable<common.ImmutableBarRendererElement<String>> barElements,
    common.ChartCanvas canvas,
    common.GraphicsFactory graphicsFactory, {
    required Rectangle<int> drawBounds,
    required double animationPercent,
    required bool renderingVertically,
    bool rtl = false,
  }) {
    // No animation guard on purpose: the stripes are clipped to the element
    // bounds, so drawing them while the bar grows is correct at every frame.
    for (final element in barElements) {
      if (!isEstimated(element.series?.id)) continue;
      final bounds = element.bounds;
      if (bounds == null) continue;
      if (bounds.height < 6 || bounds.width < 2) continue;

      for (final segment in forecastHatchSegments(bounds, _spacingPx)) {
        canvas.drawLine(
          points: [segment.$1, segment.$2],
          clipBounds: bounds,
          stroke: stroke,
          strokeWidthPx: _strokeWidthPx,
        );
      }
    }
  }
}

/// 45-degree stripes covering [bounds], spaced [spacing] pixels apart.
///
/// Kept as a pure function so the geometry (which is the part that can be
/// wrong: stripes outside the bar, zero-length lines) is unit-testable without
/// a canvas.
@visibleForTesting
List<(Point<num>, Point<num>)> forecastHatchSegments(
  Rectangle<int> bounds,
  double spacing,
) {
  final segments = <(Point<num>, Point<num>)>[];
  if (spacing <= 0 || bounds.height <= 0 || bounds.width <= 0) return segments;

  final bottom = bounds.bottom.toDouble();
  final top = bounds.top.toDouble();
  final height = bounds.height.toDouble();

  for (var offset = -height; offset < bounds.width; offset += spacing) {
    segments.add((
      Point<num>(bounds.left + offset, bottom),
      Point<num>(bounds.left + offset + height, top),
    ));
  }
  return segments;
}
