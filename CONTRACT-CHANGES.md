# Contract change requests

The contracts are frozen (see `CLAUDE.md`): `core/crates/types`, the module traits, the workspace `Cargo.toml` / `Cargo.lock`, every crate's `Cargo.toml`, and the `api` outline. A Wave 1 chat that needs a change writes it here and works around it in its own crate. The Join chat applies the changes and ticks them off.

Add one entry per change, newest at the bottom. Keep it short.

## Template

```
### <short title>
- Chat: <which Wave 1 chat>
- What: <exact change: file, trait/type, new signature or field>
- Why: <what breaks or can't be done without it>
- Who needs it: <chats/crates affected>
- Workaround meanwhile: <what you did instead>
- Status: open
```

## Requests



### Drop the unused `regex` dependency from plugin-host and lyrics
- Chat: Plugins
- What: remove `regex.workspace = true` from `core/crates/plugin-host/Cargo.toml` and `core/crates/lyrics/Cargo.toml`.
- Why: neither crate uses it; cargo prints an "unused dependency" manifest warning (not a clippy error, builds and tests pass).
- Who needs it: Plugins crates only.
- Workaround meanwhile: none needed; the warning is harmless.
- Status: done (Join, 7 Dec 2026): removed from both Cargo.toml files.

### Optional: a way to remove cached mixes
- Chat: Insights
- What: `LibraryStore::delete_mixes(&self, ids: &[String]) -> Result<()>` (or make `save_mixes` replace all mixes of the kinds it is given).
- Why: `save_mixes` only upserts. When a daily-mix rebuild yields fewer mixes (say 4 instead of 6), the old `daily:5`/`daily:6` rows can't be removed.
- Who needs it: Library (store), Insights (`serene-mixes`).
- Workaround meanwhile: `serene-mixes` overwrites leftover slots with empty mixes and never returns empty mixes from `daily_mixes()` or `all()`. Works fine; this is a tidy-up, not a blocker.
- Status: done (Join, 7 Dec 2026): added `LibraryStore::delete_mixes(&self, ids: &[String])` (real store, fake); `serene-mixes` now deletes leftover daily slots instead of blanking them.

### Fakes: provider priority setting shape and default ids don't match the schema
- Chat: Catalog
- What: in `core/crates/types/src/fakes/data.rs` set `DEFAULT_PROVIDER_ORDER` to the ids `0001_initial.sql` seeds (`serene.musicbrainz, serene.deezer, serene.itunes, serene.lrclib, serene.lastfm, serene.listenbrainz, serene.spotify, serene.ytmusic`), and make `FakeCatalog::provider_priority` / `set_provider_priority` (`fakes/catalog.rs`) use the schema's shape: `catalog.provider_priority` = JSON array of ids, `catalog.provider_priority_by_field` = JSON object of field to array of ids.
- Why: the migration stores an array, but the fake reads and writes a whole `ProviderPriority` object under `catalog.provider_priority`, and uses `serene.youtube-music` where the schema says `serene.ytmusic`. Code built against the fake (api, app settings screen) would write the wrong shape on a real database.
- Who needs it: Join chat (fakes), App bridge (if it shows or edits the priority).
- Workaround meanwhile: `serene-catalog` reads both shapes (`priority_from_settings`) and writes the schema's shape. Its default order is the migration's list.
- Status: done (Join, 7 Dec 2026): fake uses the schema shape (array + `catalog.provider_priority_by_field` object) and the migration's 8 ids; `serene-sources`' own `DEFAULT_PROVIDER_ORDER` had the same old list and is fixed too.

