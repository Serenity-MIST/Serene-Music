//! Everything that calls plugins other than the combined search: album and
//! artist pages, remote playlists, enrich, related, new releases. Plugin
//! errors are logged, recorded for source health and skipped.

use crate::linking::classify_track;
use crate::merge::Ranker;
use crate::normalise::best_artwork;
use crate::service::CatalogService;
use serene_types::*;
use std::collections::HashSet;
use std::time::Instant;

fn outcome<T>(
    plugin_id: &str,
    function: PluginFunction,
    started: Instant,
    res: &Result<T>,
) -> CallOutcome {
    let (timed_out, error) = match res {
        Ok(_) => (false, None),
        Err(e) => (
            matches!(
                e,
                SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                }
            ),
            Some(e.to_string()),
        ),
    };
    CallOutcome {
        plugin_id: plugin_id.into(),
        function,
        ok: res.is_ok(),
        timed_out,
        duration_ms: started.elapsed().as_millis().min(u32::MAX as u128) as u32,
        error,
        at: now_ms(),
    }
}

impl CatalogService {
    /// Report one plugin call to source health.
    pub(crate) async fn record<T: Sync>(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        started: Instant,
        res: &Result<T>,
    ) {
        let o = outcome(plugin_id, function, started, res);
        if let Err(e) = self.sources.record_call(o).await {
            tracing::debug!("could not record call of {plugin_id}: {e}");
        }
    }

