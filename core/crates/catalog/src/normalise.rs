//! Text and id helpers: name/title normalising, version-aware title keys,
//! ISRC / UPC / MBID / date cleaning, artwork picking, display names.

use regex::{Captures, Regex};
use serene_types::Artwork;
use std::sync::LazyLock;
use unicode_normalization::{UnicodeNormalization, char::is_combining_mark};

static BRACKETS: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"[\(\[\{]([^\)\]\}]*)[\)\]\}]").expect("brackets regex"));
static DASH: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\s+[-\u{2013}\u{2014}]\s+").expect("dash regex"));
static FEAT_TAIL: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$").expect("feat regex")
});
static DATE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^\d{4}(?:-(?:0[1-9]|1[0-2])(?:-(?:0[1-9]|[12]\d|3[01]))?)?$").expect("date regex")
});

/// Lower-case, strip accents, drop apostrophes, turn `&` into "and", turn
/// every other punctuation mark into a space and collapse whitespace.
pub fn normalise(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.nfkd() {
        if is_combining_mark(c) {
            continue;
        }
        match c {
            '&' => out.push_str(" and "),
            '\'' | '\u{2019}' | '\u{2018}' | '`' => {}
            '\u{f8}' | '\u{d8}' => out.push('o'),
            '\u{df}' => out.push_str("ss"),
            '\u{e6}' | '\u{c6}' => out.push_str("ae"),
            '\u{153}' | '\u{152}' => out.push_str("oe"),
            '\u{111}' | '\u{110}' => out.push('d'),
            '\u{142}' | '\u{141}' => out.push('l'),
            c if c.is_alphanumeric() => out.extend(c.to_lowercase()),
            _ => out.push(' '),
        }
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// A song or album title split into its "same song" part and the version
/// markers that make it a different recording.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TitleKey {
    /// Normalised title without "(feat. ...)", "- Remastered 2011" and so on.
    pub base: String,
    /// Normalised significant tags ("live", "remix", "acoustic", ...), sorted.
    pub version: Vec<String>,
    /// Like `base` but apostrophes become spaces: words for a full-text search.
    pub query: String,
}

/// "with Sable" credits somebody; "with Me" and "with the Lights On" are part
/// of the song's name. `n` is normalised.
fn credits_with(n: &str) -> bool {
    const WORDS: [&str; 24] = [
        "me", "you", "us", "him", "her", "them", "it", "myself", "yourself", "or", "the", "a",
        "an", "my", "your", "our", "his", "their", "no", "somebody", "someone", "love", "that",
        "this",
    ];
    n.strip_prefix("with ")
        .and_then(|r| r.split(' ').next())
        .is_some_and(|w| !WORDS.contains(&w))
}

fn is_noise(n: &str, album: bool) -> bool {
    const PREFIXES: [&str; 5] = ["feat ", "ft ", "featuring ", "prod ", "produced "];
    const EXACT: [&str; 8] = [
        "feat",
        "ft",
        "explicit",
        "clean",
        "album version",
        "single version",
        "bonus track",
        "original version",
    ];
    PREFIXES.iter().any(|p| n.starts_with(p))
        || credits_with(n)
        || EXACT.contains(&n)
        || n.contains("remaster")
        || (album && (n == "single" || n == "ep"))
}

/// Split a title into base + version tags. Bracketed groups and " - suffix"
/// parts are tags: feature credits, remaster notes and "explicit" are noise
/// (dropped); anything else ("Live", "Remix", "Acoustic", "Demo", ...) is kept
/// so a different version is never treated as the same song.
pub fn title_key(title: &str, album: bool) -> TitleKey {
    let mut segs: Vec<String> = Vec::new();
    let without = BRACKETS.replace_all(title, |c: &Captures| {
        segs.push(c[1].to_string());
        " "
    });
    let mut parts = DASH.split(&without);
    let first = parts.next().unwrap_or("").to_string();
    segs.extend(parts.map(str::to_string));
    let base_text = FEAT_TAIL.replace(first.trim(), "").to_string();
    let mut version: Vec<String> = segs
        .iter()
        .map(|s| normalise(s))
        .filter(|n| !n.is_empty() && !is_noise(n, album))
        .collect();
    version.sort();
    version.dedup();
    let spaced = |s: &str| normalise(&s.replace(['\'', '\u{2019}', '\u{2018}', '`'], " "));
    let mut base = normalise(&base_text);
    let mut query = spaced(&base_text);
    if base.is_empty() {
        base = normalise(title);
        query = spaced(title);
    }
    TitleKey {
        base,
        version,
        query,
    }
}

/// The normalised "feat. ..." text of a title (bracketed or trailing), or "".
pub fn featured_text(title: &str) -> String {
    let mut found: Vec<String> = Vec::new();
    for c in BRACKETS.captures_iter(title) {
        let n = normalise(&c[1]);
        if n.starts_with("feat ")
            || n.starts_with("ft ")
            || n.starts_with("featuring ")
            || credits_with(&n)
        {
            found.push(n);
        }
    }
    let without = BRACKETS.replace_all(title, " ");
    if let Some(c) = FEAT_TAIL.captures(without.trim()) {
        found.push(normalise(&c[1]));
    }
    found.join(" ")
}

static FEAT_INNER: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)^\s*(?:feat\.?|ft\.?|featuring)\s+(.+?)\s*$").expect("feat inner regex")
});
static NAME_SPLIT: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\s*(?:,|&|;)\s*").expect("name split regex"));

