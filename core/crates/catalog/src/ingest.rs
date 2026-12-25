//! Linking and ingest: find the Serene entry a provider item belongs to (or
//! create one), record the link and the raw provider data, merge.
//!
//! The `*_inner` functions never take `ingest_lock`; the public trait methods
//! and the search code take it once around the whole call.

use crate::linking::*;
use crate::normalise::*;
use crate::service::CatalogService;
use serde::Serialize;
use serene_types::*;
use std::collections::HashSet;

/// An existing entry a provider item was matched to.
pub(crate) struct Found<T> {
    pub entity: T,
    pub method: MatchMethod,
    pub confidence: f32,
    /// true when the (plugin, provider id) link already existed.
    pub via_link: bool,
}

fn strip_album(a: &ProviderAlbum) -> ProviderAlbum {
    ProviderAlbum {
        tracks: None,
        ..a.clone()
    }
}

fn strip_artist(a: &ProviderArtist) -> ProviderArtist {
    ProviderArtist {
        top_tracks: None,
        albums: None,
        similar: None,
        ..a.clone()
    }
}

impl CatalogService {
    // --- small store helpers ---------------------------------------------

    pub(crate) async fn store_link(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        id: &SereneId,
        method: MatchMethod,
        confidence: f32,
    ) -> Result<()> {
        if provider_ref.trim().is_empty() {
            return Ok(());
        }
        self.library
            .link_provider(&ProviderLink {
                entity_type,
                plugin_id: plugin_id.into(),
                provider_ref: provider_ref.into(),
                entity_id: id.clone(),
                match_method: method,
                confidence: confidence.clamp(0.0, 1.0),
            })
            .await
    }

    async fn store_data<T: Serialize>(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        item: &T,
        only_if_absent: bool,
    ) -> Result<()> {
        if provider_ref.trim().is_empty() {
            return Ok(());
        }
        if only_if_absent
            && self
                .library
                .provider_data(entity_type, plugin_id, provider_ref)
                .await?
                .is_some()
        {
            return Ok(());
        }
        self.library
            .put_provider_data(
                entity_type,
                plugin_id,
                provider_ref,
                &serde_json::to_value(item)?,
            )
            .await
    }

