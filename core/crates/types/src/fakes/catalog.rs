//! [`FakeCatalog`] (ingest + merge on top of the store and the sources) and
//! [`FakeMatcher`] (scoring, stream resolving, playlist import).

use super::data;
use super::util::{mmss, normalise, word_similarity};
use crate::traits::{Catalog, DeviceStore, LibraryStore, Matcher, SourceManager};
use crate::*;
use async_trait::async_trait;
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::Value;
use std::collections::HashSet;
use std::sync::Arc;

/// Setting key of the provider priority (same as the real crate).
pub const PRIORITY_SETTING: &str = "catalog.provider_priority";
/// Per-field provider order: JSON object of field name to array of ids.
pub const PRIORITY_BY_FIELD_SETTING: &str = "catalog.provider_priority_by_field";

fn best_art(art: &[Artwork]) -> Option<String> {
    art.iter()
        .max_by_key(|a| a.width.unwrap_or(0))
        .map(|a| a.url.clone())
}

fn fill<T: Clone>(dst: &mut Option<T>, src: &Option<T>) {
    if dst.is_none() {
        dst.clone_from(src);
    }
}

fn fill_vec<T: Clone>(dst: &mut Vec<T>, src: &[T]) {
    if dst.is_empty() {
        *dst = src.to_vec();
    }
}

fn apply_override_values<T: Serialize + DeserializeOwned + Clone>(
    v: &T,
    overrides: &[MetadataOverride],
) -> T {
    if overrides.is_empty() {
        return v.clone();
    }
    let mut j = serde_json::to_value(v).unwrap_or(Value::Null);
    if let Some(o) = j.as_object_mut() {
        for ov in overrides {
            if o.contains_key(&ov.field) {
                o.insert(ov.field.clone(), ov.value.clone());
            }
        }
    }
    serde_json::from_value(j).unwrap_or_else(|_| v.clone())
}

/// The combined catalog over a [`LibraryStore`] and a [`SourceManager`].
///
/// Links provider items by provider link, then ISRC, then MBID (UPC for
/// albums), then normalised title + main artist + length within ±3 s; creates
/// new entries otherwise. Merging is "first value wins, later providers fill
/// gaps" (simpler than per-field priority); overrides are applied on every
/// read. Hidden songs and blocked artists are dropped from search.
pub struct FakeCatalog {
    library: Arc<dyn LibraryStore>,
    sources: Arc<dyn SourceManager>,
}

impl FakeCatalog {
    /// A catalog over `library` and `sources`.
    pub fn new(library: Arc<dyn LibraryStore>, sources: Arc<dyn SourceManager>) -> Self {
        FakeCatalog { library, sources }
    }

    async fn record(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        started: std::time::Instant,
        res: Result<(), String>,
    ) {
        let _ = self
            .sources
            .record_call(CallOutcome {
                plugin_id: plugin_id.into(),
                function,
                ok: res.is_ok(),
                timed_out: false,
                duration_ms: started.elapsed().as_millis() as u32,
                error: res.err(),
                at: now_ms(),
            })
            .await;
    }

    async fn with_overrides_track(&self, t: Track) -> Result<Track> {
        let o = self.library.overrides(EntityType::Track, &t.id).await?;
        Ok(apply_override_values(&t, &o))
    }

    async fn with_overrides_album(&self, a: Album) -> Result<Album> {
        let o = self.library.overrides(EntityType::Album, &a.id).await?;
        Ok(apply_override_values(&a, &o))
    }

    async fn with_overrides_artist(&self, a: Artist) -> Result<Artist> {
        let o = self.library.overrides(EntityType::Artist, &a.id).await?;
        Ok(apply_override_values(&a, &o))
    }

    async fn link(
        &self,
        et: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        id: &SereneId,
        method: MatchMethod,
        confidence: f32,
    ) -> Result<()> {
        if provider_ref.is_empty() {
            return Ok(());
        }
        self.library
            .link_provider(&ProviderLink {
                entity_type: et,
                plugin_id: plugin_id.into(),
                provider_ref: provider_ref.into(),
                entity_id: id.clone(),
                match_method: method,
                confidence,
            })
            .await
    }

    /// Find or create an artist from a provider reference.
    async fn ingest_artist_ref(&self, plugin_id: &str, r: &ProviderArtistRef) -> Result<Artist> {
        let pa = ProviderArtist {
            id: r.id.clone().unwrap_or_default(),
            name: r.name.clone(),
            mbid: r.mbid.clone(),
            ..Default::default()
        };
        self.ingest_artist(plugin_id, &pa).await
    }

    async fn find_artist(
        &self,
        plugin_id: &str,
        a: &ProviderArtist,
    ) -> Result<Option<(Artist, MatchMethod)>> {
        if !a.id.is_empty() {
            if let Some(id) = self
                .library
                .find_by_provider(EntityType::Artist, plugin_id, &a.id)
                .await?
            {
                if let Some(x) = self.library.artist(&id).await? {
                    return Ok(Some((x, MatchMethod::Manual)));
                }
            }
        }
        if let Some(m) = &a.mbid {
            if let Some(x) = self.library.find_artist_by_mbid(m).await? {
                return Ok(Some((x, MatchMethod::Mbid)));
            }
        }
        Ok(self
            .library
            .find_artist_by_name(&a.name)
            .await?
            .into_iter()
            .next()
            .map(|x| (x, MatchMethod::Fuzzy)))
    }

