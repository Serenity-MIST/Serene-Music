//! Combined search: every plugin plus the local store, ingested, merged,
//! de-duplicated by Serene id and ranked.

use crate::dedupe::{dedupe_albums, dedupe_artists, dedupe_tracks};
use crate::normalise::is_video_thumbnail;
use crate::service::CatalogService;
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// Plugins whose artist items carry a real artist photo (an artist entity of
/// a catalogue). Every other source's artist pictures are dropped from search.
pub(crate) const ARTIST_PHOTO_PLUGINS: [&str; 1] = ["serene.deezer"];

/// Plugins that know which songs of an artist the world plays most.
pub(crate) const POPULARITY_PLUGINS: [&str; 1] = ["serene.deezer"];

/// What the most played song in the world gets on top of its place in the list:
/// enough to pass a neighbour or two, never enough to beat a better match.
const POPULAR_VOTE: f32 = 0.02;

/// Items with a relevance score. Every voter (a provider, or the local store)
/// adds `1 / (10 + rank)`, so a song several providers return near the top
/// beats one a single provider returns first.
struct Ranked<T> {
    items: Vec<(SereneId, T, f32)>,
    index: HashMap<SereneId, usize>,
}

impl<T> Ranked<T> {
    fn new() -> Self {
        Ranked {
            items: Vec::new(),
            index: HashMap::new(),
        }
    }

    fn vote(&mut self, id: SereneId, rank: usize, item: T) {
        self.vote_with(id, rank, 0.0, item);
    }

    /// A vote with `extra` on top.
    fn vote_with(&mut self, id: SereneId, rank: usize, extra: f32, item: T) {
        let score = 1.0 / (10.0 + rank as f32) + extra;
        match self.index.get(&id) {
            Some(i) => {
                // Later ingests have merged more providers: keep the newest copy.
                self.items[*i].1 = item;
                self.items[*i].2 += score;
            }
            None => {
                self.index.insert(id.clone(), self.items.len());
                self.items.push((id, item, score));
            }
        }
    }

    /// Best first; ties keep the order they were first seen in.
    fn sorted(mut self) -> Vec<T> {
        self.items.sort_by(|a, b| b.2.total_cmp(&a.2));
        self.items.into_iter().map(|(_, t, _)| t).collect()
    }
}

fn best_art(art: &[Artwork]) -> Option<String> {
    crate::normalise::best_artwork(art)
}

impl CatalogService {
    pub(crate) async fn blocked_artists(&self) -> Result<HashSet<SereneId>> {
        Ok(self
            .library
            .hidden()
            .await?
            .into_iter()
            .filter(|h| h.entity_type == EntityType::Artist)
            .map(|h| h.entity_id)
            .collect())
    }

    /// `true` when the song is hidden or one of its artists is blocked.
    pub(crate) async fn track_is_hidden(
        &self,
        t: &Track,
        blocked: &HashSet<SereneId>,
    ) -> Result<bool> {
        if t.artists.iter().any(|c| blocked.contains(&c.artist_id)) {
            return Ok(true);
        }
        self.library.is_track_hidden(&t.id).await
    }

    /// `true` while a source is left alone because it was asked too often.
    pub(crate) fn is_resting(&self, plugin: &str) -> bool {
        self.st()
            .resting
            .get(plugin)
            .is_some_and(|since| since.elapsed() < REST)
    }

    /// Leaves a source alone for a while when it says it is asked too often:
    /// asking it again only makes every search and page wait for the same no.
    pub(crate) fn rest_if_asked_too_often(&self, plugin: &str, ms: u64, e: &SereneError) {
        let too_often = match e {
            // 0 ms: not asked at all, it is resting already.
            SereneError::Plugin { code, .. } => ms > 0 && *code == PluginErrorCode::RateLimited,
            _ => false,
        };
        if too_often {
            tracing::info!(plugin, "asked too often: left alone for a while");
            self.st().resting.insert(plugin.to_string(), Instant::now());
        }
    }

    /// The old, unbudgeted search (each plugin keeps its own time limit).
    pub(crate) async fn search_impl(
        &self,
        text: &str,
        kinds: &[SearchKind],
        limit: u32,
    ) -> Result<SearchResults> {
        Ok(self
            .search_progressive(text, kinds, limit, None, None)
            .await?
            .0)
    }

