import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:piggybank/i18n.dart';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:piggybank/helpers/datetime-utility-functions.dart';
import 'package:piggybank/models/budget.dart';
import 'package:piggybank/models/category-type.dart';
import 'package:piggybank/models/category.dart';
import 'package:piggybank/models/record.dart';
import 'package:piggybank/models/recurrent-record-pattern.dart';
import 'package:piggybank/services/database/database-interface.dart';
import 'package:piggybank/services/database/sqlite-migration-service.dart';
import 'package:piggybank/settings/constants/preferences-keys.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:uuid/uuid.dart';

import '../../models/profile.dart';
import '../../models/record-tag-association.dart';
import '../../models/wallet.dart';
import '../logger.dart';
import '../profile-service.dart';
import 'exceptions.dart';

/// Fields the batch duplicate check compares when deciding whether two
/// records are the same record stored twice.
typedef _RecordDuplicateSignature = (
  int datetime,
  double? value,
  String? title,
  String? categoryName,
  int? categoryType,
  int? walletId,
  int? profileId,
  String description,
);

class SqliteDatabase implements DatabaseInterface {
  /// SqliteDatabase is an implementation of DatabaseService using sqlite3 database.
  /// It is implemented using Singleton pattern.
  ///
  static final _logger = Logger.withClass(SqliteDatabase);

  SqliteDatabase._privateConstructor();
  static final SqliteDatabase instance = SqliteDatabase._privateConstructor();
  static int get version => 37;
  static Database? _db;

  static const String databaseFileName = 'movements.db';

  /// SQLite journal sidecars that may sit next to the database file.
  static const List<String> _journalSuffixes = ['-wal', '-shm', '-journal'];

  /// Called after every database write (set by whoever consumes the
  /// notifications, e.g. the automatic database copy). Fire-and-forget:
  /// listeners must never throw.
  static void Function()? onDatabaseChanged;

  static final ValueNotifier<int> dataChangeNotifier = ValueNotifier(0);

  static void _notifyDatabaseChanged() {
    try {
      onDatabaseChanged?.call();
    } catch (e, st) {
      _logger.handle(e, st, 'Database change listener failed');
    }
    try {
      dataChangeNotifier.value++;
    } catch (e, st) {
      _logger.handle(e, st, 'Database change notifier failed');
    }
  }

  /// For testing only: allows setting a custom database instance
  @visibleForTesting
  static void setDatabaseForTesting(Database? db) {
    _db = db;
  }

  Future<Database?> get database async {
    if (_db != null) return _db;

    // if _database is null we instantiate it
    _db = await init();
    return _db;
  }

  /// Directory holding the database file: the user-picked custom folder
  /// when one is set (desktop only), otherwise the platform default.
  /// A custom folder that no longer exists falls back to the default so a
  /// stale preference can never prevent the app from starting.
  static Future<String> getDatabaseDirectory() async {
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      final prefs = await SharedPreferences.getInstance();
      final custom = prefs.getString(PreferencesKeys.databaseFolderPath);
      if (custom != null && custom.isNotEmpty) {
        if (await Directory(custom).exists()) {
          return custom;
        }
        _logger.warning(
          'Custom database folder is gone, using the default location: $custom',
        );
      }
      // For desktop platforms, use application documents directory
      // This ensures we write to a writable location, not inside AppImage mount
      final appDocDir = await getApplicationDocumentsDirectory();
      final databasePath = join(appDocDir.path, 'oinkoin');
      // Create directory if it doesn't exist
      final dir = Directory(databasePath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return databasePath;
    } else {
      // For mobile platforms, use the default sqflite path
      return await getDatabasesPath();
    }
  }

  /// Copies the active database file (plus any journal sidecars) into
  /// [targetDir], creating it if needed. Returns false when there is
  /// nothing to copy or the copy fails. Never touches preferences and
  /// never deletes the source: callers switch over on success.
  static Future<bool> relocateDatabase(String targetDir) async {
    try {
      final currentDir = await getDatabaseDirectory();
      final currentFile = File(join(currentDir, databaseFileName));
      if (!await currentFile.exists()) {
        _logger.warning('No database file to relocate at ${currentFile.path}');
        return false;
      }
      final target = Directory(targetDir);
      if (join(target.path, databaseFileName) == currentFile.path) {
        return true;
      }
      if (!await target.exists()) {
        await target.create(recursive: true);
      }
      for (final suffix in ['', ..._journalSuffixes]) {
        final source = File('${currentFile.path}$suffix');
        if (await source.exists()) {
          await source.copy(join(target.path, '$databaseFileName$suffix'));
        }
      }
      _logger.info('Database relocated to ${target.path}');
      return true;
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to relocate database to $targetDir');
      return false;
    }
  }

