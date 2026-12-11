import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/budgets/budgets-page.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/records/components/filter_modal_content.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';

void main() {
  final groceries = Category('Groceries', categoryType: CategoryType.expense);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'Europe/Vienna';
    await initializeDateFormatting('en_US', null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'amountInputKeyboardType': 0});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    ServiceConfig.isPremium = true;

    await TestDatabaseHelper.setupTestDatabase();
    await ProfileService.instance.initialize();

    final database = ServiceConfig.database;
    await database.addCategory(groceries);
    await database.addRecord(
      Record(
        -10,
        'Tagged record',
        groceries,
        DateTime.now(),
        tags: {'tag1', 'tag2'},
      ),
    );
  });

  tearDown(() {
    ServiceConfig.isPremium = false;
  });

  Future<void> settle(WidgetTester tester, {int rounds = 40}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<List<Budget>> allBudgets(WidgetTester tester) async {
    late List<Budget> budgets;
    await tester.runAsync(() async {
      budgets = await ServiceConfig.database.getBudgets();
    });
    return budgets;
  }

  testWidgets('a budget saves the tag operator and category/tag combination', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: CreateBudgetPage()));
    await settle(tester);

    final formScrollable = find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Categories and tags'),
      200,
      scrollable: formScrollable,
    );
    await settle(tester);
    await tester.tap(find.text('Categories and tags'));
    await settle(tester);

    final modalScrollable = find.descendant(
      of: find.byType(FilterModalContent),
      matching: find.byType(Scrollable),
    );

    // Expand the tag section and select a category + two tags.
    await tester.tap(find.text('Filter by Tags'));
    await settle(tester);
    await tester.tap(find.text('Groceries'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('filter-tag-tag1')),
      100,
      scrollable: modalScrollable.first,
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('filter-tag-tag1')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('filter-tag-tag2')));
    await settle(tester);

    // Tag operator: OR.
    final tagLogic = find.byKey(const ValueKey('filter-tag-logic'));
    await tester.scrollUntilVisible(
      tagLogic,
      100,
      scrollable: modalScrollable.first,
    );
    await settle(tester);
    await tester.tap(tagLogic);
    await settle(tester);
    await tester.tap(find.text('OR').last);
    await settle(tester);

    // Categories vs Tags: OR.
    final categoryLogic = find.byKey(
      const ValueKey('filter-category-tag-logic'),
    );
    await tester.scrollUntilVisible(
      categoryLogic,
      100,
      scrollable: modalScrollable.first,
    );
    await settle(tester);
    await tester.tap(categoryLogic);
    await settle(tester);
    await tester.tap(find.text('OR').last);
    await settle(tester);

    await tester.tap(find.text('Apply Filters'));
    await settle(tester);

    // Scroll back to the form fields before saving.
    await tester.scrollUntilVisible(
      find.text('Budget name'),
      -200,
      scrollable: formScrollable,
    );
    await settle(tester);

    // Save the budget and inspect the persisted filter.
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'Filtered budget');
    await tester.enterText(fields.last, '100');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(tester);

    final budgets = await allBudgets(tester);
    expect(budgets, hasLength(1));
    final saved = budgets.single;
    expect(saved.categoryNames, ['Groceries']);
    expect(saved.tags, containsAll(['tag1', 'tag2']));
    expect(saved.tagLogic, TagLogic.or);
    expect(saved.categoryTagOrLogic, isTrue);
  });
}