    /// Provider links of an entity, best provider first.
    async fn ranked_links(&self, et: EntityType, id: &SereneId) -> Result<Vec<ProviderLink>> {
        let prio = self.current_priority().await?;
        let r = Ranker { prio: &prio };
        let mut links = self.library.provider_links(et, id).await?;
        links.retain(|l| l.plugin_id != LOCAL_PLUGIN_ID);
        links.sort_by_key(|l| r.key("title", &l.plugin_id));
        Ok(links)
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

    /// true the first time an album/artist page is asked to fetch (and only if
    /// the stored data looks incomplete), so a page never hits the network twice.
    fn first_fetch(&self, id: &SereneId, incomplete: bool) -> bool {
        let mut st = self.st();
        if !incomplete || st.fetched.contains(id) {
            return false;
        }
        st.fetched.insert(id.clone());
        true
    }

    // --- album page -------------------------------------------------------

    pub(crate) async fn album_impl(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        let Some(row) = self.library.album(id).await? else {
            return Ok(None);
        };
        let mut album = self.load_album(row).await?;
        let mut tracks = self.library.album_tracks(&album.id).await?;
        // An album with no stored count was built from song references seen in
        // search (a partial list), so it is not known to be complete. A stored
        // count only exists after a full provider fetch, or from a provider total.
        let incomplete = tracks.is_empty()
            || album.track_count.is_none()
            || album.track_count.is_some_and(|n| (tracks.len() as u32) < n)
            || album.artwork_url.is_none();
        if self.first_fetch(&album.id, incomplete) {
            let count_was_unknown = album.track_count.is_none();
            self.fetch_album_tracks(&album.id, count_was_unknown).await;
            tracks = self.library.album_tracks(&album.id).await?;
            if let Some(row) = self.library.album(&album.id).await? {
                album = self.load_album(row).await?;
            }
            // Mark the list complete only after a full fetch got something.
            let n = tracks.len() as u32;
            if n > 0 && album.track_count.is_none_or(|c| c < n) {
                album.track_count = Some(n);
                self.library.upsert_album(&album).await?;
            }
        }
        let tracks = self.load_tracks(tracks).await?;
        Ok(Some(AlbumDetail { album, tracks }))
    }

    /// Ask the album's providers for the full list. Keeps going while the
    /// stored list is shorter than the fullest count known; with no count
    /// known yet, every linked provider is asked so the fullest edition wins.
    async fn fetch_album_tracks(&self, id: &SereneId, count_was_unknown: bool) {
        let links = match self.ranked_links(EntityType::Album, id).await {
            Ok(l) => l,
            Err(e) => {
                tracing::warn!("album links not read: {e}");
                return;
            }
        };
        let rt = self.sources.runtime();
        for l in links {
            let started = Instant::now();
            let res = rt.get_album(&l.plugin_id, &l.provider_ref).await;
            self.record(&l.plugin_id, PluginFunction::GetAlbum, started, &res)
                .await;
            match res {
                Ok(Some(pa)) => {
                    let _guard = self.ingest_lock.lock().await;
                    if let Err(e) = self.ingest_album_inner(&l.plugin_id, &pa, false).await {
                        tracing::warn!(plugin = %l.plugin_id, "album not stored: {e}");
                        continue;
                    }
                    drop(_guard);
                    if count_was_unknown {
                        continue;
                    }
                    let have = self.library.album_tracks(id).await.map_or(0, |t| t.len());
                    let want = match self.library.album(id).await {
                        Ok(Some(a)) => a.track_count.unwrap_or(0) as usize,
                        _ => 0,
                    };
                    if have > 0 && have >= want {
                        break;
                    }
                }
                Ok(None) => {}
                Err(e) => tracing::warn!(plugin = %l.plugin_id, "get_album skipped: {e}"),
            }
        }
    }

    // --- artist page ------------------------------------------------------

    pub(crate) async fn artist_impl(&self, id: &SereneId) -> Result<Option<ArtistDetail>> {
        let Some(row) = self.library.artist(id).await? else {
            return Ok(None);
        };
        let mut artist = self.load_artist(row).await?;
        let mut albums = self.library.artist_albums(&artist.id).await?;
        let mut top = self.library.artist_tracks(&artist.id, 10).await?;
        let mut fetched_top: Vec<Track> = Vec::new();
        let mut fetched_similar: Vec<Artist> = Vec::new();
        let no_photo = artist.artwork_url.is_none();
        if self.first_fetch(&artist.id, albums.is_empty() || top.is_empty() || no_photo) {
            (fetched_top, fetched_similar) = self.fetch_artist_page(&artist.id).await;
            if no_photo {
                self.fill_artist_photo(&artist).await;
            }
            albums = self.library.artist_albums(&artist.id).await?;
            top = self.library.artist_tracks(&artist.id, 10).await?;
            if let Some(row) = self.library.artist(&artist.id).await? {
                artist = self.load_artist(row).await?;
            }
        }
        let blocked = self.blocked_artists().await?;
        // Most played first, then the provider's own top tracks to fill up.
        let mut top_tracks: Vec<Track> = Vec::new();
        let mut seen = HashSet::new();
        for t in self.load_tracks(top).await?.into_iter().chain(fetched_top) {
            if top_tracks.len() >= 10 {
                break;
            }
            if seen.insert(t.id.clone()) && !self.track_is_hidden(&t, &blocked).await? {
                top_tracks.push(t);
            }
        }
        let mut albums = self.load_albums(albums).await?;
        albums.sort_by(|a, b| b.release_date.cmp(&a.release_date));
        let mut similar = self
            .similar_artists_impl(&artist.id, 10)
            .await
            .unwrap_or_default();
        let mut seen: HashSet<SereneId> = similar.iter().map(|a| a.id.clone()).collect();
        seen.insert(artist.id.clone());
        for a in fetched_similar {
            if seen.insert(a.id.clone()) && !blocked.contains(&a.id) {
                similar.push(a);
            }
        }
        similar.truncate(10);
        Ok(Some(ArtistDetail {
            artist,
            top_tracks,
            albums,
            similar,
        }))
    }

    /// Ask the artist's providers for top tracks, albums and similar artists
    /// and ingest them. Returns the top tracks (provider order) and similar
    /// artists that were found.
    async fn fetch_artist_page(&self, id: &SereneId) -> (Vec<Track>, Vec<Artist>) {
        let mut top: Vec<Track> = Vec::new();
        let mut similar: Vec<Artist> = Vec::new();
        let mut got_albums = false;
        let links = match self.ranked_links(EntityType::Artist, id).await {
            Ok(l) => l,
            Err(e) => {
                tracing::warn!("artist links not read: {e}");
                return (top, similar);
            }
        };
        let rt = self.sources.runtime();
        for l in links {
            if got_albums && !top.is_empty() {
                break;
            }
            let started = Instant::now();
            let res = rt.get_artist(&l.plugin_id, &l.provider_ref).await;
            self.record(&l.plugin_id, PluginFunction::GetArtist, started, &res)
                .await;
            let pa = match res {
                Ok(Some(pa)) => pa,
                Ok(None) => continue,
                Err(e) => {
                    tracing::warn!(plugin = %l.plugin_id, "get_artist skipped: {e}");
                    continue;
                }
            };
            let _guard = self.ingest_lock.lock().await;
            // The artist's own photo and facts (the page used to drop them).
            if let Err(e) = self.ingest_artist_inner(&l.plugin_id, &pa, false).await {
                tracing::warn!(plugin = %l.plugin_id, "artist details not stored: {e}");
            }
            if top.is_empty() {
                for t in pa.top_tracks.iter().flatten() {
                    match self.ingest_track_inner(&l.plugin_id, t, None).await {
                        Ok(x) => top.push(x),
                        Err(e) => tracing::warn!("top track skipped: {e}"),
                    }
                }
            }
            for al in pa.albums.iter().flatten() {
                match self.ingest_album_inner(&l.plugin_id, al, false).await {
                    Ok(_) => got_albums = true,
                    Err(e) => tracing::warn!("artist album skipped: {e}"),
                }
            }
            for r in pa.similar.iter().flatten() {
                if let Ok(a) = self.ingest_artist_ref_inner(&l.plugin_id, r).await {
                    similar.push(a);
                }
            }
        }
        (top, similar)
    }

    /// An artist with no photo: search the providers by name and take the
    /// photo of an exactly matching artist (Deezer has them for most).
    async fn fill_artist_photo(&self, artist: &Artist) {
        let q = ProviderSearchQuery {
            text: Some(artist.name.clone()),
            types: vec![ProviderSearchType::Artist],
            limit: Some(5),
            ..Default::default()
        };
        let results = match self.sources.search_all(&q, None).await {
            Ok(r) => r,
            Err(e) => {
                tracing::warn!("artist photo search skipped: {e}");
                return;
            }
        };
        let want = artist.name.trim().to_lowercase();
        for (plugin, res) in results {
            let Ok(res) = res else { continue };
            for pa in res.artists {
                if pa.name.trim().to_lowercase() != want || best_artwork(&pa.artwork).is_none() {
                    continue;
                }
                let _guard = self.ingest_lock.lock().await;
                if let Err(e) = self.ingest_artist_inner(&plugin, &pa, true).await {
                    tracing::warn!(plugin = %plugin, "artist photo not stored: {e}");
                }
                return;
            }
        }
    }

    // --- remote playlists -------------------------------------------------

    /// When a stored song's cover is really the picture of a playlist it came
    /// from, put the song's own album cover (or nothing) in its place and
    /// save it. None when the song is fine.
    pub(crate) async fn without_container_art(
        &self,
        tr: &Track,
        container_art: &[String],
    ) -> Option<Track> {
        let art = tr.artwork_url.as_deref()?;
        if !container_art.iter().any(|u| u == art) {
            return None;
        }
        let album_art = match &tr.album_id {
            Some(aid) => self
                .library
                .album(aid)
                .await
                .ok()
                .flatten()
                .and_then(|a| a.artwork_url)
                .filter(|u| !container_art.contains(u)),
            None => None,
        };
        let mut fixed = tr.clone();
        fixed.artwork_url = album_art;
        fixed.updated_at = now_ms();
        match self.library.upsert_track(&fixed).await {
            Ok(()) => Some(fixed),
            Err(_) => None,
        }
    }

    pub(crate) async fn remote_playlist_impl(
        &self,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<RemotePlaylist> {
        let started = Instant::now();
        let res = self
            .sources
            .runtime()
            .get_playlist(plugin_id, provider_ref)
            .await;
        self.record(plugin_id, PluginFunction::GetPlaylist, started, &res)
            .await;
        let p = res?.ok_or_else(|| {
            SereneError::NotFound(format!("playlist {provider_ref} on {plugin_id}"))
        })?;
        let blocked = self.blocked_artists().await?;
        // A source may hang the playlist's own picture on every song. That is
        // not the song's cover: leave it off, and repair rows that took it.
        let playlist_art: Vec<String> = p.artwork.iter().map(|a| a.url.clone()).collect();
        let mut tracks = Vec::new();
        for t in p.tracks.iter().flatten() {
            let mut t = t.clone();
            if !playlist_art.is_empty()
                && !t.artwork.is_empty()
                && t.artwork.iter().all(|a| playlist_art.contains(&a.url))
            {
                t.artwork.clear();
            }
            let tr = {
                let _guard = self.ingest_lock.lock().await;
                self.ingest_track_inner(plugin_id, &t, None).await
            };
            match tr {
                Ok(mut tr) => {
                    if let Some(fixed) = self.without_container_art(&tr, &playlist_art).await {
                        tr = fixed;
                    }
                    if !self.track_is_hidden(&tr, &blocked).await? {
                        tracks.push(tr);
                    }
                }
                Err(e) => tracing::warn!(plugin = plugin_id, "playlist track skipped: {e}"),
            }
        }
        Ok(RemotePlaylist {
            plugin_id: plugin_id.into(),
            provider_ref: p.id,
            title: p.title,
            description: p.description,
            owner: p.owner,
            artwork_url: best_artwork(&p.artwork),
            track_count: p.track_count.or(Some(tracks.len() as u32)),
            tracks,
        })
    }

    // --- enrich -------------------------------------------------------------

    pub(crate) async fn enrich_track_impl(&self, id: &SereneId) -> Result<Track> {
        let row = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        let track = self.load_track(row).await?;
        let rt = self.sources.runtime();
        let manifests = rt.loaded();
        let providers: Vec<PluginId> = self
            .sources
            .plugins_providing(PluginFunction::GetTrack)
            .await?
            .into_iter()
            .filter(|p| {
                manifests
                    .iter()
                    .find(|m| &m.id == p)
                    .is_none_or(|m| m.is_kind(PluginKind::Metadata))
            })
            .collect();
        for plugin in providers {
            let candidate = match self.link_ref(EntityType::Track, &track.id, &plugin).await? {
                Some(r) => {
                    let started = Instant::now();
                    let res = rt.get_track(&plugin, &r).await;
                    self.record(&plugin, PluginFunction::GetTrack, started, &res)
                        .await;
                    match res {
                        Ok(t) => t,
                        Err(e) => {
                            tracing::warn!(plugin = %plugin, "get_track skipped: {e}");
                            None
                        }
                    }
                }
                None => self.find_on_provider(&plugin, &track).await,
            };
            if let Some(pt) = candidate {
                let _guard = self.ingest_lock.lock().await;
                if let Err(e) = self.ingest_track_inner(&plugin, &pt, Some(&track.id)).await {
                    tracing::warn!(plugin = %plugin, "enrich result not stored: {e}");
                }
            }
        }
        let row = self
            .library
            .track(&track.id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        self.load_track(row).await
    }

    /// Search one provider for the same recording (ISRC, MBID or title + artist + length).
    async fn find_on_provider(&self, plugin: &str, track: &Track) -> Option<ProviderTrack> {
        let q = ProviderSearchQuery {
            title: Some(track.title.clone()),
            artist: track.artists.first().map(|a| a.name.clone()),
            duration_ms: track.duration_ms,
            isrc: track.isrc.clone(),
            types: vec![ProviderSearchType::Track],
            limit: Some(5),
            ..Default::default()
        };
        let results = self
            .sources
            .search_all(&q, Some(vec![plugin.to_string()]))
            .await
            .ok()?;
        let mut best: Option<(f32, ProviderTrack)> = None;
        for (_, res) in results {
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin, "enrich search skipped: {e}");
                    continue;
                }
            };
            for pt in r.tracks {
                let (method, conf) = classify_track(track, &pt);
                if method != MatchMethod::Manual && best.as_ref().is_none_or(|(s, _)| conf > *s) {
                    best = Some((conf, pt));
                }
            }
        }
        best.map(|(_, t)| t)
    }

