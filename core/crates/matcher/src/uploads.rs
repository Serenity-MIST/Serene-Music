//! Ordinary uploads: judging a song somebody else put online. The uploader is
//! not the artist, so the artist's name is looked for in the upload's title.

use crate::normalise::{clean_title, flag, normalise, similarity, version_flags};
use crate::score::{MIN_AUTO_SCORE, artist_match, main_artist, score};
use serene_types::{ProviderTrack, Track};

/// The highest score an upload that is not a sure match can have: it is shown
/// as a choice and never played by itself.
const CHOICE_MAX: f32 = MIN_AUTO_SCORE - 0.01;
/// How far apart the lengths of a sure match may be (a video has an intro).
const SURE_LENGTH_MS: u64 = 20_000;
/// Longer than the song by more than this: a mix or a compilation.
const TOO_LONG_MS: u64 = 4 * 60_000;
/// Longest upload looked at when the song's own length is not known.
const LONG_MS: u64 = 15 * 60_000;

/// Words that say an upload is not the recording itself. Fine only when the
/// song's own title has the same word.
const NOT_THE_SONG: &[&str] = &[
    "karaoke",
    "cover",
    "covers",
    "covered",
    "tribute",
    "backing track",
    "originally performed",
    "in the style of",
    "made popular by",
    "made famous by",
    "slowed",
    "reverb",
    "sped up",
    "speed up",
    "speedup",
    "nightcore",
    "8d",
    "bass boosted",
    "mix",
    "mixes",
    "mixed",
    "dj mix",
    "mixtape",
    "megamix",
    "mashup",
    "medley",
    "nonstop",
    "non stop",
    "compilation",
    "full album",
    "full ep",
    "greatest hits",
    "best of",
    "top 10",
    "playlist",
    "hour",
    "hours",
    "loop",
    "looped",
    "reaction",
    "tutorial",
    "lesson",
    "type beat",
];
/// "mix" after one of these is a version of the song, not a DJ's mix.
const SONG_MIXES: &[&str] = &[
    "original mix",
    "main mix",
    "radio mix",
    "album mix",
    "single mix",
];

/// Words an uploader adds around a song's name.
const FILLER: &[&str] = &[
    "official",
    "music",
    "video",
    "audio",
    "lyric",
    "lyrics",
    "with",
    "visualizer",
    "visualiser",
    "hd",
    "hq",
    "4k",
    "new",
    "song",
    "full",
    "original",
    "main",
    "mix",
    "mp3",
    "mp4",
    "by",
    "the",
    "and",
    "radio",
    "album",
    "single",
    "version",
    "latest",
];

/// Where `name` stands in `words`, however it is split or joined up ("Leli
/// Washi", "Leliwashi"), a letter or so off for longer names.
fn find_name(words: &[&str], name: &str) -> Option<(usize, usize)> {
    let want: String = name.split(' ').collect();
    if want.is_empty() {
        return None;
    }
    let most = name.split(' ').count() + 2;
    let mut best: Option<(f32, usize, usize)> = None;
    for start in 0..words.len() {
        for end in start + 1..=words.len().min(start + most) {
            let have = words[start..end].concat();
            let s = if have == want {
                1.0
            } else if want.chars().count() >= 6 {
                strsim::normalized_levenshtein(&have, &want) as f32
            } else {
                0.0
            };
            if s >= 0.88 && best.is_none_or(|(b, _, _)| s > b) {
                best = Some((s, start, end));
            }
        }
    }
    best.map(|(_, a, b)| (a, b))
}

/// How well the upload's title, less the artist's name and the uploader's own
/// words, is the song's title: 1.0 the same, lower for every other word.
fn title_match(want: &str, own: &str, words: &[&str], artist_at: Option<(usize, usize)>) -> f32 {
    let mut rest: Vec<&str> = words.to_vec();
    if let Some((a, b)) = artist_at {
        rest.drain(a..b);
    }
    let left: Vec<&str> = match find_name(&rest, want) {
        Some((a, b)) => rest[..a].iter().chain(&rest[b..]).copied().collect(),
        None => return similarity(want, &rest.join(" ")).min(0.8),
    };
    let year = |w: &str| w.len() == 4 && (w.starts_with("19") || w.starts_with("20"));
    let other = left
        .iter()
        .filter(|w| !FILLER.contains(w) && !year(w) && !own.split(' ').any(|o| o == **w))
        .count();
    (1.0 - 0.2 * other as f32).max(0.5)
}

