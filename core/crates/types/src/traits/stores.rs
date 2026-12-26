//! Storage traits. All four are implemented by the `library` crate on one
//! SQLite file (`<data_dir>/serene.db`, schema in
//! `crates/library/migrations/`). Nothing else opens the database.
//!
//! Rules every implementation follows:
//! - Writes to **synced** tables set `updated_at = now_ms()` and
//!   `updated_by = <this DeviceId>` and add a `sync_outbox` row **in the same
//!   transaction**. Deletes on synced tables write tombstones (`deleted = 1`)
//!   instead of removing rows; reads never return tombstoned rows.
//! - Ordered lists use fractional `position` keys so a move rewrites one row.
//! - Methods are async; implementations may run SQLite on a blocking thread.

use crate::*;
use async_trait::async_trait;
use std::collections::BTreeMap;

/// Catalog rows, library, playlists, play history, playback state and
/// settings (crate `library`, build step A4).
#[async_trait]
pub trait LibraryStore: Send + Sync {
    /// This install's device id (made on first open, kept in `device_settings`).
    fn device_id(&self) -> DeviceId;

    // --- catalog rows (written by Catalog) ---
    /// Insert or update a track and its artists (by `track.id`). Artists in
    /// `track.artists` must already exist. Updates FTS.
    async fn upsert_track(&self, track: &Track) -> Result<()>;
    async fn upsert_album(&self, album: &Album) -> Result<()>;
    async fn upsert_artist(&self, artist: &Artist) -> Result<()>;
    /// Follows `merged_into` to the surviving id.
    async fn track(&self, id: &SereneId) -> Result<Option<Track>>;
    /// Many at once, in the order asked; missing ids are skipped.
    async fn tracks(&self, ids: &[SereneId]) -> Result<Vec<Track>>;
    async fn album(&self, id: &SereneId) -> Result<Option<Album>>;
    async fn artist(&self, id: &SereneId) -> Result<Option<Artist>>;
    /// An album's tracks in disc/track order.
    async fn album_tracks(&self, album_id: &SereneId) -> Result<Vec<Track>>;
    /// Albums by an artist, newest first.
    async fn artist_albums(&self, artist_id: &SereneId) -> Result<Vec<Album>>;
    /// Stored tracks by an artist, most played first.
    async fn artist_tracks(&self, artist_id: &SereneId, limit: u32) -> Result<Vec<Track>>;
    /// The covers of an artist's albums and songs.
    async fn artist_covers(&self, artist_id: &SereneId) -> Result<Vec<String>> {
        let albums = self.artist_albums(artist_id).await?;
        let tracks = self.artist_tracks(artist_id, 200).await?;
        Ok(albums
            .into_iter()
            .filter_map(|a| a.artwork_url)
            .chain(tracks.into_iter().filter_map(|t| t.artwork_url))
            .collect())
    }
    async fn find_track_by_isrc(&self, isrc: &str) -> Result<Vec<Track>>;
    async fn find_track_by_mbid(&self, mbid: &str) -> Result<Option<Track>>;
    async fn find_album_by_upc(&self, upc: &str) -> Result<Option<Album>>;
    async fn find_album_by_mbid(&self, mbid: &str) -> Result<Option<Album>>;
    async fn find_artist_by_mbid(&self, mbid: &str) -> Result<Option<Artist>>;
    /// Exact match on normalised name (lower-case, accents stripped).
    async fn find_artist_by_name(&self, name: &str) -> Result<Vec<Artist>>;
    /// Merge duplicate `from` into `into` (sets `merged_into`, moves links,
    /// likes, playlist items and play events' lookups follow).
    async fn merge_entities(
        &self,
        entity_type: EntityType,
        from: &SereneId,
        into: &SereneId,
    ) -> Result<()>;

