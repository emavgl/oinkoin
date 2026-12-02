// Accuracy benchmark for the statistics forecast engine.
//
// Runs the layered forecaster against a real Oinkoin backup and compares every
// layer with the current behaviour (future bins shown as zero) and with the
// method the engine selects on its own.
//
// Usage:
//   dart run tool/forecast_benchmark.dart <backup.json> [options]
//
// Options:
//   --view=month|year|week   only evaluate one chart view (repeatable)
//   --quick                  fewer origins
//   --verbose                print sample forecasts
//   --winsor=<0..1>          cap the daily amounts at this quantile (default 0.95)
//   --backtest=<n>           rolling-origin samples used for model selection
//   --half-life=<days>       half-life of the exponentially weighted rate
//
// The benchmark is deliberately out-of-sample: for every simulated "today" the
// engine only sees the records that existed up to that day, and the forecast is
// compared with what the user actually spent afterwards.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:piggybank/statistics/forecasting/forecasting.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

const _methods = <ForecastMethod>[
  ForecastMethod.recurringOnly,
  ForecastMethod.average,
  ForecastMethod.median,
  ForecastMethod.emaForecasting,
];

String _viewLabel(String view) => switch (view) {
      'month' => 'Month view  (weekly bins 1-7 ... 29-end)',
      'year' => 'Year view   (monthly bins)',
      'week' => 'Week view   (daily bins)',
      _ => view,
    };

class _Origin {
  final String view;
  final ForecastGranularity granularity;
  final DateTime from;
  final DateTime to;
  final DateTime now;

  const _Origin(this.view, this.granularity, this.from, this.to, this.now);

  @override
  String toString() => '$view ${_d(now)}';
}

class _Accumulator {
  int n = 0;
  double absSum = 0;
  double sqSum = 0;
  double biasSum = 0;
  double actualSum = 0;
  double mapeSum = 0;
  int mapeN = 0;

  /// Absolute errors, kept so the report can show the median and the 90th
  /// percentile: a mean is dominated by the two or three one-off purchases
  /// nobody can predict.
  final List<double> absErrors = [];

  void add(double forecast, double actual) {
    final error = forecast - actual;
    n++;
    absErrors.add(error.abs());
    absSum += error.abs();
    sqSum += error * error;
    biasSum += error;
    actualSum += actual.abs();
    if (actual.abs() > 1e-9) {
      mapeSum += (error / actual).abs();
      mapeN++;
    }
  }

  double get mae => n == 0 ? 0 : absSum / n;
  double get rmse => n == 0 ? 0 : math.sqrt(sqSum / n);
  double get medianAbsError => _quantile(absErrors, 0.5);
  double get p90AbsError => _quantile(absErrors, 0.9);

  static double _quantile(List<double> values, double q) {
    if (values.isEmpty) return 0;
    final sorted = List<double>.of(values)..sort();
    final pos = (sorted.length - 1) * q;
    final lower = pos.floor();
    final upper = pos.ceil();
    if (lower == upper) return sorted[lower];
    return sorted[lower] * (upper - pos) + sorted[upper] * (pos - lower);
  }
  double get bias => n == 0 ? 0 : biasSum / n;
  double get mape => mapeN == 0 ? 0 : mapeSum / mapeN;
  double get meanActual => n == 0 ? 0 : actualSum / n;
}

class _Results {
  final Map<String, Map<String, _Accumulator>> bins = {};
  final Map<String, Map<String, _Accumulator>> totals = {};
  final Map<String, int> selectedCounts = {};

  /// Per view: how often each fixed layer was the most accurate one on the
  /// projected total of that single simulated view. Answers "is there one
  /// layer that always wins, or does the winner change?".
  final Map<String, Map<String, int>> bestLayerCounts = {};

  _Accumulator bin(String view, String key) {
    final viewMap = bins.putIfAbsent(view, () => {});
    return viewMap.putIfAbsent(key, _Accumulator.new);
  }

  _Accumulator total(String view, String key) {
    final viewMap = totals.putIfAbsent(view, () => {});
    return viewMap.putIfAbsent(key, _Accumulator.new);
  }
}