/// Judge an upload found by a wider search. `None`: it is something else (a
/// cover, a slowed version, a mix, a compilation, another song). At least
/// [`MIN_AUTO_SCORE`]: sure enough to play by itself. Lower: a choice to offer.
pub(crate) fn judge(track: &Track, c: &ProviderTrack) -> Option<f32> {
    let raw = normalise(&c.title);
    let has = |text: &str, w: &str| format!(" {text} ").contains(&format!(" {w} "));
    let own = normalise(&track.title);
    let mut said = raw.clone();
    for m in SONG_MIXES {
        said = said.replace(m, " ");
    }
    // "Little Mix" is an artist, not a mix.
    let by = main_artist(track);
    if NOT_THE_SONG
        .iter()
        .any(|w| has(&said, w) && !has(&own, w) && !has(&by, w))
    {
        return None;
    }
    let flags = version_flags(&track.title);
    match c.duration_ms {
        Some(d) if d > track.duration_ms.map_or(LONG_MS, |t| t + TOO_LONG_MS) => return None,
        _ => {}
    }

    // "ft. Somebody" says nothing about which song it is.
    let cut = ["feat", "ft", "featuring"]
        .iter()
        .filter_map(|w| format!(" {raw} ").find(&format!(" {w} ")))
        .min()
        .unwrap_or(raw.len());
    let words: Vec<&str> = raw[..cut.min(raw.len())]
        .split(' ')
        .filter(|w| !w.is_empty())
        .collect();
    let artist = main_artist(track);
    let want = clean_title(&track.title);
    let named = if artist.is_empty() || artist == want {
        None
    } else {
        find_name(&words, &artist)
    };
    let title = title_match(&want, &own, &words, named);
    let by = if named.is_some() {
        0.9
    } else {
        artist_match(&artist, c)
    };
    // A cover sold under another name has the plain title: the source knows.
    let cover = matches!(c.kind.as_deref(), Some("cover")) && flags & flag::COVER == 0;
    if cover && named.is_none() {
        return None;
    }

    let near = match (track.duration_ms, c.duration_ms) {
        (Some(a), Some(b)) => a.abs_diff(b) <= SURE_LENGTH_MS,
        _ => true,
    };
    // Without both lengths only the exact words will do.
    let known = track.duration_ms.is_some() && c.duration_ms.is_some();
    let other_version = version_flags(&c.title) & !flags != 0;
    let sure = by >= 0.8 && near && !other_version && title >= if known { 0.9 } else { 1.0 };

    let length = crate::score::length_score(track.duration_ms, c.duration_ms);
    // The plain song is a weak stand-in for a live or acoustic one.
    let missing = (flags & !version_flags(&c.title)).count_ones() as i32;
    let own_score = (0.5 * title + 0.3 * by + 0.2 * length) * 0.75f32.powi(missing);
    let best = score(track, c).max(if title >= 0.5 { own_score } else { 0.0 });
    Some(if sure {
        best.max(MIN_AUTO_SCORE)
    } else {
        best.min(CHOICE_MAX)
    })
}

/// The song's score for any search: an upload whose title names the artist
/// and the song in another way than "Artist - Title" is not missed.
pub(crate) fn rate(track: &Track, c: &ProviderTrack) -> f32 {
    let plain = score(track, c);
    if plain >= MIN_AUTO_SCORE {
        return plain;
    }
    judge(track, c)
        .filter(|s| *s >= MIN_AUTO_SCORE)
        .map_or(plain, |s| s.max(plain))
}

/// The wordings of a wider search, in rounds: the song with its artist, once
/// more with the artist's name joined up or split, then the song alone and
/// the artist alone.
pub(crate) fn wordings(title: &str, artist: &str) -> Vec<Vec<String>> {
    let (title, artist) = (title.trim(), artist.trim());
    let mut first = Vec::new();
    if !title.is_empty() && !artist.is_empty() {
        first.push(format!("{title} {artist}"));
        if let Some(other) = other_spelling(artist) {
            first.push(format!("{other} {title}"));
        } else if let Some(other) = other_spelling(title) {
            first.push(format!("{artist} {other}"));
        }
    }
    let mut second: Vec<String> = Vec::new();
    for t in [title, artist] {
        if !t.is_empty() && !second.iter().any(|s| s == t) {
            second.push(t.to_string());
        }
    }
    [first, second]
        .into_iter()
        .filter(|r| !r.is_empty())
        .collect()
}