    async fn find_album(
        &self,
        plugin_id: &str,
        a: &ProviderAlbum,
        artist_names: &[String],
    ) -> Result<Option<(Album, MatchMethod)>> {
        if !a.id.is_empty() {
            if let Some(id) = self
                .library
                .find_by_provider(EntityType::Album, plugin_id, &a.id)
                .await?
            {
                if let Some(x) = self.library.album(&id).await? {
                    return Ok(Some((x, MatchMethod::Manual)));
                }
            }
        }
        if let Some(u) = &a.upc {
            if let Some(x) = self.library.find_album_by_upc(u).await? {
                return Ok(Some((x, MatchMethod::Upc)));
            }
        }
        if let Some(m) = &a.mbid {
            if let Some(x) = self.library.find_album_by_mbid(m).await? {
                return Ok(Some((x, MatchMethod::Mbid)));
            }
        }
        let title = normalise(&a.title);
        let main = artist_names
            .first()
            .map(|n| normalise(n))
            .unwrap_or_default();
        let found = self
            .library
            .search(&a.title, 50)
            .await?
            .albums
            .into_iter()
            .find(|x| {
                normalise(&x.title) == title
                    && (main.is_empty() || x.artists.iter().any(|c| normalise(&c.name) == main))
            });
        Ok(found.map(|x| (x, MatchMethod::Fuzzy)))
    }

    async fn find_track(
        &self,
        plugin_id: &str,
        t: &ProviderTrack,
    ) -> Result<Option<(Track, MatchMethod, f32)>> {
        if let Some(id) = self
            .library
            .find_by_provider(EntityType::Track, plugin_id, &t.id)
            .await?
        {
            if let Some(x) = self.library.track(&id).await? {
                return Ok(Some((x, MatchMethod::Manual, 1.0)));
            }
        }
        if let Some(isrc) = &t.isrc {
            if let Some(x) = self
                .library
                .find_track_by_isrc(isrc)
                .await?
                .into_iter()
                .next()
            {
                return Ok(Some((x, MatchMethod::Isrc, 1.0)));
            }
        }
        if let Some(m) = &t.mbid {
            if let Some(x) = self.library.find_track_by_mbid(m).await? {
                return Ok(Some((x, MatchMethod::Mbid, 1.0)));
            }
        }
        let title = normalise(&t.title);
        let main = t
            .artists
            .first()
            .map(|a| normalise(&a.name))
            .unwrap_or_default();
        let found = self
            .library
            .search(&t.title, 50)
            .await?
            .tracks
            .into_iter()
            .find(|x| {
                normalise(&x.title) == title
                    && x.artists.iter().any(|c| normalise(&c.name) == main)
                    && match (x.duration_ms, t.duration_ms) {
                        (Some(a), Some(b)) => a.abs_diff(b) <= 3000,
                        _ => true,
                    }
            });
        Ok(found.map(|x| (x, MatchMethod::Fuzzy, 0.9)))
    }

    async fn credits_for(
        &self,
        plugin_id: &str,
        refs: &[ProviderArtistRef],
        title: &str,
    ) -> Result<Vec<ArtistCredit>> {
        let feat = normalise(title).contains("feat");
        let mut out = Vec::new();
        for (i, r) in refs.iter().enumerate() {
            let a = self.ingest_artist_ref(plugin_id, r).await?;
            out.push(ArtistCredit {
                artist_id: a.id,
                name: a.name,
                featured: i > 0 && feat,
            });
        }
        Ok(out)
    }

    async fn call_related(&self, plugin_id: &str, q: &RelatedQuery) -> Option<RelatedResults> {
        let started = std::time::Instant::now();
        let res = self.sources.runtime().related(plugin_id, q).await;
        self.record(
            plugin_id,
            PluginFunction::Related,
            started,
            res.as_ref().map(|_| ()).map_err(|e| e.to_string()),
        )
        .await;
        res.ok()
    }

    async fn link_ref(
        &self,
        et: EntityType,
        id: &SereneId,
        plugin_id: &str,
    ) -> Result<Option<String>> {
        Ok(self
            .library
            .provider_links(et, id)
            .await?
            .into_iter()
            .find(|l| l.plugin_id == plugin_id)
            .map(|l| l.provider_ref))
    }
}

#[async_trait]
impl Catalog for FakeCatalog {
    async fn search(&self, text: &str, kinds: &[SearchKind], limit: u32) -> Result<SearchResults> {
        let kinds: Vec<SearchKind> = if kinds.is_empty() {
            SearchKind::ALL.to_vec()
        } else {
            kinds.to_vec()
        };
        let types = kinds
            .iter()
            .map(|k| match k {
                SearchKind::Track => ProviderSearchType::Track,
                SearchKind::Album => ProviderSearchType::Album,
                SearchKind::Artist => ProviderSearchType::Artist,
                SearchKind::Playlist => ProviderSearchType::Playlist,
            })
            .collect();
        let q = ProviderSearchQuery {
            text: Some(text.into()),
            types,
            limit: Some(limit.max(1)),
            ..Default::default()
        };
        let mut out = SearchResults::default();
        let (mut seen_t, mut seen_al, mut seen_ar) =
            (HashSet::new(), HashSet::new(), HashSet::new());
        for (plugin, res) in self.sources.search_all(&q, None).await? {
            let Ok(r) = res else { continue };
            if kinds.contains(&SearchKind::Track) {
                for t in r.tracks {
                    let tr = self
                        .ingest_track(&ProviderTrackRef {
                            plugin_id: plugin.clone(),
                            track: t,
                        })
                        .await?;
                    if self.library.is_track_hidden(&tr.id).await? {
                        continue;
                    }
                    if seen_t.insert(tr.id.clone()) {
                        out.tracks.push(tr);
                    }
                }
            }
            if kinds.contains(&SearchKind::Album) {
                for a in r.albums {
                    let al = self.ingest_album(&plugin, &a).await?;
                    if seen_al.insert(al.id.clone()) {
                        out.albums.push(al);
                    }
                }
            }
            if kinds.contains(&SearchKind::Artist) {
                let hidden: HashSet<SereneId> = self
                    .library
                    .hidden()
                    .await?
                    .into_iter()
                    .filter(|h| h.entity_type == EntityType::Artist)
                    .map(|h| h.entity_id)
                    .collect();
                for a in r.artists {
                    let ar = self.ingest_artist(&plugin, &a).await?;
                    if !hidden.contains(&ar.id) && seen_ar.insert(ar.id.clone()) {
                        out.artists.push(ar);
                    }
                }
            }
            if kinds.contains(&SearchKind::Playlist) {
                for p in r.playlists {
                    out.playlists.push(RemotePlaylist {
                        plugin_id: plugin.clone(),
                        provider_ref: p.id,
                        title: p.title,
                        description: p.description,
                        owner: p.owner,
                        artwork_url: best_art(&p.artwork),
                        track_count: p.track_count,
                        tracks: vec![],
                    });
                }
            }
        }
        let q = normalise(text);
        out.tracks
            .sort_by_key(|t| !normalise(&t.title).starts_with(&q));
        let lim = limit as usize;
        out.tracks.truncate(lim);
        out.albums.truncate(lim);
        out.artists.truncate(lim);
        out.playlists.truncate(lim);
        Ok(out)
    }