    // --- provider links and raw provider data ---
    async fn link_provider(&self, link: &ProviderLink) -> Result<()>;
    async fn provider_links(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<ProviderLink>>;
    /// Which Serene id a provider item is linked to.
    async fn find_by_provider(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<SereneId>>;
    /// Cache a provider's raw JSON for an item (`provider_data`, local only).
    async fn put_provider_data(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        data: &serde_json::Value,
    ) -> Result<()>;
    /// Returns (data, fetched_at).
    async fn provider_data(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<(serde_json::Value, UnixMs)>>;

    // --- overrides ---
    async fn set_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: &serde_json::Value,
    ) -> Result<()>;
    async fn clear_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
    ) -> Result<()>;
    async fn overrides(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<MetadataOverride>>;

    // --- likes, saves, follows, hidden ---
    async fn like_track(&self, id: &SereneId) -> Result<()>;
    async fn unlike_track(&self, id: &SereneId) -> Result<()>;
    async fn is_liked(&self, id: &SereneId) -> Result<bool>;
    /// Newest first.
    async fn liked_tracks(&self, page: Page) -> Result<Vec<LikedTrack>>;
    async fn liked_count(&self) -> Result<u32>;
    async fn save_album(&self, id: &SereneId) -> Result<()>;
    async fn unsave_album(&self, id: &SereneId) -> Result<()>;
    async fn is_album_saved(&self, id: &SereneId) -> Result<bool>;
    async fn follow_artist(&self, id: &SereneId) -> Result<()>;
    async fn unfollow_artist(&self, id: &SereneId) -> Result<()>;
    async fn is_following(&self, id: &SereneId) -> Result<bool>;
    async fn followed_artists(&self) -> Result<Vec<Artist>>;
    /// Hide a song or block an artist (`entity_type` Track or Artist).
    async fn hide(&self, entity_type: EntityType, id: &SereneId) -> Result<()>;
    async fn unhide(&self, entity_type: EntityType, id: &SereneId) -> Result<()>;
    async fn hidden(&self) -> Result<Vec<HiddenItem>>;
    /// true if the song is hidden or any of its artists is blocked.
    async fn is_track_hidden(&self, id: &SereneId) -> Result<bool>;

    // --- playlists and folders ---
    /// New playlist at the end of `folder_id` (None = top level).
    async fn create_playlist(&self, name: &str, folder_id: Option<&SereneId>) -> Result<Playlist>;
    async fn update_playlist(&self, id: &SereneId, patch: &PlaylistPatch) -> Result<Playlist>;
    /// Tombstones the playlist and its items.
    async fn delete_playlist(&self, id: &SereneId) -> Result<()>;
    async fn playlist(&self, id: &SereneId) -> Result<Option<Playlist>>;
    /// All playlists, in folder/position order.
    async fn playlists(&self) -> Result<Vec<Playlist>>;
    /// Items in position order.
    async fn playlist_items(&self, id: &SereneId) -> Result<Vec<PlaylistItem>>;
    /// Add songs (in this order) at `at`. Returns the new items.
    async fn add_to_playlist(
        &self,
        id: &SereneId,
        track_ids: &[SereneId],
        at: InsertAt,
    ) -> Result<Vec<PlaylistItem>>;
    async fn remove_playlist_items(&self, item_ids: &[SereneId]) -> Result<()>;
    async fn move_playlist_item(&self, item_id: &SereneId, at: InsertAt) -> Result<()>;
    /// Save the import source URL and report on a playlist.
    async fn set_import_report(&self, id: &SereneId, report: &ImportReport) -> Result<()>;
    async fn create_folder(&self, name: &str, parent_id: Option<&SereneId>) -> Result<Folder>;
    async fn rename_folder(&self, id: &SereneId, name: &str) -> Result<()>;
    /// Move a folder (into another parent, and/or reorder). Refuses cycles.
    async fn move_folder(
        &self,
        id: &SereneId,
        parent_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()>;
    /// Delete a folder; its playlists and sub-folders move to its parent.
    async fn delete_folder(&self, id: &SereneId) -> Result<()>;
    async fn folders(&self) -> Result<Vec<Folder>>;
    async fn move_playlist(
        &self,
        id: &SereneId,
        folder_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()>;

    // --- pins and library list ---
    async fn pin(&self, entity_type: EntityType, entity_id: &str) -> Result<()>;
    async fn unpin(&self, entity_type: EntityType, entity_id: &str) -> Result<()>;
    async fn pins(&self) -> Result<Vec<Pin>>;
    /// The library list: pins first, then everything else sorted.
    async fn library(&self, sort: LibrarySort, filter: LibraryFilter) -> Result<LibraryView>;

    // --- offline search (FTS5, prefix and accent-insensitive) ---
    async fn search(&self, text: &str, limit: u32) -> Result<LibrarySearchResults>;
    /// [`Self::search`] for songs only, without the work for the rest.
    async fn search_tracks(&self, text: &str, limit: u32) -> Result<Vec<Track>> {
        Ok(self.search(text, limit).await?.tracks)
    }
    /// [`Self::search`] for albums only, without the work for the rest.
    async fn search_albums(&self, text: &str, limit: u32) -> Result<Vec<Album>> {
        Ok(self.search(text, limit).await?.albums)
    }

    // --- stream picks (synced) ---
    async fn set_stream_pick(
        &self,
        track_id: &SereneId,
        plugin_id: &str,
        source_ref: &str,
        label: Option<&str>,
    ) -> Result<()>;
    /// Returns (plugin_id, source_ref, label).
    async fn stream_pick(
        &self,
        track_id: &SereneId,
    ) -> Result<Option<(PluginId, String, Option<String>)>>;
    async fn clear_stream_pick(&self, track_id: &SereneId) -> Result<()>;

    // --- play history ---
    /// Append a play event (insert-only outbox entry unless `private`; private
    /// events are stored locally but never uploaded or counted).
    async fn record_play(&self, event: &PlayEvent) -> Result<()>;
    /// Save imported plays by song name, to be linked later. Plays already
    /// waiting, or already in `play_events` (same id), are left out. Returns how
    /// many were new.
    async fn add_pending_plays(&self, plays: &[PendingPlay]) -> Result<u32>;
    /// Up to `limit` waiting songs not tried yet, most played first.
    async fn pending_songs(&self, limit: u32) -> Result<Vec<PendingSong>>;
    /// The waiting plays of one song (exact title and artist).
    async fn pending_plays_for(&self, title: &str, artist: &str) -> Result<Vec<PendingPlay>>;
    /// One song was found: add `events` to the history and drop its waiting
    /// plays, in one go.
    async fn link_pending_song(
        &self,
        title: &str,
        artist: &str,
        events: &[PlayEvent],
    ) -> Result<()>;
    /// One song was not found: keep its plays but don't try it again.
    async fn mark_pending_unmatched(&self, title: &str, artist: &str) -> Result<()>;
    /// What is still waiting.
    async fn pending_counts(&self) -> Result<PendingCounts>;
    /// The imported songs among `song_keys` that are already known.
    async fn import_songs(&self, song_keys: &[String]) -> Result<Vec<ImportSong>>;
    /// Save one imported file in one go: `songs` are added to `import_songs`
    /// (a known one gets `plays` added), the file and its songs are recorded,
    /// and `plays` go into the history (ids already there are skipped). The
    /// tracks the plays point at must exist. Returns the plays added.
    async fn save_import_file(
        &self,
        name: &str,
        songs: &[ImportSong],
        plays: &[PlayEvent],
    ) -> Result<u32>;
    /// Up to `limit` imported songs still waiting, most played first.
    async fn waiting_import_songs(&self, limit: u32) -> Result<Vec<ImportSong>>;
    /// Set where one imported song stands.
    async fn set_import_song_status(&self, song_key: &str, status: ImportSongStatus) -> Result<()>;
    /// Every imported file, newest first.
    async fn import_files(&self) -> Result<Vec<ImportFileProgress>>;
    /// Play events in `range`, oldest first. `include_private = false` for stats/mixes.
    async fn play_events(&self, range: TimeRange, include_private: bool) -> Result<Vec<PlayEvent>>;
    /// When the earliest non-private play started, if there is one.
    async fn first_play_at(&self) -> Result<Option<UnixMs>>;
    /// Recently played, collapsed by context, newest first.
    async fn recently_played(&self, limit: u32) -> Result<Vec<RecentItem>>;

    // --- playback state (synced, "continue where you left off") ---
    async fn save_playback_state(&self, state: &QueueState) -> Result<()>;
    async fn playback_state(&self) -> Result<Option<QueueState>>;

    // --- settings ---
    /// Synced settings (`settings` table), JSON values.
    async fn setting(&self, key: &str) -> Result<Option<serde_json::Value>>;
    async fn set_setting(&self, key: &str, value: &serde_json::Value) -> Result<()>;
    async fn settings(&self) -> Result<BTreeMap<String, serde_json::Value>>;
    /// Device-only settings (`device_settings`, never synced).
    async fn device_setting(&self, key: &str) -> Result<Option<serde_json::Value>>;
    async fn set_device_setting(&self, key: &str, value: &serde_json::Value) -> Result<()>;

    // --- devices ---
    /// Insert or refresh this device's row (name, platform, last_seen_at).
    async fn register_device(&self, name: &str, platform: Platform) -> Result<Device>;
    async fn devices(&self) -> Result<Vec<Device>>;

    // --- mixes cache (local only) ---
    async fn save_mixes(&self, mixes: &[Mix]) -> Result<()>;
    async fn mixes(&self) -> Result<Vec<Mix>>;
    /// Remove cached mixes by id (missing ids are ignored).
    async fn delete_mixes(&self, ids: &[String]) -> Result<()>;
}

/// Plugin tables: repos, plugins, settings, files, cache, health (crate `library`).
#[async_trait]
pub trait PluginStore: Send + Sync {
    async fn add_repo(&self, url: &str, name: Option<&str>) -> Result<RepoInfo>;
    async fn remove_repo(&self, url: &str) -> Result<()>;
    async fn repos(&self) -> Result<Vec<RepoInfo>>;
    /// Insert or update a plugin row and its file hashes.
    async fn save_plugin(&self, plugin: &InstalledPlugin, files: &[RepoFile]) -> Result<()>;
    async fn remove_plugin(&self, plugin_id: &str) -> Result<()>;
    async fn plugin(&self, plugin_id: &str) -> Result<Option<InstalledPlugin>>;
    async fn plugins(&self) -> Result<Vec<InstalledPlugin>>;
    async fn plugin_files(&self, plugin_id: &str) -> Result<Vec<RepoFile>>;
    async fn set_plugin_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()>;
    async fn set_source_rank(&self, plugin_id: &str, rank: Option<i32>) -> Result<()>;
    /// Raw stored values (secret ones are `EncryptedBlob` JSON).
    async fn plugin_settings(
        &self,
        plugin_id: &str,
    ) -> Result<BTreeMap<String, (serde_json::Value, bool)>>;
    async fn set_plugin_setting(
        &self,
        plugin_id: &str,
        key: &str,
        value: &serde_json::Value,
        is_secret: bool,
    ) -> Result<()>;
    /// `host.cache.get`: None if missing or expired.
    async fn cache_get(&self, plugin_id: &str, key: &str) -> Result<Option<serde_json::Value>>;
    async fn cache_set(
        &self,
        plugin_id: &str,
        key: &str,
        value: &serde_json::Value,
        ttl_seconds: u32,
    ) -> Result<()>;
    async fn cache_delete(&self, plugin_id: &str, key: &str) -> Result<()>;
    /// Delete expired entries; returns how many.
    async fn cache_purge_expired(&self) -> Result<u32>;
    /// Add one call to today's `source_health` row.
    async fn record_health(&self, outcome: &CallOutcome) -> Result<()>;
    /// Sum of the last `days` days per plugin (status computed by the caller).
    async fn health(&self, days: u32) -> Result<Vec<SourceHealth>>;
}

/// Device-only tables: downloads, rules, data usage, local files (crate `library`).
#[async_trait]
pub trait DeviceStore: Send + Sync {
    async fn download(&self, track_id: &SereneId) -> Result<Option<DownloadItem>>;
    async fn downloads(&self, status: Option<DownloadStatus>) -> Result<Vec<DownloadItem>>;
    async fn upsert_download(&self, item: &DownloadItem) -> Result<()>;
    async fn delete_download(&self, track_id: &SereneId) -> Result<()>;
    /// Update `last_played_at` (eviction order).
    async fn touch_download(&self, track_id: &SereneId, at: UnixMs) -> Result<()>;
    async fn download_rules(&self) -> Result<DownloadRules>;
    async fn set_download_rules(&self, rules: &DownloadRules) -> Result<()>;
    /// Add mobile bytes to the month ("YYYY-MM").
    async fn add_mobile_usage(&self, month: &str, bytes: u64) -> Result<()>;
    async fn mobile_usage(&self, month: &str) -> Result<u64>;
    /// Count one qualifying play of a song on a local day ("YYYY-MM-DD").
    async fn add_play_day(&self, track_id: &SereneId, day: &str) -> Result<()>;
    /// Plays per day of a song, only days on or after `since_day` (one entry per day that has plays).
    async fn play_days(&self, track_id: &SereneId, since_day: &str) -> Result<Vec<u32>>;
    /// Forget play-day rows of every song for days before `before_day`.
    async fn prune_play_days(&self, before_day: &str) -> Result<()>;
    async fn add_local_folder(&self, path: &str) -> Result<LocalFolder>;
    /// Removes the folder and its files' rows (tracks stay but lose the file).
    async fn remove_local_folder(&self, path: &str) -> Result<()>;
    async fn local_folders(&self) -> Result<Vec<LocalFolder>>;
    async fn set_folder_scanned(&self, path: &str, at: UnixMs) -> Result<()>;
    async fn upsert_local_file(&self, file: &LocalFile) -> Result<()>;
    async fn remove_local_file(&self, path: &str) -> Result<()>;
    async fn local_files(&self, folder_path: Option<&str>) -> Result<Vec<LocalFile>>;
    async fn local_file_for_track(&self, track_id: &SereneId) -> Result<Option<LocalFile>>;
}

/// Sync plumbing: outbox, sync state, applying remote rows, full export
/// (crate `library`). The `sync` crate uses it; table names are the same in
/// SQLite and Supabase.
#[async_trait]
pub trait SyncStore: Send + Sync {
    /// Oldest first, up to `limit`.
    async fn outbox(&self, limit: u32) -> Result<Vec<OutboxEntry>>;
    async fn outbox_len(&self) -> Result<u32>;
    /// Remove uploaded entries.
    async fn ack_outbox(&self, seqs: &[i64]) -> Result<()>;
    /// Count a failed attempt.
    async fn fail_outbox(&self, seq: i64, error: &str) -> Result<()>;
    async fn sync_state(&self, key: &str) -> Result<Option<serde_json::Value>>;
    async fn set_sync_state(&self, key: &str, value: &serde_json::Value) -> Result<()>;
    /// Apply rows from Supabase (already without `user_id`) with
    /// last-write-wins on `(updated_at, updated_by)`; older rows are skipped;
    /// `play_events` insert-if-missing. Does **not** write to the outbox.
    /// Returns (applied, skipped_older).
    async fn apply_remote(&self, table: &str, rows: &[serde_json::Value]) -> Result<(u32, u32)>;
    /// Every synced table, all rows including tombstones (backup/snapshot).
    async fn export_all(&self) -> Result<BackupData>;
    /// Restore from a backup with the same LWW rules as `apply_remote`.
    async fn import_all(&self, data: &BackupData) -> Result<RestoreReport>;
    /// The synced table names, in an order that satisfies foreign keys.
    fn synced_tables(&self) -> Vec<String>;
}
