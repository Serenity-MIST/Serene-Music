//! "Less like this": songs the listener asked to hear less of. The list is
//! the synced setting [`LESS_KEY`], `{ "<track id>": { "n": times, "a":
//! "<artist id>", "at": ms } }`. Nothing is hidden: the song is suggested
//! less, and other songs by the same artist a little less.

use crate::common::main_artist;
use serde::{Deserialize, Serialize};
use serene_types::traits::LibraryStore;
use serene_types::{Result, Track, UnixMs};
use std::collections::{BTreeMap, HashMap};

/// Synced setting holding the songs to suggest less.
pub const LESS_KEY: &str = "moments.less";
/// Songs kept in the list; the oldest go first.
const MOST: usize = 500;

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
struct Entry {
    n: u32,
    a: String,
    at: UnixMs,
}

/// The list, ready to ask about a song.
#[derive(Debug, Clone, Default)]
pub struct Less {
    songs: HashMap<String, u32>,
    artists: HashMap<String, u32>,
}

impl Less {
    /// Asked for less of this very song.
    pub fn has(&self, t: &Track) -> bool {
        self.songs.contains_key(t.id.as_str())
    }

    /// 0 for a song nobody complained about; 1 and up for one of the list;
    /// up to 0.5 for other songs by an artist on it.
    pub fn weight(&self, t: &Track) -> f64 {
        if let Some(n) = self.songs.get(t.id.as_str()) {
            return f64::from(*n).min(3.0);
        }
        main_artist(t)
            .and_then(|c| self.artists.get(c.artist_id.as_str()))
            .map_or(0.0, |n| (f64::from(*n) * 0.15).min(0.5))
    }
}

async fn read(lib: &dyn LibraryStore) -> Result<BTreeMap<String, Entry>> {
    // A list that can't be read counts as empty.
    Ok(lib
        .setting(LESS_KEY)
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

pub async fn read_less(lib: &dyn LibraryStore) -> Result<Less> {
    let mut out = Less::default();
    for (id, e) in read(lib).await? {
        let n = e.n.max(1);
        if !e.a.is_empty() {
            *out.artists.entry(e.a).or_default() += n;
        }
        out.songs.insert(id, n);
    }
    Ok(out)
}

/// Suggest `t` less from now on (again: even less).
pub async fn add_less(lib: &dyn LibraryStore, t: &Track, now: UnixMs) -> Result<()> {
    let mut map = read(lib).await?;
    let e = map.entry(t.id.to_string()).or_default();
    e.n = e.n.saturating_add(1);
    e.at = now;
    e.a = main_artist(t).map_or(String::new(), |c| c.artist_id.to_string());
    while map.len() > MOST {
        let Some(oldest) = map
            .iter()
            .min_by_key(|(_, e)| e.at)
            .map(|(id, _)| id.clone())
        else {
            break;
        };
        map.remove(&oldest);
    }
    lib.set_setting(LESS_KEY, &serde_json::to_value(&map).unwrap_or_default())
        .await
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::MixService;
    use serene_types::fakes::FakeBundle;
    use serene_types::fakes::data::{self, sid};
    use serene_types::traits::Mixes;
    use serene_types::{RadioSeed, SereneId};

    #[tokio::test]
    async fn less_like_this_moves_a_song_to_the_end_of_the_radio() {
        let b = FakeBundle::sample();
        let svc = MixService::new(b.store.clone(), b.catalog.clone());
        let seed = RadioSeed::Track(sid(data::TRACK_01));
        let ids = |v: &[Track]| v.iter().map(|t| t.id.clone()).collect::<Vec<SereneId>>();
        let before = svc.radio(&seed, &[], 8).await.unwrap();
        let top = before[0].clone();
        add_less(b.store.as_ref(), &top, 1).await.unwrap();
        let after = svc.radio(&seed, &[], 8).await.unwrap();
        let at = ids(&after).iter().position(|i| *i == top.id);
        assert!(at.is_none_or(|i| i >= after.len() / 2), "still at {at:?}");
    }

    #[tokio::test]
    async fn the_list_counts_weighs_and_survives_rubbish() {
        let b = FakeBundle::sample();
        let lib = b.store.as_ref();
        let songs = data::sample_tracks();
        add_less(lib, &songs[0], 1).await.unwrap();
        add_less(lib, &songs[0], 2).await.unwrap();
        let less = read_less(lib).await.unwrap();
        assert!(less.has(&songs[0]) && !less.has(&songs[1]));
        assert_eq!(less.weight(&songs[0]), 2.0);
        // Same artist: a little. Another artist: nothing.
        assert!(less.weight(&songs[1]) > 0.0 && less.weight(&songs[1]) < 1.0);
        assert_eq!(less.weight(&songs[6]), 0.0);
        lib.set_setting(LESS_KEY, &serde_json::json!("rubbish"))
            .await
            .unwrap();
        assert!(!read_less(lib).await.unwrap().has(&songs[0]));
        add_less(lib, &songs[1], 3).await.unwrap();
        assert!(read_less(lib).await.unwrap().has(&songs[1]));
    }
}
