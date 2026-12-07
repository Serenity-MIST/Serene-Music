# sync

Supabase sync: outbox upload, live updates, last-write-wins merging (done by the stores and the server), tombstones, snapshots, export and restore. Server SQL: `supabase/`. Build step A11.

Implements `serene_types::traits::SyncEngine` as `SupabaseSync`.

## Using it

```rust
let sync: Arc<SupabaseSync> = SupabaseSync::new(
    library,      // Arc<dyn LibraryStore>: device settings (config + session), device id, register_device
    sync_store,   // Arc<dyn SyncStore>: outbox, apply_remote, export/import, sync_state
    plugin_store, // Arc<dyn PluginStore>: repos and plugin rows for restore_everything
    sources,      // Arc<dyn SourceManager>: add_repo / install / installed for restore_everything
    "Phone".into(), // device name shown on snapshots and the devices row
);
```

`new` returns an `Arc` (the background task needs one). In the app all four store arguments are normally the same library object.

`status()` is a cache. It reads `NotConfigured` until a call that looks at the stores runs (`configure`, a sign-in, `session()`, `start()`). Call `session()` at app start.

## Keys

- The project uses the new publishable key (`sb_publishable_...`, not a JWT). It is sent only as the `apikey` header. `Authorization: Bearer` carries the user's access token, and only when signed in.
- Only anonymous or email sign-in. Never a service-role key.

## Device settings (never synced)

| Key | Value |
|---|---|
| `sync.config` | `SupabaseConfig` JSON (`url` without trailing slash, `anon_key`) |
| `sync.session` | internal: `access_token`, `refresh_token`, `expires_at` (ms), `user_id`, `email`, `is_anonymous` |
| `sync.last_user` | user id the pull cursors belong to; a different user resets the cursors |

`configure` accepts `https://` only, plus `http://127.0.0.1`, `http://localhost` and `http://[::1]` so wiremock tests can run. Clearing sets the settings to `null`.

QR payload: `{"url":"...","anonKey":"..."}`.

## sync_state keys

`pull.<table>`: ISO string of the newest `server_updated_at` seen for that table. A pull asks for `server_updated_at > cursor - 60 s`. No cursor means everything.

## How it works

- Upload: `outbox(500)`, grouped by (table, op kind, sorted column set), `user_id` added, `server_updated_at` never sent. Upsert/Delete go to `POST /rest/v1/<table>?on_conflict=user_id,<keys>` with `merge-duplicates`; Insert (play events) with `ignore-duplicates`. Two changes to one row in a batch are merged (last wins). 2xx acks. A 4xx on a batch retries the rows one by one; bad rows get `fail_outbox`. Rows with 10 or more attempts are skipped but kept. Network errors, 401 and 5xx abort the pass and keep every row (phase `Offline` for network errors).
- Secrets: a `plugin_settings` row with `is_secret` is only uploaded if its value looks like an `EncryptedBlob` (`nonce` and `ct` strings). Otherwise it is failed with "secret not encrypted".
- Pull: tables downloaded a few at a time, applied in `synced_tables()` order, paged by 1000. A refused batch is retried row by row; bad rows are skipped.
- Realtime: `wss://<host>/realtime/v1/websocket?apikey=<key>&vsn=1.0.0`, one `realtime:serene` channel for `postgres_changes` on `public`, heartbeat every 25 s, new token pushed after a refresh. After each join a catch-up round runs. If the socket drops the loop waits (1 s doubling to 60 s), catches up, reconnects. If realtime never connects, the loop still syncs by polling at that interval, and a local change wakes it at once.
- Background loop (`start`): catch-up round, weekly snapshot check, realtime. `notify_local_change` wakes the upload; a 30 s tick uploads too.
- Snapshots: gzip JSON of `export_all()` to `snapshots/<user_id>/<id>.json.gz` (`x-upsert`), then a `snapshots` row through PostgREST. Weekly when the newest snapshot is older than 7 days; the newest 8 weekly are kept and older ones deleted (file) and tombstoned (row). `restore_snapshot` takes a `before_restore` snapshot first, downloads from `/storage/v1/object/authenticated/snapshots/<path>`.
- Backup files: gzip JSON of `BackupData` (version 1); `SnapshotInfo.kind = "export"`, `id` = file name without `.json.gz`.
- `restore_everything`: pulls every table ignoring cursors, then `add_repo` for each repo and `install` for each plugin not yet installed.

## Tests

`cargo test -p serene-sync` (from `core/`, with `CARGO_TARGET_DIR=core/target/sync-downloads`):

- 12 unit tests (`src/tests.rs`): config validation and QR, anonymous sign-in / refresh near expiry / sign-out, sign-in error text, upload grouping + `on_conflict` + `user_id` + ack + headers, 4xx row isolation and poison-row skipping, plaintext secret refused, pull cursor + column stripping + apply + `RemoteChanges`, snapshot upload and list, backup export/import into an empty store, offline keeps the outbox, `restore_everything` with the fake, and Realtime join + applying pushed rows (local websocket server).
- Not covered offline: weekly pruning of old snapshots, token push on an open socket, the 25 s heartbeat, reconnect backoff, `restore_everything` actually reinstalling plugins.

### Live test

`tests/live.rs` runs only when a `.env` exists at or above the crate folder with `SUPABASE_URL` and `SUPABASE_ANON_KEY` (otherwise it prints `skipped: no .env` and passes).

```sh
cd core
CARGO_TARGET_DIR=core/target/sync-downloads cargo test -p serene-sync --test live -- --nocapture
```

One anonymous sign-in per run (Supabase limits these per IP). Device B gets a copy of A's session, so two clients share one account. It checks like/unlike propagation (with timings), a play event, a snapshot, restore into an empty store and a backup file round trip. Each run leaves one anonymous user plus a few snapshot rows and files in the project; they are tiny.
