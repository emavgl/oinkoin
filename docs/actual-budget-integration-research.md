# Integrating Oinkoin with Actual Budget — research & recommendation

_Status: research / decision document. Nothing here is implemented yet._

Sources: Actual Budget docs (actualbudget.org/docs), and the actual source of
`actualbudget/actual` @ `master` (packages `api`, `crdt`, `loot-core`,
`sync-server`, npm `@actual-app/api` 26.11.0). All protocol details below were
read from code, not guessed.

---

## 1. TL;DR

Actual exposes **no HTTP/REST API**. Its only supported programmatic interface is
a Node.js package (`@actual-app/api`) that runs a headless copy of the actual
client engine against a local SQLite budget file, plus an **undocumented sync
protocol** (`POST /sync`, protobuf over HTTP) that the official clients use.

Consequences for Oinkoin (Flutter, no networking at all today):

| # | Option | Effort | Risk of breaking | UX | Verdict |
|---|--------|--------|------------------|----|---------|
| A | CSV/OFX **file export** for Actual's importer | 1–2 days | none | manual, file juggling | **Do first** (cheap, zero risk) |
| B | **Native sync client in Dart** (protobuf + CRDT + HTTP) | 3–5 weeks | medium (protocol drift) | fully automatic, no extra infra | **The real feature** |
| C | **Sidecar REST bridge** (`@actual-app/api` behind HTTP, e.g. `actual-http-api` Docker image) | 1 week | low (bridge absorbs drift) | requires user running a container | **Good v1 shortcut / fallback transport** |
| D | Actual-side script pulling from an Oinkoin export | 1–2 days (Oinkoin side) | none | expert-only | **Ship as docs/recipe, not a feature** |
| E | WebView running the experimental browser build of `@actual-app/api` | 1–2 weeks | high | weird | No (except as a spike) |
| F | SimpleFIN-style provider Oinkoin→Actual | ~1 week | medium | needs Oinkoin reachable by server | Wildcard; free dedupe |

Recommended path: **A now → B behind a transport abstraction, with C as an
alternative transport** (the same Dart client talks either to the native
protocol or to a REST bridge). Start with a **write-only push**
(Oinkoin → Actual) which needs no CRDT merkle work, then add pull/reconcile.

The single most important architectural decision: **derive the Actual schema you
write against from the downloaded budget file** (`PRAGMA table_info`) instead of
hard-coding it. Actual ships nightly builds (607 npm versions to date, releases
several times a month) and its budget schema changes constantly.

---

## 2. What Actual actually offers (facts)

### 2.1 No HTTP API — official statement

> "Many people mistake the term 'API' for a HTTP and/or REST-full API. Actual does
> not expose HTTP endpoints that can be called. We do, however, offer a NPM
> package - API - that allows interacting with the product programmatically."
> — <https://actualbudget.org/docs/api/>

Issue `#1384 [Feature] Implement RESTful API` was closed as *completed* by
adding **API keys** (issue `#8010`), not by adding REST endpoints. Community REST
wrappers exist because of this gap (`jhonderson/actual-http-api`, Home Assistant
integration).

### 2.2 The Node API (`@actual-app/api`)

`init({ dataDir, serverURL, password | sessionToken })` → `downloadBudget(syncId)` →
`getAccounts / getTransactions / addTransactions / importTransactions / createPayee /
createCategory / createRule / createSchedule / getBudgetMonth …` → `shutdown()`.

Key points:

- It is **Node.js only** (filesystem + SQLite), plus an *experimental browser
  build* (Web Worker + SQLite WASM + OPFS). No Dart/FFI path exists.
- **API keys** (`Settings → General → Security → API keys`) produce a token
  `actual_<43 chars>` that is budget-scoped and revocable — the right thing to
  store on a phone. Passed as `sessionToken`, sent as header `X-ACTUAL-TOKEN`.
- `importTransactions(accountId, txs)` does **duplicate reconciliation**
  (`imported_id` first, then date/amount/payee heuristics) and `addTransactions`
  can run rules and create transfers.