    async fn track(&self, id: &SereneId) -> Result<Option<Track>> {
        match self.library.track(id).await? {
            Some(t) => Ok(Some(self.with_overrides_track(t).await?)),
            None => Ok(None),
        }
    }

    async fn album(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        let Some(album) = self.library.album(id).await? else {
            return Ok(None);
        };
        let mut tracks = self.library.album_tracks(&album.id).await?;
        if tracks.is_empty() {
            let rt = self.sources.runtime();
            for link in self
                .library
                .provider_links(EntityType::Album, &album.id)
                .await?
            {
                let started = std::time::Instant::now();
                let res = rt.get_album(&link.plugin_id, &link.provider_ref).await;
                self.record(
                    &link.plugin_id,
                    PluginFunction::GetAlbum,
                    started,
                    res.as_ref().map(|_| ()).map_err(|e| e.to_string()),
                )
                .await;
                if let Ok(Some(pa)) = res {
                    self.ingest_album(&link.plugin_id, &pa).await?;
                    tracks = self.library.album_tracks(&album.id).await?;
                    if !tracks.is_empty() {
                        break;
                    }
                }
            }
        }
        let mut out = Vec::with_capacity(tracks.len());
        for t in tracks {
            out.push(self.with_overrides_track(t).await?);
        }
        Ok(Some(AlbumDetail {
            album: self.with_overrides_album(album).await?,
            tracks: out,
        }))
    }

    async fn artist(&self, id: &SereneId) -> Result<Option<ArtistDetail>> {
        let Some(artist) = self.library.artist(id).await? else {
            return Ok(None);
        };
        let mut albums = self.library.artist_albums(&artist.id).await?;
        if albums.is_empty() {
            let rt = self.sources.runtime();
            for link in self
                .library
                .provider_links(EntityType::Artist, &artist.id)
                .await?
            {
                if let Ok(Some(pa)) = rt.get_artist(&link.plugin_id, &link.provider_ref).await {
                    for al in pa.albums.unwrap_or_default() {
                        self.ingest_album(&link.plugin_id, &al).await?;
                    }
                    albums = self.library.artist_albums(&artist.id).await?;
                    break;
                }
            }
        }
        let mut top = Vec::new();
        for t in self.library.artist_tracks(&artist.id, 10).await? {
            if !self.library.is_track_hidden(&t.id).await? {
                top.push(self.with_overrides_track(t).await?);
            }
        }
        let similar = self
            .similar_artists(&artist.id, 6)
            .await
            .unwrap_or_default();
        let mut als = Vec::new();
        for a in albums {
            als.push(self.with_overrides_album(a).await?);
        }
        Ok(Some(ArtistDetail {
            artist: self.with_overrides_artist(artist).await?,
            top_tracks: top,
            albums: als,
            similar,
        }))
    }

    async fn remote_playlist(&self, plugin_id: &str, provider_ref: &str) -> Result<RemotePlaylist> {
        let started = std::time::Instant::now();
        let res = self
            .sources
            .runtime()
            .get_playlist(plugin_id, provider_ref)
            .await;
        self.record(
            plugin_id,
            PluginFunction::GetPlaylist,
            started,
            res.as_ref().map(|_| ()).map_err(|e| e.to_string()),
        )
        .await;
        let p = res?.ok_or_else(|| {
            SereneError::NotFound(format!("playlist {provider_ref} on {plugin_id}"))
        })?;
        let mut tracks = Vec::new();
        for t in p.tracks.clone().unwrap_or_default() {
            let tr = self
                .ingest_track(&ProviderTrackRef {
                    plugin_id: plugin_id.into(),
                    track: t,
                })
                .await?;
            if !self.library.is_track_hidden(&tr.id).await? {
                tracks.push(tr);
            }
        }
        Ok(RemotePlaylist {
            plugin_id: plugin_id.into(),
            provider_ref: p.id,
            title: p.title,
            description: p.description,
            owner: p.owner,
            artwork_url: best_art(&p.artwork),
            track_count: p.track_count.or(Some(tracks.len() as u32)),
            tracks,
        })
    }

