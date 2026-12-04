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
  /// Recorded in the cycle so far, including records dated ahead, in the default
  /// currency. The same number the budget screen shows.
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

  /// Whether the cycle is heading past its target.
  bool get willExceedTarget => projected > target;

  /// Share of the target already recorded, clamped for display.
  double get spentShare => target <= 0 ? 0 : (spent / target).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) =>
      other is BudgetProjection &&
      other.spent == spent &&
      other.projected == projected &&
      other.target == target &&
      other.daysLeft == daysLeft &&
      other.method == method;

  @override
  int get hashCode => Object.hash(spent, projected, target, daysLeft, method);

  @override
  String toString() =>
      'BudgetProjection(spent=$spent, projected=$projected, '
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
/// honest to say: the cycle is over or has not started, it ends today, the
/// budget has no target, or it has barely begun with no history to fall back on.
BudgetProjection? projectBudget({
  required Budget budget,
  required Iterable<Record> records,
  required DateTime now,
  Map<int, String?> walletCurrencyMap = const {},
}) {
  final cycle = budget.currentCycle(now);
  final today = _dayStart(now);

  // Days, not instants: the cycle's end is a midnight (or an hour off it, after a
  // daylight-saving change), and comparing it with the current time of day hid
  // the forecast for the whole of the last day.
  if (_dayStart(cycle.end).isBefore(today)) return null;
  if (_dayStart(cycle.start).isAfter(today)) return null;

  final totalDays = _daysInclusive(cycle.start, cycle.end);
  if (totalDays <= 0) return null;

  // Today counts as elapsed: its records are already in `spent`.
  final elapsedDays = _daysInclusive(cycle.start, today).clamp(1, totalDays);
  final daysLeft = totalDays - elapsedDays;
  if (daysLeft <= 0) return null;

  // Nothing to project against, and every share below would divide by it.
  if (budget.targetAmount <= 0) return null;

  // The budget's own rules applied once to the whole history: they are the
  // expensive part (category names, tags and wallet ids compared per record) and
  // asking for them again for each past cycle cost a second on the reference
  // history. From here on the forecast works on amounts indexed by day.
  final totals = _DailyTotals.of(
    budget: budget,
    records: matchingBudgetRecords(
      budget,
      records,
      BudgetCycle(_dayStart(budget.startDate), cycle.end),
    ),
    walletCurrencyMap: walletCurrencyMap,
  );

  // The number the budget screen shows, records dated ahead included.
  final spent = totals.between(cycle.start, cycle.end);
  final spentByNow = totals.between(cycle.start, today);
  // Summing is additive over disjoint days, so what is dated ahead is the
  // difference: no third pass, and the two numbers cannot drift apart.
  final scheduled = spent - spentByNow;

  final remainder = _CycleHistory(budget: budget, totals: totals).remainderAt(
        cycle: cycle,
        elapsedDays: elapsedDays,
        spentByNow: spentByNow,
      ) ??
      _straightLineRemainder(
        spentByNow: spentByNow,
        elapsedDays: elapsedDays,
        daysLeft: daysLeft,
      );
  if (remainder == null) return null;

  // What is already scheduled explains part of what usually comes: a rent dated
  // the 28th must not be counted twice, once as a record and once as typical
  // late spending. Only the excess of the typical remainder is still estimated.
  var variable = remainder.amount - scheduled;
  if (budget.budgetType != BudgetType.saving && variable < 0) variable = 0;
  final projected = spent + variable * remainder.paceScale;

  // An expense budget heading to zero says nothing: a budget that has just been
  // created has no history and nothing spent, and "you will spend nothing" is a
  // figure invented out of silence. A saving budget may legitimately head below
  // zero, so it keeps its number.
  if (budget.budgetType != BudgetType.saving && projected <= 0) return null;

  return BudgetProjection(
    spent: spent,
    projected: projected,
    target: budget.targetAmount,
    daysLeft: daysLeft,
    method: remainder.method,
  );
}

/// The budget's own amounts, indexed by day and summed from the start.
///
/// A burn-down asks the same history a dozen questions — one total per past
/// cycle, plus a cut at the same elapsed day — and answering each by walking the
/// records made the forecast cost a second on the reference history. Asking
/// [budgetRecordAmount] once per record and summing over days turns every later
/// question into two binary searches.
class _DailyTotals {
  /// Days that carry an amount, ascending, as day numbers since the epoch.
  final List<int> _days;

  /// The running total: `_sums[i]` is everything on `_days[0 .. i-1]`.
  final List<double> _sums;

  const _DailyTotals(this._days, this._sums);

  factory _DailyTotals.of({
    required Budget budget,
    required Iterable<Record> records,
    required Map<int, String?> walletCurrencyMap,
  }) {
    final byDay = <int, double>{};
    for (final record in records) {
      final amount = budgetRecordAmount(budget, record, walletCurrencyMap);
      if (amount == 0) continue;
      final day = _dayNumber(record.dateTime);
      byDay[day] = (byDay[day] ?? 0) + amount;
    }
    final days = byDay.keys.toList()..sort();
    final sums = <double>[0];
    for (final day in days) {
      sums.add(sums.last + byDay[day]!);
    }
    return _DailyTotals(days, sums);
  }

