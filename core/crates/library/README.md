# library

SQLite schema, migrations and FTS5 search. Build step A4.

`SqliteStore` implements all four store traits (`LibraryStore`, `PluginStore`, `DeviceStore`, `SyncStore`) on one SQLite file.

## Constructor (for the Join chat)

```rust
use serene_library::SqliteStore;

// Normal start: <data_dir>/serene.db. Creates the folder and file if needed,
// applies pending migrations, makes the device id on first open.
let store = SqliteStore::open(data_dir.join("serene.db")).await?;

// Tests / dry runs: private in-memory database.
let store = SqliteStore::open_in_memory()?;

// One instance behind all four traits (it is a cheap Arc clone).
let library: Arc<dyn LibraryStore> = Arc::new(store.clone());
let plugin_store: Arc<dyn PluginStore> = Arc::new(store.clone());
let device_store: Arc<dyn DeviceStore> = Arc::new(store.clone());
let sync_store: Arc<dyn SyncStore> = Arc::new(store);
```

Open the file once per process; every clone shares one connection.

## How it works

- **Migrations** (`migrations/NNNN_*.sql`) are embedded in the binary, applied in order, one transaction each, with the number stored in `PRAGMA user_version`. Never edit a shipped migration; add `0002_...sql` and list it in `db.rs`.
- **Connection**: `foreign_keys = ON`, `journal_mode = WAL`, `synchronous = NORMAL`, 5 s busy timeout. One connection behind a `parking_lot::Mutex`; SQL runs inline (statements are short), the lock is never held across an `.await`.
- **Device id**: made once (UUIDv7) and kept in `device_settings.device_id`.
- **Synced writes**: every write to a synced table stamps `updated_at` / `updated_by` and adds a `sync_outbox` row in the same transaction (`Ctx::record_change`). Deletes are tombstones (`deleted = 1`); reads never return them. A new change to a row replaces that row's pending outbox entry (fresh `seq`), so the outbox never fills with stale copies; private play events never enter it.
- **Migrations so far**: `0001_initial.sql` (the first schema), `0002_download_allow_mobile.sql` (`downloads.allow_mobile`, local only).
- **Wire shape** (`wire.rs`): outbox payloads, `export_all` and `apply_remote` use the Supabase row shape: flags as booleans, `*_json` columns as JSON values, tracks and albums with `artists_json` instead of the local child tables, no `pk`.
- **Search**: FTS5 (`unicode61 remove_diacritics 2`, prefix indexes), so search-as-you-type is prefix and accent-insensitive.
- **Where you left off**: `playback_state.queue_json` holds one object per queue item, `{"uid", "track_id", "origin"}`, plus `"o"` (its index in the unshuffled order) when shuffle is on. The play context's display title has no column and comes back as `None`.

`migrations/check.mjs` applies all migrations to a fresh SQLite through Node's built-in `node:sqlite` and checks them. CI runs it too.

```sh
node core/crates/library/migrations/check.mjs
```

The Supabase side of the synced tables is in `supabase/migrations/`.