    async fn ingest_track(&self, item: &ProviderTrackRef) -> Result<Track> {
        let (plugin, t) = (&item.plugin_id, &item.track);
        let now = now_ms();
        let album = match &t.album {
            Some(ar) => {
                let pa = ProviderAlbum {
                    id: ar.id.clone().unwrap_or_default(),
                    title: ar.title.clone(),
                    artists: t.artists.iter().take(1).cloned().collect(),
                    artwork: ar.artwork.clone(),
                    mbid: ar.mbid.clone(),
                    upc: ar.upc.clone(),
                    release_date: t.release_date.clone(),
                    genres: t.genres.clone(),
                    ..Default::default()
                };
                Some(self.ingest_album(plugin, &pa).await?)
            }
            None => None,
        };
        let (mut track, method, conf) = match self.find_track(plugin, t).await? {
            Some((x, m, c)) => (x, m, c),
            None => {
                let artists = self.credits_for(plugin, &t.artists, &t.title).await?;
                let display = artists
                    .iter()
                    .map(|a| a.name.clone())
                    .collect::<Vec<_>>()
                    .join(", ");
                (
                    Track {
                        id: SereneId::new(),
                        title: t.title.clone(),
                        artists,
                        artist_display: display,
                        created_at: now,
                        updated_at: now,
                        ..Default::default()
                    },
                    MatchMethod::Fuzzy,
                    1.0,
                )
            }
        };
        if let Some(al) = &album {
            fill(&mut track.album_id, &Some(al.id.clone()));
            fill(&mut track.album_title, &Some(al.title.clone()));
        }
        fill(&mut track.duration_ms, &t.duration_ms);
        fill(
            &mut track.isrc,
            &t.isrc.as_ref().map(|i| i.to_uppercase().replace('-', "")),
        );
        fill(&mut track.mbid, &t.mbid);
        fill(&mut track.track_number, &t.track_number);
        fill(&mut track.disc_number, &t.disc_number);
        fill(&mut track.explicit, &t.explicit);
        fill(&mut track.release_date, &t.release_date);
        fill(&mut track.bpm, &t.bpm);
        fill(
            &mut track.artwork_url,
            &best_art(&t.artwork).or(album.as_ref().and_then(|a| a.artwork_url.clone())),
        );
        fill_vec(&mut track.genres, &t.genres);
        fill_vec(&mut track.credits, &t.credits);
        track.updated_at = now;
        self.library.upsert_track(&track).await?;
        let linked = self
            .library
            .find_by_provider(EntityType::Track, plugin, &t.id)
            .await?;
        if linked.is_none() {
            self.link(EntityType::Track, plugin, &t.id, &track.id, method, conf)
                .await?;
        }
        self.library
            .put_provider_data(EntityType::Track, plugin, &t.id, &serde_json::to_value(t)?)
            .await?;
        let stored = self.library.track(&track.id).await?.unwrap_or(track);
        self.with_overrides_track(stored).await
    }

    async fn ingest_album(&self, plugin_id: &str, a: &ProviderAlbum) -> Result<Album> {
        let names: Vec<String> = a.artists.iter().map(|x| x.name.clone()).collect();
        let now = now_ms();
        let (mut album, method) = match self.find_album(plugin_id, a, &names).await? {
            Some(x) => x,
            None => {
                let artists = self.credits_for(plugin_id, &a.artists, &a.title).await?;
                let display = artists
                    .iter()
                    .map(|x| x.name.clone())
                    .collect::<Vec<_>>()
                    .join(", ");
                (
                    Album {
                        id: SereneId::new(),
                        title: a.title.clone(),
                        artists,
                        artist_display: display,
                        created_at: now,
                        updated_at: now,
                        ..Default::default()
                    },
                    MatchMethod::Fuzzy,
                )
            }
        };
        fill(&mut album.album_type, &a.album_type);
        fill(&mut album.release_date, &a.release_date);
        fill(&mut album.upc, &a.upc);
        fill(&mut album.mbid, &a.mbid);
        fill(&mut album.label, &a.label);
        fill(&mut album.artwork_url, &best_art(&a.artwork));
        fill(&mut album.track_count, &a.track_count);
        fill_vec(&mut album.genres, &a.genres);
        album.updated_at = now;
        self.library.upsert_album(&album).await?;
        if !a.id.is_empty()
            && self
                .library
                .find_by_provider(EntityType::Album, plugin_id, &a.id)
                .await?
                .is_none()
        {
            self.link(EntityType::Album, plugin_id, &a.id, &album.id, method, 1.0)
                .await?;
            self.library
                .put_provider_data(
                    EntityType::Album,
                    plugin_id,
                    &a.id,
                    &serde_json::to_value(a)?,
                )
                .await?;
        }
        for t in a.tracks.clone().unwrap_or_default() {
            let mut t = t;
            if t.album.is_none() {
                t.album = Some(ProviderAlbumRef {
                    id: Some(a.id.clone()),
                    title: a.title.clone(),
                    mbid: a.mbid.clone(),
                    upc: a.upc.clone(),
                    artwork: a.artwork.clone(),
                });
            }
            self.ingest_track(&ProviderTrackRef {
                plugin_id: plugin_id.into(),
                track: t,
            })
            .await?;
        }
        let stored = self.library.album(&album.id).await?.unwrap_or(album);
        self.with_overrides_album(stored).await
    }

