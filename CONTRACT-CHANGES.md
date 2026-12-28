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

### Unused Rust dependencies (#26)
- Chat: Core and data (fix round 2)
- What, for the Join chat to apply to the frozen `Cargo.toml` files:
  - `core/Cargo.toml` `[workspace.dependencies]`: `serene-presence = { path = "crates/presence" }` (line 55) is not used by any crate. The crate stays a workspace member (line 28) as the PC stub. Remove only the dependency line.
  - `core/crates/presence/Cargo.toml`: `serene-types.workspace = true` is unused; the crate only mentions it in a doc comment. Remove it, or keep it for when the PC presence code returns.
  - `tracing-subscriber` in `core/crates/api/Cargo.toml` is **now used** (`api/src/logging.rs`, the on-phone log file). Keep it.
- Why: build-time warnings and a cleaner graph. There is no behaviour change.
- Status: logged, not applied (frozen files).

### Playlist tools: already imported, update, duplicates, covers (#6, #7, #9)
- Chat: Core and data (fix round 2)
- What: new api file `core/crates/api/src/playlist_tools_api.rs` (additive; one `pub mod` line in `api/src/lib.rs`). No trait, `types` or existing signature changed; no migration. New Dart-facing functions:
  - `imported_playlist_for(plugin_id, source_id: Option<String>, url: Option<String>) -> Option<ImportedPlaylistInfo>`
  - `imported_playlists_for(sources: Vec<PlaylistSourceRef>) -> Vec<Option<ImportedPlaylistInfo>>`
  - `update_imported_playlist(playlist_id) -> UpdateResult`
  - `playlist_origin(playlist_id) -> Option<PlaylistOrigin>`
  - `songs_already_in_playlist(playlist_id, track_ids) -> Vec<String>`
  - `playlists_containing(track_id) -> Vec<String>`
  - `playlist_cover_urls(playlist_id) -> Vec<String>`
  - New types: `PlaylistSourceRef{plugin_id, source_id, url}`, `ImportedPlaylistInfo{playlist_id, name, song_count, imported_at_ms, last_updated_ms}`, `UpdateResult{added, skipped_existing}`, `PlaylistOrigin{plugin_id, url, last_updated_ms}`.
  - `library_api::run_import` now also records the origin after a successful import (device settings `import.origin.<playlist id>` and two lookup keys), so playlists imported before this change are only found by their synced `import_source_url` (link match).
- Why: Browse's "Imported / Update" screens and the duplicate warning. The origin lives in local device settings because the store traits are frozen; on another device the lookup falls back to the synced link.
- Who needs it: Browse (needs codegen).
- Status: done (8 Dec 2026), codegen not yet run.

