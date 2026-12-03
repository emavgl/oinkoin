/// Pure-Dart spending forecaster used by the statistics charts.
///
/// Two parts, both deterministic to start with: the recurring movements the app
/// already knows (rent, salary, subscriptions) are projected exactly, and the
/// remaining variable spending is estimated by one model, `EmaForecastingModel`,
/// which behaves differently per interval — see `docs/statistics-forecast.md`
/// for the measurements behind every choice.
library;

export 'daily-series.dart';
export 'ema-forecasting.dart';
export 'forecast-bins.dart';
export 'forecast-date-utils.dart';
export 'forecast-engine.dart';
export 'forecast-types.dart';
export 'variable-forecaster.dart';
