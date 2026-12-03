// What a completed bin of the past looks like to a model.
import 'forecast-types.dart';

/// One complete bin observed in the past: the training material every model
/// reads, and the unit the backtest replays.
class BinObservation {
  final DateTime start;
  final DateTime endExclusive;
  final int days;

  /// Variable amount (magnitude) recorded in the bin.
  final double variable;

  /// Recurring amount (magnitude) recorded in the bin.
  final double recurring;

  /// Start of the parent cycle (month for day/week bins, year otherwise).
  final DateTime cycleStart;

  /// Position of the bin inside its cycle.
  final int positionInCycle;

  BinObservation({
    required this.start,
    required this.endExclusive,
    required this.days,
    required this.variable,
    required this.recurring,
    required this.cycleStart,
    required this.positionInCycle,
  });

  double get total => variable + recurring;

  /// Variable amount normalised by the number of days in the bin, so that a
  /// 3-day "29-end" week bin is comparable with a 4-day one.
  double get variablePerDay => days == 0 ? 0 : variable / days;

  /// A bin with no data at all: it belongs to a period before the user started
  /// tracking, so it must not be used as a seasonal reference.
  bool get isEmpty => variable == 0 && recurring == 0;

  @override
  String toString() => 'BinObservation($start, v=$variable, r=$recurring)';
}

/// Position of a bin inside its parent cycle.
int positionInCycle(ForecastGranularity granularity, DateTime binStart) {
  switch (granularity) {
    case ForecastGranularity.day:
      return binStart.day - 1;
    case ForecastGranularity.week:
      if (binStart.day <= 7) return 0;
      if (binStart.day <= 14) return 1;
      if (binStart.day <= 21) return 2;
      if (binStart.day <= 28) return 3;
      return 4;
    case ForecastGranularity.month:
      return binStart.month - 1;
    case ForecastGranularity.year:
      return 0;
  }
}