    /// Hidden songs and blocked artists in one query.
    async fn hidden_sets(&self) -> Result<Hidden> {
        let mut h = Hidden::default();
        for item in self.library.hidden().await? {
            match item.entity_type {
                EntityType::Artist => {
                    h.blocked.insert(item.entity_id);
                }
                _ => {
                    h.tracks.insert(item.entity_id);
                }
            }
        }
        Ok(h)
    }

    /// Same answer as [`CatalogService::track_is_hidden`], but with no query
    /// at all in the common case (nothing hidden).
    async fn hidden_fast(&self, t: &Track, h: &Hidden) -> Result<bool> {
        if t.artists.iter().any(|c| h.blocked.contains(&c.artist_id)) {
            return Ok(true);
        }
        if h.tracks.is_empty() {
            return Ok(false);
        }
        if h.tracks.contains(&t.id) {
            return Ok(true);
        }
        // A hidden entry may sit on an alias of this id: ask the store.
        self.library.is_track_hidden(&t.id).await
    }

    /// Ingest the next [`STORED_AT_ONCE`] of each kind one plugin returned
    /// into `b`, from the best match on; `true` when that was all. The lock is
    /// taken for each item, so an artist or album page opened meanwhile gets
    /// its turn. Stops early when `newer` says that another search has begun.
    async fn ingest_some(
        &self,
        left: &mut Left,
        b: &mut Batch,
        want: &(dyn Fn(SearchKind) -> bool + Sync),
        newer: &Newer,
    ) -> bool {
        let plugin = left.plugin.as_str();
        let r = &mut left.results;
        let from = left.from;
        left.from += STORED_AT_ONCE;
        if want(SearchKind::Track) {
            for (n, t) in next_of(&mut r.tracks).enumerate() {
                let i = from + n;
                if newer.is_here() {
                    return true;
                }
                let _guard = self.ingest_lock.lock().await;
                match self.ingest_track_inner(plugin, &t, None).await {
                    Ok(x) => {
                        if let Some(p) = t.popularity {
                            b.popularity.insert(x.id.clone(), p);
                        }
                        b.tracks.push((i, x));
                    }
                    Err(e) => tracing::warn!(plugin = %plugin, "track skipped: {e}"),
                }
            }
        }
        if want(SearchKind::Album) {
            for (n, a) in next_of(&mut r.albums).enumerate() {
                let i = from + n;
                if newer.is_here() {
                    return true;
                }
                let _guard = self.ingest_lock.lock().await;
                match self.ingest_album_inner(plugin, &a, false).await {
                    Ok(x) => b.albums.push((i, x)),
                    Err(e) => tracing::warn!(plugin = %plugin, "album skipped: {e}"),
                }
            }
        }
        if want(SearchKind::Artist) {
            for (n, mut a) in next_of(&mut r.artists).enumerate() {
                let i = from + n;
                if newer.is_here() {
                    return true;
                }
                let _guard = self.ingest_lock.lock().await;
                // Artist items from a source that is not an artist catalogue
                // (and any video frame) carry a cover or thumbnail, not a photo.
                if !ARTIST_PHOTO_PLUGINS.contains(&plugin) {
                    a.artwork.clear();
                } else {
                    a.artwork.retain(|x| !is_video_thumbnail(&x.url));
                }
                let thin = a.artwork.is_empty() && a.genres.is_empty() && a.bio.is_none();
                match self.ingest_artist_inner(plugin, &a, thin).await {
                    Ok(x) => b.artists.push((i, x)),
                    Err(e) => tracing::warn!(plugin = %plugin, "artist skipped: {e}"),
                }
            }
        }
        if want(SearchKind::Playlist) {
            let mut seen = HashSet::new();
            for p in std::mem::take(&mut r.playlists) {
                if seen.insert(p.id.clone()) {
                    b.playlists.push(RemotePlaylist {
                        plugin_id: plugin.to_string(),
                        provider_ref: p.id,
                        title: p.title,
                        description: p.description,
                        owner: p.owner,
                        artwork_url: best_art(&p.artwork),
                        track_count: p.track_count,
                        tracks: Vec::new(),
                    });
                }
            }
        }
        (r.tracks.is_empty() || !want(SearchKind::Track))
            && (r.albums.is_empty() || !want(SearchKind::Album))
            && (r.artists.is_empty() || !want(SearchKind::Artist))
    }