String _d(DateTime d) => '${d.year}-${_2(d.month)}-${_2(d.day)}';
String _2(int v) => v.toString().padLeft(2, '0');

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('Usage: dart run tool/forecast_benchmark.dart <backup.json> '
        '[--view=month|year|week] [--quick] [--verbose] [--winsor=0.95] '
        '[--backtest=8] [--half-life=45]');
    exit(64);
  }

  final path = args.first;
  final verbose = args.contains('--verbose');
  final quick = args.contains('--quick');
  final views = args
      .where((a) => a.startsWith('--view='))
      .map((a) => a.substring('--view='.length))
      .toSet();
  final winsor = _doubleArg(args, '--winsor');
  final backtest = _intArg(args, '--backtest');
  final halfLife = _doubleArg(args, '--half-life');
  final pinSpec = args
      .where((a) => a.startsWith('--pin='))
      .map((a) => a.substring('--pin='.length))
      .expand((v) => v.split(','))
      .where((v) => v.trim().isNotEmpty)
      .toList();
  final fromYear = _intArg(args, '--from-year');
  final forcedName = args
      .where((a) => a.startsWith('--force='))
      .map((a) => a.substring('--force='.length))
      .where((v) => v.trim().isNotEmpty)
      .firstOrNull;
  final modelList = args
      .where((a) => a.startsWith('--models='))
      .map((a) => a.substring('--models='.length))
      .expand((v) => v.split(','))
      .map((v) => v.trim())
      .where((v) => v.isNotEmpty)
      .toSet();
  final toYear = _intArg(args, '--to-year');
  // --ema=cycleDecay,sameCycleFactor,maxCycles,maxRecentBins: builds the
  // analogue layer with explicit constants so they can be swept from the shell.
  final emaSpec = args
      .where((a) => a.startsWith('--ema='))
      .map((a) => a.substring('--ema='.length))
      .firstOrNull;
  // --avg=medianCycles,recencyDecay
  final avgSpec = args
      .where((a) => a.startsWith('--avg='))
      .map((a) => a.substring('--avg='.length))
      .firstOrNull;

  tzdata.initializeTimeZones();

  final file = File(path);
  if (!file.existsSync()) {
    stderr.writeln('Backup not found: $path');
    exit(66);
  }

  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final records = _loadExpenseRecords(data);
  _printDatasetSummary(records);

  var settings = ForecastSettings(
    winsorUpperQuantile: winsor ?? 0.95,
    backtestBins: backtest ?? 8,
    rateHalfLifeDays: halfLife ?? 45,
  );
  if (forcedName != null) {
    final forced =
        ForecastMethod.values.where((m) => m.name == forcedName.trim()).firstOrNull;
    if (forced == null) {
      stderr.writeln('Unknown method: $forcedName');
      exit(64);
    }
    settings = settings.copyWith(forcedMethod: forced);
  }
  // Only override the shipped default when the flag is given, so the benchmark
  // cannot silently drift from the app.
  if (pinSpec.isNotEmpty) {
    const granularities = {
      'day': ForecastGranularity.day,
      'week': ForecastGranularity.week,
      'month': ForecastGranularity.month,
      'year': ForecastGranularity.year,
    };
    final pinned = <ForecastGranularity, ForecastMethod>{};
    for (final spec in pinSpec) {
      final parts = spec.split(':');
      if (parts.length != 2) continue;
      final granularity = granularities[parts[0].trim()];
      final method = ForecastMethod.values
          .where((m) => m.name == parts[1].trim())
          .firstOrNull;
      if (granularity != null && method != null) pinned[granularity] = method;
    }
    settings = settings.copyWith(pinnedMethods: pinned);
  }

  stdout.writeln('Settings: winsor=${settings.winsorUpperQuantile}, '
      'backtestBins=${settings.backtestBins}, '
      'forced=${settings.forcedMethod?.name ?? 'auto'}, '
      'halfLife=${settings.rateHalfLifeDays}, '
      'trainWindow=${settings.trainWindowDays}d');

  final origins = <_Origin>[
    ..._monthViewOrigins(records, quick: quick),
    ..._yearViewOrigins(records, quick: quick),
    ..._weekViewOrigins(records, quick: quick),
  ]
      .where((o) => views.isEmpty || views.contains(o.view))
      .where((o) => fromYear == null || o.now.year >= fromYear)
      .where((o) => toYear == null || o.now.year <= toYear)
      .toList();

  if (origins.isEmpty) {
    stdout.writeln('No origins matched.');
    return;
  }

  stdout.writeln('\nEvaluating ${origins.length} simulated views '
      '(${_methods.length + 2} candidates each)...\n');

  final forecaster = SpendingForecaster(
    settings: settings,
    models: modelList.isEmpty ? null : _modelsByName(modelList,
            emaSpec: emaSpec, avgSpec: avgSpec),
  );
  stdout.writeln('Layers in the race: '
      '${(modelList.isEmpty ? SpendingForecaster.defaultModels().map((m) => m.method.name) : modelList).join(", ")}');
  final app = _Results();
  final cold = _Results();
  final stopwatch = Stopwatch()..start();
  var done = 0;

  for (final origin in origins) {
    done++;
    if (!quick && done % 40 == 0) {
      stdout.writeln('  ... $done/${origins.length} '
          '(${stopwatch.elapsed.inSeconds}s)');
    }

    for (final scenario in ['app', 'cold']) {
      final visible = _visibleRecords(records, origin, scenario: scenario);
      final history = records
          .where((r) => r.date.isBefore(origin.from))
          .toList(growable: false);
      final target = scenario == 'app' ? app : cold;

      final bundle = forecaster.forecastAll(
        records: visible,
        history: history,
        granularity: origin.granularity,
        from: origin.from,
        to: origin.to,
        now: origin.now,
      );
      final selected = bundle.selected;

      for (final bin in selected.bins) {
        if (!bin.isFuture && !bin.isPartial) continue;
        final actual = _actualFor(records, bin.start, bin.endExclusive);
        final actualExtra = math.max(0.0, actual - bin.observed);
        target.bin(origin.view, 'zero (current)').add(0, actualExtra);
        target.bin(origin.view, 'oracle').add(actualExtra, actualExtra);
      }

      _score(target, origin, 'selected', selected, records);
      _scoreTotals(target, origin, 'selected', selected, records);
      _scoreTotals(target, origin, 'zero (current)', null, records);
      _scoreTotals(target, origin, 'oracle', null, records, fixed: 1.0);

      final selectedName =
          selected.method?.name ?? selected.disabledReason?.name ?? 'none';
      target.selectedCounts[selectedName] =
          (target.selectedCounts[selectedName] ?? 0) + 1;

      final originErrors = <String, double>{};
      for (final method in _methods) {
        final result = bundle.byMethod[method];
        if (result == null) continue;
        _score(target, origin, method.name, result, records);
        originErrors[method.name] =
            _scoreTotals(target, origin, method.name, result, records);
      }
      if (originErrors.isNotEmpty) {
        final best = originErrors.entries
            .reduce((a, b) => a.value <= b.value ? a : b);
        final viewCounts =
            target.bestLayerCounts.putIfAbsent(origin.view, () => {});
        viewCounts[best.key] = (viewCounts[best.key] ?? 0) + 1;
      }

      if (verbose && done <= 2 && scenario == 'app') {
        _printSample(origin, selected, records);
      }
    }
  }

  stdout.writeln('\nDone in ${stopwatch.elapsed.inSeconds}s.');

  for (final scenario in ['app', 'cold']) {
    _printResults(scenario, scenario == 'app' ? app : cold);
  }
  _printRecommendation(app, cold);
}

