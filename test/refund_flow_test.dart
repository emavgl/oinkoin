import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/helpers/records-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/edit-record-page.dart';
import 'package:piggybank/records/refund-record-page.dart';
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

Widget _app(Widget child) => I18n(child: MaterialApp(home: child));

void main() {
  late Wallet walletA;
  late Wallet walletB;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = 'UTC';
    await initializeDateFormatting('en_US', null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'amountInputKeyboardType': 0,
      'walletsEnabled': true,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    setNumberFormatCache();
    await TestDatabaseHelper.setupTestDatabase();
    await ProfileService.instance.initialize();
    walletA = Wallet('Wallet A');
    walletB = Wallet('Wallet B');
    walletA.id = await ServiceConfig.database.addWallet(walletA);
    walletB.id = await ServiceConfig.database.addWallet(walletB);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<Record> addOriginal(WidgetTester tester, double value) async {
    late Record record;
    await tester.runAsync(() async {
      final id = await ServiceConfig.database.addRecord(Record(
        value,
        'Original',
        _expenseCategory,
        DateTime.utc(2026, 7, 1),
        walletId: walletA.id,
        profileId: ProfileService.instance.activeProfileId,
        timeZoneName: 'UTC',
      ));
      record = (await ServiceConfig.database.getRecordById(id))!;
    });
    return record;
  }

  Future<void> addRefund(WidgetTester tester, Record original, double amount) async {
    await tester.runAsync(() async {
      await ServiceConfig.database.addRecord(Record(
        amount,
        original.title,
        original.category,
        DateTime.utc(2026, 7, 10),
        walletId: walletB.id,
        profileId: original.profileId,
        refundOfRecordId: original.id,
        timeZoneName: 'UTC',
      ));
    });
  }

  Future<List<Record>> allRecords(WidgetTester tester) async {
    late List<Record> records;
    await tester.runAsync(() async {
      records = (await ServiceConfig.database.getAllRecords())
          .whereType<Record>()
          .toList();
    });
    return records;
  }

  Finder amountField(String identifier) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.identifier == identifier,
        ),
        matching: find.byType(TextFormField),
      );

  Finder bySemanticsId(String id) => find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.identifier == id,
      );

  testWidgets('creates a partial refund on a different wallet',
      (tester) async {
    final original = await addOriginal(tester, -100);
    await tester.pumpWidget(_app(RefundRecordPage(originalRecord: original)));
    await settle(tester);

    expect(
      tester
          .widget<TextFormField>(amountField('refund-amount-field'))
          .controller!
          .text,
      '100',
    );
    await tester.enterText(amountField('refund-amount-field'), '40');
    await tester.pump();

    await tester.tap(bySemanticsId('refund-wallet-field'));
    await settle(tester);
    await tester.tap(find.text('Wallet B'));
    await settle(tester);

    await tester.tap(bySemanticsId('refund-save-button'));
    await settle(tester);

    final all = await allRecords(tester);
    expect(all.length, 2);
    final savedOriginal = all.firstWhere((r) => r.id == original.id);
    final refund = all.firstWhere((r) => r.refundOfRecordId == original.id);
    expect(savedOriginal.value, -100);
    expect(refund.value, 40);
    expect(refund.category?.name, _expenseCategory.name);
    expect(refund.walletId, walletB.id);
  });

  testWidgets('rejects a refund that exceeds the remaining amount',
      (tester) async {
    final original = await addOriginal(tester, -100);
    await addRefund(tester, original, 70);
    await tester.pumpWidget(_app(RefundRecordPage(originalRecord: original)));
    await settle(tester);

    expect(
      tester
          .widget<TextFormField>(amountField('refund-amount-field'))
          .controller!
          .text,
      '30',
    );
    await tester.enterText(amountField('refund-amount-field'), '31');
    await tester.pump();
    await tester.tap(bySemanticsId('refund-save-button'));
    await settle(tester);

    expect(find.text('Refund amount exceeds remaining amount'), findsOneWidget);
    final all = await allRecords(tester);
    expect(all.where((r) => r.refundOfRecordId == original.id).length, 1);
  });

  testWidgets('edit page exposes Create refund and stores the linked movement',
      (tester) async {
    final original = await addOriginal(tester, -100);
    await tester.pumpWidget(_app(EditRecordPage(passedRecord: original)));
    await settle(tester);

    expect(bySemanticsId('create-refund-button'), findsOneWidget);
    await tester.tap(bySemanticsId('create-refund-button'));
    await settle(tester);
    expect(find.text('Create refund'), findsOneWidget);

    await tester.enterText(amountField('refund-amount-field'), '25');
    await tester.pump();
    await tester.tap(bySemanticsId('refund-save-button'));
    await settle(tester);

    final refunds = (await allRecords(tester))
        .where((r) => r.refundOfRecordId == original.id)
        .toList();
    expect(refunds.length, 1);
    expect(refunds.single.value, 25);
  });

  testWidgets('cannot reduce the original below already refunded amount',
      (tester) async {
    final original = await addOriginal(tester, -100);
    await addRefund(tester, original, 60);
    await tester.pumpWidget(_app(EditRecordPage(passedRecord: original)));
    await settle(tester);

    await tester.enterText(amountField('amount-field'), '30');
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);

    expect(
      find.text('Cannot reduce amount below already refunded total'),
      findsOneWidget,
    );
    final dbOriginal = (await allRecords(tester))
        .firstWhere((r) => r.id == original.id);
    expect(dbOriginal.value, -100);
  });

  testWidgets('editing a refund keeps its opposite sign and link',
      (tester) async {
    final original = await addOriginal(tester, -100);
    await addRefund(tester, original, 60);
    final refund = (await allRecords(tester))
        .firstWhere((r) => r.refundOfRecordId == original.id);

    await tester.pumpWidget(_app(EditRecordPage(passedRecord: refund)));
    await settle(tester);
    await tester.enterText(amountField('amount-field'), '40');
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await settle(tester);

    final saved = (await allRecords(tester))
        .firstWhere((r) => r.refundOfRecordId == original.id);
    expect(saved.value, 40);
  });

  testWidgets('deleting an original with linked refunds is refused',
      (tester) async {
    final original = await addOriginal(tester, -100);
    await addRefund(tester, original, 60);
    await tester.pumpWidget(_app(EditRecordPage(passedRecord: original)));
    await settle(tester);

    await tester.tap(bySemanticsId('delete-button'));
    await settle(tester);
    expect(find.text('Delete linked refunds first'), findsOneWidget);
    expect((await allRecords(tester)).any((r) => r.id == original.id), isTrue);
  });
}