    /// Re-merge the local library rows (cheap once merged this session).
    async fn load_local(
        &self,
        raw: &LibrarySearchResults,
        want: &(dyn Fn(SearchKind) -> bool + Sync),
        newer: &Newer,
    ) -> Result<Local> {
        let mut l = Local::default();
        if want(SearchKind::Track) {
            for row in raw.tracks.iter().cloned() {
                if newer.is_here() {
                    return Ok(l);
                }
                l.tracks.push(self.load_track(row).await?);
            }
        }
        if want(SearchKind::Album) {
            for row in raw.albums.iter().cloned() {
                if newer.is_here() {
                    return Ok(l);
                }
                l.albums.push(self.load_album(row).await?);
            }
        }
        if want(SearchKind::Artist) {
            for row in raw.artists.iter().cloned() {
                if newer.is_here() {
                    return Ok(l);
                }
                l.artists.push(self.load_artist(row).await?);
            }
        }
        Ok(l)
    }

    /// Merge, rank, hide and trim. `batches` are in provider order, then the
    /// local rows vote last (as the unbudgeted search always did).
    async fn assemble(
        &self,
        batches: &[Option<Arc<Batch>>],
        local: &Local,
        hidden: &Hidden,
        lim: usize,
    ) -> Result<SearchResults> {
        let mut out = SearchResults::default();
        let mut tracks = Ranked::new();
        let mut albums = Ranked::new();
        let mut artists = Ranked::new();
        for b in batches.iter().flatten() {
            for (i, t) in &b.tracks {
                let known = b.popularity.get(&t.id).copied().unwrap_or(0).min(100);
                let extra = known as f32 / 100.0 * POPULAR_VOTE;
                tracks.vote_with(t.id.clone(), *i, extra, t.clone());
            }
            for (i, a) in &b.albums {
                albums.vote(a.id.clone(), *i, a.clone());
            }
            for (i, a) in &b.artists {
                artists.vote(a.id.clone(), *i, a.clone());
            }
            out.playlists.extend(b.playlists.iter().cloned());
        }
        for (i, t) in local.tracks.iter().enumerate() {
            tracks.vote(t.id.clone(), i, t.clone());
        }
        for (i, a) in local.albums.iter().enumerate() {
            albums.vote(a.id.clone(), i, a.clone());
        }
        for (i, a) in local.artists.iter().enumerate() {
            artists.vote(a.id.clone(), i, a.clone());
        }

        // The same song, album or artist from two sources is one entry. The
        // library copy wins over an online one and keeps its id.
        let local_tracks: HashSet<SereneId> = local.tracks.iter().map(|t| t.id.clone()).collect();
        let local_albums: HashSet<SereneId> = local.albums.iter().map(|a| a.id.clone()).collect();
        let local_artists: HashSet<SereneId> = local.artists.iter().map(|a| a.id.clone()).collect();
        let (sorted_tracks, _) = dedupe_tracks(tracks.sorted(), &local_tracks);
        let (sorted_albums, album_renamed) = dedupe_albums(albums.sorted(), &local_albums);
        let (sorted_artists, _) = dedupe_artists(artists.sorted(), &local_artists);
        // Every cover in this result: none of them is an artist picture.
        let result_covers: HashSet<String> = sorted_tracks
            .iter()
            .filter_map(|t| t.artwork_url.clone())
            .chain(sorted_albums.iter().filter_map(|a| a.artwork_url.clone()))
            .collect();

        for mut t in sorted_tracks {
            if out.tracks.len() >= lim {
                break;
            }
            // A song of a merged-away album points at the kept one.
            if let Some(kept) = t.album_id.as_ref().and_then(|id| album_renamed.get(id)) {
                t.album_id = Some(kept.clone());
            }
            if !self.hidden_fast(&t, hidden).await? {
                out.tracks.push(t);
            }
        }
        out.albums = sorted_albums
            .into_iter()
            .filter(|a| {
                !a.artists
                    .iter()
                    .any(|c| hidden.blocked.contains(&c.artist_id))
            })
            .take(lim)
            .collect();
        // An album no source gave a cover for: use the cover of one of its
        // songs (found now, or already in the library) rather than none.
        let mut missing: Vec<usize> = Vec::new();
        for (idx, a) in out.albums.iter_mut().enumerate() {
            if a.artwork_url.is_some() {
                continue;
            }
            let from_found = out
                .tracks
                .iter()
                .find(|t| t.album_id.as_ref() == Some(&a.id) && t.artwork_url.is_some())
                .and_then(|t| t.artwork_url.clone());
            match from_found {
                Some(u) => a.artwork_url = Some(u),
                None => missing.push(idx),
            }
        }
        // The library lookups for those albums run together.
        let lookups = missing.iter().map(|&idx| {
            let id = out.albums[idx].id.clone();
            async move {
                self.library
                    .album_tracks(&id)
                    .await
                    .unwrap_or_default()
                    .into_iter()
                    .find_map(|t| t.artwork_url)
            }
        });
        let found = futures::future::join_all(lookups).await;
        for (idx, art) in missing.into_iter().zip(found) {
            if art.is_some() {
                out.albums[idx].artwork_url = art;
            }
        }
        let mut artists: Vec<Artist> = sorted_artists
            .into_iter()
            .filter(|a| !hidden.blocked.contains(&a.id))
            .take(lim)
            .collect();
        // Only a real artist photo is shown: not a video frame, not a cover of
        // anything in this result, not a cover of the artist's own albums or
        // songs. Otherwise no picture, so the app shows the letter.
        for a in artists.iter_mut() {
            let Some(url) = a.artwork_url.clone() else {
                continue;
            };
            if is_video_thumbnail(&url)
                || result_covers.contains(&url)
                || self.own_covers(&a.id).await.contains(&url)
            {
                a.artwork_url = None;
            }
        }
        out.artists = artists;
        out.playlists.truncate(lim);
        Ok(out)
    }

