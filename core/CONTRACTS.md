# Serene core: contracts for Wave 1

Written by the Wave 0 Contracts chat on 6 Dec 2026. Read this, `CLAUDE.md` and `BUILD-WAVES.md` before you start.

## What is frozen

Never edit these. If you need a change, add it to `CONTRACT-CHANGES.md` at the repo root (what, why, who needs it) and work around it in your own crate until the Join chat applies it.

- `core/Cargo.toml` (workspace, every dependency) and `core/Cargo.lock`
- every crate's `Cargo.toml` (dependencies are already listed; see below)
- `core/crates/types/**`: models, the traits in `src/traits/`, and the fakes in `src/fakes/`
- `core/crates/api/**` (the outline the app builds against) — only the App bridge and player chat reads it closely; the Join chat fills it in

## How the pieces fit

- **Models** live in `serene_types` (re-exported at the crate root: `serene_types::Track`, `serene_types::QueueState`, ...).
- **One trait per module** in `serene_types::traits`. Each doc comment says exactly what an implementation must do. Read your traits' docs line by line.
- **Modules only talk through traits.** Your struct takes what it needs as `Arc<dyn Trait>` in its constructor. Never depend on another Wave 1 crate (your Cargo.toml only lists `serene-types` and third-party crates on purpose).
- **The database** is owned by the Library chat. Everyone else reads and writes it only through the four store traits: `LibraryStore`, `PluginStore`, `DeviceStore`, `SyncStore`.
- **Plugins are called only through `SourceManager`** (it records source health and falls back). `SourceManager::runtime()` gives the raw `PluginRuntime` for single calls.
- **Fakes:** `serene_types::fakes` has an in-memory fake for every trait plus sample data with fixed ids. `serene_types::fakes::services()` returns a full `Services` bundle (one `Arc<dyn Trait>` per module) seeded with sample data; `empty_services()` gives a blank one. Use them in your tests for everything you don't own.
- **`Services`** (`serene_types::traits::Services`) is what the api and CLI hold. The Join chat builds the real one from your structs.

## Conventions

- Ids: `SereneId` (UUIDv7 string). Device: `DeviceId`. Times: `UnixMs` (i64 unix ms, UTC). Durations: `u64` ms.
- Errors: `serene_types::SereneError` / `serene_types::Result`. Lookups return `Ok(None)` when missing; actions on missing things return `Err(NotFound)`.
- Plugin-facing types (`Provider*`, `PluginManifest`, `RepoIndex`) are camelCase JSON matching `plugin-sdk/`. Serene models are snake_case.
- Synced tables: write `updated_at`/`updated_by` and a `sync_outbox` row in the same transaction; deletes are tombstones. (Library chat implements this; others just call the store.)
- Live events: traits return `EventStream<T>` (a boxed `futures` stream).
- Public struct naming for the Join chat: name your main struct after the crate (`QuickJsRuntime`, `Sources`, `LyricsService`, `SqliteStore`, `Queue`, `SecretBox`, `CatalogService`, `StreamMatcher`, `StatsService`, `MixService`, `SupabaseSync`, `DownloadManager`, `LocalScanner`) and give it a `pub fn new(...)` or `pub async fn open(...)`. Document the constructor's arguments in your crate README.

## Who builds what

Every chat: `CARGO_TARGET_DIR` must be the **absolute** path shown (bash: `export CARGO_TARGET_DIR=C:/Users/USER1/Serene/core/target/<name>`), work from `core/`, build and test with `-p <your crates>` only. Full workspace test runs belong on GitHub Actions.

### Plugins chat — `CARGO_TARGET_DIR=core/target/plugins`

| Crate | Implements | Notes |
|---|---|---|
| `crates/plugin-host` (`serene-plugin-host`) | `PluginRuntime` | rquickjs sandbox, `host.fetch` (reqwest, rustls) with domain rules, rate limit, time limits, `host.cache` via `PluginStore`, `host.settings/log/util/env`. Test with the real plugins in `plugin-sdk/plugins/` and `wiremock`. |
| `crates/sources` (`serene-sources`) | `SourceManager` | repo.json fetch, install with SHA-256 + size checks, semver updates, health, fallback order, `search_all` in parallel. Secrets via `Secrets`. |
| `crates/lyrics` (`serene-lyrics`) | `LyricsProvider` (trait `serene_types::traits::LyricsProvider`) | LRC parsing, provider order. |

Fakes you use: `FakeLibraryStore` (as `PluginStore`/`LibraryStore`), `FakeSecrets`, `FakePluginRuntime` (for sources/lyrics tests), `FakeSourceManager` (for lyrics).

### Library chat — `CARGO_TARGET_DIR=core/target/library`

| Crate | Implements | Notes |
|---|---|---|
| `crates/library` (`serene-library`) | `LibraryStore`, `PluginStore`, `DeviceStore`, `SyncStore` | rusqlite (bundled, FTS5). Apply `migrations/0001_initial.sql` (do not edit it; add `0002_...` if needed and list it in your report). `PRAGMA user_version`. Outbox in the same transaction. `node core/crates/library/migrations/check.mjs` still has to pass. |
| `crates/queue` (`serene-queue`) | `QueueEngine` | Pure logic, sync methods, interior mutability. Uses `rand` for shuffle with a stored seed. |
| `crates/secrets` (`serene-secrets`) | `Secrets` | Argon2id + XChaCha20-Poly1305 per `EncryptedBlob`/`KdfParams`. `secrets.kdf` setting via `LibraryStore`. Zeroize the key. |

