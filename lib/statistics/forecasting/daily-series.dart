import 'forecast-date-utils.dart';
import 'forecast-types.dart';

/// Dense, day-indexed series of *variable* spending.
///
/// Recurring movements are excluded on purpose: they are deterministic and are
/// projected forward instead of being learned, so the statistical models must
/// not see them or they would be counted twice.
class DailySeries {
  /// Day number of index 0.
  final int startDayNumber;

  /// Variable (non-recurring) amount per day, as a magnitude.
  final List<double> variable;

  DailySeries({required this.startDayNumber, required this.variable});

  int get length => variable.length;

  /// Days that actually carry variable spending.
  int get variableActiveDays {
    var n = 0;
    for (final v in variable) {
      if (v != 0) n++;
    }
    return n;
  }
}

/// Builds a dense daily series covering `[start, endExclusive)`.
///
/// [sign] is the direction of the series: values are multiplied by it so that
/// the series is made of positive magnitudes.
DailySeries buildDailySeries(
  List<ForecastRecord> records,
  DateTime start,
  DateTime endExclusive,
  double sign,
) {
  final length = daysBetween(start, endExclusive);
  if (length <= 0) {
    return DailySeries(startDayNumber: dayNumber(start), variable: const []);
  }

  final variable = List<double>.filled(length, 0);
  final startDay = dayNumber(start);

  for (final r in records) {
    if (r.isRecurring) continue;
    final idx = dayNumber(r.date) - startDay;
    if (idx < 0 || idx >= length) continue;
    final magnitude = r.value * sign;
    if (magnitude > 0) variable[idx] += magnitude;
  }

  return DailySeries(startDayNumber: startDay, variable: variable);
}
