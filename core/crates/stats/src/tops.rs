//! Top lists. Ids are resolved through the library store so merged entities
//! count together; anything that no longer resolves is skipped.

use crate::aggregate::event_ms;
use crate::format::format_duration;
use crate::period::local_date;
use chrono::Datelike;
use serene_types::traits::LibraryStore;
use serene_types::{Album, Artist, Genre, PlayEvent, Result, SereneId, TopEntry, Track};
use std::collections::{BTreeSet, HashMap};

struct Acc<T> {
    item: T,
    plays: u32,
    ms: u64,
}

impl<T> Acc<T> {
    fn new(item: T) -> Self {
        Acc {
            item,
            plays: 0,
            ms: 0,
        }
    }
}

/// Plays desc, then time desc, then key asc; rank is 1-based.
fn rank<T>(acc: HashMap<String, Acc<T>>, limit: u32) -> Vec<TopEntry<T>> {
    let mut v: Vec<(String, Acc<T>)> = acc.into_iter().collect();
    v.sort_by(|a, b| {
        b.1.plays
            .cmp(&a.1.plays)
            .then(b.1.ms.cmp(&a.1.ms))
            .then(a.0.cmp(&b.0))
    });
    v.truncate(limit as usize);
    v.into_iter()
        .enumerate()
        .map(|(i, (_, a))| TopEntry {
            rank: i as u32 + 1,
            item: a.item,
            plays: a.plays,
            time: format_duration(a.ms),
        })
        .collect()
}

/// Looks entities up once and remembers the answer.
pub struct Resolver<'a> {
    library: &'a dyn LibraryStore,
    /// Keyed by the id stored in the event; the value is the surviving track.
    tracks: HashMap<SereneId, Option<Track>>,
    artists: HashMap<SereneId, Option<Artist>>,
    albums: HashMap<SereneId, Option<Album>>,
    /// Every album of an artist.
    albums_by: HashMap<SereneId, Vec<Album>>,
}

impl<'a> Resolver<'a> {
    pub fn new(library: &'a dyn LibraryStore) -> Self {
        Resolver {
            library,
            tracks: HashMap::new(),
            artists: HashMap::new(),
            albums: HashMap::new(),
            albums_by: HashMap::new(),
        }
    }

    /// Resolve every track id in `events` (batch first, one by one if the
    /// batch skipped any so the answers can still be matched to ids).
    pub async fn load_tracks(&mut self, events: &[PlayEvent]) -> Result<()> {
        let ids: Vec<SereneId> = events
            .iter()
            .map(|e| e.track_id.clone())
            .filter(|id| !self.tracks.contains_key(id))
            .collect::<BTreeSet<_>>()
            .into_iter()
            .collect();
        if ids.is_empty() {
            return Ok(());
        }
        let batch = self.library.tracks(&ids).await?;
        if batch.len() == ids.len() {
            for (id, t) in ids.into_iter().zip(batch) {
                self.tracks.insert(id, Some(t));
            }
        } else {
            // Only a merged or missing one needs a look of its own.
            let mut by_id: HashMap<SereneId, Track> =
                batch.into_iter().map(|t| (t.id.clone(), t)).collect();
            for id in ids {
                let t = match by_id.remove(&id) {
                    Some(t) => Some(t),
                    None => self.library.track(&id).await?,
                };
                self.tracks.insert(id, t);
            }
        }
        Ok(())
    }

    fn track_of(&self, e: &PlayEvent) -> Option<&Track> {
        self.tracks.get(&e.track_id).and_then(Option::as_ref)
    }

    async fn artist(&mut self, id: &SereneId) -> Result<Option<Artist>> {
        if !self.artists.contains_key(id) {
            let a = self.library.artist(id).await?;
            self.artists.insert(id.clone(), a);
        }
        Ok(self.artists.get(id).cloned().flatten())
    }

    async fn album(&mut self, id: &SereneId) -> Result<Option<Album>> {
        if !self.albums.contains_key(id) {
            let a = self.library.album(id).await?;
            self.albums.insert(id.clone(), a);
        }
        Ok(self.albums.get(id).cloned().flatten())
    }

    pub fn top_tracks(&self, events: &[PlayEvent], limit: u32) -> Vec<TopEntry<Track>> {
        let mut acc: HashMap<String, Acc<Track>> = HashMap::new();
        for e in events {
            let Some(t) = self.track_of(e) else { continue };
            let a = acc
                .entry(t.id.0.clone())
                .or_insert_with(|| Acc::new(t.clone()));
            a.plays += 1;
            a.ms += event_ms(e);
        }
        rank(acc, limit)
    }