double? _doubleArg(List<String> args, String name) {
  for (final a in args) {
    if (a.startsWith('$name=')) {
      return double.tryParse(a.substring(name.length + 1));
    }
  }
  return null;
}

int? _intArg(List<String> args, String name) {
  for (final a in args) {
    if (a.startsWith('$name=')) {
      return int.tryParse(a.substring(name.length + 1));
    }
  }
  return null;
}

List<VariableForecastModel> _modelsByName(Set<String> names,
    {String? emaSpec, String? avgSpec}) {
  final available = <String, VariableForecastModel Function()>{
    'recurring': RecurringOnlyModel.new,
    'average': AverageModel.new,
    'median': MedianModel.new,
    'emaForecasting': EmaForecastingModel.new,
  };
  final ema = _parseEma(emaSpec);
  final out = <VariableForecastModel>[];
  for (final name in names) {
    final factory = available[name];
    if (factory == null) {
      stderr.writeln('Unknown layer: $name');
      exit(64);
    }
    out.add(name == 'emaForecasting'
        ? ema
        : name == 'average'
            ? _parseAverage(avgSpec)
            : factory());
  }
  return out;
}

AverageModel _parseAverage(String? spec) {
  if (spec == null) return AverageModel();
  final parts = spec.split(',').map((p) => p.trim()).toList();
  double d(int i, double fallback) =>
      i < parts.length && parts[i].isNotEmpty ? double.parse(parts[i]) : fallback;
  return AverageModel(
    medianCycles: d(0, 12).round(),
    recencyDecay: d(1, 1.0),
  );
}

