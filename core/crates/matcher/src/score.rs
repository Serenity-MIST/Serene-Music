//! Candidate scoring: how well a source's song matches a catalog song.

use crate::normalise::{
    clean_title, contains_words, flag, normalise, normalise_isrc, similarity, version_flags,
};
use serene_types::{ProviderTrack, Track};

/// Lowest score ever auto-picked.
pub const MIN_AUTO_SCORE: f32 = 0.5;
/// Matched imports below this confidence are listed as "uncertain".
pub const UNCERTAIN_BELOW: f32 = 0.75;

const W_TITLE: f32 = 0.5;
const W_ARTIST: f32 = 0.3;
const W_LENGTH: f32 = 0.2;
/// Full length marks up to this difference.
const LEN_FULL_MS: u64 = 3_000;
/// Zero length marks from this difference.
const LEN_ZERO_MS: u64 = 30_000;
/// Lengths this close say it is the same recording.
const LEN_CLOSE_MS: u64 = 10_000;
/// Below this the artist is somebody else, whatever the title says.
const OTHER_ARTIST_BELOW: f32 = 0.5;
/// Below this, and without a close length, it is another song.
const OTHER_TITLE_BELOW: f32 = 0.8;
/// Such a match can be chosen by hand, but never plays by itself.
const CHOICE_ONLY: f32 = MIN_AUTO_SCORE - 0.01;
/// With the same ISRC, lengths further apart than this drop the ISRC bonus.
const ISRC_LEN_WILD_MS: u64 = 30_000;

/// The main artist of a catalog song, normalised ("" if unknown).
pub fn main_artist(track: &Track) -> String {
    let name = track
        .artists
        .iter()
        .find(|a| !a.featured)
        .or_else(|| track.artists.first())
        .map(|a| a.name.as_str())
        .unwrap_or(track.artist_display.as_str());
    normalise(name)
}

fn candidate_artist_names(c: &ProviderTrack) -> Vec<String> {
    c.artists
        .iter()
        .map(|a| {
            let n = normalise(&a.name);
            let n = n.strip_suffix(" topic").unwrap_or(&n);
            let n = n.strip_suffix("vevo").unwrap_or(n);
            n.trim().to_string()
        })
        .filter(|n| !n.is_empty())
        .collect()
}

fn name_sim(a: &str, b: &str) -> f32 {
    let s = similarity(a, b);
    if s < 0.9 && (contains_words(a, b) || contains_words(b, a)) {
        0.9
    } else {
        s
    }
}

/// "Artist - Title" or "Title - Artist" uploads: the title part, if one side
/// of the first dash is the artist.
fn title_without_artist(raw: &str, artist: &str) -> Option<String> {
    for sep in [" - ", " \u{2013} ", " \u{2014} "] {
        if let Some((l, r)) = raw.split_once(sep) {
            if name_sim(&normalise(l), artist) >= 0.8 {
                return Some(r.to_string());
            }
            if name_sim(&normalise(r), artist) >= 0.8 {
                return Some(l.to_string());
            }
        }
    }
    None
}

pub(crate) fn length_score(a: Option<u64>, b: Option<u64>) -> f32 {
    match (a, b) {
        (Some(a), Some(b)) => {
            let d = a.abs_diff(b);
            if d <= LEN_FULL_MS {
                1.0
            } else if d >= LEN_ZERO_MS {
                0.0
            } else {
                1.0 - (d - LEN_FULL_MS) as f32 / (LEN_ZERO_MS - LEN_FULL_MS) as f32
            }
        }
        _ => 0.5,
    }
}

/// How well a source's song is by `artist` (normalised), from who is named as
/// its artist and from its title. 0.5 when the artist is not known.
pub(crate) fn artist_match(artist: &str, c: &ProviderTrack) -> f32 {
    if artist.is_empty() {
        return 0.5;
    }
    let names = candidate_artist_names(c);
    let mut best = names
        .iter()
        .map(|n| name_sim(artist, n))
        .fold(0.0f32, f32::max);
    if names.len() > 1 && contains_words(&names.join(" "), artist) {
        best = best.max(0.9);
    }
    if contains_words(&normalise(&c.title), artist) {
        best = best.max(0.8);
    }
    if names.is_empty() {
        best = best.max(0.4);
    }
    best
}

