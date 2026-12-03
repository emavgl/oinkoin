// Tasks that walk a flat list of movement records: which direction a set of
// records runs in, removing the duplicates a caller may pass twice, and summing
// a range.
//
// Kept apart from `daily-series.dart`, which turns the same records into a day
// indexed series.
import 'forecast-date-utils.dart';
import 'forecast-types.dart';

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
