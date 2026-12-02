// Micro-benchmark for the forecast engine: the cost of one chart refresh.
//
// Usage: dart run tool/forecast_perf.dart <backup.json>

import 'dart:convert';
import 'dart:io';
import 'package:piggybank/statistics/forecasting/forecasting.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main(List<String> args) {
  tzdata.initializeTimeZones();
  final data = jsonDecode(File(args.first).readAsStringSync()) as Map<String, dynamic>;
  final cats = <String, int>{};
  for (final c in data['categories'] as List) {
    final m = c as Map<String, dynamic>;
    if (m['category_type'] is int) cats[m['name'] as String] = m['category_type'] as int;
  }
  final records = <ForecastRecord>[];
  var latest = DateTime(2000);
  for (final raw in data['records'] as List) {
    final m = raw as Map<String, dynamic>;
    if (m['transfer_wallet_id'] != null) continue;
    final type = m['category_type'] is int ? m['category_type'] as int : cats[m['category_name']];
    if (type != 0) continue;
    final v = (m['value'] as num?)?.toDouble() ?? 0;
    if (v == 0) continue;
    final loc = tz.getLocation((m['timezone'] as String?) ?? 'UTC');
    final local = tz.TZDateTime.from(DateTime.fromMillisecondsSinceEpoch(m['datetime'] as int, isUtc: true), loc);
    final d = DateTime(local.year, local.month, local.day);
    records.add(ForecastRecord(d, v, recurrenceId: m['recurrence_id'] as String?));
    if (d.isAfter(latest)) latest = d;
  }
  // One year of history, like the app passes.
  final from = DateTime(latest.year - 1, latest.month, latest.day);
  final history = records.where((r) => !r.date.isBefore(from)).toList();
  final visible = records.where((r) => !r.date.isBefore(DateTime(latest.year, latest.month))).toList();
  final now = DateTime(latest.year, latest.month, 15);
  final f = SpendingForecaster();
  const n = 300;
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    f.forecast(records: visible, history: history, granularity: ForecastGranularity.week,
        from: DateTime(latest.year, latest.month, 1),
        to: DateTime(latest.year, latest.month + 1, 0), now: now);
  }
  sw.stop();
  print('${records.length} record, ${history.length} di storico: '
      '${(sw.elapsedMicroseconds / n / 1000).toStringAsFixed(2)} ms per previsione');
}
