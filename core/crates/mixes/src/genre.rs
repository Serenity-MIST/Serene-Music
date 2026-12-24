//! "Mix from one genre" and the mood picker: songs from the user's own
//! library (liked and played), chosen by genre tags and tempo.
//!
//! These are plain functions over the library store, because the `Mixes`
//! trait is frozen. Snoozed and hidden songs are left out.

use crate::snooze::read_snoozes;
use serene_types::traits::LibraryStore;
use serene_types::{Page, Result, SereneId, TimeRange, Track, now_ms};
use std::collections::HashMap;

/// What the mood picker offers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Mood {
    Calm,
    Focus,
    Energy,
    Sad,
    Party,
}

impl Mood {
    /// "calm", "focus", "energy", "sad", "party" (any case).
    pub fn parse(s: &str) -> Option<Mood> {
        match s.trim().to_lowercase().as_str() {
            "calm" => Some(Mood::Calm),
            "focus" => Some(Mood::Focus),
            "energy" => Some(Mood::Energy),
            "sad" => Some(Mood::Sad),
            "party" => Some(Mood::Party),
            _ => None,
        }
    }

    /// Genre words that fit the mood, and the tempo (BPM) range that fits.
    fn hints(self) -> (&'static [&'static str], (u32, u32)) {
        match self {
            Mood::Calm => (
                &[
                    "ambient",
                    "chill",
                    "acoustic",
                    "classical",
                    "folk",
                    "lo-fi",
                    "lofi",
                    "piano",
                    "sleep",
                    "new age",
                    "easy listening",
                    "jazz",
                    "downtempo",
                ],
                (40, 100),
            ),
            Mood::Focus => (
                &[
                    "instrumental",
                    "lo-fi",
                    "lofi",
                    "classical",
                    "ambient",
                    "post-rock",
                    "jazz",
                    "electronic",
                    "study",
                    "minimal",
                    "downtempo",
                ],
                (70, 125),
            ),
            Mood::Energy => (
                &[
                    "rock",
                    "metal",
                    "punk",
                    "dance",
                    "edm",
                    "electronic",
                    "drum and bass",
                    "hip hop",
                    "hip-hop",
                    "rap",
                    "hardcore",
                    "techno",
                    "workout",
                ],
                (120, 220),
            ),
            Mood::Sad => (
                &[
                    "blues",
                    "soul",
                    "singer-songwriter",
                    "ballad",
                    "emo",
                    "sad",
                    "indie folk",
                    "melancholic",
                    "slowcore",
                    "torch",
                ],
                (40, 100),
            ),
            Mood::Party => (
                &[
                    "pop",
                    "dance",
                    "edm",
                    "hip hop",
                    "hip-hop",
                    "reggaeton",
                    "disco",
                    "house",
                    "latin",
                    "funk",
                    "party",
                    "club",
                    "afrobeat",
                ],
                (105, 200),
            ),
        }
    }
}

/// A song of the user's with how much they like it.
#[derive(Debug, Clone)]
pub struct PoolTrack {
    pub track: Track,
    pub liked: bool,
    pub plays: u32,
}

/// Liked and played songs, minus snoozed and hidden ones.
pub async fn library_pool(lib: &dyn LibraryStore) -> Result<Vec<PoolTrack>> {
    let mut by_id: HashMap<SereneId, PoolTrack> = HashMap::new();
    let mut order: Vec<SereneId> = Vec::new();
    for l in lib
        .liked_tracks(Page {
            limit: 10_000,
            offset: 0,
        })
        .await?
    {
        order.push(l.track.id.clone());
        by_id.insert(
            l.track.id.clone(),
            PoolTrack {
                track: l.track,
                liked: true,
                plays: 0,
            },
        );
    }
    let mut counts: HashMap<SereneId, u32> = HashMap::new();
    for e in lib.play_events(TimeRange::all(), false).await? {
        if e.skipped {
            continue;
        }
        *counts.entry(e.track_id.clone()).or_default() += 1;
    }
    let missing: Vec<SereneId> = counts
        .keys()
        .filter(|id| !by_id.contains_key(*id))
        .cloned()
        .collect();
    if !missing.is_empty() {
        for t in lib.tracks(&missing).await? {
            order.push(t.id.clone());
            by_id.insert(
                t.id.clone(),
                PoolTrack {
                    track: t,
                    liked: false,
                    plays: 0,
                },
            );
        }
    }
    let now = now_ms();
    let snoozed: Vec<String> = read_snoozes(lib)
        .await
        .unwrap_or_default()
        .into_iter()
        .filter(|(_, until)| *until > now)
        .map(|(id, _)| id)
        .collect();
    let mut out = Vec::new();
    for id in order {
        let Some(mut p) = by_id.remove(&id) else {
            continue;
        };
        p.plays = counts.get(&id).copied().unwrap_or(0);
        if snoozed.iter().any(|s| s == id.as_str())
            || lib.is_track_hidden(&id).await.unwrap_or(false)
        {
            continue;
        }
        out.push(p);
    }
    Ok(out)
}

