import 'dart:math' as math;

import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/record.dart';

/// Where a budget is heading by the end of its current cycle.
///
/// Deliberately **not** the statistics forecaster. That one models calendar
/// periods (weeks of a month, months of a year) because a chart is a calendar;
/// a budget is not. Its cycle can start on the 15th, last four weeks, filter any
/// mix of categories, tags and wallets, count one side of a transfer and net
/// income against expenses. Every one of those rules already lives in
/// [matchingBudgetRecords] and [budgetProgressAmount], so the budget forecast
/// asks them for the past instead of re-deriving a series of its own.
///
/// The model is a burn-down, which is the linear idea done honestly:
///
///     projected = spent so far + what is typically left at this point
///
/// "What is typically left" is the median of the previous cycles' remaining
/// amount at the same elapsed day. A pure straight line (`spent / elapsed x
/// total`) is wrong for the budgets that need it most: a budget filtered on rent
/// spends everything on the first day, and a line would multiply it by thirty.
class BudgetProjection {
  /// Recorded in the cycle so far, in the default currency.
  final double spent;

  /// [spent] plus the estimated remainder of the cycle.
  final double projected;

  /// The budget's target for the cycle.
  final double target;

  /// Days of the cycle still to come, today excluded.
  final int daysLeft;

  /// How the remainder was obtained.
  final BudgetProjectionMethod method;

  const BudgetProjection({
    required this.spent,
    required this.projected,
    required this.target,
    required this.daysLeft,
    required this.method,
  });

  /// Margin left if positive, overspend if negative.
  double get remainingToTarget => target - projected;

  bool get willExceedTarget => projected > target;

  /// How much could be spent per remaining day to land exactly on the target.
  double? get allowancePerDay =>
      daysLeft > 0 ? remainingToTarget / daysLeft : null;

  /// Share of the target already recorded, clamped for display.
  double get spentShare => target == 0 ? 0 : (spent / target).clamp(0.0, 1.0);

  /// Share of the target the cycle is heading to, clamped for display.
  double get projectedShare =>
      target == 0 ? 0 : (projected / target).clamp(0.0, 1.0);

  @override
  String toString() => 'BudgetProjection(spent=$spent, projected=$projected, '
      'target=$target, daysLeft=$daysLeft, ${method.name})';
}

enum BudgetProjectionMethod {
  /// Median of the previous cycles' remaining amounts at the same elapsed day.
  previousCycles,

  /// Straight line from what has been spent so far, used when a budget has too
  /// few cycles behind it.
  straightLine,
}

/// Days a cycle must be under way before a straight line is trusted.
///
/// On day one every extrapolation is an artefact of the first purchase, and a
/// budget that starts with a rent would be projected at thirty times the rent.
const int _minElapsedDaysForStraightLine = 3;

/// Complete cycles of history the burn-down looks at.
const int _historyCycles = 6;

/// How much of the current cycle's deviation from its usual pace is applied to
/// the remainder.
///
/// A cycle that is running at twice the usual pace is more likely to end above
/// the median remainder, but one week of evidence must not double the estimate:
/// only part of the deviation is carried, and the rest is left to the median.
const double _levelWeight = 0.3;

/// Bounds on how far the remainder may be scaled by the cycle's own pace.
const double _minLevelRatio = 0.5;
const double _maxLevelRatio = 2.0;

/// Projects [budget]'s current cycle, or returns null when there is nothing
/// honest to say: the cycle is over, has not started, or has barely begun with
/// no history to fall back on.
BudgetProjection? projectBudget({
  required Budget budget,
  required Iterable<Record> records,
  required DateTime now,
  Map<int, String?> walletCurrencyMap = const {},
  int historyCycles = _historyCycles,
  double levelWeight = _levelWeight,
}) {
  final cycle = budget.currentCycle(now);
  if (cycle.end.isBefore(now)) return null;
  if (cycle.start.isAfter(now)) return null;

  final totalDays = _daysInclusive(cycle.start, cycle.end);
  if (totalDays <= 0) return null;

  // Today counts as elapsed: its records are already in `spent`.
  final elapsedDays = _daysInclusive(cycle.start, now).clamp(1, totalDays);
  final daysLeft = totalDays - elapsedDays;
  if (daysLeft <= 0) return null;

  final recordList = records.toList(growable: false);
  final cycleRecords = matchingBudgetRecords(budget, recordList, cycle);
  final walletMap = walletCurrencyMap;

  // What the budget counts today: everything in the cycle, including records
  // the user already dated ahead. This is the number the budget screen shows.
  final spent = budgetProgressAmount(budget, cycleRecords, walletMap);

  // The same amount, cut at today. The pace of a cycle is measured on this, and
  // the scheduled part is known rather than estimated.
  final today = _dayStart(now);
  final spentByNow = budgetProgressAmount(
    budget,
    cycleRecords.where((r) => !_dayStart(r.dateTime).isAfter(today)),
    walletMap,
  );
  final scheduled = budgetProgressAmount(
    budget,
    cycleRecords.where((r) => _dayStart(r.dateTime).isAfter(today)),
    walletMap,
  );

  final remainder = _remainderFromPreviousCycles(
        budget: budget,
        records: recordList,
        cycle: cycle,
        elapsedDays: elapsedDays,
        spentByNow: spentByNow,
        walletCurrencyMap: walletMap,
        historyCycles: historyCycles,
        levelWeight: levelWeight,
      ) ??
      _remainderFromStraightLine(
        spent: spentByNow,
        elapsedDays: elapsedDays,
        daysLeft: daysLeft,
      );

  if (remainder == null) return null;

  // What is already scheduled explains part of what usually comes: a rent dated
  // the 28th must not be counted twice, once as a record and once as typical
  // late spending. Only the excess of the typical remainder is still estimated.
  var variable = remainder.value - scheduled;
  if (budget.budgetType != BudgetType.saving && variable < 0) variable = 0;

  return BudgetProjection(
    spent: spent,
    projected: spentByNow + scheduled + variable * remainder.paceScale,
    target: budget.targetAmount,
    daysLeft: daysLeft,
    method: remainder.method,
  );
}

