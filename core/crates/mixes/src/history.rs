//! Play history, as the mixes see it: never private, never hidden.

use crate::MixService;
use crate::common::DAY_MS;
use serene_types::{PlayEvent, Result, SereneId, TimeRange, Track, UnixMs};
use std::collections::{HashMap, HashSet};

/// One song's play summary.
#[derive(Clone)]
pub(crate) struct Played {
    pub track: Track,
    pub count: u32,
    pub last: UnixMs,
    /// Recency-weighted play count (half-life 30 days).
    pub weight: f64,
}

pub(crate) struct History {
    /// Oldest first. No private events, no hidden songs, songs known to the library.
    pub events: Vec<PlayEvent>,
    pub tracks: HashMap<SereneId, Track>,
    /// UTC offset of the most recent play (0 with no history).
    pub tz: i32,
}

impl History {
    /// Summaries for events passing `keep`, most played first (ties: most
    /// recent play, then title, then id).
    pub fn played(&self, now: UnixMs, keep: impl Fn(&PlayEvent) -> bool) -> Vec<Played> {
        // Keyed by the surviving track id, so plays of merged ids count together.
        let mut acc: HashMap<&SereneId, (&Track, u32, UnixMs, f64)> = HashMap::new();
        for e in self.events.iter().filter(|e| keep(e)) {
            let Some(t) = self.tracks.get(&e.track_id) else {
                continue;
            };
            let age_days = (now - e.started_at).max(0) as f64 / DAY_MS as f64;
            let w = 0.5f64.powf(age_days / 30.0);
            let x = acc.entry(&t.id).or_insert((t, 0, e.started_at, 0.0));
            x.1 += 1;
            x.2 = x.2.max(e.started_at);
            x.3 += w;
        }
        let mut out: Vec<Played> = acc
            .into_values()
            .map(|(t, count, last, weight)| Played {
                track: t.clone(),
                count,
                last,
                weight,
            })
            .collect();
        out.sort_by(|a, b| {
            b.count
                .cmp(&a.count)
                .then(b.last.cmp(&a.last))
                .then(a.track.title.cmp(&b.track.title))
                .then(a.track.id.cmp(&b.track.id))
        });
        out
    }
}

impl MixService {
    /// Load non-private history in `range` (private events are dropped again
    /// here in case a store hands them over), without hidden songs.
    pub(crate) async fn load_history(&self, range: TimeRange) -> Result<History> {
        let mut events: Vec<PlayEvent> = self
            .library
            .play_events(range, false)
            .await?
            .into_iter()
            .filter(|e| !e.private)
            .collect();
        events.sort_by(|a, b| a.started_at.cmp(&b.started_at).then(a.id.cmp(&b.id)));
        let tz = events.last().map(|e| e.tz_offset_min).unwrap_or(0);

        let mut ids: Vec<SereneId> = Vec::new();
        let mut seen = HashSet::new();
        for e in &events {
            if seen.insert(e.track_id.clone()) {
                ids.push(e.track_id.clone());
            }
        }
        // Map each id in the events to its (possibly merged) track. The batch
        // answer is used when it gives one track per id; otherwise ids are
        // looked up one by one so answers can be matched to ids.
        let batch = self.library.tracks(&ids).await?;
        let resolved: Vec<(SereneId, Track)> = if batch.len() == ids.len() {
            ids.into_iter().zip(batch).collect()
        } else {
            let mut v = Vec::new();
            for id in ids {
                if let Some(t) = self.library.track(&id).await? {
                    v.push((id, t));
                }
            }
            v
        };
        let mut hidden: HashMap<SereneId, bool> = HashMap::new();
        let mut tracks = HashMap::new();
        for (id, t) in resolved {
            let h = match hidden.get(&t.id) {
                Some(h) => *h,
                None => {
                    let h = self.library.is_track_hidden(&t.id).await?;
                    hidden.insert(t.id.clone(), h);
                    h
                }
            };
            if !h {
                tracks.insert(id, t);
            }
        }
        events.retain(|e| tracks.contains_key(&e.track_id));
        Ok(History { events, tracks, tz })
    }

    /// Local UTC offset to use for "today": the most recent play's, else 0.
    pub(crate) async fn tz_offset(&self) -> Result<i32> {
        Ok(self
            .library
            .play_events(TimeRange::all(), false)
            .await?
            .into_iter()
            .filter(|e| !e.private)
            .max_by_key(|e| e.started_at)
            .map(|e| e.tz_offset_min)
            .unwrap_or(0))
    }
}
