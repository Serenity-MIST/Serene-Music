//! Small shared helpers: local dates, mix construction, soft error handling.

use chrono::{DateTime, NaiveDate, NaiveDateTime};
use serene_types::{ArtistCredit, Mix, MixKind, Result, Track, UnixMs};

pub(crate) const DAY_MS: i64 = 86_400_000;

/// Local date-time of a unix-ms time shifted by `tz_offset_min`.
pub(crate) fn local_dt(at_ms: UnixMs, tz_offset_min: i32) -> NaiveDateTime {
    DateTime::from_timestamp_millis(at_ms + i64::from(tz_offset_min) * 60_000)
        .unwrap_or_default()
        .naive_utc()
}

/// Local calendar date of a unix-ms time shifted by `tz_offset_min`.
pub(crate) fn local_date(at_ms: UnixMs, tz_offset_min: i32) -> NaiveDate {
    local_dt(at_ms, tz_offset_min).date()
}

/// The main (first non-featured) credited artist.
pub(crate) fn main_artist(t: &Track) -> Option<&ArtistCredit> {
    t.artists.iter().find(|c| !c.featured).or(t.artists.first())
}

/// Treat an error from an optional data source as "no extra data".
pub(crate) fn soft<T: Default>(what: &str, r: Result<T>) -> T {
    match r {
        Ok(v) => v,
        Err(e) => {
            tracing::warn!("mixes: {what} failed, carrying on without it: {e}");
            T::default()
        }
    }
}

/// True when a mix has nothing to show (also used for retired daily slots).
pub(crate) fn is_empty(m: &Mix) -> bool {
    m.tracks.is_empty() && m.albums.is_empty()
}

/// Stable display order: daily 1..6, top-songs, on-repeat, release-radar,
/// then everything else by id.
pub(crate) fn order_key(id: &str) -> (u8, u32, String) {
    if let Some(n) = id.strip_prefix("daily:") {
        return (0, n.parse().unwrap_or(u32::MAX), id.to_string());
    }
    if id.starts_with("top-songs:") {
        return (1, 0, id.to_string());
    }
    match id {
        "on-repeat" => (2, 0, String::new()),
        "release-radar" => (3, 0, String::new()),
        _ => (4, 0, id.to_string()),
    }
}

/// Build a mix: subtitle from the main artists, up to 4 distinct covers.
pub(crate) fn make_mix(
    id: String,
    kind: MixKind,
    title: String,
    tracks: Vec<Track>,
    albums: Vec<serene_types::Album>,
    generated_at: UnixMs,
) -> Mix {
    let mut counts: Vec<(String, usize)> = Vec::new();
    for t in &tracks {
        if let Some(a) = main_artist(t) {
            match counts.iter_mut().find(|(n, _)| *n == a.name) {
                Some(x) => x.1 += 1,
                None => counts.push((a.name.clone(), 1)),
            }
        }
    }
    counts.sort_by_key(|c| std::cmp::Reverse(c.1)); // stable: first seen wins ties
    let subtitle = match counts.len() {
        0 => None,
        1 => Some(counts[0].0.clone()),
        2 => Some(format!("{} and {}", counts[0].0, counts[1].0)),
        _ => Some(format!("{}, {} and more", counts[0].0, counts[1].0)),
    };
    let mut artwork_urls: Vec<String> = Vec::new();
    for u in tracks
        .iter()
        .filter_map(|t| t.artwork_url.clone())
        .chain(albums.iter().filter_map(|a| a.artwork_url.clone()))
    {
        if artwork_urls.len() < 4 && !artwork_urls.contains(&u) {
            artwork_urls.push(u);
        }
    }
    Mix {
        id,
        kind,
        title,
        subtitle,
        artwork_urls,
        tracks,
        albums,
        generated_at,
    }
}
