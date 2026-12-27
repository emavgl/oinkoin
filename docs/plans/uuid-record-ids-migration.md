# Plan: UUID record IDs

Status: **implemented** in schema v35 (PR #457).
Related: issue #452 (backup restore dropped identical records), fixed in 1.16.2 by
making the content-based dedupe one-to-one (`addRecordsInBatch`).

Downgrade: **not supported**. §5 (reversible ids / two-release rollout) is
superseded and kept only as history: the uuid -> integer converter, the
`onDowngrade` handler and the release-N requirement were removed after the v35
release. A build that expects integer ids cannot read a v35 database, and
reinstalling an older build is not a supported path. What keeps the upgrade safe
is the migration itself: it runs in the transaction sqflite opens for
`onUpgrade` (a throw rolls back records, tags and the version bump) and it
verifies the rebuilt tables before committing (counts, id type, no missing ids,
`PRAGMA integrity_check`). §5.a is what is actually implemented.

Owner: TBD

Implemented in this branch (see the commit diff for details):

* models and database API use `String` record ids (`Record.id`,
  `RecordTagAssociation.recordId`, `getRecordById`, batch delete/move/duplicate,
  `getTagsForRecord`);
* schema v35 (`records.id TEXT PRIMARY KEY NOT NULL`, no default: the app
  always generates the uuid, so a missing id fails loudly instead of being
  invented by the database) plus
  `_migrateTo35` that rebuilds `records`/`records_tags` from integer ids in
  creation order and recreates the triggers, with before/after count assertions;
* restore keeps ids (`addRecordsInBatch(..., preserveIds: true)`), legacy
  integer-id backups fall back to the 1.16.2 content check, tag associations are
  resolved through uuid or legacy id;
* tags are always attached through the id of the record that was just inserted
  (`addRecordsInBatch`, `addRecordsInBatchNoDuplicateCheck`), including the CSV
  import path;
* ordering tie-breaks use `rowid` (`creation_order` exposed on `Record`,
  currency-rate query) instead of the integer id;
* tests: `test/database/migration_uuid_ids_test.dart` (migration, triggers,
  idempotency), `test/database/pre_migration_snapshot_test.dart` (the copy and
  the rollback of a failed conversion) and `test/backup/restore_uuid_ids_test.dart`
  (identity based restore, legacy backups, repeated imports).

Not implemented (belongs to the preparatory release N, §5.1): making an
integer-id build accept *uuid-id backups* (Phase P step 4). Current builds already
accept both.

### 5.a Safety conditions in the shipped migration

* `RecordIdConversionService.convertToUuidIds` looks at the `id` column type, so
  it is a no-op on an already converted database instead of a second rewrite.
* The conversion runs in one transaction and verifies before the commit: record
  and *attached* tag counts unchanged (orphaned tag rows are ignored, so old
  databases cannot fail on them), `id` is `TEXT`, no record is left without an
  id, `PRAGMA integrity_check` is `ok`. A mismatch throws and rolls back.
* Triggers are recreated after the table rebuild (`recreateRecordTriggers`).
* A best-effort copy of the file is taken before any schema change
  (`VACUUM INTO` on a version-less connection, checkpoint + copy as fallback,
  `quick_check` + row counts as verification, 7 days of retention). It is a
  recovery aid, **not** a downgrade path, and it never blocks the upgrade.
* New ids are assigned in creation order (`ORDER BY id`), so the rebuilt table's
  `rowid` sequence still matches the original insertion order.

## 1. Why

Records are identified by an `INTEGER PRIMARY KEY AUTOINCREMENT`. That id is
**database-local**, so it is discarded by the backup/restore path
(`addRecordsInBatch` sets `record.id = null`) and `_obackup.json` files carry ids
that only mean something inside the database they were exported from.

Because ids are not portable, "does this record already exist?" cannot be
answered by identity and must be answered by **comparing content**: amount,
datetime, title, category, wallet, description. Content is not identity:

* Two identical expenses bought at the same minute are legal and must coexist
  (issue #452) — the 1.16.2 one-to-one matching works around this, but the check
  is still fuzzy and expensive:
  * each import row runs a `SELECT COUNT(*)` over a table with **no indexes**,
    i.e. O(n·m) on a large restore;
  * records that were created independently on two devices and only *look* alike
    are silently merged on restore;
* tag associations have no stable target, so they must be resolved by re-querying
  the record by its fields (`addRecordsInBatchNoDuplicateCheck`, used by the CSV
  importer, still does this and can attach tags to the wrong identical twin).

With a UUID, "same record" becomes decidable:

* restore/merge is `INSERT OR IGNORE` on the primary key — exact, indexed and
  idempotent;
* identical-looking records are distinct because their ids differ;
* `records_tags.record_id` points at a real record in both DB and backup, so no
  field lookup is needed anywhere;
* the fuzzy checks in `addRecordsInBatch` can be deleted for current backups and
  kept only as a legacy path.

## 2. Goals / non-goals

Goals

1. `records.id` becomes a UUID (`TEXT`), generated by the app, preserved across
   backup/export/restore.
2. Restoring a backup on top of newer data keeps working: records already present
   are skipped **by id**, not by content.
3. Old (integer-id) backups still import correctly.
4. No regression in record ordering, selection, editing, duplicating, deleting,
   CSV import, recurrent records, budgets or the home widget.
5. ~~A downgrade to the previous release works automatically and losslessly~~
   Dropped: downgrades are not supported (§5). The upgrade must not create any
   additional copy of the user's data.

Non-goals (possible follow-ups, not in this change)

* **Downgrade to releases older than the preparatory one** — only the release that
  ships the int-conversion can perform it. Older builds fail loudly on a migrated
  database (no data loss), see §5.4.
* Any automatic, silent backup of user data, in particular outside the app's
  private storage (§5.5).
* UUIDs for `wallets`, `profiles`, `categories`, `budgets`. Note that wallets have
  the same class of problem today (restore matches wallets by name/default flag),
  so this is a candidate for a later change.
* Any sync / multi-device merge feature.
* Changing the backup envelope format beyond the `records` / `record_tag_associations`
  id representation.

## 3. Target design

### 3.1 Schema (v35)

```sql
CREATE TABLE records (
    id          TEXT PRIMARY KEY NOT NULL, -- uuid v4, generated by the app
    datetime    INTEGER,
    timezone    TEXT,
    value       REAL,
    title       TEXT,
    description TEXT,
    category_name TEXT,
    category_type INTEGER,
    recurrence_id TEXT,
    wallet_id   INTEGER,
    transfer_wallet_id INTEGER,
    transfer_value REAL,
    profile_id  INTEGER
);

CREATE TABLE records_tags (
    record_id TEXT NOT NULL,
    tag_name  TEXT NOT NULL,
    PRIMARY KEY (record_id, tag_name)
);
```

* `records` stays a rowid table (no `WITHOUT ROWID`), so the hidden `rowid`
  remains a monotonic insertion counter and can replace the current
  `ORDER BY … id DESC` tie-breaks without adding a column (see §3.4).
* No `AUTOINCREMENT`, no `INTEGER` affinity on `id`: inserting a uuid string must
  not be coerced.
* `NOT NULL` is required: without it SQLite still accepts `NULL` in a non-integer
  `PRIMARY KEY` (a documented legacy quirk), and a persisted record with a null id
  would be treated as "not saved yet" by the UI.
* Triggers (`update_category_usage`, `update_category_usage_on_update`,
  `update_category_usage_on_delete`, `delete_record_tags`) only reference
  `NEW.id` / `OLD.id`, so their bodies are unchanged — but they must be recreated
  after the table rebuild (dropping a table drops its triggers).

### 3.2 Model and API types

| Surface | Today | After |
| --- | --- | --- |
| `Record.id` | `int?` | `String?` |
| `Record.fromMap` / `toMap` | `map['id']` int | `map['id']` String |
| `RecordTagAssociation.recordId` | `int` | `String` |
| `DatabaseInterface.addRecord` | `Future<int>` | `Future<String>` |
| `getRecordById` | `int id` | `String id` |
| `deleteRecordById` | `int? id` | `String? id` |
| `deleteRecordsInBatch` | `List<int>` | `List<String>` |
| `duplicateRecordsInBatch` | `List<int>` | `List<String>` |
| `updateRecordById` | `int? recordId` | `String? recordId` |
| `updateRecordWalletInBatch` | `List<int> ids` | `List<String> ids` |
| UI selection | `Set<int> _selectedRecordIds` | `Set<String>` |

UUID generation follows the existing convention for
`recurrent_record_patterns` (`lib/services/database/sqlite-database.dart`,
`Uuid().v4()`), and is done in `addRecord` / `addRecordsInBatch` when
`record.id == null`. `id == null` keeps meaning "not persisted yet" for the UI
(`edit-record-page.dart` relies on it).

### 3.3 Backup format and merge semantics

`Backup.toMap` already writes `records[].id`; after the change it writes a uuid
string. `record_tag_associations[].record_id` matches it directly.

Import rules, decided by the **type of the id found in the file** (more robust
than relying on `database_version`, which is a string in old backups):

| Backup id | Behaviour on import |
| --- | --- |
| `String` (uuid) | Keep the id, insert with `INSERT OR IGNORE`. Records already in the DB are skipped by primary key; records that merely look identical are kept. No content matching. |
| `int` (legacy, `database_version` ≤ 33) | Generate a new uuid per record. Keep the 1.16.2 one-to-one content check as the dedupe fallback (it is the only option for id-less records), and build `backup int id → new uuid` to remap `record_tag_associations`. |
| absent | Generate a new uuid; no dedupe (legacy edge case: old files without ids). |

Also required:

* `BackupService.importDataFromBackupFile` currently drops ids implicitly via
  `addRecordsInBatch`; add an explicit "preserve ids" flag or a dedicated
  `addRecordsInBatchPreservingIds` so CSV import keeps generating new ids.
* `recordIdToTags` map in `BackupService` becomes `<String, Set<String>>` for
  current backups, with the int→uuid remap for legacy ones.
* Wallet/profile remapping stays as-is (records still get remapped
  `wallet_id` / `profile_id`).

### 3.4 Ordering

Two places use the integer id as an insertion-order tie-break:

* `SqliteDatabase.getLatestMainCurrencyTransferRates`:
  `ORDER BY r.datetime DESC, r.id DESC`
* `records-utility-functions.dart` (`groupRecordsByDay` sort):
  `(b.id ?? 0).compareTo(a.id ?? 0)`

Both must switch to insertion order (`ORDER BY r.datetime DESC, r.rowid DESC`,
and a `rowid` exposed as e.g. `record_order`/`created_at` when sorting in Dart),
because uuids are not monotonic. The migration copies rows in ascending old id
order so rowids keep matching the previous creation order.

### 3.5 Other surfaces to audit

* `getMatchingRecord(Record?)` — content lookup used by CSV/import paths; keep,
  but document it is content-based.
* `addRecordsInBatchNoDuplicateCheck` (CSV import) — replace its "find the record
  by fields to attach tags" step with the id returned by the insert; this also
  fixes tag attachment for identical twins in CSV imports.
* `csv-service.dart` — no ids are exported; nothing to change.
* `records-page.dart`, `records-day-list.dart`, `records-per-day-card.dart` —
  `Set<int>` → `Set<String>`.
* Home widget / budget / statistics code uses wallet and budget ids only —
  untouched.

## 4. Phased implementation

### Phase 0 — audit (0.5 day)

* `grep -rn "int? id\|int id\|\.id!\|getRecordById\|deleteRecordById\|deleteRecordsInBatch\|duplicateRecordsInBatch\|updateRecordById\|updateRecordWalletInBatch" lib/` and record every hit in a checklist on this issue/PR.
* Confirm no other table references `records.id` besides `records_tags`.

### Phase P — preparatory release, release N (1 day, ships first)

Release N keeps integer ids but gains the ability to open a UUID database and
convert it back, so that downgrading from release N+1 is lossless (§5).

1. Replace `onDowngrade: SqliteMigrationService.onUpgrade` in
   `SqliteDatabase.init()` with a real handler dispatching to
   `SqliteMigrationService.onDowngrade(db, oldVersion, newVersion)`.
2. Implement `_downgradeFromUuids` (uuid → int):
   1. schema-detecting guard: `PRAGMA table_info(records)` — if `id` is not
      `TEXT`, return immediately (idempotent);
   2. single transaction; build `uuid → new int id` for every record in `rowid`
      order (creation order, see §3.4) into a temp table;
   3. create `records_new (id INTEGER PRIMARY KEY AUTOINCREMENT, …)` and copy in
      the same `rowid` order so ids 1..N match creation order;
   4. rewrite `records_tags` through the map, drop/rename, recreate the four
      triggers;
   5. assert record and tag-association counts before/after, roll back on
      mismatch.
3. Do not touch `user_version` in the handler: sqflite writes it after the
   callback returns.
4. Recommended (see §10): tolerate UUID-id backups in N, so a backup made by
   N+1 can also be restored by N (non-int `id` kept in a transient field, tags
   resolved through it, new integer ids assigned on insert).
5. Tests: the round-trip fixture lives here (int → uuid → int), so it can be
   written before the UUID schema exists — see Phase 6.
6. Release notes: no user-visible change; mention that the release prepares for a
   future storage change.

### Phase 1 — model + interface (0.5 day)

1. `lib/models/record.dart`: `String? id`, `fromMap`/`toMap`.
2. `lib/models/record-tag-association.dart`: `String recordId`.
3. `lib/services/database/database-interface.dart`: signatures per §3.2.
4. Regenerate mocks (`flutter pub run build_runner build`), update
   `test/backup/*.mocks.dart`.

### Phase 2 — schema v35 (1 day)

1. `SqliteDatabase.version` 33 → **35** (34 is taken by a counter repair that ships first).
2. `_createRecordsTable` / `_createRecordsTagsTable` use TEXT ids (fresh installs).
3. **Idempotency guard (required):** `_migrateTo35` starts by inspecting
   `PRAGMA table_info(records)`. If the `id` column already has `TEXT` type, the
   migration returns immediately. This is not optional: a downgrade resets
   `user_version` to 33 (§5.3), so the upgrade runs again on an already-migrated
   database.
4. `_migrateTo35` in `SqliteMigrationService`:
   1. inside a single transaction;
   2. read `SELECT id FROM records ORDER BY id`, generate a uuid per row in Dart
      (chunked, e.g. 5 000 ids per statement) into a temp table
      `records_id_map(old_id INTEGER PRIMARY KEY, new_id TEXT NOT NULL)`;
   3. `CREATE TABLE records_new (id TEXT PRIMARY KEY NOT NULL, …)` and
      `INSERT INTO records_new SELECT m.new_id, r.datetime, … FROM records r JOIN records_id_map m ON m.old_id = r.id ORDER BY r.id`
      (ascending old id ⇒ rowid order preserved);
   4. `CREATE TABLE records_tags_new (record_id TEXT NOT NULL, tag_name TEXT NOT NULL, PRIMARY KEY (record_id, tag_name))` and copy via the map;
   5. drop old tables, rename, recreate the four triggers;
   6. verify `COUNT(*)` of records and tag associations before/after and roll back
      on mismatch;
   7. drop `records_id_map`.
6. Register `_migrateTo35` in `migrationFunctions`.
7. Make sure the migration is safe if the database file is copied (automatic
   database copy) mid-upgrade: the migration runs before any read.

### Phase 3 — database layer (1 day)

* `addRecord`: `record.id ??= Uuid().v4()`, insert with the map containing `id`,
  return `String`.
* `addRecordsInBatch`: assign uuids, insert with `INSERT OR IGNORE` (see §6 for
  the legacy flag), keep one transaction + per-insert id for tags.
* `getRecordById`, `updateRecordById`, `deleteRecordById`,
  `deleteRecordsInBatch`, `duplicateRecordsInBatch`,
  `updateRecordWalletInBatch`: `String` ids.
* `duplicateRecordsInBatch`: clear `id` on the copy so a new uuid is generated.
* Ordering fixes from §3.4.

### Phase 4 — backup import/export (1 day)

* `addRecordsInBatch` gains `{bool preserveIds = false}` (or a separate method):
  * `preserveIds: true` + uuid id ⇒ insert with that id, `INSERT OR IGNORE`;
  * `preserveIds: true` + int/absent id ⇒ legacy path: generate uuid + 1.16.2
    one-to-one content check.
* `BackupService.importDataFromBackupFile`:
  * detect legacy backups (`id is int`);
  * build `oldRecordId → newUuid` and remap `record_tag_associations`;
  * attach tags through the per-insert id (already the case in 1.16.2).
* `_countDuplicateRecords` / `_duplicateSignature` stay, but only reachable from
  the legacy path.
* Update `Backup` doc/comments and the `database_version` written by
  `createJsonBackupFile` (it uses `SqliteDatabase.version`, so it becomes `35`).

### Phase 5 — UI + CSV (0.5 day)

* `Set<int>` → `Set<String>` in records selection widgets.
* `addRecordsInBatchNoDuplicateCheck`: attach tags by inserted id (§3.5).
* Grep for `int` casts of record ids in the UI and `as int` on `map['id']`.

### Phase 6 — tests (1.5 days)

Update (fixtures with integer ids stay as *legacy* fixtures, add uuid variants):

* `test/test_database_test.dart` — CRUD by uuid, batch add, duplicate/delete/move.
* `test/backup/restore_tag_integrity_test.dart`,
  `test/backup/import_tag_association_bug_test.dart`,
  `test/backup_import_tag_bug_test.dart`,
  `test/backup/restore_identical_records_test.dart`,
  `test/backup/user_data_import_verification_test.dart`,
  `test/backup/null_category_backup_integration_test.dart`,
  `test/backup/preferences_backup_integration_test.dart`,
  `test/backup/backup_service_test.dart`.
* `test/wallets/wallet_backup*_test.dart`, `test/profiles/profile_backup_test.dart`.
* `test/recurrent_pattern_edit_test.dart`, `test/future_recurrent_records_test.dart`,
  `test/csv_import*_test.dart`, `test/batch_records_operations_test.dart`.
* Migrations: add `test/database/migration_uuid_ids_test.dart` (new) covering
  * v33 DB with records + tags + triggers → v35: ids become unique uuids, tags
    still attached to the same records, category usage counters unchanged,
    rowid order preserved, record count equal;
  * empty DB;
  * large DB (e.g. 5 000 records, a few hundred tags) for both correctness and
    reasonable runtime.

New tests:

* restore of a uuid backup is idempotent: importing twice adds no records;
* two identical records with distinct uuids are both restored and keep their own
  tags;
* restoring a uuid backup over a DB that already holds one of the two records
  skips exactly that one (id match) and inserts the other;
* legacy int-id backup still restores with the 1.16.2 one-to-one behaviour;
* CSV import of two identical rows attaches each row's tags to its own record;
* `_migrateTo35` on an already-migrated (TEXT id) database is a no-op and never
  rewrites ids (downgrade/re-upgrade path, §5.3);
* round trip on a fixture database (Phase P + Phase 2): v33 → v35 →
  `_downgradeFromUuids` → v33 keeps the record count, the tag associations and the
  creation order (ids 1..N in `rowid` order), and a subsequent upgrade again
  produces unique uuids;
* the upgrade does not create any extra file containing user data (guarded by a
  test that lists the app documents directory before/after migration);
* (if the §10 item is accepted) a UUID-id backup restores on release N with new
  integer ids and the same one-to-one content dedupe.

### Phase 7 — release, release N+1 (0.5 day)

* Release N must already be out (Phase P) before this ships, otherwise the
downgrade guarantee does not exist for the users.
* Bump patch/minor version through the normal release flow
  (`gh release create` ⇒ `on-release` workflow bumps `pubspec.yaml`,
  `metadata/…/changelogs/<code>.txt`, `distribution/whatsnew`).
* Changelog bullets:
  * "Records now have stable IDs, so a backup restores exactly the records it
    contains, including identical ones."
  * "Backups created by this version cannot be imported by older versions."
* Blog post note for the one-way *backup* compatibility and the two-release
  rollout (§5.1).

## 5. Reversible ids (decision: D) — SUPERSEDED, not implemented

> The decision below was dropped before release: downgrades are not supported, so
> the reverse converter, the `onDowngrade` handler and the release-N rollout were
> removed. See §5.a at the top of this document for what actually ships. The rest
> of this section is kept as the reasoning that was considered and rejected.

Decision at planning time: keep the clean single-identity schema (**option A**)
and make the id migration **reversible**, so downgrading to the previous release
works automatically. The upgrade never writes a copy of the user's data anywhere.

### 5.1 Two-release rollout

| Release | Contents |
| --- | --- |
| **N** (preparatory, integer ids) | real `onDowngrade` handler that converts a UUID schema back to integer ids; schema-detecting/idempotent guards; optionally tolerates UUID-id backups (§10) |
| **N+1** | schema v35, uuid ids, id-preserving restore |

Release N must be public *before* N+1 ships: the downgrade code has to be
installed already, since old binaries cannot be patched.

### 5.2 Downgrade converter (uuid → int), shipped in release N

`SqliteMigrationService.onDowngrade(db, oldVersion, newVersion)` →
`_downgradeFromUuids`:

1. `PRAGMA table_info(records)`; if `id` is not `TEXT`, return (no-op, idempotent).
2. In one transaction, assign integers to records in **`rowid` order** into a
   temp table `uuid → new_id`.
3. Create `records_new (id INTEGER PRIMARY KEY AUTOINCREMENT, …)` and copy in the
   same `rowid` order, so ids 1..N reproduce the original creation order.
4. Rewrite `records_tags` through the map, drop/rename, recreate the four
   triggers.
5. Assert record and tag-association counts before/after; roll back on mismatch.
6. Leave `user_version` alone: sqflite writes it after the callback returns.

Why `rowid` and not `datetime`: `datetime` is user-entered (it can be backdated
and two records can share it — issue #452), while `rowid` is the real insertion
order, which is what the `ORDER BY … id DESC` tie-breaks rely on (§3.4). The
upgrade copies rows in ascending old id, so the `rowid` sequence survives the
round trip.

Safety argument: record ids are purely internal. No preference stores them;
`recurrence_id` is an independent uuid; in backups ids are only used to map tag
associations at import time. Reassigning integers therefore loses nothing, and
the tags are rewritten in the same transaction.

### 5.3 What happens today, and the version ping-pong

* `SqliteDatabase.init()` registers `onDowngrade: SqliteMigrationService.onUpgrade`.
  sqflite calls it with `oldVersion = 35`, `newVersion = 33`; the loop
  `for (i = oldVersion + 1; i <= newVersion; i++)` runs zero times, so the file
  opens without an exception, and sqflite then writes `user_version` back to 33.
* A build without `_downgradeFromUuids` then throws a type error in
  `Record.fromMap` (`map['id']`, a `String`, into the `int?` field) on the first
  record read: a loud failure with no data loss, but the app is unusable until
  it is upgraded again.
* Because the file now claims v33, the next upgrade runs `_migrateTo35` again on
already-migrated data. Both directions must therefore be schema-detecting and
idempotent (Phase P step 2.1, Phase 2 step 3), and "every migration must be
idempotent" becomes a standing rule, since a downgrade resets `user_version`
silently.

### 5.4 Limits of the guarantee

* Downgrade **N+1 → N**: automatic, lossless, no user action.
* Downgrade **N+1 → older than N**: not supported *as a direct jump*. The file
  opens and the app fails loudly on the first record read; no data is lost. The
  user must either reinstall N+1, or delete the data and restore a backup (which,
  being made by N+1, is also unreadable there). Document this in the release
  notes.
* Users who skip N and go straight back to an older build are in that second
  case: the guarantee is only as wide as the previous release.
* However, **N converts the database in place and sets the version back to 33**,
  so after one launch of N any older build can open the file again. The recovery
  step for a user who downgraded further than N is therefore "install N once,
  then go back": the data stays int-id based from then on.

### 5.5 Rejected alternatives

| Option | Why not |
| --- | --- |
| **A+** — silent pre-migration JSON backup in the backup folder | An unencrypted dump of all the user's finances written without asking, in a folder other apps can read (`/storage/emulated/0/Documents/oinkoin`, `~/Documents/oinkoin`), and bypassing the opt-in nature of `backupIncludeDatabase`. Also only a *recovery* path (delete + restore), not a downgrade. |
| **Opt-in** pre-upgrade backup (dialog in the upgrade flow) | Consistent with consent, but adds strings/translations and still only recovers pre-upgrade data; the reversible conversion makes it unnecessary. Keep it as an option only if §10 says so. |
| **B** — `id INTEGER PRIMARY KEY` + `uuid TEXT UNIQUE DEFAULT (lower(hex(randomblob(16))))` as identity | Old builds keep working, but the backup must carry both ids forever, tags stay integer-keyed, every query needs a second identity column, and rows written by old builds get random uuids. Permanent complexity for a rare scenario. |
| **C** — identity side table `record_identity(uuid, record_id)` | Same compatibility as B without rebuilding `records`, but adds triggers, a join on every identity read and the same dual-id backup format. |

## 6. Backup compatibility matrix

Let A = releases before N, N = preparatory release, N+1 = uuid release.

| Backup → App | A (int ids) | N (int ids + converter) | N+1 (uuid ids) |
| --- | --- | --- | --- |
| Made by A (int ids) | works | works | works (legacy path: uuid generated + one-to-one content dedupe) |
| Made by N (int ids) | works | works | works (legacy path) |
| Made by N+1 (uuid ids) | **fails** (`Record.fromMap` type error) | fails today; can be made to work (Phase P step 4, §10) | works |

Mitigations for the "new backup on an older app" case:

* document it in the release notes and the in-app backup screen copy if we want
  (a new string ⇒ translation cost — evaluate reusing an existing string);
* the restore already returns `false` and shows "Make sure you have the latest
  version of the app…", which is an acceptable message for this case.

Database downgrade is not supported (§5).

## 7. Risks and mitigations

| Risk | Mitigation |
| --- | --- |
| Migration corrupts records / loses tags | single transaction + before/after count assertions + rollback on mismatch; dedicated migration tests on a real v33 fixture |
| Large DB migration is slow / OOM | chunked id map (5 000), set-based `INSERT … SELECT`, no per-row Dart copy |
| Migration runs twice / partially | schema-detecting guard (Phase 2 step 3) **and** `onUpgrade` version gate; all steps use `IF NOT EXISTS`, and the final rename is the last step |
| Downgrade resets `user_version`, so the next upgrade re-runs `_migrateTo35` | idempotent guard in both directions (§5.3) + round-trip test; standing rule for future migrations |
| `_downgradeFromUuids` mangles ids/tags | run it only from the schema guard, one transaction, count assertions, and the same round-trip test used for the upgrade |
| Downgrade target older than N | documented as unsupported (§5.4); failure is loud and non-destructive |
| Creation order drifts because a table rebuild lost `rowid` order | every `records` rebuild (up and down) must copy `ORDER BY` the previous creation order; assert it in tests |
| A future migration re-introduces an implicit data copy | standing rule: no migration writes user data outside the app's private storage (§5.5) |
| Uuid inserted but `id` still stored as number somewhere | grep for `as int` on ids; type the model as `String?` so the analyzer catches it |
| Ordering regressions (bank-like lists, currency rates) | replace id tie-breaks with `rowid`; copy rows in ascending old id order; add a test asserting tie-break order is unchanged after migration |
| CSV import tag mis-assignment | attach tags by inserted id (§3.5) |
| Users restoring new backups on old versions | release-note warning; restore already reports a clear failure |
| Duplicate-merge behaviour changes for uuid backups | explicit test for the "DB at X, backup at Y" workflow |
| Performance of `INSERT OR IGNORE` for uuid imports | primary key index makes it O(1) per row, i.e. strictly better than today's O(n·m) |

## 8. Acceptance criteria

- [ ] Fresh install creates `records.id TEXT PRIMARY KEY NOT NULL` (schema v35) and the four triggers.
- [ ] Upgrading a v33 database keeps record count, tag associations, category usage counters and insertion order; ids are unique uuids.
- [ ] Re-running `_migrateTo35` on a migrated database is a no-op.
- [ ] The upgrade creates **no** additional file containing user data (asserted in a test).
- [ ] Creating, editing, duplicating, deleting, moving, transferring, filtering by wallet/profile, budgets, statistics, home widget and PDF/CSV export all behave as before.
- [ ] A backup containing two identical records restores both, with the correct balance, and each keeps its own tags.
- [ ] Importing the same uuid backup twice adds no records.
- [ ] Importing a uuid backup over newer data skips exactly the records whose ids already exist and inserts the rest.
- [ ] A 1.16.x backup still restores with the previous semantics (one-to-one content dedupe for repeat imports).
- [ ] No `int` record ids remain in `lib/` (`grep` in the PR description).
- [ ] `flutter analyze` clean; full `flutter test` green.

## 9. Rollback

* Before v35: revert the branch — nothing has changed for users.
* A migration that throws rolls back (records, tags and the version bump), so the
  file stays at v34 and a new build can retry.
* After v35 is committed, there is no downgrade path: a broken v35 is fixed
  forward (a v36 that repairs ids/tags), never by reinstalling an older build.
  The pre-migration copy next to the database holds the v34 data for 7 days, for
  support/recovery only.

## 10. Open questions

1. Legacy backups: keep the 1.16.2 one-to-one content check, or insert everything
   and accept duplicates when the same legacy backup is imported twice? (The plan
   assumes keeping it.)
2. Do we add an explicit `created_at` column for ordering/auditing, or is the
   hidden `rowid` enough? (`rowid` is enough for the two current tie-breaks, but
   is not exportable.)
3. Should the same treatment be applied to `wallets` next (name-based matching on
   restore is the analogous weakness)?
4. Do we want deterministic (uuid v5 from content) ids for **legacy** imports so
   that re-importing the same legacy file is idempotent? Note it reintroduces the
   #452 collision for identical twins, so it would still need the counter-based
   matching for those.
5. Does release N also accept **UUID-id backups** (Phase P step 4)? It needs
   `Record.fromMap` to keep a non-int `id` in a transient field (and
   `RecordTagAssociation.fromMap` to tolerate it) so tags can be mapped, then new
   integer ids on insert. Cheap, and it closes the "downgrade then restore my
   latest backup" gap; recommend yes.
6. Do we want an **opt-in** pre-upgrade backup offered in the upgrade flow?
   Consent-safe, but adds strings in ~24 locales and is redundant with the
   reversible conversion.
