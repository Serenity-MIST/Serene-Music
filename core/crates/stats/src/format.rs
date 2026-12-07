//! Auto-scaled duration text.

use serene_types::DurationText;

/// Auto-scaled listening time: under 1 h "45 min"; under 1 d "3 h 20 min";
/// otherwise "2 d 4 h" / "18 d 6 h". A zero second part is left out
/// ("3 h", "2 d"). `exact_minutes` is the floor of `ms` in minutes.
pub fn format_duration(ms: u64) -> DurationText {
    let mins = ms / 60_000;
    let text = if mins < 60 {
        format!("{mins} min")
    } else if mins < 24 * 60 {
        let (h, m) = (mins / 60, mins % 60);
        if m == 0 {
            format!("{h} h")
        } else {
            format!("{h} h {m} min")
        }
    } else {
        let (d, h) = (mins / 1440, (mins % 1440) / 60);
        if h == 0 {
            format!("{d} d")
        } else {
            format!("{d} d {h} h")
        }
    };
    DurationText {
        ms,
        text,
        exact_minutes: mins,
    }
}
