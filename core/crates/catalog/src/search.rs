//! Combined search: every plugin plus the local store, ingested, merged,
//! de-duplicated by Serene id and ranked.

use crate::service::CatalogService;
use serene_types::traits::Catalog;
use serene_types::*;
use std::collections::{HashMap, HashSet};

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

    pub(crate) async fn search_impl(
        &self,
        text: &str,
        kinds: &[SearchKind],
        limit: u32,
    ) -> Result<SearchResults> {
        let text = text.trim();
        let mut out = SearchResults::default();
        if text.is_empty() || limit == 0 {
            return Ok(out);
        }
        let kinds: Vec<SearchKind> = if kinds.is_empty() {
            SearchKind::ALL.to_vec()
        } else {
            kinds.to_vec()
        };
        let want = |k: SearchKind| kinds.contains(&k);
        let blocked = self.blocked_artists().await?;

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
        let results = match self.sources.search_all(&query, None).await {
            Ok(r) => r,
            Err(e) => {
                tracing::warn!("search across plugins failed: {e}");
                Vec::new()
            }
        };

        let mut tracks = Ranked::new();
        let mut albums = Ranked::new();
        let mut artists = Ranked::new();
        let mut seen_playlists = HashSet::new();
        for (plugin, res) in results {
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    tracing::warn!(plugin = %plugin, "search skipped: {e}");
                    continue;
                }
            };
            if want(SearchKind::Track) {
                for (i, t) in r.tracks.into_iter().enumerate() {
                    let item = ProviderTrackRef {
                        plugin_id: plugin.clone(),
                        track: t,
                    };
                    match self.ingest_track(&item).await {
                        Ok(x) => tracks.vote(x.id.clone(), i, x),
                        Err(e) => tracing::warn!(plugin = %plugin, "track skipped: {e}"),
                    }
                }
            }
            if want(SearchKind::Album) {
                for (i, a) in r.albums.into_iter().enumerate() {
                    match self.ingest_album(&plugin, &a).await {
                        Ok(x) => albums.vote(x.id.clone(), i, x),
                        Err(e) => tracing::warn!(plugin = %plugin, "album skipped: {e}"),
                    }
                }
            }
            if want(SearchKind::Artist) {
                for (i, a) in r.artists.into_iter().enumerate() {
                    match self.ingest_artist(&plugin, &a).await {
                        Ok(x) => artists.vote(x.id.clone(), i, x),
                        Err(e) => tracing::warn!(plugin = %plugin, "artist skipped: {e}"),
                    }
                }
            }
            if want(SearchKind::Playlist) {
                for p in r.playlists {
                    if seen_playlists.insert((plugin.clone(), p.id.clone())) {
                        out.playlists.push(RemotePlaylist {
                            plugin_id: plugin.clone(),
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
        }

        // What the library already has, so search works offline too.
        match self
            .library
            .search(text, limit.saturating_mul(2).clamp(1, 100))
            .await
        {
            Ok(local) => {
                if want(SearchKind::Track) {
                    for (i, row) in local.tracks.into_iter().enumerate() {
                        let t = self.load_track(row).await?;
                        tracks.vote(t.id.clone(), i, t);
                    }
                }
                if want(SearchKind::Album) {
                    for (i, row) in local.albums.into_iter().enumerate() {
                        let a = self.load_album(row).await?;
                        albums.vote(a.id.clone(), i, a);
                    }
                }
                if want(SearchKind::Artist) {
                    for (i, row) in local.artists.into_iter().enumerate() {
                        let a = self.load_artist(row).await?;
                        artists.vote(a.id.clone(), i, a);
                    }
                }
            }
            Err(e) => tracing::warn!("library search failed: {e}"),
        }

        let lim = limit as usize;
        for t in tracks.sorted() {
            if out.tracks.len() >= lim {
                break;
            }
            if !self.track_is_hidden(&t, &blocked).await? {
                out.tracks.push(t);
            }
        }
        out.albums = albums
            .sorted()
            .into_iter()
            .filter(|a| !a.artists.iter().any(|c| blocked.contains(&c.artist_id)))
            .take(lim)
            .collect();
        out.artists = artists
            .sorted()
            .into_iter()
            .filter(|a| !blocked.contains(&a.id))
            .take(lim)
            .collect();
        out.playlists.truncate(lim);
        Ok(out)
    }
}
