// Part of the forecast engine: turning observations and estimates into bins.
part of 'forecast-engine.dart';

class _ObservedBin {
  final ForecastRange range;
  final DateTime observedUntil;
  final double observed;
  final int daysObserved;
  final bool isFuture;
  final bool isPartial;
  final bool needsForecast;

  const _ObservedBin({
    required this.range,
    required this.observedUntil,
    required this.observed,
    required this.daysObserved,
    required this.isFuture,
    required this.isPartial,
    required this.needsForecast,
  });
}

ForecastResult _compose({
  required ForecastSettings settings,
  required ForecastGranularity granularity,
  required double sign,
  required List<_ObservedBin> visible,
  required List<double> variable,
  required _KnownAmounts recurring,
  required ForecastMethod method,
  required double sigma,
  required PaceEstimate pace,
}) {
  final bins = <ForecastBin>[];
  var forecastIndex = 0;

  for (var i = 0; i < visible.length; i++) {
    final vb = visible[i];
    final range = vb.range;
    final observedUntil = vb.observedUntil;

    if (!vb.needsForecast) {
      bins.add(ForecastBin(
        start: range.start,
        endExclusive: range.endExclusive,
        observedUntilExclusive: range.endExclusive,
        observed: vb.observed,
        days: range.days,
        daysObserved: range.days,
        isFuture: false,
        isPartial: false,
      ));
      continue;
    }

    forecastIndex++;
    if (forecastIndex > settings.maxForecastHorizonBins) {
      bins.add(ForecastBin(
        start: range.start,
        endExclusive: range.endExclusive,
        observedUntilExclusive: observedUntil,
        observed: vb.observed,
        days: range.days,
        daysObserved: vb.daysObserved,
        isFuture: vb.isFuture,
        isPartial: vb.isPartial,
      ));
      continue;
    }

    final recurringAmount =
        recurring.sumInRange(range.start, range.endExclusive);

    final remainingDays = daysBetween(
      range.start.isBefore(observedUntil) ? observedUntil : range.start,
      range.endExclusive,
    );

    // The estimate covers the same days the known amounts already sit on, so
    // shrink it by the covered share: a known 500 EUR rent on the 17th is
    // that day's spending, not 500 more on top of the average day.
    final coveredDays = recurring.daysInRange(
      range.start.isBefore(observedUntil) ? observedUntil : range.start,
      range.endExclusive,
    );
    final coverage = remainingDays <= 0
        ? 0.0
        : (coveredDays / remainingDays).clamp(0.0, 1.0);
    final rawVariable =
        (i < variable.length && variable[i].isFinite && variable[i] > 0)
            ? variable[i]
            : 0.0;
    final variableAmount = rawVariable * (1 - coverage);
    final total = recurringAmount + variableAmount;
    final horizon = vb.isFuture
        ? forecastIndex.toDouble()
        : math.max(_minHorizon, remainingDays / math.max(1, range.days));

    final halfWidth = sigma * math.sqrt(horizon) * settings.intervalZ;

    bins.add(ForecastBin(
      start: range.start,
      endExclusive: range.endExclusive,
      observedUntilExclusive: observedUntil,
      observed: vb.observed,
      forecast: total,
      low: math.max(0.0, total - halfWidth),
      high: total + halfWidth,
      knownForecast: recurringAmount,
      variableForecast: variableAmount,
      days: range.days,
      daysObserved: vb.daysObserved,
      isFuture: vb.isFuture,
      isPartial: vb.isPartial,
    ));
  }

  return ForecastResult(
    granularity: granularity,
    bins: bins,
    sign: sign,
    method: method,
  );
}

/// Smallest horizon a partially observed bin is given, as a fraction of the bin.
///
/// The interval widens with the square root of the horizon, and a bin with one
/// day left would otherwise get an interval of zero width — a certainty the
/// model does not have.
const double _minHorizon = 0.15;

List<double> _zeros(int n) => List<double>.filled(n, 0);

/// Splits one range into what is already recorded and what still has to happen.
///
/// The observed part stops at [cutoff]: a record the user dated ahead is not
/// observed, it is known, and `forecast-known-amounts.dart` adds it on the other
/// side of the ledger.
_ObservedBin _observeRange(
  List<ForecastRecord> all,
  ForecastRange range,
  DateTime today,
  double sign,
  SignResolution signResolution,
  DateTime cutoff,
) {
  if (signResolution == SignResolution.empty) {
    return _ObservedBin(
      range: range,
      observedUntil: range.start,
      observed: 0,
      daysObserved: 0,
      isFuture: dayNumber(range.start) > dayNumber(today),
      isPartial: false,
      needsForecast: false,
    );
  }

  final observedUntil =
      range.endExclusive.isBefore(cutoff) ? range.endExclusive : cutoff;
  final from = dayNumber(range.start);
  final to = dayNumber(observedUntil);
  var observed = 0.0;
  for (final r in all) {
    final d = dayNumber(r.date);
    if (d < from || d >= to) continue;
    final magnitude = r.value * sign;
    if (magnitude > 0) observed += magnitude;
  }

  final isFuture = dayNumber(range.start) > dayNumber(today);
  final isPartial = !isFuture &&
      dayNumber(range.endExclusive) > dayNumber(today) + 1;

  return _ObservedBin(
    range: range,
    observedUntil: observedUntil,
    observed: observed,
    daysObserved: math.max(0, to - from),
    isFuture: isFuture,
    isPartial: isPartial,
    needsForecast: dayNumber(range.endExclusive) > dayNumber(today) + 1,
  );
}