class _Remainder {
  /// Amount still to come, as the previous cycles had it.
  final double value;

  /// How much above or below its usual pace the current cycle runs, applied to
  /// the part of [value] that is not already scheduled.
  final double paceScale;

  final BudgetProjectionMethod method;

  const _Remainder(this.value, this.method, {this.paceScale = 1.0});
}

/// Median of how much was still missing at this point of the previous cycles.
_Remainder? _remainderFromPreviousCycles({
  required Budget budget,
  required List<Record> records,
  required BudgetCycle cycle,
  required int elapsedDays,
  required double spentByNow,
  required Map<int, String?> walletCurrencyMap,
  required int historyCycles,
  required double levelWeight,
}) {
  final remainders = <double>[];
  final cumulatives = <double>[];

  var reference = _dayBefore(cycle.start);
  for (var i = 0; i < historyCycles; i++) {
    if (reference.isBefore(_dayStart(budget.startDate))) break;
    final past = budget.currentCycle(reference);
    if (!past.end.isBefore(past.start)) {
      final total = budgetProgressAmount(
        budget,
        matchingBudgetRecords(budget, records, past),
        walletCurrencyMap,
      );
      // A cycle with nothing in it is not evidence: it is a budget that did not
      // exist yet, or a filter that never matched. Counting it would project a
      // zero remainder for every new budget.
      if (total == 0) {
        reference = _dayBefore(past.start);
        continue;
      }
      final upToNow = budgetProgressAmount(
        budget,
        matchingBudgetRecords(
          budget,
          records,
          BudgetCycle(past.start, _nthDayOf(past, elapsedDays)),
        ),
        walletCurrencyMap,
      );
      // An expense budget can only grow, so a past cycle that ended below its
      // running total is noise. A saving budget is a net: expenses still to come
      // legitimately make the remainder negative.
      final remainder = total - upToNow;
      remainders.add(
        budget.budgetType == BudgetType.saving
            ? remainder
            : math.max(0.0, remainder),
      );
      // The same point of previous cycles, used to see whether this cycle is
      // running above or below its usual pace.
      cumulatives.add(upToNow.abs());
    }
    reference = _dayBefore(past.start);
  }

  // One past cycle says nothing about the spread; two is the minimum for a
  // median to mean anything.
  if (remainders.length < 2) return null;

  remainders.sort();
  final middle = remainders.length ~/ 2;
  final median = remainders.length.isOdd
      ? remainders[middle]
      : (remainders[middle - 1] + remainders[middle]) / 2;

  return _Remainder(
    median,
    BudgetProjectionMethod.previousCycles,
    paceScale: _paceScale(
      budget: budget,
      spentByNow: spentByNow,
      cumulatives: cumulatives,
      levelWeight: levelWeight,
    ),
  );
}

/// How much above or below its usual pace this cycle is running, applied to the
/// remainder with [_levelWeight].
///
/// Only for expense budgets: a saving budget's running total is a difference
/// that can sit near zero, and a ratio against it would explode. Their timing
/// noise cannot be repaired by scaling a remainder anyway.
double _paceScale({
  required Budget budget,
  required double spentByNow,
  required List<double> cumulatives,
  required double levelWeight,
}) {
  if (budget.budgetType == BudgetType.saving) return 1.0;

  final typical = _medianOf(cumulatives);
  // Nothing had ever been spent at this point of previous cycles: there is no
  // pace to compare against, and any ratio would be an artefact of the first
  // purchase of this cycle.
  if (typical <= 0) return 1.0;

  final ratio = (spentByNow / typical).clamp(_minLevelRatio, _maxLevelRatio);
  return 1 + levelWeight * (ratio - 1);
}

double _medianOf(List<double> values) {
  if (values.isEmpty) return 0;
  final sorted = List<double>.of(values)..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

/// Straight line from the elapsed part, for budgets without enough history.
_Remainder? _remainderFromStraightLine({
  required double spent,
  required int elapsedDays,
  required int daysLeft,
}) {
  if (elapsedDays < _minElapsedDaysForStraightLine) return null;
  return _Remainder(
    spent / elapsedDays * daysLeft,
    BudgetProjectionMethod.straightLine,
  );
}

DateTime _dayStart(DateTime value) =>
    DateTime(value.year, value.month, value.day);

DateTime _dayBefore(DateTime value) =>
    DateTime(value.year, value.month, value.day - 1);

/// The day [n] days after the cycle starts (1 = the first day), clamped to the
/// last day of the cycle. Used to cut a past cycle at "the same point".
DateTime _nthDayOf(BudgetCycle cycle, int n) {
  final day = DateTime(
    cycle.start.year,
    cycle.start.month,
    cycle.start.day + math.max(0, n - 1),
  );
  return day.isAfter(cycle.end) ? cycle.end : day;
}

/// Number of days from [from] to [to], both included.
///
/// Compared in UTC so that a daylight-saving change cannot turn a day into
/// `inDays == 0` and silently shift the elapsed count.
int _daysInclusive(DateTime from, DateTime to) =>
    _daysBetween(from, to) + 1;

int _daysBetween(DateTime from, DateTime to) =>
    DateTime.utc(to.year, to.month, to.day)
        .difference(DateTime.utc(from.year, from.month, from.day))
        .inDays;