  /// Creates a consistent snapshot of the live database in a temporary
  /// file using `VACUUM INTO`, which is safe to copy while the app runs
  /// (unlike copying the live file, which can catch a partial write or
  /// an uncheckpointed journal). Returns null when the snapshot fails;
  /// callers must not fail their own operation because of it.
  static Future<File?> createDatabaseSnapshot() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final snapshot = File(join(
        tempDir.path,
        'oinkoin_snapshot_${DateTime.now().millisecondsSinceEpoch}.db',
      ));
      final db = await instance.database;
      if (db == null) {
        _logger.warning('No open database to snapshot');
        return null;
      }
      final escapedPath = snapshot.path.replaceAll("'", "''");
      await db.execute("VACUUM INTO '$escapedPath'");
      return snapshot;
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to create database snapshot');
      return null;
    }
  }

  Future<Database> init() async {
    File? preMigrationSnapshot;
    String? databasePath;
    try {
      _logger.info('Initializing database...');

      // Initialize FFI for desktop platforms (Linux, Windows, macOS)
      if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
        _logger.debug('Initializing sqflite FFI for desktop platform');
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
      }

      databasePath = await getDatabaseDirectory();
      String _path = join(databasePath, databaseFileName);
      _logger.debug('Database path: $_path');

      // Best effort: a copy is taken before a schema change so that the data
      // survives a migration that commits bad changes. It is not a downgrade
      // path (a downgrade is not supported), so a copy that cannot be written
      // only costs the safety net and never blocks the upgrade.
      preMigrationSnapshot = await _prepareForMigration(_path);

      var db = await databaseFactory.openDatabase(
        _path,
        options: OpenDatabaseOptions(
          version: version,
          onCreate: SqliteMigrationService.onCreate,
          onUpgrade: SqliteMigrationService.onUpgrade,
        ),
      );
      _logger.info('Database initialized successfully (version: $version)');
      return db;
    } catch (e, st) {
      if (preMigrationSnapshot != null && databasePath != null) {
        try {
          await restorePreMigrationSnapshot(
              join(databasePath, databaseFileName), preMigrationSnapshot);
        } catch (restoreError, restoreStackTrace) {
          _logger.handle(restoreError, restoreStackTrace,
              'Failed to restore the pre-migration database copy');
        }
      }
      _logger.handle(e, st, 'Failed to initialize database');
      rethrow;
    }
  }

  /// Suffix of the copy taken next to the database before its schema changes.
  static const String preMigrationSnapshotSuffix = '.pre_migration_v';

  /// How long a pre-migration copy is kept after the upgrade succeeded.
  static const Duration preMigrationSnapshotRetention = Duration(days: 7);

  /// `user_version` stored in the SQLite file header (bytes 60-63), or null
  /// when the file is missing or is not a SQLite database.
  ///
  /// The header is read without opening the database, so this cannot trigger
  /// a migration callback.
  static Future<int?> readFileSchemaVersion(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final handle = await file.open();
    try {
      final header = await handle.read(100);
      if (header.length < 100) return null;
      const magic = 'SQLite format 3\u0000';
      if (String.fromCharCodes(header.sublist(0, 16)) != magic) return null;
      return ByteData.sublistView(header, 60, 64).getUint32(0, Endian.big);
    } finally {
      await handle.close();
    }
  }

  /// Path of the copy taken before the file at [path] is migrated from
  /// [fileVersion].
  static String preMigrationSnapshotPath(String path, int fileVersion) =>
      '$path$preMigrationSnapshotSuffix$fileVersion.db';

  /// Copies the database at [path] as it is now, before any migration runs.
  ///
  /// `VACUUM INTO` reads through a connection that opens the file without a
  /// version, so no migration callback can run and any journal left by a
  /// previous run is applied to the copy. A checkpoint followed by a plain
  /// copy is the fallback when the bundled SQLite has no `VACUUM INTO`.
  ///
  /// The copy is verified before it is returned: it must open, pass
  /// `quick_check` and hold the same rows as the source. A copy that failed
  /// halfway would otherwise look like a backup while containing nothing
  /// usable.
  ///
  /// Returns null when the copy could not be written or verified: the caller
  /// then migrates without a safety net.
  static Future<File?> createPreMigrationSnapshot(
      String path, int fileVersion) async {
    final target = File(preMigrationSnapshotPath(path, fileVersion));
    Database? connection;
    try {
      // No version: the callbacks, and therefore the migration, cannot run.
      connection = await databaseFactory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          singleInstance: false,
          readOnly: false,
        ),
      );
      final expected = await _tableCounts(connection);
      if (await target.exists()) await target.delete();

      var writtenToTarget = false;
      try {
        final escapedPath = target.path.replaceAll("'", "''");
        await connection.execute("VACUUM INTO '$escapedPath'");
        writtenToTarget = true;
      } catch (e) {
        _logger.warning(
            'VACUUM INTO failed, falling back to a file copy: $e');
      }

      if (!writtenToTarget) {
        // Fallback for SQLite builds without VACUUM INTO: a checkpoint moves
        // any pending journal into the main file, so the copy is complete.
        try {
          await connection.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        } catch (_) {}
        await connection.close();
        connection = null;
        if (await target.exists()) await target.delete();
        await File(path).copy(target.path);
      }

      if (!await _verifyPreMigrationSnapshot(target, expected)) {
        if (await target.exists()) await target.delete();
        return null;
      }
      return target;
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to copy the database before migrating');
      return null;
    } finally {
      try {
        await connection?.close();
      } catch (_) {}
    }
  }

  /// Row counts of the tables a migration can touch, or null per table when it
  /// does not exist yet (the oldest databases lack some of them).
  static Future<({int? records, int? tags})> _tableCounts(
      DatabaseExecutor db) async {
    Future<int?> count(String table) async {
      final exists = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
          [table]);
      if (exists.isEmpty) return null;
      final rows =
          await db.rawQuery('SELECT COUNT(*) AS occurrences FROM $table');
      return (rows.first['occurrences'] as int?) ?? 0;
    }

    return (records: await count('records'), tags: await count('records_tags'));
  }

  /// Whether [snapshot] is a usable copy of the database it was taken from.
  static Future<bool> _verifyPreMigrationSnapshot(
      File snapshot, ({int? records, int? tags}) expected) async {
    Database? copy;
    try {
      copy = await databaseFactory.openDatabase(
        snapshot.path,
        options: OpenDatabaseOptions(singleInstance: false, readOnly: true),
      );
      final integrity = await copy.rawQuery('PRAGMA quick_check');
      final problems = integrity
          .map((row) => row.values.first)
          .where((value) => value != 'ok')
          .toList();
      if (problems.isNotEmpty) {
        _logger
            .warning('Pre-migration copy is damaged: ${problems.join('; ')}');
        return false;
      }

      final actual = await _tableCounts(copy);
      if (actual != expected) {
        _logger.warning(
            'Pre-migration copy holds $actual instead of $expected');
        return false;
      }
      return true;
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to verify the pre-migration copy');
      return false;
    } finally {
      try {
        await copy?.close();
      } catch (_) {}
    }
  }

  /// Puts [snapshot] back over [path] after a failed upgrade, so the data is
  /// the one from before the attempt.
  static Future<bool> restorePreMigrationSnapshot(
      String path, File snapshot) async {
    try {
      if (!await snapshot.exists()) return false;
      for (final suffix in _journalSuffixes) {
        final sidecar = File('$path$suffix');
        if (await sidecar.exists()) await sidecar.delete();
      }
      await snapshot.copy(path);
      _logger.warning(
          'Restored the pre-migration database copy: ${snapshot.path}');
      return true;
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to restore the pre-migration copy');
      return false;
    }
  }

  /// Returns the copy to restore if the upgrade fails, or null when there is
  /// nothing to protect (no database yet, already at [version], or no copy
  /// could be written).
  ///
  /// A copy that cannot be written (no space, read-only folder) only loses the
  /// safety net: the upgrade still runs, because the migration itself is a
  /// single transaction that rolls back on failure. Blocking the upgrade would
  /// leave the app unable to start for a problem it can work around.
  static Future<File?> _prepareForMigration(String path) async {
    await prunePreMigrationSnapshots(path);
    final fileVersion = await readFileSchemaVersion(path);
    if (fileVersion == null || fileVersion >= version) return null;

    final snapshot = await createPreMigrationSnapshot(path, fileVersion);
    if (snapshot == null) {
      _logger.warning('Upgrading from version $fileVersion to $version without '
          'a pre-migration copy (it could not be written)');
      return null;
    }
    _logger.info('Pre-migration database copy written to ${snapshot.path}');
    return snapshot;
  }

  /// Deletes pre-migration copies older than [preMigrationSnapshotRetention].
  /// The copy of the current upgrade is kept, so a problem found days later can
  /// still be recovered.
  @visibleForTesting
  static Future<void> prunePreMigrationSnapshots(String path) async {
    try {
      final directory = File(path).parent;
      if (!await directory.exists()) return;
      final prefix = '$databaseFileName$preMigrationSnapshotSuffix';
      final expiry = DateTime.now().subtract(preMigrationSnapshotRetention);
      await for (final entity in directory.list()) {
        if (entity is! File) continue;
        if (!basename(entity.path).startsWith(prefix)) continue;
        if ((await entity.stat()).modified.isBefore(expiry)) {
          await entity.delete();
          _logger.info('Removed old pre-migration copy ${entity.path}');
        }
      }
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to prune pre-migration database copies');
    }
  }

  // Budget implementation
  @override
  Future<List<Budget>> getBudgets({int? profileId}) async {
    final db = (await database)!;
    final rows = await db.query(
      'budgets',
      where: profileId == null ? null : 'profile_id = ?',
      whereArgs: profileId == null ? null : [profileId],
      orderBy: 'budget_type, name COLLATE NOCASE',
    );
    return rows
        .map((row) => Budget.fromMap(Map<String, dynamic>.from(row)))
        .toList();
  }

  @override
  Future<int> addBudget(Budget budget) async {
    final db = (await database)!;
    budget.profileId ??= ProfileService.instance.activeProfileId;
    final map = budget.toMap()..remove('id');
    final id = await db.insert('budgets', map);
    _logger.info('Budget added: ID $id (${budget.name})');
    _notifyDatabaseChanged();
    return id;
  }

  @override
  Future<void> updateBudget(Budget budget) async {
    if (budget.id == null) return;
    final db = (await database)!;
    budget.profileId ??= ProfileService.instance.activeProfileId;
    final map = budget.toMap()..remove('id');
    await db.update('budgets', map, where: 'id = ?', whereArgs: [budget.id]);
    _notifyDatabaseChanged();
  }

  @override
  Future<void> deleteBudget(int id) async {
    final db = (await database)!;
    await db.delete('budgets', where: 'id = ?', whereArgs: [id]);
    _notifyDatabaseChanged();
  }

  @override
  Future<void> archiveBudget(int id, bool isArchived) async {
    final db = (await database)!;
    await db.update(
      'budgets',
      {'is_archived': isArchived ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
    _notifyDatabaseChanged();
  }

  // Category implementation
  @override
  Future<List<Category>> getAllCategories() async {
    final db = (await database)!;
    List<Map> results = await db.query("categories");
    return List.generate(results.length, (i) {
      return Category.fromMap(results[i] as Map<String, dynamic>);
    });
  }

  @override
  Future<Category?> getCategory(
    String? categoryName,
    CategoryType categoryType,
  ) async {
    final db = (await database)!;
    List<Map> results = await db.query(
      "categories",
      where: "name = ? AND category_type = ?",
      whereArgs: [categoryName, categoryType.index],
    );
    return results.isNotEmpty
        ? Category.fromMap(results[0] as Map<String, dynamic>)
        : null;
  }

  @override
  Future<int> addCategory(Category? category) async {
    try {
      _logger.debug('Adding category: ${category?.name}');
      final db = (await database)!;
      Category? foundCategory = await this.getCategory(
        category!.name,
        category.categoryType!,
      );
      if (foundCategory != null) {
        throw ElementAlreadyExists();
      }
      // Drop the counter so the column default (0) applies: storing the null
      // of a fresh Category would make the usage triggers write NULL forever.
      final categoryMap = category.toMap()..remove('record_count');
      int result = await db.insert("categories", categoryMap);
      _logger.info('Category added: ${category.name}');
      _notifyDatabaseChanged();
      return result;
    } catch (e, st) {
      if (e is ElementAlreadyExists) {
        _logger.warning('Category already exists: ${category?.name}');
      } else {
        _logger.handle(e, st, 'Failed to add category: ${category?.name}');
      }
      rethrow;
    }
  }

  @override
  Future<void> deleteCategory(
    String? categoryName,
    CategoryType? categoryType,
  ) async {
    try {
      _logger.debug('Deleting category: $categoryName');
      final db = (await database)!;
      var categoryIndex = categoryType!.index;
      await db.delete(
        "categories",
        where: "name = ? AND category_type = ?",
        whereArgs: [categoryName, categoryIndex],
      );
      await db.delete(
        "records",
        where: "category_name = ? AND category_type = ?",
        whereArgs: [categoryName, categoryIndex],
      );
      await db.delete(
        "recurrent_record_patterns",
        where: "category_name = ? AND category_type = ?",
        whereArgs: [categoryName, categoryIndex],
      );
      _logger.info('Category deleted: $categoryName');
      _notifyDatabaseChanged();
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to delete category: $categoryName');
      rethrow;
    }
  }

  @override
  Future<int> updateCategory(
    String? existingCategoryName,
    CategoryType? existingCategoryType,
    Category? updatedCategory,
  ) async {
    final db = (await database)!;
    var categoryIndex = existingCategoryType!.index;
    int newIndex = await db.update(
      "categories",
      updatedCategory!.toMap(),
      where: "name = ? AND category_type = ?",
      whereArgs: [existingCategoryName, categoryIndex],
    );
    await db.update(
      "records",
      {"category_name": updatedCategory.name},
      where: "category_name = ? AND category_type = ?",
      whereArgs: [existingCategoryName, categoryIndex],
    );
    await db.update(
      "recurrent_record_patterns",
      {"category_name": updatedCategory.name},
      where: "category_name = ? AND category_type = ?",
      whereArgs: [existingCategoryName, categoryIndex],
    );
    _notifyDatabaseChanged();
    return newIndex;
  }

  @override
  Future<String> addRecord(Record? record) async {
    try {
      _logger.debug(
          'Adding record: ${record?.title} (${record?.value}) with ${record?.tags.length ?? 0} tags');
      final db = (await database)!;
      record!.profileId ??= ProfileService.instance.activeProfileId;
      record.id ??= Uuid().v4();
      if (record.category != null &&
          await getCategory(
                record.category?.name,
                record.category!.categoryType!,
              ) ==
              null) {
        await addCategory(record.category);
      }
      await db.insert("records", record.toMap());

      // Insert tags into records_tags table
      for (String? tag in record.tags) {
        if (tag != null && tag.trim().isNotEmpty) {
          await db.insert("records_tags", {
            'record_id': record.id,
            'tag_name': tag,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      _logger.info('Record added: ID ${record.id} (${record.tags.length} tags)');
      _notifyDatabaseChanged();
      return record.id!;
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to add record: ${record?.title}');
      rethrow;
    }
  }

  int _countTags(Iterable<Record?> records) => records
      .whereType<Record>()
      .fold(
        0,
        (sum, r) => sum + r.tags.where((t) => t.trim().isNotEmpty).length,
      );

  @override
  Future<void> addRecordsInBatch(List<Record?> records,
      {bool preserveIds = false}) async {
    try {
      _logger.debug('Adding ${records.length} records in batch...');
      final db = (await database)!;

      // With [preserveIds] a record carrying an id keeps it: it is inserted
      // as-is and skipped when the database already holds that id (identity
      // based merge, used when restoring a backup).
      //
      // Records without an id fall back to the content based duplicate check,
      // which is one-to-one: a record is only skipped when an identical
      // already-stored record has not already been matched by an earlier
      // record of this batch. Identical records within the same batch are
      // distinct user data (e.g. two identical expenses recorded at the same
      // minute and restored from a backup) and must all be stored, while
      // importing data that is already in the database still adds nothing.
      //
      // The duplicate check, the inserts and the tag inserts all run in the
      // same transaction. sqflite serializes transactions on a database, so a
      // concurrent batch (e.g. a recurrent-records update overlapping with a
      // backup import) cannot read the stored occurrences before this batch is
      // committed and insert the very same records again.
      final matchedDuplicates = <_RecordDuplicateSignature, int>{};
      // Stored occurrences per signature, counted once before anything is
      // inserted so that the one-to-one matching keeps its meaning.
      final storedDuplicates = <_RecordDuplicateSignature, int>{};
      final recordsToInsert = <Record>[];

      var inserted = 0;
      var insertedTags = 0;
      await db.transaction((txn) async {
        for (var record in records) {
          if (record == null) {
            continue;
          }
          record.profileId ??= ProfileService.instance.activeProfileId;

          if (preserveIds && record.id != null) {
            recordsToInsert.add(record);
            continue;
          }

          record.id = null;
          final signature = _duplicateSignature(record);
          final alreadyStored = storedDuplicates[signature] ??
              await _countDuplicateRecords(txn, record);
          storedDuplicates[signature] = alreadyStored;

          final alreadyMatched = matchedDuplicates[signature] ?? 0;
          if (alreadyMatched < alreadyStored) {
            matchedDuplicates[signature] = alreadyMatched + 1;
            _logger.debug('Skipping already-stored record: ${record.title}');
            continue;
          }
          recordsToInsert.add(record);
        }

        // Tags are attached to the id of each record, so identical records
        // never share each other's tags. The uuid is generated here, not by
        // the schema, so the id of a batch-inserted record is known even when
        // the caller did not provide one.
        for (var record in recordsToInsert) {
          final providedId = record.id;
          if (providedId != null) {
            final existing = await txn.query(
              "records",
              columns: ["id"],
              where: "id = ?",
              whereArgs: [providedId],
              limit: 1,
            );
            if (existing.isNotEmpty) {
              _logger.debug(
                  'Skipping record already stored with id $providedId');
              continue;
            }
          }
          record.id ??= Uuid().v4();
          await txn.insert("records", record.toMap());
          inserted++;

          for (String tag in record.tags) {
            if (tag.trim().isNotEmpty) {
              await txn.insert("records_tags", {
                'record_id': record.id,
                'tag_name': tag,
              }, conflictAlgorithm: ConflictAlgorithm.ignore);
              insertedTags++;
            }
          }
        }
      });

      _logger.info('Batch insert committed: $inserted of ${records.length} '
          'records, $insertedTags tag associations');
      if (inserted == 0) {
        // Nothing changed: no need to notify listeners (or to schedule a
        // database copy).
        return;
      }
      _notifyDatabaseChanged();
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to add records in batch');
      rethrow;
    }
  }

  /// Number of records already stored in the database that are identical to
  /// [record] according to the duplicate check of [addRecordsInBatch].
  Future<int> _countDuplicateRecords(
      DatabaseExecutor db, Record record) async {
    var result = await db.rawQuery(
      """
      SELECT COUNT(*) AS occurrences FROM records
      WHERE datetime = ?
        AND value = ?
        AND title IS ?
        AND category_name = ?
        AND category_type = ?
        AND wallet_id IS ?
        AND (profile_id IS NULL OR profile_id = ?)
        AND COALESCE(description, '') = COALESCE(?, '')
    """,
      [
        record.utcDateTime.millisecondsSinceEpoch,
        record.value,
        record.title,
        record.category?.name,
        record.category?.categoryType?.index,
        record.walletId,
        record.profileId,
        record.description,
      ],
    );
    return (result.first['occurrences'] as int?) ?? 0;
  }

  /// Signature grouping the records of a batch that the duplicate check
  /// considers interchangeable, so that every record of the batch is matched
  /// against at most one already-stored record.
  static _RecordDuplicateSignature _duplicateSignature(Record record) =>
      (
        record.utcDateTime.millisecondsSinceEpoch,
        record.value,
        record.title,
        record.category?.name,
        record.category?.categoryType?.index,
        record.walletId,
        record.profileId,
        record.description ?? '',
      );

  @override
  Future<void> addRecordsInBatchNoDuplicateCheck(List<Record?> records) async {
    try {
      _logger.debug(
        'Adding ${records.length} records in batch (no duplicate check)...',
      );
      final db = (await database)!;

      // Every record is stored as a new record with a fresh uuid. Tags are
      // attached to the id of the record that was just inserted, so identical
      // records never share each other's tags.
      await db.transaction((txn) async {
        for (var record in records) {
          if (record == null) continue;
          record.id = Uuid().v4();
          record.profileId ??= ProfileService.instance.activeProfileId;
          await txn.insert("records", record.toMap());

          for (String tag in record.tags) {
            if (tag.trim().isNotEmpty) {
              await txn.insert("records_tags", {
                'record_id': record.id,
                'tag_name': tag,
              }, conflictAlgorithm: ConflictAlgorithm.ignore);
            }
          }
        }
      });

      _logger.info(
        'Batch insert committed (no dup check): ${records.length} records',
      );
      _logger.info(
          'Batch complete with ${_countTags(records)} tag associations');
      _notifyDatabaseChanged();
    } catch (e, st) {
      _logger.handle(e, st, 'Failed to add records in batch (no dup check)');
      rethrow;
    }
  }

  @override
  Future<Record?> getMatchingRecord(Record? record) async {
    final db = await database;
    var sameDateTime = record!.utcDateTime.millisecondsSinceEpoch;
    var sameValue = record.value;
    var sameTitle = record.title;
    var sameCategoryName = record.category?.name;
    var sameCategoryType = record.category?.categoryType?.index;
    var maps;
    if (sameTitle != null) {
      maps = await db!.rawQuery(
        """
            SELECT m.*, c.name, c.color, c.category_type, c.icon, c.icon_emoji,
                   GROUP_CONCAT(rt.tag_name) AS tags
            FROM records as m
            LEFT JOIN categories as c
              ON m.category_name = c.name AND m.category_type = c.category_type
            LEFT JOIN records_tags as rt ON m.id = rt.record_id
            WHERE m.datetime = ? AND m.value = ? AND m.title = ?
              AND c.name = ? AND c.category_type = ?
            GROUP BY m.id
        """,
        [
          sameDateTime,
          sameValue,
          sameTitle,
          sameCategoryName,
          sameCategoryType,
        ],
      );
    } else {
      maps = await db!.rawQuery(
        """
            SELECT m.*, c.name, c.color, c.category_type, c.icon, c.icon_emoji,
                   GROUP_CONCAT(rt.tag_name) AS tags
            FROM records as m
            LEFT JOIN categories as c
              ON m.category_name = c.name AND m.category_type = c.category_type
            LEFT JOIN records_tags as rt ON m.id = rt.record_id
            WHERE m.datetime = ? AND m.value = ? AND m.title IS NULL
              AND c.name = ? AND c.category_type = ?
            GROUP BY m.id
        """,
        [sameDateTime, sameValue, sameCategoryName, sameCategoryType],
      );
    }
    var matching = List.generate(maps.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return Record.fromMap(currentRowMap);
    });
    return (matching.isEmpty) ? null : matching.first;
  }

  @override
  Future<List<Record>> getAllRecords({int? profileId}) async {
    final db = (await database)!;
    final profileFilter = profileId != null
        ? "WHERE m.profile_id = $profileId"
        : "";
    var maps = await db.rawQuery("""
            SELECT
                m.*,
                m.rowid AS creation_order,
                c.name,
                c.color,
                c.category_type,
                c.icon,
                c.icon_emoji,
                GROUP_CONCAT(rt.tag_name) AS tags
            FROM records AS m
            LEFT JOIN categories AS c
                ON m.category_name = c.name AND m.category_type = c.category_type
            LEFT JOIN records_tags AS rt
                ON m.id = rt.record_id
            $profileFilter
            GROUP BY m.id
        """);
    return List.generate(maps.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return Record.fromMap(currentRowMap);
    });
  }

  @override
  Future<int> getCountRecords() async {
    final db = (await database)!;
    final result = await db.rawQuery("SELECT COUNT(*) AS cnt FROM records");
    return result.first["cnt"] as int;
  }

  @override
  Future<Map<String, double>> getLatestMainCurrencyTransferRates(
      String mainCurrency, DateTime asOf) async {
    final db = (await database)!;
    final rows = await db.rawQuery('''
      SELECT r.value, r.transfer_value,
             source.currency AS source_currency,
             destination.currency AS destination_currency
      FROM records r
      JOIN wallets source ON source.id = r.wallet_id
      JOIN wallets destination ON destination.id = r.transfer_wallet_id
      WHERE r.datetime <= ? AND ABS(r.value) > 0 AND r.transfer_value > 0
        AND COALESCE(source.currency, '') != COALESCE(destination.currency, '')
      ORDER BY r.datetime DESC, r.rowid DESC
    ''', [asOf.toUtc().millisecondsSinceEpoch]);
    final rates = <String, double>{};
    for (final row in rows) {
      // A wallet without a currency is treated as the main currency.
      final sourceRaw = row['source_currency'] as String?;
      final destinationRaw = row['destination_currency'] as String?;
      final source = (sourceRaw != null && sourceRaw.isNotEmpty)
          ? sourceRaw
          : mainCurrency;
      final destination = (destinationRaw != null && destinationRaw.isNotEmpty)
          ? destinationRaw
          : mainCurrency;
      if (source == destination) continue;
      final String other;
      if (source == mainCurrency) {
        other = destination;
      } else if (destination == mainCurrency) {
        other = source;
      } else {
        continue;
      }
      if (rates.containsKey(other)) continue;
      final sent = (row['value'] as num).toDouble().abs();
      final received = (row['transfer_value'] as num).toDouble();
      if (!sent.isFinite || !received.isFinite) continue;
      final rate = source == mainCurrency ? received / sent : sent / received;
      if (!rate.isFinite || rate <= 0 || !(1 / rate).isFinite) continue;
      rates[other] = rate;
    }
    return rates;
  }

  Future<List<String>> suggestedRecordTitles(
    String search,
    String categoryName,
  ) async {
    final trimmedSearch = search.trim();
    if (trimmedSearch.isEmpty) {
      return [];
    }
    final db = (await database)!;
    // Titles saved before trimming was enforced may carry leading/trailing
    // whitespace, so trim before matching and de-duplicating: "Fuel" and
    // "Fuel " must produce a single suggestion.
    final maps = await db.rawQuery(
      """
            SELECT DISTINCT TRIM(m.title) AS title
            FROM records AS m
            WHERE TRIM(m.title) LIKE ? AND m.category_name = ?
            ORDER BY title COLLATE NOCASE
        """,
      ["%$trimmedSearch%", categoryName],
    );
    final titles = <String>[];
    final seenTitles = <String>{};
    for (final map in maps) {
      final title = (map["title"] as String?)?.trim();
      if (title == null || title.isEmpty) {
        continue;
      }
      if (seenTitles.add(title)) {
        titles.add(title);
      }
    }
    return titles;
  }

  @override
  Future<List<String>> getTagsForRecord(String recordId) async {
    final db = (await database)!;
    final List<Map<String, dynamic>> maps = await db.query(
      'records_tags',
      columns: ['tag_name'],
      where: 'record_id = ?',
      whereArgs: [recordId],
    );
    return List.generate(maps.length, (i) => maps[i]['tag_name'] as String);
  }

  @override
  Future<Set<String>> getAllTags() async {
    final db = (await database)!;
    final List<Map<String, dynamic>> maps = await db.query(
      'records_tags',
      columns: ['tag_name'],
      distinct: true,
    );
    return List.generate(
      maps.length,
      (i) => maps[i]['tag_name'] as String,
    ).toSet();
  }

  @override
  Future<List<RecordTagAssociation>> getAllRecordTagAssociations() async {
    final db = (await database)!;
    final List<RecordTagAssociation> associations = [];

    final cursor = await db.rawQueryCursor('SELECT * FROM records_tags', null);
    while (await cursor.moveNext()) {
      final row = cursor.current;
      if (row['record_id'] != null && row['tag_name'] != null) {
        associations.add(RecordTagAssociation.fromMap(row));
      }
    }
    cursor.close();

    return associations;
  }

  @override
  Future<Set<String>> getMostUsedTagsForCategory(
    String categoryName,
    CategoryType categoryType,
  ) async {
    final db = (await database)!;
    final List<Map<String, dynamic>> maps = await db.rawQuery(
      """
      SELECT rt.tag_name, COUNT(rt.tag_name) as tag_count
      FROM records_tags AS rt
      INNER JOIN records AS r
        ON rt.record_id = r.id
      WHERE r.category_name = ? AND r.category_type = ?
      GROUP BY rt.tag_name
      ORDER BY tag_count DESC
      LIMIT 5
    """,
      [categoryName, categoryType.index],
    );
    return List.generate(
      maps.length,
      (i) => maps[i]['tag_name'] as String,
    ).toSet();
  }

  @override
  Future<List<Record>> getAllRecordsInInterval(
    DateTime? localDateTimeFrom,
    DateTime? localDateTimeTo, {
    int? profileId,
  }) async {
    final db = (await database)!;

    final fromUtc = localDateTimeFrom!
        .subtract(const Duration(days: 1))
        .toUtc();
    final toUtc = localDateTimeTo!.add(const Duration(days: 1)).toUtc();

    final fromUnix = fromUtc.millisecondsSinceEpoch;
    final toUnix = toUtc.millisecondsSinceEpoch;

    final profileFilter = profileId != null
        ? "AND m.profile_id = $profileId"
        : "";

    var maps = await db.rawQuery(
      """
            SELECT
                m.*,
                m.rowid AS creation_order,
                c.name,
                c.color,
                c.category_type,
                c.icon,
                c.icon_emoji,
                c.is_archived,
                GROUP_CONCAT(rt.tag_name) AS tags
            FROM records AS m
            LEFT JOIN categories AS c
                ON m.category_name = c.name AND m.category_type = c.category_type
            LEFT JOIN records_tags AS rt
                ON m.id = rt.record_id
            WHERE m.datetime >= ? AND m.datetime <= ?
            $profileFilter
            GROUP BY m.id
        """,
      [fromUnix, toUnix],
    );

    final records = List.generate(maps.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return Record.fromMap(currentRowMap);
    });

    final filteredRecords = records.where((record) {
      // Get the record's local date based on its stored timeZoneName.
      final recordLocation = getLocation(record.timeZoneName!);
      final recordLocalTime = tz.TZDateTime.from(
        record.utcDateTime,
        recordLocation,
      );
      final recordDate = DateTime(
        recordLocalTime.year,
        recordLocalTime.month,
        recordLocalTime.day,
        recordLocalTime.hour,
        recordLocalTime.minute,
      );
      return !recordDate.isBefore(localDateTimeFrom) &&
          !recordDate.isAfter(localDateTimeTo);
    }).toList();

    return filteredRecords;
  }

  @override
  Future<List<Map<String, dynamic>>> getAggregatedRecordsByTagInInterval(
    DateTime? from,
    DateTime? to,
  ) async {
    final records = await getAllRecordsInInterval(from, to);
    final totals = <String, double>{};
    for (final record in records) {
      final value = record.value ?? 0.0;
      for (final tag in record.tags) {
        totals[tag] = (totals[tag] ?? 0.0) + value;
      }
    }
    final sorted = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted
        .map((entry) => {'key': entry.key, 'value': entry.value})
        .toList();
  }

  Future<void> deleteDatabase() async {
    final db = (await database)!;
    _logger.info('Deleting all database data');

    // Step 1: delete everything
    await db.execute("DELETE FROM records");
    await db.execute("DELETE FROM records_tags");
    await db.execute("DELETE FROM recurrent_record_patterns");
    await db.execute("DELETE FROM budgets");
    await db.execute("DELETE FROM categories");
    await db.execute("DELETE FROM wallets");
    await db.execute("DELETE FROM profiles");

    // Reset all auto-increment sequences to 0
    for (final table in [
      'records',
      'records_tags',
      'recurrent_record_patterns',
      'budgets',
      'categories',
      'wallets',
      'profiles',
    ]) {
      await db.execute("UPDATE SQLITE_SEQUENCE SET SEQ=0 WHERE NAME='$table'");
    }

    // Step 2: recreate Default Profile and its Default Wallet
    final defaultProfileId = await db.rawInsert(
      "INSERT INTO profiles (name, is_default) VALUES (?, 1)",
      ["Default Profile".i18n],
    );
    await db.rawInsert(
      "INSERT INTO wallets (name, is_default, is_predefined, sort_order, profile_id) VALUES (?, 1, 1, 0, ?)",
      ["Default Wallet".i18n, defaultProfileId],
    );

    _db = null;
    _logger.info('Database reset completed: default profile and wallet recreated');
  }

  // Profile CRUD
  @override
  Future<List<Profile>> getAllProfiles() async {
    final db = (await database)!;
    final maps = await db.query('profiles', orderBy: 'sort_order');
    return maps
        .map((m) => Profile.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  Future<void> resetProfileOrderIndexes(List<Profile> ordered) async {
    final db = (await database)!;
    _logger.debug('Resetting order for ${ordered.length} profiles');
    final batch = db.batch();
    for (int i = 0; i < ordered.length; i++) {
      batch.update(
        'profiles',
        {'sort_order': i},
        where: 'id = ?',
        whereArgs: [ordered[i].id],
      );
    }
    await batch.commit(noResult: true);
    _notifyDatabaseChanged();
  }

  @override
  Future<Profile?> getDefaultProfile() async {
    final db = (await database)!;
    final maps = await db.query('profiles', where: 'is_default = 1', limit: 1);
    if (maps.isEmpty) return null;
    return Profile.fromMap(Map<String, dynamic>.from(maps.first));
  }

  @override
  Future<void> setDefaultProfile(int id) async {
    final db = (await database)!;
    await db.rawUpdate('UPDATE profiles SET is_default = 0');
    await db.rawUpdate('UPDATE profiles SET is_default = 1 WHERE id = ?', [id]);
    _logger.info('Default profile set: ID $id');
  }

  @override
  Future<Profile?> getProfileById(int id) async {
    final db = (await database)!;
    final maps = await db.query('profiles', where: 'id = ?', whereArgs: [id]);
    if (maps.isEmpty) return null;
    return Profile.fromMap(Map<String, dynamic>.from(maps.first));
  }

  @override
  Future<int> addProfile(Profile profile) async {
    final db = (await database)!;
    final map = profile.toMap()..remove('id');
    final profileId = await db.insert('profiles', map);
    await db.rawInsert(
      "INSERT INTO wallets (name, is_default, is_predefined, sort_order, profile_id, color) VALUES (?, 1, 1, 0, ?, ?)",
      ["Default Wallet".i18n, profileId, "255:129:199:132"],
    );
    _logger.info('Profile added: ID $profileId (${profile.name})');
    _notifyDatabaseChanged();
    return profileId;
  }

  @override
  Future<void> updateProfile(Profile profile) async {
    final db = (await database)!;
    final map = profile.toMap()..remove('id');
    await db.update('profiles', map, where: 'id = ?', whereArgs: [profile.id]);
    _logger.info('Profile updated: ID ${profile.id} (${profile.name})');
    _notifyDatabaseChanged();
  }

  @override
  Future<void> deleteProfileAndRecords(int id) async {
    final db = (await database)!;
    for (final table in ['records', 'recurrent_record_patterns', 'budgets', 'wallets']) {
      await db.delete(table, where: 'profile_id = ?', whereArgs: [id]);
    }
    await db.delete('profiles', where: 'id = ?', whereArgs: [id]);
    _logger.info('Profile ID $id and its records deleted');
    _notifyDatabaseChanged();
  }

  // Wallet implementation

  static String _walletBalanceQuery({
    int? profileId,
    bool hasAsOfDate = false,
  }) {
    final profileFilter = profileId != null
        ? "WHERE w.profile_id = $profileId"
        : "";
    // When hasAsOfDate is true, the caller binds the as-of cutoff (as UTC
    // millis) twice, in textual order: once for the transfer subquery, once
    // for the main join.
    final asOfTransferFilter = hasAsOfDate ? "AND t.datetime <= ?" : "";
    final asOfRecordFilter = hasAsOfDate ? "AND r.datetime <= ?" : "";
    return """
    SELECT w.*,
           COALESCE(SUM(r.value), 0) +
           COALESCE((SELECT SUM(ABS(COALESCE(t.transfer_value, t.value))) FROM records t WHERE t.transfer_wallet_id = w.id $asOfTransferFilter), 0) +
           w.initial_amount AS balance
    FROM wallets w
    LEFT JOIN records r ON r.wallet_id = w.id $asOfRecordFilter
    $profileFilter
    GROUP BY w.id
    ORDER BY w.sort_order
  """;
  }

  @override
  Future<List<Wallet>> getAllWallets({int? profileId}) async {
    final db = (await database)!;
    final maps = await db.rawQuery(_walletBalanceQuery(profileId: profileId));
    return maps
        .map((m) => Wallet.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  Future<List<Wallet>> getWalletsBalanceAsOf(
    DateTime asOfDate, {
    int? profileId,
  }) async {
    // Accepted limitation (approach 1 of #391): initial_amount is applied
    // uniformly to every snapshot, matching the semantics the live balance
    // already has today. No schema change.
    final db = (await database)!;
    final asOfUnix = asOfDate.toUtc().millisecondsSinceEpoch;
    final maps = await db.rawQuery(
      _walletBalanceQuery(profileId: profileId, hasAsOfDate: true),
      [asOfUnix, asOfUnix],
    );
    return maps
        .map((m) => Wallet.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  Future<Wallet?> getWalletById(int id) async {
    final db = (await database)!;
    final maps = await db.rawQuery(
      """
      SELECT w.*,
             COALESCE(SUM(r.value), 0) +
             COALESCE((SELECT SUM(ABS(COALESCE(t.transfer_value, t.value))) FROM records t WHERE t.transfer_wallet_id = w.id), 0) +
             w.initial_amount AS balance
      FROM wallets w
      LEFT JOIN records r ON r.wallet_id = w.id
      WHERE w.id = ?
      GROUP BY w.id
    """,
      [id],
    );
    if (maps.isEmpty) return null;
    return Wallet.fromMap(Map<String, dynamic>.from(maps.first));
  }

  @override
  Future<Wallet?> getWalletByName(String name, int? profileId) async {
    final db = (await database)!;
    final maps = await db.rawQuery(
      """
      SELECT w.*,
             COALESCE(SUM(r.value), 0) +
             COALESCE((SELECT SUM(ABS(COALESCE(t.transfer_value, t.value))) FROM records t WHERE t.transfer_wallet_id = w.id), 0) +
             w.initial_amount AS balance
      FROM wallets w
      LEFT JOIN records r ON r.wallet_id = w.id
      WHERE w.name = ? AND w.profile_id IS ?
      GROUP BY w.id
    """,
      [name, profileId],
    );
    if (maps.isEmpty) return null;
    return Wallet.fromMap(Map<String, dynamic>.from(maps.first));
  }

  @override
  Future<int> addWallet(Wallet wallet) async {
    _logger.debug('Adding wallet: ${wallet.name}');
    final db = (await database)!;
    wallet.profileId ??= ProfileService.instance.activeProfileId;
    final map = wallet.toMap()..remove('id');
    final id = await db.insert('wallets', map);
    _logger.info('Wallet added: ID $id (${wallet.name})');
    _notifyDatabaseChanged();
    return id;
  }

  @override
  Future<void> updateWallet(int id, Wallet wallet) async {
    _logger.debug('Updating wallet ID $id: ${wallet.name}');
    final db = (await database)!;
    final map = wallet.toMap()..remove('id');
    await db.update('wallets', map, where: 'id = ?', whereArgs: [id]);
    _logger.info('Wallet updated: ID $id (${wallet.name})');
    _notifyDatabaseChanged();
  }

  @override
  Future<void> deleteWalletAndRecords(int id) async {
    _logger.debug('Deleting wallet ID $id and its records');
    final db = (await database)!;
    final wasSystemDefault =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT is_default FROM wallets WHERE id = ?', [
            id,
          ]),
        ) ==
        1;
    final wasPredefined =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT is_predefined FROM wallets WHERE id = ?', [
            id,
          ]),
        ) ==
        1;

    // Collect recurrence_ids from patterns being deleted so we can also
    // clean up records that may have been generated with a mismatched
    // wallet_id (e.g. NULL wallet due to a past import bug).
    final patternRows = await db.query(
      'recurrent_record_patterns',
      columns: ['id'],
      where: 'wallet_id = ?',
      whereArgs: [id],
    );
    final recurrenceIds = patternRows.map((r) => r['id'] as String).toList();

    for (final table in ['records', 'recurrent_record_patterns']) {
      await db.delete(table, where: 'wallet_id = ?', whereArgs: [id]);
      await db.delete(table, where: 'transfer_wallet_id = ?', whereArgs: [id]);
    }
    await db.delete('wallets', where: 'id = ?', whereArgs: [id]);

    // Delete any remaining records generated from the deleted patterns
    // whose wallet_id may not match (e.g. NULL wallet).
    if (recurrenceIds.isNotEmpty) {
      final placeholders = recurrenceIds.map((_) => '?').join(',');
      await db.delete(
        'records',
        where: 'recurrence_id IN ($placeholders)',
        whereArgs: recurrenceIds,
      );
    }

    if (wasSystemDefault) await _ensureDefaultWallet(db);
    if (wasPredefined) await _ensurePredefinedWallet(db);
    _logger.info('Wallet ID $id deleted');
    _notifyDatabaseChanged();
  }

  @override
  Future<void> moveRecordsToWallet(int fromId, int toId) async {
    _logger.debug('Moving records from wallet ID $fromId to wallet ID $toId');
    final db = (await database)!;
    for (final table in ['records', 'recurrent_record_patterns']) {
      await _migrateWalletRefsInTable(db, table, fromId, toId);
    }
    _logger.info('Records moved from wallet ID $fromId to wallet ID $toId');
    _notifyDatabaseChanged();
  }

  /// Migrates all wallet references from [fromId] to [toId] in [table].
  ///
  /// Transfers that would become self-referential (source == destination) are
  /// deleted on both sides. All other wallet_id and transfer_wallet_id
  /// references are updated to point to [toId].
  Future<void> _migrateWalletRefsInTable(
    dynamic db,
    String table,
    int fromId,
    int toId,
  ) async {
    // Transfers between the two wallets would become self-transfers — delete both sides.
    await db.delete(
      table,
      where: 'wallet_id = ? AND transfer_wallet_id = ?',
      whereArgs: [fromId, toId],
    );
    await db.delete(
      table,
      where: 'wallet_id = ? AND transfer_wallet_id = ?',
      whereArgs: [toId, fromId],
    );
    await db.rawUpdate('UPDATE $table SET wallet_id = ? WHERE wallet_id = ?', [
      toId,
      fromId,
    ]);
    await db.rawUpdate(
      'UPDATE $table SET transfer_wallet_id = ? WHERE transfer_wallet_id = ?',
      [toId, fromId],
    );
  }

  @override
  Future<void> archiveWallet(int id, bool isArchived) async {
    _logger.debug('${isArchived ? 'Archiving' : 'Unarchiving'} wallet ID $id');
    final db = (await database)!;
    final wasSystemDefault =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT is_default FROM wallets WHERE id = ?', [
            id,
          ]),
        ) ==
        1;
    final wasPredefined =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT is_predefined FROM wallets WHERE id = ?', [
            id,
          ]),
        ) ==
        1;
    await db.update(
      'wallets',
      {'is_archived': isArchived ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
    if (isArchived && wasSystemDefault) await _ensureDefaultWallet(db);
    if (isArchived && wasPredefined) await _ensurePredefinedWallet(db);
    _logger.info('Wallet ID $id ${isArchived ? 'archived' : 'unarchived'}');
    _notifyDatabaseChanged();
  }

  /// Promotes the first active wallet to default.
  /// The original Default Wallet cannot be deleted, so there is always at least
  /// one active wallet available.
  Future<void> _ensureDefaultWallet(dynamic db) async {
    final rows = await db.rawQuery(
      'SELECT id FROM wallets WHERE is_archived = 0 ORDER BY sort_order LIMIT 1',
    );
    if (rows.isNotEmpty) {
      final nextId = rows.first['id'] as int;
      await db.rawUpdate('UPDATE wallets SET is_default = 0');
      await db.rawUpdate('UPDATE wallets SET is_default = 1 WHERE id = ?', [
        nextId,
      ]);
    }
  }

  Future<void> _ensurePredefinedWallet(dynamic db) async {
    // If no predefined wallet, set the first non-archived wallet as predefined
    final existingPredefined = await db.rawQuery(
      'SELECT id FROM wallets WHERE is_predefined = 1',
    );
    if (existingPredefined.isEmpty) {
      final rows = await db.rawQuery(
        'SELECT id FROM wallets WHERE is_archived = 0 ORDER BY sort_order LIMIT 1',
      );
      if (rows.isNotEmpty) {
        final nextId = rows.first['id'] as int;
        await db.rawUpdate(
          'UPDATE wallets SET is_predefined = 1 WHERE id = ?',
          [nextId],
        );
      }
    }
  }

  @override
  Future<void> setDefaultWallet(int id) async {
    final db = (await database)!;
    await db.rawUpdate('UPDATE wallets SET is_default = 0');
    await db.rawUpdate('UPDATE wallets SET is_default = 1 WHERE id = ?', [id]);
    _logger.info('Default wallet set: ID $id');
  }

  @override
  Future<void> setPredefinedWallet(int id) async {
    final db = (await database)!;
    await db.rawUpdate('UPDATE wallets SET is_predefined = 0');
    await db.rawUpdate('UPDATE wallets SET is_predefined = 1 WHERE id = ?', [
      id,
    ]);
    _logger.info('Predefined wallet set: ID $id');
  }

  @override
  Future<Wallet?> getPredefinedWallet() =>
      _getWalletByFlag('is_predefined', null);

  @override
  Future<Wallet?> getPredefinedWalletForProfile(int? profileId) =>
      _getWalletByFlag('is_predefined', profileId);

  @override
  Future<Wallet?> getDefaultWallet() => _getWalletByFlag('is_default', null);

  @override
  Future<Wallet?> getDefaultWalletForProfile(int? profileId) =>
      _getWalletByFlag('is_default', profileId);

  /// Returns the first wallet with [flagColumn] set to 1, scoped to
  /// [profileId] when non-null, together with its computed balance.
  Future<Wallet?> _getWalletByFlag(String flagColumn, int? profileId) async {
    final db = (await database)!;
    final profileFilter = profileId != null ? "AND w.profile_id = ?" : "";
    final maps = await db.rawQuery("""
      SELECT w.*,
             COALESCE(SUM(r.value), 0) +
             COALESCE((SELECT SUM(ABS(COALESCE(t.transfer_value, t.value))) FROM records t WHERE t.transfer_wallet_id = w.id), 0) +
             w.initial_amount AS balance
      FROM wallets w
      LEFT JOIN records r ON r.wallet_id = w.id
      WHERE w.$flagColumn = 1 $profileFilter
      GROUP BY w.id
      ORDER BY w.id
      LIMIT 1
    """, profileId != null ? [profileId] : []);
    if (maps.isEmpty) return null;
    return Wallet.fromMap(Map<String, dynamic>.from(maps.first));
  }

  @override
  Future<void> resetWalletOrderIndexes(List<Wallet> ordered) async {
    final db = (await database)!;
    _logger.debug('Resetting order for ${ordered.length} wallets');
    final batch = db.batch();
    for (int i = 0; i < ordered.length; i++) {
      batch.update(
        'wallets',
        {'sort_order': i},
        where: 'id = ?',
        whereArgs: [ordered[i].id],
      );
    }
    await batch.commit(noResult: true);
    _notifyDatabaseChanged();
  }

  @override
  Future<List<Category>> getCategoriesByType(CategoryType categoryType) async {
    final db = (await database)!;
    List<Map> results = await db.query(
      "categories",
      where: "category_type = ?",
      whereArgs: [categoryType.index],
    );
    return List.generate(results.length, (i) {
      return Category.fromMap(results[i] as Map<String, dynamic>);
    });
  }

  Future<Record?> getRecordById(String id) async {
    final db = (await database)!;
    var maps = await db.rawQuery(
      """
            SELECT
                m.*,
                m.rowid AS creation_order,
                c.name,
                c.color,
                c.category_type,
                c.icon,
                c.icon_emoji,
                c.is_archived,
                GROUP_CONCAT(rt.tag_name) AS tags
            FROM records AS m
            LEFT JOIN categories AS c
                ON m.category_name = c.name AND m.category_type = c.category_type
            LEFT JOIN records_tags AS rt
                ON m.id = rt.record_id
            WHERE m.id = ?
            GROUP BY m.id
        """,
      [id],
    );

    var results = List.generate(maps.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return Record.fromMap(currentRowMap);
    });

    return results.isNotEmpty ? results[0] : null;
  }

  @override
  Future<int> updateRecordById(String? movementId, Record? newMovement) async {
    final db = (await database)!;
    var recordMap = newMovement!.toMap();
    if (recordMap['id'] == null) {
      recordMap['id'] = movementId;
    }
    int updatedRows = await db.update(
      "records",
      recordMap,
      where: "id = ?",
      whereArgs: [movementId],
    );

    // Delete existing tags for the record
    await db.delete(
      "records_tags",
      where: "record_id = ?",
      whereArgs: [movementId],
    );

    // Insert new tags into records_tags table
    for (String tag in newMovement.tags) {
      if (movementId != null && tag.trim().isNotEmpty) {
        await db.insert("records_tags", {
          'record_id': movementId,
          'tag_name': tag,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
    _logger.info(
        'Record updated: ID $movementId (${newMovement.tags.length} tags)');
    _notifyDatabaseChanged();
    return updatedRows;
  }

  @override
  Future<void> deleteRecordById(String? id) async {
    final db = (await database)!;
    await db.delete("records", where: "id = ?", whereArgs: [id]);
    // There is a db trigger, deleting a record automatically delete the associated tags
    _notifyDatabaseChanged();
  }

  @override
  Future<void> deleteRecordsInBatch(List<String> ids) async {
    if (ids.isEmpty) return;
    _logger.debug('Batch deleting ${ids.length} records');
    final db = (await database)!;
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.delete("records", where: "id IN ($placeholders)", whereArgs: ids);
    _logger.info('Batch deleted ${ids.length} records');
    // There is a db trigger, deleting a record automatically delete the associated tags
    _notifyDatabaseChanged();
  }

  @override
  Future<void> updateRecordWalletInBatch(List<String> ids, int? walletId) async {
    if (ids.isEmpty) return;
    _logger.debug('Batch moving ${ids.length} records to wallet ID $walletId');
    final db = (await database)!;
    final placeholders = List.filled(ids.length, '?').join(',');
    await db.update(
      "records",
      {"wallet_id": walletId},
      where: "id IN ($placeholders)",
      whereArgs: ids,
    );
    _logger.info('Batch moved ${ids.length} records to wallet ID $walletId');
    _notifyDatabaseChanged();
  }

  @override
  Future<void> duplicateRecordsInBatch(List<String> ids) async {
    if (ids.isEmpty) return;
    _logger.debug('Batch duplicating ${ids.length} records');
    final now = DateTime.now().toUtc();

    for (final id in ids) {
      final record = await getRecordById(id);
      if (record == null) continue;

      final duplicate = Record(
        record.value,
        record.title,
        record.category,
        now,
        description: record.description,
        tags: Set.from(record.tags),
        walletId: record.walletId,
        transferWalletId: record.transferWalletId,
        transferValue: record.transferValue,
        recurrencePatternId: record.recurrencePatternId,
        profileId: record.profileId,
        timeZoneName: record.timeZoneName,
      );
      await addRecord(duplicate);
    }
    _logger.info('Batch duplicated ${ids.length} records');
    _notifyDatabaseChanged();
  }

  @override
  Future<void> deleteFutureRecordsByPatternId(
    String recurrentPatternId,
    DateTime startingDate,
  ) async {
    final db = (await database)!;
    int millisecondsSinceEpoch = startingDate.millisecondsSinceEpoch;
    await db.delete(
      "records",
      where: "recurrence_id = ? AND datetime >= ?",
      whereArgs: [recurrentPatternId, millisecondsSinceEpoch],
    );
    // There is a db trigger, deleting a record automatically delete the associated tags
    _logger.info('Future records deleted for pattern $recurrentPatternId');
    _notifyDatabaseChanged();
  }

  @override
  Future<List<RecurrentRecordPattern>> getRecurrentRecordPatterns({
    int? profileId,
  }) async {
    final db = (await database)!;
    final profileFilter = profileId != null
        ? "WHERE m.profile_id = $profileId"
        : "";
    var maps = await db.rawQuery("""
            SELECT m.*, c.name, c.color, c.category_type, c.icon, c.icon_emoji, c.is_archived, m.tags
            FROM recurrent_record_patterns as m LEFT JOIN categories as c ON m.category_name = c.name AND m.category_type = c.category_type
            $profileFilter
        """);

    var results = List.generate(maps.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return RecurrentRecordPattern.fromMap(currentRowMap);
    });

    return results;
  }

  @override
  Future<RecurrentRecordPattern?> getRecurrentRecordPattern(
    String? recurrentPatternId,
  ) async {
    final db = (await database)!;
    var maps = await db.rawQuery(
      """
            SELECT m.*, c.name, c.color, c.category_type, c.icon, c.icon_emoji, m.tags
            FROM recurrent_record_patterns as m LEFT JOIN categories as c ON m.category_name = c.name AND m.category_type = c.category_type
            WHERE m.id = ?
        """,
      [recurrentPatternId],
    );

    var results = List.generate(maps.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return RecurrentRecordPattern.fromMap(currentRowMap);
    });

    return results.isNotEmpty ? results[0] : null;
  }

  @override
  Future<int> addRecurrentRecordPattern(
    RecurrentRecordPattern recordPattern,
  ) async {
    final db = (await database)!;
    recordPattern.id ??= Uuid().v4();
    recordPattern.profileId ??= ProfileService.instance.activeProfileId;
    _notifyDatabaseChanged();
    final id = await db.insert("recurrent_record_patterns", recordPattern.toMap());
    _logger.info(
        'Recurrent pattern added: ID ${recordPattern.id} (${recordPattern.title})');
    return id;
  }

  @override
  Future<void> deleteRecurrentRecordPatternById(
    String? recurrentPatternId,
  ) async {
    final db = (await database)!;
    await db.delete(
      "recurrent_record_patterns",
      where: "id = ?",
      whereArgs: [recurrentPatternId],
    );
    _logger.info('Recurrent pattern deleted: ID $recurrentPatternId');
    _notifyDatabaseChanged();
  }

  @override
  Future<int> updateRecordPatternById(
    String? recurrentPatternId,
    RecurrentRecordPattern pattern,
  ) async {
    final db = (await database)!;
    var patternMap = pattern.toMap();
    final updated = await db.update(
      "recurrent_record_patterns",
      patternMap,
      where: "id = ?",
      whereArgs: [recurrentPatternId],
    );
    _logger.info('Recurrent pattern updated: ID $recurrentPatternId');
    _notifyDatabaseChanged();
    return updated;
  }

  @override
  Future<DateTime?> getDateTimeFirstRecord() async {
    final db = await database;
    final maps = await db?.rawQuery("""
        SELECT m.*, c.name, c.color, c.category_type, c.icon, c.icon_emoji
        FROM records as m LEFT JOIN categories as c ON m.category_name = c.name AND m.category_type = c.category_type
        ORDER BY m.datetime ASC
        LIMIT 1
      """);

    var results = List.generate(maps!.length, (i) {
      Map<String, dynamic> currentRowMap = Map<String, dynamic>.from(maps[i]);
      currentRowMap["category"] = Category.fromNullableMap(currentRowMap);
      return Record.fromMap(currentRowMap);
    });

    return results.isNotEmpty ? results[0].utcDateTime : null;
  }

  Future<void> archiveCategory(
    String categoryName,
    CategoryType categoryType,
    bool isArchived,
  ) async {
    final db = (await database)!;

    // Convert the boolean `isArchived` to integer (1 for true, 0 for false)
    int isArchivedInt = isArchived ? 1 : 0;

    // Update the category in the database
    await db.update(
      "categories",
      {"is_archived": isArchivedInt},
      where: "name = ? AND category_type = ?",
      whereArgs: [categoryName, categoryType.index],
    );
    _logger.info(
        'Category ${isArchived ? 'archived' : 'unarchived'}: $categoryName');
    _notifyDatabaseChanged();
  }

  @override
  Future<void> resetCategoryOrderIndexes(
    List<Category> orderedCategories,
  ) async {
    final db = (await database)!;
    _logger.debug('Resetting order for ${orderedCategories.length} categories');

    // Update the sortOrder of each category based on its index in the ordered list
    for (int i = 0; i < orderedCategories.length; i++) {
      Category category = orderedCategories[i];
      int sortOrder =
          i; // Index of category in the ordered list is the sortOrder

      await db.update(
        "categories",
        {"sort_order": sortOrder},
        where: "name = ? AND category_type = ?",
        whereArgs: [category.name, category.categoryType!.index],
      );
    }
    _notifyDatabaseChanged();
  }

  @override
  Future<Set<String>> getRecentlyUsedTags() async {
    final db = (await database)!;
    final List<Map<String, dynamic>> maps = await db.rawQuery('''
      SELECT rt.tag_name
      FROM records_tags AS rt
      INNER JOIN (
        SELECT id, datetime
        FROM records
        ORDER BY datetime DESC
        LIMIT 10
      ) recent ON rt.record_id = recent.id
      GROUP BY rt.tag_name
      ORDER BY MAX(recent.datetime) DESC
    ''');
    return List.generate(
      maps.length,
      (i) => maps[i]['tag_name'] as String,
    ).toSet();
  }

  Future<void> renameTag(String oldTagName, String newTagName) async {
    final db = (await database)!;

    await db.transaction((txn) async {
      // 1. Find all record IDs associated with the old tag.
      final recordsWithOldTag = await txn.query(
        'records_tags',
        columns: ['record_id'],
        where: 'tag_name = ?',
        whereArgs: [oldTagName],
      );

      // 2. Delete all existing associations for the old tag.
      await txn.delete(
        'records_tags',
        where: 'tag_name = ?',
        whereArgs: [oldTagName],
      );

      // 3. Insert the associations with the new tag name.
      final batch = txn.batch();
      for (var row in recordsWithOldTag) {
        batch.insert('records_tags', {
          'record_id': row['record_id'],
          'tag_name': newTagName,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit();
    });
    _logger.info('Tag renamed: $oldTagName -> $newTagName');
    _notifyDatabaseChanged();
  }

  Future<void> deleteTag(String tagName) async {
    final db = (await database)!;

    // Delete all entries with the given tag_name in records_tags
    await db.delete(
      'records_tags',
      where: 'tag_name = ?',
      whereArgs: [tagName],
    );
    _logger.info('Tag deleted: $tagName');
    _notifyDatabaseChanged();
  }
}
