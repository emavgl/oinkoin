import 'dart:math' as math;

import 'forecast-date-utils.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'variable-forecaster.dart';

/// Layer 4: damped Holt-Winters with weekly seasonality, fitted on the daily
/// variable series.
///
/// Why damped: personal spending trends ("I have been spending more lately")
/// rarely persist, and an undamped linear trend extrapolates a temporary
/// lifestyle change into a runaway forecast.
///
/// Why it is only enabled after enough history: with fewer than ~8 weeks the
/// seasonal indices are fitted on noise and the method loses to a flat average.
class HoltWintersModel extends VariableForecastModel {
  @override
  ForecastMethod get method => ForecastMethod.holtWinters;

  static const int _minDays = 56;
  static const int _minActiveDays = 10;
  static const double _minDensity = 0.3;

  @override
  bool isApplicable(VariableForecastContext ctx) {
    if (!ctx.settings.enableHoltWinters) return false;
    final values = ctx.train.variable;
    if (values.length < _minDays) return false;
    final active = values.where((v) => v > 0).length;
    if (active < _minActiveDays) return false;
    return m.density(values) >= _minDensity;
  }

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    final values = ctx.train.variable;
    final fit = _fit(
      values,
      ctx.train.startDayNumber,
      period: 7,
    );

    final lastDayNumber = ctx.train.startDayNumber + values.length - 1;

    return List<double>.generate(ctx.visibleBins.length, (index) {
      final window = ctx.windowFor(index);
      var sum = 0.0;
      for (var d = dayNumber(window.from);
          d < dayNumber(window.toExclusive);
          d++) {
        final h = d - lastDayNumber;
        if (h <= 0) continue;
        final day = dateFromDayNumber(d);
        final dow = day.weekday - 1;
        final phiSum = fit.dampedSum(h);
        final value = fit.level + phiSum * fit.trend + fit.seasonal[dow];
        if (value > 0) sum += value;
      }
      return sum;
    }, growable: false);
  }

  /// Grid-searches the smoothing parameters by minimising the in-sample
  /// one-step-ahead squared error, which is cheap and stable at this size.
  static _HoltWintersFit _fit(
    List<double> values,
    int startDayNumber, {
    int period = 7,
  }) {
    // A deliberately small grid: the engine runs on the UI thread, and the
    // loss surface of exponential smoothing is flat enough that a finer search
    // buys nothing measurable (the benchmark confirms Holt-Winters rarely wins
    // on personal spending anyway).
    const alphas = [0.1, 0.25, 0.45];
    const betas = [0.02, 0.08];
    const gammas = [0.15, 0.35];
    const phis = [0.85, 0.98];

    // Weekday per sample, computed once: allocating a DateTime per sample and
    // per candidate would dominate the grid search.
    final dows = List<int>.generate(
      values.length,
      (i) => weekdayOfDayNumber(startDayNumber + i) - 1,
      growable: false,
    );

    _HoltWintersFit? best;
    var bestSse = double.infinity;

    for (final alpha in alphas) {
      for (final beta in betas) {
        for (final gamma in gammas) {
          for (final phi in phis) {
            final fit = _run(
              values,
              dows,
              alpha: alpha,
              beta: beta,
              gamma: gamma,
              phi: phi,
              period: period,
            );
            if (fit.sse < bestSse) {
              bestSse = fit.sse;
              best = fit;
            }
          }
        }
      }
    }

    return best ?? _run(values, dows, period: period);
  }

  static _HoltWintersFit _run(
    List<double> values,
    List<int> dows, {
    double alpha = 0.2,
    double beta = 0.05,
    double gamma = 0.2,
    double phi = 0.9,
    int period = 7,
  }) {
    final n = values.length;
    if (n == 0) {
      return const _HoltWintersFit(
        level: 0,
        trend: 0,
        seasonal: [0, 0, 0, 0, 0, 0, 0],
        phi: 0.9,
        sse: 0,
      );
    }

    // Initialise the seasonal indices from the first few weeks, aligned by
    // weekday so there is no phase bug when the series does not start on a
    // Monday.
    final warmup = math.min(28, n);
    final sums = List<double>.filled(period, 0);
    final counts = List<int>.filled(period, 0);
    var warmupSum = 0.0;
    for (var i = 0; i < warmup; i++) {
      final dow = dows[i];
      sums[dow] += values[i];
      counts[dow] += 1;
      warmupSum += values[i];
    }
    final warmupMean = warmupSum / warmup;
    final seasonal = List<double>.filled(period, 0);
    for (var d = 0; d < period; d++) {
      seasonal[d] = counts[d] == 0 ? 0 : sums[d] / counts[d] - warmupMean;
    }

    var level = warmupMean;
    var trend = 0.0;
    var sse = 0.0;

    for (var i = 0; i < n; i++) {
      final dow = dows[i];
      final s = seasonal[dow];
      final prediction = level + phi * trend + s;
      final error = values[i] - prediction;
      if (i >= warmup) sse += error * error;

      final previousLevel = level;
      level = alpha * (values[i] - s) + (1 - alpha) * (level + phi * trend);
      trend = beta * (level - previousLevel) + (1 - beta) * phi * trend;
      seasonal[dow] = gamma * (values[i] - level) + (1 - gamma) * s;
    }

    return _HoltWintersFit(
      level: level,
      trend: trend,
      seasonal: seasonal,
      phi: phi,
      sse: sse,
    );
  }
}

class _HoltWintersFit {
  final double level;
  final double trend;
  final List<double> seasonal;
  final double phi;
  final double sse;

  const _HoltWintersFit({
    required this.level,
    required this.trend,
    required this.seasonal,
    required this.phi,
    required this.sse,
  });

  /// phi + phi^2 + ... + phi^h, i.e. the damping factor applied to the trend
  /// after [h] steps.
  double dampedSum(int h) {
    if (h <= 0) return 0;
    if (phi >= 1) return h.toDouble();
    final phiPow = math.pow(phi, h).toDouble();
    return phi * (1 - phiPow) / (1 - phi);
  }
}