### 2.3 The sync server protocol (this is what makes a native client possible)

Actual is a local-first app: the client owns a SQLite budget DB
(`db.sqlite`) and the server only stores (a) the last uploaded snapshot and
(b) a log of **per-cell CRDT messages**.

Endpoints (from `packages/sync-server/src/app-sync.ts`), all under `/sync`:

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/account/login` | password | `{password}` → `{data:{token}}` (rate-limited: 5/15min) |
| GET | `/sync/list-user-files` | token **or API key** | `[{fileId, groupId, name, encryptKeyId, owner, usersWithAccess}]` |
| GET | `/sync/get-user-file-info` | token or API key | same + `encryptMeta` |
| GET | `/sync/download-user-file` | token or API key | **ZIP** (`db.sqlite` + `metadata.json`), AES-GCM blob if E2E |
| POST | `/sync/user-get-key` | token or API key | `{id, salt, test}` for E2E key derivation |
| POST | `/sync` | token or API key | **the sync call** (protobuf in, protobuf out) |
| POST | `/sync/upload-user-file` | token | full snapshot upload (only on "Reset sync") |

Sync call details:

- Body: protobuf `SyncRequest`, `Content-Type: application/actual-sync`.
- Response: protobuf `SyncResponse`, `X-ACTUAL-SYNC-METHOD: simple`.
- The modern server implementation is **"simple sync"** (`sync-simple.js`): it
  ignores merkle trees for correctness, stores messages with
  `INSERT OR IGNORE (timestamp, is_encrypted, content)`, and answers with
  `SELECT * FROM messages_binary WHERE timestamp > :since ORDER BY timestamp`.
  **There is no merkle validation server-side** — a write-only client never has
  to build a merkle trie.
- The server rejects timestamps more than **5 minutes in the future**
  (`clock-drift`).
- Messages are immutable per `(timestamp)` PK; values are column-level
  last-write-wins.

Protobuf schema (`packages/crdt/src/proto/sync.proto`) — small enough to
hand-roll ~150 lines of Dart encoder/decoder or to generate with `protoc`:

```proto
message Message      { string dataset=1; string row=2; string column=3; string value=4; }
message SyncRequest  { repeated MessageEnvelope messages=1; string fileId=2;
                       string groupId=3; string keyId=5; string since=6; }
message SyncResponse { repeated MessageEnvelope messages=1; string merkle=2; }
message MessageEnvelope { string timestamp=1; bool isEncrypted=2; bytes content=3; }
message EncryptedData   { bytes iv=1; bytes authTag=2; bytes data=3; }
```

Value encoding: `"0:"` null, `"N:123"` number, `"S:text"` string.

Timestamp: HULC "hybrid unique logical clock", 46-char collatable string
`YYYY-MM-DDTHH:mm:ss.sssZ-CCCC-<16 hex node id>` where `CCCC` is a hex counter.
Ordering is plain string comparison. **The timestamp is a modification time, not
the transaction date.**

Encryption (optional per budget, `encryptKeyId != null`):
PBKDF2(**SHA-512**, 10 000 iterations) over the encryption password + per-file
salt from `/sync/user-get-key` → 32-byte AES-256-GCM key; every message body is
encrypted individually (12-byte IV, 16-byte tag), and the whole downloaded ZIP is
one AES-GCM blob.

Apply semantics on the client (needed only for the *pull* direction):
`apply(msg)` does `INSERT INTO <dataset> (id, <column>) VALUES (?,?)` and falls
back to `UPDATE <dataset> SET <column>=? WHERE id=?` on failure. So a message set
that fills every needed column of a row creates it.

### 2.4 Things Actual *cannot* do (mapping limits for Oinkoin)

- **No multi-currency.** One currency per budget; there are 9+ open/closed
  attempts (`#9356` open "experimental", `#8187`, `#7450`, `#3658`, …). Oinkoin's
  per-wallet currencies + transfer conversion rates have **no representation**.
