import 'package:flutter_test/flutter_test.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/services/database/sqlite-migration-service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('migration to 38 adds refund_of_record_id to records', () async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        singleInstance: false,
        version: 37,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE records (
              id TEXT PRIMARY KEY NOT NULL,
              datetime INTEGER,
              timezone TEXT,
              value REAL,
              title TEXT,
              description TEXT,
              category_name TEXT,
              category_type INTEGER,
              recurrence_id TEXT,
              wallet_id INTEGER,
              transfer_wallet_id INTEGER,
              transfer_value REAL,
              profile_id INTEGER
            )
          ''');
          await db.insert('records', {
            'id': 'r1',
            'datetime': DateTime.utc(2026, 7, 1).millisecondsSinceEpoch,
            'timezone': 'UTC',
            'value': -50.0,
            'title': 'Old',
            'category_name': 'Food',
            'category_type': 0,
          });
        },
      ),
    );

    await SqliteMigrationService.onUpgrade(db, 37, 38);
    final info = await db.rawQuery('PRAGMA table_info(records)');
    final names = info.map((row) => row['name']).toSet();
    expect(names.contains('refund_of_record_id'), isTrue);
    final rows = await db.query('records');
    expect(rows.single['refund_of_record_id'], isNull);
    await db.close();
  });

  test('Record map persists refundOfRecordId', () {
    final record = Record(
      -50.0,
      'Original',
      null,
      DateTime.utc(2026, 7, 1),
      id: 'r1',
    );
    final refund = Record(
      50.0,
      'Original',
      null,
      DateTime.utc(2026, 7, 2),
      id: 'r2',
      refundOfRecordId: record.id,
      timeZoneName: 'UTC',
    );
    final map = refund.toMap();
    expect(map['refund_of_record_id'], 'r1');
    final restored = Record.fromMap({...map, 'timezone': 'UTC'});
    expect(restored.refundOfRecordId, 'r1');
    expect(restored.isRefund, isTrue);
  });
}