    async fn ingest_artist(&self, plugin_id: &str, a: &ProviderArtist) -> Result<Artist> {
        let now = now_ms();
        let (mut artist, method) = match self.find_artist(plugin_id, a).await? {
            Some(x) => x,
            None => (
                Artist {
                    id: SereneId::new(),
                    name: a.name.clone(),
                    created_at: now,
                    updated_at: now,
                    ..Default::default()
                },
                if a.mbid.is_some() {
                    MatchMethod::Mbid
                } else {
                    MatchMethod::Fuzzy
                },
            ),
        };
        fill(&mut artist.mbid, &a.mbid);
        fill(&mut artist.artwork_url, &best_art(&a.artwork));
        fill(&mut artist.bio, &a.bio);
        fill_vec(&mut artist.genres, &a.genres);
        artist.updated_at = now;
        self.library.upsert_artist(&artist).await?;
        if !a.id.is_empty()
            && self
                .library
                .find_by_provider(EntityType::Artist, plugin_id, &a.id)
                .await?
                .is_none()
        {
            self.link(
                EntityType::Artist,
                plugin_id,
                &a.id,
                &artist.id,
                method,
                1.0,
            )
            .await?;
            self.library
                .put_provider_data(
                    EntityType::Artist,
                    plugin_id,
                    &a.id,
                    &serde_json::to_value(a)?,
                )
                .await?;
        }
        let stored = self.library.artist(&artist.id).await?.unwrap_or(artist);
        self.with_overrides_artist(stored).await
    }

    async fn enrich_track(&self, id: &SereneId) -> Result<Track> {
        let t = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        let q = ProviderSearchQuery {
            title: Some(t.title.clone()),
            artist: t.artists.first().map(|a| a.name.clone()),
            duration_ms: t.duration_ms,
            isrc: t.isrc.clone(),
            types: vec![ProviderSearchType::Track],
            limit: Some(5),
            ..Default::default()
        };
        let metadata: Vec<PluginId> = {
            let sources: HashSet<PluginId> =
                self.sources.source_order().await?.into_iter().collect();
            self.sources
                .plugins_providing(PluginFunction::Search)
                .await?
                .into_iter()
                .filter(|p| !sources.contains(p))
                .collect()
        };
        for (plugin, res) in self.sources.search_all(&q, Some(metadata)).await? {
            let Ok(r) = res else { continue };
            for pt in r.tracks {
                let same = (t.isrc.is_some() && pt.isrc == t.isrc)
                    || (normalise(&pt.title) == normalise(&t.title)
                        && pt.artists.first().map(|a| normalise(&a.name))
                            == t.artists.first().map(|a| normalise(&a.name)));
                if same {
                    self.ingest_track(&ProviderTrackRef {
                        plugin_id: plugin.clone(),
                        track: pt,
                    })
                    .await?;
                }
            }
        }
        let t = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        self.with_overrides_track(t).await
    }

    async fn set_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: Value,
    ) -> Result<()> {
        let json = match entity_type {
            EntityType::Track => self
                .library
                .track(id)
                .await?
                .map(serde_json::to_value)
                .transpose()?,
            EntityType::Album => self
                .library
                .album(id)
                .await?
                .map(serde_json::to_value)
                .transpose()?,
            EntityType::Artist => self
                .library
                .artist(id)
                .await?
                .map(serde_json::to_value)
                .transpose()?,
            EntityType::Playlist => self
                .library
                .playlist(id)
                .await?
                .map(serde_json::to_value)
                .transpose()?,
            other => {
                return Err(SereneError::InvalidInput(format!(
                    "cannot edit {}",
                    other.as_str()
                )));
            }
        };
        let json =
            json.ok_or_else(|| SereneError::NotFound(format!("{} {id}", entity_type.as_str())))?;
        if matches!(field, "id" | "created_at" | "updated_at") || json.get(field).is_none() {
            return Err(SereneError::InvalidInput(format!(
                "{field} cannot be edited"
            )));
        }
        self.library
            .set_override(entity_type, id, field, &value)
            .await
    }

    async fn clear_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
    ) -> Result<()> {
        self.library.clear_override(entity_type, id, field).await
    }

    async fn overrides(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<MetadataOverride>> {
        self.library.overrides(entity_type, id).await
    }

    async fn provider_priority(&self) -> Result<ProviderPriority> {
        // Schema shape: an array of ids, plus an object of field -> array of ids.
        let default_order = match self.library.setting(PRIORITY_SETTING).await? {
            Some(v) => serde_json::from_value(v)?,
            None => data::DEFAULT_PROVIDER_ORDER
                .iter()
                .map(|s| s.to_string())
                .collect(),
        };
        let per_field = match self.library.setting(PRIORITY_BY_FIELD_SETTING).await? {
            Some(v) => serde_json::from_value(v)?,
            None => Default::default(),
        };
        Ok(ProviderPriority {
            default_order,
            per_field,
        })
    }

    async fn set_provider_priority(&self, priority: ProviderPriority) -> Result<()> {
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
            .await
    }

    async fn related_tracks(&self, id: &SereneId, limit: u32) -> Result<Vec<Track>> {
        let t = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        let mut out = Vec::new();
        let mut seen = HashSet::from([t.id.clone()]);
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::Related)
            .await?
        {
            let q = RelatedQuery {
                seed_type: RelatedSeedType::Track,
                id: self
                    .link_ref(EntityType::Track, &t.id, &plugin)
                    .await?
                    .unwrap_or_default(),
                title: Some(t.title.clone()),
                artist: t.artists.first().map(|a| a.name.clone()),
                limit: Some(limit),
            };
            let Some(r) = self.call_related(&plugin, &q).await else {
                continue;
            };
            for pt in r.tracks {
                let tr = self
                    .ingest_track(&ProviderTrackRef {
                        plugin_id: plugin.clone(),
                        track: pt,
                    })
                    .await?;
                if !self.library.is_track_hidden(&tr.id).await? && seen.insert(tr.id.clone()) {
                    out.push(tr);
                }
            }
            if out.len() >= limit as usize {
                break;
            }
        }
        out.truncate(limit as usize);
        Ok(out)
    }

    async fn similar_artists(&self, id: &SereneId, limit: u32) -> Result<Vec<Artist>> {
        let a = self
            .library
            .artist(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("artist {id}")))?;
        let mut out = Vec::new();
        let mut seen = HashSet::from([a.id.clone()]);
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::Related)
            .await?
        {
            let q = RelatedQuery {
                seed_type: RelatedSeedType::Artist,
                id: self
                    .link_ref(EntityType::Artist, &a.id, &plugin)
                    .await?
                    .unwrap_or_default(),
                title: None,
                artist: Some(a.name.clone()),
                limit: Some(limit),
            };
            let Some(r) = self.call_related(&plugin, &q).await else {
                continue;
            };
            for ar in r.artists {
                let x = self.ingest_artist_ref(&plugin, &ar).await?;
                if seen.insert(x.id.clone()) {
                    out.push(x);
                }
            }
        }
        out.truncate(limit as usize);
        Ok(out)
    }

    async fn new_releases(&self, artist_ids: &[SereneId], since: &str) -> Result<Vec<Album>> {
        let mut refs = Vec::new();
        for id in artist_ids {
            if let Some(a) = self.library.artist(id).await? {
                refs.push(ProviderArtistRef {
                    id: None,
                    name: a.name,
                    mbid: a.mbid,
                });
            }
        }
        if refs.is_empty() {
            return Ok(vec![]);
        }
        let mut out: Vec<Album> = Vec::new();
        let mut seen = HashSet::new();
        let rt = self.sources.runtime();
        let q = NewReleasesQuery {
            artists: refs,
            since: since.into(),
            limit: Some(50),
        };
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::NewReleases)
            .await?
        {
            let started = std::time::Instant::now();
            let res = rt.new_releases(&plugin, &q).await;
            self.record(
                &plugin,
                PluginFunction::NewReleases,
                started,
                res.as_ref().map(|_| ()).map_err(|e| e.to_string()),
            )
            .await;
            for pa in res.unwrap_or_default() {
                let al = self.ingest_album(&plugin, &pa).await?;
                if seen.insert(al.id.clone()) {
                    out.push(al);
                }
            }
        }
        for id in artist_ids {
            for al in self.library.artist_albums(id).await? {
                if al.release_date.as_deref().unwrap_or("") >= since && seen.insert(al.id.clone()) {
                    out.push(al);
                }
            }
        }
        out.sort_by(|a, b| b.release_date.cmp(&a.release_date));
        Ok(out)
    }
}

