import 'forecast-date-utils.dart';
import 'forecast-types.dart';

/// A date range covering one chart bar.
///
/// [endExclusive] is the midnight after the last day of the bin, so
/// `endExclusive.difference(start).inDays` is *not* used (DST); use
/// [daysBetween] instead.
class ForecastRange {
  final DateTime start;
  final DateTime endExclusive;

  const ForecastRange(this.start, this.endExclusive);

  int get days => daysBetween(start, endExclusive);

  bool containsDay(DateTime day) =>
      dayNumber(day) >= dayNumber(start) && dayNumber(day) < dayNumber(endExclusive);

  @override
  String toString() => 'ForecastRange(${_fmt(start)} .. ${_fmt(endExclusive)})';

  static String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// Builds the bar ranges exactly like
/// `ChartDateRangeConfig.create(method, from, to)` does, so forecast bars and
/// drawn bars can never drift apart.
///
/// The quirks of the existing chart are preserved on purpose:
/// * `week` always spans the month of [from] (the chart's own behaviour);
/// * `month` always spans whole years, from January of `from.year` to December
///   of `to.year`;
/// * `year` is capped to the last [maxYearsShown] years.
List<ForecastRange> buildForecastRanges(
  ForecastGranularity granularity,
  DateTime from,
  DateTime to, {
  int maxYearsShown = 5,
}) {
  final ranges = <ForecastRange>[];

  switch (granularity) {
    case ForecastGranularity.day:
      var cursor = dayStart(from);
      final end = addDays(dayStart(to), 1);
      while (cursor.isBefore(end)) {
        ranges.add(ForecastRange(cursor, addDays(cursor, 1)));
        cursor = addDays(cursor, 1);
      }
      break;

    case ForecastGranularity.week:
      var cursor = DateTime(from.year, from.month, 1);
      final end = nextMonthStart(from);
      while (cursor.isBefore(end)) {
        final next = addDays(cursor, 7);
        ranges.add(ForecastRange(cursor, next.isAfter(end) ? end : next));
        cursor = next;
      }
      break;

    case ForecastGranularity.month:
      var cursor = yearStart(from);
      final end = nextYearStart(to);
      while (cursor.isBefore(end)) {
        ranges.add(ForecastRange(cursor, nextMonthStart(cursor)));
        cursor = nextMonthStart(cursor);
      }
      break;

    case ForecastGranularity.year:
      final firstYear = from.year > to.year - maxYearsShown + 1
          ? from.year
          : to.year - maxYearsShown + 1;
      var cursor = DateTime(firstYear);
      final end = nextYearStart(to);
      while (cursor.isBefore(end)) {
        ranges.add(ForecastRange(cursor, nextYearStart(cursor)));
        cursor = nextYearStart(cursor);
      }
      break;
  }

  return ranges;
}

/// Enumerates every bin of [granularity] overlapping `[start, endExclusive)`.
///
/// Unlike [buildForecastRanges] this is not tied to a chart range: it is used to
/// build the training history (previous cycles for the seasonal layer and
/// origins for the rolling backtest). Week bins follow the 1-7/8-14/15-21/22-28/
/// 29-end layout and are never merged across months.
List<ForecastRange> enumerateBins(
  ForecastGranularity granularity,
  DateTime start,
  DateTime endExclusive,
) {
  final out = <ForecastRange>[];
  if (!start.isBefore(endExclusive)) return out;

  switch (granularity) {
    case ForecastGranularity.day:
      var cursor = dayStart(start);
      while (cursor.isBefore(endExclusive)) {
        out.add(ForecastRange(cursor, addDays(cursor, 1)));
        cursor = addDays(cursor, 1);
      }
      break;

    case ForecastGranularity.week:
      var cursor = weekBinStart(start);
      while (cursor.isBefore(endExclusive)) {
        final next = cursor.day == 29
            ? nextMonthStart(cursor)
            : addDays(cursor, 7);
        out.add(ForecastRange(cursor, next));
        cursor = next;
      }
      break;

    case ForecastGranularity.month:
      var cursor = monthStart(start);
      while (cursor.isBefore(endExclusive)) {
        out.add(ForecastRange(cursor, nextMonthStart(cursor)));
        cursor = nextMonthStart(cursor);
      }
      break;

    case ForecastGranularity.year:
      var cursor = yearStart(start);
      while (cursor.isBefore(endExclusive)) {
        out.add(ForecastRange(cursor, nextYearStart(cursor)));
        cursor = nextYearStart(cursor);
      }
      break;
  }

  return out;
}

/// Start of the parent cycle a bin belongs to.
///
/// Used by the seasonal-naive layer to compare a bin with the same *position*
/// in the previous cycles:
/// * day/week bins belong to a month,
/// * month/year bins belong to a year.
DateTime cycleStartOf(ForecastGranularity granularity, DateTime binStart) {
  switch (granularity) {
    case ForecastGranularity.day:
    case ForecastGranularity.week:
      return monthStart(binStart);
    case ForecastGranularity.month:
    case ForecastGranularity.year:
      return yearStart(binStart);
  }
}

/// Start of the previous cycle.
DateTime previousCycleStart(ForecastGranularity granularity, DateTime cycleStart) {
  switch (granularity) {
    case ForecastGranularity.day:
    case ForecastGranularity.week:
      return DateTime(cycleStart.year, cycleStart.month - 1);
    case ForecastGranularity.month:
    case ForecastGranularity.year:
      return DateTime(cycleStart.year - 1);
  }
}

/// Number of cycles in one season (month for day/week bins, year for
/// month/year bins). Used to normalise `mase`.
int cyclesPerSeason(ForecastGranularity granularity) {
  switch (granularity) {
    case ForecastGranularity.day:
    case ForecastGranularity.week:
      return 12;
    case ForecastGranularity.month:
    case ForecastGranularity.year:
      return 1;
  }
}

/// Start of the bin that precedes [binStart] at the same granularity, stepping
/// back by whole bins. May cross months/years: the seasonal-naive layer only
/// uses the returned value to locate "the same position one cycle earlier".
DateTime previousBinStart(ForecastGranularity granularity, DateTime binStart) {
  switch (granularity) {
    case ForecastGranularity.day:
      return addDays(binStart, -1);
    case ForecastGranularity.week:
      return addDays(binStart, -7);
    case ForecastGranularity.month:
      return DateTime(binStart.year, binStart.month - 1);
    case ForecastGranularity.year:
      return DateTime(binStart.year - 1);
  }
}

/// Start of the bin that contains [day], at the given granularity.
DateTime binStartOf(ForecastGranularity granularity, DateTime day) {
  switch (granularity) {
    case ForecastGranularity.day:
      return dayStart(day);
    case ForecastGranularity.week:
      return weekBinStart(day);
    case ForecastGranularity.month:
      return monthStart(day);
    case ForecastGranularity.year:
      return yearStart(day);
  }
}

/// End (exclusive) of the bin that contains [day].
///
/// Mirrors `getEndOfInterval()` in `statistics-utils.dart` for the same
/// granularities: for week bins the end is capped at the end of the month.
DateTime binEndOf(ForecastGranularity granularity, DateTime day) {
  switch (granularity) {
    case ForecastGranularity.day:
      return addDays(dayStart(day), 1);
    case ForecastGranularity.week:
      final start = weekBinStart(day);
      if (start.day == 29) {
        return nextMonthStart(start);
      }
      return addDays(start, 7);
    case ForecastGranularity.month:
      return nextMonthStart(day);
    case ForecastGranularity.year:
      return nextYearStart(day);
  }
}

/// Label of the bin, handy for debug output and benchmarks.
String binLabel(ForecastGranularity granularity, ForecastRange range) {
  String two(int v) => v.toString().padLeft(2, '0');
  switch (granularity) {
    case ForecastGranularity.day:
      return '${range.start.year}-${two(range.start.month)}-${two(range.start.day)}';
    case ForecastGranularity.week:
      return '${range.start.year}-${two(range.start.month)} '
          '${range.start.day}-${addDays(range.endExclusive, -1).day}';
    case ForecastGranularity.month:
      return '${range.start.year}-${two(range.start.month)}';
    case ForecastGranularity.year:
      return '${range.start.year}';
  }
}
