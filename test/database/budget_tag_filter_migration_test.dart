import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/tag-logic.dart';
import 'package:piggybank/services/database/sqlite-migration-service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'budget tag migrations preserve old NOT filters',
    () async {
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 35,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE budgets (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              target_amount REAL NOT NULL,
              budget_type INTEGER NOT NULL,
              start_date INTEGER NOT NULL,
              end_date INTEGER,
              recurrent_period INTEGER,
              custom_interval_value INTEGER,
              custom_interval_unit INTEGER,
              category_names TEXT NOT NULL DEFAULT '[]',
              tags TEXT NOT NULL DEFAULT '[]',
              wallet_ids TEXT NOT NULL DEFAULT '[]',
              category_tag_or_logic INTEGER NOT NULL DEFAULT 1,
              tag_or_logic INTEGER NOT NULL DEFAULT 0,
              is_archived INTEGER NOT NULL DEFAULT 0,
              profile_id INTEGER,
              timezone TEXT
            )
          ''');
          },
        ),
      );
      addTearDown(db.close);

      final base = {
        'target_amount': 100.0,
        'budget_type': 0,
        'start_date': DateTime(2026, 1, 1).toUtc().millisecondsSinceEpoch,
      };
      await db.insert('budgets', {
        ...base,
        'name': 'Old NOT budget',
        'tags': jsonEncode(['exceptional']),
        'tag_or_logic': TagLogic.not.index,
      });
      await db.insert('budgets', {
        ...base,
        'name': 'Old OR budget',
        'tags': jsonEncode(['a', 'b']),
        'tag_or_logic': TagLogic.or.index,
      });

      await SqliteMigrationService.onUpgrade(db, 35, 38);

      final rows = await db.query('budgets', orderBy: 'id');
      final migratedNot = Budget.fromMap(Map<String, dynamic>.from(rows[0]));
      expect(migratedNot.tags, isEmpty);
      expect(migratedNot.legacyExcludedTags, ['exceptional']);
      expect(migratedNot.legacyExcludedTagLogic, TagLogic.not);

      final migratedOr = Budget.fromMap(Map<String, dynamic>.from(rows[1]));
      expect(migratedOr.tags, ['a', 'b']);
      expect(migratedOr.tagLogic, TagLogic.or);
      expect(migratedOr.legacyExcludedTags, isEmpty);
      expect(rows[1]['follows_accounting_month'], 0);
      expect(migratedOr.followsAccountingMonth, isFalse);
      await db.update(
        'budgets',
        {'follows_accounting_month': 1},
        where: 'id = ?',
        whereArgs: [migratedOr.id],
      );
      final updated = await db.query(
        'budgets',
        where: 'id = ?',
        whereArgs: [migratedOr.id],
      );
      expect(Budget.fromMap(updated.single).followsAccountingMonth, isTrue);
    },
  );
}
