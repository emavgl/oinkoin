import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/i18n.dart';

void main() {
  test('week bin titles describe the month week, not the calendar week', () {
    // December 2026 starts on a Tuesday: the calendar week would be
    // "30 November - 6 December", but the chart's first bin is 1-7 December.
    expect(getMonthWeekStr(DateTime(2026, 12, 1)), contains('1'));
    expect(getMonthWeekStr(DateTime(2026, 12, 1)), isNot(contains('30')));
    expect(getMonthWeekStr(DateTime(2026, 12, 8)), isNot(contains('13 Decem')));
    // The tail bin ends at the last day of the month, not on day 35.
    expect(getMonthWeekStr(DateTime(2026, 12, 29)), isNot(contains('4 Jan')));
  });
}