/// A name joined up ("Leli Washi" to "LeliWashi") or split at its capitals
/// ("LeliWashi" to "Leli Washi"). `None` when there is no other way.
fn other_spelling(name: &str) -> Option<String> {
    let words: Vec<&str> = name.split_whitespace().collect();
    if words.len() == 2 && words.iter().all(|w| w.chars().all(char::is_alphanumeric)) {
        return Some(words.concat());
    }
    if words.len() > 2 {
        return None;
    }
    let mut out = String::new();
    let mut small = false;
    for ch in name.chars() {
        if small && ch.is_uppercase() {
            out.push(' ');
        }
        small = ch.is_lowercase();
        out.push(ch);
    }
    (out != name).then_some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serene_types::ProviderArtistRef;

    fn song(title: &str, artist: &str, secs: Option<u64>) -> Track {
        Track {
            title: title.into(),
            artist_display: artist.into(),
            duration_ms: secs.map(|s| s * 1000),
            ..Default::default()
        }
    }

    fn up(title: &str, by: &str, secs: u64) -> ProviderTrack {
        ProviderTrack {
            id: "x".into(),
            title: title.into(),
            artists: vec![ProviderArtistRef {
                name: by.into(),
                ..Default::default()
            }],
            duration_ms: Some(secs * 1000),
            ..Default::default()
        }
    }

    fn ukufa() -> Track {
        song("Ukufa", "uMgqashiyo Ndlovu", Some(290))
    }

    #[test]
    fn an_upload_that_names_artist_and_song_is_sure() {
        for t in [
            "uMgqashiyo Ndlovu - Ukufa",
            "Umgqashiyo Ndlovu Ukufa (Official Music Video)",
            "UKUFA by Mgqashiyo Ndlovu 2023",
            "uMgqashiyoNdlovu Ukufa official audio",
            "uMgqashiyo Ndlovu - Ukufa ft. Somebody Else",
        ] {
            let s = judge(&ukufa(), &up(t, "Maskandi Channel", 295));
            assert!(s.is_some_and(|s| s >= MIN_AUTO_SCORE), "{t}: {s:?}");
        }
        // The plain score turned this one down.
        let c = up("Umgqashiyo Ndlovu Ukufa", "Maskandi Channel", 295);
        assert!(score(&ukufa(), &c) < MIN_AUTO_SCORE);
        assert!(rate(&ukufa(), &c) >= MIN_AUTO_SCORE);
    }

    #[test]
    fn other_recordings_and_long_ones_are_left_out() {
        for (t, secs) in [
            ("uMgqashiyo Ndlovu - Ukufa (Cover)", 290),
            ("Ukufa karaoke uMgqashiyo Ndlovu", 290),
            ("uMgqashiyo Ndlovu - Ukufa slowed + reverb", 330),
            ("uMgqashiyo Ndlovu - Ukufa sped up", 240),
            ("Best of uMgqashiyo Ndlovu Ukufa", 290),
            ("Maskandi mix 2024 uMgqashiyo Ndlovu Ukufa", 290),
            ("uMgqashiyo Ndlovu - Ukufa", 3600),
        ] {
            assert_eq!(judge(&ukufa(), &up(t, "Someone", secs)), None, "{t}");
        }
        let s = song("Ukufa", "uMgqashiyo Ndlovu", None);
        assert_eq!(judge(&s, &up("uMgqashiyo Ndlovu Ukufa", "x", 3600)), None);
    }

    #[test]
    fn a_song_that_is_itself_a_mix_or_a_slowed_version_is_found() {
        let s = song("Summer Mix", "DJ Blue", Some(3600));
        assert!(judge(&s, &up("DJ Blue - Summer Mix", "Radio", 3605)).unwrap() >= MIN_AUTO_SCORE);
        let s = song("Neon (Slowed)", "Nova", Some(250));
        assert!(judge(&s, &up("Nova - Neon (Slowed)", "x", 250)).unwrap() >= MIN_AUTO_SCORE);
        let s = song("Neon", "Nova", Some(250));
        let c = up("Nova - Neon (Original Mix)", "x", 250);
        assert!(judge(&s, &c).unwrap() >= MIN_AUTO_SCORE);
    }

    #[test]
    fn unsure_uploads_are_only_choices() {
        for (t, by, secs) in [
            ("Ukufa", "Someone Else", 290),                 // no artist anywhere
            ("uMgqashiyo Ndlovu - Ukufa Kwami", "x", 290),  // another title
            ("uMgqashiyo Ndlovu - Ukufa", "x", 200),        // another length
            ("uMgqashiyo Ndlovu - Ukufa (Live)", "x", 290), // another version
        ] {
            let s = judge(&ukufa(), &up(t, by, secs)).unwrap();
            assert!((0.35..MIN_AUTO_SCORE).contains(&s), "{t} by {by}: {s}");
        }
        // Without a length only the exact words are enough.
        let s = song("Ukufa", "uMgqashiyo Ndlovu", None);
        let ok = up("Ukufa uMgqashiyo Ndlovu", "x", 290);
        assert!(judge(&s, &ok).unwrap() >= MIN_AUTO_SCORE);
    }

    #[test]
    fn a_cover_by_another_act_is_left_out_but_an_upload_is_not() {
        let mut c = up("Ukufa", "Someone Else", 290);
        c.kind = Some("cover".into());
        assert_eq!(judge(&ukufa(), &c), None);
        c.title = "uMgqashiyo Ndlovu - Ukufa".into();
        assert!(judge(&ukufa(), &c).unwrap() >= MIN_AUTO_SCORE);
    }

    #[test]
    fn wordings_join_and_split_names() {
        assert_eq!(
            wordings("Ukufa", "uMgqashiyo Ndlovu"),
            vec![
                vec!["Ukufa uMgqashiyo Ndlovu", "uMgqashiyoNdlovu Ukufa"],
                vec!["Ukufa", "uMgqashiyo Ndlovu"]
            ]
        );
        assert_eq!(wordings("Neon", "LeliWashi")[0][1], "Leli Washi Neon");
        assert_eq!(wordings("Neon", ""), vec![vec!["Neon"]]);
    }
}