/// Split "Song (feat. A & B)", "Song [ft. A]" and "Song ft. A" into the plain
/// title and the featured names. `None` when the title has no "feat." part
/// (so running it on its own output changes nothing).
pub fn split_feat_title(title: &str) -> Option<(String, Vec<String>)> {
    let mut raw: Vec<String> = Vec::new();
    let without = BRACKETS.replace_all(title, |c: &Captures| match FEAT_INNER.captures(&c[1]) {
        Some(m) => {
            raw.push(m[1].to_string());
            String::new()
        }
        None => c[0].to_string(),
    });
    let mut rest = without.trim().to_string();
    if let Some(c) = FEAT_TAIL.captures(&rest) {
        // The names end where "(Remix)" or " - Live" starts: that still
        // belongs to the title.
        let tail = &c[1];
        let end = tail
            .find(['(', '[', '{'])
            .into_iter()
            .chain(DASH.find(tail).map(|m| m.start()))
            .min()
            .unwrap_or(tail.len());
        let cut = c.get(0).map_or(rest.len(), |m| m.start());
        let kept = format!("{} {}", &rest[..cut], &tail[end..]);
        raw.push(tail[..end].to_string());
        rest = kept;
    }
    let names: Vec<String> = raw
        .iter()
        .flat_map(|r| NAME_SPLIT.split(r).map(|s| s.trim().to_string()))
        .filter(|n| !n.is_empty())
        .collect();
    let clean = rest.split_whitespace().collect::<Vec<_>>().join(" ");
    if names.is_empty() || clean.is_empty() {
        return None;
    }
    Some((clean, names))
}

fn digits(s: &str) -> Vec<&str> {
    s.split(|c: char| !c.is_ascii_digit())
        .filter(|p| !p.is_empty())
        .collect()
}

/// How alike two titles are (0.0..=1.0), or `None` when they are different
/// songs: version tags must match exactly, numbers in the title must match,
/// and the base text must be equal or very close (normalised Levenshtein of
/// at least 0.9).
pub fn title_similarity(a: &TitleKey, b: &TitleKey) -> Option<f32> {
    if a.version != b.version || a.base.is_empty() || b.base.is_empty() {
        return None;
    }
    if a.base == b.base {
        return Some(1.0);
    }
    if digits(&a.base) != digits(&b.base) {
        return None;
    }
    let sim = strsim::normalized_levenshtein(&a.base, &b.base);
    (sim >= 0.9).then_some(sim as f32)
}

