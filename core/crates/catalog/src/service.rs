//! [`CatalogService`]: the struct, its shared state, merging and the
//! `Catalog` trait implementation. Linking/ingest lives in `ingest.rs`,
//! search in `search.rs`, provider fetches in `remote.rs`.

use crate::merge::{
    PRIORITY_BY_FIELD_SETTING, PRIORITY_SETTING, merge_album, merge_artist, merge_track,
    priority_from_settings,
};
use crate::overrides::{apply_album, apply_artist, apply_track, validate};
use async_trait::async_trait;
use serde::de::DeserializeOwned;
use serene_types::traits::{Catalog, LibraryStore, SourceManager};
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};

#[derive(Default)]
pub(crate) struct State {
    /// JSON of the priority the `merged` set was built under.
    fingerprint: String,
    /// Entities merged under the current priority this session.
    merged: HashSet<SereneId>,
    /// Albums/artists whose provider pages were already fetched this session.
    pub(crate) fetched: HashSet<SereneId>,
    /// One fetch at a time per album; concurrent page calls share it.
    pub(crate) album_gates: HashMap<SereneId, Arc<tokio::sync::Mutex<()>>>,
    /// Sources that said they are asked too often, and when.
    pub(crate) resting: HashMap<PluginId, std::time::Instant>,
    /// Albums not to fetch again before this time.
    pub(crate) album_cooldown: HashMap<SereneId, (std::time::Instant, u64)>,
    /// An artist's songs, the world's most played first, and when they were read.
    pub(crate) popular: HashMap<SereneId, (std::time::Instant, Vec<SereneId>)>,
}

/// The combined catalog over a [`LibraryStore`] and a [`SourceManager`].
///
/// See the crate README for the linking order, field mapping and settings.
pub struct CatalogService {
    pub(crate) library: Arc<dyn LibraryStore>,
    pub(crate) sources: Arc<dyn SourceManager>,
    /// Serialises ingest so two searches never create the same song twice.
    pub(crate) ingest_lock: tokio::sync::Mutex<()>,
    /// Counts the searches of the Search screen: a new one ends the one before.
    pub(crate) searches: tokio::sync::watch::Sender<u64>,
    /// What the sources answered to the latest searches.
    pub(crate) recent: crate::search::Recent,
    /// Album fetches running at once, across every album.
    pub(crate) edition_slots: tokio::sync::Semaphore,
    /// "album edition: open" lines logged, one per open.
    pub(crate) open_lines: std::sync::atomic::AtomicUsize,
    state: Mutex<State>,
}

impl CatalogService {
    /// A catalog that stores through `library` and calls plugins through `sources`.
    pub fn new(library: Arc<dyn LibraryStore>, sources: Arc<dyn SourceManager>) -> Self {
        CatalogService {
            library,
            sources,
            ingest_lock: tokio::sync::Mutex::new(()),
            searches: tokio::sync::watch::Sender::new(0),
            recent: Default::default(),
            edition_slots: tokio::sync::Semaphore::new(crate::remote::MAX_ALBUM_FETCHES),
            open_lines: std::sync::atomic::AtomicUsize::new(0),
            state: Mutex::new(State::default()),
        }
    }