Fakes you use: none needed for library; `FakeLibraryStore` for secrets tests if you want.

### Catalog chat — `CARGO_TARGET_DIR=core/target/catalog`

| Crate | Implements | Notes |
|---|---|---|
| `crates/catalog` (`serene-catalog`) | `Catalog` | ISRC → MBID/UPC → fuzzy (title + artist + length ±3 s) linking, per-field merge by `ProviderPriority`, overrides win, hidden filtered out. |
| `crates/matcher` (`serene-matcher`) | `Matcher` | Candidate scoring, picks, fallback, link refresh, playlist import + report. Downloads/local files first via `Downloads::local_path` and `LocalFiles::local_path`. |

Fakes you use: `FakeLibraryStore`, `FakeSourceManager` / `FakePluginRuntime`, `FakeDownloads`, `FakeLocalFiles`, `FakeCatalog` (in matcher tests).

### Insights chat — `CARGO_TARGET_DIR=core/target/insights`

| Crate | Implements | Notes |
|---|---|---|
| `crates/stats` (`serene-stats`) | `Stats` | Totals with per-device split, tops, streaks, heatmap, recap, `format_duration`. Never counts private plays. |
| `crates/mixes` (`serene-mixes`) | `Mixes` | Daily mixes, Top Songs, On Repeat, release radar, smart radio. Cache via `LibraryStore::save_mixes`. |

Fakes you use: `FakeLibraryStore` (sample play events on two devices), `FakeCatalog`.

### Sync and downloads chat — `CARGO_TARGET_DIR=core/target/sync-downloads`

| Crate | Implements | Notes |
|---|---|---|
| `crates/sync` (`serene-sync`) | `SyncEngine` | Supabase auth (GoTrue REST), PostgREST upserts (`postgrest` crate or plain reqwest), Realtime websocket (`tokio-tungstenite`), snapshots in Storage, backup files (gzip JSON via `flate2`). URL + anon key from `.env` at repo root for live tests (anonymous sign-in only; never a real password, never the service-role key). Test offline with `wiremock`. |
| `crates/downloads` (`serene-downloads`) | `Downloads`, and `LocalFiles` in module `local_files` | Range resume, tags/covers with `lofty`, smart pass and eviction, data cap. Local folder scan with `walkdir` + `lofty`. |
| `crates/presence` | nothing | Empty stub (PC later). Leave it. |
| `supabase/` | — | Schema changes go in a new numbered migration file and in your report for the user to run. |

Fakes you use: `FakeLibraryStore` (as `SyncStore`/`DeviceStore`/`LibraryStore`), `FakeMatcher`, `FakeSourceManager`, `FakeSecrets`.

### App bridge and player chat — `CARGO_TARGET_DIR=core/target/app-bridge`

| Folder | What |
|---|---|
| `app/lib/core/` | Riverpod state over the generated bridge, the `media_kit` player (gapless preload from `Preload` events), `audio_service` media controls, audio settings, sleep timer with fade, alarm. |
| `app/android/` | Android platform setup (permissions, audio service, notification). |

Builds against the `api` crate outline (`core/crates/api/src/`), which is backed by fakes, so the test screen works today. Don't edit the api crate; request changes in `CONTRACT-CHANGES.md`. Rebuild steps are in `app/README.md`.

## Commands

```sh
# from core/, with your CARGO_TARGET_DIR set
cargo check -p serene-<crate>
cargo test -p serene-<crate>
cargo clippy -p serene-<crate> --all-targets
```

## Changes made before Wave 0 closed

Found while writing the fakes and fixed in the contracts, so Wave 1 starts from the fixed version:

- The lyrics trait is **`LyricsProvider`** (it was `Lyrics`, which clashed with the `Lyrics` model).
- **`Matcher` reads downloads and local files through `DeviceStore`** (`download`, `local_file_for_track`), not through `Downloads`/`LocalFiles`. `Downloads` depends on `Matcher`, so the other way round would be a start-up loop.
- **`DownloadItem.allow_mobile`**: remembers that the user allowed a manual download over mobile data, so it survives a restart.
- **`QueueOrigin::PlayNext`**: "play next" items are marked apart from "add to queue" (`User`), so their order survives a restore.

## Things to know (not changed)

- `SyncEngine::status()` is synchronous, but `SyncStore::outbox_len` is async: the sync crate must cache `pending_changes`.
- `LibraryStore` has no "all tracks" scan. The catalog's fuzzy title + artist + length match goes through `LibraryStore::search` (FTS) plus `find_track_by_isrc` / `find_track_by_mbid`.
- The fakes store JSON rows shaped like the models (e.g. `genres` as an array), not the SQL columns (`genres_json`). Only table names, key columns and the sync columns match the real schema.
- `FakeSecrets` is not real crypto (it reverses the text and base64-encodes it, `v = 0`). It does enforce `Locked`/`Decrypt` the same way the real one must.
- The api's DTOs (`core/crates/api/src/models.rs`) are what Dart sees; ids are `String`, times and bytes are `i64`, and enums that carry data are flattened to a `kind` plus optional fields.