### Create account: `create_account`, `resend_confirmation`, `SignUpOutcome` (fix round 2)
- Chat: Core and data (fix round 2)
- What: additive only. `serene_sync::SignUpResult` (`SignedIn(AuthSession)`, `ConfirmEmailSent`, `Failed(String)`) is exported, and `SupabaseSync` gets `create_account(email, password)` and `resend_confirmation(email)`. Both post with `?redirect_to=serene%3A%2F%2Fauth`. The old `sign_up` still works: with no session it errors "Check your email to confirm your account, then sign in." The api gets `create_account(email, password) -> SignUpOutcome { kind: SignUpKind, session: Option<AuthSession>, email, message }` (`SignUpKind`: `SignedIn`, `ConfirmEmailSent`, `Failed`) and `resend_confirmation(email)`. Auth refusals come back as `Failed` with a friendly line; only "sync is not set up" throws. An empty `identities` list (GoTrue's fake success for an existing address) is `Failed`: "That email already has an account. Sign in instead." `friendly_error` also maps `weak_password`, `validation_failed`, rate limits, `email_not_confirmed`, `signup_disabled`, `invalid_credentials`. Needs codegen (new api functions and types).
- Why: with email confirmation on, Supabase answers sign-up with a user and no session, so the old call failed with a generic error, and the mail linked to localhost without a redirect.
- Who needs it: Settings and you (sign-in panel).
- Status: done.

### Start-up: plugins load after `init_core` returns (fix round 2)
- Chat: Core and data (fix round 2)
- What: `init_core` now returns once the database is open, the device is registered and the saved queue is read. Plugin loading, the mix rebuild and sync start run in the background. New `state::wait_plugins_ready` / `services_with_plugins` make search, album, artist and remote-playlist pages, `enrich_track`, `related_tracks` and `similar_artists` wait for the plugins (30 s cap) instead of failing. `player.rs` and `sources_api.rs` (other chat) should call `state::services_with_plugins().await` where they resolve or list sources. No signature changed.
- Status: done in core_api, state, search, catalog_api.

### Switch source, covers, source order, storage unit (fix round 2: #9, #10, #15, #17)
- Chat: Core and data (fix round 2, builder 3)
- What: additive only; no `types` or trait change. Needs codegen.
  - `models::StreamCandidate` gets `playing: bool` (true for the version the player has open now; set by `player::stream_candidates`). `picked` is unchanged (the saved pick). `label` is now the whole line: "Serene DLP · Official audio · 4:41", "Serene DLP · Video · <channel> · 3:12", also "Live", "Lyric video", "Official video". "Official audio" means the source result has an album; the channel is the first artist.
  - `models::PlaybackUpdateKind` gets a new variant `TrackUpdated` (only `track` is set). It is sent when a cover is found in the background for the song that is playing. Playing must handle it in `serene_player.dart` (exhaustive switch) by refreshing the shown song without touching playback.
  - `NowPlaying`/`Preload` tracks now carry the album's cover when the song has none (or only a video frame).
  - Source order: the matcher now forgets its remembered "last good" sources when the user's source order changes, so a reorder takes effect at once. Streams follow `set_source_order` (the Sources list drag), not `set_provider_priority` (metadata: covers, names, lyrics).
  - Search albums with no cover borrow the cover of one of their songs. Songs whose cover equals the cover of the remote playlist they came from lose it (re-opened playlists repair old rows).
  - `player.rs` and `sources_api.rs::source_order` now wait for the background plugin load (`wait_plugins_ready`).
- Storage limit unit: `DownloadRules.storage_limit_mb` (and `monthly_mobile_cap_mb`) are decimal MB since this change (1 MB = 1,000,000 bytes; `limit_bytes = storage_limit_mb * 1_000_000`, so 4300 gives 4,300,000,000). They were MiB before, which made the app's decimal display (4096 shows "4.1 GB") disagree with the real limit (4.3 GB). The core never converts to GB; the app shows decimal. Default 4096 is unchanged.
- Who needs it: Playing (switch source sheet, `TrackUpdated`), Settings and you (`formatMb`).
- Status: done.

### Feature batch 1, core side: search, credits, word lyrics, local lyrics, downloads summary, genre and mood mixes (#8, #10, #31, #38, #39, #44, #79, #5, #4)
- Chat: Core and data (builder 3)
- What: additive only; no `types` or trait change. Needs codegen. New api file `core/crates/api/src/features_api.rs` (one `pub mod` line in `api/src/lib.rs`):
  - `search_library(query, limit) -> Vec<LibraryHit{track, matched_in: SearchMatchField(Title|Artist|Album|Lyrics|File), score}>`. A new function, not an extension of the old library search (the library crate is another chat's). Forgives typos (0 in words up to 3 letters, 1 up to 5, 2 beyond), needs every word found, also matches file names of local songs and lyrics already read. Covers liked, played, playlist and local songs plus the store's own search.
  - `tracks_by_credit(name_or_person_id, role: Option<String>) -> Vec<Track>` over the same songs; writer, composer and lyricist count as one role. `models::Credit` gets `person_id: String` (`mbid:<mbid>` or `name:<lower-case name>`). `versions_api.rs` got a one-line change for the new field.
  - `lyrics_with_local(track_id) -> Option<Lyrics>`: sibling `.lrc` or `.txt`, then the lyrics tag in the file (ID3 USLT, Vorbis LYRICS, MP4), then the lyrics sources. Playing should call this instead of `lyrics_for_track`. SYLT frames are not read (the tag library has no support); an `.lrc` covers them.
  - `lyric_words(track_id) -> Vec<LyricLineWords{start_ms, text, words: Vec<LyricWord{start_ms, text}>}>`. Empty when the lyrics have no `<mm:ss.xx>` word tags. The line text from `lyrics_for_track` has the tags removed. The `Lyrics`/`LrcLine` types are unchanged (frozen), so words come from this call.
  - Downloads: when the queue finishes, finished downloads without lyrics get them fetched and written next to the file as `song.lrc`, so they show offline (`lyrics_with_local` reads them). Removing a download does not yet delete the `.lrc`.
  - `downloads_progress() -> DownloadsSummary{active, done, total, bytes, bytes_left, failed}` and `downloads_progress_stream(sink)` (at most twice a second).
  - `genre_mix(genre, limit) -> Vec<Track>` and `mood_mix(mood: MoodKind(Calm|Focus|Energy|Sad|Party), limit) -> Vec<Track>`, from liked and played songs, by genre tags and tempo. `limit` 0 = 30. Logic is in `serene_mixes` (`genre.rs`).
  - New lyrics-crate helpers: `parse_lrc_words`, `words_key`, `words_to_json`, `words_from_json`; downloads crate: `local_lyrics::{read_local_lyrics, write_sidecar}`.
- Who needs it: Browse (search, credits, genre chips, mood picker), Playing (word lyrics, `lyrics_with_local`), Settings and you (downloads notification via the main chat).
- Status: done.

### Profile: `get_profile`, `set_display_name`, `set_avatar`, `clear_avatar`, `UserProfile`; kinds `Profile` and `Likes` (fix round 2)
- Chat: Core and data (fix round 2)
- What: additive. New `api/src/profile_api.rs`: `get_profile() -> UserProfile {display_name, avatar_path, avatar_url, email}`, `set_display_name(Option<String>)` (trimmed, 40 chars), `set_avatar(Option<String>)` (copies to `<data_dir>/avatar.jpg`), `clear_avatar()`. Stored as device settings (`profile.display_name`, `profile.avatar_path`, `profile.name_dirty`, `profile.avatar_dirty`). Signed in, the name goes to the account (`PUT /auth/v1/user`, `user_metadata.display_name`) and the picture to `covers/<uid>/avatar.jpg` (existing bucket; `avatar` metadata is set or nulled). Sign-in pulls both (the account wins; the phone's values are pushed only when the account has none). A failed push stays pending (`*_dirty`) and is retried on `sync_now` and at app start. `LibraryChangeKind` gains `Profile` (name or picture changed, set here or pulled) and `Likes` (like or unlike, with `track_id`, sent by `like_track`/`unlike_track`). `sync` exports `SupabaseSync::{sync_profile, push_display_name, upload_avatar, delete_remote_avatar, download_avatar}` and the `PROFILE_*` keys.
- Who needs it: Settings and you (Profile), Playing (notification heart).
- Status: done. Needs codegen. In Dart, compare `kind.name` until the bridge is regenerated.

### Home pins, On this day, snooze (Browse feature batch)
- Chat: Core and data (fix round 2)
- What: additive. New api file `core/crates/api/src/home_extras_api.rs` (one `pub mod` line in `api/src/lib.rs`) and a new public module `serene_mixes::snooze` (`SNOOZE_KEY`, `read_snoozes`, `write_snoozes`). No trait, `types` or existing signature changed; no migration (data lives in two synced settings). Dart-facing:
  - `home_pins() -> Vec<HomePin{kind: PinKind(Playlist|Album|Artist|Song), id, title, subtitle, artwork_url}>`, `pin_to_home(kind, id)` (7th pin fails with "You can pin up to 6."), `unpin_from_home(kind, id)`, `reorder_home_pins(order: Vec<HomePinRef{kind, id}>)`. Setting key `home.pins`.
  - `on_this_day(limit) -> Vec<OnThisDayItem{track, year, play_count}>` (limit 0 = 20; year = latest earlier year it was played on this day).
  - `snooze_track(track_id, days)` (0 = 30), `unsnooze_track(track_id)`, `snoozed_tracks() -> Vec<SnoozedTrack{track, until_ms}>`. Setting key `snooze.tracks` (`{track id: until_ms}`).
  - Mixes (daily, On Repeat, Release Radar, radio and keep-playing-similar, and the cached `all()` list) leave out snoozed songs until `until_ms`; explicit plays still work. Top Songs is unchanged (it is a record of the past).
- Who needs it: Browse (needs codegen).
- Status: done (8 Dec 2026), codegen not yet run.

### Feature batch 1, core side (skip in playlist, ratings, smart playlists, listening age, history import, m3u, short files)
- Chat: Core and data (fix round 2)
- What: additive. New api file `core/crates/api/src/library_tools_api.rs` (one `pub mod` line in `api/src/lib.rs`). No `types`, trait or existing signature changed, no migration. Everything is stored in settings (synced ones travel with sync and backups).
  - #17: `skipped_in_playlist(playlist_id) -> Vec<String>`, `set_skipped_in_playlist(playlist_id, track_id, skipped)`. Key `playlist.skipped.<playlist id>`. Player hook (not yet wired, `player.rs` is another builder's): in `play_tracks`, when `context` is a playlist, call `library_tools_api::without_skipped(&core.services, &context_id, ids, start_index)` (a `pub(crate)` helper returning the filtered ids and the new start index; the tapped song is always kept) before `play_ids`. Autoplay or "next" from a queue already built needs no change.
  - #26: `rating(entity_type, id) -> Option<u8>`, `set_rating(entity_type, id, stars: Option<u8>)` (1..5, Track or Album only), `ratings(entity_type) -> Vec<RatingEntry{id, stars}>`. Keys `ratings.track`, `ratings.album`.
  - #19: `create_smart_playlist(name, rules: Vec<SmartRule{field: SmartRuleField, value}>) -> Playlist`, `smart_playlist_rules(id) -> Option<Vec<SmartRule>>` (None = ordinary playlist), `update_smart_playlist(id, rules)`, `smart_playlist_tracks(id) -> Vec<Track>` (computed on open; the playlist's own item list stays empty, so its `track_count` is 0). `SmartRuleField` = Liked, PlayedWithinDays, NotPlayedWithinDays, AddedWithinDays, DurationUnderS, DurationOverS, Genre, Artist, RatingAtLeast. All rules must match; songs come from liked songs, played songs and ordinary playlists. Key `smart.rules.<playlist id>`.
  - #56: `listening_age(year) -> Option<ListeningAge{peak_decade, median_release_year, share_by_decade: Vec<DecadeShare{decade, share}>}>`.
  - #58: `genres_explored(year) -> u32`, `year_top_genres(year, limit) -> Vec<GenreCount{genre, plays}>`.
  - #68: `import_listening_history(path) -> ImportHistoryResult{added, skipped, unmatched}` (file or folder; Spotify `StreamingHistory*.json`, `Streaming_History_Audio_*.json`; Google Takeout `watch-history.json`, YouTube Music entries). Re-importing adds nothing (stable event ids).
  - #69: `import_m3u(path) -> Playlist`, `watch_playlist_folder(path: Option<String>) -> Vec<Playlist>` (`Some(folder)` remembers and scans, `Some("")` forgets, `None` rescans the remembered folder; call with `None` at start-up). Device settings `playlist_folder`, `m3u.imported`.
  - #24: device setting `min_local_file_seconds` (default 30, string or number; `local_files.rs` in the downloads crate skips shorter files, and drops an already scanned one that is shorter). Existing `tests/local_files.rs` now sets it to "0" in `env()`.
  - #70: no code change needed. `export_all` already writes `play_events` (private plays left out) and `import_all` inserts missing events only, so restoring merges without duplicates (covered by `sync_store` test `backup export/import`). Ratings, skips, snoozes and pins are synced settings, so they are in the backup too.
- #23 (split "feat." artists) is not done here; it belongs to the catalog owner.
- Who needs it: Browse and Settings (need codegen); Playing for the skip hook.
- Status: done (8 Dec 2026); api tests need codegen before they can run.

### Local music by folder, and edit listening history (#25, #55)
- Chat: Core and data (fix round 2)
- What: additive; no `types`, trait or existing signature changed; no migration.
  - `library_tools_api.rs` (also added to the "Feature batch 1" entry above): `local_tracks(folder_path: Option<String>) -> Vec<LocalTrack{track, path, folder_path}>` (all local files, or the files inside that folder including subfolders, sorted by path; `folder_path` on each item is the directory the file sits in) and `local_folders_tree() -> Vec<LocalFolderNode{path, name, track_count}>` (every folder holding songs plus the folders above it up to the scanned folder; `track_count` includes subfolders). `top_genres` was renamed `year_top_genres(year, limit)`.
  - New api file `core/crates/api/src/history_edit_api.rs` (one `pub mod` line): `recent_plays(limit, before_ms: Option<i64>) -> Vec<PlayRow{play_id, track_id, title, artist, artwork_url, played_at_ms, seconds_heard}>` (newest first, `limit` 0 = 30, `before_ms` excluded; private and removed plays left out, as `recently_played` does), `delete_play(play_id)`, `plays_by_day(from_ms, to_ms) -> Vec<DayPlays{day: "YYYY-MM-DD", plays, seconds}>` (local day by the play's own `tz_offset_min`, oldest first, empty days left out).
  - `delete_play` adds the id to the synced setting `plays.deleted` (`serene_library::DELETED_PLAYS_KEY`). `SqliteStore::play_events` and `recently_played` (`library/src/library_store/history.rs`) skip those ids, so stats, mixes, history, on-this-day and smart rules all follow with no change to other crates or to the store traits.
- Privacy note: a removed play is **hidden, not erased**. The row stays in the local database, in Supabase and in backups (`play_events` is insert-only and has no tombstone column). A real erase needs a Supabase schema change (a `deleted` column and delete handling) and the user's sign-off. Two devices removing plays at the same moment can lose one removal (the setting is replaced as a whole list, last write wins).
- Who needs it: Settings (needs codegen).
- Status: done (8 Dec 2026).

### What a source result is: `ProviderTrack.kind`
- Chat: Core and data
- What: additive. `core/crates/types/src/plugin.rs`: `ProviderTrack` gains `kind: Option<String>` (`#[serde(default, skip_serializing_if = "Option::is_none")]`, JSON `kind`). Values: `official_audio`, `music_video`, `live`, `lyric_video`, `upload`, `unknown`. Plugins that don't send it read as `None`. Nothing else in `types` or the traits changed. The matcher's "switch source" label uses it when present (Official audio / Music video / Live / Lyric video / Upload · channel) and falls back to the title rule for `unknown` or `None`.
- Why: Source maker's serene-dlp now says what each result is, so the label no longer has to guess from the title.
- Who needs it: Source maker (plugin SDK doc: optional `kind` on a Track). Browse needs nothing (the label is text from the core). Any code that builds a `ProviderTrack` with all fields spelled out needs `kind: None` or `..Default::default()`.
- Status: done (8 Dec 2026).

### A network blip no longer skips the song (`waiting_for_network`)
- Chat: Core and data
- What: no contract changed yet. Behaviour in `core/crates/api/src/player.rs`: when resolving a song fails with a network-class error (`SereneError::Network`, a plugin `Network` / `Timeout` error, or `NoStream` while the app last reported `NetworkKind::None`), `begin_current` and `retry_stream` keep the queue where it is and send `PlaybackUpdateKind::Error` with the exact text `"Waiting for connection"` (`WAITING_FOR_NETWORK`) instead of skipping. A real skip now sends `"Couldn't play <title>, skipped"` (the app shows it once, deduplicated).
- **Needs a decision and codegen (not done, `state.rs` and `frb_generated.rs` are not mine):** add `pub waiting_for_network: bool` to `PlaybackUpdate` in `api/src/models.rs`, default `false` in `update()` in `api/src/state.rs`, set it `true` on the update sent from the two waiting spots above (instead of / as well as the `"Waiting for connection"` text), then run codegen. Adding the field before codegen breaks `frb_generated.rs` and `state.rs`, so it was left out.
- Until then the app keeps its own state: `SerenePlayer.waitingForNetwork` (`ValueListenable<bool>`, `app/lib/core/player/serene_player.dart`). It is the source of truth and needs no new bridge names.
- Why: a short offline moment while streaming was treated as a broken track and the player moved to the next song.
- Who needs it: Playing (show "waiting for connection" from `SerenePlayer.waitingForNetwork`); the Join chat for the codegen step above.
- Status: Rust and Dart behaviour done (8 Dec 2026); the `PlaybackUpdate` field is open.

### App update installs: native side and Dart API
- Chat: Core and data (native Android)
- What: additive; no Rust, `types` or trait change. Android side: `REQUEST_INSTALL_PACKAGES` permission and a `FileProvider` (authority `${applicationId}.updates`, `res/xml/update_paths.xml` shares only the cache folder `updates/`) in `AndroidManifest.xml`; three new calls on the existing `music.serene/device` channel in `MainActivity.kt`. Dart wrapper: `app/lib/core/device/app_updates_native.dart` (tests in `app/test/core/device/app_updates_native_test.dart`).
  - `const String updatesDirName = 'updates'`
  - `Future<Directory> updatesDir()` : `<cache>/updates` (path_provider's `getTemporaryDirectory()`), created if missing. Download the APK into this folder, nowhere else.
  - `Future<bool> canInstallPackages()` : true if the user allowed "install unknown apps" for Serene (always true below Android 8; false if the check fails).
  - `Future<void> openInstallPermissionSettings()` : opens the Android page to allow installs from Serene. Check `canInstallPackages()` again when the app resumes.
  - `Future<bool> installApk(String path)` : opens the system installer for the file. Returns false if the file is missing, not inside `updatesDir()`, or no installer could start; never throws.
- Flow for Settings: download with Dart's `http` into `updatesDir()` and check the file (size/hash) -> if `!await canInstallPackages()` show a short explanation and call `openInstallPermissionSettings()` -> `installApk(file.path)`; if it returns false show "Couldn't open the installer". Delete old files in `updatesDir()` when starting a new download. Android itself asks the user to confirm the install and refuses it if the new APK is signed with a different key (see `plans/release-signing-setup.md`).
- Why: the in-app update needs a safe place to put the APK and a way to hand it to the installer.
- Who needs it: Settings (download, progress and install UI). The native side needs an APK build to compile-check.
- Status: done (8 Dec 2026); Kotlin not yet compiled.

### Search says which sources failed: `SearchUpdate.failed_plugins`
- Chat: Core and data
- What: api struct change, needs codegen. `core/crates/api/src/search.rs`: `SearchUpdate` gains `failed_plugins: Vec<PluginFailure>` and a new api struct `PluginFailure { plugin_id: String, plugin_name: String, reason: String }`. Below it, `serene-catalog` (`SearchProgress.failed_plugins`, new `PluginFailure`) fills it: a source whose search errors or misses the 4 s budget is added once, with `reason` "took too long to answer" or the error text. The list only grows during one search; the last update (`done`) has all of them. No `types` or trait change.
- Why: Browse can show a pill for one failed source ("Deezer didn't answer") instead of silently showing fewer results.
- Who needs it: Join chat (run `flutter_rust_bridge_codegen generate`; until then `frb_generated.rs` fails with "missing field `failed_plugins`" and `serene-api` does not compile). Browse (pill; `reason` can be raw error text, pass it through `friendlyError`).
- Status: Rust done and tested in catalog; the api crate waits for codegen (8 Dec 2026).

### Synced data from other devices: `LibraryChangeKind::Synced` and `LibraryChange.tables`
- Chat: Core and data
- What: api change, needs codegen. `core/crates/api/src/changes_api.rs`: `LibraryChangeKind` gains `Synced` ("data arrived from another device: library lists, playlists, pins, settings, sources changed; re-read them"); `LibraryChange` gains `tables: Vec<String>` (the synced table names that changed, only filled for `Synced`, empty otherwise). Behaviour: the core listens once to sync's `RemoteChanges`. After a 1 s debounce a burst of pulls sends one `Synced` (all tables merged), plus `Plays` if `play_events` came, `Likes` if `likes` came, `Profile` if a profile table came. Pulled `play_events`, `likes` or `tracks` also rebuild the mixes once (3 s after the first pull) and then send `Mixes`. A pull of only `repos`, `plugins` or `plugin_settings` sends `Synced` and no rebuild. Also new (already in `sources_api.rs`): `pending_sources()`.
- Why: on a second phone, sign-in pulled the whole library into SQLite but no screen refreshed until restart, and the mixes were not rebuilt from the pulled plays.
- Who needs it: Browse, Library, Home and Settings Dart owners (see `library_changes_provider.dart`: invalidate on `Synced` the lists they read from the core: library tracks/albums/artists, playlists, pins, settings, sources list). Join chat for codegen.
- Status: Rust done and tested; codegen run 8 Dec 2026.

### The server keeps only links for sources
- Chat: Core and data
- What: behaviour change, no api or `types` change. The synced `plugins` table now sends only link fields (id, repo URL, version, on/off, order, stamps). `manifest_json` and `kinds_json` are left out of every wire row (`library/src/wire.rs`, `NEVER_SENT_COLUMNS`) and ignored on pull. The server columns are NOT NULL, so uploads carry `{}` and `[]` there (`sync/src/rest.rs`, `fill_plugin_server_columns`); existing server rows are not touched or migrated, but any row a phone uploads again gets the empty values. `kinds_json` is derived from the manifest, so it is dropped too. On a fresh phone a pulled row has a placeholder manifest (id and version only, no kinds, no functions); the restore pass downloads the plugin and saves the real manifest quietly (nothing to upload). A newer version arriving from another phone puts the placeholder back until fetched. Sources treat a manifest with no kinds and no functions as "not downloaded yet" (`needs_restore`, `pending_restore`, search fetches it first).
- Why: the server should hold links, not plugin data.
- Who needs it: Settings and Browse Dart owners only if they read `InstalledPlugin.manifest` right after a sync: it can be the placeholder (name = id, empty kinds) until `pending_sources()` is empty.
- Status: done and tested (8 Dec 2026).

### Changes that could not sync: `sync_failed_changes`, `retry_failed_changes`, `SyncStatus.failed_changes`
- Chat: Core and data
- What: api change, needs codegen. `core/crates/api/src/sync_api.rs`: `pub async fn sync_failed_changes() -> anyhow::Result<u32>` (how many changes failed 10 times and were parked) and `pub async fn retry_failed_changes() -> anyhow::Result<()>` (sets their try count back to 0 and starts a sync now; quiet if sync is not set up). The api `SyncStatus` (`models.rs`, not the frozen `types` one) gains `failed_changes: u32`, filled by `sync_status()`; it is 0 in the `SyncEvent.status` copies, so refresh it with `sync_status()`. Behaviour: every sync round gives each parked change one more try, quietly (no error status), so they are not lost. Library side: `SqliteStore::failed_outbox_len()`, `reset_failed_outbox()`, `revive_failed_outbox()` (inherent, reached through `serene_library::store_behind`); sync side: `SupabaseSync::set_failed_retry` (wired in `wiring.rs`).
- Why: parked changes used to vanish silently.
- Who needs it: Settings (`sync_page.dart` has a TODO(core) for `SyncStatus.failedChanges`): show "N changes couldn't sync · Retry" when `failedChanges > 0`; Retry calls `retryFailedChanges()`, then refresh the status. Join chat for codegen.
- Status: Rust done and tested; codegen run 8 Dec 2026.

### Every `LibraryChange` is distinct: `LibraryChange.seq`
- Chat: Core and data
- What: api change, needs codegen. `changes_api.rs`: `LibraryChange` gains `seq: u64`, a process-wide counter that goes up for every change built (plays, mixes, likes, profile, synced). All constructors go through `LibraryChange::new`.
- Why: Riverpod drops equal consecutive values, so two identical `Synced` events in a row did not refresh anything.
- Who needs it: Library, Home, Browse, Settings Dart owners (nothing to change unless a `LibraryChange(...)` is built by hand in Dart tests: add `seq`). Join chat for codegen.
- Status: Rust done and tested; codegen run 8 Dec 2026.

### The sign-in session moved out of the database into `private/session.json`
- Chat: Core and data
- What: behaviour change, no api, `types` or Dart change. The sync session (tokens, user id) is no longer the device setting `sync.session` in `serene.db`. It lives in `<data_dir>/private/session.json` (`serene_sync::SESSION_FILE_REL`; written atomically via `.tmp` + rename; deleted on sign-out). The engine reads the data folder set by `set_data_dir` (wired in `api/src/wiring.rs` before any session read). Upgrade: if the file is missing and the DB still holds `sync.session`, it moves to the file and the DB value is set to JSON null (the store has no delete); any leftover DB value is also nulled whenever a session is saved. Without a data folder (sync unit tests only) the session is kept in memory, never in the DB. Android: `res/xml/backup_rules.xml` (Android 11 and older) and `res/xml/data_extraction_rules.xml` (12+, cloud backup and device transfer) exclude the `file` domain path `private/`; the manifest points to both (`allowBackup` left on, so the rest of the app data can still be backed up). A sync test keeps the file path, the two rule files and the manifest in step.
- Why: the user chose "never back up the sign-in": a reinstall or restore on a new phone must always ask to sign in.
- Who needs it: Join chat (nothing to regenerate). Anyone who read `sync.session` from the DB must use `sync.session()` instead; nothing in the repo did.
- Status: done and tested (8 Dec 2026).

### `preview_stream(track_id)`: resolve a song without touching the queue
- Chat: Settings and the Recap music builder
- What: api change, needs codegen. Please add `pub async fn preview_stream(track_id: String) -> anyhow::Result<Option<ResolvedStream>>` in `core/crates/api/src/player.rs`. It resolves the best stream for any track (the downloaded file first, then the usual source order) and returns it. It must NOT touch the queue, history, stats, listens or the saved source pick.
- Why: the "Your year in music" story plays a short clip per card. `currentStream()` and `nextStream()` only cover the queue, and `playTracks` would replace the queue and count a play. Today only downloaded songs get a clip (`recap_audio.dart`, `TODO(core)` in `DownloadsClipSource`); every other song is silent.
- Who needs it: Settings and the Recap music builder (`app/lib/ui/mobile/you/recap_audio.dart`), Join chat for codegen.
- Status: done in 0.4.0 (C4, 9 Dec 2026). It shares the prepared-stream cache with `prepare_track`. Rust tested; Core ran the codegen.

## 0.4.0 (the Core chat makes these itself this round)

### Smart downloads on by default, with a recently played cache (C1)
- Chat: Core and data
- What: `types` and api change, needs codegen.
  - `DownloadRules::default()`: `enabled: true`, `include_recent_playlists: false`, `include_recent_albums: false`. No fields are added or removed. The two "recent" switches are now ignored, because whole playlists and albums are no longer saved.
  - Turn on once: smart downloads are switched on once per install (device setting `downloads.smart_on_v040`). This happens the first time the app reports free space (`set_device_conditions` with `free_bytes`), or at the next smart pass. Someone who had them off also gets the recommended size; someone who had them on keeps their size.
  - Recommended size: 10 % of free space, at least 2000 MB and at most 32000 MB (decimal MB). There is no cap on what the setting holds. Api: `recommended_download_limit_mb() -> Option<u32>`, which is None until the app has reported free space.
  - Recently played cache: a listen of at least 30 s, or half the song, adds a downloads row with `origin = smart` and `smart_reason = "cache"`. Replays play from the file.
    - A cached song is removed 14 days after its last play.
    - Within those 14 days it becomes a download when it has 3+ plays on 3 days, 2+ plays on 4 days, or 1+ play on 8 days (any days). It then has `smart_reason = "played"` and never expires.
    - Private listens are cached but never count.
  - One limit covers manual, smart and cache files. Over the limit, cache songs go first (fewest plays in the window, then oldest), then the other smart downloads. Manual downloads are never removed.
  - `StorageUsage` gains `cache_bytes`; `smart_bytes` no longer includes cache songs.
  - Inside the core:
    - the `Downloads` trait gains `record_listen` and `recommended_limit_mb`
    - `DeviceStore` gains `add_play_day`, `play_days` and `prune_play_days`
    - a new device-only table, `download_play_days` (migration 0004), is never synced
- Why: the user's rules of 9 Dec 2026 (plans/v0.4.0-plan.md C1).
- Who needs it: Settings and You (S2: explain the cache and the play rule, show the recommended size, remove the playlist and album switches). Any `StorageUsage(...)` built by hand in Dart tests needs `cacheBytes`.
- Status: Rust done and tested; codegen run 9 Dec 2026.

### Up to 16 downloads at once (C2)
- Chat: Core and data
- What: behaviour only, no api change.
  - `process_queue` runs up to 16 downloads at the same time. Progress events stay per song.
  - When a source answers 429 (or 403 with Retry-After), that source gets fewer downloads at once: its number is halved, down to 1 at least. The song is queued again without counting a try. After ten successes in a row the source gets one slot back.
  - `download_tracks(ids, allow_mobile)` already covers a hand-picked list.
- Who needs it: Settings and You (S1 "Downloading now" may show up to 16 songs in progress), Browse (B1 uses `download_tracks`).
- Status: Rust done and tested, 9 Dec 2026.

### Play order setting (C3)
- Chat: Core and data
- What: api change, needs codegen.
  - `models.rs`: `enum PlayOrder { PhoneFirst, OnlineFirst }`.
  - `settings_api.rs`: `play_order() -> PlayOrder` and `set_play_order(order)`.
  - Stored as the device-only setting `playback.play_order`; the default is phone first.
  - Online first tries the online sources first, in the per-source order. It falls back to the download, cached copy or local file only when they all fail.
- Who needs it: Settings and You (S3).
- Status: Rust done and tested; codegen run 9 Dec 2026.

### Fast start: `prepare_track`, `preview_stream`, `TrackChanging` (C4)
- Chat: Core and data
- What: api change, needs codegen.
  - `player.rs`: `prepare_track(track_id) -> ()` finds the song's stream and keeps it in a small cache. It never touches the queue, history, listens, the saved pick or events. A second call while one is running shares the same work.
  - The cache holds 32 songs for up to 10 minutes, and never keeps a link that expires within 60 s.
  - `preview_stream(track_id) -> Option<ResolvedStream>` does the same and returns the stream.
  - Starting a song uses the cache, and waits up to 10 s for a stream still being found. Preload fills the cache. The song you leave is kept, so previous starts at once.
  - New `PlaybackUpdateKind::TrackChanging` (with `track`, time 0): next, previous and jump send it right after the queue moves, before the stream is found. `NowPlaying` follows.
- Who needs it:
  - Playing: P2 must handle `TrackChanging` with a new case in the `switch` in `serene_player.dart`, or the app won't compile. P3 calls `prepareTrack` on finger down.
  - Browse: song rows may call `prepareTrack`.
  - Settings and You: the recap clips use `previewStream`.
- Status: Rust done and tested; codegen run 9 Dec 2026.

### Save songs while they stream: `relay_url` (local relay)
- Chat: Core and data
- What: api and `types` change, needs codegen.
  - `downloads_api.rs`: `relay_url(stream: ResolvedStream) -> String`. It gives the URL the player should open: `http://127.0.0.1:<port>/<token>/<track_id>`, a local relay inside the core. The relay fetches the source once (with range requests and seeking), passes the bytes to the player and writes them to `<download_dir>/<track_id>.relay` at the same time.
  - It reads ahead to the end of the song even while paused. When the whole file is in, the song becomes a cached download (`smart_reason "cache"`, status Done), so no second download starts.
  - It returns the stream's own URL unchanged in these cases:
    - file:// links
    - HLS or DASH streams
    - smart downloads are off
    - the first answer from the source fails or gives no size
  - A song already saved on the phone gets its file:// URL.
  - Wi-Fi only on mobile data: it fetches only about 4 MiB past what the player asked for, so the song isn't cached there; read-ahead resumes on Wi-Fi.
  - The storage limit and free space are respected: a song too big to keep is played but not saved.
  - The core keeps relay sessions only for the current and next song (`Downloads::relay_keep`, called in `begin_current`). A skipped song's part file is deleted and never counts as cached. Leftover `.relay` files are deleted on first use.
  - `Downloads` trait: `relay_url` and `relay_keep`, with default bodies.
- Why: the user's request of 9 Dec 2026, so that a played song is never downloaded twice.
- Who needs it: Playing. Call `relayUrl(stream:)` for every stream from NowPlaying, Preload and StreamRefreshed, and open what it returns. Recovery code that probes the stream's host must use the original `stream.url`, not 127.0.0.1.
- Status: Rust done and tested; codegen run 9 Dec 2026.

### Relay files stay temporary until the play counts
- Chat: Core and data
- What: behaviour change, plus a `types` trait method with a default body. No api or codegen change.
  - A song the relay finished stays a temporary `<id>.relay` file. It has no downloads row, no saved mark and no storage count until the play counts (30 s heard or half the song, the same rule as `record_listen`).
  - Then it is kept with reason "cache" and the storage limit runs.
  - A song left before that (skip, previous, a new play, app closed) has its file deleted, complete or not. A preloaded next song is never kept unless it plays and counts.
  - A song that counted while still incomplete keeps fetching after it's left and is kept when complete. On mobile data with Wi-Fi only it is dropped, and the queued cache download fetches it on Wi-Fi.
  - Leftover temporary files are deleted at start.
  - `Downloads::relay_mark_counted(track_id)` is new (no-op default). The api calls it the first time a listen crosses the rule (`report_player_state`) and again in `finish_listen`. The rule is shared as `serene_downloads::play_counts`.
- Why: the user's rule of 9 Dec 2026, so a song tapped by mistake isn't kept.
- Status: Rust done and tested, 9 Dec 2026.

### Shareable core log in every build: `set_log_dir`
- Chat: Core and data
- What: api change, needs codegen.
  - `core_api.rs`: `#[frb(sync)] pub fn set_log_dir(log_dir: String)`. It is optional and must be called before `init_core`, with `getExternalStorageDirectory()/logs`. If it is never called or the string is empty, the core works the folder out from `data_dir`: `/storage/emulated/<user>/Android/data/<app id>/files/logs`. If that folder can't be written it falls back to `<data_dir>/logs`.
  - The core log is `logs/core-log.txt`, no longer `<data_dir>/core-log.txt`. adb can read it on release builds without run-as.
  - Level: info. Builds whose app id ends in `.test` or `.debug` also log debug for the relay, player, matcher and plugin host. Logcat is unchanged.
  - The log is capped at 5 MB, then rotated to `core-log.1.txt`.
  - Each line is redacted before it is written: tokens and JWTs (including the Supabase key), Authorization, Cookie and Set-Cookie values, key, token and signature parameters, URL query strings (host and path stay), and email addresses.
  - Panics are written with a backtrace before the app aborts.
- Who needs it: Settings and You ("Share logs" bundles `logs/core-log.txt` and `logs/core-log.1.txt` with the Dart log in the same folder). Whoever owns app start-up should call `setLogDir`.
- Status: Rust done and tested; codegen run 9 Dec 2026.

## 1.0.0 core batch (10 Dec 2026)

### `SyncStatus.round_running`, and sync rounds that keep running
- Chat: Core and data
- What: api model change, needs codegen. `SyncStatus` gains `round_running: bool`. `last_synced_at` already existed and is now kept up to date.
  - A local change (play, like, history) runs a full round 8 s later.
  - A full round also runs every 5 minutes.
  - A round is cut off after 2 minutes.
  - A silent live connection reconnects after 80 s.
  - `start_sync` while running does a round straight away.
  - `round_running` is always false in the copies carried by `SyncEvent`, so call `sync_status()` when an event arrives.
- Who needs it: Settings (show "Last synced …" and "Syncing…" only while `roundRunning`).
- Status: Rust done and tested on GitHub; codegen run 10 Dec 2026.

### Core version reported as 1.0.0
- What: behaviour only. `core_version()` and `device_info()` return `CORE_VERSION = "1.0.0"` (`api/src/core_api.rs`), the one place it lives. The frozen workspace version stays 0.1.0.

### Search: one merged list, and late sources arrive as updates
- What: behaviour only, no signature change.
  - `search_stream` sends an update at the 4 s budget. Sources still pending are listed in `pending_plugins` and send further merged updates when they answer, up to 20 s; the last update has `done = true`.
  - Results are merged across sources:
    - Songs merge on title, version and primary artist with the length within 3 s.
    - Albums merge on title and artist.
    - Artists merge on exact normalised name.
    - Library and local copies win.
  - The UI reads `SearchUpdate.results` (`tracks`, `albums`, `artists`, `playlists`): one list per kind.
- Who needs it: Browse (treat `pendingPlugins` as still coming; no sections needed).

### Sources that need a key (`sources_needing_key`)
- Chat: Core and data
- What: new api function `sources_needing_key() -> Vec<SourceNeedsKey>`, with the new model `SourceNeedsKey { plugin_id, key, label }`.
  - A plugin with a required setting that has no value (e.g. Last.fm `apiKey`) is no longer called.
  - `source_health()` is unchanged in shape. It no longer counts "not supported" answers, and it is ruled by the last 5 stream attempts.
- Who needs it: Settings (show "Needs a key" when a source is listed here).
- Status: Rust done and tested on GitHub; codegen run 10 Dec 2026.

### Loudness from the player (`set_track_loudness`)
- Chat: Core and data
- What: new api function `set_track_loudness(track_id: String, lufs: f64) -> bool` in `library_api.rs`.
  - It stores the song's `loudness_lufs` only when none is stored. A ReplayGain tag or Core's own measurement always wins.
  - It rejects NaN and anything outside -70..0 LUFS.
  - The change syncs like any other song update.
  - Core also fills `loudness_lufs` itself: from ReplayGain/R128 tags (local files and downloads), and by measuring finished downloads that have no tag (not Opus/webm).
- Who needs it: Playing (measures Opus songs with mpv on the first play, then calls `setTrackLoudness`; keeps reading `stream.loudnessLufs ?? track.loudnessLufs`).
- Status: in the bridge, not used for 1.0.0. The phone's libmpv has no ebur128 filter, and an Opus decoder in Core is held for later (Brain, 10 Dec).

### Albums are no longer saved twice; the repair of existing doubles is held
- Chat: Core and data
- What: behaviour change, with no api change.
  - Save time (catalog `linking.rs`, `ingest.rs`): an album matches an existing row when they share any main artist.
    - Joined credits ("A & B", "A, B", "feat.") are split, and "Various Artists" never counts.
    - A song uses all its artists to find its album.
    - The title-only search is always added to the candidates.
    - A title that differs only by an edition label (Deluxe, Expanded…) matches only when both song counts are known and equal.
  - Repair: `library_store/album_doubles.rs` (`merge_album_doubles`, `repair_album_doubles_once`) merges albums already stored twice, reusing `merge_entities`. It is in the code with its tests but is NOT run at open for 1.0.0; the user chose to hold it. Home keeps hiding doubles. To turn it on later, call `repair_album_doubles_once()` at the end of `SqliteStore::open` in `library/src/db.rs`, after checking it on real data (known pairs: Amukelani, Akeboshi).
- New crate dependency: `serene-library` now depends on `serene-catalog` (in `library/Cargo.toml`, not the frozen workspace list), so the repair uses the same title and artist rules as save time. `Cargo.lock` changed with it.
- Who needs it: no one has to change code. Join should note the new dependency.

### Imported plays wait by name, then link in the background
- Chat: cloud session, 20 Dec 2026 (approved by the user in that chat)
- What: `types/src/library.rs` gains `PendingPlay`, `PendingSong`, `PendingCounts`. `LibraryStore` gains `add_pending_plays`, `pending_songs`, `pending_plays_for`, `link_pending_song`, `mark_pending_unmatched`, `pending_counts` (SQLite store and the fake). Migration 0006 adds the device-only table `history_import_pending` (never synced, Supabase unchanged). The `api` outline gains `start_history_import`, `history_import_progress`, `resume_history_import`.
- Why: a Spotify history can be 20 to 50 MB. Saving every play by name first takes seconds; linking each different song to a track then runs in the background, carries on after a restart and reports progress.
- Who needs it: library, types, api, the app's import screens.
- Workaround meanwhile: none; applied directly.
- Status: done (20 Dec 2026)

### Imported plays count at once, file by file
- Chat: cloud session, 21 Dec 2026 (approved by the user in that chat)
- What: `types/src/library.rs` gains `ImportSongStatus`, `ImportSong`, `ImportFileProgress`. `LibraryStore` gains `import_songs`, `save_import_file`, `waiting_import_songs`, `set_import_song_status`, `import_files`, `first_play_at` (SQLite store and the fake). Migration 0007 adds the device-only tables `import_songs`, `import_files`, `import_file_songs` (Supabase unchanged). In the `api`, `HistoryImportProgress` becomes `running`, `songs_waiting`, `files: Vec<HistoryImportFile>`, and `stats_api::first_play_at` is new.
- Why: plays are saved as real plays under a name-only song, so stats count them at once; the background job merges each name-only song into the real track. Repeat songs are reused, and progress is kept per file.
- Who needs it: library, types, api, the app's import screens and profile.
- Workaround meanwhile: none; applied directly.
- Status: done (21 Dec 2026)

### Big imports spread their songs over the search sources
- Chat: cloud session, 21 Dec 2026 (asked for by the user in that chat)
- What: `Matcher` gains `import_sources()` and `match_imported_on(item, plugin)`, both with default bodies (empty list; plain `match_imported`), so other matchers need no change. The real matcher lists the fast search sources with MusicBrainz last, and searches one source per call.
- Why: the history linker gives each waiting song to one source, round the sources, so they all search at once; a missed song tries the other sources on later rounds, MusicBrainz last. A source that cannot answer rests for a minute.
- Who needs it: matcher, api.
- Status: done (21 Dec 2026)

### A refused link is reported to the caller
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: `Downloads` gains `take_refused_link(track_id)`, with a default body (`false`), so other implementations need no change.
- Why: `relay_url` answers with the plain link when the source refuses it (4xx), so the core could not tell and kept a dead link for a coming song. It now gets another one early.
- Who needs it: downloads, api.
- Status: done (24 Dec 2026)

### The api outline gains moments and AI
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: two new `api` modules, `moments_api` (Play button, mixes, trips, time machine, steering, scores, nightly check) and `ai_api` (AI keys, Ask Serene, lyrics explained, DJ line, music story). `core/crates/api` uses `reqwest`, `chacha20poly1305` and `base64`. `types` is unchanged.
- Why: the 1.0.9 list.
- Who needs it: api, the app's player, car and new screens.
- Status: done (24 Dec 2026)

### The passphrase is remembered until "Lock now"
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: `Secrets` gains `kept_key()`, `unlock_with_kept_key(key)` and `check_unlocked()`, all with default bodies, so other implementations need no change.
- Why: the key made from the passphrase is kept on the phone, encrypted with the phone's own key, so the passphrase is typed once. A passphrase changed on another device locks this one.
- Who needs it: secrets, api.
- Status: done (24 Dec 2026)

### Live notes between the person's devices
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: `SyncEngine` gains `send_live(name, value)` and `live_notes()`, with default bodies (do nothing; never says anything), and `types` gains `LiveNote`. The `api` outline gains `remote_api`.
- Why: see what the other device plays and control it. A note is a row in the existing `settings` table with a key starting `remote.`; it needs no database change, and is never stored on the receiving device.
- Who needs it: sync, api.
- Status: done (24 Dec 2026)

### Wider search through uploads
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: `ProviderSearchQuery` gains an optional `uploads` flag (left out when not set, ignored by plugins that don't know it).
- Why: when no source has a good match, sources are asked once more to look through what other people uploaded.
- Who needs it: matcher, Serene DLP 0.3.3.
- Status: done (24 Dec 2026)

### Uploads marked as wrong
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: `types` gains `WRONG_UPLOADS_PREFIX`: a synced setting per song with the uploads never to use for it. The matcher leaves them out, and merging two songs merges their lists. No database change.
- Why: the "Wrong song" button.
- Who needs it: matcher, library, api.
- Status: done (24 Dec 2026)

### All playlists at once
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: the `api` outline gains `zipped_playlists(path)` and `import_zipped_playlists(path, files)`, and `RunningImport` gains `queued`. `core/crates/api` uses the `zip` crate (deflate only). `types` is unchanged.
- Why: bring over every playlist from one zip (Exportify's, or Spotify's own data download) in the background, one after the other.
- Who needs it: api, Import from a file.
- Status: done (24 Dec 2026)

### Songs being saved now
- Chat: cloud session, 24 Dec 2026 (asked for by the user in that chat)
- What: `Downloads` gains `saving_now()`, with a default body (counts queued and downloading songs). The `api` outline gains `songs_saving()`, `zip_holds(path)`, and `remote_send_queue(device_id, queue)`.
- Why: the "Saving songs" notification counted songs that only wait for the charger, so it stayed for hours. A listening history can be picked as the zip it comes in. The music can move between two devices.
- Who needs it: downloads, api.
- Status: done (24 Dec 2026)

### Loudness of Opus songs
- Chat: cloud session, 25 Dec 2026 (asked for by the user in that chat)
- What: `core/crates/downloads` uses the `opus-pure` crate (pinned, BSD-3-Clause, pure Rust) and symphonia's `mkv` feature. `Cargo.lock` gains both; `types` and the workspace `Cargo.toml` are unchanged.
- Why: most songs are saved as Opus, which could not be measured, so "Normalise volume" skipped them.
- Who needs it: downloads, api (night work).
- Status: done (25 Dec 2026)

### Songs or albums alone from the library search
- Chat: cloud session, 26 Dec 2026 (asked for by the user in that chat)
- What: `LibraryStore` gains `search_tracks`, `search_albums` and `artist_covers`, all with default bodies, so other implementations need no change.
- Why: saving what a search found looked up songs, albums, artists and playlists for every song, which was most of the time a search took.
- Who needs it: library, catalog, api.
- Status: done (26 Dec 2026)

### What a source update changes
- Chat: cloud session, 26 Dec 2026 (asked for by the user in that chat)
- What: `types` gains `PluginChange` (version, text), and `RepoEntry` gains `changes` (left out of `repo.json` when empty, so older repos and older apps carry on). The `api` outline's `AvailablePlugin` gains `changes`.
- Why: an update to a source said only its version numbers, not what it does.
- Who needs it: types, sources, api, Music sources.
- Status: done (26 Dec 2026)

### How popular a song is
- Chat: cloud session, 27 Dec 2026 (asked for by the user in that chat)
- What: `types` gains `ProviderTrack::popularity` (0 to 100, left out when a source does not know). The SDK's `Track` gains the same.
- Why: search and artist pages order songs by how much the world plays them, from Deezer.
- Who needs it: types, catalog, the Deezer plugin.
- Status: done (27 Dec 2026)

### A locked box for a theme's own animation code
- Chat: main (28 Dec 2026, the user asked for it)
- What: new module `api/src/theme_api.rs` (`theme_box_open`, `theme_box_frame`, `theme_box_close`) over `ThemeBox` in `serene-plugin-host`. No existing function or type changes.
- Why: theme makers should not be held to the moves built into the app.
- Who needs it: the app's theme layer (`app/lib/design/theme/code.dart`).
- Workaround meanwhile: none.
- Status: done.