  /// Everything recorded from [from] to [to], both days included.
  double between(DateTime from, DateTime to) =>
      _sums[_firstAfter(_dayNumber(to))] -
      _sums[_firstAfter(_dayNumber(from) - 1)];

  /// Index of the first day past [day]: everything before it is included.
  int _firstAfter(int day) {
    var low = 0;
    var high = _days.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_days[middle] <= day) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}

/// An amount still to come, and how much of it the current pace adjusts.
class _Remainder {
  /// Amount still to come, as the previous cycles had it.
  final double amount;

  /// How much above or below its usual pace the current cycle runs, applied to
  /// the part of [amount] that is not already scheduled.
  final double paceScale;

  final BudgetProjectionMethod method;

  const _Remainder(this.amount, this.method, {this.paceScale = 1.0});
}

/// The cycles behind the current one, and the two questions the burn-down asks
/// them.
///
/// Bundled rather than passed as eight parameters: every question needs the same
/// three things, and the budget's own rules (which records it counts) come with
/// them.
class _CycleHistory {
  final Budget budget;

  /// The budget's amounts, indexed by day once: every past cycle is then two
  /// lookups instead of a pass over the records.
  final _DailyTotals totals;

  const _CycleHistory({required this.budget, required this.totals});

  /// Median of how much was still missing at this point of the previous cycles,
  /// or null when fewer than two of them have anything in them.
  _Remainder? remainderAt({
    required BudgetCycle cycle,
    required int elapsedDays,
    required double spentByNow,
  }) {
    final remainders = <double>[];
    final cumulatives = <double>[];

    var reference = _dayBefore(cycle.start);
    for (var i = 0; i < _historyCycles; i++) {
      if (reference.isBefore(_dayStart(budget.startDate))) break;
      final past = budget.currentCycle(reference);
      reference = _dayBefore(past.start);

      final total = _totalOf(past);
      // A cycle with nothing in it is not evidence: it is a budget that did not
      // exist yet, or a filter that never matched. Counting it would project a
      // zero remainder for every new budget.
      if (total == 0) continue;

      final upToThen = _totalOf(
        BudgetCycle(past.start, _nthDayOf(past, elapsedDays)),
      );
      // An expense budget can only grow, so a past cycle that ended below its
      // running total is noise. A saving budget is a net: expenses still to come
      // legitimately make the remainder negative.
      final remainder = total - upToThen;
      remainders.add(
        budget.budgetType == BudgetType.saving
            ? remainder
            : math.max(0.0, remainder),
      );
      // The same point of previous cycles, used to see whether this cycle is
      // running above or below its usual pace.
      cumulatives.add(upToThen.abs());
    }

    // One past cycle says nothing about the spread; two is the minimum for a
    // median to mean anything.
    if (remainders.length < 2) return null;

    return _Remainder(
      _medianOf(remainders),
      BudgetProjectionMethod.previousCycles,
      paceScale: _paceScale(spentByNow: spentByNow, cumulatives: cumulatives),
    );
  }

  double _totalOf(BudgetCycle cycle) => totals.between(cycle.start, cycle.end);

  /// How much above or below its usual pace this cycle is running, applied to
  /// the remainder with [_levelWeight].
  ///
  /// Only for expense budgets: a saving budget's running total is a difference
  /// that can sit near zero, and a ratio against it would explode. Their timing
  /// noise cannot be repaired by scaling a remainder anyway.
  double _paceScale({
    required double spentByNow,
    required List<double> cumulatives,
  }) {
    if (budget.budgetType == BudgetType.saving) return 1.0;

    final typical = _medianOf(cumulatives);
    // Nothing had ever been spent at this point of previous cycles: there is no
    // pace to compare against, and any ratio would be an artefact of the first
    // purchase of this cycle.
    if (typical <= 0) return 1.0;

    final ratio = (spentByNow / typical).clamp(_minLevelRatio, _maxLevelRatio);
    return 1 + _levelWeight * (ratio - 1);
  }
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
_Remainder? _straightLineRemainder({
  required double spentByNow,
  required int elapsedDays,
  required int daysLeft,
}) {
  if (elapsedDays < _minElapsedDaysForStraightLine) return null;
  return _Remainder(
    spentByNow / elapsedDays * daysLeft,
    BudgetProjectionMethod.straightLine,
  );
}

DateTime _dayStart(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// Days since the epoch, counted on the calendar rather than in elapsed hours, so
/// a daylight-saving change cannot put two records of the same day apart.
int _dayNumber(DateTime value) {
  final midnight = DateTime.utc(value.year, value.month, value.day);
  return midnight.millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
}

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
int _daysInclusive(DateTime from, DateTime to) => _daysBetween(from, to) + 1;

int _daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;