    /// Main (non-featured) credits only.
    pub async fn top_artists(
        &mut self,
        events: &[PlayEvent],
        limit: u32,
    ) -> Result<Vec<TopEntry<Artist>>> {
        let mut acc: HashMap<String, Acc<Artist>> = HashMap::new();
        // Cover pictures of the songs played for each artist: an artist's
        // "photo" that is one of them is a cover, not a photo.
        let mut covers: HashMap<String, BTreeSet<String>> = HashMap::new();
        for e in events {
            let (mut pics, album_id) = match self.track_of(e) {
                Some(t) => (
                    t.artwork_url.iter().cloned().collect::<Vec<_>>(),
                    t.album_id.clone(),
                ),
                None => continue,
            };
            if let Some(al) = album_id {
                if let Some(a) = self.album(&al).await? {
                    pics.extend(a.artwork_url);
                }
            }
            let ids: Vec<SereneId> = match self.track_of(e) {
                Some(t) => t
                    .artists
                    .iter()
                    .filter(|c| !c.featured)
                    .map(|c| c.artist_id.clone())
                    .collect(),
                None => continue,
            };
            let mut seen = BTreeSet::new();
            for id in ids {
                let Some(artist) = self.artist(&id).await? else {
                    continue;
                };
                // Two credits that merged into one artist count once per play.
                if !seen.insert(artist.id.0.clone()) {
                    continue;
                }
                let key = artist.id.0.clone();
                covers
                    .entry(key.clone())
                    .or_default()
                    .extend(pics.iter().cloned());
                let a = acc.entry(key).or_insert_with(|| Acc::new(artist));
                a.plays += 1;
                a.ms += event_ms(e);
            }
        }
        Ok(rank(acc, limit)
            .into_iter()
            .map(|mut t| {
                let cover = t
                    .item
                    .artwork_url
                    .as_ref()
                    .is_some_and(|u| covers.get(&t.item.id.0).is_some_and(|c| c.contains(u)));
                if cover {
                    t.item.artwork_url = None;
                }
                t
            })
            .collect())
    }

    pub async fn top_albums(
        &mut self,
        events: &[PlayEvent],
        limit: u32,
    ) -> Result<Vec<TopEntry<Album>>> {
        let mut acc: HashMap<String, Acc<Album>> = HashMap::new();
        let (mut no_track, mut no_album, mut album_gone, mut by_title) = (0u32, 0u32, 0u32, 0u32);
        for e in events {
            let Some(t) = self.track_of(e) else {
                no_track += 1;
                continue;
            };
            let (album_id, title, artist) = (
                t.album_id.clone(),
                t.album_title.clone(),
                t.artists
                    .iter()
                    .find(|c| !c.featured)
                    .map(|c| c.artist_id.clone()),
            );
            let album = match album_id {
                Some(id) => self.album(&id).await?,
                None => None,
            };
            // A song stored with an album name but no album link: find the
            // album by that name among the main artist's albums.
            let album = match (album, title, artist) {
                (Some(a), _, _) => Some(a),
                (None, Some(title), Some(artist)) if !title.trim().is_empty() => {
                    let want = title.trim().to_lowercase();
                    if !self.albums_by.contains_key(&artist) {
                        let all = self.library.artist_albums(&artist).await?;
                        self.albums_by.insert(artist.clone(), all);
                    }
                    let found = self.albums_by[&artist]
                        .iter()
                        .find(|a| a.title.trim().to_lowercase() == want)
                        .cloned();
                    by_title += u32::from(found.is_some());
                    found
                }
                (None, _, _) => None,
            };
            let Some(album) = album else {
                if self.track_of(e).is_some_and(|t| t.album_id.is_none()) {
                    no_album += 1;
                } else {
                    album_gone += 1;
                }
                continue;
            };
            let a = acc
                .entry(album.id.0.clone())
                .or_insert_with(|| Acc::new(album));
            a.plays += 1;
            a.ms += event_ms(e);
        }
        if acc.is_empty() && !events.is_empty() {
            tracing::info!(
                plays = events.len(),
                no_track,
                no_album,
                album_gone,
                "stats: plays found but no album among them"
            );
        } else if by_title > 0 {
            tracing::info!(
                by_title,
                "stats: albums found by name for songs with no album link"
            );
        }
        Ok(rank(acc, limit))
    }

    /// Genres of the played track, merged case-insensitively (first-seen
    /// spelling wins); a track counts once per play per genre.
    pub fn top_genres(&self, events: &[PlayEvent], limit: u32) -> Vec<TopEntry<Genre>> {
        let mut acc: HashMap<String, Acc<Genre>> = HashMap::new();
        for e in events {
            let Some(t) = self.track_of(e) else { continue };
            let mut seen = BTreeSet::new();
            for g in &t.genres {
                let name = g.trim();
                let key = name.to_lowercase();
                if key.is_empty() || !seen.insert(key.clone()) {
                    continue;
                }
                let a = acc.entry(key).or_insert_with(|| {
                    Acc::new(Genre {
                        name: name.to_string(),
                    })
                });
                a.plays += 1;
                a.ms += event_ms(e);
            }
        }
        rank(acc, limit)
    }

    /// Number of main artists whose first-ever play (events must be
    /// oldest-first) falls in local year `year`.
    pub async fn new_artists_in(&mut self, events: &[PlayEvent], year: i32) -> Result<u32> {
        let mut first: HashMap<String, i32> = HashMap::new();
        for e in events {
            let ids: Vec<SereneId> = match self.track_of(e) {
                Some(t) => t
                    .artists
                    .iter()
                    .filter(|c| !c.featured)
                    .map(|c| c.artist_id.clone())
                    .collect(),
                None => continue,
            };
            let y = local_date(e.started_at, e.tz_offset_min).year();
            for id in ids {
                if let Some(a) = self.artist(&id).await? {
                    first.entry(a.id.0).or_insert(y);
                }
            }
        }
        Ok(first.values().filter(|y| **y == year).count() as u32)
    }
}