    pub(crate) fn st(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    // --- priority ---------------------------------------------------------

    async fn read_priority(&self) -> Result<ProviderPriority> {
        let order = self.library.setting(PRIORITY_SETTING).await?;
        let by_field = self.library.setting(PRIORITY_BY_FIELD_SETTING).await?;
        Ok(priority_from_settings(order.as_ref(), by_field.as_ref()))
    }

    /// The priority in force now. When it differs from the one the "merged"
    /// set was built under (changed here or by sync), every entity is due for
    /// a re-merge on its next read.
    pub(crate) async fn current_priority(&self) -> Result<ProviderPriority> {
        let prio = self.read_priority().await?;
        let fp = serde_json::to_string(&prio)?;
        let mut st = self.st();
        if st.fingerprint != fp {
            st.fingerprint = fp;
            st.merged.clear();
        }
        Ok(prio)
    }

    pub(crate) fn is_merged(&self, id: &SereneId) -> bool {
        self.st().merged.contains(id)
    }

    fn mark_merged(&self, id: &SereneId) {
        self.st().merged.insert(id.clone());
    }

    // --- stored provider data ---------------------------------------------

    pub(crate) async fn provider_items<T: DeserializeOwned>(
        &self,
        et: EntityType,
        id: &SereneId,
    ) -> Result<Vec<(PluginId, T)>> {
        let mut out = Vec::new();
        for l in self.library.provider_links(et, id).await? {
            if let Some((v, _)) = self
                .library
                .provider_data(et, &l.plugin_id, &l.provider_ref)
                .await?
            {
                if let Ok(x) = serde_json::from_value::<T>(v) {
                    out.push((l.plugin_id, x));
                }
            }
        }
        Ok(out)
    }

    // --- merge + store ----------------------------------------------------

    /// Merge `data` into `base`, add album-derived fields, apply overrides and
    /// write the row if it changed (always when `is_new`).
    pub(crate) async fn finish_track(
        &self,
        base: Track,
        data: &[(PluginId, ProviderTrack)],
        is_new: bool,
        prio: &ProviderPriority,
    ) -> Result<Track> {
        let mut m = merge_track(&base, data, prio);
        if !data.is_empty() {
            if let Some(album) = match &m.album_id {
                Some(aid) => self.library.album(aid).await?,
                None => None,
            } {
                if !m.is_local || m.album_title.is_none() {
                    m.album_title = Some(album.title.clone());
                }
                // The album cover fills a gap and replaces a video-frame stand-in.
                let real = |u: &Option<String>| {
                    u.as_deref()
                        .is_some_and(|u| !crate::normalise::is_video_thumbnail(u))
                };
                if m.artwork_url.is_none() || (!real(&m.artwork_url) && real(&album.artwork_url)) {
                    m.artwork_url = album.artwork_url.clone();
                }
            }
        }
        if let Some((plugin_id, _)) = data.first() {
            self.split_feat(&mut m, plugin_id).await;
        }
        let ovs = self.library.overrides(EntityType::Track, &m.id).await?;
        m = apply_track(&m, &ovs);
        let mut same = m.clone();
        same.updated_at = base.updated_at;
        if is_new || same != base {
            m.updated_at = now_ms();
            self.library.upsert_track(&m).await?;
        }
        self.mark_merged(&m.id);
        Ok(m)
    }

    pub(crate) async fn finish_album(
        &self,
        base: Album,
        data: &[(PluginId, ProviderAlbum)],
        is_new: bool,
        prio: &ProviderPriority,
    ) -> Result<Album> {
        let mut m = merge_album(&base, data, prio);
        let ovs = self.library.overrides(EntityType::Album, &m.id).await?;
        m = apply_album(&m, &ovs);
        let mut same = m.clone();
        same.updated_at = base.updated_at;
        if is_new || same != base {
            m.updated_at = now_ms();
            self.library.upsert_album(&m).await?;
        }
        self.mark_merged(&m.id);
        Ok(m)
    }

    /// Covers of the artist's own albums and songs. A source can give an
    /// album or video cover as an artist "photo"; that is not a photo.
    pub(crate) async fn own_covers(&self, id: &SereneId) -> HashSet<String> {
        self.library
            .artist_covers(id)
            .await
            .unwrap_or_default()
            .into_iter()
            .collect()
    }

    pub(crate) async fn finish_artist(
        &self,
        mut base: Artist,
        data: &[(PluginId, ProviderArtist)],
        is_new: bool,
        prio: &ProviderPriority,
    ) -> Result<Artist> {
        let pictured =
            base.artwork_url.is_some() || data.iter().any(|(_, p)| !p.artwork.is_empty());
        let covers = if is_new || !pictured {
            HashSet::new()
        } else {
            self.own_covers(&base.id).await
        };
        let mut data = data.to_vec();
        if !covers.is_empty() {
            for (_, p) in data.iter_mut() {
                p.artwork.retain(|a| !covers.contains(&a.url));
            }
        }
        let original = base.clone();
        if base
            .artwork_url
            .as_ref()
            .is_some_and(|u| covers.contains(u))
        {
            base.artwork_url = None;
        }
        let mut m = merge_artist(&base, &data, prio);
        let ovs = self.library.overrides(EntityType::Artist, &m.id).await?;
        m = apply_artist(&m, &ovs);
        let mut same = m.clone();
        same.updated_at = original.updated_at;
        if is_new || same != original {
            m.updated_at = now_ms();
            self.library.upsert_artist(&m).await?;
        }
        self.mark_merged(&m.id);
        Ok(m)
    }

    /// Re-merge a stored row from its stored provider data (no network).
    pub(crate) async fn refresh_track(&self, row: Track, prio: &ProviderPriority) -> Result<Track> {
        let data = self.provider_items(EntityType::Track, &row.id).await?;
        self.finish_track(row, &data, false, prio).await
    }

    pub(crate) async fn refresh_album(&self, row: Album, prio: &ProviderPriority) -> Result<Album> {
        let data = self.provider_items(EntityType::Album, &row.id).await?;
        self.finish_album(row, &data, false, prio).await
    }

    pub(crate) async fn refresh_artist(
        &self,
        row: Artist,
        prio: &ProviderPriority,
    ) -> Result<Artist> {
        let data = self.provider_items(EntityType::Artist, &row.id).await?;
        self.finish_artist(row, &data, false, prio).await
    }

    // --- read paths: re-merge if stale, always apply overrides --------------

    pub(crate) async fn load_track(&self, row: Track) -> Result<Track> {
        let prio = self.current_priority().await?;
        if self.is_merged(&row.id) {
            let ovs = self.library.overrides(EntityType::Track, &row.id).await?;
            Ok(apply_track(&row, &ovs))
        } else {
            self.refresh_track(row, &prio).await
        }
    }

    pub(crate) async fn load_album(&self, row: Album) -> Result<Album> {
        let prio = self.current_priority().await?;
        if self.is_merged(&row.id) {
            let ovs = self.library.overrides(EntityType::Album, &row.id).await?;
            Ok(apply_album(&row, &ovs))
        } else {
            self.refresh_album(row, &prio).await
        }
    }

    pub(crate) async fn load_artist(&self, row: Artist) -> Result<Artist> {
        let prio = self.current_priority().await?;
        if self.is_merged(&row.id) {
            let ovs = self.library.overrides(EntityType::Artist, &row.id).await?;
            Ok(apply_artist(&row, &ovs))
        } else {
            self.refresh_artist(row, &prio).await
        }
    }

    pub(crate) async fn load_tracks(&self, rows: Vec<Track>) -> Result<Vec<Track>> {
        let mut out = Vec::with_capacity(rows.len());
        for r in rows {
            out.push(self.load_track(r).await?);
        }
        Ok(out)
    }

    pub(crate) async fn load_albums(&self, rows: Vec<Album>) -> Result<Vec<Album>> {
        let mut out = Vec::with_capacity(rows.len());
        for r in rows {
            out.push(self.load_album(r).await?);
        }
        Ok(out)
    }

    // --- overrides --------------------------------------------------------

    async fn set_override_impl(
        &self,
        et: EntityType,
        id: &SereneId,
        field: &str,
        value: serde_json::Value,
    ) -> Result<()> {
        let nf = || SereneError::NotFound(format!("{} {id}", et.as_str()));
        let prio = self.current_priority().await?;
        match et {
            EntityType::Track => {
                let row = self.library.track(id).await?.ok_or_else(nf)?;
                validate(et, field, &value, &serde_json::to_value(&row)?)?;
                self.library
                    .set_override(et, &row.id, field, &value)
                    .await?;
                self.refresh_track(row, &prio).await?;
            }
            EntityType::Album => {
                let row = self.library.album(id).await?.ok_or_else(nf)?;
                validate(et, field, &value, &serde_json::to_value(&row)?)?;
                self.library
                    .set_override(et, &row.id, field, &value)
                    .await?;
                self.refresh_album(row, &prio).await?;
            }
            EntityType::Artist => {
                let row = self.library.artist(id).await?.ok_or_else(nf)?;
                validate(et, field, &value, &serde_json::to_value(&row)?)?;
                self.library
                    .set_override(et, &row.id, field, &value)
                    .await?;
                self.refresh_artist(row, &prio).await?;
            }
            other => {
                return Err(SereneError::InvalidInput(format!(
                    "cannot edit a {}",
                    other.as_str()
                )));
            }
        }
        Ok(())
    }

    async fn clear_override_impl(&self, et: EntityType, id: &SereneId, field: &str) -> Result<()> {
        let nf = || SereneError::NotFound(format!("{} {id}", et.as_str()));
        let prio = self.current_priority().await?;
        match et {
            EntityType::Track => {
                let row = self.library.track(id).await?.ok_or_else(nf)?;
                self.library.clear_override(et, &row.id, field).await?;
                self.refresh_track(row, &prio).await?;
            }
            EntityType::Album => {
                let row = self.library.album(id).await?.ok_or_else(nf)?;
                self.library.clear_override(et, &row.id, field).await?;
                self.refresh_album(row, &prio).await?;
            }
            EntityType::Artist => {
                let row = self.library.artist(id).await?.ok_or_else(nf)?;
                self.library.clear_override(et, &row.id, field).await?;
                self.refresh_artist(row, &prio).await?;
            }
            other => {
                return Err(SereneError::InvalidInput(format!(
                    "cannot edit a {}",
                    other.as_str()
                )));
            }
        }
        Ok(())
    }
}

#[async_trait]
impl Catalog for CatalogService {
    async fn search(&self, text: &str, kinds: &[SearchKind], limit: u32) -> Result<SearchResults> {
        self.search_impl(text, kinds, limit).await
    }

