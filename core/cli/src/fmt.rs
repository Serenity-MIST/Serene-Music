//! Small text helpers shared by every command.

use serene_types::*;

/// `3:07` or `1:02:03`; `?` when unknown.
pub fn mmss(ms: Option<u64>) -> String {
    match ms {
        None => "?".to_string(),
        Some(ms) => {
            let s = ms / 1000;
            if s >= 3600 {
                format!("{}:{:02}:{:02}", s / 3600, (s / 60) % 60, s % 60)
            } else {
                format!("{}:{:02}", s / 60, s % 60)
            }
        }
    }
}

/// `2026-12-07 09:30:00 UTC`.
pub fn when(ms: UnixMs) -> String {
    match chrono_free_utc(ms) {
        Some(s) => s,
        None => ms.to_string(),
    }
}

/// UTC date and time from unix milliseconds, without pulling in chrono.
fn chrono_free_utc(ms: i64) -> Option<String> {
    if ms < 0 {
        return None;
    }
    let secs = ms / 1000;
    let days = secs / 86_400;
    let rem = secs % 86_400;
    // Civil-from-days (Howard Hinnant).
    let z = days + 719_468;
    let era = z / 146_097;
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    Some(format!(
        "{y:04}-{m:02}-{d:02} {:02}:{:02}:{:02} UTC",
        rem / 3600,
        (rem / 60) % 60,
        rem % 60
    ))
}

/// `Title — Artist (Album) [3:07] id=<serene id>`.
pub fn track_line(t: &Track) -> String {
    let mut s = format!("{} — {}", t.title, t.artist_display);
    if let Some(a) = &t.album_title {
        s.push_str(&format!(" ({a})"));
    }
    s.push_str(&format!(" [{}]", mmss(t.duration_ms)));
    if t.is_local {
        s.push_str(" local");
    }
    s.push_str(&format!(" id={}", t.id));
    s
}

pub fn album_line(a: &Album) -> String {
    format!(
        "{} — {} [{}{}] id={}",
        a.title,
        a.artist_display,
        a.release_date.as_deref().unwrap_or("?"),
        a.track_count
            .map(|n| format!(", {n} tracks"))
            .unwrap_or_default(),
        a.id
    )
}

pub fn artist_line(a: &Artist) -> String {
    format!("{} id={}", a.name, a.id)
}

/// `GB-XYZ` style provider track line used by raw plugin search.
pub fn provider_track_line(t: &ProviderTrack) -> String {
    let artists = t
        .artists
        .iter()
        .map(|a| a.name.as_str())
        .collect::<Vec<_>>()
        .join(", ");
    let mut s = format!("{} — {}", t.title, artists);
    if let Some(a) = &t.album {
        s.push_str(&format!(" ({})", a.title));
    }
    s.push_str(&format!(" [{}] id={}", mmss(t.duration_ms), t.id));
    if let Some(i) = &t.isrc {
        s.push_str(&format!(" isrc={i}"));
    }
    s
}

pub fn json_or_text(s: &str) -> serde_json::Value {
    serde_json::from_str(s).unwrap_or_else(|_| serde_json::Value::String(s.to_string()))
}
