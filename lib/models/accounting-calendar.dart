/// Monthly accounting periods share a single boundary between neighboring
/// periods. An exception replaces the boundary in one calendar month.
class AccountingCalendar {
  final int startDay;
  final Map<int, DateTime> _exceptions;

  AccountingCalendar(this.startDay, [Iterable<String> exceptions = const []])
    : _exceptions = _parseExceptions(exceptions);

  static int monthKey(DateTime date) => date.year * 100 + date.month;

  static Map<int, DateTime> _parseExceptions(Iterable<String> values) {
    final dates = <int, DateTime>{};
    for (final value in values) {
      final date = DateTime.tryParse(value);
      if (date != null &&
          date.year >= 1 &&
          date.year <= 9999 &&
          encodeException(date) == value) {
        dates[monthKey(date)] = date;
      }
    }
    return dates;
  }

  static String encodeException(DateTime date) => DateTime(
    date.year,
    date.month,
    date.day,
  ).toIso8601String().split('T').first;

  static bool validExceptions(Object value) =>
      value is List &&
      value.every((item) => item is String) &&
      _parseExceptions(value.cast<String>()).length == value.length;

  List<DateTime> get exceptions => _exceptions.values.toList()..sort();

  DateTime startOf(DateTime month) =>
      _exceptions[monthKey(month)] ??
      DateTime(
        month.year,
        month.month,
        startDay.clamp(1, DateTime(month.year, month.month + 1, 0).day),
      );

  DateTime startMonthContaining(DateTime date) {
    final month = DateTime(date.year, date.month);
    final start = startOf(month);
    return date.day < start.day ? DateTime(date.year, date.month - 1) : month;
  }

  /// Shifted periods are named for the month in which they normally end.
  DateTime labelFor(DateTime startMonth) =>
      DateTime(startMonth.year, startMonth.month + (startDay > 1 ? 1 : 0));

  DateTime startMonthForLabel(DateTime label) =>
      DateTime(label.year, label.month - (startDay > 1 ? 1 : 0));

  /// The app's inclusive bounds for the period starting in [month].
  List<DateTime> periodStartingIn(DateTime month) {
    final next = startOf(DateTime(month.year, month.month + 1));
    return [startOf(month), next.subtract(const Duration(seconds: 1))];
  }

  List<DateTime> periodContaining(DateTime date) =>
      periodStartingIn(startMonthContaining(date));
}
