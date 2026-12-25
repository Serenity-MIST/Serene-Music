//! Pure matching rules used when linking a provider item to an existing
//! Serene entry (no store access here).

use crate::normalise::{TitleKey, normalise, title_key, title_similarity};
use serene_types::{
    Album, AlbumType, MatchMethod, ProviderAlbum, ProviderArtistRef, ProviderTrack, Track,
};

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
    /// The first credit split apart ("A & B"), then the other credited names.
    pub names: Vec<String>,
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
            names: names_of(t.artists.iter().map(|a| a.name.as_str())),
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
            names: if t.artists.is_empty() {
                names_of([t.artist_display.as_str()])
            } else {
                names_of(t.artists.iter().map(|a| a.name.as_str()))
            },
            duration_ms: t.duration_ms.filter(|d| *d > 0),
        }
    }
}

/// Fuzzy "same recording" score, or `None` when they are different songs.
///
/// Needs an equal main artist and similar titles with the same version tags.
/// "A & B" as one name and A as the first of two are the same, given the same
/// title and both lengths.
/// With both lengths, they must be within [`LENGTH_TOLERANCE_MS`]: score is
/// 0.75..=0.95. If either length is missing, titles must be exactly equal and
/// the score is [`CONF_NO_LENGTH`].
pub fn fuzzy_track_score(a: &TrackFacts, b: &TrackFacts) -> Option<f32> {
    if a.artist.is_empty() || b.artist.is_empty() {
        return None;
    }
    let sim = title_similarity(&a.title, &b.title)?;
    if a.artist != b.artist {
        let joined = b.names.contains(&a.artist) && a.names.contains(&b.artist)
            || credits_all(a, b)
            || credits_all(b, a);
        if !joined || sim < 1.0 || a.duration_ms.is_none() || b.duration_ms.is_none() {
            return None;
        }
    }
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

/// Is `a`'s artist several joined names, each one credited on `b`?
fn credits_all(a: &TrackFacts, b: &TrackFacts) -> bool {
    let parts = CREDIT_SPLIT
        .split(&a.artist.replace(" and ", " & "))
        .map(normalise)
        .collect::<Vec<_>>();
    parts.len() > 1 && parts.iter().all(|p| b.names.contains(p))
}

/// What the fuzzy matcher compares for one album.
#[derive(Debug, Clone)]
pub struct AlbumFacts {
    pub title: TitleKey,
    /// The first credited artist, normalised.
    pub artist: String,
    /// Every credited name, normalised, with joined credits ("A & B",
    /// "A, B", "A feat. B") split apart. Starts with the first artist.
    pub names: Vec<String>,
    /// How many songs the album is said to have (or holds), if known.
    pub track_count: Option<u32>,
    /// Release year, if known.
    pub year: Option<i32>,
    /// Album, single, EP, ... if known.
    pub kind: Option<AlbumType>,
}

static CREDIT_SPLIT: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| {
    regex::Regex::new(r"(?i)\s*(?:,|&|;|\+|/)\s*|\s+(?:feat\.?|ft\.?|featuring|with|x)\s+")
        .expect("credit split regex")
});

/// Split one credit ("A & B", "A, B", "A feat. B", "A x B") into normalised
/// names: the whole credit first, then each part. A single name comes back
/// as itself.
pub fn credit_names(raw: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    let mut push = |n: String| {
        if !n.is_empty() && !out.contains(&n) {
            out.push(n);
        }
    };
    push(normalise(raw));
    for part in CREDIT_SPLIT.split(raw) {
        push(normalise(part));
    }
    out
}

fn names_of<'a>(credited: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let mut names: Vec<String> = Vec::new();
    for raw in credited {
        for n in credit_names(raw) {
            if !names.contains(&n) {
                names.push(n);
            }
        }
    }
    names
}

/// The four-digit year at the start of a release date.
pub fn year_of(date: Option<&str>) -> Option<i32> {
    date.and_then(|d| d.get(..4))
        .and_then(|y| y.parse::<i32>().ok())
        .filter(|y| *y > 0)
}

impl AlbumFacts {
    pub fn of_provider(a: &ProviderAlbum) -> Self {
        Self::of_provider_credited(a, &[])
    }