EmaForecastingModel _parseEma(String? spec) {
  if (spec == null) return EmaForecastingModel();
  final parts = spec.split(',').map((p) => p.trim()).toList();
  double d(int i, double fallback) =>
      i < parts.length && parts[i].isNotEmpty ? double.parse(parts[i]) : fallback;
  return EmaForecastingModel(
    cycleDecay: d(0, 0.6),
    sameCycleFactor: d(1, 0.5),
    maxCycles: d(2, 3).round(),
    maxRecentBins: d(3, 6).round(),
  );
}

// -----------------------------------------------------------------------------
// Data loading
// -----------------------------------------------------------------------------

List<ForecastRecord> _loadExpenseRecords(Map<String, dynamic> data) {
  final categories = <String, int>{};
  for (final raw in (data['categories'] as List)) {
    final map = raw as Map<String, dynamic>;
    final type = map['category_type'];
    if (type is int) categories[map['name'] as String] = type;
  }

  final out = <ForecastRecord>[];
  for (final raw in (data['records'] as List)) {
    final map = raw as Map<String, dynamic>;
    if (map['transfer_wallet_id'] != null) continue;

    final int? type = map['category_type'] is int
        ? map['category_type'] as int
        : categories[map['category_name']];
    if (type != 0) continue; // expenses only

    final value = (map['value'] as num?)?.toDouble() ?? 0;
    if (value == 0) continue;

    final millis = map['datetime'] as int;
    final zoneName = (map['timezone'] as String?) ?? 'UTC';
    final location = tz.getLocation(zoneName);
    final local = tz.TZDateTime.from(
      DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
      location,
    );

    out.add(ForecastRecord(
      DateTime(local.year, local.month, local.day),
      value,
      recurrenceId: map['recurrence_id'] as String?,
    ));
  }

  out.sort((a, b) => a.date.compareTo(b.date));
  return out;
}

void _printDatasetSummary(List<ForecastRecord> records) {
  if (records.isEmpty) {
    stdout.writeln('No expense records found.');
    return;
  }
  final first = records.first.date;
  final last = records.last.date;
  final days = last.difference(first).inDays + 1;
  final active = records.map((r) => r.date).toSet().length;
  final recurring = records.where((r) => r.isRecurring).length;
  final total = records.fold<double>(0, (a, r) => a + r.value.abs());

  stdout.writeln('Records:  ${records.length} expense movements, '
      '${total.toStringAsFixed(0)} total');
  stdout.writeln('Range:    ${_d(first)} .. ${_d(last)} '
      '(${(days / 365.25).toStringAsFixed(1)} years)');
  stdout.writeln('Spending: ${active} active days / $days '
      '(${(100 * (1 - active / days)).toStringAsFixed(0)}% of days empty), '
      '${(total / days).toStringAsFixed(1)} per day on average');
  stdout.writeln('Recurring movements: $recurring');
}

// -----------------------------------------------------------------------------
// Scenarios
// -----------------------------------------------------------------------------