    async fn track(&self, id: &SereneId) -> Result<Option<Track>> {
        match self.library.track(id).await? {
            Some(row) => Ok(Some(self.load_track(row).await?)),
            None => Ok(None),
        }
    }

    async fn album(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        self.album_open(id).await
    }

    async fn artist(&self, id: &SereneId) -> Result<Option<ArtistDetail>> {
        self.artist_impl(id).await
    }

    async fn remote_playlist(&self, plugin_id: &str, provider_ref: &str) -> Result<RemotePlaylist> {
        self.remote_playlist_impl(plugin_id, provider_ref).await
    }

    async fn ingest_track(&self, item: &ProviderTrackRef) -> Result<Track> {
        let _guard = self.ingest_lock.lock().await;
        self.ingest_track_inner(&item.plugin_id, &item.track, None)
            .await
    }

    async fn ingest_album(&self, plugin_id: &str, album: &ProviderAlbum) -> Result<Album> {
        let _guard = self.ingest_lock.lock().await;
        self.ingest_album_inner(plugin_id, album, false).await
    }

    async fn ingest_artist(&self, plugin_id: &str, artist: &ProviderArtist) -> Result<Artist> {
        let _guard = self.ingest_lock.lock().await;
        let thin = artist.artwork.is_empty() && artist.genres.is_empty() && artist.bio.is_none();
        self.ingest_artist_inner(plugin_id, artist, thin).await
    }