// ---------------------------------------------------------------------------
// FakeMatcher
// ---------------------------------------------------------------------------

/// Score a provider song against a catalog song (pure). Same ISRC → 1.0;
/// otherwise 0.5 × title + 0.3 × artist + 0.2 × length (word-set similarity;
/// length 1.0 within 3 s, 0.5 within 10 s or unknown, else 0), × 0.6 when both
/// have different ISRCs.
pub fn score_candidate(track: &Track, c: &ProviderTrack) -> f32 {
    if let (Some(a), Some(b)) = (&track.isrc, &c.isrc) {
        if a.eq_ignore_ascii_case(b) {
            return 1.0;
        }
    }
    let title = word_similarity(&track.title, &c.title);
    let main = track
        .artists
        .first()
        .map(|a| a.name.clone())
        .unwrap_or_else(|| track.artist_display.clone());
    let artist = c
        .artists
        .iter()
        .map(|a| word_similarity(&main, &a.name))
        .fold(0.0f32, f32::max);
    let dur = match (track.duration_ms, c.duration_ms) {
        (Some(a), Some(b)) if a.abs_diff(b) <= 3000 => 1.0,
        (Some(a), Some(b)) if a.abs_diff(b) <= 10_000 => 0.5,
        (Some(_), Some(_)) => 0.0,
        _ => 0.5,
    };
    let mut s = 0.5 * title + 0.3 * artist + 0.2 * dur;
    if track.isrc.is_some() && c.isrc.is_some() {
        s *= 0.6;
    }
    s.clamp(0.0, 1.0)
}

/// Lowest score ever auto-picked.
pub const MIN_AUTO_SCORE: f32 = 0.5;

/// Matcher over the store, the sources and the catalog. Resolves a finished
/// download (from [`DeviceStore`]) or local file first, then the saved pick,
/// then candidates ≥ 0.5 in source order. Imports pick the importer whose
/// manifest `domains` contain the link's host (the fake can't run JS regexes),
/// or whose `importUrlPatterns` start with the link's scheme (`spotify:`).
pub struct FakeMatcher {
    library: Arc<dyn LibraryStore>,
    devices: Arc<dyn DeviceStore>,
    sources: Arc<dyn SourceManager>,
    catalog: Arc<dyn Catalog>,
}

impl FakeMatcher {
    /// A matcher. Takes [`DeviceStore`] rather than `Downloads` to avoid a
    /// construction cycle (downloads resolve through the matcher).
    pub fn new(
        library: Arc<dyn LibraryStore>,
        devices: Arc<dyn DeviceStore>,
        sources: Arc<dyn SourceManager>,
        catalog: Arc<dyn Catalog>,
    ) -> Self {
        FakeMatcher {
            library,
            devices,
            sources,
            catalog,
        }
    }