List<_Origin> _monthViewOrigins(List<ForecastRecord> records,
    {required bool quick}) {
  final out = <_Origin>[];
  if (records.isEmpty) return out;
  final first = records.first.date;
  final last = records.last.date;

  final start = DateTime(first.year, first.month);
  final end = DateTime(last.year, last.month);
  final days = quick ? [15] : [7, 15, 22];

  var month = start;
  while (!month.isAfter(end)) {
    final monthEnd = DateTime(month.year, month.month + 1, 0);
    final from = DateTime(month.year, month.month, 1);
    for (final day in days) {
      if (day >= monthEnd.day) continue;
      final now = DateTime(month.year, month.month, day);
      if (now.isBefore(first) || now.isAfter(last)) continue;
      if (!records.any((r) => !r.date.isAfter(now))) continue;
      out.add(_Origin('month', ForecastGranularity.week, from, monthEnd, now));
    }
    month = DateTime(month.year, month.month + 1);
  }
  return out;
}

List<_Origin> _yearViewOrigins(List<ForecastRecord> records,
    {required bool quick}) {
  final out = <_Origin>[];
  if (records.isEmpty) return out;
  final first = records.first.date.year;
  final last = records.last.date.year;
  final months = quick ? [6] : [3, 6, 9];

  for (var year = first; year <= last; year++) {
    for (final month in months) {
      final now = DateTime(year, month, 15);
      final hasPast = records.any((r) => !r.date.isAfter(now));
      if (hasPast &&
          records.any((r) => r.date.year == year && r.date.month > month)) {
        out.add(_Origin(
          'year',
          ForecastGranularity.month,
          DateTime(year, 1, 1),
          DateTime(year, 12, 31),
          now,
        ));
      }
    }
  }
  return out;
}

List<_Origin> _weekViewOrigins(List<ForecastRecord> records,
    {required bool quick}) {
  final out = <_Origin>[];
  if (records.isEmpty) return out;
  final first = records.first.date;
  final last = records.last.date;

  // Align to Monday.
  var cursor =
      DateTime(first.year, first.month, first.day - (first.weekday - 1));

  final step = quick ? 4 : 1;
  var i = 0;
  while (cursor.isBefore(last)) {
    i++;
    if (i % step != 0) {
      cursor = DateTime(cursor.year, cursor.month, cursor.day + 7);
      continue;
    }
    final now = DateTime(cursor.year, cursor.month, cursor.day + 2);
    final sunday = DateTime(cursor.year, cursor.month, cursor.day + 6);
    if (now.isAfter(first) &&
        sunday.isBefore(last) &&
        records.any((r) => !r.date.isAfter(now))) {
      out.add(_Origin('week', ForecastGranularity.day, cursor, sunday, now));
    }
    cursor = DateTime(cursor.year, cursor.month, cursor.day + 7);
  }
  return out;
}

/// Records visible to the chart at [origin.now].
///
/// * `cold`: only what is in the database, so recurring movements must be
///   inferred from history.
/// * `app`:  additionally the future recurring movements the app generates
///   (`isFutureRecord`), which the engine must not double count.
List<ForecastRecord> _visibleRecords(
  List<ForecastRecord> records,
  _Origin origin, {
  required String scenario,
}) {
  final visible = records
      .where((r) => !r.date.isBefore(origin.from) && !r.date.isAfter(origin.to))
      .where((r) => !r.date.isAfter(origin.now))
      .toList(growable: true);

  if (scenario == 'app') {
    final horizonEnd = DateTime(
        origin.to.year, origin.to.month, origin.to.day + 1);
    final past = records.where((r) => !r.date.isAfter(origin.now)).toList();
    final byPattern = <String, List<ForecastRecord>>{};
    for (final r in past) {
      final id = r.recurrenceId;
      if (id == null) continue;
      byPattern.putIfAbsent(id, () => []).add(r);
    }
    for (final entry in byPattern.entries) {
      final projection = RecurringProjector.build(
        entry.value,
        origin.now,
        horizonEnd,
        -1.0,
      );
      projection.occurrences.forEach((day, amount) {
        final date = dateFromDayNumber(day);
        if (date.isBefore(origin.from) || date.isAfter(origin.to)) return;
        visible.add(ForecastRecord(date, -amount, recurrenceId: entry.key));
      });
    }
  }

  return visible;
}

// -----------------------------------------------------------------------------
// Scoring
// -----------------------------------------------------------------------------

