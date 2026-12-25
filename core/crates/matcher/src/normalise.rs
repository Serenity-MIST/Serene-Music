//! Text clean-up for matching: accent-free lower-case words, noise stripping
//! ("(feat. X)", "- Remastered 2011", "[Official Video]") and version flags
//! (live, remix, karaoke, ...).

use regex::Regex;
use std::sync::OnceLock;
use unicode_normalization::UnicodeNormalization;
use unicode_normalization::char::is_combining_mark;

/// Version flag bits, see [`version_flags`].
pub mod flag {
    pub const LIVE: u16 = 1;
    pub const REMIX: u16 = 1 << 1;
    pub const ACOUSTIC: u16 = 1 << 2;
    pub const INSTRUMENTAL: u16 = 1 << 3;
    pub const KARAOKE: u16 = 1 << 4;
    pub const COVER: u16 = 1 << 5;
    pub const SPED_UP: u16 = 1 << 6;
    pub const SLOWED: u16 = 1 << 7;
    pub const NIGHTCORE: u16 = 1 << 8;
    pub const DEMO: u16 = 1 << 9;
}

/// Lower-case, accents stripped, `&` read as "and", punctuation turned into
/// spaces, whitespace collapsed.
pub fn normalise(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.nfkd() {
        if is_combining_mark(c) {
            continue;
        }
        if c == '&' {
            out.push_str(" and ");
            continue;
        }
        for l in c.to_lowercase() {
            match l {
                'ø' => out.push('o'),
                'ł' => out.push('l'),
                'đ' => out.push('d'),
                l if l.is_alphanumeric() => out.push(l),
                _ => out.push(' '),
            }
        }
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Upper-case letters and digits only; `None` if nothing is left.
pub fn normalise_isrc(s: &str) -> Option<String> {
    let v: String = s
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .map(|c| c.to_ascii_uppercase())
        .collect();
    if v.is_empty() { None } else { Some(v) }
}

const VERSION_WORDS: &[(&str, u16)] = &[
    (" live ", flag::LIVE),
    (" remix ", flag::REMIX),
    (" rmx ", flag::REMIX),
    (" acoustic ", flag::ACOUSTIC),
    (" instrumental ", flag::INSTRUMENTAL),
    (" karaoke ", flag::KARAOKE),
    (" cover ", flag::COVER),
    (" sped up ", flag::SPED_UP),
    (" speed up ", flag::SPED_UP),
    (" speedup ", flag::SPED_UP),
    (" slowed ", flag::SLOWED),
    (" nightcore ", flag::NIGHTCORE),
    (" demo ", flag::DEMO),
];

/// Which alternative versions a title announces (live, remix, acoustic, ...).
pub fn version_flags(title: &str) -> u16 {
    let n = format!(" {} ", normalise(title));
    VERSION_WORDS
        .iter()
        .filter(|(w, _)| n.contains(w))
        .fold(0, |acc, (_, f)| acc | f)
}

fn bracket_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"[(\[{][^)\]}]*[)\]}]").expect("bracket regex"))
}

fn noise_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| {
        Regex::new(
            r"(^| )(feat|ft|featuring|official|lyrics?|video|audio|visuali[sz]er|remaster|remastered|hd|hq|4k|explicit|clean|radio edit|album version|single version|(main|original|album|single|radio) mix|(main|original) version|mono|stereo|topic|prod)( |$)",
        )
        .expect("noise regex")
    })
}

fn tail_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| {
        Regex::new(
            r"( (official( music)? (video|audio)|official|lyrics?( video)?|with lyrics|visuali[sz]er|hd|hq|4k|audio|music video))+$",
        )
        .expect("tail regex")
    })
}

fn feat_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r" (feat|ft|featuring) .*$").expect("feat regex"))
}

fn year_re() -> &'static Regex {
    static R: OnceLock<Regex> = OnceLock::new();
    R.get_or_init(|| Regex::new(r"^(19|20)\d\d$").expect("year regex"))
}

/// "with Sable" credits somebody; "with Me" is part of the song's name.
fn credits_with(n: &str) -> bool {
    const WORDS: &[&str] = &[
        "me", "you", "us", "him", "her", "them", "it", "myself", "yourself", "or", "the", "a",
        "an", "my", "your", "our", "his", "their", "no", "somebody", "someone", "love", "that",
        "this",
    ];
    n.strip_prefix("with ")
        .and_then(|r| r.split(' ').next())
        .is_some_and(|w| !WORDS.contains(&w))
}

/// true if a bracketed or dash-separated extra is noise or a version tag.
fn is_extra(text: &str) -> bool {
    let n = normalise(text);
    if n.is_empty() {
        return true;
    }
    year_re().is_match(&n) || credits_with(&n) || noise_re().is_match(&n) || version_flags(&n) != 0
}

