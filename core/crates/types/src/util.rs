//! Small helpers used by the real modules and the fakes: text normalising,
//! fractional sort keys, base64, semver compare, broadcast streams, dates.

use crate::EventStream;
use futures::StreamExt;
use tokio::sync::broadcast;

/// Lower-case, strip common accents, turn punctuation into spaces and collapse
/// whitespace. Used for search and name matching.
pub fn normalise(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars().flat_map(|c| c.to_lowercase()) {
        let mapped = match c {
            'à' | 'á' | 'â' | 'ã' | 'ä' | 'å' => 'a',
            'ç' => 'c',
            'è' | 'é' | 'ê' | 'ë' => 'e',
            'ì' | 'í' | 'î' | 'ï' => 'i',
            'ñ' => 'n',
            'ò' | 'ó' | 'ô' | 'õ' | 'ö' | 'ø' => 'o',
            'ù' | 'ú' | 'û' | 'ü' => 'u',
            'ý' | 'ÿ' => 'y',
            c if c.is_alphanumeric() => c,
            _ => ' ',
        };
        out.push(mapped);
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// true if every word of `query` appears (as a substring) in `haystack`, both
/// normalised. An empty query matches nothing.
pub fn matches_words(haystack: &str, query: &str) -> bool {
    let h = normalise(haystack);
    let q = normalise(query);
    !q.is_empty() && q.split(' ').all(|w| h.contains(w))
}

/// Similarity of two strings by normalised word sets (Jaccard), 0.0..=1.0.
pub fn word_similarity(a: &str, b: &str) -> f32 {
    let a = normalise(a);
    let b = normalise(b);
    if a.is_empty() && b.is_empty() {
        return 1.0;
    }
    let sa: std::collections::BTreeSet<&str> = a.split(' ').filter(|w| !w.is_empty()).collect();
    let sb: std::collections::BTreeSet<&str> = b.split(' ').filter(|w| !w.is_empty()).collect();
    let inter = sa.intersection(&sb).count() as f32;
    let union = sa.union(&sb).count() as f32;
    if union == 0.0 { 0.0 } else { inter / union }
}

const DIGITS: &[u8] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";

fn digit_val(c: u8) -> usize {
    DIGITS.iter().position(|&d| d == c).unwrap_or(0)
}

/// A fractional-index key strictly between `a` and `b` (byte order).
/// `None` means the start / end of the list. Keys use `0-9A-Za-z`.
pub fn key_between(a: Option<&str>, b: Option<&str>) -> String {
    midpoint(a.unwrap_or(""), b)
}

fn midpoint(a: &str, b: Option<&str>) -> String {
    if let Some(b) = b {
        let ab = a.as_bytes();
        let bb = b.as_bytes();
        let mut n = 0;
        while n < bb.len() && ab.get(n).copied().unwrap_or(b'0') == bb[n] {
            n += 1;
        }
        if n > 0 && n < bb.len() {
            let rest_a = if n < a.len() { &a[n..] } else { "" };
            return format!("{}{}", &b[..n], midpoint(rest_a, Some(&b[n..])));
        }
    }
    let da = a.bytes().next().map(digit_val).unwrap_or(0);
    let db = b
        .and_then(|b| b.bytes().next())
        .map(digit_val)
        .unwrap_or(DIGITS.len());
    if db > da + 1 {
        (DIGITS[(da + db) / 2] as char).to_string()
    } else if let Some(b) = b.filter(|b| b.len() > 1) {
        b[..1].to_string()
    } else {
        let rest = if a.len() > 1 { &a[1..] } else { "" };
        format!("{}{}", DIGITS[da] as char, midpoint(rest, None))
    }
}

/// `n` increasing keys after `after` (and before `before`).
pub fn keys_between(after: Option<&str>, before: Option<&str>, n: usize) -> Vec<String> {
    let mut out = Vec::with_capacity(n);
    let mut lo = after.map(str::to_string);
    for _ in 0..n {
        let k = key_between(lo.as_deref(), before);
        lo = Some(k.clone());
        out.push(k);
    }
    out
}

/// SplitMix64: a tiny deterministic PRNG (the types crate has no `rand`).
#[derive(Debug, Clone)]
pub struct SplitMix64(pub u64);

impl SplitMix64 {
    /// Next 64 random bits.
    pub fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    /// Fisher-Yates shuffle in place.
    pub fn shuffle<T>(&mut self, v: &mut [T]) {
        for i in (1..v.len()).rev() {
            let j = (self.next_u64() % (i as u64 + 1)) as usize;
            v.swap(i, j);
        }
    }
}

/// FNV-1a 64-bit hash, for the fake "key" tags and seeds.
pub fn fnv1a(data: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in data {
        h ^= *b as u64;
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    h
}

const B64: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

/// Standard padded base64.
pub fn base64_encode(data: &[u8]) -> String {
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let b = [
            chunk[0],
            *chunk.get(1).unwrap_or(&0),
            *chunk.get(2).unwrap_or(&0),
        ];
        let n = ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | b[2] as u32;
        out.push(B64[(n >> 18) as usize & 63] as char);
        out.push(B64[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 {
            B64[(n >> 6) as usize & 63] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            B64[n as usize & 63] as char
        } else {
            '='
        });
    }
    out
}

/// Decode standard padded base64; None if malformed.
pub fn base64_decode(s: &str) -> Option<Vec<u8>> {
    let s = s.as_bytes();
    if s.len() % 4 != 0 {
        return None;
    }
    let mut out = Vec::with_capacity(s.len() / 4 * 3);
    for chunk in s.chunks(4) {
        let mut n: u32 = 0;
        let mut pad = 0;
        for (i, &c) in chunk.iter().enumerate() {
            let v = if c == b'=' {
                if i < 2 {
                    return None;
                }
                pad += 1;
                0
            } else {
                if pad > 0 {
                    return None;
                }
                B64.iter().position(|&d| d == c)? as u32
            };
            n = (n << 6) | v;
        }
        out.push((n >> 16) as u8);
        if pad < 2 {
            out.push((n >> 8) as u8);
        }
        if pad < 1 {
            out.push(n as u8);
        }
    }
    Some(out)
}

/// Compare two "x.y.z" versions numerically (missing parts are 0).
pub fn semver_cmp(a: &str, b: &str) -> std::cmp::Ordering {
    let parse = |s: &str| -> Vec<u64> {
        s.split(['-', '+'])
            .next()
            .unwrap_or("")
            .split('.')
            .map(|p| p.parse().unwrap_or(0))
            .collect()
    };
    let (pa, pb) = (parse(a), parse(b));
    for i in 0..pa.len().max(pb.len()) {
        let o = pa.get(i).unwrap_or(&0).cmp(pb.get(i).unwrap_or(&0));
        if o != std::cmp::Ordering::Equal {
            return o;
        }
    }
    std::cmp::Ordering::Equal
}

/// A new subscriber of a broadcast channel as an [`EventStream`]. Lagged
/// messages are skipped; the stream ends when the sender is dropped.
pub fn broadcast_stream<T: Clone + Send + 'static>(tx: &broadcast::Sender<T>) -> EventStream<T> {
    let rx = tx.subscribe();
    futures::stream::unfold(rx, |mut rx| async move {
        loop {
            match rx.recv().await {
                Ok(v) => return Some((v, rx)),
                Err(broadcast::error::RecvError::Lagged(_)) => continue,
                Err(broadcast::error::RecvError::Closed) => return None,
            }
        }
    })
    .boxed()
}

/// "YYYY-MM-DD" of a unix-ms time shifted by `tz_offset_min`.
pub fn local_date(at_ms: i64, tz_offset_min: i32) -> chrono::NaiveDate {
    local_datetime(at_ms, tz_offset_min).date()
}

/// Local date-time of a unix-ms time shifted by `tz_offset_min`.
pub fn local_datetime(at_ms: i64, tz_offset_min: i32) -> chrono::NaiveDateTime {
    let shifted = at_ms + tz_offset_min as i64 * 60_000;
    chrono::DateTime::from_timestamp_millis(shifted)
        .unwrap_or_default()
        .naive_utc()
}

/// Today's UTC date.
pub fn today_utc() -> chrono::NaiveDate {
    chrono::Utc::now().date_naive()
}

/// "m:ss" for a duration in ms.
pub fn mmss(ms: u64) -> String {
    let s = ms / 1000;
    format!("{}:{:02}", s / 60, s % 60)
}