    /// Like [`of_provider`](Self::of_provider), with more credited artists to
    /// match on (the artists of a song that names this album: the album's own
    /// main artist may be any of them).
    pub fn of_provider_credited(a: &ProviderAlbum, also: &[ProviderArtistRef]) -> Self {
        let names = names_of(a.artists.iter().chain(also.iter()).map(|x| x.name.as_str()));
        let held = a.tracks.as_ref().map(|t| t.len() as u32).filter(|n| *n > 0);
        AlbumFacts {
            title: title_key(&a.title, true),
            artist: a
                .artists
                .first()
                .map(|x| normalise(&x.name))
                .unwrap_or_default(),
            names,
            track_count: a.track_count.filter(|n| *n > 0).or(held),
            year: year_of(a.release_date.as_deref()),
            kind: a.album_type,
        }
    }

    pub fn of_album(a: &Album) -> Self {
        let mut raw: Vec<&str> = a.artists.iter().map(|x| x.name.as_str()).collect();
        raw.push(a.artist_display.as_str());
        AlbumFacts {
            title: title_key(&a.title, true),
            artist: a
                .artists
                .first()
                .map(|x| normalise(&x.name))
                .unwrap_or_else(|| normalise(&a.artist_display)),
            names: names_of(raw),
            track_count: a.track_count.filter(|n| *n > 0),
            year: year_of(a.release_date.as_deref()),
            kind: a.album_type,
        }
    }
}

/// "Various artists" is not an artist two albums can share.
fn is_various(n: &str) -> bool {
    matches!(n, "various artists" | "various" | "va" | "unknown artist")
}

/// Two albums share a main artist: one name in common (joined credits split
/// apart), or both credited to "Various Artists" alone. Never true when
/// either has no artist at all.
pub fn albums_share_artist(a: &AlbumFacts, b: &AlbumFacts) -> bool {
    if a.names.is_empty() || b.names.is_empty() {
        return false;
    }
    if a.names.iter().all(|n| is_various(n)) && b.names.iter().all(|n| is_various(n)) {
        return true;
    }
    a.names
        .iter()
        .any(|n| !is_various(n) && b.names.contains(n))
}

/// Words that make a title tag an edition label rather than a different work.
fn is_edition_tag(tag: &str) -> bool {
    const WORDS: [&str; 9] = [
        "deluxe",
        "expanded",
        "edition",
        "anniversary",
        "collector",
        "extended",
        "reissue",
        "complete",
        "special",
    ];
    WORDS.iter().any(|w| tag.contains(w))
}

/// The same base title whose version tags differ only by edition labels
/// ("Deluxe", "Expanded Edition", "25th Anniversary"). Whether it is the same
/// album then rests on the song lists, not the title.
pub fn edition_only_difference(a: &TitleKey, b: &TitleKey) -> bool {
    if a.base.is_empty() || a.base != b.base || a.version == b.version {
        return false;
    }
    let rest = |t: &TitleKey| -> Vec<String> {
        t.version
            .iter()
            .filter(|v| !is_edition_tag(v))
            .cloned()
            .collect()
    };
    rest(a) == rest(b)
}

/// A single (3 songs or fewer) and the album of the same name (5 or more).
/// A low count alone proves nothing: it may be the songs held so far.
pub fn single_and_album(
    a: (Option<AlbumType>, Option<u32>),
    b: (Option<AlbumType>, Option<u32>),
) -> bool {
    let is = |s: (Option<AlbumType>, Option<u32>), l: (Option<AlbumType>, Option<u32>)| {
        s.0 == Some(AlbumType::Single)
            && s.1.is_some_and(|n| n <= 3)
            && l.0.is_some_and(|t| t != AlbumType::Single)
            && l.1.is_some_and(|n| n >= 5)
    };
    is(a, b) || is(b, a)
}

