import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/accounting-calendar.dart';

void main() {
  test('one exception changes the two adjacent months across New Year', () {
    final calendar = AccountingCalendar(23, ['2026-12-15']);
    final examples = [
      (DateTime(2026, 11), DateTime(2026, 10, 23), DateTime(2026, 11, 22)),
      (DateTime(2026, 12), DateTime(2026, 11, 23), DateTime(2026, 12, 14)),
      (DateTime(2027, 1), DateTime(2026, 12, 15), DateTime(2027, 1, 22)),
      (DateTime(2027, 2), DateTime(2027, 1, 23), DateTime(2027, 2, 22)),
      (DateTime(2027, 3), DateTime(2027, 2, 23), DateTime(2027, 3, 22)),
    ];

    for (final (label, start, end) in examples) {
      final startMonth = calendar.startMonthForLabel(label);
      final inclusiveEnd = DateTime(end.year, end.month, end.day, 23, 59, 59);
      expect(calendar.labelFor(startMonth), label);
      expect(calendar.periodStartingIn(startMonth), [start, inclusiveEnd]);
      expect(calendar.periodContaining(start), [start, inclusiveEnd]);
      expect(calendar.periodContaining(inclusiveEnd), [start, inclusiveEnd]);
    }
  });

  test('supports consecutive exceptions, earlier and later boundaries', () {
    final calendar = AccountingCalendar(23, ['2028-04-04', '2028-05-30']);
    expect(calendar.periodContaining(DateTime(2028, 5, 29)), [
      DateTime(2028, 4, 4),
      DateTime(2028, 5, 29, 23, 59, 59),
    ]);
    expect(calendar.periodContaining(DateTime(2028, 5, 30)), [
      DateTime(2028, 5, 30),
      DateTime(2028, 6, 22, 23, 59, 59),
    ]);
  });

  test('a clamped default starts the period on the last day of February', () {
    final calendar = AccountingCalendar(31);
    expect(calendar.periodContaining(DateTime(2028, 2, 29)), [
      DateTime(2028, 2, 29),
      DateTime(2028, 3, 30, 23, 59, 59),
    ]);
  });
}
