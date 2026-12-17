import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:i18n_extension/i18n_extension.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/edit-record-page.dart';
import 'package:piggybank/services/profile-service.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';

final _testCategory = Category(
  'Groceries',
  color: Colors.green,
  categoryType: CategoryType.expense,
);

Widget _buildTestApp(Widget child) {
  return I18n(child: MaterialApp(home: child));
}

Finder _fieldByIdentifier(String identifier) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.identifier == identifier,
);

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
      'amountInputKeyboardType': 0,
      PreferencesKeys.walletsEnabled: true,
    });
    ServiceConfig.sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.currencyLocale = const Locale('en', 'US');
    ServiceConfig.currencyNumberFormat = null;
    ServiceConfig.currencyNumberFormatWithoutGrouping = null;
    ServiceConfig.isPremium = true;
    await TestDatabaseHelper.setupTestDatabase();
    await ProfileService.instance.initialize();
  });

  tearDown(() {
    ServiceConfig.isPremium = false;
  });

  Future<void> settleWithRealAsync(
    WidgetTester tester, {
    int rounds = 40,
  }) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpEditRecordPage(WidgetTester tester, {Key? key}) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _buildTestApp(EditRecordPage(key: key, passedCategory: _testCategory)),
    );
    await settleWithRealAsync(tester);
  }

  Future<void> flushTimers(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 11));
    await settleWithRealAsync(tester);
  }

  testWidgets(
    'new record uses the last used wallet only when the setting is enabled',
    (tester) async {
      late int predefinedId;
      late int lastUsedId;
      await tester.runAsync(() async {
        final db = ServiceConfig.database;
        await db.addCategory(_testCategory);
        predefinedId = await db.addWallet(Wallet('Predefined Wallet'));
        await db.setPredefinedWallet(predefinedId);
        lastUsedId = await db.addWallet(Wallet('Last Used Wallet'));
        final profileId = ProfileService.instance.activeProfileId!;
        await ServiceConfig.sharedPreferences!.setInt(
          PreferencesKeys.lastUsedWalletId(profileId),
          lastUsedId,
        );
      });

      // Default: disabled, so the predefined wallet is used.
      await pumpEditRecordPage(tester, key: UniqueKey());
      expect(find.text('Predefined Wallet'), findsOneWidget);
      expect(find.text('Last Used Wallet'), findsNothing);
      await flushTimers(tester);

      // Enabled: the wallet from the last record is used.
      await ServiceConfig.sharedPreferences!.setBool(
        PreferencesKeys.rememberLastUsedWallet,
        true,
      );
      await pumpEditRecordPage(tester, key: UniqueKey());
      expect(find.text('Last Used Wallet'), findsOneWidget);
      expect(find.text('Predefined Wallet'), findsNothing);
      await flushTimers(tester);
    },
  );

  testWidgets('saving a new record stores its wallet as the last used', (
    tester,
  ) async {
    late int lastUsedId;
    await tester.runAsync(() async {
      final db = ServiceConfig.database;
      await db.addCategory(_testCategory);
      final predefinedId = await db.addWallet(Wallet('Predefined Wallet'));
      await db.setPredefinedWallet(predefinedId);
      lastUsedId = await db.addWallet(Wallet('Last Used Wallet'));
      final prefs = ServiceConfig.sharedPreferences!;
      final profileId = ProfileService.instance.activeProfileId!;
      await prefs.setBool(PreferencesKeys.rememberLastUsedWallet, true);
      await prefs.setInt(
        PreferencesKeys.lastUsedWalletId(profileId),
        lastUsedId,
      );
    });

    await pumpEditRecordPage(tester, key: UniqueKey());
    await tester.enterText(
      find.descendant(
        of: _fieldByIdentifier('amount-field'),
        matching: find.byType(TextFormField),
      ),
      '12',
    );
    await tester.pump();
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pump();
    await settleWithRealAsync(tester);

    late List<dynamic> records;
    await tester.runAsync(() async {
      records = await ServiceConfig.database.getAllRecords();
    });
    expect(records.length, 1);
    expect(records.single.walletId, lastUsedId);
    expect(
      ServiceConfig.sharedPreferences!.getInt(
        PreferencesKeys.lastUsedWalletId(
          ProfileService.instance.activeProfileId!,
        ),
      ),
      lastUsedId,
    );
    await flushTimers(tester);
  });
}