/// ISRC: upper-case, dashes and spaces stripped, 12 letters/digits.
pub fn normalise_isrc(s: &str) -> Option<String> {
    let v: String = s
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-')
        .collect::<String>()
        .to_uppercase();
    (v.len() == 12 && v.chars().all(|c| c.is_ascii_alphanumeric())).then_some(v)
}

/// UPC / EAN: digits only, leading zeros stripped, then left-padded to 12
/// digits (so a 13-digit EAN with a leading 0 equals its 12-digit UPC).
pub fn normalise_upc(s: &str) -> Option<String> {
    let d: String = s.chars().filter(|c| c.is_ascii_digit()).collect();
    let t = d.trim_start_matches('0');
    if t.is_empty() || d.len() < 8 || d.len() > 14 {
        return None;
    }
    Some(format!("{t:0>12}"))
}

/// A MusicBrainz id as a lower-case hyphenated UUID.
pub fn normalise_mbid(s: &str) -> Option<String> {
    uuid::Uuid::parse_str(s.trim())
        .ok()
        .map(|u| u.hyphenated().to_string())
}

/// "YYYY", "YYYY-MM" or "YYYY-MM-DD".
pub fn valid_date(s: &str) -> Option<String> {
    let t = s.trim();
    DATE.is_match(t).then(|| t.to_string())
}

/// True for a frame grabbed from a video (YouTube `i.ytimg.com/vi/...`): a
/// stand-in, never preferred over real cover art.
pub fn is_video_thumbnail(url: &str) -> bool {
    let u = url.to_ascii_lowercase();
    (u.contains("ytimg.com/") && u.contains("/vi")) || u.contains("img.youtube.com/vi")
}

/// The best picture: real cover art beats video frames, then the largest
/// (first one when sizes are unknown).
pub fn best_artwork(art: &[Artwork]) -> Option<String> {
    let mut best: Option<(&Artwork, (bool, u64))> = None;
    for a in art.iter().filter(|a| !a.url.trim().is_empty()) {
        let size = match (a.width, a.height) {
            (Some(w), Some(h)) => w as u64 * h as u64,
            (Some(w), None) => w as u64 * w as u64,
            (None, Some(h)) => h as u64 * h as u64,
            (None, None) => 0,
        };
        let key = (!is_video_thumbnail(&a.url), size);
        if best.is_none_or(|(_, k)| key > k) {
            best = Some((a, key));
        }
    }
    best.map(|(a, _)| a.url.clone())
}

/// "A", "A & B", "A, B & C".
pub fn display_names(names: &[String]) -> String {
    match names {
        [] => String::new(),
        [a] => a.clone(),
        [init @ .., last] => format!("{} & {}", init.join(", "), last),
    }
}

/// Non-empty trimmed text.
pub fn non_empty(s: &str) -> Option<String> {
    let t = s.trim();
    (!t.is_empty()).then(|| t.to_string())
}