double _actualFor(
    List<ForecastRecord> records, DateTime start, DateTime endExclusive) {
  var sum = 0.0;
  for (final r in records) {
    if (r.date.isBefore(start) || !r.date.isBefore(endExclusive)) continue;
    sum += r.value.abs();
  }
  return sum;
}

void _score(
  _Results target,
  _Origin origin,
  String key,
  ForecastResult result,
  List<ForecastRecord> records,
) {
  for (final bin in result.bins) {
    if (!bin.isFuture && !bin.isPartial) continue;
    final actual = _actualFor(records, bin.start, bin.endExclusive);
    final actualExtra = math.max(0.0, actual - bin.observed);
    target.bin(origin.view, key).add(bin.forecast, actualExtra);
  }
}

/// Returns the absolute error of the projected total for this view.
double _scoreTotals(
  _Results target,
  _Origin origin,
  String key,
  ForecastResult? result,
  List<ForecastRecord> records, {
  double? fixed,
}) {
  var actual = 0.0;
  final ranges = enumerateBins(
      origin.granularity, origin.from, _dayAfter(origin.to));
  for (final bin in ranges) {
    actual += _actualFor(records, bin.start, bin.endExclusive);
  }

  final double predicted;
  if (fixed != null) {
    target.total(origin.view, key).add(actual * fixed, actual);
    return (actual * fixed - actual).abs();
  }
  if (result != null) {
    predicted = result.projectedTotal;
  } else {
    predicted = records
        .where((r) => !r.date.isAfter(origin.now))
        .where((r) =>
            !r.date.isBefore(origin.from) && !r.date.isAfter(origin.to))
        .fold<double>(0, (acc, r) => acc + r.value.abs());
  }

  target.total(origin.view, key).add(predicted, actual);
  return (predicted - actual).abs();
}

DateTime _dayAfter(DateTime d) => DateTime(d.year, d.month, d.day + 1);

// -----------------------------------------------------------------------------
// Reporting
// -----------------------------------------------------------------------------

void _printResults(String scenario, _Results results) {
  final title = switch (scenario) {
    'app' => 'scenario "app": future recurring movements already generated',
    'cold' => 'scenario "cold": recurring movements inferred from history',
    _ => scenario,
  };

  stdout.writeln('\n${'=' * 92}');
  stdout.writeln(title);
  stdout.writeln('=' * 92);

  for (final view in ['month', 'year', 'week']) {
    final binRows = results.bins[view];
    if (binRows == null || binRows.isEmpty) continue;

    final oracle = binRows['oracle'];
    final scale = oracle != null && oracle.n > 0 ? oracle.meanActual : 1.0;

    stdout.writeln('\n${_viewLabel(view)}   '
        '(mean amount to forecast: ${scale.toStringAsFixed(0)})');
    stdout.writeln(
        '${'candidate'.padRight(18)} ${'n'.padLeft(6)} ${'MedAE'.padLeft(9)} '
        '${'P90AE'.padLeft(9)} ${'MAE'.padLeft(9)} ${'bias'.padLeft(9)} '
        '${'relMAE'.padLeft(8)}');

    for (final key in binRows.keys) {
      if (key == 'oracle') continue;
      final a = binRows[key]!;
      if (a.n == 0) continue;
      final rel = scale > 0 ? a.mae / scale : 0;
      stdout.writeln(
          '${key.padRight(18)} ${a.n.toString().padLeft(6)} '
          '${a.medianAbsError.toStringAsFixed(1).padLeft(9)} '
          '${a.p90AbsError.toStringAsFixed(1).padLeft(9)} '
          '${a.mae.toStringAsFixed(1).padLeft(9)} '
          '${a.bias.toStringAsFixed(1).padLeft(9)} '
          '${(rel * 100).toStringAsFixed(1).padLeft(7)}%');
    }

    final totals = results.totals[view];
    if (totals != null) {
      final totalOracle = totals['oracle'];
      final totalScale =
          totalOracle != null && totalOracle.n > 0 ? totalOracle.meanActual : 1.0;
      stdout.writeln('\n  projected total of the range '
          '(actual average ${totalScale.toStringAsFixed(0)}):');
      stdout.writeln('  ${'candidate'.padRight(18)} ${'MedAE'.padLeft(9)} '
          '${'MAE'.padLeft(9)} ${'bias'.padLeft(9)} ${'relMAE'.padLeft(8)}');
      for (final key in totals.keys) {
        if (key == 'oracle') continue;
        final a = totals[key]!;
        if (a.n == 0) continue;
        stdout.writeln('  ${key.padRight(18)} '
            '${a.medianAbsError.toStringAsFixed(0).padLeft(9)} '
            '${a.mae.toStringAsFixed(0).padLeft(9)} '
            '${a.bias.toStringAsFixed(0).padLeft(9)} '
            '${((a.mae / totalScale) * 100).toStringAsFixed(1).padLeft(7)}%');
      }
    }
  }

  for (final view in ['month', 'year', 'week']) {
    final counts = results.bestLayerCounts[view];
    if (counts == null || counts.isEmpty) continue;
    final total = counts.values.reduce((a, b) => a + b);
    final ranked = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    stdout.writeln('  best layer per single view - ${_viewLabel(view).split('  ').first}: '
        '${ranked.map((e) => '${e.key} ${(100 * e.value / total).toStringAsFixed(0)}%').join(', ')}');
  }

  if (results.selectedCounts.isNotEmpty) {
    final counts = results.selectedCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    stdout.writeln('\nmodel chosen by the engine: '
        '${counts.map((e) => '${e.key}=${e.value}').join(', ')}');
  }
}