/// Fuzzy "same album" score (title + a shared main artist), 0.0..=0.9.
///
/// Titles match when they are equal or very close with the same version tags.
/// A title that differs only by an edition label ("Deluxe") matches only when
/// both song counts are known and equal, so a real deluxe edition with extra
/// songs stays its own album. With no artist on either side only an exact
/// title matches.
pub fn fuzzy_album_score(a: &AlbumFacts, b: &AlbumFacts) -> Option<f32> {
    if single_and_album((a.kind, a.track_count), (b.kind, b.track_count)) {
        return None;
    }
    let sim = match title_similarity(&a.title, &b.title) {
        Some(sim) => sim,
        None => {
            let same_count = matches!((a.track_count, b.track_count), (Some(x), Some(y)) if x == y);
            return (edition_only_difference(&a.title, &b.title)
                && same_count
                && albums_share_artist(a, b))
            .then_some(0.8);
        }
    };
    if a.names.is_empty() && b.names.is_empty() {
        return (sim >= 1.0).then_some(0.9);
    }
    albums_share_artist(a, b).then_some(0.9 * sim)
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

    #[test]
    fn joined_artists_are_the_same_song_only_when_all_are_credited() {
        let one = pt("Khuza", "Kabza De Small & DJ Maphorisa", Some(300_000));
        let mut two = pt("Khuza", "Kabza De Small", Some(301_000));
        assert_eq!(score(&one, &two), None, "the second name is missing");
        two.artists.push(ProviderArtistRef {
            name: "DJ Maphorisa".into(),
            ..Default::default()
        });
        assert!(score(&one, &two).is_some());
        assert!(score(&two, &one).is_some());
        two.duration_ms = None;
        assert_eq!(score(&one, &two), None);
    }

    #[test]
    fn a_single_is_not_the_album_of_the_same_name() {
        let album = |kind, n| {
            AlbumFacts::of_provider(&ProviderAlbum {
                title: "Khuza".into(),
                artists: vec![ProviderArtistRef {
                    name: "Nova".into(),
                    ..Default::default()
                }],
                track_count: n,
                album_type: Some(kind),
                ..Default::default()
            })
        };
        use AlbumType::{Album, Single};
        let long = album(Album, Some(12));
        assert_eq!(fuzzy_album_score(&album(Single, Some(1)), &long), None);
        assert_eq!(fuzzy_album_score(&long, &album(Single, Some(1))), None);
        assert!(fuzzy_album_score(&album(Album, Some(1)), &long).is_some());
        assert!(fuzzy_album_score(&album(Single, None), &long).is_some());
    }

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

    fn album(title: &str, artists: &[&str], count: Option<u32>) -> AlbumFacts {
        AlbumFacts::of_provider(&ProviderAlbum {
            id: "x".into(),
            title: title.into(),
            artists: artists
                .iter()
                .map(|n| ProviderArtistRef {
                    id: None,
                    name: (*n).into(),
                    mbid: None,
                })
                .collect(),
            track_count: count,
            ..Default::default()
        })
    }

    #[test]
    fn joined_credits_are_split() {
        assert_eq!(
            credit_names("Kelvin Momo & Babalwa M"),
            vec!["kelvin momo and babalwa m", "kelvin momo", "babalwa m"]
        );
        assert_eq!(credit_names("Solo"), vec!["solo"]);
        assert_eq!(credit_names("A feat. B"), vec!["a feat b", "a", "b"]);
    }

    #[test]
    fn albums_share_any_main_artist() {
        let one = album("Amukelani", &["Kelvin Momo"], None);
        let joined = album("Amukelani", &["Kelvin Momo & Babalwa M"], None);
        let flipped = album("Amukelani", &["Babalwa M", "Kelvin Momo"], None);
        let other = album("Amukelani", &["Someone Else"], None);
        assert!(fuzzy_album_score(&one, &joined).is_some());
        assert!(fuzzy_album_score(&one, &flipped).is_some());
        assert!(fuzzy_album_score(&one, &other).is_none());
        let va = album("Hits", &["Various Artists"], None);
        let va2 = album("Hits", &["Various Artists"], None);
        let named = album("Hits", &["Nova Lights"], None);
        assert!(fuzzy_album_score(&va, &va2).is_some());
        assert!(fuzzy_album_score(&va, &named).is_none());
    }

    #[test]
    fn editions_match_only_on_equal_counts() {
        let std = album("Amukelani", &["Kelvin Momo"], Some(10));
        let dlx = album("Amukelani (Deluxe)", &["Kelvin Momo"], Some(14));
        let same = album("Amukelani (Deluxe Edition)", &["Kelvin Momo"], Some(10));
        let unknown = album("Amukelani (Deluxe)", &["Kelvin Momo"], None);
        assert!(fuzzy_album_score(&std, &dlx).is_none());
        assert!(fuzzy_album_score(&std, &same).is_some());
        assert!(fuzzy_album_score(&std, &unknown).is_none());
        // a different kind of tag is never an edition label
        let live = album("Amukelani (Live)", &["Kelvin Momo"], Some(10));
        assert!(fuzzy_album_score(&std, &live).is_none());
    }

    #[test]
    fn different_artist_rejected() {
        let a = pt("Neon Tides", "Nova Lights", Some(1000));
        assert!(score(&a, &pt("Neon Tides", "Someone Else", Some(1000))).is_none());
    }
}
