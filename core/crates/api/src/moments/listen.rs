//! Small things noted while listening: drives, where a song's good part
//! starts, and how smoothly playback went each day. Kept on this phone only.

use super::{CAR_KEY, DAY_MS, Drive, LONGEST_DRIVE_MS, read_drives, read_json, switch, write_json};
use crate::moments_api::DayScore;
use crate::state::Core;
use anyhow::Result;
use serene_types as st;
use std::collections::BTreeMap;

// ===========================================================================
// In the car
// ===========================================================================

/// Drives older than this are forgotten.
const KEEP_DRIVES_MS: i64 = 400 * DAY_MS;

pub(crate) async fn set_in_car(core: &Core, in_car: bool, now: i64) -> Result<()> {
    let _one = core.moments_write.lock().await;
    let mut drives: Vec<Drive> = read_drives(core).await;
    let before = drives.clone();
    drives.retain(|(from, _)| *from > now - KEEP_DRIVES_MS && *from <= now);
    // A drive left open long ago (the app was closed) did not last until now.
    for d in &mut drives {
        if d.1.is_none() && now - d.0 > LONGEST_DRIVE_MS {
            d.1 = Some(d.0 + LONGEST_DRIVE_MS);
        }
    }
    let open = drives.iter_mut().rev().find(|d| d.1.is_none());
    match (open, in_car) {
        (Some(d), false) => d.1 = Some(now),
        (None, true) => drives.push((now, None)),
        // Said twice: nothing new.
        _ => {}
    }
    if drives != before {
        write_json(core, CAR_KEY, &drives).await?;
        // Songs read before this don't know about the drive.
        super::forget_pool(core);
    }
    Ok(())
}

// ===========================================================================
// The good part
// ===========================================================================

/// Device setting, off unless switched on: start songs at the good part.
const GOOD_PART_KEY: &str = "good_part_start";
/// Device setting: songs always played from 0:00, a list of ids.
const FULL_KEY: &str = "moments.play_full";
/// Device setting: where the person jumped to, `{ "<track id>": [ms, ...] }`.
const SEEKS_KEY: &str = "moments.seeks";
/// Only jumps from the first part of a song say where it should start.
const EARLY_MS: i64 = 20_000;
/// Two jumps this close to each other mean the same place.
const SAME_PLACE_MS: i64 = 10_000;
const SEEKS_PER_SONG: usize = 6;
const SEEK_SONGS: usize = 2_000;
const FULL_SONGS: usize = 5_000;

pub(crate) async fn good_part(core: &Core, track_id: &str) -> Result<Option<i64>> {
    if !switch(core, GOOD_PART_KEY, false).await {
        return Ok(None);
    }
    if is_full(core, track_id).await {
        return Ok(None);
    }
    let id = st::SereneId::from(track_id);
    let Some(length) = core
        .services
        .catalog
        .track(&id)
        .await?
        .and_then(|t| t.duration_ms)
        .and_then(|d| i64::try_from(d).ok())
    else {
        // Without a length there is no telling what is too far in.
        return Ok(None);
    };
    let seeks: BTreeMap<String, Vec<i64>> = read_json(core, SEEKS_KEY).await;
    let start = match seeks.get(track_id).and_then(|v| learned(v)) {
        Some(ms) => Some(ms),
        None => super::stored_sounds(core)
            .await
            .get(track_id)
            .and_then(|h| h.intro_end_ms),
    };
    // Never so far in that a real part of the song is missed.
    Ok(start.filter(|ms| *ms > 0 && ms.saturating_mul(10) <= length.saturating_mul(4)))
}

/// The newest place jumped to twice: the earlier of the two, so nothing is
/// missed.
fn learned(seeks: &[i64]) -> Option<i64> {
    seeks.iter().enumerate().rev().find_map(|(i, a)| {
        seeks[..i]
            .iter()
            .rev()
            .find(|b| (*a - **b).abs() <= SAME_PLACE_MS)
            .map(|b| *a.min(b))
    })
}

pub(crate) async fn note_seek(core: &Core, track_id: &str, from: i64, to: i64) -> Result<()> {
    // A private session teaches nothing.
    if core.player.lock().private_session
        || !(0..=EARLY_MS).contains(&from)
        || to <= from
        || track_id.is_empty()
    {
        return Ok(());
    }
    let _one = core.moments_write.lock().await;
    let mut all: BTreeMap<String, Vec<i64>> = read_json(core, SEEKS_KEY).await;
    if all.len() >= SEEK_SONGS && !all.contains_key(track_id) {
        // Full: songs jumped in only once make room first.
        let goes = all
            .iter()
            .min_by_key(|(_, v)| v.len())
            .map(|(id, _)| id.clone());
        if let Some(id) = goes {
            all.remove(&id);
        }
    }
    let list = all.entry(track_id.to_string()).or_default();
    list.push(to);
    let extra = list.len().saturating_sub(SEEKS_PER_SONG);
    list.drain(..extra);
    write_json(core, SEEKS_KEY, &all).await
}

pub(crate) async fn is_full(core: &Core, track_id: &str) -> bool {
    let full: Vec<String> = read_json(core, FULL_KEY).await;
    full.iter().any(|t| t == track_id)
}

