import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/categories/categories-tab-page-edit.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import '../helpers/test_database.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'Europe/Vienna';
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    await TestDatabaseHelper.setupTestDatabase();
    await ProfileService.instance.initialize();
  });

  Future<void> settle(WidgetTester tester, {int rounds = 40}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('custom order drags categories and persists on OK', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final DatabaseInterface db = ServiceConfig.database;
      for (final category in await db.getAllCategories()) {
        await db.deleteCategory(category!.name, category.categoryType);
      }
      await db.addCategory(
        Category('Alpha', categoryType: CategoryType.expense, sortOrder: 0),
      );
      await db.addCategory(
        Category('Bravo', categoryType: CategoryType.expense, sortOrder: 1),
      );
      await db.addCategory(
        Category('Charlie', categoryType: CategoryType.expense, sortOrder: 2),
      );
    });

    await tester.pumpWidget(MaterialApp(home: TabCategories()));
    await settle(tester);

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom order'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
    await settle(tester);

    expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));
    expect(find.byType(FloatingActionButton), findsNothing);

    final handles = find.byIcon(Icons.drag_handle);
    final first = tester.getCenter(handles.at(0));
    final gesture = await tester.startGesture(first);
    await tester.pump();
    await gesture.moveBy(const Offset(0, 200));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'OK'));
    await settle(tester);

    final persisted = await tester.runAsync(() async {
      final categories = await ServiceConfig.database.getAllCategories();
      categories.sort((a, b) => a!.sortOrder!.compareTo(b!.sortOrder!));
      return categories.map((c) => c!.name!).toList();
    });

    expect(persisted!.indexOf('Bravo'), lessThan(persisted.indexOf('Alpha')));
    expect(find.byType(FloatingActionButton), findsOneWidget);
  });

  testWidgets('cancelling custom order keeps the previous order', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final DatabaseInterface db = ServiceConfig.database;
      for (final category in await db.getAllCategories()) {
        await db.deleteCategory(category!.name, category.categoryType);
      }
      await db.addCategory(
        Category('Alpha', categoryType: CategoryType.expense, sortOrder: 0),
      );
      await db.addCategory(
        Category('Bravo', categoryType: CategoryType.expense, sortOrder: 1),
      );
    });

    await tester.pumpWidget(MaterialApp(home: TabCategories()));
    await settle(tester);

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom order'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
    await settle(tester);

    final handles = find.byIcon(Icons.drag_handle);
    final gesture = await tester.startGesture(tester.getCenter(handles.at(0)));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 150));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.close));
    await settle(tester);

    final persisted = await tester.runAsync(() async {
      final categories = await ServiceConfig.database.getAllCategories();
      categories.sort((a, b) => a!.sortOrder!.compareTo(b!.sortOrder!));
      return categories.map((c) => c!.name!).toList();
    });

    expect(persisted, ['Alpha', 'Bravo']);
  });
}
