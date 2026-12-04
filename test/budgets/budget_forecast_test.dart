import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/budgets/budget-forecast.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/recurrent-period.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final _food = Category('Food', color: null, categoryType: CategoryType.expense);
final _home = Category('Home', color: null, categoryType: CategoryType.expense);
final _salary =
    Category('Salary', color: null, categoryType: CategoryType.income);

Record _expense(DateTime day, double value, [Category? category]) => Record(
      -value,
      'x',
      category ?? _food,
      DateTime.utc(day.year, day.month, day.day),
      timeZoneName: 'UTC',
    );

Record _income(DateTime day, double value) => Record(
      value,
      'x',
      _salary,
      DateTime.utc(day.year, day.month, day.day),
      timeZoneName: 'UTC',
    );

Budget _monthly({double target = 1000, List<String> categories = const []}) =>
    Budget(
      name: 'Monthly',
      targetAmount: target,
      budgetType: BudgetType.expense,
      startDate: DateTime.utc(2026, 1, 1),
      recurrentPeriod: RecurrentPeriod.EveryMonth,
      categoryNames: categories,
    );

void main() {
  setUpAll(() async {
    tz.initializeTimeZones();
    TestWidgetsFlutterBinding.ensureInitialized();
    ServiceConfig.localTimezone = 'UTC';
    SharedPreferences.setMockInitialValues({'defaultCurrency': 'EUR'});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
  });

  test('projects with what is typically left at the same point of the cycle',
      () {
    // Six months: 300 EUR in the first ten days, 600 in the month.
    final records = <Record>[];
    for (var month = 1; month <= 6; month++) {
      records.add(_expense(DateTime.utc(2026, month, 3), 300));
      records.add(_expense(DateTime.utc(2026, month, 20), 300));
    }
    records.add(_expense(DateTime.utc(2026, 7, 3), 300)); // July, in progress

    final projection = projectBudget(
      budget: _monthly(),
      records: records,
      now: DateTime.utc(2026, 7, 10),
    )!;

    expect(projection.spent, 300);
    expect(projection.method, BudgetProjectionMethod.previousCycles);
    // The remaining 300 of a normal month, not 300 / 10 x 21 = 630.
    expect(projection.projected, closeTo(600, 1));
    expect(projection.daysLeft, 21);
    expect(projection.willExceedTarget, isFalse);
    expect(projection.remainingToTarget, closeTo(400, 1));
    expect(projection.allowancePerDay, closeTo(400 / 21, 0.01));
  });

  test('a budget that spends everything on day one is not multiplied by thirty',
      () {
    // A rent budget: 800 on the 1st of every month, nothing else.
    final records = <Record>[];
    for (var month = 1; month <= 6; month++) {
      records.add(_expense(DateTime.utc(2026, month, 1), 800, _home));
    }
    records.add(_expense(DateTime.utc(2026, 7, 1), 800, _home));

    final projection = projectBudget(
      budget: _monthly(target: 800, categories: ['Home']),
      records: records,
      now: DateTime.utc(2026, 7, 2),
    )!;

    expect(projection.spent, 800);
    // A straight line would say 800 / 2 x 30 = 12,000.
    expect(projection.method, BudgetProjectionMethod.previousCycles);
    expect(projection.projected, closeTo(800, 1));
    expect(projection.willExceedTarget, isFalse);
  });

  test('marks an overspend and how far past the target it goes', () {
    final records = <Record>[];
    for (var month = 1; month <= 6; month++) {
      records.add(_expense(DateTime.utc(2026, month, 5), 700));
      records.add(_expense(DateTime.utc(2026, month, 25), 500));
    }
    records.add(_expense(DateTime.utc(2026, 7, 5), 900));

    final projection = projectBudget(
      budget: _monthly(target: 1000),
      records: records,
      now: DateTime.utc(2026, 7, 6),
    )!;

    // Past cycles: 700 by day 6, 1200 in the month, so 500 still to come. This
    // cycle is already at 900: 900/700 of the usual pace, a third of which is
    // applied to the remainder.
    final scale = 1 + 0.3 * (900 / 700 - 1);
    expect(projection.projected, closeTo(900 + 500 * scale, 1));
    expect(projection.willExceedTarget, isTrue);
    expect(projection.remainingToTarget, lessThan(-400));
  });

  test('a budget with no history falls back to a straight line', () {
    final records = [_expense(DateTime.utc(2026, 7, 2), 60)];

    final projection = projectBudget(
      budget: _monthly(),
      records: records,
      now: DateTime.utc(2026, 7, 6),
    )!;

    expect(projection.method, BudgetProjectionMethod.straightLine);
    // 60 over 6 elapsed days, 25 to go.
    expect(projection.projected, closeTo(60 + 60 / 6 * 25, 1));
  });

  test('says nothing when the cycle has only just started', () {
    final records = [_expense(DateTime.utc(2026, 7, 1), 60)];
    expect(
      projectBudget(
        budget: _monthly(),
        records: records,
        now: DateTime.utc(2026, 7, 2),
      ),
      isNull,
    );
  });

  test('says nothing for a cycle that has not started', () {
    final future = Budget(
      name: 'Later',
      targetAmount: 500,
      budgetType: BudgetType.expense,
      startDate: DateTime.utc(2026, 9, 1),
      endDate: DateTime.utc(2026, 9, 30),
    );
    expect(
      projectBudget(
        budget: future,
        records: const [],
        now: DateTime.utc(2026, 7, 6),
      ),
      isNull,
    );
  });

  test('a cycle running hot gets a higher remainder, a cold one lower', () {
    // Six months: 100 EUR a week, 400 in the month.
    final records = <Record>[];
    for (var month = 1; month <= 6; month++) {
      for (final day in [5, 12, 19, 26]) {
        records.add(_expense(DateTime.utc(2026, month, day), 100));
      }
    }
    // July: the first week costs twice the usual.
    records.add(_expense(DateTime.utc(2026, 7, 5), 200));

    final hot = projectBudget(
      budget: _monthly(target: 400),
      records: records,
      now: DateTime.utc(2026, 7, 6),
    )!;
    // Same history, but a calm first week.
    final calm = projectBudget(
      budget: _monthly(target: 400),
      records: records
          .where((r) =>
              !(r.dateTime.year == 2026 &&
                  r.dateTime.month == 7 &&
                  r.dateTime.day == 5))
          .toList(),
      now: DateTime.utc(2026, 7, 6),
    )!;

    expect(hot.projected, greaterThan(calm.projected));
  });

  test('near the deadline the projection closes on what has been spent', () {
    final records = <Record>[];
    for (var month = 1; month <= 6; month++) {
      records.add(_expense(DateTime.utc(2026, month, 3), 200));
      records.add(_expense(DateTime.utc(2026, month, 20), 200));
    }
    records.add(_expense(DateTime.utc(2026, 7, 3), 200));
    records.add(_expense(DateTime.utc(2026, 7, 20), 200));

    final midMonth = projectBudget(
      budget: _monthly(target: 400),
      records: records,
      now: DateTime.utc(2026, 7, 10),
    )!;
    final lastDay = projectBudget(
      budget: _monthly(target: 400),
      records: records,
      now: DateTime.utc(2026, 7, 31),
    );

    // At the end there is nothing left to project.
    expect(lastDay, isNull);
    // Mid-month the remainder is still the usual late spending.
    expect(midMonth.projected, closeTo(400, 1));
  });

  test('a saving budget nets expenses against income', () {
    final records = <Record>[];
    for (var month = 1; month <= 6; month++) {
      records.add(_income(DateTime.utc(2026, month, 1), 2000));
      // The expense comes later in the month, so at the tenth it is still to come.
      records.add(_expense(DateTime.utc(2026, month, 20), 500));
    }
    // July, in progress: the salary is in, the expense is not.
    records.add(_income(DateTime.utc(2026, 7, 1), 2000));
    final budget = Budget(
      name: 'Save',
      targetAmount: 1500,
      budgetType: BudgetType.saving,
      startDate: DateTime.utc(2026, 1, 1),
      recurrentPeriod: RecurrentPeriod.EveryMonth,
    );

    final projection = projectBudget(
      budget: budget,
      records: records,
      now: DateTime.utc(2026, 7, 10),
    )!;

    // 2000 in, nothing out yet; past cycles spend 500 later in the month.
    expect(projection.spent, 2000);
    expect(projection.projected, closeTo(1500, 1));
  });
}
