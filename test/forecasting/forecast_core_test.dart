import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/statistics/forecasting/forecasting.dart';

/// A synthetic user: [perDay] of variable spending every day plus a monthly
/// [rent] on the 1st, from [start] to [end].
List<ForecastRecord> syntheticRecords({
  required DateTime start,
  required DateTime end,
  double perDay = 10,
  double rent = 600,
  bool withVariable = true,
}) {
  final records = <ForecastRecord>[];
  var day = DateTime(start.year, start.month, start.day);
  final last = DateTime(end.year, end.month, end.day);
  while (!day.isAfter(last)) {
    if (withVariable && perDay != 0) {
      records.add(ForecastRecord(day, -perDay));
    }
    if (rent != 0 && day.day == 1) {
      records.add(ForecastRecord(day, -rent, recurrenceId: 'rent'));
    }
    day = DateTime(day.year, day.month, day.day + 1);
  }
  return records;
}

void main() {
  group('date helpers', () {
    test('dayNumber round-trips through dateFromDayNumber', () {
      for (final date in [
        DateTime(1970, 1, 1),
        DateTime(2000, 2, 29),
        DateTime(2024, 2, 29),
        DateTime(2026, 12, 31),
        DateTime(1969, 12, 31),
      ]) {
        expect(dateFromDayNumber(dayNumber(date)), date);
      }
    });

    test('weekdayOfDayNumber matches DateTime.weekday', () {
      var day = DateTime(2024, 1, 1);
      for (var i = 0; i < 400; i++) {
        expect(weekdayOfDayNumber(dayNumber(day)), day.weekday,
            reason: 'for $day');
        day = DateTime(day.year, day.month, day.day + 1);
      }
    });

    test('week bins follow the 1-7 / 8-14 / ... / 29-end layout', () {
      expect(weekBinStart(DateTime(2026, 3, 1)), DateTime(2026, 3, 1));
      expect(weekBinStart(DateTime(2026, 3, 7)), DateTime(2026, 3, 1));
      expect(weekBinStart(DateTime(2026, 3, 8)), DateTime(2026, 3, 8));
      expect(weekBinStart(DateTime(2026, 3, 28)), DateTime(2026, 3, 22));
      expect(weekBinStart(DateTime(2026, 3, 29)), DateTime(2026, 3, 29));
    });
  });

  group('bin enumeration', () {
    test('enumerates the five week bins of a 31 day month', () {
      final bins = enumerateBins(
          ForecastGranularity.week, DateTime(2026, 3, 1), DateTime(2026, 4, 1));
      expect(bins.map((b) => b.days).toList(), [7, 7, 7, 7, 3]);
      expect(bins.first.start, DateTime(2026, 3, 1));
      expect(bins.last.endExclusive, DateTime(2026, 4, 1));
    });

    test('enumerates four week bins in February', () {
      final bins = enumerateBins(
          ForecastGranularity.week, DateTime(2026, 2, 1), DateTime(2026, 3, 1));
      expect(bins.map((b) => b.days).toList(), [7, 7, 7, 7]);
    });

    test('leap February gets a one-day 29-end bin', () {
      final bins = enumerateBins(
          ForecastGranularity.week, DateTime(2024, 2, 1), DateTime(2024, 3, 1));
      expect(bins.map((b) => b.days).toList(), [7, 7, 7, 7, 1]);
    });

    test('weekly bins never merge across months', () {
      final bins = enumerateBins(
          ForecastGranularity.week, DateTime(2026, 1, 20), DateTime(2026, 3, 5));
      for (var i = 1; i < bins.length; i++) {
        expect(bins[i].start.month,
            anyOf(bins[i - 1].start.month, bins[i - 1].start.month + 1));
      }
      expect(bins.where((b) => b.start.month == 2).length, 4);
    });
  });

  group('recurring projector', () {
    test('projects a monthly pattern on the same day of month', () {
      final records = [
        ForecastRecord(DateTime(2024, 11, 15), -50, recurrenceId: 'p'),
        ForecastRecord(DateTime(2024, 12, 15), -50, recurrenceId: 'p'),
        ForecastRecord(DateTime(2025, 1, 15), -50, recurrenceId: 'p'),
      ];
      final projection = RecurringProjector.build(
        records,
        DateTime(2025, 1, 20),
        DateTime(2025, 5, 1),
        -1.0,
      );
      expect(projection.occurrences[dayNumber(DateTime(2025, 2, 15))], 50);
      expect(projection.occurrences[dayNumber(DateTime(2025, 3, 15))], 50);
      expect(projection.occurrences[dayNumber(DateTime(2025, 4, 15))], 50);
    });

    test('clamps the day of month at the end of February', () {
      final records = [
        ForecastRecord(DateTime(2024, 11, 30), -10, recurrenceId: 'p'),
        ForecastRecord(DateTime(2024, 12, 30), -10, recurrenceId: 'p'),
        ForecastRecord(DateTime(2025, 1, 30), -10, recurrenceId: 'p'),
      ];
      final projection = RecurringProjector.build(
        records,
        DateTime(2025, 2, 1),
        DateTime(2025, 3, 5),
        -1.0,
      );
      expect(projection.occurrences.containsKey(dayNumber(DateTime(2025, 2, 28))),
          isTrue);
      expect(projection.occurrences.containsKey(dayNumber(DateTime(2025, 2, 30))),
          isFalse);
    });

    test('does not project a pattern that stopped more than two periods ago',
        () {
      final records = [
        ForecastRecord(DateTime(2024, 1, 10), -10, recurrenceId: 'p'),
        ForecastRecord(DateTime(2024, 2, 10), -10, recurrenceId: 'p'),
        ForecastRecord(DateTime(2024, 3, 10), -10, recurrenceId: 'p'),
      ];
      final projection = RecurringProjector.build(
        records,
        DateTime(2024, 9, 1),
        DateTime(2024, 12, 1),
        -1.0,
      );
      expect(projection.isEmpty, isTrue);
    });

    test('does not duplicate occurrences already provided as future records',
        () {
      final records = [
        ForecastRecord(DateTime(2025, 1, 10), -10, recurrenceId: 'p'),
        ForecastRecord(DateTime(2025, 2, 10), -10, recurrenceId: 'p'),
        ForecastRecord(DateTime(2025, 3, 10), -10, recurrenceId: 'p'),
      ];
      final projection = RecurringProjector.build(
        records,
        DateTime(2025, 3, 15),
        DateTime(2025, 5, 1),
        -1.0,
      );
      expect(projection.occurrences[dayNumber(DateTime(2025, 4, 10))], 10);
    });

    test('a single occurrence gives no period to project', () {
      final records = [
        ForecastRecord(DateTime(2025, 1, 10), -10, recurrenceId: 'p'),
      ];
      final projection = RecurringProjector.build(
        records,
        DateTime(2025, 1, 15),
        DateTime(2025, 5, 1),
        -1.0,
      );
      expect(projection.isEmpty, isTrue);
    });
  });

  group('sign detection', () {
    test('expenses only', () {
      expect(
          determineSign([
            ForecastRecord(DateTime(2026, 1, 1), -10),
            ForecastRecord(DateTime(2026, 1, 2), -20),
          ]),
          SignResolution.negative);
    });

    test('a couple of refunds do not make the series mixed', () {
      final records = [
        for (var i = 0; i < 20; i++)
          ForecastRecord(DateTime(2026, 1, 1 + i), -10),
        ForecastRecord(DateTime(2026, 1, 25), 5),
      ];
      expect(determineSign(records), SignResolution.negative);
    });

    test('a genuinely mixed series is refused', () {
      final records = [
        for (var i = 0; i < 5; i++) ForecastRecord(DateTime(2026, 1, 1 + i), -10),
        for (var i = 0; i < 5; i++) ForecastRecord(DateTime(2026, 1, 10 + i), 10),
      ];
      expect(determineSign(records), SignResolution.mixed);
    });
  });
}
