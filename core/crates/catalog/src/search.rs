//! Combined search: every plugin plus the local store, ingested, merged,
//! de-duplicated by Serene id and ranked.

use crate::service::CatalogService;
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::time::{Duration, Instant};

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
        let score = 1.0 / (10.0 + rank as f32);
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

    /// Ingest everything one plugin returned under ONE lock acquisition.
    async fn ingest_batch(
        &self,
        plugin: &str,
        r: ProviderSearchResults,
        want: &(dyn Fn(SearchKind) -> bool + Sync),
    ) -> Batch {
        let mut b = Batch::default();
        let _guard = self.ingest_lock.lock().await;
        if want(SearchKind::Track) {
            for (i, t) in r.tracks.into_iter().enumerate() {
                match self.ingest_track_inner(plugin, &t, None).await {
                    Ok(x) => b.tracks.push((i, x)),
                    Err(e) => tracing::warn!(plugin = %plugin, "track skipped: {e}"),
                }
            }
        }
        if want(SearchKind::Album) {
            for (i, a) in r.albums.into_iter().enumerate() {
                match self.ingest_album_inner(plugin, &a, false).await {
                    Ok(x) => b.albums.push((i, x)),
                    Err(e) => tracing::warn!(plugin = %plugin, "album skipped: {e}"),
                }
            }
        }
        if want(SearchKind::Artist) {
            for (i, a) in r.artists.into_iter().enumerate() {
                let thin = a.artwork.is_empty() && a.genres.is_empty() && a.bio.is_none();
                match self.ingest_artist_inner(plugin, &a, thin).await {
                    Ok(x) => b.artists.push((i, x)),
                    Err(e) => tracing::warn!(plugin = %plugin, "artist skipped: {e}"),
                }
            }
        }
        if want(SearchKind::Playlist) {
            let mut seen = HashSet::new();
            for p in r.playlists {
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
        b
    }

    /// Re-merge the local library rows (cheap once merged this session).
    async fn load_local(
        &self,
        raw: &LibrarySearchResults,
        want: &(dyn Fn(SearchKind) -> bool + Sync),
    ) -> Result<Local> {
        let mut l = Local::default();
        if want(SearchKind::Track) {
            for row in raw.tracks.iter().cloned() {
                l.tracks.push(self.load_track(row).await?);
            }
        }
        if want(SearchKind::Album) {
            for row in raw.albums.iter().cloned() {
                l.albums.push(self.load_album(row).await?);
            }
        }
        if want(SearchKind::Artist) {
            for row in raw.artists.iter().cloned() {
                l.artists.push(self.load_artist(row).await?);
            }
        }
        Ok(l)
    }

    /// Merge, rank, hide and trim. `batches` are in provider order, then the
    /// local rows vote last (as the unbudgeted search always did).
    async fn assemble(
        &self,
        batches: &[Option<Batch>],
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
                tracks.vote(t.id.clone(), *i, t.clone());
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

        for t in tracks.sorted() {
            if out.tracks.len() >= lim {
                break;
            }
            if !self.hidden_fast(&t, hidden).await? {
                out.tracks.push(t);
            }
        }
        out.albums = albums
            .sorted()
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
        out.artists = artists
            .sorted()
            .into_iter()
            .filter(|a| !hidden.blocked.contains(&a.id))
            .take(lim)
            .collect();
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
        for (idx, id) in ids.iter().cloned().enumerate() {
            let sources = self.sources.clone();
            let q = query.clone();
            set.spawn(async move {
                let t = Instant::now();
                let call = sources.search_all(&q, Some(vec![id.clone()]));
                let res = match budget {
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
        let mut pending: Vec<PluginId> = ids.clone();
        let mut batches: Vec<Option<Batch>> = ids.iter().map(|_| None).collect();
        let mut local = Local::default();
        let mut listening = true;
        if emit.is_some() {
            local = self.load_local(&read_raw().await, &want).await?;
            if !ids.is_empty() {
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

        while listening {
            let Some(joined) = set.join_next().await else {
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
                    failed.push(PluginFailure {
                        plugin_name: name_of(&id),
                        plugin_id: id.clone(),
                        reason: e.to_string(),
                    });
                }
                Some(Ok(r)) => {
                    let n = r.tracks.len() + r.albums.len() + r.artists.len() + r.playlists.len();
                    tracing::info!(ms, plugin = %id, results = n, "plugin search");
                    batches[idx] = Some(self.ingest_batch(&id, r, &want).await);
                }
            }
            if pending.is_empty() {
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

        // Final: local rows re-merged after the ingests, as the plain search did.
        let local = self.load_local(&read_raw().await, &want).await?;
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

/// Longest an interactive search (the Search screen) waits for one plugin.
pub const INTERACTIVE_SEARCH_BUDGET: Duration = Duration::from_secs(4);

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

/// What one plugin gave, ingested. Each item keeps its rank in the plugin's list.
#[derive(Default)]
struct Batch {
    tracks: Vec<(usize, Track)>,
    albums: Vec<(usize, Album)>,
    artists: Vec<(usize, Artist)>,
    playlists: Vec<RemotePlaylist>,
}
