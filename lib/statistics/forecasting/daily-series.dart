import 'forecast-date-utils.dart';
import 'forecast-types.dart';

/// Dense, day-indexed view of the records used by the forecast models.
///
/// Recurring movements are kept in a separate series from variable movements,
/// because recurring ones are deterministic: the engine projects them forward
/// instead of *learning* them, and the statistical layer must not count them
/// twice.
class DailySeries {
  /// Day number of index 0.
  final int startDayNumber;

  /// Variable (non-recurring) amount per day, as a magnitude.
  final List<double> variable;

  /// Recurring amount per day, as a magnitude.
  final List<double> recurring;

  /// Whether at least one record (of either kind) exists on that day.
  final List<bool> hasRecord;

  DailySeries({
    required this.startDayNumber,
    required this.variable,
    required this.recurring,
    required this.hasRecord,
  });

  int get length => variable.length;

  DateTime dayAt(int index) =>
      dateFromDayNumber(startDayNumber + index);

  /// Index of [day], or null when outside the series.
  int? indexOf(DateTime day) {
    final diff = dayNumber(day) - startDayNumber;
    if (diff < 0 || diff >= length) return null;
    return diff;
  }

  double get variableTotal => variable.fold<double>(0, (a, b) => a + b);

  int get activeDays {
    var n = 0;
    for (final h in hasRecord) {
      if (h) n++;
    }
    return n;
  }

  /// Days that actually carry variable spending.
  int get variableActiveDays {
    var n = 0;
    for (final v in variable) {
      if (v != 0) n++;
    }
    return n;
  }

  /// Sub-series on `[fromIndex, toIndexExclusive)`.
  DailySeries slice(int fromIndex, int toIndexExclusive) {
    final from = fromIndex.clamp(0, length);
    final to = toIndexExclusive.clamp(from, length);
    return DailySeries(
      startDayNumber: startDayNumber + from,
      variable: variable.sublist(from, to),
      recurring: recurring.sublist(from, to),
      hasRecord: hasRecord.sublist(from, to),
    );
  }

  /// Sub-series covering the calendar days `[from, toExclusive)`.
  DailySeries sliceDays(DateTime from, DateTime toExclusive) {
    final int start = (dayNumber(from) - startDayNumber).clamp(0, length);
    final int end =
        (dayNumber(toExclusive) - startDayNumber).clamp(0, length);
    return slice(start, end);
  }
}

/// Why [determineSign] could not pick a sign.
enum SignResolution { positive, negative, mixed, empty }

/// Decides whether a record set behaves like income, expenses, or neither.
///
/// A statistics tab is already filtered by category type before reaching the
/// chart, so a mixed series means something is wrong upstream (or the caller is
/// showing the balance tab). In that case the engine refuses to forecast rather
/// than inventing a direction.
SignResolution determineSign(List<ForecastRecord> records) {
  var positive = 0;
  var negative = 0;
  for (final r in records) {
    if (r.value > 0) {
      positive++;
    } else if (r.value < 0) {
      negative++;
    }
  }
  final total = positive + negative;
  if (total == 0) return SignResolution.empty;
  if (negative == 0) return SignResolution.positive;
  if (positive == 0) return SignResolution.negative;
  final minorFraction = (positive < negative ? positive : negative) / total;
  if (minorFraction <= 0.1) {
    // A handful of stray records (refunds, corrections) does not make the
    // series mixed; adopt the dominant sign.
    return positive > negative
        ? SignResolution.positive
        : SignResolution.negative;
  }
  return SignResolution.mixed;
}

/// Removes exact duplicates (same day, value and recurrence id).
///
/// Callers regularly pass "history" plus "visible range" lists that overlap;
/// double counting a record would double count its bin.
List<ForecastRecord> dedupeRecords(List<ForecastRecord> records) {
  final seen = <String>{};
  final out = <ForecastRecord>[];
  for (final r in records) {
    final key = '${dayNumber(r.date)}|${r.value.toStringAsFixed(4)}|'
        '${r.recurrenceId ?? ''}';
    if (seen.add(key)) out.add(r);
  }
  return out;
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
    return DailySeries(
      startDayNumber: dayNumber(start),
      variable: const [],
      recurring: const [],
      hasRecord: const [],
    );
  }

  final variable = List<double>.filled(length, 0);
  final recurring = List<double>.filled(length, 0);
  final hasRecord = List<bool>.filled(length, false);
  final startDay = dayNumber(start);

  for (final r in records) {
    final idx = dayNumber(r.date) - startDay;
    if (idx < 0 || idx >= length) continue;
    final magnitude = r.value * sign;
    if (magnitude < 0) continue; // stray record of the other sign
    if (r.isRecurring) {
      recurring[idx] += magnitude;
    } else {
      variable[idx] += magnitude;
    }
    hasRecord[idx] = true;
  }

  return DailySeries(
    startDayNumber: startDay,
    variable: variable,
    recurring: recurring,
    hasRecord: hasRecord,
  );
}

/// Sums the magnitudes of [records] whose day falls in `[start, endExclusive)`.
double sumInRange(
  List<ForecastRecord> records,
  DateTime start,
  DateTime endExclusive,
  double sign,
) {
  final from = dayNumber(start);
  final to = dayNumber(endExclusive);
  var sum = 0.0;
  for (final r in records) {
    final d = dayNumber(r.date);
    if (d < from || d >= to) continue;
    final magnitude = r.value * sign;
    if (magnitude > 0) sum += magnitude;
  }
  return sum;
}

/// Groups records by recurrence pattern id.
Map<String, List<ForecastRecord>> groupByRecurrence(
    List<ForecastRecord> records) {
  final map = <String, List<ForecastRecord>>{};
  for (final r in records) {
    final id = r.recurrenceId;
    if (id == null) continue;
    map.putIfAbsent(id, () => <ForecastRecord>[]).add(r);
  }
  for (final list in map.values) {
    list.sort((a, b) => a.date.compareTo(b.date));
  }
  return map;
}
