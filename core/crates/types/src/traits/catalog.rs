use crate::*;
use async_trait::async_trait;

/// The combined catalog (crate `catalog`, build step A5).
///
/// Turns provider results into one Serene entry per song/album/artist:
/// links by ISRC, then MusicBrainz id (UPC for albums), then normalised title
/// + artist + length (within ±3 s); merges each field by [`ProviderPriority`];
/// applies the user's overrides last (they always win). Writes catalog rows,
/// provider links and raw provider data through [`LibraryStore`]. Calls
/// plugins only through [`SourceManager`]. Never exposes which provider a
/// field came from. Hidden songs/artists are filtered out of search.
#[async_trait]
pub trait Catalog: Send + Sync {
    /// One search across all sources and metadata providers at once, grouped
    /// and de-duplicated. Every returned track/album/artist has been ingested
    /// (has a Serene id and is stored). A plugin that fails or times out is
    /// skipped, not fatal. `limit` is per group.
    async fn search(&self, text: &str, kinds: &[SearchKind], limit: u32) -> Result<SearchResults>;
    /// A song by Serene id, from the store (no network).
    async fn track(&self, id: &SereneId) -> Result<Option<Track>>;
    /// An album page. Fetches the track list from providers if not stored yet.
    async fn album(&self, id: &SereneId) -> Result<Option<AlbumDetail>>;
    /// An artist page: top tracks, albums (newest first) and similar artists.
    async fn artist(&self, id: &SereneId) -> Result<Option<ArtistDetail>>;
    /// Open a playlist that lives on a provider (from search results).
    async fn remote_playlist(&self, plugin_id: &str, provider_ref: &str) -> Result<RemotePlaylist>;

    /// Link a provider's track to a Serene id (creating the track, album and
    /// artists if new) and return the merged track. Idempotent: the same
    /// (plugin, provider id) always gives the same Serene id.
    async fn ingest_track(&self, item: &ProviderTrackRef) -> Result<Track>;
    /// Same for albums (and their tracks, when included).
    async fn ingest_album(&self, plugin_id: &str, album: &ProviderAlbum) -> Result<Album>;
    /// Same for artists.
    async fn ingest_artist(&self, plugin_id: &str, artist: &ProviderArtist) -> Result<Artist>;
    /// Ask metadata providers for more about a song (credits, genres, better
    /// cover, ISRC) and merge it in. Returns the updated track.
    async fn enrich_track(&self, id: &SereneId) -> Result<Track>;

    /// Save the user's edit of one field; it wins over every provider. `field`
    /// is a column name (`title`, `artwork_url`, `release_date`, `genres`, ...).
    async fn set_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: serde_json::Value,
    ) -> Result<()>;
    /// Remove an edit; the merged provider value comes back.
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

    async fn provider_priority(&self) -> Result<ProviderPriority>;
    /// Save the priority and re-merge stored entities lazily (next read).
    async fn set_provider_priority(&self, priority: ProviderPriority) -> Result<()>;

    /// Songs related to a song, from providers' `related` (ingested).
    async fn related_tracks(&self, id: &SereneId, limit: u32) -> Result<Vec<Track>>;
    /// Similar artists (ingested).
    async fn similar_artists(&self, id: &SereneId, limit: u32) -> Result<Vec<Artist>>;
    /// New albums by these artists released on or after `since` ("YYYY-MM-DD"),
    /// newest first (ingested). For release radar.
    async fn new_releases(&self, artist_ids: &[SereneId], since: &str) -> Result<Vec<Album>>;
}

/// Song → best stream (crate `matcher`, build step A6). Also matches imported
/// playlists song by song.
///
/// Order when resolving: a finished download (`DeviceStore::download`, status Done)
/// or local file (`DeviceStore::local_file_for_track`) first — read through
/// [`DeviceStore`], never through `Downloads`/`LocalFiles`, because
/// `Downloads` itself depends on `Matcher`; then the user's saved pick (`stream_picks`); then the
/// best-scoring candidate from sources in [`SourceManager::source_order`],
/// falling back to the next candidate/source when one fails. Scores use
/// ISRC equality, normalised title and artist similarity, and length
/// difference; anything below 0.5 is never auto-picked.
#[async_trait]
pub trait Matcher: Send + Sync {
    /// Search every enabled source for this song and score the results, best
    /// first. Marks the saved pick with `picked = true`.
    async fn candidates(&self, track: &Track) -> Result<Vec<StreamCandidate>>;
    /// A playable URL for the song at `quality`. `NoStream` if nothing works.
    async fn resolve(&self, track: &Track, quality: StreamQuality) -> Result<ResolvedStream>;
    /// Like `resolve`, but never returns one of `exclude` (`(plugin_id,
    /// source_ref)` pairs the player failed to open), and tries other
    /// sources before the excluded ones' plugins. Default: `resolve`.
    async fn resolve_excluding(
        &self,
        track: &Track,
        quality: StreamQuality,
        exclude: &[(String, String)],
    ) -> Result<ResolvedStream> {
        let _ = exclude;
        self.resolve(track, quality).await
    }
    /// Re-resolve if the link expires within `margin_ms` (callers use 60 000);
    /// otherwise return it unchanged.
    async fn refresh_if_expiring(
        &self,
        stream: &ResolvedStream,
        margin_ms: i64,
    ) -> Result<ResolvedStream>;
    /// Remember the user's choice for this song (synced `stream_picks`).
    async fn pick(&self, candidate: &StreamCandidate) -> Result<()>;
    /// Forget the saved pick; the best candidate is used again.
    async fn clear_pick(&self, track_id: &SereneId) -> Result<()>;
    /// Score one candidate against a track, 0.0..=1.0 (pure; exposed for tests and the UI).
    fn score(&self, track: &Track, candidate: &ProviderTrack) -> f32;

    /// Match one imported song to the catalog: `Some((track, confidence))` or None.
    async fn match_imported(&self, item: &ImportedTrack) -> Result<Option<(Track, f32)>>;
    /// The search sources a big import can spread its songs over, slowest
    /// (MusicBrainz) last. Empty: use `match_imported` for every song.
    async fn import_sources(&self) -> Result<Vec<PluginId>> {
        Ok(Vec::new())
    }
    /// Match one imported song using only `plugin`. `Ok(None)`: that source
    /// has no match. `Err`: the source could not answer (try it again later).
    async fn match_imported_on(
        &self,
        item: &ImportedTrack,
        plugin: &PluginId,
    ) -> Result<Option<(Track, f32)>> {
        let _ = plugin;
        self.match_imported(item).await
    }
    /// Match one song of a long import. Like `match_imported`, but `Err` when
    /// no source could answer (no signal, say), so the song is tried again
    /// later. `slow_left`: MusicBrainz searches the import may still make.
    async fn match_for_import(
        &self,
        item: &ImportedTrack,
        slow_left: &std::sync::atomic::AtomicU32,
    ) -> Result<Option<(Track, f32)>> {
        let _ = slow_left;
        self.match_imported(item).await
    }
    /// Import a playlist from another app: pick the importer whose
    /// `importUrlPatterns` match `url`, read it, match every song, create a
    /// library playlist (with `import_source_url` and the report) and return
    /// the report. `progress` gets an update after each song.
    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(ImportProgress) + Send + Sync>>,
    ) -> Result<ImportReport>;
}
