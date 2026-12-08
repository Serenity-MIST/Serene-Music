//! Pure LRC helpers: parsing and "which line is showing".

use serene_types::LrcLine;

/// Milliseconds from a time tag body: `mm:ss`, `mm:ss.x`, `mm:ss.xx`,
/// `mm:ss.xxx` (or longer fractions, truncated to ms). Minutes may be any
/// number of digits and may exceed 59.
fn parse_time(tag: &str) -> Option<u64> {
    let (minutes, rest) = tag.split_once(':')?;
    let minutes = digits(minutes.trim())?;
    let (secs, frac) = match rest.split_once('.') {
        Some((s, f)) => (s, Some(f)),
        None => (rest, None),
    };
    let secs = digits(secs.trim())?;
    let frac_ms = match frac {
        None => 0,
        Some(f) => {
            let f = f.trim();
            let v = digits(f)?;
            match f.len() {
                1 => v * 100,
                2 => v * 10,
                3 => v,
                n => v / 10u64.checked_pow(n as u32 - 3)?,
            }
        }
    };
    minutes
        .checked_mul(60_000)?
        .checked_add(secs.checked_mul(1000)?)?
        .checked_add(frac_ms)
}

fn digits(s: &str) -> Option<u64> {
    if s.is_empty() || !s.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    s.parse().ok()
}

/// `[offset:+500]` body to a signed ms value (`+`/`-` optional).
fn parse_offset(tag: &str) -> Option<i64> {
    let (key, value) = tag.split_once(':')?;
    if !key.trim().eq_ignore_ascii_case("offset") {
        return None;
    }
    Some(
        value
            .trim()
            .trim_start_matches('+')
            .trim()
            .parse()
            .unwrap_or(0),
    )
}

/// One word of an enhanced LRC line (`<mm:ss.xx>word`), after any `[offset:]`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LyricWord {
    pub start_ms: u64,
    pub text: String,
}

/// A timed line with its word timings (empty when the line has none).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LineWords {
    pub start_ms: u64,
    pub text: String,
    pub words: Vec<LyricWord>,
}

/// Split a lyric body into clean text and word timings. `<mm:ss.xx>` tags
/// that don't parse as a time are kept as text.
fn split_words(body: &str) -> (String, Vec<(u64, String)>) {
    let mut words: Vec<(u64, String)> = Vec::new();
    let mut clean = String::new();
    let mut cur: Option<(u64, String)> = None;
    let mut rest = body;
    while let Some(open) = rest.find('<') {
        let tail = &rest[open + 1..];
        match tail
            .find('>')
            .and_then(|c| parse_time(&tail[..c]).map(|t| (c, t)))
        {
            Some((close, t)) => {
                let before = &rest[..open];
                clean.push_str(before);
                match cur.as_mut() {
                    Some((_, w)) => w.push_str(before),
                    None => {}
                }
                if let Some(done) = cur.take() {
                    words.push(done);
                }
                cur = Some((t, String::new()));
                rest = &tail[close + 1..];
            }
            None => {
                let upto = &rest[..open + 1];
                clean.push_str(upto);
                if let Some((_, w)) = cur.as_mut() {
                    w.push_str(upto);
                }
                rest = tail;
            }
        }
    }
    clean.push_str(rest);
    if let Some((_, w)) = cur.as_mut() {
        w.push_str(rest);
    }
    if let Some(done) = cur.take() {
        words.push(done);
    }
    let words = words
        .into_iter()
        .map(|(t, w)| (t, w.trim().to_string()))
        .filter(|(_, w)| !w.is_empty())
        .collect();
    (
        clean.split_whitespace().collect::<Vec<_>>().join(" "),
        words,
    )
}

/// Parse LRC text keeping word timings. Same lines, order and offset rules
/// as [`parse_lrc`].
pub fn parse_lrc_words(text: &str) -> Vec<LineWords> {
    let mut offset: i64 = 0;
    let mut raw: Vec<(u64, String, Vec<(u64, String)>)> = Vec::new();
    for line in text.trim_start_matches('\u{feff}').lines() {
        let mut rest = line.trim();
        let mut times: Vec<u64> = Vec::new();
        while let Some(end) = rest.strip_prefix('[').and_then(|r| r.find(']')) {
            let tag = &rest[1..=end];
            if let Some(t) = parse_time(tag) {
                times.push(t);
            } else if let Some(o) = parse_offset(tag) {
                offset = o;
            }
            rest = rest[end + 2..].trim_start();
        }
        let (lyric, words) = split_words(rest.trim());
        for t in times {
            raw.push((t, lyric.clone(), words.clone()));
        }
    }
    let shift = |t: u64| (i128::from(t) - i128::from(offset)).max(0) as u64;
    let mut lines: Vec<LineWords> = raw
        .into_iter()
        .map(|(t, text, words)| LineWords {
            start_ms: shift(t),
            text,
            words: words
                .into_iter()
                .map(|(s, w)| LyricWord {
                    start_ms: shift(s),
                    text: w,
                })
                .collect(),
        })
        .collect();
    // Vec::sort_by_key is stable, so equal times keep their file order.
    lines.sort_by_key(|l| l.start_ms);
    lines
}

/// Parse LRC text. Positive `[offset:]` means the lyrics show earlier
/// (subtracted from every time); times are clamped at 0. Word tags
/// (`<mm:ss.xx>`) are dropped from the text.
pub fn parse_lrc(text: &str) -> Vec<LrcLine> {
    parse_lrc_words(text)
        .into_iter()
        .map(|l| LrcLine {
            start_ms: l.start_ms,
            text: l.text,
        })
        .collect()
}

/// Index of the last line with `start_ms <= position_ms`; None before the
/// first line or when `lines` is empty. `lines` must be sorted by time.
pub fn line_at(lines: &[LrcLine], position_ms: u64) -> Option<usize> {
    lines
        .partition_point(|l| l.start_ms <= position_ms)
        .checked_sub(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn plain_lines_still_parse_and_text_is_unchanged() {
        let l = parse_lrc("[00:01.00]Hello there\n[00:03.50]Second <not a tag> line");
        assert_eq!(l.len(), 2);
        assert_eq!(l[0].text, "Hello there");
        assert_eq!(l[1].text, "Second <not a tag> line");
        assert!(parse_lrc_words("[00:01.00]Hello there")[0].words.is_empty());
    }

    #[test]
    fn enhanced_word_timings_are_read_and_stripped_from_the_line() {
        let src = "[offset:+500]\n[00:12.00]<00:12.00>Hello <00:12.50>big <00:13.20>world";
        let w = parse_lrc_words(src);
        assert_eq!(w.len(), 1);
        assert_eq!(w[0].start_ms, 11_500);
        assert_eq!(w[0].text, "Hello big world");
        let got: Vec<(u64, &str)> = w[0]
            .words
            .iter()
            .map(|x| (x.start_ms, x.text.as_str()))
            .collect();
        assert_eq!(got, [(11_500, "Hello"), (12_000, "big"), (12_700, "world")]);
        assert_eq!(parse_lrc(src)[0].text, "Hello big world");
    }

    #[test]
    fn repeated_time_tags_share_the_words() {
        let w = parse_lrc_words("[00:10.00][00:30.00]<00:10.00>La <00:10.40>la");
        assert_eq!(w.len(), 2);
        assert_eq!(w[1].start_ms, 30_000);
        assert_eq!(w[1].words.len(), 2);
    }
}
