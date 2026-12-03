// Baseline models for the forecaster benchmark, not used by the app.
//
// The application ships a single model (the analogue); these exist so the tools
// can keep measuring what the alternatives would have done. `ForecastMethod`
// still carries their labels, so a result can be attributed in the report.
import 'package:piggybank/statistics/forecasting/forecasting.dart';

/// The winsorized average daily rate, spread over the days that still have to
/// happen. This was the shipped model for daily and yearly bins until the
/// analogue absorbed it; it is kept here as the honest baseline of "no shape at
/// all".
class PaceModel extends VariableForecastModel {
  @override
  ForecastMethod get method => ForecastMethod.average;

  @override
  List<double> forecastBins(VariableForecastContext ctx) {
    final rate = ctx.pace.dailyRate;
    return List<double>.generate(
      ctx.visibleBins.length,
      (i) => rate * ctx.windowFor(i).days,
      growable: false,
    );
  }
}