    // --- related, similar, new releases ---------------------------------------

    pub(crate) async fn related_tracks_impl(
        &self,
        id: &SereneId,
        limit: u32,
    ) -> Result<Vec<Track>> {
        let row = self
            .library
            .track(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
        let t = self.load_track(row).await?;
        let blocked = self.blocked_artists().await?;
        let rt = self.sources.runtime();
        let lim = limit as usize;
        // Ask every related-capable plugin at once, each with a short time
        // limit; a plugin that fails or is too slow is skipped.
        let mut queries: Vec<(PluginId, RelatedQuery)> = Vec::new();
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
            queries.push((plugin, q));
        }
        let calls = queries.iter().map(|(plugin, q)| {
            let rt = rt.clone();
            async move {
                let started = Instant::now();
                let res = match tokio::time::timeout(RELATED_TIMEOUT, rt.related(plugin, q)).await {
                    Ok(r) => r,
                    Err(_) => Err(SereneError::Plugin {
                        plugin_id: plugin.clone(),
                        code: PluginErrorCode::Timeout,
                        message: "related timed out".into(),
                    }),
                };
                (plugin.clone(), started, res)
            }
        });
        let answers = futures::future::join_all(calls).await;
        // Per plugin, in provider-priority order: its songs, added to the library.
        let mut lists: Vec<Vec<Track>> = Vec::new();
        for (plugin, started, res) in answers {
            self.record(&plugin, PluginFunction::Related, started, &res)
                .await;
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin = %plugin, "related skipped: {e}");
                    continue;
                }
            };
            let mut list = Vec::new();
            for pt in r.tracks {
                let tr = {
                    let _guard = self.ingest_lock.lock().await;
                    self.ingest_track_inner(&plugin, &pt, None).await
                };
                match tr {
                    Ok(tr) => {
                        if !self.track_is_hidden(&tr, &blocked).await? {
                            list.push(tr);
                        }
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "related track skipped: {e}"),
                }
            }
            lists.push(list);
        }
        Ok(interleave_tracks(&t, lists, lim))
    }

    pub(crate) async fn similar_artists_impl(
        &self,
        id: &SereneId,
        limit: u32,
    ) -> Result<Vec<Artist>> {
        let row = self
            .library
            .artist(id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("artist {id}")))?;
        let a = self.load_artist(row).await?;
        let blocked = self.blocked_artists().await?;
        let rt = self.sources.runtime();
        let lim = limit as usize;
        let mut out: Vec<Artist> = Vec::new();
        let mut seen = HashSet::from([a.id.clone()]);
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::Related)
            .await?
        {
            if out.len() >= lim {
                break;
            }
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
            let started = Instant::now();
            let res = rt.related(&plugin, &q).await;
            self.record(&plugin, PluginFunction::Related, started, &res)
                .await;
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin = %plugin, "related skipped: {e}");
                    continue;
                }
            };
            for ar in r.artists {
                let x = {
                    let _guard = self.ingest_lock.lock().await;
                    self.ingest_artist_ref_inner(&plugin, &ar).await
                };
                match x {
                    Ok(x) => {
                        if seen.insert(x.id.clone()) && !blocked.contains(&x.id) {
                            out.push(x);
                        }
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "similar artist skipped: {e}"),
                }
            }
        }
        out.truncate(lim);
        Ok(out)
    }

    pub(crate) async fn new_releases_impl(
        &self,
        artist_ids: &[SereneId],
        since: &str,
    ) -> Result<Vec<Album>> {
        let mut refs = Vec::new();
        for id in artist_ids {
            if let Some(row) = self.library.artist(id).await? {
                let a = self.load_artist(row).await?;
                refs.push(ProviderArtistRef {
                    id: None,
                    name: a.name,
                    mbid: a.mbid,
                });
            }
        }
        if refs.is_empty() {
            return Ok(Vec::new());
        }
        let q = NewReleasesQuery {
            artists: refs,
            since: since.into(),
            limit: Some(50),
        };
        let rt = self.sources.runtime();
        let mut out: Vec<Album> = Vec::new();
        let mut seen = HashSet::new();
        for plugin in self
            .sources
            .plugins_providing(PluginFunction::NewReleases)
            .await?
        {
            let started = Instant::now();
            let res = rt.new_releases(&plugin, &q).await;
            self.record(&plugin, PluginFunction::NewReleases, started, &res)
                .await;
            let albums = match res {
                Ok(a) => a,
                Err(e) => {
                    tracing::warn!(plugin = %plugin, "new_releases skipped: {e}");
                    continue;
                }
            };
            for pa in albums {
                let al = {
                    let _guard = self.ingest_lock.lock().await;
                    self.ingest_album_inner(&plugin, &pa, false).await
                };
                match al {
                    Ok(al) => {
                        if seen.insert(al.id.clone()) {
                            out.push(al);
                        }
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "new release skipped: {e}"),
                }
            }
        }
        for id in artist_ids {
            for row in self.library.artist_albums(id).await? {
                if seen.insert(row.id.clone()) {
                    out.push(self.load_album(row).await?);
                }
            }
        }
        out.retain(|a| a.release_date.as_deref().unwrap_or("") >= since);
        out.sort_by(|a, b| b.release_date.cmp(&a.release_date));
        Ok(out)
    }
}