/// The same for what follows a dash, which may as well be the title itself:
/// "Artist - Title ft. X", "Artist - Title (lyrics)".
fn is_dash_extra(text: &str) -> bool {
    let n = format!(" {}", normalise(text));
    let n = feat_re().replace(&n, "").to_string();
    is_extra(&tail_re().replace(&n, ""))
}

/// A title reduced to what identifies the song: normalised, with "(feat. X)",
/// "- Remastered 2011", "[Official Video]", "lyrics" and version brackets
/// removed. Falls back to the plain normalised title if nothing is left.
pub fn clean_title(raw: &str) -> String {
    let mut s = bracket_re()
        .replace_all(raw, |caps: &regex::Captures| {
            let g = &caps[0];
            if is_extra(&g[1..g.len() - 1]) {
                String::new()
            } else {
                g.to_string()
            }
        })
        .to_string();
    // Trailing " - Remastered 2011" style suffixes (last segment only, repeated).
    loop {
        let cut = [" - ", " \u{2013} ", " \u{2014} "]
            .iter()
            .filter_map(|sep| s.rfind(sep).map(|i| (i, sep.len())))
            .max_by_key(|(i, _)| *i);
        match cut {
            Some((i, _)) if is_dash_extra(&s[i..]) => s.truncate(i),
            _ => break,
        }
    }
    let mut n = normalise(&s);
    n = feat_re().replace(&n, "").to_string();
    n = tail_re().replace(&n, "").to_string();
    if n.is_empty() { normalise(raw) } else { n }
}

/// Set of words of a normalised string.
pub fn tokens(n: &str) -> Vec<&str> {
    n.split(' ').filter(|w| !w.is_empty()).collect()
}

/// Similarity of two normalised strings, 0.0..=1.0: the better of edit
/// similarity (typos) and word-set overlap (re-ordered words).
pub fn similarity(a: &str, b: &str) -> f32 {
    if a.is_empty() || b.is_empty() {
        return 0.0;
    }
    if a == b {
        return 1.0;
    }
    let lev = strsim::normalized_levenshtein(a, b) as f32;
    let ta = tokens(a);
    let tb = tokens(b);
    let inter = ta.iter().filter(|w| tb.contains(w)).count() as f32;
    let union = (ta.len() + tb.len()) as f32 - inter;
    let jac = if union > 0.0 { inter / union } else { 0.0 };
    // The same words written together or apart ("Leliwashi", "Leli Washi").
    let joined = |s: &str| s.replace(' ', "");
    let together = if joined(a) == joined(b) { 0.98 } else { 0.0 };
    lev.max(jac).max(together)
}

/// true if every word of `small` appears in `big` (both normalised).
pub fn contains_words(big: &str, small: &str) -> bool {
    let tb = tokens(big);
    let ts = tokens(small);
    !ts.is_empty() && ts.iter().all(|w| tb.contains(w))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalises_accents_and_ampersand() {
        assert_eq!(normalise("Beyoncé  &  Jay-Z"), "beyonce and jay z");
    }

    #[test]
    fn strips_noise() {
        assert_eq!(
            clean_title("Neon Tides (feat. Sable) [Official Video]"),
            "neon tides"
        );
        assert_eq!(clean_title("Neon Tides - Remastered 2011"), "neon tides");
        assert_eq!(clean_title("Neon Tides (Official Audio)"), "neon tides");
        assert_eq!(clean_title("Neon Tides lyrics"), "neon tides");
        assert_eq!(clean_title("Neon Tides ft. Someone"), "neon tides");
        assert_eq!(clean_title("Neon Tides (Live)"), "neon tides");
        assert_eq!(clean_title("Neon Tides (Pt. 2)"), "neon tides pt 2");
        assert_eq!(clean_title("Stay (With Me)"), "stay with me");
        assert_eq!(clean_title("Stay (with lyrics)"), "stay");
        assert_eq!(clean_title("Khuza (Main Mix)"), "khuza");
        assert_eq!(clean_title("Khuza - Original Mix"), "khuza");
        assert_eq!(clean_title("Khuza (Summer Mix)"), "khuza summer mix");
        // The title stands after the dash: only the extras go.
        assert_eq!(clean_title("Nova - Neon Tides ft. X"), "nova neon tides");
        assert_eq!(
            clean_title("Nova - Neon Tides Official Video"),
            "nova neon tides"
        );
        assert_eq!(clean_title("Neon - Live at Wembley"), "neon");
        assert_eq!(clean_title("Neon - feat. Sable"), "neon");
    }

    #[test]
    fn words_together_or_apart_are_the_same() {
        assert!(similarity("leliwashi", "leli washi") > 0.95);
        assert!(similarity("leliwashi", "leli bhantshi") < 0.7);
    }

    #[test]
    fn flags() {
        assert_eq!(version_flags("Song (Live at Wembley)"), flag::LIVE);
        assert_eq!(
            version_flags("Song - Nightcore Sped Up"),
            flag::NIGHTCORE | flag::SPED_UP
        );
        assert_eq!(version_flags("Alive"), 0);
        assert_eq!(version_flags("Song"), 0);
    }
}