    async fn linked(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<SereneId>> {
        if provider_ref.trim().is_empty() {
            return Ok(None);
        }
        self.library
            .find_by_provider(entity_type, plugin_id, provider_ref)
            .await
    }

    // --- artists ----------------------------------------------------------

    async fn find_artist(
        &self,
        plugin_id: &str,
        a: &ProviderArtist,
    ) -> Result<Option<Found<Artist>>> {
        if let Some(id) = self.linked(EntityType::Artist, plugin_id, &a.id).await? {
            if let Some(entity) = self.library.artist(&id).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Manual,
                    confidence: 1.0,
                    via_link: true,
                }));
            }
        }
        let mbid = a.mbid.as_deref().and_then(normalise_mbid);
        if let Some(m) = &mbid {
            if let Some(entity) = self.library.find_artist_by_mbid(m).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Mbid,
                    confidence: CONF_ID,
                    via_link: false,
                }));
            }
        }
        for entity in self.library.find_artist_by_name(&a.name).await? {
            // Same name but two different MusicBrainz ids: different people.
            let theirs = entity.mbid.as_deref().and_then(normalise_mbid);
            if mbid.is_some() && theirs.is_some() && mbid != theirs {
                continue;
            }
            return Ok(Some(Found {
                entity,
                method: MatchMethod::Fuzzy,
                confidence: CONF_ARTIST_NAME,
                via_link: false,
            }));
        }
        Ok(None)
    }

    pub(crate) async fn ingest_artist_inner(
        &self,
        plugin_id: &str,
        a: &ProviderArtist,
        thin: bool,
    ) -> Result<Artist> {
        if non_empty(&a.name).is_none() {
            return Err(SereneError::InvalidInput("artist has no name".into()));
        }
        let item = strip_artist(a);
        let prio = self.current_priority().await?;
        match self.find_artist(plugin_id, a).await? {
            Some(f) => {
                let id = f.entity.id.clone();
                if !f.via_link {
                    self.store_link(
                        EntityType::Artist,
                        plugin_id,
                        &a.id,
                        &id,
                        f.method,
                        f.confidence,
                    )
                    .await?;
                }
                self.store_data(EntityType::Artist, plugin_id, &a.id, &item, thin)
                    .await?;
                let mut data = self
                    .provider_items::<ProviderArtist>(EntityType::Artist, &id)
                    .await?;
                if a.id.trim().is_empty() {
                    data.push((plugin_id.to_string(), item));
                }
                self.finish_artist(f.entity, &data, false, &prio).await
            }
            None => {
                let now = now_ms();
                let base = Artist {
                    id: SereneId::new(),
                    name: a.name.trim().to_string(),
                    created_at: now,
                    updated_at: now,
                    ..Default::default()
                };
                let data = vec![(plugin_id.to_string(), item.clone())];
                let out = self.finish_artist(base, &data, true, &prio).await?;
                let method = if a.mbid.as_deref().and_then(normalise_mbid).is_some() {
                    MatchMethod::Mbid
                } else {
                    MatchMethod::Fuzzy
                };
                self.store_link(EntityType::Artist, plugin_id, &a.id, &out.id, method, 1.0)
                    .await?;
                self.store_data(EntityType::Artist, plugin_id, &a.id, &item, false)
                    .await?;
                Ok(out)
            }
        }
    }

    pub(crate) async fn ingest_artist_ref_inner(
        &self,
        plugin_id: &str,
        r: &ProviderArtistRef,
    ) -> Result<Artist> {
        let pa = ProviderArtist {
            id: r.id.clone().unwrap_or_default(),
            name: r.name.clone(),
            mbid: r.mbid.clone(),
            ..Default::default()
        };
        self.ingest_artist_inner(plugin_id, &pa, true).await
    }

    async fn artist_credits(
        &self,
        plugin_id: &str,
        refs: &[ProviderArtistRef],
        title: &str,
    ) -> Result<Vec<ArtistCredit>> {
        let feat = format!(" {} ", featured_text(title));
        let mut out: Vec<ArtistCredit> = Vec::new();
        let mut seen = HashSet::new();
        for (i, r) in refs.iter().enumerate() {
            if non_empty(&r.name).is_none() {
                continue;
            }
            let a = self.ingest_artist_ref_inner(plugin_id, r).await?;
            if !seen.insert(a.id.clone()) {
                continue;
            }
            let featured = i > 0 && feat.contains(&format!(" {} ", normalise(&a.name)));
            out.push(ArtistCredit {
                artist_id: a.id,
                name: a.name,
                featured,
            });
        }
        Ok(out)
    }

    /// Device setting: split "(feat. X)" out of titles into artist credits.
    pub const SPLIT_FEAT_SETTING: &'static str = "split_feat_artists";

    async fn split_feat_enabled(&self) -> bool {
        match self.library.device_setting(Self::SPLIT_FEAT_SETTING).await {
            Ok(Some(v)) => v.as_bool().unwrap_or(true),
            _ => true,
        }
    }

    /// "Song (feat. X)" becomes title "Song" with X added as a featured
    /// artist. Running it again changes nothing (the title no longer has a
    /// "feat." part and X is already credited). Off with the device setting
    /// `split_feat_artists` = false.
    pub(crate) async fn split_feat(&self, m: &mut Track, plugin_id: &str) {
        let Some((clean, names)) = split_feat_title(&m.title) else {
            return;
        };
        if !self.split_feat_enabled().await {
            return;
        }
        let mut credits = m.artists.clone();
        let mut known: HashSet<String> = credits.iter().map(|c| normalise(&c.name)).collect();
        for name in names {
            if !known.insert(normalise(&name)) {
                continue;
            }
            let r = ProviderArtistRef {
                id: None,
                name: name.clone(),
                mbid: None,
            };
            match self.ingest_artist_ref_inner(plugin_id, &r).await {
                Ok(a) => {
                    if credits.iter().all(|c| c.artist_id != a.id) {
                        credits.push(ArtistCredit {
                            artist_id: a.id,
                            name: a.name,
                            featured: true,
                        });
                    }
                }
                Err(e) => tracing::warn!("featured artist {name} not stored: {e}"),
            }
        }
        m.title = clean;
        m.artist_display =
            display_names(&credits.iter().map(|c| c.name.clone()).collect::<Vec<_>>());
        m.artists = credits;
    }

    // --- albums -----------------------------------------------------------

    async fn find_album(
        &self,
        plugin_id: &str,
        a: &ProviderAlbum,
        credited: &[ProviderArtistRef],
    ) -> Result<Option<Found<Album>>> {
        if let Some(id) = self.linked(EntityType::Album, plugin_id, &a.id).await? {
            if let Some(entity) = self.library.album(&id).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Manual,
                    confidence: 1.0,
                    via_link: true,
                }));
            }
        }
        if let Some(u) = a.upc.as_deref().and_then(normalise_upc) {
            if let Some(entity) = self.library.find_album_by_upc(&u).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Upc,
                    confidence: CONF_ID,
                    via_link: false,
                }));
            }
        }
        if let Some(m) = a.mbid.as_deref().and_then(normalise_mbid) {
            if let Some(entity) = self.library.find_album_by_mbid(&m).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Mbid,
                    confidence: CONF_ID,
                    via_link: false,
                }));
            }
        }
        let facts = AlbumFacts::of_provider_credited(a, credited);
        if facts.artist.is_empty() && facts.title.base.is_empty() {
            return Ok(None);
        }
        // Candidates by title + artist, and by title alone: the stored row may
        // carry a different credit for the same album ("A & B" against "A"),
        // which the first search would miss.
        let mut cands = self
            .library
            .search(&format!("{} {}", facts.title.query, facts.artist), 50)
            .await?
            .albums;
        for c in self.library.search(&facts.title.query, 50).await?.albums {
            if !cands.iter().any(|x| x.id == c.id) {
                cands.push(c);
            }
        }
        let best = cands
            .into_iter()
            .filter_map(|c| fuzzy_album_score(&facts, &AlbumFacts::of_album(&c)).map(|s| (s, c)))
            .max_by(|x, y| x.0.total_cmp(&y.0));
        Ok(best.map(|(s, entity)| Found {
            entity,
            method: MatchMethod::Fuzzy,
            confidence: s,
            via_link: false,
        }))
    }

    /// `thin` = built from a track's album reference: it never overwrites
    /// fuller album data this plugin already gave, and its tracks are not walked.
    pub(crate) async fn ingest_album_inner(
        &self,
        plugin_id: &str,
        a: &ProviderAlbum,
        thin: bool,
    ) -> Result<Album> {
        self.ingest_album_credited(plugin_id, a, thin, &[]).await
    }

    /// [`ingest_album_inner`](Self::ingest_album_inner) with more artists to
    /// match the album on (not stored): a song names its album but not the
    /// album's own artist, so every artist of the song may be the one.
    pub(crate) async fn ingest_album_credited(
        &self,
        plugin_id: &str,
        a: &ProviderAlbum,
        thin: bool,
        credited: &[ProviderArtistRef],
    ) -> Result<Album> {
        if non_empty(&a.title).is_none() {
            return Err(SereneError::InvalidInput("album has no title".into()));
        }
        let item = strip_album(a);
        let prio = self.current_priority().await?;
        let album = match self.find_album(plugin_id, a, credited).await? {
            Some(f) => {
                let id = f.entity.id.clone();
                if !f.via_link {
                    self.store_link(
                        EntityType::Album,
                        plugin_id,
                        &a.id,
                        &id,
                        f.method,
                        f.confidence,
                    )
                    .await?;
                }
                self.store_data(EntityType::Album, plugin_id, &a.id, &item, thin)
                    .await?;
                let mut data = self
                    .provider_items::<ProviderAlbum>(EntityType::Album, &id)
                    .await?;
                if a.id.trim().is_empty() {
                    data.push((plugin_id.to_string(), item));
                }
                self.finish_album(f.entity, &data, false, &prio).await?
            }
            None => {
                let artists = self.artist_credits(plugin_id, &a.artists, &a.title).await?;
                let now = now_ms();
                let base = Album {
                    id: SereneId::new(),
                    title: a.title.trim().to_string(),
                    artist_display: display_names(
                        &artists.iter().map(|c| c.name.clone()).collect::<Vec<_>>(),
                    ),
                    artists,
                    created_at: now,
                    updated_at: now,
                    ..Default::default()
                };
                let data = vec![(plugin_id.to_string(), item.clone())];
                let out = self.finish_album(base, &data, true, &prio).await?;
                let method = if a.upc.as_deref().and_then(normalise_upc).is_some() {
                    MatchMethod::Upc
                } else if a.mbid.as_deref().and_then(normalise_mbid).is_some() {
                    MatchMethod::Mbid
                } else {
                    MatchMethod::Fuzzy
                };
                self.store_link(EntityType::Album, plugin_id, &a.id, &out.id, method, 1.0)
                    .await?;
                self.store_data(EntityType::Album, plugin_id, &a.id, &item, false)
                    .await?;
                out
            }
        };
        if !thin {
            for t in a.tracks.iter().flatten() {
                let mut t = t.clone();
                if t.album.is_none() {
                    t.album = Some(ProviderAlbumRef {
                        id: Some(a.id.clone()).filter(|i| !i.is_empty()),
                        title: a.title.clone(),
                        mbid: a.mbid.clone(),
                        upc: a.upc.clone(),
                        artwork: a.artwork.clone(),
                    });
                }
                if t.artists.is_empty() {
                    t.artists = a.artists.clone();
                }
                match Box::pin(self.ingest_track_inner(plugin_id, &t, None)).await {
                    Ok(tr) => self.claim_for_album(&album, tr).await,
                    Err(e) => {
                        tracing::warn!(plugin = plugin_id, track = %t.id, "skipping album track: {e}");
                    }
                }
            }
        }
        Ok(album)
    }

    /// A song an edition lists belongs on that edition's album. A song found
    /// already stored keeps the album it was first put on, which can be a
    /// second row for the same album (another edition's id, a source's copy):
    /// then it moves here, so the album shows every song its edition lists.
    /// A song on a different album (a single, a compilation) stays there.
    async fn claim_for_album(&self, album: &Album, mut tr: Track) {
        if tr.album_id.as_ref() == Some(&album.id) {
            return;
        }
        if let Some(other) = tr.album_id.clone() {
            let Ok(Some(row)) = self.library.album(&other).await else {
                return;
            };
            let (a, b) = (AlbumFacts::of_album(album), AlbumFacts::of_album(&row));
            let same_title = a.title.base == b.title.base
                && (a.title.version == b.title.version
                    || edition_only_difference(&a.title, &b.title));
            if !(same_title && albums_share_artist(&a, &b)) {
                return;
            }
        }
        tr.album_id = Some(album.id.clone());
        tr.album_title = Some(album.title.clone());
        if let Err(e) = self.library.upsert_track(&tr).await {
            tracing::warn!(track = %tr.id, "song not put on its edition's album: {e}");
        }
    }

    // --- tracks -----------------------------------------------------------

    async fn find_track(&self, plugin_id: &str, t: &ProviderTrack) -> Result<Option<Found<Track>>> {
        // 1. an existing provider link
        if let Some(id) = self.linked(EntityType::Track, plugin_id, &t.id).await? {
            if let Some(entity) = self.library.track(&id).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Manual,
                    confidence: 1.0,
                    via_link: true,
                }));
            }
        }
        let facts = TrackFacts::of_provider(t);
        // 2. ISRC
        if let Some(isrc) = t.isrc.as_deref().and_then(normalise_isrc) {
            let mut cands = self.library.find_track_by_isrc(&isrc).await?;
            if !cands.is_empty() {
                let best = cands
                    .iter()
                    .enumerate()
                    .map(|(i, c)| {
                        let sim = title_similarity(&facts.title, &TrackFacts::of_track(c).title)
                            .unwrap_or(0.0);
                        (i, sim)
                    })
                    .max_by(|a, b| a.1.total_cmp(&b.1).then(b.0.cmp(&a.0)))
                    .map(|(i, _)| i)
                    .unwrap_or(0);
                return Ok(Some(Found {
                    entity: cands.swap_remove(best),
                    method: MatchMethod::Isrc,
                    confidence: CONF_ISRC,
                    via_link: false,
                }));
            }
        }
        // 3. recording MBID
        if let Some(m) = t.mbid.as_deref().and_then(normalise_mbid) {
            if let Some(entity) = self.library.find_track_by_mbid(&m).await? {
                return Ok(Some(Found {
                    entity,
                    method: MatchMethod::Mbid,
                    confidence: CONF_ID,
                    via_link: false,
                }));
            }
        }
        // 4. title + main artist + length
        if facts.artist.is_empty() || facts.title.base.is_empty() {
            return Ok(None);
        }
        let mut cands = self
            .library
            .search(&format!("{} {}", facts.title.query, facts.artist), 50)
            .await?
            .tracks;
        if cands.is_empty() {
            cands = self.library.search(&facts.title.query, 50).await?.tracks;
        }
        let best = cands
            .into_iter()
            .filter_map(|c| fuzzy_track_score(&facts, &TrackFacts::of_track(&c)).map(|s| (s, c)))
            .max_by(|x, y| x.0.total_cmp(&y.0));
        Ok(best.map(|(s, entity)| Found {
            entity,
            method: MatchMethod::Fuzzy,
            confidence: s,
            via_link: false,
        }))
    }

    /// Ingest one provider track. `forced` puts it on a known song (used by
    /// enrich) instead of looking one up.
    pub(crate) async fn ingest_track_inner(
        &self,
        plugin_id: &str,
        t: &ProviderTrack,
        forced: Option<&SereneId>,
    ) -> Result<Track> {
        if non_empty(&t.title).is_none() {
            return Err(SereneError::InvalidInput("track has no title".into()));
        }
        let prio = self.current_priority().await?;
        let found = match forced {
            Some(id) => match self.library.track(id).await? {
                Some(entity) => {
                    let via_link = self
                        .linked(EntityType::Track, plugin_id, &t.id)
                        .await?
                        .is_some_and(|l| l == entity.id);
                    let (method, confidence) = classify_track(&entity, t);
                    Some(Found {
                        entity,
                        method,
                        confidence,
                        via_link,
                    })
                }
                None => return Err(SereneError::NotFound(format!("track {id}"))),
            },
            None => self.find_track(plugin_id, t).await?,
        };
        // Album first (its id goes on the song); artists only for a new song.
        let album = match &t.album {
            Some(ar) if non_empty(&ar.title).is_some() => {
                let pa = ProviderAlbum {
                    id: ar.id.clone().unwrap_or_default(),
                    title: ar.title.clone(),
                    artists: t.artists.iter().take(1).cloned().collect(),
                    release_date: t.release_date.clone(),
                    artwork: ar.artwork.clone(),
                    mbid: ar.mbid.clone(),
                    upc: ar.upc.clone(),
                    ..Default::default()
                };
                match self
                    .ingest_album_credited(plugin_id, &pa, true, &t.artists)
                    .await
                {
                    Ok(a) => Some(a),
                    Err(e) => {
                        tracing::warn!(plugin = plugin_id, "album of track not stored: {e}");
                        None
                    }
                }
            }
            _ => None,
        };
        let item = t.clone();
        match found {
            Some(f) => {
                let mut base = f.entity;
                let id = base.id.clone();
                // A song already on another release's row (its single, a
                // compilation) keeps the numbers it has there.
                let own_numbers = match (&base.album_id, &album) {
                    (Some(on), Some(a)) if *on != a.id => {
                        Some((base.track_number, base.disc_number))
                    }
                    _ => None,
                };
                if base.album_id.is_none() {
                    base.album_id = album.map(|a| a.id);
                }
                // An imported name knows only its main artist: the rest is added.
                if base.artists.len() == 1
                    && t.artists.len() > 1
                    && normalise(&base.artists[0].name) == normalise(&t.artists[0].name)
                {
                    let main = base.artists[0].clone();
                    let mut all = self.artist_credits(plugin_id, &t.artists, &t.title).await?;
                    all[0] = main;
                    base.artist_display =
                        display_names(&all.iter().map(|c| c.name.clone()).collect::<Vec<_>>());
                    base.artists = all;
                }
                if !f.via_link {
                    self.store_link(
                        EntityType::Track,
                        plugin_id,
                        &t.id,
                        &id,
                        f.method,
                        f.confidence,
                    )
                    .await?;
                }
                self.store_data(EntityType::Track, plugin_id, &t.id, &item, false)
                    .await?;
                let mut data = self
                    .provider_items::<ProviderTrack>(EntityType::Track, &id)
                    .await?;
                if t.id.trim().is_empty() {
                    data.push((plugin_id.to_string(), item));
                }
                let mut out = self.finish_track(base, &data, false, &prio).await?;
                if let Some((n, d)) = own_numbers {
                    if out.track_number != n || out.disc_number != d {
                        out.track_number = n;
                        out.disc_number = d;
                        self.library.upsert_track(&out).await?;
                    }
                }
                Ok(out)
            }
            None => {
                let artists = self.artist_credits(plugin_id, &t.artists, &t.title).await?;
                let now = now_ms();
                let base = Track {
                    id: SereneId::new(),
                    title: t.title.trim().to_string(),
                    artist_display: display_names(
                        &artists.iter().map(|c| c.name.clone()).collect::<Vec<_>>(),
                    ),
                    artists,
                    album_id: album.map(|a| a.id),
                    created_at: now,
                    updated_at: now,
                    ..Default::default()
                };
                let data = vec![(plugin_id.to_string(), item.clone())];
                let out = self.finish_track(base, &data, true, &prio).await?;
                let method = if t.isrc.as_deref().and_then(normalise_isrc).is_some() {
                    MatchMethod::Isrc
                } else if t.mbid.as_deref().and_then(normalise_mbid).is_some() {
                    MatchMethod::Mbid
                } else {
                    MatchMethod::Fuzzy
                };
                self.store_link(EntityType::Track, plugin_id, &t.id, &out.id, method, 1.0)
                    .await?;
                self.store_data(EntityType::Track, plugin_id, &t.id, &item, false)
                    .await?;
                Ok(out)
            }
        }
    }
}