- **Tags are not a transaction field.** Tags are `#hashtag` tokens inside
  `transactions.notes`; the `tags` table (`id, tag, color, description,
  tombstone, hidden`) only manages colours/descriptions.
- **Budgeting model differs fundamentally.** Actual = envelope budgeting
  (`zero_budgets` per month/category, `reflect_budgets`); Oinkoin budgets =
  target amount over a period filtered by categories/tags/wallets. Not mappable.
- `schedules` (recurring) are rule-based objects; Oinkoin `recurrent_records` are
  patterns that materialise records. Mappable only in a lossy way.

### 2.5 Actual data model (subset that matters)

From `packages/loot-core/src/server/aql/schema/index.ts` + migrations:

```
accounts      (id, name, offbudget, closed, sort_order, tombstone, account_id, …)
payees        (id, name, transfer_acct, tombstone, favorite, learn_categories)
category_groups (id, name, is_income, hidden, sort_order, tombstone)
categories    (id, name, is_income, group, hidden, sort_order, tombstone, goal_def, …)
transactions  (id, account, category, amount, payee, notes, date, imported_id,
               transfer_id, cleared, reconciled, sort_order, parent_id,
               is_parent, is_child, tombstone, schedule, …)
tags          (id, tag, color, description, tombstone, hidden)
category_mapping (id, transferId)   -- only for transfer "categories"
```

Rules of the road when writing raw messages:

- `id`s are UUID strings (text PKs). Oinkoin's autoincrement `int` ids must be
  kept separate — you need a link table (see §6).
- `amount` is an **integer in minor units**, sign = direction (`-1230` = −$12.30).
- `date` is a `YYYY-MM-DD` **string**.
- Booleans are stored as `0`/`1` **numbers** (`serializeValue` throws on booleans).
- `sort_order` is a float (Actual uses `Date.now()`).
- Transfers = two transactions whose `transfer_id` point at each other, plus a
  `payees` row with `transfer_acct` set to the counterparty account, `category`
  null. Doable, fiddly → v2.

---

## 3. Oinkoin ↔ Actual concept mapping

| Oinkoin | Actual | Notes |
|---|---|---|
| Profile | Budget file (`fileId`/`groupId`) | 1 link per profile; enforce one currency per link |
| Wallet | `accounts` row (`offbudget: 0`) | skip archived/hidden wallets, or map `offbudget` for hidden ones |
| Category (`expense`/`income`) + icons/colors | `category_groups` + `categories` (`is_income`) | Actual needs groups; auto-create one group per Oinkoin type or one group named "Oinkoin" |
| Record | `transactions` row | `payee` = title (create payees on demand), `notes` = description + `#tags`, `date` = local date, `amount` = cents |
| Tags | `#tag` inside `notes` (+ optional `tags` rows for colours) | actual tag syntax: no spaces, `##` escapes |
| Transfer (same currency) | 2 transactions + `transfer_id` + payee with `transfer_acct` | v2 |
| Transfer (different currency) | **impossible** | warn and skip |
| Recurrent record pattern | `schedules` (+ rule) | low value, skip |
| Budget | — | not representable, skip |
| `initial_amount` on wallet | `starting_balance_flag` transaction or Actual reconciliation | suggest creating a `starting_balance_flag: 1` transaction dated at wallet creation |
| Deleted record | `tombstone: 1` message | never hard-delete rows |

---

## 4. Option analysis

### A. CSV / OFX export for Actual's importer (recommended first step)