    /// Search with a per-plugin `budget` (`None` = each plugin's own limit).
    /// A plugin that misses the budget is left out and logged. With `emit`,
    /// the library matches go out first, then a merged result each time a
    /// plugin finishes, the last one with `done = true`; `emit` returns
    /// `false` when the listener is gone. Without `emit` this is the plain
    /// search. The final result is the same in both cases.
    pub async fn search_progressive(
        &self,
        text: &str,
        kinds: &[SearchKind],
        limit: u32,
        budget: Option<Duration>,
        emit: Option<&mut (dyn FnMut(SearchProgress) -> bool + Send)>,
    ) -> Result<(SearchResults, SearchStats)> {
        self.search_inner(text, kinds, limit, budget, false, emit)
            .await
    }

    /// Like [`CatalogService::search_progressive`], but a slow plugin is not
    /// dropped at `budget`. At `budget` one update goes out with what has
    /// arrived (the slow plugins named in `pending_plugins`); each plugin that
    /// answers later adds an updated merged result. A plugin is only given up
    /// on when it errors or passes [`LATE_SEARCH_HARD_LIMIT`] (its own
    /// manifest limit normally ends it sooner); it is then listed in
    /// `failed_plugins`. The last update has `done = true`.
    pub async fn search_progressive_late(
        &self,
        text: &str,
        kinds: &[SearchKind],
        limit: u32,
        budget: Duration,
        emit: Option<&mut (dyn FnMut(SearchProgress) -> bool + Send)>,
    ) -> Result<(SearchResults, SearchStats)> {
        self.search_inner(text, kinds, limit, Some(budget), true, emit)
            .await
    }

