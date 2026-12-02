/// Pure-Dart spending forecaster used by the statistics charts.
///
/// Layered, from deterministic to statistical: recurring projection (layer 0),
/// pace (1), seasonal naive (2), weekday profile (3), damped Holt-Winters (4),
/// Croston/TSB (5). The engine picks the best layer per user with a
/// rolling-origin backtest on that user's own history.
library;

export 'daily-series.dart';
export 'ema-forecasting.dart';
export 'ets-forecaster.dart';
export 'forecast-bins.dart';
export 'forecast-date-utils.dart';
export 'forecast-engine.dart';
export 'forecast-types.dart';
export 'intermittent-forecaster.dart';
export 'variable-forecaster.dart';
