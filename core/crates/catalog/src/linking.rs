//! Pure matching rules used when linking a provider item to an existing
//! Serene entry (no store access here).

use crate::normalise::{TitleKey, normalise, title_key, title_similarity};
use serene_types::{Album, MatchMethod, ProviderAlbum, ProviderTrack, Track};

/// Two lengths this close (ms) count as the same recording.
pub const LENGTH_TOLERANCE_MS: u64 = 3000;
/// Confidence of an ISRC link.
pub const CONF_ISRC: f32 = 1.0;
/// Confidence of an MBID / UPC link.
pub const CONF_ID: f32 = 0.98;
/// Confidence of an exact-name artist link.
pub const CONF_ARTIST_NAME: f32 = 0.85;
/// Confidence of a title + artist match when a length is missing.
pub const CONF_NO_LENGTH: f32 = 0.7;

/// What the fuzzy matcher compares for one song.
#[derive(Debug, Clone)]
pub struct TrackFacts {
    pub title: TitleKey,
    pub artist: String,
    pub duration_ms: Option<u64>,
}

impl TrackFacts {
    pub fn of_provider(t: &ProviderTrack) -> Self {
        TrackFacts {
            title: title_key(&t.title, false),
            artist: t
                .artists
                .first()
                .map(|a| normalise(&a.name))
                .unwrap_or_default(),
            duration_ms: t.duration_ms.filter(|d| *d > 0),
        }
    }

    pub fn of_track(t: &Track) -> Self {
        let artist = t
            .artists
            .first()
            .map(|a| normalise(&a.name))
            .unwrap_or_else(|| normalise(&t.artist_display));
        TrackFacts {
            title: title_key(&t.title, false),
            artist,
            duration_ms: t.duration_ms.filter(|d| *d > 0),
        }
    }
}

/// Fuzzy "same recording" score, or `None` when they are different songs.
///
/// Needs an equal main artist and similar titles with the same version tags.
/// With both lengths, they must be within [`LENGTH_TOLERANCE_MS`]: score is
/// 0.75..=0.95. If either length is missing, titles must be exactly equal and
/// the score is [`CONF_NO_LENGTH`].
pub fn fuzzy_track_score(a: &TrackFacts, b: &TrackFacts) -> Option<f32> {
    if a.artist.is_empty() || a.artist != b.artist {
        return None;
    }
    let sim = title_similarity(&a.title, &b.title)?;
    match (a.duration_ms, b.duration_ms) {
        (Some(x), Some(y)) => {
            let diff = x.abs_diff(y);
            if diff > LENGTH_TOLERANCE_MS {
                return None;
            }
            Some(0.75 + 0.2 * sim * (1.0 - 0.5 * diff as f32 / LENGTH_TOLERANCE_MS as f32))
        }
        _ => (sim >= 1.0).then_some(CONF_NO_LENGTH),
    }
}

/// What the fuzzy matcher compares for one album.
#[derive(Debug, Clone)]
pub struct AlbumFacts {
    pub title: TitleKey,
    pub artist: String,
}

impl AlbumFacts {
    pub fn of_provider(a: &ProviderAlbum) -> Self {
        AlbumFacts {
            title: title_key(&a.title, true),
            artist: a
                .artists
                .first()
                .map(|x| normalise(&x.name))
                .unwrap_or_default(),
        }
    }

    pub fn of_album(a: &Album) -> Self {
        AlbumFacts {
            title: title_key(&a.title, true),
            artist: a
                .artists
                .first()
                .map(|x| normalise(&x.name))
                .unwrap_or_else(|| normalise(&a.artist_display)),
        }
    }
}

/// Fuzzy "same album" score (title + main artist), 0.0..=0.9.
pub fn fuzzy_album_score(a: &AlbumFacts, b: &AlbumFacts) -> Option<f32> {
    if a.artist != b.artist {
        return None;
    }
    let sim = title_similarity(&a.title, &b.title)?;
    if a.artist.is_empty() && sim < 1.0 {
        return None;
    }
    Some(0.9 * sim)
}

/// How an existing track relates to a provider's track: ISRC, MBID or fuzzy
/// (used when an item is forced onto a known song, e.g. when enriching).
pub fn classify_track(entity: &Track, t: &ProviderTrack) -> (MatchMethod, f32) {
    use crate::normalise::{normalise_isrc, normalise_mbid};
    let isrc = t.isrc.as_deref().and_then(normalise_isrc);
    if isrc.is_some() && isrc == entity.isrc.as_deref().and_then(normalise_isrc) {
        return (MatchMethod::Isrc, CONF_ISRC);
    }
    let mbid = t.mbid.as_deref().and_then(normalise_mbid);
    if mbid.is_some() && mbid == entity.mbid.as_deref().and_then(normalise_mbid) {
        return (MatchMethod::Mbid, CONF_ID);
    }
    match fuzzy_track_score(&TrackFacts::of_provider(t), &TrackFacts::of_track(entity)) {
        Some(s) => (MatchMethod::Fuzzy, s),
        None => (MatchMethod::Manual, 0.6),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serene_types::ProviderArtistRef;

    fn pt(title: &str, artist: &str, dur: Option<u64>) -> ProviderTrack {
        ProviderTrack {
            id: "x".into(),
            title: title.into(),
            artists: vec![ProviderArtistRef {
                id: None,
                name: artist.into(),
                mbid: None,
            }],
            duration_ms: dur,
            ..Default::default()
        }
    }

    fn score(a: &ProviderTrack, b: &ProviderTrack) -> Option<f32> {
        fuzzy_track_score(&TrackFacts::of_provider(a), &TrackFacts::of_provider(b))
    }

    #[test]
    fn length_window() {
        let a = pt("Neon Tides", "Nova Lights", Some(200_000));
        assert!(
            score(
                &a,
                &pt("Neon Tides (Remastered 2011)", "nova lights", Some(202_900))
            )
            .is_some()
        );
        assert!(score(&a, &pt("Neon Tides", "Nova Lights", Some(205_000))).is_none());
    }

    #[test]
    fn versions_never_merge() {
        let a = pt("Neon Tides", "Nova Lights", Some(200_000));
        assert!(score(&a, &pt("Neon Tides (Live)", "Nova Lights", Some(200_000))).is_none());
        assert!(
            score(
                &a,
                &pt("Neon Tides - Club Remix", "Nova Lights", Some(200_000))
            )
            .is_none()
        );
    }

    #[test]
    fn missing_length_needs_exact_title() {
        let a = pt("Neon Tides", "Nova Lights", None);
        let s = score(&a, &pt("Neon Tides", "Nova Lights", Some(1000))).unwrap();
        assert!((s - CONF_NO_LENGTH).abs() < 1e-6);
        assert!(score(&a, &pt("Neon Tide", "Nova Lights", Some(1000))).is_none());
    }

    #[test]
    fn different_artist_rejected() {
        let a = pt("Neon Tides", "Nova Lights", Some(1000));
        assert!(score(&a, &pt("Neon Tides", "Someone Else", Some(1000))).is_none());
    }
}
