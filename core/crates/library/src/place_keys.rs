//! Place keys for ordered lists: short strings that sort in list order, so a
//! move writes one row. A key is a base-62 fraction (`0-9A-Za-z`, byte order).
//!
//! Songs are mostly added at the end. Halving what is left there made a key
//! one character longer every six songs; counting up keeps it at about five.
//! Keys made the old way sort among these as before.

const DIGITS: &[u8] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
const BASE: u128 = 62;
/// Digits counted at an end of the list: 14 million places even in the worst case.
const COUNTED: usize = 5;

fn digit(c: u8) -> u128 {
    DIGITS.iter().position(|&d| d == c).unwrap_or(0) as u128
}

/// `len` digits of `key` from `from`, as a number.
fn number(key: &[u8], from: usize, len: usize) -> u128 {
    (from..from + len).fold(0, |n, i| n * BASE + key.get(i).map_or(0, |c| digit(*c)))
}

/// `prefix` and `n` in `len` digits. No zeros at the end: nothing fits between
/// "a" and "a0".
fn key(prefix: &[u8], mut n: u128, len: usize) -> String {
    let mut digits = vec![b'0'; len];
    for d in digits.iter_mut().rev() {
        *d = DIGITS[(n % BASE) as usize];
        n /= BASE;
    }
    let mut out = [prefix, &digits].concat();
    while out.last() == Some(&b'0') {
        out.pop();
    }
    out.into_iter().map(char::from).collect()
}

/// `n` rising keys after `after` and before `before` (None = that end is open).
/// `after` must sort before `before`.
pub(crate) fn keys_between(after: Option<&str>, before: Option<&str>, n: usize) -> Vec<String> {
    let count = n as u128;
    match (after.unwrap_or(""), before) {
        ("", None) => {
            let middle = number(b"U", 0, COUNTED);
            (1..=count).map(|i| key(b"", middle + i, COUNTED)).collect()
        }
        (a, None) => {
            let a = a.as_bytes();
            let full = a.iter().take_while(|c| **c == b'z').count();
            let from = number(a, full, COUNTED);
            let prefix = &a[..full];
            (1..=count)
                .map(|i| key(prefix, from + i, COUNTED))
                .collect()
        }
        ("", Some(b)) => {
            let b = b.as_bytes();
            let empty = b.iter().take_while(|c| **c == b'0').count();
            let to = number(b, empty, COUNTED);
            if to <= count {
                return spread(b"", b, count);
            }
            let prefix = &b[..empty];
            (0..count)
                .map(|i| key(prefix, to - count + i, COUNTED))
                .collect()
        }
        (a, Some(b)) => spread(a.as_bytes(), b.as_bytes(), count),
    }
}

/// Evenly between two keys, with as few digits as that needs.
fn spread(a: &[u8], b: &[u8], count: u128) -> Vec<String> {
    let at = |k: &[u8], i: usize| k.get(i).copied().unwrap_or(b'0');
    let same = (0..b.len()).take_while(|&i| at(a, i) == b[i]).count();
    let prefix = &b[..same];
    let mut len = 1;
    let mut from = number(a, same, len);
    let mut to = number(b, same, len);
    // 20 digits is the most a u128 holds; far more than any list needs.
    while to.saturating_sub(from) <= count && len < 20 {
        len += 1;
        from = number(a, same, len);
        to = number(b, same, len);
    }
    let room = to.saturating_sub(from);
    (1..=count)
        .map(|i| key(prefix, from + room * i / (count + 1), len))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serene_types::util;

    fn rising(keys: &[String]) {
        for w in keys.windows(2) {
            assert!(w[0] < w[1], "{} < {}", w[0], w[1]);
        }
    }

    #[test]
    fn keys_stay_short_when_songs_are_added_at_either_end() {
        let mut keys = keys_between(None, None, 13_000);
        for _ in 0..3_000 {
            let last = keys.last().cloned();
            keys.extend(keys_between(last.as_deref(), None, 1));
        }
        for _ in 0..3_000 {
            let first = keys.first().cloned();
            keys.splice(0..0, keys_between(None, first.as_deref(), 1));
        }
        rising(&keys);
        assert!(keys.iter().all(|k| k.len() <= 6));
    }

    #[test]
    fn keys_fit_between_any_two_also_old_ones() {
        let old = util::keys_between(None, None, 400);
        let mut all = old.clone();
        all.extend(keys_between(old.last().map(String::as_str), None, 50));
        rising(&all);
        for w in old.windows(2) {
            let mut k = vec![w[0].clone()];
            k.extend(keys_between(Some(&w[0]), Some(&w[1]), 7));
            k.push(w[1].clone());
            rising(&k);
        }
        // Always into the same gap.
        let (lo, mut hi) = ("U".to_string(), "V".to_string());
        for _ in 0..300 {
            let k = keys_between(Some(&lo), Some(&hi), 1).remove(0);
            assert!(lo < k && k < hi, "{lo} < {k} < {hi}");
            hi = k;
        }
        let first = keys_between(None, Some("00001"), 3);
        rising(&first);
        assert!(first[2].as_str() < "00001" && !first[0].is_empty());
    }
}