/// Trimmed, de-duplicated (case-insensitive), non-empty genre names.
pub fn clean_genres(genres: &[String]) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    genres
        .iter()
        .filter_map(|g| non_empty(g))
        .filter(|g| seen.insert(g.to_lowercase()))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalises_text() {
        assert_eq!(normalise("Beyoncé  &  Jay-Z"), "beyonce and jay z");
        assert_eq!(normalise("Don't Stop"), "dont stop");
        assert_eq!(normalise("Sigur Rós"), "sigur ros");
    }

    #[test]
    fn strips_noise_keeps_versions() {
        let k = title_key("Neon Tides (feat. Someone) - Remastered 2011", false);
        assert_eq!(k.base, "neon tides");
        assert!(k.version.is_empty());
        let live = title_key("Neon Tides (Live)", false);
        assert_eq!(live.version, vec!["live"]);
        let remix = title_key("Neon Tides - Some DJ Remix", false);
        assert_eq!(remix.version, vec!["some dj remix"]);
        assert_eq!(title_key("Song feat. X", false).base, "song");
        assert_eq!(title_key("Soft. Day", false).base, "soft day");
    }

    #[test]
    fn similarity_rules() {
        let a = title_key("Neon Tides", false);
        assert_eq!(
            title_similarity(&a, &title_key("Neon Tides (Remastered)", false)),
            Some(1.0)
        );
        assert_eq!(
            title_similarity(&a, &title_key("Neon Tides (Live)", false)),
            None
        );
        assert_eq!(
            title_similarity(&a, &title_key("Neon Tides (Acoustic)", false)),
            None
        );
        assert!(title_similarity(&a, &title_key("Neon Tide", false)).is_some());
        let one = title_key("Track 10", false);
        assert_eq!(title_similarity(&one, &title_key("Track 11", false)), None);
        assert_eq!(
            title_similarity(
                &title_key("Greatest Hits - Single", true),
                &title_key("Greatest Hits", true)
            ),
            Some(1.0)
        );
    }

    #[test]
    fn id_cleaning() {
        assert_eq!(
            normalise_isrc("gb-abc-12-34567"),
            Some("GBABC1234567".into())
        );
        assert_eq!(normalise_isrc("short"), None);
        assert_eq!(normalise_upc("0602547123456"), Some("602547123456".into()));
        assert_eq!(normalise_upc("602547123456"), Some("602547123456".into()));
        assert_eq!(normalise_upc("12"), None);
        assert_eq!(valid_date("2024-02"), Some("2024-02".into()));
        assert_eq!(valid_date("24-02"), None);
        assert_eq!(valid_date("2024-13-01"), None);
        assert!(normalise_mbid("not-a-uuid").is_none());
    }

    #[test]
    fn video_frames_lose_to_cover_art() {
        let art = vec![
            Artwork {
                url: "https://i.ytimg.com/vi/abc/maxresdefault.jpg".into(),
                width: Some(1280),
                height: Some(720),
            },
            Artwork {
                url: "https://cdn-images.dzcdn.net/c.jpg".into(),
                width: Some(250),
                height: Some(250),
            },
        ];
        assert_eq!(
            best_artwork(&art),
            Some("https://cdn-images.dzcdn.net/c.jpg".into())
        );
        assert!(is_video_thumbnail("https://i.ytimg.com/vi/abc/hq.jpg"));
        assert!(!is_video_thumbnail("https://yt3.googleusercontent.com/x"));
    }

    #[test]
    fn artwork_and_names() {
        let art = vec![
            Artwork {
                url: "a".into(),
                width: Some(100),
                height: Some(100),
            },
            Artwork {
                url: "b".into(),
                width: Some(1000),
                height: Some(1000),
            },
            Artwork {
                url: "c".into(),
                width: None,
                height: None,
            },
        ];
        assert_eq!(best_artwork(&art), Some("b".into()));
        assert_eq!(
            display_names(&["A".into(), "B".into(), "C".into()]),
            "A, B & C"
        );
        assert_eq!(featured_text("X (feat. Some Body)"), "feat some body");
        assert_eq!(
            split_feat_title("Song (feat. A & B)"),
            Some(("Song".into(), vec!["A".into(), "B".into()]))
        );
        assert_eq!(
            split_feat_title("Song [ft. Some Body] (Live)"),
            Some(("Song (Live)".into(), vec!["Some Body".into()]))
        );
        assert_eq!(
            split_feat_title("Song ft. A, B"),
            Some(("Song".into(), vec!["A".into(), "B".into()]))
        );
        assert_eq!(split_feat_title("Song (Live)"), None);
        assert_eq!(split_feat_title("Song"), None);
        assert_eq!(
            split_feat_title("Song ft. A & B (Remix)"),
            Some(("Song (Remix)".into(), vec!["A".into(), "B".into()]))
        );
        assert_eq!(
            split_feat_title("Song ft. A - Live"),
            Some(("Song - Live".into(), vec!["A".into()]))
        );
        assert_eq!(title_key("Stay (With Me)", false).version, vec!["with me"]);
        assert!(title_key("Stay (with Sable)", false).version.is_empty());
        // idempotent
        assert_eq!(split_feat_title("Song (Live)"), None);
    }
}