void _printSample(
    _Origin origin, ForecastResult result, List<ForecastRecord> records) {
  stdout.writeln('\nSample: $origin  method=${result.method?.name}');
  for (final bin in result.bins) {
    final actual = _actualFor(records, bin.start, bin.endExclusive);
    final marker = (bin.isFuture || bin.isPartial) ? '*' : ' ';
    stdout.writeln(' $marker ${_d(bin.start)} '
        'obs=${bin.observed.toStringAsFixed(0).padLeft(6)} '
        'fc=${bin.forecast.toStringAsFixed(0).padLeft(6)} '
        'actual=${actual.toStringAsFixed(0).padLeft(6)} '
        '(rec ${bin.knownForecast.toStringAsFixed(0)}, '
        'var ${bin.variableForecast.toStringAsFixed(0)}, '
        'range ${bin.low.toStringAsFixed(0)}..${bin.high.toStringAsFixed(0)})');
  }
}

void _printRecommendation(_Results app, _Results cold) {
  stdout.writeln('\n${'=' * 92}');
  stdout.writeln('Headline');
  stdout.writeln('=' * 92);

  for (final entry in {'app': app, 'cold': cold}.entries) {
    final results = entry.value;
    stdout.writeln('\n${entry.key}:');
    for (final view in ['month', 'year', 'week']) {
      final rows = results.bins[view];
      if (rows == null) continue;
      final zero = rows['zero (current)'];
      final selected = rows['selected'];
      if (zero == null || selected == null || zero.n == 0) continue;
      final improvement =
          zero.mae > 0 ? (1 - selected.mae / zero.mae) * 100 : 0.0;

      // A layer that was only applicable on a handful of origins (e.g. the
      // recurring-only null model before the user had any variable history)
      // must not win the ranking on a technicality.
      final maxN = rows.values.fold<int>(0, (a, b) => b.n > a ? b.n : a);
      final ranked = rows.entries
          .where((e) =>
              !e.key.startsWith('(') &&
              e.key != 'zero (current)' &&
              e.key != 'oracle' &&
              e.value.n >= maxN * 0.5)
          .toList()
        ..sort((a, b) => a.value.mae.compareTo(b.value.mae));
      final best = ranked.isEmpty
          ? '-'
          : '${ranked.first.key} (${ranked.first.value.mae.toStringAsFixed(0)})';

      stdout.writeln('  ${_viewLabel(view).split('  ').first.padRight(11)} '
          'zero=${zero.mae.toStringAsFixed(0).padLeft(6)}  '
          'engine=${selected.mae.toStringAsFixed(0).padLeft(6)}  '
          '(${improvement >= 0 ? '-' : '+'}'
          '${improvement.abs().toStringAsFixed(0)}% error)  best layer: $best');
    }
  }
}
