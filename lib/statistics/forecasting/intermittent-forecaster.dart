import 'forecast-math.dart' as m;
import 'forecast-types.dart';
import 'variable-forecaster.dart';

/// Which intermittent-demand method to use.
enum IntermittentVariant {
  /// Croston with the Syntetos-Boylan bias correction (SBA).
  crostonSba,

  /// Teunter-Syntetos-Babai: models the *probability* of an occurrence, so it
  /// decays when a series goes quiet.
  tsb,
}

/// Layer 5: forecasting a sparse bin series.
///
/// Daily spending is bursty, and category-level series are worse: "Car
/// maintenance" is a handful of events per year. Exponential smoothing applied
/// to such a series keeps "something happened" alive forever and over-forecasts;
/// Croston decomposes the series into *size of the event* and *interval between
/// events*, smoothing each separately; TSB replaces the interval with an
/// occurrence probability that decays when the series goes quiet.
///
/// The model runs on the per-day rate of the complete bins, so it stays
/// comparable with the flat-average layer.
class CrostonTsbModel extends VariableForecastModel {
  /// When null, the variant is picked from the density of the bin series.
  final IntermittentVariant? variant;
  final double alpha;
  final double beta;

  CrostonTsbModel({
    this.variant,
    this.alpha = 0.1,
    this.beta = 0.1,
  });

  /// Picks SBA for reasonably dense series and TSB when long gaps suggest the
  /// pattern may have stopped.
  factory CrostonTsbModel.automatic(List<double> series) {
    final d = m.density(series);
    return CrostonTsbModel(
      variant: d >= 0.5 ? IntermittentVariant.crostonSba : IntermittentVariant.tsb,
    );
  }

  @override
  ForecastMethod get method => ForecastMethod.croston;

  static const int _minBins = 6;

  @override
  bool isApplicable(VariableForecastContext ctx) {
    if (!ctx.settings.enableCroston) return false;
    return ctx.historyBins.length >= _minBins;
  }

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    final series = ctx.historyBins
        .map((b) => b.variablePerDay)
        .toList(growable: false);
    if (series.length < _minBins) {
      return List<double>.filled(ctx.visibleBins.length, 0);
    }

    final variant = this.variant ??
        (m.density(series) >= 0.5
            ? IntermittentVariant.crostonSba
            : IntermittentVariant.tsb);
    final rate = switch (variant) {
      IntermittentVariant.crostonSba => crostonSba(series, alpha: alpha),
      IntermittentVariant.tsb => tsb(series, alpha: alpha, beta: beta),
    };

    final safeRate = rate.isFinite && rate > 0 ? rate : 0.0;
    return List<double>.generate(
      ctx.visibleBins.length,
      (i) => safeRate * ctx.windowFor(i).days,
      growable: false,
    );
  }
}

/// Croston with the Syntetos-Boylan approximation (SBA).
///
/// The `(1 - alpha/2)` factor removes the upward bias Croston's original
/// method has on intermittent series.
double crostonSba(List<double> series, {double alpha = 0.1}) {
  if (series.isEmpty) return 0;

  final firstIndex = series.indexWhere((v) => v > 0);
  if (firstIndex < 0) return 0;

  var size = series[firstIndex];
  var interval = (firstIndex + 1).toDouble();
  var sinceLast = 1;

  for (var i = firstIndex + 1; i < series.length; i++) {
    final value = series[i];
    if (value <= 0) {
      sinceLast++;
      continue;
    }
    size = size + alpha * (value - size);
    interval = interval + alpha * (sinceLast - interval);
    sinceLast = 1;
  }

  if (interval <= 0) return size;
  return (1 - alpha / 2) * size / interval;
}

/// Teunter-Syntetos-Babai: size smoothing plus a decaying occurrence
/// probability.
double tsb(List<double> series, {double alpha = 0.1, double beta = 0.1}) {
  if (series.isEmpty) return 0;

  final firstIndex = series.indexWhere((v) => v > 0);
  if (firstIndex < 0) return 0;

  var size = series[firstIndex];
  var probability = firstIndex == 0
      ? 0.3
      : (1.0 / (firstIndex + 1)).clamp(0.05, 0.9);

  // Warm up the occurrence probability on the observed prefix.
  for (var i = 0; i <= firstIndex; i++) {
    final occurred = series[i] > 0 ? 1.0 : 0.0;
    probability = probability + beta * (occurred - probability);
  }

  for (var i = firstIndex + 1; i < series.length; i++) {
    final value = series[i];
    if (value > 0) {
      size = size + alpha * (value - size);
      probability = probability + beta * (1 - probability);
    } else {
      probability = probability + beta * (0 - probability);
    }
  }

  final forecast = probability * size;
  return forecast.isFinite && forecast > 0 ? forecast : 0;
}