    async fn search_inner(
        &self,
        text: &str,
        kinds: &[SearchKind],
        limit: u32,
        budget: Option<Duration>,
        late: bool,
        mut emit: Option<&mut (dyn FnMut(SearchProgress) -> bool + Send)>,
    ) -> Result<(SearchResults, SearchStats)> {
        let started = Instant::now();
        let text = text.trim();
        let mut stats = SearchStats::default();
        if text.is_empty() || limit == 0 {
            if let Some(f) = emit.as_mut() {
                f(SearchProgress {
                    results: SearchResults::default(),
                    done: true,
                    pending_plugins: Vec::new(),
                    failed_plugins: Vec::new(),
                });
            }
            return Ok((SearchResults::default(), stats));
        }
        // Text typed on the Search screen: each pause in the typing is a search,
        // and only the last one is still wanted.
        let mut newer = Newer(late.then(|| {
            self.searches.send_modify(|n| *n += 1);
            self.searches.subscribe()
        }));
        let kinds: Vec<SearchKind> = if kinds.is_empty() {
            SearchKind::ALL.to_vec()
        } else {
            kinds.to_vec()
        };
        let want = |k: SearchKind| kinds.contains(&k);
        let lim = limit as usize;
        let hidden = self.hidden_sets().await?;

        let query = ProviderSearchQuery {
            text: Some(text.to_string()),
            types: kinds
                .iter()
                .map(|k| match k {
                    SearchKind::Track => ProviderSearchType::Track,
                    SearchKind::Album => ProviderSearchType::Album,
                    SearchKind::Artist => ProviderSearchType::Artist,
                    SearchKind::Playlist => ProviderSearchType::Playlist,
                })
                .collect(),
            limit: Some(limit.saturating_mul(2).clamp(1, 50)),
            ..Default::default()
        };

        let query_key = format!("{limit} {kinds:?} {}", text.to_lowercase());

        // Start every plugin now; they run while the local rows load.
        let ids = match self.sources.plugins_providing(PluginFunction::Search).await {
            Ok(ids) => ids,
            Err(e) => {
                tracing::warn!("search across plugins failed: {e}");
                Vec::new()
            }
        };
        stats.plugins = ids.len();
        let mut set = tokio::task::JoinSet::new();
        let mut batches: Vec<Option<Arc<Batch>>> = ids
            .iter()
            .map(|id| self.recent.get(&(id.clone(), query_key.clone())))
            .collect();
        for (idx, id) in ids.iter().cloned().enumerate() {
            if batches[idx].is_some() {
                continue;
            }
            let sources = self.sources.clone();
            let q = query.clone();
            let resting = self.is_resting(&id);
            set.spawn(async move {
                if resting {
                    let no = resting_error(&id);
                    return (idx, id, 0, Some(Err(no)));
                }
                let t = Instant::now();
                let call = sources.search_all(&q, Some(vec![id.clone()]));
                let cut = if late {
                    Some(LATE_SEARCH_HARD_LIMIT)
                } else {
                    budget
                };
                let res = match cut {
                    Some(b) => tokio::time::timeout(b, call).await.ok(),
                    None => Some(call.await),
                };
                let res = res.map(|r| {
                    r.and_then(|v| {
                        v.into_iter()
                            .find(|(p, _)| *p == id)
                            .map_or_else(|| Ok(ProviderSearchResults::default()), |(_, r)| r)
                    })
                });
                (idx, id, t.elapsed().as_millis() as u64, res)
            });
        }

        // What the library already has, so search works offline too. Read
        // again after the plugins are ingested (their songs are then in it).
        let local_limit = limit.saturating_mul(2).clamp(1, 100);
        let read_raw = || async {
            match self.library.search(text, local_limit).await {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!("library search failed: {e}");
                    LibrarySearchResults::default()
                }
            }
        };
        let names: std::collections::HashMap<String, String> = self
            .sources
            .runtime()
            .loaded()
            .into_iter()
            .map(|m| (m.id, m.name))
            .collect();
        let name_of = |id: &str| names.get(id).cloned().unwrap_or_else(|| id.to_string());
        let mut failed: Vec<PluginFailure> = Vec::new();
        let mut pending: Vec<PluginId> = ids
            .iter()
            .zip(&batches)
            .filter(|(_, b)| b.is_none())
            .map(|(id, _)| id.clone())
            .collect();
        let mut local = Local::default();
        let mut listening = true;
        if emit.is_some() {
            local = self.load_local(&read_raw().await, &want, &newer).await?;
            if !newer.is_here() && !pending.is_empty() {
                let first = self.assemble(&batches, &local, &hidden, lim).await?;
                if let Some(f) = emit.as_mut() {
                    listening = f(SearchProgress {
                        results: first,
                        done: false,
                        pending_plugins: pending.clone(),
                        failed_plugins: failed.clone(),
                    });
                }
            }
        }
        stats.first_ms = started.elapsed().as_millis() as u64;

