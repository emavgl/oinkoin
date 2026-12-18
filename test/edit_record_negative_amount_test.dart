import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/records/edit-record-page.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';

final _expenseCategory = Category(
  'Groceries',
  color: Colors.green,
  categoryType: CategoryType.expense,
);

final _incomeCategory = Category(
  'Payback income',
  color: Colors.blue,
  categoryType: CategoryType.income,
);

Widget _buildTestApp(Widget child) {
  return I18n(
    child: MaterialApp(home: child),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'Europe/Vienna';
    await initializeDateFormatting('en_US', null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'amountInputKeyboardType': 0, // plain text field for enterText tests
      'allowOppositeSignAmounts': true,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    await TestDatabaseHelper.setupTestDatabase();
    await ProfileService.instance.initialize();
  });

  // Flush pending timers created by the amount expression listener (2s).
  Future<void> flushTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 11));
  }

  Finder amountField() => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.identifier == 'amount-field',
        ),
        matching: find.byType(TextFormField),
      );

  Future<void> pumpPage(
    WidgetTester tester, {
    Record? record,
    Category? category,
  }) async {
    await tester.pumpWidget(_buildTestApp(
      EditRecordPage(passedRecord: record, passedCategory: category),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<List<Record?>> allRecords(WidgetTester tester) async {
    late List<Record?> records;
    await tester.runAsync(() async {
      records = await ServiceConfig.database.getAllRecords();
    });
    return records;
  }

  group('edit-record-page negative amount handling', () {
    testWidgets('shows the signed value when editing an expense record',
        (tester) async {
      final record = Record(
        -50.0,
        'Groceries run',
        _expenseCategory,
        DateTime.utc(2024, 3, 10, 13, 30, 0),
        timeZoneName: 'Europe/Vienna',
      );

      await pumpPage(tester, record: record);

      expect(
          tester.widget<TextFormField>(amountField()).controller!.text, '-50');

      await flushTimers(tester);
    });

    testWidgets(
        'shows a refund value as entered for an expense category',
        (tester) async {
      final record = Record(
        10.0,
        'Refund',
        _expenseCategory,
        DateTime.utc(2024, 3, 10, 13, 30, 0),
        timeZoneName: 'Europe/Vienna',
      );

      await pumpPage(tester, record: record);

      expect(
          tester.widget<TextFormField>(amountField()).controller!.text, '10');

      await flushTimers(tester);
    });

    testWidgets('shows a negative payback for an income category',
        (tester) async {
      final record = Record(
        -100.0,
        'Employer correction',
        _incomeCategory,
        DateTime.utc(2024, 3, 10, 13, 30, 0),
        timeZoneName: 'Europe/Vienna',
      );

      await pumpPage(tester, record: record);

      expect(
          tester.widget<TextFormField>(amountField()).controller!.text, '-100');

      await flushTimers(tester);
    });

    testWidgets('new expense typing a plain amount keeps the expense sign',
        (tester) async {
      await tester.runAsync(
          () => ServiceConfig.database.addCategory(_expenseCategory));
      await pumpPage(tester, category: _expenseCategory);

      await tester.enterText(amountField(), '50');
      await tester.pump();
      await tapSave(tester);

      final records = await allRecords(tester);
      expect(records.single!.value, -50);
      await flushTimers(tester);
    });

    testWidgets('new income accepts a negative payback typed with a minus',
        (tester) async {
      await tester.runAsync(
          () => ServiceConfig.database.addCategory(_incomeCategory));
      await pumpPage(tester, category: _incomeCategory);

      await tester.enterText(amountField(), '-100');
      await tester.pump();
      await tapSave(tester);

      final records = await allRecords(tester);
      expect(records.single!.value, -100);
      await flushTimers(tester);
    });

    testWidgets('sign toggle turns an expense amount into a refund',
        (tester) async {
      await tester.runAsync(
          () => ServiceConfig.database.addCategory(_expenseCategory));
      await pumpPage(tester, category: _expenseCategory);

      await tester.enterText(amountField(), '10');
      await tester.pump();
      await tester.tap(find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.identifier == 'amount-sign-toggle',
      ));
      await tester.pump();
      await tapSave(tester);

      final records = await allRecords(tester);
      expect(records.single!.value, 10);
      await flushTimers(tester);
    });
  });

  group('edit-record-page with opposite-sign amounts disabled', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'amountInputKeyboardType': 0,
        'allowOppositeSignAmounts': false,
      });
      ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    });

    testWidgets('new expense keeps the forced negative sign and no toggle',
        (tester) async {
      await tester.runAsync(
          () => ServiceConfig.database.addCategory(_expenseCategory));
      await pumpPage(tester, category: _expenseCategory);

      final toggle = tester.widget<Semantics>(find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.identifier == 'amount-sign-toggle',
      ));
      expect(toggle.properties.button, isFalse);
      expect(
          tester.widget<TextFormField>(amountField()).controller!.text, isEmpty);

      await tester.enterText(amountField(), '50');
      await tester.pump();
      await tapSave(tester);

      expect((await allRecords(tester)).single!.value, -50);
      await flushTimers(tester);
    });

    testWidgets('new income ignores an explicit minus sign', (tester) async {
      await tester.runAsync(
          () => ServiceConfig.database.addCategory(_incomeCategory));
      await pumpPage(tester, category: _incomeCategory);

      await tester.enterText(amountField(), '-100');
      await tester.pump();
      await tapSave(tester);

      expect((await allRecords(tester)).single!.value, 100);
      await flushTimers(tester);
    });

    testWidgets('editing an expense shows the magnitude, not a minus',
        (tester) async {
      final record = Record(
        -50.0,
        'Groceries',
        _expenseCategory,
        DateTime.utc(2024, 3, 10),
        timeZoneName: 'Europe/Vienna',
      );
      await pumpPage(tester, record: record);

      expect(
          tester.widget<TextFormField>(amountField()).controller!.text, '50');
      await flushTimers(tester);
    });
  });
}
