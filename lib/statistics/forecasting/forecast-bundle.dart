/// What one chart needs from the engine: the result to draw, and the results of
/// every layer for the benchmark.
library;

import 'forecast-types.dart';

/// Residuals of the rolling-origin backtest: how wrong the chosen model was on
/// the most recent complete bins.
///
/// That is all the engine needs from the backtest now that the model is fixed
/// per interval: the residuals size the 80% interval. Ranking the layers was
/// removed, so their individual scores are not computed either.
class BacktestReport {
  /// `forecast - actual` per replayed bin.
  final List<double> residuals;

  const BacktestReport(this.residuals);

  static const BacktestReport empty = BacktestReport([]);

  int get samples => residuals.length;

  @override
  String toString() => 'BacktestReport(n=$samples)';
}

/// Everything one chart needs, plus the per-layer results for the benchmark.
class ForecastBundle {
  /// The result the chart should draw.
  final ForecastResult selected;

  /// One result per layer, computed on first access.
  ///
  /// The app only needs [selected]; rebuilding every layer on each chart
  /// refresh would be wasted work. The benchmark reads this to compare them.
  Map<ForecastMethod, ForecastResult> get byMethod => _byMethodBuilder();
  final Map<ForecastMethod, ForecastResult> Function() _byMethodBuilder;

  /// Observed values only, used when the parent disables forecasts.
  final ForecastResult observedOnly;

  ForecastBundle({
    required this.selected,
    required this.observedOnly,
    required Map<ForecastMethod, ForecastResult> Function() byMethodBuilder,
  }) : _byMethodBuilder = byMethodBuilder;
}
