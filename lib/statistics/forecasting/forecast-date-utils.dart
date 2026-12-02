/// Calendar helpers for the forecast engine.
///
/// Everything works on **calendar days**, never on `Duration`, so daylight
/// saving transitions cannot shift a bin boundary by an hour. This mirrors the
/// care already taken in `statistics-utils.dart` (`ChartDateRangeConfig.advance`).
library;

/// Returns local midnight of [value].
DateTime dayStart(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Adds [days] calendar days, DST-safe.
DateTime addDays(DateTime value, int days) =>
    DateTime(value.year, value.month, value.day + days);

/// Numbers of days between two calendar days (b - a).
int daysBetween(DateTime a, DateTime b) => dayNumber(b) - dayNumber(a);

/// Proleptic Gregorian day number (days since 1970-01-01).
///
/// Equivalent to `DateTime.utc(y, m, d).millisecondsSinceEpoch ~/ 86400000`
/// but computed from the field values only, so a local `DateTime` crossing a
/// DST boundary still yields the expected integer. Uses Howard Hinnant's
/// `days_from_civil` algorithm.
int dayNumber(DateTime value) => _daysFromCivil(value.year, value.month, value.day);

int _daysFromCivil(int y, int m, int d) {
  final int yy = y - (m <= 2 ? 1 : 0);
  final int era = (yy >= 0 ? yy : yy - 399) ~/ 400;
  final int yoe = yy - era * 400; // [0, 399]
  final int doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) ~/ 5 + d - 1; // [0, 365]
  final int doe = yoe * 365 + yoe ~/ 4 - yoe ~/ 100 + doy; // [0, 146096]
  return era * 146097 + doe - 719468;
}

/// Inverse of [dayNumber].
DateTime dateFromDayNumber(int dayNumber) {
  final int z = dayNumber + 719468;
  final int era = (z >= 0 ? z : z - 146096) ~/ 146097;
  final int doe = z - era * 146097; // [0, 146096]
  final int yoe = (doe - doe ~/ 1460 + doe ~/ 36524 - doe ~/ 146096) ~/ 365;
  final int y = yoe + era * 400;
  final int doy = doe - (365 * yoe + yoe ~/ 4 - yoe ~/ 100); // [0, 365]
  final int mp = (5 * doy + 2) ~/ 153; // [0, 11]
  final int d = doy - (153 * mp + 2) ~/ 5 + 1; // [1, 31]
  final int m = mp + (mp < 10 ? 3 : -9); // [1, 12]
  return DateTime(y + (m <= 2 ? 1 : 0), m, d);
}

/// First day of the month containing [value].
DateTime monthStart(DateTime value) => DateTime(value.year, value.month);

/// First day of the month after the one containing [value].
DateTime nextMonthStart(DateTime value) => DateTime(value.year, value.month + 1);

/// First day of the year containing [value].
DateTime yearStart(DateTime value) => DateTime(value.year);

/// First day of the year after the one containing [value].
DateTime nextYearStart(DateTime value) => DateTime(value.year + 1);

/// Start of the 1-7 / 8-14 / 15-21 / 22-28 / 29-end bin that contains [value].
///
/// Kept in sync with `truncateDateTime(..., AggregationMethod.WEEK)`.
DateTime weekBinStart(DateTime value) {
  final int day;
  if (value.day <= 7) {
    day = 1;
  } else if (value.day <= 14) {
    day = 8;
  } else if (value.day <= 21) {
    day = 15;
  } else if (value.day <= 28) {
    day = 22;
  } else {
    day = 29;
  }
  return DateTime(value.year, value.month, day);
}

/// 1 = Monday ... 7 = Sunday.
int isoWeekday(DateTime value) => value.weekday;

/// 1 = Monday ... 7 = Sunday, from a [dayNumber].
///
/// Day 0 (1970-01-01) was a Thursday, hence the `+ 3` offset. This avoids
/// allocating a `DateTime` for every day of every model fit, which dominates
/// the runtime of the Holt-Winters grid search.
int weekdayOfDayNumber(int dayNumber) => ((dayNumber + 3) % 7) + 1;

/// Number of days in the month containing [value].
int daysInMonth(DateTime value) => DateTime(value.year, value.month + 1, 0).day;

/// Lexicographic comparison helper used by the series builder.
int compareDay(DateTime a, DateTime b) => dayNumber(a) - dayNumber(b);