        // Late mode: one update at the budget, then keep waiting.
        let tick_at = tokio::time::Instant::now() + budget.unwrap_or_default();
        let mut tick_due = late && budget.is_some() && !pending.is_empty();
        // Answers that are in, waiting to be stored.
        let mut work: Vec<Left> = Vec::new();
        while listening {
            if newer.is_here() {
                break;
            }
            // What is there goes first; only with nothing to store it waits.
            let answered = match set.try_join_next() {
                None if !work.is_empty() => {
                    // The best matches of every source before the rest of any.
                    let at = (0..work.len()).min_by_key(|i| work[*i].from).unwrap_or(0);
                    let mut left = work.swap_remove(at);
                    let first = left.from == 0;
                    let mut b = batches[left.idx]
                        .take()
                        .and_then(Arc::into_inner)
                        .unwrap_or_default();
                    let all = self.ingest_some(&mut left, &mut b, &want, &newer).await;
                    let b = Arc::new(b);
                    batches[left.idx] = Some(b.clone());
                    if all && left.found > 0 && !newer.is_here() {
                        self.recent.put((left.plugin.clone(), query_key.clone()), b);
                    }
                    if !all {
                        work.push(left);
                    }
                    if pending.is_empty() && work.is_empty() {
                        break;
                    }
                    if let Some(f) = emit.as_mut().filter(|_| first || all) {
                        let partial = self.assemble(&batches, &local, &hidden, lim).await?;
                        listening = f(SearchProgress {
                            results: partial,
                            done: false,
                            pending_plugins: pending.clone(),
                            failed_plugins: failed.clone(),
                        });
                    }
                    continue;
                }
                got => got,
            };
            let joined = tokio::select! {
                biased;
                _ = newer.comes() => break,
                j = async { match answered { Some(j) => Some(j), None => set.join_next().await } } => j,
                _ = tokio::time::sleep_until(tick_at), if tick_due => {
                    tick_due = false;
                    if let Some(f) = emit.as_mut() {
                        let partial = self.assemble(&batches, &local, &hidden, lim).await?;
                        listening = f(SearchProgress {
                            results: partial,
                            done: false,
                            pending_plugins: pending.clone(),
                            failed_plugins: failed.clone(),
                        });
                    }
                    continue;
                }
            };
            let Some(joined) = joined else {
                break;
            };
            let Ok((idx, id, ms, res)) = joined else {
                continue; // a search task panicked; leave that plugin out
            };
            pending.retain(|p| *p != id);
            match res {
                None => {
                    tracing::warn!(
                        plugin = %id,
                        ms,
                        "plugin search over the budget, left out of this result"
                    );
                    failed.push(PluginFailure {
                        plugin_name: name_of(&id),
                        plugin_id: id.clone(),
                        reason: "took too long to answer".to_string(),
                    });
                }
                Some(Err(e)) => {
                    tracing::warn!(plugin = %id, ms, "search skipped: {e}");
                    self.rest_if_asked_too_often(&id, ms, &e);
                    failed.push(PluginFailure {
                        plugin_name: name_of(&id),
                        plugin_id: id.clone(),
                        reason: e.to_string(),
                    });
                }
                Some(Ok(r)) => {
                    let n = r.tracks.len() + r.albums.len() + r.artists.len() + r.playlists.len();
                    tracing::info!(ms, plugin = %id, results = n, "plugin search");
                    work.push(Left {
                        idx,
                        plugin: id,
                        results: r,
                        found: n,
                        from: 0,
                    });
                    continue;
                }
            }
            if pending.is_empty() && work.is_empty() {
                break;
            }
            if let Some(f) = emit.as_mut() {
                let partial = self.assemble(&batches, &local, &hidden, lim).await?;
                listening = f(SearchProgress {
                    results: partial,
                    done: false,
                    pending_plugins: pending.clone(),
                    failed_plugins: failed.clone(),
                });
            }
        }

        if newer.is_here() {
            // Ends the calls that still wait for a source.
            drop(set);
            tracing::info!(
                ms = started.elapsed().as_millis() as u64,
                waiting = pending.len(),
                "search stopped: a newer one has begun"
            );
            let results = self.assemble(&batches, &local, &hidden, lim).await?;
            if let Some(f) = emit.as_mut().filter(|_| listening) {
                f(SearchProgress {
                    results: results.clone(),
                    done: true,
                    pending_plugins: Vec::new(),
                    failed_plugins: failed,
                });
            }
            return Ok((results, stats));
        }

        // Final: local rows re-merged after the ingests, as the plain search did.
        let local = self.load_local(&read_raw().await, &want, &newer).await?;
        let results = self.assemble(&batches, &local, &hidden, lim).await?;
        if listening {
            if let Some(f) = emit.as_mut() {
                f(SearchProgress {
                    results: results.clone(),
                    done: true,
                    pending_plugins: Vec::new(),
                    failed_plugins: failed,
                });
            }
        }
        Ok((results, stats))
    }
}

/// How many songs, albums and artists of one source are stored before the
/// next source gets its turn.
const STORED_AT_ONCE: usize = 8;

/// One source's answer, on its way into the library.
struct Left {
    /// The source's place among those asked.
    idx: usize,
    plugin: PluginId,
    /// What is not stored yet, best match first.
    results: ProviderSearchResults,
    /// How much it answered.
    found: usize,
    /// The rank of the first one left.
    from: usize,
}

