// The robust daily rate of variable spending, and its uncertainty.
import 'daily-series.dart';
import 'forecast-math.dart' as m;
import 'forecast-types.dart';

/// Robust daily rate of variable spending.
class PaceEstimate {
  /// Baseline variable spending per day (magnitude).
  final double dailyRate;

  const PaceEstimate({required this.dailyRate});

  const PaceEstimate.neutral({this.dailyRate = 0});
}

/// Fits the daily rate on the *variable* series of the training window.
///
/// The window excludes "today" on purpose: today is incomplete, and including
/// it would drag the rate down every time the chart is opened in the morning.
///
/// Day-of-week factors used to live here and were removed: on the reference
/// data set "average x weekday profile" was indistinguishable from the plain
/// average (213.8 vs 209.5 mean absolute error per weekly bin).
PaceEstimate estimatePace(
  DailySeries train,
  ForecastSettings settings, {
  bool useMedian = false,
}) {
  // Trim the leading stretch of days before the user started tracking, so a
  // fresh install does not get a near-zero rate for months.
  var firstActive = -1;
  for (var i = 0; i < train.variable.length; i++) {
    if (train.variable[i] != 0) {
      firstActive = i;
      break;
    }
  }
  if (firstActive < 0) return const PaceEstimate.neutral();

  final values = train.variable.sublist(firstActive);
  if (values.isEmpty) return const PaceEstimate.neutral();

  final rate = useMedian
      ? m.median(values)
      : m.winsorizedEwmaMean(
          values,
          settings.rateHalfLifeDays,
          upperQuantile: settings.winsorUpperQuantile,
        );

  return PaceEstimate(dailyRate: rate.isFinite && rate > 0 ? rate : 0);
}