### Supabase `devices` table is missing `updated_by` and `deleted`
- Chat: Library (found while writing the wire format; the fix is in the Sync and downloads chat's folder)
- What: new Supabase migration adding `updated_by text not null default ''` and `deleted boolean not null default false` to `public.devices`.
- Why: `devices` is in the `lww_tables` list, so the `lww_guard` trigger reads `new.updated_by` on every insert/update and will fail. The local `devices` table has both columns and the outbox payload sends them.
- Who needs it: Sync and downloads (`supabase/`, `serene-sync`).
- Workaround meanwhile: none in the library; `SqliteStore` sends the local columns as they are.
- Status: closed, no change needed (Join, 7 Dec 2026): `supabase/migrations/20261206000000_serene_initial.sql` already gives `public.devices` both `updated_by text not null` and `deleted boolean not null default false`, so `lww_guard` works (the live sync test pushed device rows). No new migration.

### Columns the models have but the schema doesn't
- Chat: Library
- What: (a) `PlayContext.title` has no `playback_state` column; (b) `RepoInfo.last_fetched_at` has no `repos` column; (c) `Artist.bio` has no `artists` column. If they should persist: add `playback_state.context_title`, `repos.last_fetched_at`, `artists.bio` in a library migration and the matching Supabase migration (all three tables are synced).
- Why: the real store reads these back as `None` (the fakes keep them).
- Who needs it: App bridge ("Playing from ..." after a restart), Plugins (repo refresh time), Catalog (artist bio).
- Workaround meanwhile: they read as `None`. The api can rebuild the context title from the album/playlist/artist name.
- Status: decided, not persisted (Join, 7 Dec 2026): no new columns for now, because a column the server lacks would make every upload of that table fail until the user runs SQL. (a) the api rebuilds the "Playing from" title on restore from the album/playlist/artist/mix name (`player::context_title`); (b) repo refresh time stays in memory (repos are refreshed at start); (c) artist bio is re-fetched from providers. Revisit with a paired library + Supabase migration if any of these must survive a restart.

### Fakes: plugin_settings outbox rows use `value` instead of `value_json`
- Chat: Sync and downloads
- What: in `core/crates/types/src/fakes/stores.rs`, `FakeLibraryStore::set_plugin_setting` should write `{"plugin_id", "key", "value_json", "is_secret"}` (it writes `value`).
- Why: the Supabase table column is `value_json`. Rows shaped like the fake's would be rejected by PostgREST (unknown column). The real library store must emit `value_json`.
- Who needs it: Join chat (fakes), Library (check the real store's outbox payload).
- Workaround meanwhile: `serene-sync`'s "secrets must be encrypted" check reads either name. Upload sends payloads as given.
- Status: done (Join, 7 Dec 2026): fake writes and reads `value_json`; the real store already did.

### serene-downloads: unused dependencies `sha2` and `hex`
- Chat: Sync and downloads
- What: remove `sha2` and `hex` from `core/crates/downloads/Cargo.toml` (or keep them if checksums are added later).
- Why: cargo warns they are unused. Not an error; clippy `-D warnings` still passes.
- Who needs it: nobody; tidy-up.
- Workaround meanwhile: none needed.
- Status: done (Join, 7 Dec 2026): removed.

### Skip songs that can't be played instead of stopping
- Chat: App bridge and player
- What: `core/crates/api/src/player.rs` `begin_current` (used after `Ended`, `skip_next`, `play_tracks`): when `matcher.resolve` fails, emit `Error`, then move on to the next song in the queue (with a cap, like `MAX_HIDDEN_SKIPS`) instead of returning and leaving playback stopped.
- Why: on the phone a queue with one unplayable song (the fake source's "(Live)" variants) stops dead at that song; the player has nothing to load and the user must press next.
- Who needs it: Join (api crate).
- Workaround meanwhile: the player test screen leaves "(Live)" songs out of its queue. The player shows the error; pressing next works.
- Status: done (Join, 7 Dec 2026): `begin_current` reports each unplayable song (`Error` update), skips it and tries the next, up to `MAX_UNPLAYABLE_SKIPS` (10) in a row; only then does it stop.


### New api functions: account sign-in extras and sync set-up (fix round, Core and data)
- Chat: Core and data (fix round)
- What: in `core/crates/api/src/sync_api.rs`: `send_password_reset(email: String) -> Result<()>` (GoTrue `/auth/v1/recover`), `send_sign_in_link(email: String) -> Result<()>` (`/auth/v1/otp`, create_user true), `verify_sign_in_code(email: String, code: String) -> Result<AuthSession>` (`/auth/v1/verify`, type "email"), `complete_sign_in_link(url: String) -> Result<AuthSession>` (reads `serene://auth#access_token=...`, checks `/auth/v1/user`), `ensure_sync_config(url: String, anon_key: String) -> Result<bool>` (saves the build-time Supabase config only if none exists; false for empty, bad or already-set values, never throws on them). `sign_in_anonymously` now also starts sync, like `sign_in` / `sign_up`. In `serene-sync`: inherent methods on `SupabaseSync` and `engine_for_library(&Arc<dyn LibraryStore>)` (the api finds the real engine behind `Services.sync`, because the frozen `SyncEngine` trait has no password-reset or email-code methods).
- Why: forgot password, email-link sign-in, sync starting by itself, built-in Supabase config.
- Who needs it: Settings and you (sign-in screen), App shell (start-up, deep link).
- Workaround meanwhile: none needed. Optional tidy-up for Join: move these four methods onto the `SyncEngine` trait (and the fake) so the registry lookup can go. With the fake engine the four email functions answer "sync is not set up".
- Status: done (Core and data fix round, 7 Dec 2026). The app must register the `serene://auth` link in the Android manifest and call `complete_sign_in_link` with it.

### New api function: friendly_error
- Chat: Core and data (fix round)
- What: `core/crates/api/src/friendly_api.rs`: `#[frb(sync)] friendly_error(raw: String) -> String`.
- Why: raw core and `AnyhowException` text (backtraces, paths, `<unknown>`) must not reach the screen.
- Who needs it: every app chat that shows an error.
- Workaround meanwhile: none.
- Status: done (fix round, 7 Dec 2026). Needs `flutter_rust_bridge_codegen generate`.

### New api functions: other versions of a song, credits, edit fields
- Chat: Core and data (fix round)
- What: `core/crates/api/src/versions_api.rs`: `other_versions(track_id: String, limit: u32) -> Result<Vec<TrackVersion>>` and `track_credits(track_id: String) -> Result<Vec<Credit>>`. New models at the end of `models.rs`: `VersionKind` (Remix, Live, Slowed, SpedUp, Cover, Acoustic, Other) and `TrackVersion { track: Track, version_kind: VersionKind }`. `catalog_api.rs`: `#[frb(sync)] editable_metadata_fields(entity_type: EntityType) -> Vec<String>`.
- Why: Browse chat "Other versions", credits sheet and Edit details screen (`set_metadata_override` already covers song, album and artist).
- Who needs it: Browse chat.
- Workaround meanwhile: none.
- Status: done (fix round, 7 Dec 2026). Needs codegen.

### New api functions: playlist cover and move to folder
- Chat: Core and data (fix round)
- What: `library_api.rs`: `set_playlist_cover(playlist_id: String, image_path_or_url: Option<String>) -> Result<Playlist>` (None = back to the mosaic; uses `PlaylistPatch.cover_url`, no new column) and `move_playlist_to_folder(playlist_id: String, folder_id: Option<String>) -> Result<()>` (end of the folder; `move_playlist` still exists).
- Why: Edit playlist screen and the move-to-folder menu.
- Who needs it: Browse chat.
- Workaround meanwhile: `update_playlist` with `cover_url` and `move_playlist` did the same.
- Status: done (fix round, 7 Dec 2026). Note: a file path cover only shows on this device; other devices get the same text and can't open it. Needs codegen.

### New api: library change stream, mixes rebuilt by themselves
- Chat: Core and data (fix round)
- What: `core/crates/api/src/changes_api.rs`: `library_changes(sink: StreamSink<LibraryChange>)` with `LibraryChange { kind: LibraryChangeKind (Plays, Mixes), track_id: Option<String> }`. The core sends `Plays` after every saved (non-private) listen, rebuilds On Repeat, Top Songs and (once a day, or when missing) the daily mixes 2 s later and sends `Mixes`; at start it does the same plus Release Radar. App side: `app/lib/core/state/library_changes_provider.dart` (`playsChangedProvider`, `mixesChangedProvider`).
- Why: #9 / #20. Plays were recorded (59 on the phone), but nothing ever built the mixes (the `mixes` table was empty) and no screen re-read stats after a play.
- Who needs it: Browse (Home: Recently played, This week, Made for you), Settings and you (Stats, Profile, Recap): `ref.watch(playsChangedProvider)` / `ref.watch(mixesChangedProvider)` inside their providers.
- Status: done (fix round, 7 Dec 2026).

### Matcher: `resolve_excluding`, source order, direct links
- Chat: Core and data (fix round)
- What: `serene_types::traits::Matcher::resolve_excluding(track, quality, exclude: &[(String, String)])` (default method = `resolve`; the real matcher skips the excluded streams and tries other plugins first). Candidates that are good matches (score >= 0.75) now go by the user's source order (Music sources list), not by score. A sure source link (confidence >= 0.9) to the top source is tried before searching every source.
- Why: a stream that fails to open now falls back to the next source instead of the same one; "Serene DLP above YouTube audio" now changes which source plays; faster start.
- Who needs it: api player (fallback), everyone (start time).
- Status: done (fix round, 7 Dec 2026).

### Player: fallback, keep playing similar, plays with nothing heard
- Chat: Core and data (fix round)
- What: `report_player_state(Error)` now records the failed stream, asks `resolve_excluding` and sends `StreamRefreshed` with `position_ms` and `autoplay` set (resume point); after 3 failed streams, or when nothing else works, it moves to the next song. When the queue ends (or next is pressed on the last song) and the device setting `keep_playing_similar` is not false, smart radio songs from the last song are added. An "ended" with nothing heard is no longer saved as a completed play. The Flutter player (`serene_player.dart`) reports a failure when the stream stays silent for 20 s, "completes" more than 10 s before its end, or jumps to the preloaded song early (the song that changed by itself while paused); it reloads the song where it stopped.
- Who needs it: Playing chat (no change needed; `StreamRefreshed` is handled in the player).
- Status: done (fix round, 7 Dec 2026).

### Built-in Supabase config
- Chat: Core and data (fix round), agreed for Settings and you (#14)
- What: `scripts/build-app.ps1` reads `SUPABASE_URL` / `SUPABASE_ANON_KEY` from `.env`, writes `app/build/serene-defines.json` (gitignored) and builds with `--dart-define-from-file`. `app/lib/core/start_core.dart` calls `ensure_sync_config` at start when the defines are there, and exposes `hasBuiltInSync`.
- Who needs it: Settings and you (remove the setup rows; build APKs with the script to get sync).
- Status: done (fix round, 7 Dec 2026).

### ProviderSearchQuery gets `versions`; related songs mix every plugin
- Chat: Core and data (fix round 2)
- What: `serene_types::plugin::ProviderSearchQuery` has a new `versions: Option<bool>` (JSON `versions`, left out when None; additive, `Default` still works). `other_versions` first sends source plugins `{title, artist, durationMs, versions: true, types: [track], limit}` and uses the multi-word searches only when that finds nothing. `related_tracks` now asks every related-capable plugin in parallel (8 s each), interleaves their songs round-robin in provider-priority order, and de-duplicates by ISRC, else title + artist. `sync_now` and `snapshots` in `sync_api.rs` return at once when sync isn't set up or signed out (`sync_now` errors "sync is not set up" / "sign in first"; `snapshots` returns an empty list); the real engine does the same itself. No api signature changed.
- Who needs it: plugins (JS `query.versions`), Browse (other versions, Backups screen).
- Status: done (fix round 2, 8 Dec 2026). No codegen needed.