/// How long one related-songs plugin may take before it is skipped.
const RELATED_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(8);

fn norm_key(s: &str) -> String {
    s.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

/// Round-robin over the plugins' lists (provider-priority order), leaving out
/// the seed song and duplicates (same ISRC, else same title and artist), up
/// to `lim` songs. Pure, so it is unit-tested.
pub(crate) fn interleave_tracks(seed: &Track, lists: Vec<Vec<Track>>, lim: usize) -> Vec<Track> {
    let key = |t: &Track| -> String {
        match t.isrc.as_deref().filter(|i| !i.is_empty()) {
            Some(i) => format!("isrc:{}", i.to_uppercase()),
            None => format!("ta:{}|{}", norm_key(&t.title), norm_key(&t.artist_display)),
        }
    };
    let mut seen_ids = HashSet::from([seed.id.clone()]);
    let mut seen_keys = HashSet::from([key(seed)]);
    let mut iters: Vec<_> = lists.into_iter().map(|l| l.into_iter()).collect();
    let mut out = Vec::new();
    while out.len() < lim {
        let mut any = false;
        for it in iters.iter_mut() {
            for tr in it.by_ref() {
                any = true;
                if seen_ids.contains(&tr.id) {
                    continue;
                }
                let k = key(&tr);
                if seen_keys.contains(&k) {
                    continue;
                }
                seen_ids.insert(tr.id.clone());
                seen_keys.insert(k);
                out.push(tr);
                break;
            }
            if out.len() >= lim {
                break;
            }
        }
        if !any {
            break;
        }
    }
    out
}

#[cfg(test)]
mod related_tests {
    use super::*;

    fn tr(id: &str, title: &str, artist: &str, isrc: Option<&str>) -> Track {
        Track {
            id: SereneId::from(id),
            title: title.into(),
            artist_display: artist.into(),
            isrc: isrc.map(Into::into),
            ..Default::default()
        }
    }

    #[test]
    fn two_plugins_both_contribute_round_robin_without_duplicates() {
        let seed = tr("seed", "Seed", "Me", None);
        let a = vec![
            tr("a1", "One", "X", Some("ISRC1")),
            tr("a2", "Two", "X", None),
            tr("a3", "Three", "X", None),
        ];
        let b = vec![
            tr("b0", "Seed", "Me", None),         // the seed itself
            tr("b1", "ONE!", "x", Some("isrc1")), // same ISRC as a1
            tr("b2", "Two", "X", None),           // same title and artist as a2
            tr("b3", "Four", "Y", None),
            tr("b4", "Five", "Y", None),
        ];
        let out = interleave_tracks(&seed, vec![a, b], 4);
        let ids: Vec<&str> = out.iter().map(|t| t.id.0.as_str()).collect();
        assert_eq!(ids, vec!["a1", "b2", "a3", "b3"]);
        // The first plugin alone can't fill the limit: the second still shows up.
        let a = vec![tr("a1", "One", "X", None), tr("a2", "Two", "X", None)];
        let b = vec![tr("b1", "Four", "Y", None)];
        let out = interleave_tracks(&seed, vec![a, b], 2);
        assert_eq!(out.len(), 2);
        assert_eq!(out[1].id.0, "b1");
    }
}