/// The song, but changed or talked over.
const ALTERED: &[&str] = &[
    "8d",
    "16d",
    "bass boosted",
    "reaction",
    "reacts",
    "tutorial",
    "ringtone",
];

/// Names in two scripts ("Hikaru Utada", "宇多田ヒカル") say nothing about
/// each other.
fn comparable(artist: &str, names: &[String]) -> bool {
    let latin = |s: &str| s.chars().any(|c| c.is_ascii_alphabetic());
    names.iter().any(|n| latin(n) == latin(artist))
}

/// Score a source's song against a catalog song, 0.0..=1.0 (pure).
///
/// - Same ISRC: `0.95 + 0.05 × weighted` (unless lengths are over 30 s apart,
///   then the weighted score alone). Two different ISRCs: weighted × 0.9.
/// - Weighted: 0.5 × title + 0.3 × artist + 0.2 × length. A title similarity
///   under 0.5 caps the score below 0.45.
/// - Version mismatch: each version tag only the candidate has (live, remix,
///   acoustic, instrumental, karaoke, cover, sped up, slowed, nightcore,
///   demo) scales the score by 0.45; each one only the track has scales it by 0.75.
/// - Another artist, or a title that is only alike while the length does not
///   say the same: never enough to play by itself (unless the ISRC agrees).
pub fn score(track: &Track, c: &ProviderTrack) -> f32 {
    let artist = main_artist(track);
    let want_title = clean_title(&track.title);

    // Title: the plain title, or without an "Artist - " prefix (YouTube uploads).
    let mut title = similarity(&want_title, &clean_title(&c.title));
    let mut artist_in_title = false;
    if !artist.is_empty() {
        if let Some(t) = title_without_artist(&c.title, &artist) {
            artist_in_title = true;
            title = title.max(similarity(&want_title, &clean_title(&t)));
        }
    }

    let names = candidate_artist_names(c);
    let artist_score = {
        let best = artist_match(&artist, c);
        if artist_in_title { best.max(0.9) } else { best }
    };

    let len = length_score(track.duration_ms, c.duration_ms);
    let mut weighted = W_TITLE * title + W_ARTIST * artist_score + W_LENGTH * len;
    if title < 0.5 {
        weighted = weighted.min(title * 0.9);
    }

    // Version mismatch.
    let tf = version_flags(&track.title);
    let mut cf = version_flags(&c.title);
    for n in &names {
        cf |= version_flags(n) & (flag::KARAOKE | flag::NIGHTCORE);
    }
    let extra = (cf & !tf).count_ones() as i32;
    let missing = (tf & !cf).count_ones() as i32;
    weighted *= 0.45f32.powi(extra) * 0.75f32.powi(missing);

    let close = matches!(
        (track.duration_ms, c.duration_ms),
        (Some(a), Some(b)) if a.abs_diff(b) <= LEN_CLOSE_MS
    );
    let nameless = names.iter().all(|n| n == "unknown artist");
    let somebody_else = !nameless
        && !artist.is_empty()
        && artist_score < OTHER_ARTIST_BELOW
        && comparable(&artist, &names);
    let raw = format!(" {} ", normalise(&c.title));
    let own = format!(" {} {artist} ", normalise(&track.title));
    let altered = ALTERED
        .iter()
        .any(|w| raw.contains(&format!(" {w} ")) && !own.contains(&format!(" {w} ")));
    let unproven = if somebody_else || altered || (title < OTHER_TITLE_BELOW && !close) {
        weighted.min(CHOICE_ONLY)
    } else {
        weighted
    };

    let s = match (
        track.isrc.as_deref().and_then(normalise_isrc),
        c.isrc.as_deref().and_then(normalise_isrc),
    ) {
        (Some(a), Some(b)) if a == b => {
            let wild = matches!(
                (track.duration_ms, c.duration_ms),
                (Some(x), Some(y)) if x.abs_diff(y) > ISRC_LEN_WILD_MS
            );
            if wild {
                weighted
            } else {
                0.95 + 0.05 * weighted
            }
        }
        (Some(_), Some(_)) => unproven * 0.9,
        _ => unproven,
    };
    s.clamp(0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serene_types::{ArtistCredit, ProviderArtistRef, SereneId};

    fn track() -> Track {
        Track {
            id: SereneId::new(),
            title: "Neon Tides".into(),
            artists: vec![ArtistCredit {
                artist_id: SereneId::new(),
                name: "Nova Lights".into(),
                featured: false,
            }],
            artist_display: "Nova Lights".into(),
            duration_ms: Some(222_000),
            ..Default::default()
        }
    }

    fn cand(title: &str, artist: &str, dur: u64) -> ProviderTrack {
        ProviderTrack {
            id: "x".into(),
            title: title.into(),
            artists: vec![ProviderArtistRef {
                id: None,
                name: artist.into(),
                mbid: None,
            }],
            duration_ms: Some(dur),
            ..Default::default()
        }
    }

    #[test]
    fn exact_match_scores_high() {
        let s = score(&track(), &cand("Neon Tides", "Nova Lights", 222_000));
        assert!(s > 0.95, "{s}");
    }

    #[test]
    fn youtube_style_upload() {
        let s = score(
            &track(),
            &cand(
                "Nova Lights - Neon Tides (Official Video)",
                "NovaLightsVEVO",
                223_000,
            ),
        );
        assert!(s > 0.8, "{s}");
    }

    #[test]
    fn other_song_by_same_artist_is_low() {
        let s = score(&track(), &cand("Afterglow Avenue", "Nova Lights", 222_000));
        assert!(s < MIN_AUTO_SCORE, "{s}");
    }

    #[test]
    fn the_same_title_by_somebody_else_never_plays_by_itself() {
        let mut t = track();
        t.title = "Ukufa".into();
        t.artists[0].name = "Mgqashiyo Ndlovu".into();
        let s = score(&t, &cand("Ukufa", "Big Zulu", 222_000));
        assert!(s < MIN_AUTO_SCORE, "{s}");
        // Names in two scripts can't be compared: title and length decide.
        t.artists[0].name = "\u{5b87}\u{591a}\u{7530}".into();
        assert!(score(&t, &cand("Ukufa", "Utada", 222_000)) >= MIN_AUTO_SCORE);
    }

    #[test]
    fn altered_uploads_never_play_by_themselves() {
        for t in [
            "Neon Tides (8D Audio)",
            "Neon Tides [Reaction Video]",
            "Neon Tides (Bass Boosted)",
        ] {
            assert!(score(&track(), &cand(t, "Nova Lights", 222_000)) < MIN_AUTO_SCORE);
        }
    }

    #[test]
    fn a_title_that_is_only_alike_needs_a_close_length() {
        let c = |ms| cand("Neon Tide Lights", "Nova Lights", ms);
        assert!(score(&track(), &c(290_000)) < MIN_AUTO_SCORE);
        let mut t = track();
        t.duration_ms = None;
        assert!(score(&t, &c(222_000)) < MIN_AUTO_SCORE);
    }

    #[test]
    fn live_is_penalised() {
        let studio = score(&track(), &cand("Neon Tides", "Nova Lights", 222_000));
        let live = score(&track(), &cand("Neon Tides (Live)", "Nova Lights", 222_000));
        assert!(live < studio && live < MIN_AUTO_SCORE, "{live} {studio}");
    }

    #[test]
    fn length_difference_matters() {
        let near = score(&track(), &cand("Neon Tides", "Nova Lights", 223_000));
        let far = score(&track(), &cand("Neon Tides", "Nova Lights", 232_000));
        assert!(far < near);
    }

    #[test]
    fn isrc_match_is_very_high_unless_length_wild() {
        let mut t = track();
        t.isrc = Some("QZNV12500001".into());
        let mut c = cand("Neon Tides - Remaster", "Someone", 225_000);
        c.isrc = Some("qznv-1250-0001".into());
        assert!(score(&t, &c) >= 0.95);
        c.duration_ms = Some(400_000);
        assert!(score(&t, &c) < 0.95);
    }
}