fn norm(s: &str) -> String {
    s.trim().to_lowercase().replace(['&', '_'], " ")
}

fn genre_matches(track_genre: &str, wanted: &str) -> bool {
    let (g, w) = (norm(track_genre), norm(wanted));
    !w.is_empty() && (g == w || g.contains(&w) || (g.len() >= 4 && w.contains(&g)))
}

/// Best first: liked, then most played, then title (stable and repeatable).
fn rank(v: &mut [&PoolTrack]) {
    v.sort_by(|a, b| {
        b.liked
            .cmp(&a.liked)
            .then(b.plays.cmp(&a.plays))
            .then(a.track.title.cmp(&b.track.title))
            .then(a.track.id.as_str().cmp(b.track.id.as_str()))
    });
}

/// Songs from the pool that carry `genre` ("rock" also finds "Indie Rock").
/// `limit` 0 means 30.
pub fn genre_mix_from(pool: &[PoolTrack], genre: &str, limit: u32) -> Vec<Track> {
    let limit = if limit == 0 { 30 } else { limit as usize };
    let mut v: Vec<&PoolTrack> = pool
        .iter()
        .filter(|p| p.track.genres.iter().any(|g| genre_matches(g, genre)))
        .collect();
    rank(&mut v);
    v.into_iter().take(limit).map(|p| p.track.clone()).collect()
}

/// How well a song fits a mood: genre words count most, tempo adds or takes
/// away. Songs with no genre and no tempo score 0 and are left out.
fn mood_score(t: &Track, mood: Mood) -> i32 {
    let (words, (lo, hi)) = mood.hints();
    let genre_hit = t
        .genres
        .iter()
        .any(|g| words.iter().any(|w| genre_matches(g, w)));
    let mut s = if genre_hit { 2 } else { 0 };
    if let Some(b) = t.bpm.filter(|b| *b > 0) {
        if b >= lo && b <= hi {
            s += 1;
        } else if b + 25 < lo || b > hi + 25 {
            s -= 2;
        }
    }
    s
}

/// A guess at how lively a song is (0 calm to 1 party) from its genre tags
/// and tempo, for songs whose sound was not worked out. None without either.
pub fn energy_from_tags(t: &Track) -> Option<f64> {
    let hit = |m: Mood| {
        t.genres
            .iter()
            .any(|g| m.hints().0.iter().any(|w| genre_matches(g, w)))
    };
    let calm = hit(Mood::Calm) || hit(Mood::Sad);
    let lively = hit(Mood::Energy) || hit(Mood::Party);
    let tag = match (calm, lively) {
        (true, false) => Some(0.25),
        (false, true) => Some(0.75),
        (true, true) => Some(0.5),
        (false, false) => None,
    };
    // 60 beats a minute is as calm as it gets, 160 as lively.
    let pace = t
        .bpm
        .filter(|b| *b > 0)
        .map(|b| ((f64::from(b) - 60.0) / 100.0).clamp(0.0, 1.0));
    match (tag, pace) {
        (Some(a), Some(b)) => Some((a + b) / 2.0),
        (a, b) => a.or(b),
    }
}

