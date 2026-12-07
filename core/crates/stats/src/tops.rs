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
}

impl<'a> Resolver<'a> {
    pub fn new(library: &'a dyn LibraryStore) -> Self {
        Resolver {
            library,
            tracks: HashMap::new(),
            artists: HashMap::new(),
            albums: HashMap::new(),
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
            for id in ids {
                let t = self.library.track(&id).await?;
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
            let mut seen = BTreeSet::new();
            for id in ids {
                let Some(artist) = self.artist(&id).await? else {
                    continue;
                };
                // Two credits that merged into one artist count once per play.
                if !seen.insert(artist.id.0.clone()) {
                    continue;
                }
                let a = acc
                    .entry(artist.id.0.clone())
                    .or_insert_with(|| Acc::new(artist));
                a.plays += 1;
                a.ms += event_ms(e);
            }
        }
        Ok(rank(acc, limit))
    }

    pub async fn top_albums(
        &mut self,
        events: &[PlayEvent],
        limit: u32,
    ) -> Result<Vec<TopEntry<Album>>> {
        let mut acc: HashMap<String, Acc<Album>> = HashMap::new();
        for e in events {
            let Some(album_id) = self.track_of(e).and_then(|t| t.album_id.clone()) else {
                continue;
            };
            let Some(album) = self.album(&album_id).await? else {
                continue;
            };
            let a = acc
                .entry(album.id.0.clone())
                .or_insert_with(|| Acc::new(album));
            a.plays += 1;
            a.ms += event_ms(e);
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
