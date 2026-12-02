import 'dart:math' as math;

/// Small numeric helpers used by the forecast models.
///
/// Everything is intentionally allocation-light and O(n log n) at worst: the
/// engine runs on the UI thread whenever a statistics chart is rebuilt.


/// Median. Returns 0 for an empty list. Does not mutate [values].
double median(List<double> values) {
  if (values.isEmpty) return 0;
  final sorted = List<double>.of(values)..sort();
  return medianOfSorted(sorted);
}

/// Median of an already sorted list.
double medianOfSorted(List<double> sorted) {
  final n = sorted.length;
  if (n == 0) return 0;
  final mid = n ~/ 2;
  if (n.isOdd) return sorted[mid];
  return (sorted[mid - 1] + sorted[mid]) / 2.0;
}

/// Linear-interpolation quantile of an already sorted list.
double quantileOfSorted(List<double> sorted, double q) {
  final n = sorted.length;
  if (n == 0) return 0;
  if (n == 1) return sorted.first;
  if (q <= 0) return sorted.first;
  if (q >= 1) return sorted.last;
  final pos = (n - 1) * q;
  final lower = pos.floor();
  final upper = pos.ceil();
  if (lower == upper) return sorted[lower];
  final frac = pos - lower;
  return sorted[lower] * (1 - frac) + sorted[upper] * frac;
}


/// Median absolute deviation, scaled to be a consistent estimator of the
/// standard deviation for normal data (1.4826 * MAD).
double robustSigma(List<double> values, {double? center}) {
  if (values.isEmpty) return 0;
  final c = center ?? median(values);
  final deviations = values.map((v) => (v - c).abs()).toList();
  return 1.4826 * median(deviations);
}

/// Exponentially weighted mean with a half-life expressed in samples.
///
/// The most recent value gets weight 1; a value [halfLife] samples older gets
/// weight 0.5.
double ewmaMean(List<double> values, double halfLife) {
  if (values.isEmpty) return 0;
  if (halfLife <= 0) return values.last;
  final decay = math.pow(0.5, 1.0 / halfLife).toDouble();
  var weight = 1.0;
  var weightedSum = 0.0;
  var weightSum = 0.0;
  for (var i = values.length - 1; i >= 0; i--) {
    weightedSum += values[i] * weight;
    weightSum += weight;
    weight *= decay;
  }
  return weightSum == 0 ? 0 : weightedSum / weightSum;
}


/// Winsorized exponentially weighted mean.
///
/// Values above [upperQuantile] of the window are clamped before averaging, so
/// a single 10k purchase cannot dominate the rate, while the estimator stays a
/// *mean* (unbiased for totals) instead of collapsing to the median.
double winsorizedEwmaMean(
  List<double> values,
  double halfLife, {
  double upperQuantile = 0.95,
}) {
  if (values.isEmpty) return 0;

  // On a *sparse* series (income arrives once a month, so 95% of the days are
  // zero) the percentile over all days is zero, and clamping to it would erase
  // the series: the pace came out as 7.5 EUR/day instead of ~190. There the cap
  // is computed over the active days only. On a dense series the plain
  // percentile is kept, because that is the one that was tuned on real data.
  final active = values.where((v) => v > 0).toList();
  final density = active.length / values.length;
  final cap = active.isEmpty
      ? 0.0
      : quantileOfSorted(
          List<double>.of(density < 0.5 ? active : values)..sort(),
          upperQuantile,
        );

  final clamped = values.map((v) => v > cap ? cap : v).toList();
  return ewmaMean(clamped, halfLife);
}




/// Weighted median. [values] and [weights] must have the same length.
double weightedMedian(List<double> values, List<double> weights) {
  if (values.isEmpty) return 0;
  final pairs = List<int>.generate(values.length, (i) => i)
      .where((i) => weights[i] > 0 && weights[i].isFinite)
      .toList()
    ..sort((a, b) => values[a].compareTo(values[b]));
  if (pairs.isEmpty) return 0;
  var total = 0.0;
  for (final i in pairs) {
    total += weights[i];
  }
  if (total == 0) return median(values);
  var acc = 0.0;
  for (final i in pairs) {
    acc += weights[i];
    if (acc >= total / 2) return values[i];
  }
  return values[pairs.last];
}