/// Songs from the pool for a mood, using genre tags and tempo when known.
/// `limit` 0 means 30.
pub fn mood_mix_from(pool: &[PoolTrack], mood: Mood, limit: u32) -> Vec<Track> {
    let limit = if limit == 0 { 30 } else { limit as usize };
    let mut scored: Vec<(i32, &PoolTrack)> = pool
        .iter()
        .map(|p| (mood_score(&p.track, mood), p))
        .filter(|(s, p)| *s >= 2 || (*s == 1 && p.track.genres.is_empty()))
        .collect();
    scored.sort_by(|(sa, a), (sb, b)| {
        sb.cmp(sa)
            .then(b.liked.cmp(&a.liked))
            .then(b.plays.cmp(&a.plays))
            .then(a.track.id.as_str().cmp(b.track.id.as_str()))
    });
    scored
        .into_iter()
        .take(limit)
        .map(|(_, p)| p.track.clone())
        .collect()
}

/// `genre_mix_from` over the library.
pub async fn genre_mix(lib: &dyn LibraryStore, genre: &str, limit: u32) -> Result<Vec<Track>> {
    Ok(genre_mix_from(&library_pool(lib).await?, genre, limit))
}

/// `mood_mix_from` over the library.
pub async fn mood_mix(lib: &dyn LibraryStore, mood: Mood, limit: u32) -> Result<Vec<Track>> {
    Ok(mood_mix_from(&library_pool(lib).await?, mood, limit))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(id: &str, genres: &[&str], bpm: Option<u32>, liked: bool, plays: u32) -> PoolTrack {
        PoolTrack {
            track: Track {
                id: SereneId::from(id),
                title: id.into(),
                genres: genres.iter().map(|g| g.to_string()).collect(),
                bpm,
                ..Default::default()
            },
            liked,
            plays,
        }
    }

    fn ids(v: &[Track]) -> Vec<&str> {
        v.iter().map(|t| t.id.as_str()).collect()
    }

    #[test]
    fn genre_mix_matches_partial_names_and_ranks_liked_then_played() {
        let pool = vec![
            p("a", &["Indie Rock"], None, false, 9),
            p("b", &["rock"], None, true, 1),
            p("c", &["Jazz"], None, true, 50),
            p("d", &["Rock", "Pop"], None, false, 2),
        ];
        assert_eq!(ids(&genre_mix_from(&pool, "rock", 30)), ["b", "a", "d"]);
        assert_eq!(ids(&genre_mix_from(&pool, "ROCK", 2)), ["b", "a"]);
        assert!(genre_mix_from(&pool, "metal", 30).is_empty());
        assert!(genre_mix_from(&pool, "", 30).is_empty());
    }

    #[test]
    fn mood_uses_genre_and_tempo_and_skips_clear_misfits() {
        let pool = vec![
            p("calm1", &["Ambient"], Some(70), false, 0),
            p("calm2", &["Folk"], None, false, 0),
            p("fast", &["Metal"], Some(180), false, 0),
            p("slow_metal", &["Metal"], Some(60), false, 0),
            p("untagged_fit", &[], Some(90), false, 0),
            p("untagged_none", &[], None, false, 0),
        ];
        let calm = mood_mix_from(&pool, Mood::Calm, 10);
        assert_eq!(ids(&calm), ["calm1", "calm2", "untagged_fit"]);
        let energy = mood_mix_from(&pool, Mood::Energy, 10);
        // a metal song at 60 BPM is too slow for energy, and untagged 90 BPM is too
        // slow too
        assert_eq!(ids(&energy), ["fast"]);
        assert!(!ids(&mood_mix_from(&pool, Mood::Party, 10)).contains(&"calm1"));
    }

    #[test]
    fn moods_parse() {
        assert_eq!(Mood::parse(" Calm "), Some(Mood::Calm));
        assert_eq!(Mood::parse("party"), Some(Mood::Party));
        assert_eq!(Mood::parse("angry"), None);
    }

    #[test]
    fn energy_is_guessed_from_tags_and_tempo() {
        let e = |g: &[&str], bpm| energy_from_tags(&p("x", g, bpm, false, 0).track);
        assert_eq!(e(&["Ambient"], None), Some(0.25));
        assert_eq!(e(&["Techno"], None), Some(0.75));
        assert_eq!(e(&[], Some(160)), Some(1.0));
        assert!(e(&["Ambient"], Some(70)).unwrap() < 0.2);
        assert_eq!(e(&[], None), None);
        assert_eq!(e(&["Zydeco"], Some(0)), None);
    }
}
