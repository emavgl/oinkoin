import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/recurrent-period.dart';
import 'package:piggybank/models/recurrent-record-pattern.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/models/wallet.dart';
import 'package:piggybank/records/controllers/tab_records_controller.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/database/sqlite-database.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:piggybank/settings/constants/homepage-time-interval.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:piggybank/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/data/latest_all.dart' as tz;

import 'helpers/test_database.dart';
import 'package:uuid/uuid.dart';

void main() {
  late TabRecordsController controller;
  late SharedPreferences sharedPreferences;
  late DatabaseInterface database;

  final testCategory = Category(
    "Test Category",
    iconCodePoint: 1,
    categoryType: CategoryType.expense,
    color: Colors.blue,
  );

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await initializeDateFormatting('en_US', null);

    // Initialize FFI for sqflite
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    // Initialize timezone data
    tz.initializeTimeZones();
    ServiceConfig.localTimezone = "Europe/Vienna";
  });

  setUp(() async {
    // Initialize shared preferences with defaults
    SharedPreferences.setMockInitialValues({
      PreferencesKeys.homepageTimeInterval:
          HomepageTimeInterval.CurrentMonth.index,
      PreferencesKeys.homepageRecordsMonthStartDay: 1,
    });
    sharedPreferences = await SharedPreferences.getInstance();
    ServiceConfig.sharedPreferences = sharedPreferences;

    // Create a new isolated in-memory database for each test
    await TestDatabaseHelper.setupTestDatabase();
    database = ServiceConfig.database;

    // Add test category
    await database.addCategory(testCategory);

    controller = TabRecordsController(onStateChanged: () {});
  });

  group('matchesSmartSearch', () {
    test('should match single word query', () {
      expect(
        controller.matchesSmartSearch('Product Name A', 'product'),
        isTrue,
      );
    });

    test('should match multi-word query (all words match)', () {
      expect(
        controller.matchesSmartSearch('Product Name A', 'product name'),
        isTrue,
      );
    });

    test('should match partial second word query', () {
      expect(
        controller.matchesSmartSearch('Product Name A', 'product n'),
        isTrue,
      );
    });

    test('should match when query has only start of each word', () {
      expect(
        controller.matchesSmartSearch('Product Name A', 'pro nam'),
        isTrue,
      );
    });

    test('should match case-insensitively with multi-word query', () {
      expect(
        controller.matchesSmartSearch('PRODUCT NAME A', 'product name'),
        isTrue,
      );
    });

    test('should match description field with multi-word query', () {
      expect(
        controller.matchesSmartSearch('Gas station purchase', 'gas station'),
        isTrue,
      );
    });

    test('should not match when one query term does not match any word', () {
      expect(
        controller.matchesSmartSearch('Product Name A', 'product xyz'),
        isFalse,
      );
    });

    test('should not match when no words match', () {
      expect(controller.matchesSmartSearch('Product Name A', 'xyz'), isFalse);
    });

    test('should return false for null text', () {
      expect(controller.matchesSmartSearch(null, 'query'), isFalse);
    });

    test('should return false for empty text', () {
      expect(controller.matchesSmartSearch('', 'query'), isFalse);
    });

    test('should return false for empty query', () {
      expect(controller.matchesSmartSearch('Product Name A', ''), isFalse);
    });

    test('should match with hyphenated words', () {
      expect(
        controller.matchesSmartSearch('well-known brand', 'well brand'),
        isTrue,
      );
    });

    test('should match single word against partial word', () {
      expect(controller.matchesSmartSearch('Product Name A', 'prod'), isTrue);
    });
  });

  group('shiftMonthWeekYear', () {
    test('selects and navigates remembered accounting months with exceptions', () async {
      await sharedPreferences.setInt(PreferencesKeys.homepageRecordsMonthStartDay, 23);
      await sharedPreferences.setStringList(
        PreferencesKeys.accountingMonthExceptions, ['2026-12-15'],
      );
      await sharedPreferences.setBool(PreferencesKeys.rememberLastTimePeriod, true);
      Future<String> addRecordOn(int day) => database.addRecord(Record(
        -10,
        'Boundary record',
        testCategory,
        DateTime.utc(2026, 12, day, 12),
        timeZoneName: 'UTC',
      ));
      final decemberRecord = await addRecordOn(14);
      final januaryRecord = await addRecordOn(15);

      await controller.selectAccountingMonth(DateTime(2026, 12));
      expect(controller.customIntervalFrom, DateTime(2026, 11, 23));
      expect(controller.customIntervalTo, DateTime(2026, 12, 14, 23, 59, 59));
      expect(controller.records.map((record) => record?.id), [decemberRecord]);
      await controller.shiftInterval(1);
      expect(controller.accountingMonthLabel, DateTime(2027, 1));
      expect(controller.customIntervalFrom, DateTime(2026, 12, 15));
      expect(controller.customIntervalTo, DateTime(2027, 1, 22, 23, 59, 59));
      expect(controller.records.map((record) => record?.id), [januaryRecord]);

      await sharedPreferences.setStringList(
        PreferencesKeys.accountingMonthExceptions, ['2026-12-16'],
      );
      final restored = TabRecordsController(onStateChanged: () {});
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.accountingMonthLabel, DateTime(2027, 1));
      expect(restored.customIntervalFrom, DateTime(2026, 12, 16));
      await restored.shiftInterval(1);
      expect(restored.customIntervalFrom, DateTime(2027, 1, 23));
    });

    test('should shift month forward by 1 with custom interval set to a full month', () async {
      // Setup: Custom interval is January 2025
      controller.customIntervalFrom = DateTime(2025, 1, 1);
      controller.customIntervalTo = getEndOfMonth(2025, 1);

      // Act: Shift forward by 1 month
      await controller.shiftInterval(1);

      // Assert: Should now be February 2025
      expect(controller.customIntervalFrom, DateTime(2025, 2, 1));
      expect(controller.customIntervalTo!.year, 2025);
      expect(controller.customIntervalTo!.month, 2);
      expect(
        controller.customIntervalTo!.day,
        28,
      ); // February has 28 days in 2025
    });

    test('should shift month backward by 1 with custom interval set to a full month', () async {
      // Setup: Custom interval is March 2025
      controller.customIntervalFrom = DateTime(2025, 3, 1);
      controller.customIntervalTo = getEndOfMonth(2025, 3);

      // Act: Shift backward by 1 month
      await controller.shiftInterval(-1);

      // Assert: Should now be February 2025
      expect(controller.customIntervalFrom, DateTime(2025, 2, 1));
      expect(controller.customIntervalTo!.year, 2025);
      expect(controller.customIntervalTo!.month, 2);
      expect(controller.customIntervalTo!.day, 28);
    });

    test(
      'should shift year forward by 1 with custom interval set to a full year',
      () async {
        // Setup: Custom interval is full year 2024
        controller.customIntervalFrom = DateTime(2024, 1, 1);
        controller.customIntervalTo = DateTime(2024, 12, 31, 23, 59);

        await sharedPreferences.setInt(
          PreferencesKeys.homepageTimeInterval,
          HomepageTimeInterval.CurrentYear.index,
        );

        // Act: Shift forward by 1 year
        await controller.shiftInterval(1);

        // Assert: Should now be 2025
        expect(controller.customIntervalFrom, DateTime(2025, 1, 1));
        expect(
          controller.customIntervalTo,
          DateTime(2025, 12, 31).add(DateTimeConstants.END_OF_DAY),
        );
      },
    );

    test(
      'should shift year backward by 1 with custom interval set to a full year',
      () async {
        // Setup: Custom interval is full year 2025
        controller.customIntervalFrom = DateTime(2025, 1, 1);
        controller.customIntervalTo = DateTime(2025, 12, 31, 23, 59);

        await sharedPreferences.setInt(
          PreferencesKeys.homepageTimeInterval,
          HomepageTimeInterval.CurrentYear.index,
        );

        // Act: Shift backward by 1 year
        await controller.shiftInterval(-1);

        // Assert: Should now be 2024
        expect(controller.customIntervalFrom, DateTime(2024, 1, 1));
        expect(
          controller.customIntervalTo,
          DateTime(2024, 12, 31).add(DateTimeConstants.END_OF_DAY),
        );
      },
    );

    test(
      'should shift week forward by 1 when HomepageTimeInterval is CurrentWeek',
      () async {
        // Setup: No custom interval, use CurrentWeek setting
        controller.customIntervalFrom = null;
        controller.customIntervalTo = null;

        await sharedPreferences.setInt(
          PreferencesKeys.homepageTimeInterval,
          HomepageTimeInterval.CurrentWeek.index,
        );
        // Pin firstDayOfWeek to Monday so getFirstDayOfWeekIndex() is deterministic
        // regardless of I18n.locale state (which may be altered by other test files).
        await sharedPreferences.setInt(
          PreferencesKeys.firstDayOfWeek,
          DateTime.monday,
        );

        // Use fixed dates to avoid any date-sensitive flakiness, and step by
        // calendar days so crossing a daylight saving transition does not
        // shift the expected week start by an hour.
        DateTime currentWeekStart = DateTime(2026, 3, 30);

        // Set a known base interval so shiftInterval uses it instead of DateTime.now().
        controller.customIntervalFrom = currentWeekStart;

        // Act: Shift forward by 1 week
        await controller.shiftInterval(1);

        // Assert: Should be next week (April 6-12, 2026)
        DateTime expectedStart = DateTime(2026, 4, 6);
        DateTime expectedEnd = DateTime(2026, 4, 12, 23, 59, 59);

        expect(controller.customIntervalFrom!.year, expectedStart.year);
        expect(controller.customIntervalFrom!.month, expectedStart.month);
        expect(controller.customIntervalFrom!.day, expectedStart.day);
        expect(controller.customIntervalTo!.year, expectedEnd.year);
        expect(controller.customIntervalTo!.month, expectedEnd.month);
        expect(controller.customIntervalTo!.day, expectedEnd.day);
      },
    );

    test('should shift week backward by 1 when HomepageTimeInterval is CurrentWeek', () async {
      // Setup: No custom interval, use CurrentWeek setting
      controller.customIntervalFrom = null;
      controller.customIntervalTo = null;

      await sharedPreferences.setInt(
        PreferencesKeys.homepageTimeInterval,
        HomepageTimeInterval.CurrentWeek.index,
      );
      // Pin firstDayOfWeek to Monday so getFirstDayOfWeekIndex() is deterministic
      // regardless of I18n.locale state (which may be altered by other test files).
      await sharedPreferences.setInt(
        PreferencesKeys.firstDayOfWeek,
        DateTime.monday,
      );

      // Use fixed dates to avoid any date-sensitive flakiness.
      // April 1, 2026 is a Wednesday. With Monday as first day,
      // the week starts March 30, 2026 (Monday).
      DateTime currentWeekStart = DateTime(2026, 3, 30);

      // Set a known base interval so shiftInterval uses it instead of DateTime.now().
      controller.customIntervalFrom = currentWeekStart;

      // Act: Shift backward by 1 week
      await controller.shiftInterval(-1);

      // Assert: Should be previous week (March 23-29, 2026)
      DateTime expectedStart = DateTime(2026, 3, 23);
      DateTime expectedEnd = DateTime(2026, 3, 29, 23, 59, 59);

      expect(controller.customIntervalFrom!.year, expectedStart.year);
      expect(controller.customIntervalFrom!.month, expectedStart.month);
      expect(controller.customIntervalFrom!.day, expectedStart.day);
      expect(controller.customIntervalTo!.year, expectedEnd.year);
      expect(controller.customIntervalTo!.month, expectedEnd.month);
      expect(controller.customIntervalTo!.day, expectedEnd.day);
    });

    test(
      'should shift month forward when HomepageTimeInterval is CurrentMonth',
      () async {
        // Setup: No custom interval, use CurrentMonth setting
        controller.customIntervalFrom = null;
        controller.customIntervalTo = null;

        await sharedPreferences.setInt(
          PreferencesKeys.homepageTimeInterval,
          HomepageTimeInterval.CurrentMonth.index,
        );

        DateTime now = DateTime.now();

        // Act: Shift forward by 1 month
        await controller.shiftInterval(1);

        // Assert: Should be next month
        DateTime expectedDateFrom = DateTime(now.year, now.month + 1, 1);
        DateTime expectedDateTo = getEndOfMonth(
          expectedDateFrom.year,
          expectedDateFrom.month,
        );
        expect(controller.customIntervalFrom, expectedDateFrom);
        expect(controller.customIntervalTo, expectedDateTo);
      },
    );

    test(
      'should shift year forward when HomepageTimeInterval is CurrentYear',
      () async {
        // Setup: No custom interval, use CurrentYear setting
        controller.customIntervalFrom = null;
        controller.customIntervalTo = null;

        await sharedPreferences.setInt(
          PreferencesKeys.homepageTimeInterval,
          HomepageTimeInterval.CurrentYear.index,
        );

        DateTime now = DateTime.now();

        // Act: Shift forward by 1 year
        await controller.shiftInterval(1);

        // Assert: Should be next year
        expect(controller.customIntervalFrom, DateTime(now.year + 1, 1, 1));
        expect(
          controller.customIntervalTo,
          DateTime(now.year + 1, 12, 31).add(DateTimeConstants.END_OF_DAY),
        );
      },
    );

    test('should update backgroundImageIndex to the new month', () async {
      // Setup: Custom interval is January
      controller.customIntervalFrom = DateTime(2025, 1, 1);
      controller.customIntervalTo = getEndOfMonth(2025, 1);

      // Act: Shift to February
      await controller.shiftInterval(1);

      // Assert: backgroundImageIndex should be February (2)
      expect(controller.backgroundImageIndex, 2);
    });

    test('should update header string when shifting', () async {
      // Setup: Custom interval is January 2025
      controller.customIntervalFrom = DateTime(2025, 1, 1);
      controller.customIntervalTo = getEndOfMonth(2025, 1);

      // Act: Shift to February
      await controller.shiftInterval(1);

      // Assert: Header should be updated (format depends on locale)
      expect(controller.header, isNotEmpty);
      expect(controller.header.toLowerCase(), contains('february'));
    });

    test('should handle shifting across year boundary', () async {
      // Setup: December 2024
      controller.customIntervalFrom = DateTime(2024, 12, 1);
      controller.customIntervalTo = getEndOfMonth(2024, 12);

      // Act: Shift forward to January 2025
      await controller.shiftInterval(1);

      // Assert: Should be January 2025
      expect(controller.customIntervalFrom, DateTime(2025, 1, 1));
      expect(controller.customIntervalTo!.year, 2025);
      expect(controller.customIntervalTo!.month, 1);
    });

    test('should handle shifting backward across year boundary', () async {
      // Setup: January 2025
      controller.customIntervalFrom = DateTime(2025, 1, 1);
      controller.customIntervalTo = getEndOfMonth(2025, 1);

      // Act: Shift backward to December 2024
      await controller.shiftInterval(-1);

      // Assert: Should be December 2024
      expect(controller.customIntervalFrom, DateTime(2024, 12, 1));
      expect(controller.customIntervalTo!.year, 2024);
      expect(controller.customIntervalTo!.month, 12);
    });

    test('shiftMonthWeekYear: Forward Shift with custom start day', () async {
      // Setup Initial State (Jan 15, 2024 to Feb 14, 2024)
      controller.customIntervalFrom = DateTime(2024, 1, 15);
      controller.customIntervalTo = DateTime(
        2024,
        2,
        14,
      ).add(DateTimeConstants.END_OF_DAY);

      // Mock settings to return Month view and Start Day 15
      await sharedPreferences.setInt(
        PreferencesKeys.homepageTimeInterval,
        HomepageTimeInterval.CurrentMonth.index,
      );

      await sharedPreferences.setInt(
        PreferencesKeys.homepageRecordsMonthStartDay,
        15,
      );

      await controller.shiftInterval(1);

      expect(controller.customIntervalFrom, DateTime(2024, 2, 15));
      expect(controller.customIntervalTo!.month, 3);
      expect(controller.customIntervalTo!.day, 14);

      expect(controller.backgroundImageIndex, 2); // February
      // Header should be range string since startDay != 1
      expect(controller.header, contains("-"));
    });

    test('shiftMonthWeekYear: Backward Shift with custom start day', () async {
      // Setup Initial State (Jan 15, 2024 to Feb 14, 2024)
      controller.customIntervalFrom = DateTime(2024, 1, 15);
      controller.customIntervalTo = DateTime(
        2024,
        2,
        14,
      ).add(DateTimeConstants.END_OF_DAY);

      // Mock settings to return Month view and Start Day 15
      await sharedPreferences.setInt(
        PreferencesKeys.homepageTimeInterval,
        HomepageTimeInterval.CurrentMonth.index,
      );

      await sharedPreferences.setInt(
        PreferencesKeys.homepageRecordsMonthStartDay,
        15,
      );

      await controller.shiftInterval(-1);

      expect(controller.customIntervalFrom, DateTime(2023, 12, 15));
      expect(controller.customIntervalTo!.year, 2024);
      expect(controller.customIntervalTo!.month, 1);
      expect(controller.customIntervalTo!.day, 14);

      expect(controller.backgroundImageIndex, 12); // December
      // Header should be range string since startDay != 1
      expect(controller.header, contains("-"));
    });

    test(
      'shiftMonthWeekYear: Clamping safety when moving to February',
      () async {
        // Setup: Start Day 31
        controller.customIntervalFrom = DateTime(2024, 1, 31);

        await sharedPreferences.setInt(
          PreferencesKeys.homepageRecordsMonthStartDay,
          31,
        );

        await controller.shiftInterval(1);

        // February only has 29 days in 2024. Start should be Feb 29.
        expect(controller.customIntervalFrom!.month, 2);
        expect(controller.customIntervalFrom!.day, 29);
      },
    );
  });

  group('_applyTransferAwareWalletFilter', () {
    final expenseCategory = Category(
      'Expense',
      iconCodePoint: 1,
      categoryType: CategoryType.expense,
      color: Colors.red,
    );
    final incomeCategory = Category(
      'Income',
      iconCodePoint: 2,
      categoryType: CategoryType.income,
      color: Colors.green,
    );

    Record expense({required int walletId, required double value}) => Record(
      value,
      'Expense',
      expenseCategory,
      DateTime(2026, 6, 1).toUtc(),
      walletId: walletId,
    );

    Record income({required int walletId, required double value}) => Record(
      value,
      'Income',
      incomeCategory,
      DateTime(2026, 6, 1).toUtc(),
      walletId: walletId,
    );

    Record transfer({
      required int sourceWalletId,
      required int destWalletId,
      required double value,
      double? transferValue,
    }) => Record(
      value,
      'Transfer',
      expenseCategory,
      DateTime(2026, 6, 1).toUtc(),
      walletId: sourceWalletId,
      transferWalletId: destWalletId,
      transferValue: transferValue,
    );

    test('empty wallet set returns nothing', () {
      final records = [
        expense(walletId: 1, value: -50),
        transfer(sourceWalletId: 1, destWalletId: 2, value: -30),
      ];
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        records,
        {},
      );
      expect(result, isEmpty);
    });

    test('non-transfer records for unselected wallet are excluded', () {
      final records = [
        expense(walletId: 1, value: -50),
        income(walletId: 2, value: 100),
      ];
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        records,
        {1},
      );
      expect(result, hasLength(1));
      expect(result.first!.walletId, 1);
    });

    test('filter by source wallet: transfer included with original value', () {
      final records = [
        expense(walletId: 1, value: -50),
        income(walletId: 2, value: 100),
        transfer(sourceWalletId: 1, destWalletId: 2, value: -30),
      ];
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        records,
        {1},
      );
      expect(result, hasLength(2));
      final t = result[1]!;
      expect(t.value, -30);
      expect(t.walletId, 1);
      expect(t.transferWalletId, 2);
      expect(t.isDestinationTransferView, false);
      // Only the source wallet is in view: color by sign (red), not neutral.
      expect(t.isSingleSideTransferView, true);
    });

    test('filter by destination wallet: transfer shown as positive, wallet IDs unchanged', () {
      final records = [
        expense(walletId: 1, value: -50),
        income(walletId: 2, value: 100),
        transfer(sourceWalletId: 1, destWalletId: 2, value: -30),
      ];
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        records,
        {2},
      );
      expect(result, hasLength(2));
      final t = result[1]!;
      // value becomes positive received amount
      expect(t.value, 30);
      // wallet IDs are NOT swapped — source and destination remain correct
      expect(t.walletId, 1);
      expect(t.transferWalletId, 2);
      expect(t.isDestinationTransferView, true);
      // Only the destination wallet is in view: color by sign (green).
      expect(t.isSingleSideTransferView, true);
      // original record was not mutated
      expect(records[2].isDestinationTransferView, false);
      expect(records[2].isSingleSideTransferView, false);
    });

    test('cross-currency transfer: destination view uses transferValue, wallet IDs unchanged', () {
      // 100 USD leaving wallet 1, 90 EUR arriving at wallet 2
      final records = [
        transfer(
          sourceWalletId: 1,
          destWalletId: 2,
          value: -100,
          transferValue: 90,
        ),
      ];
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        records,
        {2},
      );
      expect(result, hasLength(1));
      final t = result.first!;
      expect(t.value, 90); // transferValue, not negated source value
      // wallet IDs unchanged — currency widget uses transferWalletId for dest currency
      expect(t.walletId, 1);
      expect(t.transferWalletId, 2);
      expect(t.isDestinationTransferView, true);
    });

    test('same-currency transfer: destination view uses value.abs() when transferValue is null', () {
      final records = [
        transfer(sourceWalletId: 1, destWalletId: 2, value: -75),
      ];
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        records,
        {2},
      );
      expect(result.first!.value, 75);
    });

    test(
      'both wallets selected: transfer appears once with source perspective',
      () {
        final records = [
          expense(walletId: 1, value: -50),
          income(walletId: 2, value: 100),
          transfer(sourceWalletId: 1, destWalletId: 2, value: -30),
        ];
        final result = TabRecordsController.applyTransferAwareWalletFilter(
          records,
          {1, 2},
        );
        expect(result, hasLength(3));
        final t = result[2]!;
        // Source perspective: unchanged
        expect(t.value, -30);
        expect(t.walletId, 1);
        expect(t.transferWalletId, 2);
        expect(t.isDestinationTransferView, false);
        // Both wallets are in view: neutral color, not red or green.
        expect(t.isSingleSideTransferView, false);
      },
    );

    test('transfer with null value does not crash, value stays null', () {
      final t = Record(
        null,
        'Null transfer',
        expenseCategory,
        DateTime(2026, 6, 1).toUtc(),
        walletId: 1,
        transferWalletId: 2,
      );
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        [t],
        {2},
      );
      expect(result, hasLength(1));
      expect(result.first!.value, null);
      expect(result.first!.isDestinationTransferView, true);
    });

    test('null record in list is skipped', () {
      final result = TabRecordsController.applyTransferAwareWalletFilter(
        [null],
        {1},
      );
      expect(result, isEmpty);
    });
  });

  group('isPastPeriodEnd', () {
    test('a past month end is before today', () {
      final now = DateTime(2026, 7, 7);
      final intervalTo = DateTime(2026, 5, 31, 23, 59, 59);
      expect(TabRecordsController.isPastPeriodEnd(intervalTo, now), isTrue);
    });

    test(
      'the current month end (today still within the month) is not past',
      () {
        final now = DateTime(2026, 7, 7);
        final intervalTo = DateTime(2026, 7, 31, 23, 59, 59);
        expect(TabRecordsController.isPastPeriodEnd(intervalTo, now), isFalse);
      },
    );

    test('a period ending exactly at the start of today is not past', () {
      final now = DateTime(2026, 7, 7, 15, 30);
      final intervalTo = DateTime(2026, 7, 7, 0, 0, 0);
      expect(TabRecordsController.isPastPeriodEnd(intervalTo, now), isFalse);
    });

    test('a period ending yesterday at 23:59:59 is past', () {
      final now = DateTime(2026, 7, 7, 0, 30);
      final intervalTo = DateTime(2026, 7, 6, 23, 59, 59);
      expect(TabRecordsController.isPastPeriodEnd(intervalTo, now), isTrue);
    });

    test('a future period end is not past', () {
      final now = DateTime(2026, 7, 7);
      final intervalTo = DateTime(2026, 12, 31, 23, 59, 59);
      expect(TabRecordsController.isPastPeriodEnd(intervalTo, now), isFalse);
    });
  });

  group('point-in-time wallet balance for past periods', () {
    final testCategory2 = Category(
      'Test Category',
      iconCodePoint: 1,
      categoryType: CategoryType.expense,
      color: Colors.blue,
    );

    Future<void> _insertRecord(
      int walletId,
      double value,
      DateTime datetime,
    ) async {
      final sqliteDb = database as SqliteDatabase;
      final rawDb = (await sqliteDb.database)!;
      await rawDb.rawInsert(
        """
        INSERT INTO records (id, title, value, datetime, timezone, category_name, category_type, wallet_id)
        VALUES ('${Uuid().v4()}', 'Record', ?, ?, 'UTC', ?, ?, ?)
      """,
        [
          value,
          datetime.toUtc().millisecondsSinceEpoch,
          testCategory2.name,
          testCategory2.categoryType!.index,
          walletId,
        ],
      );
    }

    test('a past period shows the balance as of its end, excluding records dated after it', () async {
      // Select "Value at the end of the time interval" (mode 1) so past
      // periods use a point-in-time snapshot.
      await sharedPreferences.setInt(PreferencesKeys.walletBalanceMode, 1);

      final walletId = await database.addWallet(
        Wallet('Test Wallet', initialAmount: 100.0),
      );

      // Always-in-the-past reference period, computed relative to "now" so
      // this test doesn't rot.
      final now = DateTime.now();
      final periodMonthDate = DateTime(now.year, now.month - 3, 1);
      final periodFrom = DateTime(
        periodMonthDate.year,
        periodMonthDate.month,
        1,
      );
      final periodTo = getEndOfMonth(
        periodMonthDate.year,
        periodMonthDate.month,
      );

      await _insertRecord(
        walletId,
        -30.0,
        periodFrom.add(const Duration(days: 5)),
      );
      // Dated after the period end (but still in the past relative to "now").
      await _insertRecord(
        walletId,
        -1000.0,
        periodTo.add(const Duration(days: 10)),
      );

      controller.updateCustomInterval(periodFrom, periodTo, 'Test Period');
      await controller.updateRecurrentRecordsAndFetchRecords();

      expect(controller.balanceAsOfDate, isNotNull);
      final wallet = controller.allWallets.firstWhere((w) => w.id == walletId);
      // balance = initial(100) + in-period record(-30) = 70, excludes -1000
      expect(wallet.balance, closeTo(70.0, 0.001));
    });

    test('the current month keeps the live balance, including same-month records dated after today', () async {
      final walletId = await database.addWallet(
        Wallet('Test Wallet', initialAmount: 100.0),
      );
      final now = DateTime.now();
      final periodFrom = DateTime(now.year, now.month, 1);
      final periodTo = getEndOfMonth(now.year, now.month);

      // A persisted record dated later in the current month (relative to
      // "now", it may be in the future, but it's already in the DB — same as
      // if the user manually pre-entered it).
      final laterThisMonth = periodTo.isAfter(now.add(const Duration(days: 1)))
          ? now.add(const Duration(days: 1))
          : periodTo;
      await _insertRecord(walletId, -40.0, laterThisMonth);

      controller.updateCustomInterval(periodFrom, periodTo, 'This Month');
      await controller.updateRecurrentRecordsAndFetchRecords();

      expect(controller.balanceAsOfDate, isNull);
      final wallet = controller.allWallets.firstWhere((w) => w.id == walletId);
      // balance = initial(100) + record(-40) = 60, matching today's live
      // (unbounded) behavior — the record isn't excluded just because it's
      // dated a day after "now".
      expect(wallet.balance, closeTo(60.0, 0.001));
    });

    test('mode 0 (always the latest value, the default): a past period shows the live balance', () async {
      // Leave walletBalanceMode at its default (0 = "Always the latest value").
      final walletId = await database.addWallet(
        Wallet('Test Wallet', initialAmount: 100.0),
      );

      final now = DateTime.now();
      final periodMonthDate = DateTime(now.year, now.month - 3, 1);
      final periodFrom = DateTime(
        periodMonthDate.year,
        periodMonthDate.month,
        1,
      );
      final periodTo = getEndOfMonth(
        periodMonthDate.year,
        periodMonthDate.month,
      );

      await _insertRecord(
        walletId,
        -30.0,
        periodFrom.add(const Duration(days: 5)),
      );
      // Dated after the period end; still included in the live balance.
      await _insertRecord(
        walletId,
        -1000.0,
        periodTo.add(const Duration(days: 10)),
      );

      controller.updateCustomInterval(periodFrom, periodTo, 'Test Period');
      await controller.updateRecurrentRecordsAndFetchRecords();

      // No snapshot: the live (current) balance is shown even for a past period.
      expect(controller.balanceAsOfDate, isNull);
      final wallet = controller.allWallets.firstWhere((w) => w.id == walletId);
      expect(wallet.balance, closeTo(-930.0, 0.001));
    });

    test('when wallets are disabled, no wallets are loaded and the balance stays live', () async {
      final walletId = await database.addWallet(
        Wallet('Test Wallet', initialAmount: 100.0),
      );

      final now = DateTime.now();
      final periodMonthDate = DateTime(now.year, now.month - 3, 1);
      final periodFrom = DateTime(
        periodMonthDate.year,
        periodMonthDate.month,
        1,
      );
      final periodTo = getEndOfMonth(
        periodMonthDate.year,
        periodMonthDate.month,
      );

      await _insertRecord(
        walletId,
        -30.0,
        periodFrom.add(const Duration(days: 5)),
      );

      await sharedPreferences.setBool(PreferencesKeys.walletsEnabled, false);
      controller.updateCustomInterval(periodFrom, periodTo, 'Test Period');
      await controller.updateRecurrentRecordsAndFetchRecords();

      expect(controller.balanceAsOfDate, isNull);
      expect(controller.allWallets, isEmpty);
      expect(controller.selectedWallets, isEmpty);
    });
  });

  group('recurrent records and overlapping refreshes', () {
    test('overlapping refreshes triggered by the lifecycle store the due '
        'record once', () async {
      // The records page refreshes after cold start, on resume and on tab
      // changes without awaiting the previous refresh, so several refreshes
      // can run at the same time (discussion #463).
      final now = DateTime.now();
      final startOfToday = DateTime(now.year, now.month, now.day);
      await database.addRecurrentRecordPattern(
        RecurrentRecordPattern(
          1500.0,
          'IG Metall',
          testCategory,
          startOfToday.toUtc(),
          RecurrentPeriod.EveryMonth,
        ),
      );

      await Future.wait([
        controller.updateRecurrentRecordsAndFetchRecords(),
        controller.updateRecurrentRecordsAndFetchRecords(),
        controller.updateRecurrentRecordsAndFetchRecords(),
      ]);

      final stored = await database.getAllRecords();
      final storedToday = stored.where((record) {
        final local = record!.dateTime;
        return local.year == now.year &&
            local.month == now.month &&
            local.day == now.day;
      }).toList();
      expect(stored.length, 1,
          reason: 'The record that manifested today must be stored once');
      expect(storedToday.length, 1);

      // The list rendered on the records page must show it once as well.
      final shown = controller.records.where((record) =>
          record!.title == 'IG Metall' &&
          record.dateTime.year == now.year &&
          record.dateTime.month == now.month &&
          record.dateTime.day == now.day);
      expect(shown.length, 1);
    });
  });

  group('future recurrent transfers in wallet balances', () {
    test('a planned same-currency transfer moves money between both wallets '
        'without changing the combined balance', () async {
      final sourceId = await database.addWallet(
        Wallet('Wallet 1', initialAmount: 0.0),
      );
      final destId = await database.addWallet(
        Wallet('Wallet 2', initialAmount: 0.0),
      );

      // Same-currency transfers leave transferValue null; only the source
      // value (-100) carries the amount. The destination must still be
      // credited, exactly like the persisted-balance SQL query does with
      // ABS(COALESCE(transfer_value, value)).
      await database.addRecurrentRecordPattern(
        RecurrentRecordPattern(
          -100.0,
          'Transfer',
          testCategory,
          DateTime.utc(2027, 1, 9),
          RecurrentPeriod.EveryTwoWeeks,
          walletId: sourceId,
          transferWalletId: destId,
        ),
      );

      controller.updateCustomInterval(
        DateTime(2027, 1, 1),
        getEndOfMonth(2027, 1),
        'January 2027',
      );
      await controller.updateRecurrentRecordsAndFetchRecords();

      final source = controller.allWallets.firstWhere((w) => w.id == sourceId);
      final dest = controller.allWallets.firstWhere((w) => w.id == destId);

      // Jan 9 and Jan 23, 2027: two planned transfers of 100 each.
      expect(source.balance, closeTo(-200.0, 0.001));
      expect(dest.balance, closeTo(200.0, 0.001));

      // An internal transfer must not change the "All accounts" total.
      expect(controller.totalWalletsBalance, closeTo(0.0, 0.001));
    });
  });

  group('tag filter logic', () {
    Record taggedRecord(String title, Set<String> tags) => Record(
          -10.0,
          title,
          testCategory,
          DateTime.utc(2026, 1, 15),
          timeZoneName: 'UTC',
          tags: tags,
        );

    setUp(() {
      controller.records = [
        taggedRecord('Bike', {'leisure'}),
        taggedRecord('Groceries', {'routine'}),
        taggedRecord('Both', {'leisure', 'routine'}),
        taggedRecord('Coffee', {}),
      ];
    });

    test('AND requires every selected tag', () {
      controller.selectedTags = ['leisure', 'routine'];

      controller.filterRecords();

      expect(
        controller.filteredRecords.map((record) => record?.title),
        ['Both'],
      );
    });

    test('OR matches any selected tag', () {
      controller.selectedTags = ['leisure', 'routine'];
      controller.tagLogic = TagLogic.or;

      controller.filterRecords();

      expect(
        controller.filteredRecords.map((record) => record?.title),
        ['Bike', 'Groceries', 'Both'],
      );
    });

    test('NOT matches records carrying none of the tags', () {
      controller.selectedTags = ['leisure'];
      controller.tagLogic = TagLogic.not;

      controller.filterRecords();

      expect(
        controller.filteredRecords.map((record) => record?.title),
        ['Groceries', 'Coffee'],
      );
    });

    test('NOT ALL matches records missing at least one tag', () {
      controller.selectedTags = ['leisure', 'routine'];
      controller.tagLogic = TagLogic.notAll;

      controller.filterRecords();

      expect(
        controller.filteredRecords.map((record) => record?.title),
        ['Bike', 'Groceries', 'Coffee'],
      );
    });

  });

  group('forecast history filters', () {
    test('applies the active category filter', () async {
      final salary = Category('Salary', categoryType: CategoryType.income);
      final bonus = Category('Bonus', categoryType: CategoryType.income);
      final now = DateTime.now().toUtc();
      await database.addRecord(Record(
        1200.0,
        'salary',
        salary,
        now.subtract(const Duration(days: 40)),
        timeZoneName: 'UTC',
      ));
      await database.addRecord(Record(
        300.0,
        'bonus',
        bonus,
        now.subtract(const Duration(days: 70)),
        timeZoneName: 'UTC',
      ));

      controller.selectedCategories = [salary];

      final history = await controller.loadForecastHistory();

      expect(history.map((record) => record?.title), ['salary']);
    });

    test('applies the active tag and wallet filters', () async {
      final walletA = await database.addWallet(Wallet('Wallet A'));
      final walletB = await database.addWallet(Wallet('Wallet B'));
      final now = DateTime.now().toUtc();
      final category = Category('Filtered', categoryType: CategoryType.income);

      await database.addRecord(Record(
        100.0,
        'matching',
        category,
        now.subtract(const Duration(days: 20)),
        timeZoneName: 'UTC',
        walletId: walletA,
        tags: {'work'},
      ));
      await database.addRecord(Record(
        200.0,
        'wrong wallet',
        category,
        now.subtract(const Duration(days: 25)),
        timeZoneName: 'UTC',
        walletId: walletB,
        tags: {'work'},
      ));
      await database.addRecord(Record(
        300.0,
        'wrong tag',
        category,
        now.subtract(const Duration(days: 30)),
        timeZoneName: 'UTC',
        walletId: walletA,
        tags: {'personal'},
      ));

      controller.selectedWallets = [Wallet('Wallet A', id: walletA)];
      controller.selectedTags = ['work'];
      controller.tagLogic = TagLogic.and;

      final history = await controller.loadForecastHistory();

      expect(history.map((record) => record?.title), ['matching']);
    });
  });

  group('remember last time period', () {
    test('restores the saved custom interval when enabled', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PreferencesKeys.rememberLastTimePeriod, true);
      final from = DateTime(2025, 2, 10);
      final to = DateTime(2025, 3, 20, 23, 59);
      await controller.updateCustomInterval(from, to, 'Saved period');

      final restored = TabRecordsController(onStateChanged: () {});
      await restored.initialize();

      expect(restored.customIntervalFrom, from);
      expect(restored.customIntervalTo, to);
      expect(restored.header, 'Saved period');
    });

    test('ignores the saved interval when disabled (default)', () async {
      final from = DateTime(2025, 2, 10);
      final to = DateTime(2025, 3, 20, 23, 59);
      await controller.updateCustomInterval(from, to, 'Saved period');

      final restored = TabRecordsController(onStateChanged: () {});
      await restored.initialize();

      expect(restored.customIntervalFrom, isNull);
      expect(restored.customIntervalTo, isNull);
      expect(restored.header, isNot('Saved period'));
    });

    test('resetting to the default period clears the remembered one',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(PreferencesKeys.rememberLastTimePeriod, true);
      await controller.updateCustomInterval(
          DateTime(2025, 2, 10), DateTime(2025, 3, 20), 'Saved period');
      await controller.resetHomepageInterval();

      final restored = TabRecordsController(onStateChanged: () {});
      await restored.initialize();

      expect(restored.customIntervalFrom, isNull);
      expect(restored.customIntervalTo, isNull);
    });
  });
}
