/// Pure-Dart spending forecaster used by the statistics charts.
///
/// Two parts, and the order matters: the movements the app already knows (rent,
/// salary, records the user dated ahead) are projected exactly, and the variable
/// spending left over is estimated by one model, `EmaForecastingModel`, which
/// behaves differently per interval.
///
/// ```text
/// forecast-engine.dart        the public entry point (SpendingForecaster) and
///                             the orchestration; parts it pulls in:
///   forecast-fitting.dart       fitting the model to the user's own history:
///                               training context, model resolution, backtest
///   forecast-compose.dart       turning observations and estimates into bins
///   forecast-known-amounts.dart the amounts that are already certain, by day
/// forecast-bundle.dart        what one chart receives from the engine
/// forecast-types.dart         the data: records, ranges, bins, settings, result
/// forecast-bins.dart          the calendar: bin boundaries per granularity
/// forecast-date-utils.dart    day arithmetic on day numbers
/// forecast-math.dart          median, quantiles, weighted median, winsorising
/// daily-series.dart           records -> a day-indexed series
/// record-sets.dart            direction of a record set, de-duplication, sums
/// ema-forecasting.dart        the model: analogue, positional median, or pace
/// variable-model.dart         the contract a model implements, and its context
/// bin-observation.dart        what a completed bin of the past looks like
/// recurring-projection.dart   projecting recurring movements forward
/// pace.dart                   the robust daily rate and its uncertainty
/// ```
///
/// Every choice in here is measured; `docs/statistics-forecast.md` records the
/// numbers, including the ones that were rejected.
library;

export 'bin-observation.dart';
export 'daily-series.dart';
export 'ema-forecasting.dart';
export 'forecast-bins.dart';
export 'forecast-bundle.dart';
export 'forecast-date-utils.dart';
export 'forecast-engine.dart';
export 'forecast-types.dart';
export 'pace.dart';
export 'record-sets.dart';
export 'recurring-projection.dart';
export 'variable-model.dart';
