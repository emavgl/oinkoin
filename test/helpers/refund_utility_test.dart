import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/helpers/refund-utility-functions.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/records-per-category.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

final food = Category('Food', categoryType: CategoryType.expense);
final salary = Category('Salary', categoryType: CategoryType.income);

Record rec(
  double value,
  Category category, {
  String? id,
  String? refundOf,
  int? walletId,
}) =>
    Record(
      value,
      'Test',
      category,
      DateTime.utc(2026, 7, 1),
      id: id,
      refundOfRecordId: refundOf,
      walletId: walletId,
      timeZoneName: 'UTC',
    );

void main() {
  setUpAll(() {
    tz.initializeTimeZones();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
  });

  group('refund direction and links', () {
    test('expense refund gets positive sign, income payback negative', () {
      expect(refundSignFor(rec(-100, food)), 1);
      expect(refundSignFor(rec(100, salary)), -1);
    });

    test('linkedRefundsFor and refundedOriginalIds find linked records', () {
      final original = rec(-100, food, id: 'orig');
      final refund = rec(40, food, id: 'r1', refundOf: 'orig');
      final other = rec(60, food, id: 'r2', refundOf: 'other');
      final all = <Record?>[original, refund, other];

      expect(linkedRefundsFor('orig', all).map((r) => r.id), ['r1']);
      expect(refundedOriginalIds(all), {'orig', 'other'});
    });

    test('remaining refundable respects the original and prior partials', () {
      final original = rec(-100, food, id: 'orig');
      final refund = rec(40, food, id: 'r1', refundOf: 'orig');
      final all = <Record?>[original, refund];

      expect(refundedTotalInDefaultCurrency('orig', all, const {}), 40);
      expect(
        remainingRefundableInDefaultCurrency(original, all, const {}),
        60,
      );
      expect(
        remainingRefundableInDefaultCurrency(
          original,
          all,
          const {},
          excludeRefundId: 'r1',
        ),
        100,
      );
    });
  });

  group('cash-flow classification and budgets', () {
    test('statistics classify records by sign, not category type', () {
      final refund = rec(100, food); // expense category, positive cash flow
      final payback = rec(-100, salary); // income category, negative flow
      expect(isIncomeRecordForStatistics(refund), isTrue);
      expect(isExpenseRecordForStatistics(refund), isFalse);
      expect(isExpenseRecordForStatistics(payback), isTrue);
      expect(isIncomeRecordForStatistics(payback), isFalse);
    });

    test('RecordsPerCategory splits by sign into cash flow sides', () {
      final rpc = RecordsPerCategory(food, records: [
        rec(-100, food),
        rec(40, food, refundOf: 'x'),
      ]);
      expect(rpc.expenses, -100);
      expect(rpc.income, 40);
      expect(rpc.balance, -60);
    });

    test('expense budget progress nets refunds', () {
      final budget = Budget(
        name: 'Food',
        targetAmount: 500,
        budgetType: BudgetType.expense,
        startDate: DateTime(2026, 7, 1),
      );
      final progress = budgetProgressAmount(budget, [
        rec(-100, food),
        rec(40, food, refundOf: 'orig'),
      ]);
      expect(progress, 60);
    });

    test('saving budget progress uses signed cash flow', () {
      final budget = Budget(
        name: 'Savings',
        targetAmount: 1000,
        budgetType: BudgetType.saving,
        startDate: DateTime(2026, 7, 1),
      );
      final progress = budgetProgressAmount(budget, [
        rec(1000, salary),
        rec(-100, salary, refundOf: 'orig'),
        rec(-50, food),
        rec(20, food, refundOf: 'orig2'),
      ]);
      expect(progress, 870);
    });
  });

  test('forecast exclusion removes refunds and refunded originals', () {
    final original = rec(-100, food, id: 'orig');
    final refund = rec(100, food, id: 'r', refundOf: 'orig');
    final normal = rec(-20, food, id: 'normal');
    final ids = refundedOriginalIds([original, refund, normal]);
    expect(isExcludedFromForecast(refund, ids), isTrue);
    expect(isExcludedFromForecast(original, ids), isTrue);
    expect(isExcludedFromForecast(normal, ids), isFalse);
  });
}
