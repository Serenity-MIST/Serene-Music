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

/// Parse LRC text. Positive `[offset:]` means the lyrics show earlier
/// (subtracted from every time); times are clamped at 0.
pub fn parse_lrc(text: &str) -> Vec<LrcLine> {
    let mut offset: i64 = 0;
    let mut raw: Vec<(u64, String)> = Vec::new();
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
        let lyric = rest.trim();
        for t in times {
            raw.push((t, lyric.to_string()));
        }
    }
    let mut lines: Vec<LrcLine> = raw
        .into_iter()
        .map(|(t, text)| LrcLine {
            start_ms: (i128::from(t) - i128::from(offset)).max(0) as u64,
            text,
        })
        .collect();
    // Vec::sort_by_key is stable, so equal times keep their file order.
    lines.sort_by_key(|l| l.start_ms);
    lines
}

/// Index of the last line with `start_ms <= position_ms`; None before the
/// first line or when `lines` is empty. `lines` must be sorted by time.
pub fn line_at(lines: &[LrcLine], position_ms: u64) -> Option<usize> {
    lines
        .partition_point(|l| l.start_ms <= position_ms)
        .checked_sub(1)
}
