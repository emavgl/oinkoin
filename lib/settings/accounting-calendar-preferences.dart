import '../models/accounting-calendar.dart';
import '../services/service-config.dart';
import 'constants/preferences-keys.dart';
import 'preferences-utils.dart';

int getHomepageRecordsMonthStartDay() {
  final prefs = ServiceConfig.sharedPreferences;
  return prefs == null
      ? 1
      : PreferencesUtils.getOrDefault<int>(
          prefs,
          PreferencesKeys.homepageRecordsMonthStartDay,
        )!;
}

AccountingCalendar getAccountingCalendar({int? startDay}) {
  final prefs = ServiceConfig.sharedPreferences;
  final exceptions = prefs == null
      ? const <String>[]
      : PreferencesUtils.getOrDefault<List<String>>(
          prefs,
          PreferencesKeys.accountingMonthExceptions,
        )!;
  return AccountingCalendar(
    startDay ?? getHomepageRecordsMonthStartDay(),
    exceptions,
  );
}