    fn remote(
        track_id: &SereneId,
        plugin: &str,
        source_ref: &str,
        s: ProviderStream,
        quality: StreamQuality,
    ) -> ResolvedStream {
        ResolvedStream {
            track_id: track_id.clone(),
            url: s.url,
            origin: StreamOrigin::Remote,
            plugin_id: plugin.into(),
            source_ref: source_ref.into(),
            format: Some(s.format),
            bitrate_kbps: s.bitrate_kbps,
            sample_rate_hz: s.sample_rate_hz,
            expires_at: s.expires_at,
            headers: s.headers,
            loudness_lufs: s.loudness_lufs,
            quality,
        }
    }

    async fn try_source(
        &self,
        track: &Track,
        plugin: &str,
        source_ref: &str,
        quality: StreamQuality,
    ) -> Option<ResolvedStream> {
        let req = StreamRequest {
            id: source_ref.into(),
            quality,
        };
        match self.sources.resolve_stream(plugin, &req).await {
            Ok(Some(s)) => Some(Self::remote(&track.id, plugin, source_ref, s, quality)),
            _ => None,
        }
    }

    fn importer_matches(m: &PluginManifest, url: &str) -> bool {
        if let Some(rest) = url.split_once("://").map(|x| x.1) {
            let host = rest.split(['/', '?', '#']).next().unwrap_or("");
            m.domains.iter().any(|d| d == host)
        } else {
            let scheme = url.split(':').next().unwrap_or("");
            !scheme.is_empty()
                && m.import_url_patterns
                    .iter()
                    .any(|p| p.starts_with(&format!("^{scheme}:")))
        }
    }
}

#[async_trait]
impl Matcher for FakeMatcher {
    async fn candidates(&self, track: &Track) -> Result<Vec<StreamCandidate>> {
        let order = self.sources.source_order().await?;
        let names: std::collections::HashMap<String, String> = self
            .sources
            .runtime()
            .loaded()
            .into_iter()
            .map(|m| (m.id, m.name))
            .collect();
        let pick = self.library.stream_pick(&track.id).await?;
        let q = ProviderSearchQuery {
            title: Some(track.title.clone()),
            artist: track.artists.first().map(|a| a.name.clone()),
            album: track.album_title.clone(),
            duration_ms: track.duration_ms,
            isrc: track.isrc.clone(),
            types: vec![ProviderSearchType::Track],
            limit: Some(10),
            ..Default::default()
        };
        let mut out = Vec::new();
        for (plugin, res) in self.sources.search_all(&q, Some(order)).await? {
            let Ok(r) = res else { continue };
            for pt in r.tracks {
                let score = score_candidate(track, &pt);
                let name = names
                    .get(&plugin)
                    .cloned()
                    .unwrap_or_else(|| plugin.clone());
                let label = match pt.duration_ms {
                    Some(d) => format!("{} ({}) · {name}", pt.title, mmss(d)),
                    None => format!("{} · {name}", pt.title),
                };
                let picked = pick
                    .as_ref()
                    .is_some_and(|(p, r, _)| p == &plugin && r == &pt.id);
                out.push(StreamCandidate {
                    track_id: track.id.clone(),
                    plugin_id: plugin.clone(),
                    source_ref: pt.id.clone(),
                    title: pt.title.clone(),
                    artist_display: pt
                        .artists
                        .iter()
                        .map(|a| a.name.clone())
                        .collect::<Vec<_>>()
                        .join(", "),
                    album_title: pt.album.as_ref().map(|a| a.title.clone()),
                    duration_ms: pt.duration_ms,
                    score,
                    label,
                    picked,
                });
            }
        }
        out.sort_by(|a, b| b.score.total_cmp(&a.score));
        Ok(out)
    }

    async fn resolve(&self, track: &Track, quality: StreamQuality) -> Result<ResolvedStream> {
        if let Some(d) = self.devices.download(&track.id).await? {
            if let (DownloadStatus::Done, Some(path)) = (d.status, d.file_path.clone()) {
                return Ok(ResolvedStream {
                    track_id: track.id.clone(),
                    url: format!("file://{path}"),
                    origin: StreamOrigin::Downloaded,
                    plugin_id: d
                        .plugin_id
                        .clone()
                        .unwrap_or_else(|| LOCAL_PLUGIN_ID.into()),
                    source_ref: d.source_ref.clone().unwrap_or(path),
                    format: d.format,
                    bitrate_kbps: d.bitrate_kbps,
                    sample_rate_hz: None,
                    expires_at: None,
                    headers: Default::default(),
                    loudness_lufs: track.loudness_lufs,
                    quality,
                });
            }
        }
        if let Some(f) = self.devices.local_file_for_track(&track.id).await? {
            return Ok(ResolvedStream {
                track_id: track.id.clone(),
                url: format!("file://{}", f.path),
                origin: StreamOrigin::LocalFile,
                plugin_id: LOCAL_PLUGIN_ID.into(),
                source_ref: f.path,
                format: None,
                bitrate_kbps: None,
                sample_rate_hz: None,
                expires_at: None,
                headers: Default::default(),
                loudness_lufs: track.loudness_lufs,
                quality,
            });
        }
        let pick = self.library.stream_pick(&track.id).await?;
        if let Some((plugin, r, _)) = &pick {
            if let Some(s) = self.try_source(track, plugin, r, quality).await {
                return Ok(s);
            }
        }
        for c in self.candidates(track).await? {
            if c.score < MIN_AUTO_SCORE {
                continue;
            }
            if pick
                .as_ref()
                .is_some_and(|(p, r, _)| p == &c.plugin_id && r == &c.source_ref)
            {
                continue;
            }
            if let Some(s) = self
                .try_source(track, &c.plugin_id, &c.source_ref, quality)
                .await
            {
                return Ok(s);
            }
        }
        Err(SereneError::NoStream(format!(
            "{} · {}",
            track.title, track.artist_display
        )))
    }