    async fn enrich_track(&self, id: &SereneId) -> Result<Track> {
        self.enrich_track_impl(id).await
    }

    async fn set_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: serde_json::Value,
    ) -> Result<()> {
        self.set_override_impl(entity_type, id, field, value).await
    }

    async fn clear_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
    ) -> Result<()> {
        self.clear_override_impl(entity_type, id, field).await
    }

    async fn overrides(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<MetadataOverride>> {
        self.library.overrides(entity_type, id).await
    }

    async fn provider_priority(&self) -> Result<ProviderPriority> {
        self.read_priority().await
    }

    async fn set_provider_priority(&self, priority: ProviderPriority) -> Result<()> {
        // Stored in the schema's shape: the order as an array, the per-field
        // exceptions as an object under their own key.
        self.library
            .set_setting(
                PRIORITY_SETTING,
                &serde_json::to_value(&priority.default_order)?,
            )
            .await?;
        self.library
            .set_setting(
                PRIORITY_BY_FIELD_SETTING,
                &serde_json::to_value(&priority.per_field)?,
            )
            .await?;
        // Everything merged so far is stale: re-merge lazily on the next read.
        let mut st = self.st();
        st.fingerprint = serde_json::to_string(&priority)?;
        st.merged.clear();
        Ok(())
    }

    async fn related_tracks(&self, id: &SereneId, limit: u32) -> Result<Vec<Track>> {
        self.related_tracks_impl(id, limit).await
    }

    async fn similar_artists(&self, id: &SereneId, limit: u32) -> Result<Vec<Artist>> {
        self.similar_artists_impl(id, limit, None).await
    }

    async fn new_releases(&self, artist_ids: &[SereneId], since: &str) -> Result<Vec<Album>> {
        self.new_releases_impl(artist_ids, since).await
    }
}
