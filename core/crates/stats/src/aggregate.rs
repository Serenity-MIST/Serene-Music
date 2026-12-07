//! Pure maths over play events: totals, streaks, heatmap, monthly minutes.

use crate::format::format_duration;
use crate::period::{local_date, local_ms};
use chrono::{Datelike, NaiveDate};
use serene_types::{Device, DeviceId, DeviceTotal, Heatmap, ListeningTotals, PlayEvent, Streaks};
use std::collections::{BTreeMap, BTreeSet};

const HOUR_MS: i64 = 3_600_000;
const DAY_MS: i64 = 86_400_000;

/// Time played by one event, in ms.
pub fn event_ms(e: &PlayEvent) -> u64 {
    u64::from(e.seconds_played) * 1000
}

/// Total, play count and per-device split (longest first, then id).
pub fn totals(events: &[PlayEvent], devices: &[Device]) -> ListeningTotals {
    let total: u64 = events.iter().map(event_ms).sum();
    let mut per: BTreeMap<&str, u64> = BTreeMap::new();
    for e in events {
        *per.entry(e.device_id.0.as_str()).or_insert(0) += event_ms(e);
    }
    let mut per_device: Vec<DeviceTotal> = per
        .into_iter()
        .map(|(id, ms)| DeviceTotal {
            device_name: devices
                .iter()
                .find(|d| d.id.0 == id)
                .map(|d| d.name.clone())
                .unwrap_or_else(|| "Unknown device".into()),
            device_id: DeviceId(id.to_string()),
            time: format_duration(ms),
        })
        .collect();
    // Stable sort over id-ordered input: ties stay in id order.
    per_device.sort_by_key(|d| std::cmp::Reverse(d.time.ms));
    ListeningTotals {
        total: format_duration(total),
        plays: u32::try_from(events.len()).unwrap_or(u32::MAX),
        per_device,
    }
}

/// The set of local dates with at least one play.
pub fn play_days(events: &[PlayEvent]) -> BTreeSet<NaiveDate> {
    events
        .iter()
        .map(|e| local_date(e.started_at, e.tz_offset_min))
        .collect()
}

/// Longest run of consecutive days: (length, first day, last day).
pub fn longest_run(days: &BTreeSet<NaiveDate>) -> (u32, Option<NaiveDate>, Option<NaiveDate>) {
    let (mut best, mut best_start, mut best_end) = (0u32, None, None);
    let (mut run, mut start, mut prev): (u32, Option<NaiveDate>, Option<NaiveDate>) =
        (0, None, None);
    for d in days {
        if prev.is_some_and(|p| p.succ_opt() == Some(*d)) {
            run += 1;
        } else {
            run = 1;
            start = Some(*d);
        }
        if run > best {
            best = run;
            best_start = start;
            best_end = Some(*d);
        }
        prev = Some(*d);
    }
    (best, best_start, best_end)
}

/// Current and longest streaks. "Today" is taken in the offset of the most
/// recent event; the current streak counts back from today, or from yesterday
/// when nothing has been played yet today.
pub fn streaks(events: &[PlayEvent], now: i64) -> Streaks {
    let days = play_days(events);
    let offset = events
        .iter()
        .max_by_key(|e| e.started_at)
        .map(|e| e.tz_offset_min)
        .unwrap_or(0);
    let today = local_date(now, offset);
    let mut current = 0;
    let mut d = if days.contains(&today) {
        Some(today)
    } else {
        today.pred_opt().filter(|y| days.contains(y))
    };
    while let Some(x) = d.filter(|x| days.contains(x)) {
        current += 1;
        d = x.pred_opt();
    }
    let (longest, s, e) = longest_run(&days);
    Streaks {
        current_days: current,
        longest_days: longest,
        longest_start: s.map(fmt_date),
        longest_end: e.map(fmt_date),
    }
}

fn fmt_date(d: NaiveDate) -> String {
    d.format("%Y-%m-%d").to_string()
}

/// 7 x 24 minutes by local weekday (0 = Monday) and hour. A play that runs
/// over an hour boundary is split across the hours it covers. Summed in ms and
/// floored to whole minutes at the end.
pub fn heatmap(events: &[PlayEvent]) -> Heatmap {
    let mut ms = [[0u64; 24]; 7];
    for e in events {
        let mut pos = local_ms(e.started_at, e.tz_offset_min);
        let end = pos.saturating_add(i64::from(e.seconds_played) * 1000);
        while pos < end {
            let next = (pos.div_euclid(HOUR_MS) + 1) * HOUR_MS;
            let slice = next.min(end) - pos;
            let day = pos.div_euclid(DAY_MS);
            // 1970-01-01 was a Thursday (3 days after Monday).
            let weekday = (day + 3).rem_euclid(7) as usize;
            let hour = (pos.rem_euclid(DAY_MS) / HOUR_MS) as usize;
            ms[weekday][hour] += slice as u64;
            pos = next;
        }
    }
    let minutes: Vec<Vec<u32>> = ms
        .iter()
        .map(|row| {
            row.iter()
                .map(|m| u32::try_from(m / 60_000).unwrap_or(u32::MAX))
                .collect()
        })
        .collect();
    let max_minutes = minutes.iter().flatten().copied().max().unwrap_or(0);
    Heatmap {
        minutes,
        max_minutes,
    }
}

/// Seconds played per calendar month (12 entries) by each event's local start date.
pub fn month_seconds(events: &[PlayEvent]) -> [u64; 12] {
    let mut secs = [0u64; 12];
    for e in events {
        let m = local_date(e.started_at, e.tz_offset_min).month0() as usize;
        secs[m] += u64::from(e.seconds_played);
    }
    secs
}

/// Whole minutes per month.
pub fn minutes_per_month(secs: &[u64; 12]) -> Vec<u32> {
    secs.iter()
        .map(|s| u32::try_from(s / 60).unwrap_or(u32::MAX))
        .collect()
}

/// Busiest month (1..=12); ties go to the earlier month; `None` if nothing was played.
pub fn top_month(secs: &[u64; 12]) -> Option<u32> {
    let mut best: Option<(usize, u64)> = None;
    for (i, &s) in secs.iter().enumerate() {
        if s > 0 && best.is_none_or(|(_, b)| s > b) {
            best = Some((i, s));
        }
    }
    best.map(|(i, _)| i as u32 + 1)
}