    async fn refresh_if_expiring(
        &self,
        stream: &ResolvedStream,
        margin_ms: i64,
    ) -> Result<ResolvedStream> {
        if !stream.expires_within(now_ms(), margin_ms) {
            return Ok(stream.clone());
        }
        let req = StreamRequest {
            id: stream.source_ref.clone(),
            quality: stream.quality,
        };
        if let Ok(Some(s)) = self.sources.resolve_stream(&stream.plugin_id, &req).await {
            return Ok(Self::remote(
                &stream.track_id,
                &stream.plugin_id,
                &stream.source_ref,
                s,
                stream.quality,
            ));
        }
        let track = self
            .library
            .track(&stream.track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {}", stream.track_id)))?;
        self.resolve(&track, stream.quality).await
    }

    async fn pick(&self, c: &StreamCandidate) -> Result<()> {
        self.library
            .set_stream_pick(&c.track_id, &c.plugin_id, &c.source_ref, Some(&c.label))
            .await
    }

    async fn clear_pick(&self, track_id: &SereneId) -> Result<()> {
        self.library.clear_stream_pick(track_id).await
    }

    fn score(&self, track: &Track, candidate: &ProviderTrack) -> f32 {
        score_candidate(track, candidate)
    }

    async fn match_imported(&self, item: &ImportedTrack) -> Result<Option<(Track, f32)>> {
        if let Some(isrc) = &item.isrc {
            if let Some(t) = self
                .library
                .find_track_by_isrc(isrc)
                .await?
                .into_iter()
                .next()
            {
                return Ok(Some((t, 1.0)));
            }
        }
        if let Some(m) = &item.mbid {
            if let Some(t) = self.library.find_track_by_mbid(m).await? {
                return Ok(Some((t, 1.0)));
            }
        }
        let pt = ProviderTrack {
            id: item.source_id.clone().unwrap_or_default(),
            title: item.title.clone(),
            artists: item
                .artists
                .iter()
                .map(|a| ProviderArtistRef {
                    id: None,
                    name: a.clone(),
                    mbid: None,
                })
                .collect(),
            duration_ms: item.duration_ms,
            isrc: item.isrc.clone(),
            ..Default::default()
        };
        let mut pool = self.library.search(&item.title, 20).await?.tracks;
        let text = format!(
            "{} {}",
            item.title,
            item.artists.first().cloned().unwrap_or_default()
        );
        if let Ok(r) = self.catalog.search(&text, &[SearchKind::Track], 10).await {
            pool.extend(r.tracks);
        }
        let best = pool
            .into_iter()
            .map(|t| {
                let s = score_candidate(&t, &pt);
                (t, s)
            })
            .max_by(|a, b| a.1.total_cmp(&b.1));
        Ok(best.filter(|(_, s)| *s >= MIN_AUTO_SCORE))
    }

    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(ImportProgress) + Send + Sync>>,
    ) -> Result<ImportReport> {
        let rt = self.sources.runtime();
        let manifests: std::collections::HashMap<String, PluginManifest> =
            rt.loaded().into_iter().map(|m| (m.id.clone(), m)).collect();
        let importer = self
            .sources
            .plugins_providing(PluginFunction::ImportPlaylist)
            .await?
            .into_iter()
            .find(|p| {
                manifests
                    .get(p)
                    .is_some_and(|m| Self::importer_matches(m, url))
            })
            .ok_or_else(|| SereneError::InvalidInput("no importer can read this link".into()))?;
        let started = std::time::Instant::now();
        let res = rt.import_playlist(&importer, url).await;
        let _ = self
            .sources
            .record_call(CallOutcome {
                plugin_id: importer.clone(),
                function: PluginFunction::ImportPlaylist,
                ok: res.is_ok(),
                timed_out: false,
                duration_ms: started.elapsed().as_millis() as u32,
                error: res.as_ref().err().map(|e| e.to_string()),
                at: now_ms(),
            })
            .await;
        let imported = res?;
        let total = imported.tracks.len() as u32;
        let playlist = self.library.create_playlist(&imported.title, None).await?;
        if imported.description.is_some() {
            let patch = PlaylistPatch {
                description: Some(imported.description.clone()),
                ..Default::default()
            };
            self.library.update_playlist(&playlist.id, &patch).await?;
        }
        let mut matched_ids = Vec::new();
        let mut report = ImportReport {
            playlist_id: Some(playlist.id.clone()),
            source_url: url.into(),
            title: imported.title.clone(),
            total,
            warnings: imported.warnings.clone(),
            complete: imported.complete,
            ..Default::default()
        };
        for (i, it) in imported.tracks.iter().enumerate() {
            let miss = |reason: &str| ImportMiss {
                position: it.position,
                title: it.title.clone(),
                artists: it.artists.clone(),
                reason: reason.into(),
            };
            match self.match_imported(it).await? {
                Some((t, conf)) => {
                    if conf < 0.8 {
                        report.uncertain.push(miss(&format!(
                            "matched \"{}\" with low confidence",
                            t.title
                        )));
                    }
                    matched_ids.push(t.id);
                }
                None => report.not_found.push(miss("no match found")),
            }
            if let Some(cb) = &progress {
                cb(ImportProgress {
                    done: i as u32 + 1,
                    total,
                    current_title: Some(it.title.clone()),
                });
            }
        }
        report.matched = matched_ids.len() as u32;
        if !matched_ids.is_empty() {
            self.library
                .add_to_playlist(&playlist.id, &matched_ids, InsertAt::End)
                .await?;
        }
        self.library
            .set_import_report(&playlist.id, &report)
            .await?;
        Ok(report)
    }
}
