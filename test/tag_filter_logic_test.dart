import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/budget-type.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;

void main() {
  final leisure = Category('Leisure', categoryType: CategoryType.expense);
  final groceries = Category('Groceries', categoryType: CategoryType.expense);

  final cycle = BudgetCycle(DateTime(2026, 1, 1), DateTime(2026, 1, 31));

  Record expense(
    Category category,
    DateTime date, {
    Set<String> tags = const {},
  }) {
    return Record(
      -100,
      category.name,
      category,
      date.toUtc(),
      tags: tags,
    );
  }

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'UTC';
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
  });

  Budget budget({
    List<String> tags = const [],
    TagLogic tagLogic = TagLogic.and,
    List<String> legacyExcludedTags = const [],
    TagLogic legacyExcludedTagLogic = TagLogic.not,
    List<String> categoryNames = const [],
    bool categoryTagOrLogic = true,
  }) {
    return Budget(
      name: 'Tag filter',
      targetAmount: 1000,
      budgetType: BudgetType.expense,
      startDate: DateTime(2026, 1, 1),
      tags: tags,
      tagLogic: tagLogic,
      legacyExcludedTags: legacyExcludedTags,
      legacyExcludedTagLogic: legacyExcludedTagLogic,
      categoryNames: categoryNames,
      categoryTagOrLogic: categoryTagOrLogic,
    );
  }

  test('AND requires every selected tag', () {
    final records = [
      expense(leisure, DateTime(2026, 1, 5), tags: {'leisure'}),
      expense(leisure, DateTime(2026, 1, 6), tags: {'leisure', 'routine'}),
      expense(groceries, DateTime(2026, 1, 7), tags: {'routine'}),
    ];

    final matching = matchingBudgetRecords(
      budget(tags: ['leisure', 'routine'], tagLogic: TagLogic.and),
      records,
      cycle,
    );

    expect(matching, hasLength(1));
    expect(matching.single.tags, {'leisure', 'routine'});
  });

  test('OR matches any selected tag', () {
    final records = [
      expense(leisure, DateTime(2026, 1, 5), tags: {'leisure'}),
      expense(leisure, DateTime(2026, 1, 6), tags: {'leisure', 'routine'}),
      expense(groceries, DateTime(2026, 1, 7), tags: {'routine'}),
      expense(groceries, DateTime(2026, 1, 8)),
    ];

    final matching = matchingBudgetRecords(
      budget(tags: ['leisure', 'routine'], tagLogic: TagLogic.or),
      records,
      cycle,
    );

    expect(matching, hasLength(3));
  });

  test('NOT matches records carrying none of the tags', () {
    final records = [
      expense(leisure, DateTime(2026, 1, 5), tags: {'exceptional'}),
      expense(leisure, DateTime(2026, 1, 6), tags: {'routine'}),
      expense(groceries, DateTime(2026, 1, 7)),
    ];

    final matching = matchingBudgetRecords(
      budget(tags: ['exceptional'], tagLogic: TagLogic.not),
      records,
      cycle,
    );

    expect(matching, hasLength(2));
  });

  test('NOT ALL matches records missing at least one selected tag', () {
    final records = [
      expense(leisure, DateTime(2026, 1, 5), tags: {'a', 'b'}),
      expense(leisure, DateTime(2026, 1, 6), tags: {'a'}),
      expense(groceries, DateTime(2026, 1, 7), tags: {'b'}),
    ];

    final matching = matchingBudgetRecords(
      budget(tags: ['a', 'b'], tagLogic: TagLogic.notAll),
      records,
      cycle,
    );

    expect(matching, hasLength(2));
  });

  test('tags combine with categories using the chosen AND/OR mode', () {
    final records = [
      expense(leisure, DateTime(2026, 1, 5), tags: {'leisure'}),
      expense(groceries, DateTime(2026, 1, 6), tags: {'routine'}),
      expense(groceries, DateTime(2026, 1, 8)),
    ];

    final andBudget = budget(
      categoryNames: ['Leisure'],
      tags: ['routine'],
      tagLogic: TagLogic.or,
      categoryTagOrLogic: false,
    );
    expect(matchingBudgetRecords(andBudget, records, cycle), isEmpty);

    final orBudget = budget(
      categoryNames: ['Leisure'],
      tags: ['routine'],
      tagLogic: TagLogic.or,
      categoryTagOrLogic: true,
    );
    expect(matchingBudgetRecords(orBudget, records, cycle), hasLength(2));
  });

  test('legacy excluded tags still apply to budgets saved before the operator',
      () {
    final records = [
      expense(leisure, DateTime(2026, 1, 5), tags: {'exceptional'}),
      expense(groceries, DateTime(2026, 1, 8)),
    ];

    final matching = matchingBudgetRecords(
      budget(legacyExcludedTags: ['exceptional']),
      records,
      cycle,
    );

    expect(matching, hasLength(1));
    expect(matching.single.category, groceries);
  });
}