pub(crate) async fn play_full(core: &Core, track_id: &str, on: bool) -> Result<()> {
    let _one = core.moments_write.lock().await;
    let mut full: Vec<String> = read_json(core, FULL_KEY).await;
    full.retain(|t| t != track_id);
    if on {
        full.push(track_id.to_string());
        let extra = full.len().saturating_sub(FULL_SONGS);
        full.drain(..extra);
    }
    write_json(core, FULL_KEY, &full).await
}

// ===========================================================================
// How smoothly it played
// ===========================================================================

/// Device setting: per day, `{ "YYYY-MM-DD": { "n", "ms", "stops", "why" } }`.
const DAYS_KEY: &str = "moments.playback_days";
const KEEP_DAYS: i64 = 60;
/// Start times kept per day, enough for a true middle one.
const TIMES_PER_DAY: usize = 300;
/// A start slower than this says no more than this.
const SLOWEST_MS: i64 = 60_000;

#[flutter_rust_bridge::frb(ignore)]
#[derive(Default, Clone, serde::Serialize, serde::Deserialize)]
#[serde(default)]
struct Day {
    /// Song starts.
    n: u32,
    /// How long they took.
    ms: Vec<u32>,
    stops: u32,
    why: BTreeMap<String, u32>,
}

async fn note_day(core: &Core, change: impl FnOnce(&mut Day)) -> Result<()> {
    let _one = core.moments_write.lock().await;
    let today = chrono::Local::now().date_naive();
    let mut days: BTreeMap<String, Day> = read_json(core, DAYS_KEY).await;
    change(days.entry(today.to_string()).or_default());
    // `YYYY-MM-DD` sorts as text.
    let oldest = (today - chrono::Duration::days(KEEP_DAYS - 1)).to_string();
    days.retain(|d, _| *d >= oldest);
    write_json(core, DAYS_KEY, &days).await
}

pub(crate) async fn note_start(core: &Core, ms: i64) -> Result<()> {
    if ms < 0 {
        return Ok(());
    }
    let ms = ms.min(SLOWEST_MS) as u32;
    note_day(core, |d| {
        if d.ms.len() < TIMES_PER_DAY {
            d.ms.push(ms);
        } else {
            // Full: replace the oldest, round and round.
            let at = d.n as usize % TIMES_PER_DAY;
            d.ms[at] = ms;
        }
        d.n = d.n.saturating_add(1);
    })
    .await
}

pub(crate) async fn note_stop(core: &Core, why: &str) -> Result<()> {
    let why: String = why.trim().chars().take(60).collect();
    tracing::info!(why = %why, "the music stopped by itself");
    note_day(core, |d| {
        d.stops = d.stops.saturating_add(1);
        // A handful of causes is enough to see a pattern.
        if d.why.len() < 20 || d.why.contains_key(&why) {
            *d.why.entry(why).or_default() += 1;
        }
    })
    .await
}

/// 100 for a day where every song started within half a second and nothing
/// stopped. Slow starts take up to 30 points (all 30 at 5 s, in a straight
/// line from half a second). Stops take up to 70: all of them when one song
/// in five stopped by itself.
pub(crate) fn score(typical_ms: i64, starts: u32, stops: u32) -> u32 {
    let slow = ((typical_ms - 500) as f64 / 4_500.0).clamp(0.0, 1.0) * 30.0;
    let share = f64::from(stops) / f64::from(starts.max(1));
    let stopped = (share * 5.0).min(1.0) * 70.0;
    (100.0 - slow - stopped).round().clamp(0.0, 100.0) as u32
}

pub(crate) async fn scores(core: &Core, days: u32) -> Result<Vec<DayScore>> {
    let all: BTreeMap<String, Day> = read_json(core, DAYS_KEY).await;
    let days = if days == 0 {
        KEEP_DAYS as usize
    } else {
        days as usize
    };
    Ok(all
        .into_iter()
        .rev()
        .take(days)
        .map(|(day, d)| {
            let mut ms = d.ms;
            ms.sort_unstable();
            let typical = ms.get(ms.len() / 2).copied().map_or(0, i64::from);
            DayScore {
                score: score(typical, d.n, d.stops),
                day,
                starts: d.n,
                typical_start_ms: typical,
                stops: d.stops,
            }
        })
        .collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_newest_place_jumped_to_twice_is_learned() {
        assert_eq!(learned(&[]), None);
        assert_eq!(learned(&[40_000]), None);
        assert_eq!(learned(&[40_000, 90_000]), None);
        assert_eq!(learned(&[40_000, 90_000, 46_000]), Some(40_000));
        assert_eq!(learned(&[40_000, 41_000, 70_000, 65_000]), Some(65_000));
    }

    #[test]
    fn the_score_is_the_documented_sum() {
        assert_eq!(score(300, 40, 0), 100);
        assert_eq!(score(5_000, 40, 0), 70);
        assert_eq!(score(2_750, 40, 0), 85);
        assert_eq!(score(400, 50, 5), 65);
        assert_eq!(score(400, 5, 5), 30);
        assert_eq!(score(60_000, 0, 9), 0);
    }
}