Actual imports CSV, QIF, OFX, QFX, CAMT per account, with a column mapper, and
**dedupes** (imported id, then date+amount+payee similarity; "favour the imported
transaction"). Oinkoin already has `CSVExporter`
(`lib/services/csv-service.dart`) but its format (`title,value,datetime,
category_name,category_type,description,tags,wallet`) is not what Actual's mapper
wants first.

What "done" looks like: a second export profile `Export for Actual Budget` that
emits, per wallet, `date, payee, notes, category, amount` with the correct
sign convention (Actual: negative = outflow), one file per wallet (or one file
with an `account` column), plus a short doc page with screenshots of Actual's
import dialog.

- Effort: 1–2 days. Zero risk, no network, no new dependencies, no privacy
  policy change.
- Value: real (Actual users can pull Oinkoin data today), but manual and
  periodic.
- Cost: ~6 new translation strings.

### B. Native sync client in Dart (the actual feature)

Feasible — prior art proves it: **`actualpy`** (Python, 3rd-party) implements the
whole thing (login, list files, download ZIP, HULC clock, protobuf, AES-GCM,
message log, `commit()`), and the official mobile client is just the JS engine.
No Dart client exists.

What a **write-only push** (Oinkoin → Actual) needs:

1. HTTP client (`package:http`, already a transitive dep) + `package:archive`
   (ZIP) if we also want to read/pull.
2. Protobuf encode/decode — hand-rolled for these 5 messages is fine and avoids
   a codegen toolchain in CI (a checked-in generated file via `protoc` is the
   alternative).
3. HULC timestamp generator (~80 LoC) + client node id (16 hex chars, persisted).
4. `AES-256-GCM` + `PBKDF2-SHA512` for E2E budgets — `package:cryptography`
   (pure Dart, works on all our targets). Ship it in v1: a privacy-first app
   shouldn't demand users disable E2E.
5. Auth: **API key** (`actual_…`) as `X-ACTUAL-TOKEN`; never store the server
   password (fall back to password login only if the user's server is too old
   for API keys).
6. Mapping + link state (see §6), queued/pushed message log for retries.
7. `since` strategy for a push-only client: send messages with "now" timestamps
   and pass `since` = now (so the response is empty and cheap). Reading is a
   later phase.

Not needed for push-only: merkle trie, murmurhash, closing-the-loop sync loop.

What a **pull/reconcile** adds: download ZIP (`/download-user-file`) →
decrypt → unzip → open `db.sqlite` with `sqflite` (we already depend on it!) →
read the `messages_clock` row (`clock` JSON holds `{timestamp, merkle}`) →
`POST /sync` with `since` = that timestamp → apply incoming messages with the
INSERT/UPDATE fallback → detect that the user edited/deleted a pushed
transaction in Actual, and reflect it (or at least stop re-pushing).

- Effort: push-only ≈ 2–3 weeks (incl. UI, mapping, tests, 24 translations);
  with pull ≈ 4–6 weeks. This is the honest number for somebody learning the
  protocol while building it; a spike that proves login→push→visible-in-Actual
  is ~2–3 days.
- Risks: schema drift, and the fact that raw messages bypass Actual's business
  logic (rules, payee learning, `reconcileTransactions`, transfers). Mitigated
  by writing only into the tables/columns we verified from the downloaded DB,
  and by never touching anything we didn't create.
- Also: this is Oinkoin's **first networked feature ever** — README currently
  says "works completely offline", privacy policy implies no network. That needs
  an explicit, honest update ("optional, off by default, talks only to the URL
  you enter").

### C. Sidecar REST bridge

Run `@actual-app/api` in a small service; Oinkoin speaks plain JSON/HTTP.
Two variants: depend on the community image `jhonderson/actual-http-api`
(Swagger-documented, actively released, e.g. `POST /v1/actual/accounts`,
`/v1/actual/transactions`, payees, import) or publish our own ~300-line bridge
image so we control the contract.

- Oinkoin-side effort: ~1 week (HTTP client + UI + mapping), no protobuf/crypto.
- The bridge absorbs protocol drift; `importTransactions` gives us Actual's
  dedupe logic for free.
- Cost: the user must run an extra container and (usually) expose it on their
  LAN/VPN. That excludes non-technical users and Actual-on-a-phone setups.
- Best use: **as an alternative transport for advanced users**, and as a way to
  ship *something* end-to-end early if B turns out to be too slow.

### D. Actual-side script (pull model)

A ~50-line Node script (or `actualpy` script) that reads an Oinkoin export and
calls `importTransactions`. Zero work on the Oinkoin side beyond a stable,
documented JSON/CSV export; needs the user to run Node with the Actual server
credentials. Perfect as a *documented recipe* for power users, and it doubles as
a reference implementation for option B's mapping.

### E. WebView + experimental browser build

Run the actual client engine (WASM/OPFS) inside a WebView and drive it from Dart
via JS. Conceptually works, but: experimental upstream, iOS WebView has no OPFS
story, bundle size, and it is a much bigger surface than the protocol itself.
Only worth it as a 2-day spike if B looks blocked.

### F. Wildcards worth knowing

- **SimpleFIN-shaped provider**: Actual's SimpleFIN bank-sync integration
  imports transactions *with reconciliation and dedupe* for free. Pointing it at
  an Oinkoin-hosted SimpleFIN endpoint would be elegant — but the fetch happens
  from the **sync server** (`POST /simplefin/transactions`), so Oinkoin would
  have to be reachable from that server. Only sane for LAN/desktop setups.
- **Read-only mirror**: download + decrypt the budget ZIP and open `db.sqlite`
  directly to show Actual data (accounts, categories, spending) inside Oinkoin —
  no writes, no protocol risk, and it is also the prerequisite for B's pull
  phase. Very attractive as a second phase if "sync" turns out too heavy.

---

## 5. Recommended plan

### Phase 0 — Export for Actual (1–2 days)

- `ActualCsvExporter` next to `CSVExporter`; entry point on
  `Backup`/`Settings` next to "Import from CSV".
- Docs page + `_automated_translation.json` entries for the new strings.
- No network, no new deps.

### Phase 1 — Connection layer + push-only sync (2–3 weeks)

New code (names are proposals, following existing layout):

```
lib/services/actual/
  actual_client.dart          # transport-agnostic interface (see below)
  actual_sync_transport.dart  # native impl: /sync protobuf client
  actual_rest_transport.dart  # optional impl: REST bridge (phase 3)
  actual_auth.dart            # API key/password, token cache
  actual_protobuf.dart        # encode/decode SyncRequest/SyncResponse/Message
  actual_hulc.dart            # HULC timestamp + node id
  actual_crypto.dart          # PBKDF2-SHA512 + AES-256-GCM (E2E)
  actual_mapping_service.dart # Oinkoin model <-> Actual row messages
  actual_sync_service.dart    # orchestration, retry queue, status
lib/settings/actual/
  actual_connection_page.dart # URL, API key/password, budget picker
  actual_mapping_page.dart    # wallet->account, category->category, options
  actual_sync_status_page.dart
```

Key design rules:

1. **Transport abstraction** (`ActualClient`): `listBudgets()`, `ensureAccount()`,
   `ensurePayee()`, `pushTransactions()`, `fetchChanges()`. One implementation
   speaks the protobuf protocol, one speaks REST — so C is a config choice, and
   the mapping/UI layer is written once.
2. **Schema from the file, not from memory**: before the first push, download the
   budget ZIP, `PRAGMA table_info(transactions|payees|accounts|categories)`,
   cache the column set, and only emit messages for columns that exist. Abort
   with a clear message if a required column is missing (rather than corrupting
   a user's budget).
3. **Link table + migration (DB version 35)**:

   ```sql
   CREATE TABLE actual_links (
     record_id INTEGER,          -- records.id (0 for non-record links)
     dataset   TEXT,             -- 'transactions', 'accounts', 'payees', ...
     actual_id TEXT,             -- Actual row uuid
     actual_file_id TEXT,
     dirty     INTEGER DEFAULT 0,-- needs re-push
     PRIMARY KEY (record_id, dataset)
   );
   ```

   Plus prefs (`PreferencesKeys.actual*`): server URL, API key (see §7), fileId,
   groupId, encryptKeyId, node id, last sync timestamp, mapping mode.
   Connection settings must be **excluded** from portable backups (like
   `backupFolderPath`) unless the user opts in.
4. **Hooks**: `SqliteDatabase.addRecord/updateRecordById/deleteRecordById/…`
   already funnel every write; the existing `onDatabaseChanged` callback is the
   natural trigger (debounced, coalescing, only when a link exists).
5. **Never block the UI**: sync runs on a queue with exponential backoff, shows
   a status row, and failures never lose data (messages are regenerated from the
   link table + row state).
6. **Safety switch**: "Dry run" mode that builds and logs the message list
   without sending. Plus a "Verify" action that re-reads from Actual and reports
   mismatches. This is the difference between a hobby feature and one that can't
   destroy a user's budget.

Scope discipline for v1: records only, single currency per link, no transfers,
no schedules, no budgets, no deletes (tombstones) unless trivially safe.

### Phase 2 — Pull & reconcile (1–2 weeks)

- Download/decrypt/unzip budget, apply `messages_clock`-based delta, then:
  - reflect edits/deletions of pushed transactions (mark link `dirty`/orphaned),
  - offer "pick up Actual accounts/categories" during mapping,
  - optional read-only "Actual overview" if we want visible value beyond sync.

### Phase 3 — Optional alternatives

- `ActualRestTransport` for `actual-http-api` users.
- Documented Node/Python recipe (option D) in the website docs.

### i18n cost

Phase 1 adds roughly 30–45 strings (connection form, mapping, statuses, error
messages) → per project policy that means touching ~24 locale files and
`_automated_translation.json`. Budget time for it; keep the string count low by
reusing existing wording where possible.

---

## 6. Testing strategy

- **Unit**: protobuf round-trip against captured bytes from a real server (fixture
  files committed in `test/fixtures/actual/`); HULC ordering/monotonicity/property
  tests; value serialization; crypto (PBKDF2/AES-GCM vectors from the JS
  implementation).
- **Golden test**: build the message set for a fixture Oinkoin DB and compare to
  an expected message list (catches accidental schema churn).
- **Integration**: CI job `docker run actualbudget/actual-server` → bootstrap →
  create budget via `@actual-app/api` → push from a Dart test harness → read back
  via the same API. This is the only way to catch protocol drift; make it run
  nightly/weekly rather than on every PR if the image pull is slow.
- **Manual**: Android + one desktop target against a self-hosted server, both with
  and without E2E, and with a budget that already has data.

---

## 7. Risks & mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| Protocol/schema drift (nightly builds) | push silently writes wrong columns | derive schema from file; nightly CI against `actualbudget/actual-server:latest`; fail closed |
| Corrupting a user's budget | catastrophic | only write rows we created, validated columns, dry-run, "verify" action, no hard deletes, document "back up your Actual budget first" |
| Rules not applied on raw push | transactions look manually entered | acceptable & documented; optional "run rules in Actual afterwards" hint; REST transport path gets rules for free |
| Bypassing `importTransactions` dedupe | duplicates if user re-links | deterministic `imported_id` (`oinkoin:<uuid>`) + own dedupe on our link table + check `imported_id` on pull |
| Server without API-key support (old) | auth fails | feature-detect, fall back to password login, tell the user why |
| E2E forgotten | data silently unreadable | detect `encryptKeyId != null` and require the encryption password before enabling the link |
| Token theft from device | access to Actual | prefer API keys (revocable, budget-scoped), never log headers, store via `flutter_secure_storage` (new dep) or encrypt with the existing backup-password machinery |
| First networked feature in a "completely offline" app | trust/privacy | opt-in only, explicit permission-like screen naming the exact URL, update README + privacy policy, no telemetry, no Oinkoin server in the loop |

---

## 8. Open questions for the maintainer

1. Is a networked, opt-in feature acceptable for Oinkoin's positioning at all?
   (If not, only A + D are on the table — which is still a legitimate answer.)
2. Push-only (capture → Actual) or is a two-way reconcile a hard requirement?
3. Are we willing to require **API keys** (Actual ≥ ~26.x) and drop password
   login? It removes a whole class of credential handling.
4. Is E2E support a v1 requirement? (Recommend yes, costs ~1 week incl. tests.)
5. Do we ship our own REST bridge image (option C) for users who can't/won't
   wait, or point at `actual-http-api`?
6. Transfers and multi-currency: skip entirely, or support same-currency
   transfers only?
7. Where does the UI live — a new "Connections"/"Integrations" settings entry, or
   under `Backup` (since it's about getting data off-device)?

---

## 9. Appendix

### A. Minimal push sequence (verified against the source)

```
# only when encryptKeyId != null (end-to-end encrypted budget)
POST {server}/sync/user-get-key            -> {id, salt, test}

GET  {server}/sync/list-user-files         X-ACTUAL-TOKEN: actual_…
     -> [{fileId, groupId, name, encryptKeyId, ...}]

# needed to introspect the real column set before writing (recommended)
GET  {server}/sync/download-user-file      X-ACTUAL-TOKEN, X-ACTUAL-FILE-ID
     -> ZIP (one AES-GCM blob if encryptKeyId != null)
     -> db.sqlite + metadata.json

POST {server}/sync
     Content-Type: application/actual-sync
     X-ACTUAL-TOKEN: actual_…
     body = SyncRequest{
       fileId, groupId, keyId: encryptKeyId ?? "",
       since: "<now as HULC string>",
       messages: [
         MessageEnvelope{ timestamp: "<HULC>", isEncrypted: false,
                          content: protobuf(Message{dataset:"payees",
                            row:"<uuid>", column:"name", value:"S:Coffee"}) },
         MessageEnvelope{ …dataset:"transactions", row:"<uuid>",
                            column:"amount", value:"N:-450" },
         … one message per column …
       ]
     }
```

Each `transactions` row needs at minimum: `account`, `date`, `amount`,
`payee`, `category`, `notes`, `cleared`, `sort_order`, `is_parent`/`is_child`
(0/1). All messages for a brand-new row should go in the same request so the
client-side `INSERT` path succeeds on the first message (a missing column would
otherwise be `NULL`, and `NOT NULL` columns are only enforced by the receiving
client's SQLite).

### B. HULC timestamp, in words

`lNew = max(previousMillis, now)`, `cNew = (previousMillis == lNew) ? counter+1 : 0`,
node = 16 hex chars persisted once; string form
`new Date(millis).toISOString() + '-' + counter.toString(16).toUpperCase().padStart(4,'0') + '-' + node`.
Receiving timestamps bumps the local clock with `recv()` (max of all three, +1 on
ties). Only needed for pull; for push, calling `send()` "now" per message is
enough — but keep the counter logic, the server rejects future-drifted clocks.

### C. Useful references

- API docs: <https://actualbudget.org/docs/api/> · reference:
  <https://actualbudget.org/docs/api/reference> · ActualQL:
  <https://actualbudget.org/docs/api/actual-ql/>
- Sync/encryption explainer: <https://actualbudget.org/docs/getting-started/sync>
- Tags: <https://actualbudget.org/docs/transactions/tags> · importing:
  <https://actualbudget.org/docs/transactions/importing>
- Source: `packages/crdt/src/{crdt/timestamp.ts,crdt/merkle.ts,proto/sync.proto}`,
  `packages/loot-core/src/server/sync/{index.ts,encoder.ts,serialization.ts}`,
  `packages/loot-core/src/server/cloud-storage.ts`,
  `packages/loot-core/src/server/encryption/encryption-internals.ts`,
  `packages/sync-server/src/{app-sync.ts,app-account.js,app-api-keys.ts,sync-simple.js}`
- Prior art: `bvanelli/actualpy` (Python client + protocol implementation),
  `jhonderson/actual-http-api` (REST wrapper).
