// Reproduces the app's inputs for one statistics view, so a wrong number can be
// explained instead of guessed.
//
// Usage: dart run tool/forecast_repro.dart <backup.json> [year|month|week]
import 'dart:convert';
import 'dart:io';

import 'package:piggybank/statistics/forecasting/forecasting.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

String d(DateTime x) => '${x.year}-${x.month.toString().padLeft(2, '0')}-'
    '${x.day.toString().padLeft(2, '0')}';

void main(List<String> args) {
  tzdata.initializeTimeZones();
  final data = jsonDecode(File(args.first).readAsStringSync()) as Map<String, dynamic>;
  final view = args.length > 1 ? args[1] : 'year';
  final kind = args.length > 2 ? args[2] : 'expense'; // expense | income
  // What the app actually passes today: every record, regardless of type.
  final mixedHistory = args.length > 3 && args[3] == 'mixed';
  final forcedName = args.length > 4 ? args[4] : null;
  final forced = forcedName == null || forcedName == 'auto'
      ? null
      : ForecastMethod.values.where((m) => m.name == forcedName).firstOrNull;
  final ofKind = <ForecastRecord>[];
  final every = <ForecastRecord>[];

  final cats = <String, int>{};
  for (final c in data['categories'] as List) {
    final m = c as Map<String, dynamic>;
    if (m['category_type'] is int) cats[m['name'] as String] = m['category_type'] as int;
  }
  for (final raw in data['records'] as List) {
    final m = raw as Map<String, dynamic>;
    if (m['transfer_wallet_id'] != null) continue;
    final type = m['category_type'] is int ? m['category_type'] as int : cats[m['category_name']];
    final wanted = kind == 'income' ? 1 : 0;
    final v = (m['value'] as num?)?.toDouble() ?? 0;
    if (v == 0) continue;
    final loc = tz.getLocation((m['timezone'] as String?) ?? 'UTC');
    final local = tz.TZDateTime.from(
        DateTime.fromMillisecondsSinceEpoch(m['datetime'] as int, isUtc: true), loc);
    final rec = ForecastRecord(DateTime(local.year, local.month, local.day), v,
        recurrenceId: m['recurrence_id'] as String?);
    every.add(rec);
    if (type == wanted) ofKind.add(rec);
  }
  ofKind.sort((a, b) => a.date.compareTo(b.date));
  every.sort((a, b) => a.date.compareTo(b.date));
  final historyPool = mixedHistory ? every : ofKind;

  final now = DateTime(2026, 12, 2); // the device "today" of the backup
  final from = view == 'year'
      ? DateTime(2026, 1, 1)
      : view == 'month'
          ? DateTime(2026, 12, 1)
          : DateTime(2026, 11, 30);
  final to = view == 'year'
      ? DateTime(2026, 12, 31, 23, 59)
      : view == 'month'
          ? DateTime(2026, 12, 31, 23, 59)
          : DateTime(2026, 12, 6, 23, 59);
  final granularity = view == 'year'
      ? ForecastGranularity.month
      : view == 'month'
          ? ForecastGranularity.week
          : ForecastGranularity.day;

  // Exactly what tab_records_controller does: visible range + 365 days.
  final visible = ofKind
      .where((r) => !r.date.isBefore(from) && !r.date.isAfter(to))
      .toList();
  final history = historyPool
      .where((r) => r.date.isBefore(from) &&
          !r.date.isBefore(DateTime(from.year - 1, from.month, from.day)))
      .toList();

  print('kind=$kind  view=$view  visible=${visible.length} record  '
      'history=${history.length} record  '
      '(${history.isEmpty ? '-' : d(history.first.date)} .. '
      '${history.isEmpty ? '-' : d(history.last.date)})');

  final settings = forced == null
      ? const ForecastSettings()
      : const ForecastSettings().copyWith(forcedMethod: forced);
  final result = SpendingForecaster(settings: settings).forecast(
    records: visible,
    history: history,
    granularity: granularity,
    from: from,
    to: to,
    now: now,
  );

  print('method=${result.method?.name} bins=${result.bins.length}');
  for (final b in result.bins) {
    print('  ${d(b.start).padRight(11)} '
        'obs=${b.observed.toStringAsFixed(0).padLeft(7)} '
        'fc=${b.forecast.toStringAsFixed(0).padLeft(7)} '
        'tot=${b.total.toStringAsFixed(0).padLeft(7)} '
        'rec=${b.recurringForecast.toStringAsFixed(0).padLeft(5)} '
        'var=${b.variableForecast.toStringAsFixed(0).padLeft(7)} '
        '${b.isPartial ? '(in corso)' : b.isFuture ? '(futuro)' : ''}');
  }
  print('projected total=${result.projectedTotal.toStringAsFixed(0)} '
      '(${result.projectedTotalLow.toStringAsFixed(0)} - '
      '${result.projectedTotalHigh.toStringAsFixed(0)})');
}
