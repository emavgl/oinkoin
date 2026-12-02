// Robustness probe for the pinned-model policy.
//
// The engine uses one fixed model per interval (average on weekly bins,
// EmaForecasting on monthly bins), derived from a single real history. This
// script runs the same engine on synthetic users with different behaviours and
// prints which layer is actually best for each of them.
//
// It shows that the pin does NOT generalise: a user whose spending is
// concentrated in the first days of the month is estimated 759 EUR off on the
// monthly view by the pinned average, where EmaForecasting is exact; a user
// whose spending grows over the years is 3980 EUR off on the yearly view by the
// pinned EmaForecasting, where the average is 1643.
//
// Usage: dart run tool/forecast_personas.dart
import 'package:piggybank/statistics/forecasting/forecasting.dart';

class Persona {
  final String name;
  final double Function(DateTime day) daily;
  Persona(this.name, this.daily);

  List<ForecastRecord> records(DateTime from, DateTime to) {
    final out = <ForecastRecord>[];
    var d = DateTime(from.year, from.month, from.day);
    while (!d.isAfter(to)) {
      final v = daily(d);
      if (v > 0) out.add(ForecastRecord(d, -v));
      if (d.day == 1) out.add(ForecastRecord(d, -600, recurrenceId: 'rent'));
      d = DateTime(d.year, d.month, d.day + 1);
    }
    return out;
  }
}

void main(List<String> args) {
  // --ema=cycleDecay,sameCycleFactor,maxCycles,maxRecentBins
  final emaSpec = args
      .where((a) => a.startsWith('--ema='))
      .map((a) => a.substring('--ema='.length))
      .firstOrNull;
  final ema = _parseEma(emaSpec);
  final models = <VariableForecastModel>[
    RecurringOnlyModel(),
    AverageModel(),
    MedianModel(),
    ema,
  ];

  final personas = <Persona>[
    Persona('piatto      ', (d) => 60),
    Persona('stagionale  ', (d) {
      const f = [1.0, 0.9, 1.0, 1.0, 1.1, 1.2, 1.0, 0.4, 1.0, 1.1, 1.2, 3.0];
      return 60 * f[d.month - 1];
    }),
    Persona('weekend     ', (d) => d.weekday >= 6 ? 250 : 10),
    Persona('inizio mese ', (d) => d.day <= 5 ? 300 : 20),
    Persona('sparso      ', (d) => d.day % 10 == 0 ? 80 : 0),
    Persona('crescente   ', (d) {
      final years = (d.year - 2020) + d.month / 12;
      return 40 + 20 * years;
    }),
  ];

  const methods = [
    ForecastMethod.average,
    ForecastMethod.median,
    ForecastMethod.emaForecasting,
  ];

  print('${'persona'.padRight(14)} ${'vista'.padRight(7)} migliori (mediana errore sul totale)');
  for (final p in personas) {
    final all = p.records(DateTime(2020, 1, 1), DateTime(2026, 11, 30));
    for (final spec in [
      ('mese', ForecastGranularity.week),
      ('anno', ForecastGranularity.month),
    ]) {
      final (label, gran) = spec;
      final errs = <ForecastMethod, List<double>>{for (final m in methods) m: []};
      for (var y = 2021; y <= 2025; y++) {
        for (var mth = 2; mth <= 10; mth++) {
          if (label == 'anno' && mth != 6) continue;
          final now = DateTime(y, mth, 15);
          final from = label == 'mese' ? DateTime(y, mth, 1) : DateTime(y, 1, 1);
          final to = label == 'mese'
              ? DateTime(y, mth + 1, 0)
              : DateTime(y, 12, 31);
          final visible = all
              .where((r) => !r.date.isBefore(from) && !r.date.isAfter(to))
              .where((r) => !r.date.isAfter(now))
              .toList();
          final history = all.where((r) => r.date.isBefore(from)).toList();
          if (visible.isEmpty) continue;
          final bundle = SpendingForecaster(models: models).forecastAll(
            records: visible, history: history, granularity: gran,
            from: from, to: to, now: now,
          );
          var actual = 0.0;
          for (final b in enumerateBins(gran, from, DateTime(to.year, to.month, to.day + 1))) {
            for (final r in all) {
              if (!r.date.isBefore(b.start) && r.date.isBefore(b.endExclusive)) {
                actual += r.value.abs();
              }
            }
          }
          for (final e in methods) {
            final res = bundle.byMethod[e];
            if (res != null) errs[e]!.add((res.projectedTotal - actual).abs());
          }
        }
      }
      final ranked = errs.entries
          .map((e) => (e.key, e.value..sort(), median(e.value)))
          .toList()
        ..sort((a, b) => a.$3.compareTo(b.$3));
      print('${p.name.padRight(14)} ${label.padRight(7)} '
          '${ranked.map((e) => '${e.$1.name}=${e.$3.toStringAsFixed(0)}').join('  ')}');
    }
  }
}

double median(List<double> v) => v.isEmpty ? 0 : v[v.length ~/ 2];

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
