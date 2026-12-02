import 'dart:math' as math;

/// Small numeric helpers used by the forecast models.
///
/// Everything is intentionally allocation-light and O(n log n) at worst: the
/// engine runs on the UI thread whenever a statistics chart is rebuilt.

/// Arithmetic mean. Returns 0 for an empty list.
double mean(List<double> values) {
  if (values.isEmpty) return 0;
  var sum = 0.0;
  for (final v in values) {
    sum += v;
  }
  return sum / values.length;
}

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

/// Quantile of an unsorted list.
double quantile(List<double> values, double q) {
  if (values.isEmpty) return 0;
  final sorted = List<double>.of(values)..sort();
  return quantileOfSorted(sorted, q);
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

/// Exponentially weighted quantile (weights applied to a sorted copy).
double ewmaQuantile(List<double> values, double halfLife, double q) {
  if (values.isEmpty) return 0;
  final n = values.length;
  final decay = halfLife <= 0 ? 0.0 : math.pow(0.5, 1.0 / halfLife).toDouble();
  final weights = List<double>.filled(n, 0);
  var weight = 1.0;
  for (var i = n - 1; i >= 0; i--) {
    weights[i] = weight;
    weight *= decay;
  }
  final indices = List<int>.generate(n, (i) => i)
    ..sort((a, b) => values[a].compareTo(values[b]));
  var total = 0.0;
  for (final w in weights) {
    total += w;
  }
  if (total == 0) return median(values);
  final target = q * total;
  var acc = 0.0;
  for (final i in indices) {
    acc += weights[i];
    if (acc >= target) return values[i];
  }
  return values[indices.last];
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
  final sorted = List<double>.of(values)..sort();
  final cap = quantileOfSorted(sorted, upperQuantile);
  final clamped = values.map((v) => v > cap ? cap : v).toList();
  return ewmaMean(clamped, halfLife);
}

/// Shrinks [estimate] towards [prior] using [n] observations and a prior
/// strength of [k] pseudo-observations.
double shrink(double estimate, double prior, double n, double k) {
  if (k <= 0) return estimate;
  return (n * estimate + k * prior) / (n + k);
}

/// Fraction of nonzero values.
double density(List<double> values) {
  if (values.isEmpty) return 0;
  var nonZero = 0;
  for (final v in values) {
    if (v != 0) nonZero++;
  }
  return nonZero / values.length;
}

/// Clamps [value] into `[min, max]`.
double clamp(double value, double min, double max) =>
    value < min ? min : (value > max ? max : value);

/// Weighted mean. Ignores pairs whose weight is not finite/positive.
double weightedMean(List<double> values, List<double> weights) {
  var sum = 0.0;
  var weightSum = 0.0;
  for (var i = 0; i < values.length; i++) {
    final w = weights[i];
    if (w <= 0 || !w.isFinite) continue;
    sum += values[i] * w;
    weightSum += w;
  }
  return weightSum == 0 ? 0 : sum / weightSum;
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