fn resting_error(plugin: &str) -> SereneError {
    SereneError::Plugin {
        plugin_id: plugin.into(),
        code: PluginErrorCode::RateLimited,
        message: "asked too often, trying again in a few minutes".into(),
    }
}

fn next_of<T>(list: &mut Vec<T>) -> std::vec::IntoIter<T> {
    let rest = list.split_off(STORED_AT_ONCE.min(list.len()));
    std::mem::replace(list, rest).into_iter()
}

/// How long a source that says it is asked too often is left alone.
const REST: Duration = Duration::from_secs(3 * 60);

/// Tells a search that a newer one has begun (`None`: it is never told).
struct Newer(Option<tokio::sync::watch::Receiver<u64>>);

impl Newer {
    fn is_here(&self) -> bool {
        self.0
            .as_ref()
            .is_some_and(|n| n.has_changed().unwrap_or(false))
    }

    /// Returns once a newer search begins.
    async fn comes(&mut self) {
        match self.0.as_mut() {
            Some(n) => {
                if n.changed().await.is_ok() {
                    // So that `is_here` still says it.
                    n.mark_changed();
                    return;
                }
                std::future::pending().await
            }
            None => std::future::pending().await,
        }
    }
}

/// Longest an interactive search (the Search screen) waits for one plugin.
pub const INTERACTIVE_SEARCH_BUDGET: Duration = Duration::from_secs(4);

/// The most a late-result search waits for any one plugin, whatever its own
/// manifest limit says.
pub const LATE_SEARCH_HARD_LIMIT: Duration = Duration::from_secs(20);

/// One step of a progressive search. Used by: Search screen (via the api).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct SearchProgress {
    /// Everything found so far, merged and de-duplicated.
    pub results: SearchResults,
    /// `true` on the last update.
    pub done: bool,
    /// Plugins still being waited for.
    pub pending_plugins: Vec<PluginId>,
    /// Plugins that errored or missed the budget so far (each listed once).
    pub failed_plugins: Vec<PluginFailure>,
}

/// A source that gave no results to one search, and why.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PluginFailure {
    pub plugin_id: PluginId,
    /// The name to show (the id when the plugin is not loaded).
    pub plugin_name: String,
    /// Short reason: "took too long to answer" or the error text.
    pub reason: String,
}

/// Numbers for the log line of one search.
#[derive(Debug, Clone, Copy, Default)]
pub struct SearchStats {
    /// Milliseconds until the library matches were ready.
    pub first_ms: u64,
    /// Plugins asked.
    pub plugins: usize,
}

#[derive(Default)]
struct Hidden {
    blocked: HashSet<SereneId>,
    tracks: HashSet<SereneId>,
}

#[derive(Default)]
struct Local {
    tracks: Vec<Track>,
    albums: Vec<Album>,
    artists: Vec<Artist>,
}

/// What the sources answered lately, so the same search again (back from an
/// album, a word put back) is there at once and asks nobody.
#[derive(Default)]
pub(crate) struct Recent(std::sync::Mutex<Vec<(RecentKey, Instant, Arc<Batch>)>>);

/// The source, and the search it answered.
type RecentKey = (PluginId, String);

impl Recent {
    const KEPT: usize = 200;
    const FRESH: Duration = Duration::from_secs(10 * 60);

    fn get(&self, key: &RecentKey) -> Option<Arc<Batch>> {
        let list = self.0.lock().unwrap_or_else(|e| e.into_inner());
        list.iter()
            .find(|(k, at, _)| k == key && at.elapsed() < Self::FRESH)
            .map(|(_, _, b)| b.clone())
    }

    fn put(&self, key: RecentKey, b: Arc<Batch>) {
        let mut list = self.0.lock().unwrap_or_else(|e| e.into_inner());
        list.retain(|(k, at, _)| *k != key && at.elapsed() < Self::FRESH);
        if list.len() >= Self::KEPT {
            list.remove(0);
        }
        list.push((key, Instant::now(), b));
    }
}

/// What one plugin gave, ingested. Each item keeps its rank in the plugin's list.
#[derive(Default)]
pub(crate) struct Batch {
    tracks: Vec<(usize, Track)>,
    /// How much the world plays them, 0 to 100, where the plugin said.
    popularity: HashMap<SereneId, u32>,
    albums: Vec<(usize, Album)>,
    artists: Vec<(usize, Artist)>,
    playlists: Vec<RemotePlaylist>,
}

#[cfg(test)]
mod artist_photo_tests {
    use super::*;
    use serene_types::fakes::{FakeBundle, data};

