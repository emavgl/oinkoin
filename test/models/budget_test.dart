import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/recurrent-period.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('monthly budgets can opt in to accounting month boundaries', () async {
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.homepageRecordsMonthStartDay: 23,
      PreferencesKeys.accountingMonthExceptions: ['2026-12-15'],
    });
    final previous = ServiceConfig.sharedPreferences;
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    addTearDown(() => ServiceConfig.sharedPreferences = previous);

    final budget = Budget(
      name: 'Monthly food',
      targetAmount: 450,
      budgetType: BudgetType.expense,
      startDate: DateTime(2026, 10, 23),
      recurrentPeriod: RecurrentPeriod.EveryMonth,
      followsAccountingMonth: true,
    );
    final restored = Budget.fromMap(budget.toMap());
    final december = restored.currentCycle(DateTime(2026, 12, 14));
    final january = restored.currentCycle(DateTime(2026, 12, 15));
    expect(december.start, DateTime(2026, 11, 23));
    expect(december.end, DateTime(2026, 12, 14));
    expect(january.start, DateTime(2026, 12, 15));
    expect(january.end, DateTime(2027, 1, 22));

    final legacy = Budget.fromMap(budget.toMap()..remove('follows_accounting_month'));
    expect(legacy.currentCycle(DateTime(2026, 12, 15)).end, DateTime(2026, 12, 22));
  });

  test('serializes and restores budget filters and recurrence', () {
    final budget = Budget(
      id: 4,
      name: 'Monthly food',
      targetAmount: 450,
      budgetType: BudgetType.expense,
      startDate: DateTime(2026, 1, 15),
      recurrentPeriod: RecurrentPeriod.EveryMonth,
      categoryNames: ['Food'],
      tags: ['planned', 'home'],
      tagLogic: TagLogic.or,
      legacyExcludedTags: ['exceptional'],
      legacyExcludedTagLogic: TagLogic.notAll,
      walletIds: [2, 5],
      categoryTagOrLogic: false,
      isArchived: true,
      profileId: 2,
    );

    final restored = Budget.fromMap(budget.toMap());

    expect(restored.id, 4);
    expect(restored.name, 'Monthly food');
    expect(restored.targetAmount, 450);
    expect(restored.budgetType, BudgetType.expense);
    expect(restored.startDate, DateTime(2026, 1, 15));
    expect(restored.recurrentPeriod, RecurrentPeriod.EveryMonth);
    expect(restored.categoryNames, ['Food']);
    expect(restored.tags, ['planned', 'home']);
    expect(restored.tagLogic, TagLogic.or);
    expect(restored.legacyExcludedTags, ['exceptional']);
    expect(restored.legacyExcludedTagLogic, TagLogic.notAll);
    expect(restored.walletIds, [2, 5]);
    expect(restored.categoryTagOrLogic, isFalse);
    expect(restored.isArchived, isTrue);
    expect(restored.profileId, 2);
  });

  test('keeps a NOT ALL tag operator in the current format', () {
    final budget = Budget(
      name: 'Routine',
      targetAmount: 100,
      budgetType: BudgetType.expense,
      startDate: DateTime(2026, 1, 1),
      tags: ['a', 'b'],
      tagLogic: TagLogic.notAll,
    );

    final restored = Budget.fromMap(budget.toMap());

    expect(restored.tags, ['a', 'b']);
    expect(restored.tagLogic, TagLogic.notAll);
    expect(restored.legacyExcludedTags, isEmpty);
  });

  test('reads tag logic written before the filter had two groups', () {
    Map<String, dynamic> stored(
      int value, {
      List<String> tags = const [],
    }) => {
      'start_date': DateTime(2026, 1, 1).toUtc().millisecondsSinceEpoch,
      'tag_or_logic': value,
      'tags': jsonEncode(tags),
    };

    final andBudget = Budget.fromMap(stored(0, tags: ['a']));
    expect(andBudget.tags, ['a']);
    expect(andBudget.tagLogic, TagLogic.and);
    expect(andBudget.legacyExcludedTags, isEmpty);

    final orBudget = Budget.fromMap(stored(1, tags: ['a']));
    expect(orBudget.tags, ['a']);
    expect(orBudget.tagLogic, TagLogic.or);
    expect(orBudget.legacyExcludedTags, isEmpty);

    final notBudget = Budget.fromMap(stored(2, tags: ['a', 'b']));
    expect(notBudget.tags, isEmpty);
    expect(notBudget.legacyExcludedTags, ['a', 'b']);
    expect(notBudget.legacyExcludedTagLogic, TagLogic.not);

    final notAllBudget = Budget.fromMap(stored(3, tags: ['a']));
    expect(notAllBudget.tags, isEmpty);
    expect(notAllBudget.legacyExcludedTags, ['a']);
    expect(notAllBudget.legacyExcludedTagLogic, TagLogic.notAll);
  });

  test('recurring monthly cycles preserve the original starting day', () {
    final budget = Budget(
      name: 'Month end',
      targetAmount: 100,
      budgetType: BudgetType.expense,
      startDate: DateTime(2026, 1, 31),
      recurrentPeriod: RecurrentPeriod.EveryMonth,
    );

    final cycle = budget.currentCycle(DateTime(2026, 3, 15));

    expect(cycle.start, DateTime(2026, 2, 28));
    expect(cycle.end, DateTime(2026, 3, 30));
  });

  test('saving budgets match income records', () {
    final budget = Budget(
      name: 'Savings',
      targetAmount: 500,
      budgetType: BudgetType.saving,
      startDate: DateTime(2026, 1, 1),
    );

    expect(budget.recordCategoryType, CategoryType.income);
  });
}
