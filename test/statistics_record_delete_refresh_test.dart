import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/statistics/category-tag-records-page.dart';
import 'package:piggybank/statistics/statistics-models.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';

final _testCategory = Category(
  'Groceries',
  color: Colors.green,
  categoryType: CategoryType.expense,
);

/// Deleting a record from a statistics record list must refresh the list (and,
/// through the records loader, every statistics view above it) instead of
/// leaving the deleted record on screen.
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
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
    await TestDatabaseHelper.setupTestDatabase();
  });

  testWidgets('deleting from a statistics record list refreshes the list',
      (tester) async {
    final db = ServiceConfig.database;

    final id = await tester.runAsync(() => db.addRecord(Record(
          -10.0,
          'groceries',
          _testCategory,
          DateTime.utc(2024, 3, 10, 12),
          timeZoneName: 'Europe/Vienna',
        ))) as String;
    final record = await tester.runAsync(() => db.getRecordById(id));
    expect(record, isNotNull);

    int loadCalls = 0;
    Future<List<Record?>> loadFreshRecords() async {
      loadCalls++;
      final all = await db.getAllRecords();
      return all.whereType<Record>().toList();
    }

    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      I18n(
        child: MaterialApp(
          home: CategoryTagRecordsPage(
            title: 'Statistics',
            records: <Record?>[record],
            from: DateTime(2024, 3, 1),
            to: DateTime(2024, 3, 31),
            aggregationMethod: AggregationMethod.MONTH,
            category: _testCategory,
            recordsLoader: loadFreshRecords,
          ),
        ),
      ),
    );
    await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 500)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('groceries'), findsOneWidget);

    await tester.tap(find.text('groceries'));
    await tester.pump();
    await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 500)));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.byIcon(Icons.delete), findsOneWidget);
    await tester.tap(find.byIcon(Icons.delete));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Yes'), findsOneWidget);
    await tester.tap(find.text('Yes'));
    await tester.pump();
    for (int i = 0; i < 10; i++) {
      await tester.runAsync(
          () => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    final afterDelete = await tester.runAsync(() => db.getRecordById(id));
    expect(afterDelete, isNull, reason: 'the record must be deleted');
    expect(loadCalls, greaterThan(0),
        reason: 'the list must ask for fresh records after the edit');
    expect(find.text('groceries'), findsNothing,
        reason: 'the statistics list must reload after the delete');

    await tester.pump(const Duration(seconds: 11));
  });
}
