import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/service-config.dart';
import 'package:timezone/data/latest_all.dart'
    as tz; // Required for timezone tests
import 'package:timezone/timezone.dart' as tz;

// A helper category for use in tests
final testCategory = Category(
  'Groceries',
  color: Colors.green,
  categoryType: CategoryType.expense,
);

void main() {
  // Initialize timezones once for all tests in this file
  tz.initializeTimeZones();

  group('Record', () {
    test('main constructor should correctly initialize all properties', () {
      // Use a fixed UTC time and a specific timezone name for predictable tests.
      const timeZoneName = 'America/Buenos_Aires';
      final nowUtc = DateTime.utc(2025, 8, 2, 12, 0, 0);

      final record = Record(
        150.0,
        'Lunch',
        testCategory,
        nowUtc,
        timeZoneName: timeZoneName,
        id: '1',
        description: 'Lunch at the cafe',
        recurrencePatternId: 'pattern-1',
        tags: ['food', 'lunch'].toSet(),
      );

      expect(record.id, '1');
      expect(record.value, 150.0);
      expect(record.title, 'Lunch');
      expect(record.category, testCategory);
      // The stored datetime should be the UTC datetime
      expect(record.utcDateTime, nowUtc);
      // The stored timezone should be the provided name
      expect(record.timeZoneName, timeZoneName);
      expect(record.description, 'Lunch at the cafe');
      expect(record.recurrencePatternId, 'pattern-1');
      expect(record.tags, ['food', 'lunch']);

      // We can also test the localDateTime getter
      final expectedLocal = tz.TZDateTime.from(
        nowUtc,
        tz.getLocation(timeZoneName),
      );
      expect(record.localDateTime, expectedLocal);
      expect(record.dateTime, expectedLocal);
    });

    test('supports an uncategorized transfer through serialization', () {
      final record = Record(
        -125.0,
        null,
        null,
        DateTime.utc(2026, 1, 2, 12),
        walletId: 1,
        transferWalletId: 2,
      );

      final map = record.toMap();
      map['category'] = null;
      final restored = Record.fromMap(map);

      expect(restored.category, isNull);
      expect(restored.isTransfer, isTrue);
      expect(restored.walletId, 1);
      expect(restored.transferWalletId, 2);
      expect(restored.value, -125.0);
    });

    test('constructor should default timeZoneName to ServiceConfig.localTimezone if null', () {
      final nowUtc = DateTime.utc(2025, 8, 2, 12, 0, 0);
      final record = Record(
        50.0,
        'Books',
        testCategory,
        nowUtc,
        id: '2',
        timeZoneName: null, // Explicitly pass null
      );

      // The timeZoneName should be set to the default from ServiceConfig
      expect(record.timeZoneName, ServiceConfig.localTimezone);
    });

    group('Serialization/Deserialization (toMap/fromMap)', () {
      test('should correctly serialize and deserialize a fully populated record', () {
        const timeZoneName = 'Asia/Tokyo';
        final fixedUtcTime = DateTime.utc(2023, 10, 26, 3, 0, 0);

        // Mock a category for the test, similar to the real one
        final testCategoryForMap = Category(
          'Rent',
          color: Colors.blue,
          categoryType: CategoryType.expense,
        );

        final record = Record(
          80.50,
          'Internet Bill',
          testCategoryForMap,
          fixedUtcTime,
          timeZoneName: timeZoneName,
          id: '10',
          description: 'Monthly internet provider bill',
          recurrencePatternId: 'internet-pattern-1',
          tags: ['bill', 'home'].toSet(),
        );

        final map = record.toMap();
        // The `fromMap` constructor expects the category object,
        // so we need to pass a mock category that matches the serialized data.
        map['category'] = testCategoryForMap;
        final decodedRecord = Record.fromMap(map);

        expect(decodedRecord.id, '10');
        expect(decodedRecord.value, 80.50);
        expect(decodedRecord.title, 'Internet Bill');
        expect(decodedRecord.category?.name, testCategoryForMap.name);
        expect(
          decodedRecord.category?.categoryType,
          testCategoryForMap.categoryType,
        );
        expect(decodedRecord.description, 'Monthly internet provider bill');
        expect(decodedRecord.recurrencePatternId, 'internet-pattern-1');
        // Note: tags are stored in a separate join table and are not included
        // in toMap(), so they do not survive a toMap()/fromMap() round-trip.

        // Crucial test for UTC datetime and timezone name
        expect(decodedRecord.utcDateTime, fixedUtcTime);
        expect(decodedRecord.timeZoneName, timeZoneName);
      });

      test('should serialize and deserialize transferValue', () {
        final category = Category(
          'Transfer',
          categoryType: CategoryType.expense,
        );
        final utcTime = DateTime.utc(2024, 1, 1, 12, 0, 0);

        final record = Record(
          -100.0,
          'USD to EUR',
          category,
          utcTime,
          walletId: 1,
          transferWalletId: 2,
          transferValue: 92.0,
        );

        final map = record.toMap();
        expect(map['transfer_value'], 92.0);
        expect(map['transfer_wallet_id'], 2);

        map['category'] = category;
        final decoded = Record.fromMap(map);
        expect(decoded.transferValue, 92.0);
        expect(decoded.transferWalletId, 2);
        expect(decoded.isTransfer, true);
      });

      test('should handle null transferValue', () {
        final category = Category('Food', categoryType: CategoryType.expense);
        final utcTime = DateTime.utc(2024, 1, 1, 12, 0, 0);

        final record = Record(-50.0, 'Lunch', category, utcTime, walletId: 1);

        final map = record.toMap();
        expect(map['transfer_value'], isNull);
        expect(map['transfer_wallet_id'], isNull);

        map['category'] = category;
        final decoded = Record.fromMap(map);
        expect(decoded.transferValue, isNull);
        expect(decoded.isTransfer, false);
      });
    });

    group('Getters', () {
      test('date getter should return the date in YYYYMMDD format in the local timezone', () {
        // Set up a record with a timezone where the date will be different from UTC
        // UTC: 2025-08-02 23:00:00
        // Asia/Tokyo: 2025-08-03 08:00:00 (+9 hours)
        const timeZoneName = 'Asia/Tokyo';
        final utcDateTime = DateTime.utc(2025, 8, 2, 23, 0, 0);

        final record = Record(
          10.0,
          'Coffee',
          testCategory,
          utcDateTime,
          timeZoneName: timeZoneName,
        );

        // Check the local date representation.
        // We expect the local date to be August 3rd, not August 2nd.
        expect(record.localDateTime.year, 2025);
        expect(record.localDateTime.month, 8);
        expect(record.localDateTime.day, 3);

        // Test the formatted 'date' string
        expect(record.date, '20250803');
      });
    });
  });
}