    const COVER: &str = "https://img.example/uzundikhokele.jpg";
    const PHOTO: &str = "https://img.example/babalwa-photo.jpg";

    fn art(url: &str) -> Vec<Artwork> {
        vec![Artwork {
            url: url.into(),
            width: Some(500),
            height: Some(500),
        }]
    }

    fn who(id: &str, name: &str) -> ProviderArtistRef {
        ProviderArtistRef {
            id: Some(id.into()),
            name: name.into(),
            mbid: None,
        }
    }

    fn found(plugin: &str, name: &str, picture: &str, id: &str) -> ProviderSearchResults {
        let _ = plugin;
        ProviderSearchResults {
            artists: vec![ProviderArtist {
                id: id.into(),
                name: name.into(),
                artwork: art(picture),
                ..Default::default()
            }],
            ..Default::default()
        }
    }

    async fn run(plugin: &str, r: ProviderSearchResults) -> SearchResults {
        let b = FakeBundle::empty();
        let c = CatalogService::new(b.store.clone(), b.sources.clone());
        let all = |_k: SearchKind| true;
        let mut left = Left {
            idx: 0,
            plugin: plugin.into(),
            results: r,
            found: 1,
            from: 0,
        };
        let mut batch = Batch::default();
        assert!(
            c.ingest_some(&mut left, &mut batch, &all, &Newer(None))
                .await
        );
        let out = c
            .assemble(
                &[Some(Arc::new(batch))],
                &Local::default(),
                &Hidden::default(),
                10,
            )
            .await
            .unwrap();
        let _ = who("x", "y");
        out
    }

    #[tokio::test]
    async fn a_catalogue_artist_photo_is_kept() {
        let out = run(
            data::PLUGIN_DEEZER,
            found(data::PLUGIN_DEEZER, "Babalwa", PHOTO, "ar-1"),
        )
        .await;
        assert_eq!(out.artists.len(), 1);
        assert_eq!(out.artists[0].artwork_url.as_deref(), Some(PHOTO));
    }

    #[tokio::test]
    async fn a_source_artist_picture_is_dropped() {
        let out = run(
            data::PLUGIN_TEST_SOURCE,
            found(data::PLUGIN_TEST_SOURCE, "Babalwa", COVER, "ch-1"),
        )
        .await;
        assert_eq!(out.artists.len(), 1);
        assert_eq!(out.artists[0].artwork_url, None);
    }

    #[tokio::test]
    async fn a_video_thumbnail_is_dropped_even_from_a_catalogue() {
        let out = run(
            data::PLUGIN_DEEZER,
            found(
                data::PLUGIN_DEEZER,
                "Babalwa",
                "https://i.ytimg.com/vi/abc123/hqdefault.jpg",
                "ar-2",
            ),
        )
        .await;
        assert_eq!(out.artists[0].artwork_url, None);
    }

    #[tokio::test]
    async fn a_picture_equal_to_a_cover_in_the_result_is_dropped() {
        let mut r = found(data::PLUGIN_DEEZER, "Babalwa", COVER, "ar-3");
        r.albums = vec![ProviderAlbum {
            id: "al-1".into(),
            title: "Uzundikhokele".into(),
            artists: vec![who("ar-9", "Someone Else")],
            artwork: art(COVER),
            ..Default::default()
        }];
        let out = run(data::PLUGIN_DEEZER, r).await;
        assert_eq!(out.artists.len(), 1);
        assert_eq!(out.artists[0].artwork_url, None);
        assert_eq!(out.albums[0].artwork_url.as_deref(), Some(COVER));
    }
}

#[cfg(test)]
mod popularity_tests {
    use super::*;

    fn order(votes: &[(&'static str, usize, u32)]) -> Vec<&'static str> {
        let mut r = Ranked::new();
        for (name, place, popularity) in votes {
            let id = SereneId::new();
            let extra = *popularity as f32 / 100.0 * POPULAR_VOTE;
            r.vote_with(id, *place, extra, *name);
        }
        r.sorted()
    }

    #[test]
    fn a_popular_song_passes_its_neighbour() {
        assert_eq!(order(&[("quiet", 0, 5), ("hit", 1, 90)]), ["hit", "quiet"]);
    }

    #[test]
    fn a_popular_song_does_not_pass_a_much_better_match() {
        assert_eq!(
            order(&[("wanted", 0, 5), ("hit", 4, 100)]),
            ["wanted", "hit"]
        );
    }
}
