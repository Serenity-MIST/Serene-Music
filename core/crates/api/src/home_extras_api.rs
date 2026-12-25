//! Small Home features: pinned shortcuts, "On this day" and snoozed songs.
//!
//! - Pins are the synced setting `home.pins` (a JSON list of `{kind, id}`).
//! - Snoozes are the synced setting `snooze.tracks` (`{track id: until_ms}`),
//!   read by the mixes so they leave a snoozed song out until it ends.

use crate::models::Track;
use crate::state;
use serene_mixes::snooze::{read_snoozes, write_snoozes};
use serene_types as st;
use std::collections::{BTreeMap, HashMap};

const PINS_KEY: &str = "home.pins";
/// Most shortcuts Home can hold.
pub const MAX_HOME_PINS: usize = 6;
const DAY_MS: i64 = 86_400_000;
const DEFAULT_SNOOZE_DAYS: u32 = 30;

// --- pins ----------------------------------------------------------------------

/// What kind of thing is pinned to Home.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PinKind {
    Playlist,
    Album,
    Artist,
    Song,
}

impl PinKind {
    fn as_str(self) -> &'static str {
        match self {
            PinKind::Playlist => "playlist",
            PinKind::Album => "album",
            PinKind::Artist => "artist",
            PinKind::Song => "song",
        }
    }
    fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "playlist" => PinKind::Playlist,
            "album" => PinKind::Album,
            "artist" => PinKind::Artist,
            "song" => PinKind::Song,
            _ => return None,
        })
    }
}

/// A pinned shortcut with what Home needs to draw it.
#[derive(Debug, Clone, PartialEq)]
pub struct HomePin {
    pub kind: PinKind,
    pub id: String,
    pub title: String,
    pub subtitle: String,
    pub artwork_url: Option<String>,
}

/// A pin without the display text (for re-ordering).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HomePinRef {
    pub kind: PinKind,
    pub id: String,
}

async fn read_pins(lib: &dyn st::traits::LibraryStore) -> anyhow::Result<Vec<HomePinRef>> {
    let raw: Vec<(String, String)> = lib
        .setting(PINS_KEY)
        .await?
        .and_then(|v| serde_json::from_value::<Vec<serde_json::Value>>(v).ok())
        .unwrap_or_default()
        .into_iter()
        .filter_map(|v| {
            Some((
                v.get("kind")?.as_str()?.to_string(),
                v.get("id")?.as_str()?.to_string(),
            ))
        })
        .collect();
    Ok(raw
        .into_iter()
        .filter_map(|(k, id)| PinKind::parse(&k).map(|kind| HomePinRef { kind, id }))
        .collect())
}

async fn write_pins(lib: &dyn st::traits::LibraryStore, pins: &[HomePinRef]) -> anyhow::Result<()> {
    let v: Vec<serde_json::Value> = pins
        .iter()
        .map(|p| serde_json::json!({"kind": p.kind.as_str(), "id": p.id}))
        .collect();
    lib.set_setting(PINS_KEY, &serde_json::Value::Array(v))
        .await?;
    Ok(())
}

/// The pinned shortcuts in order, with title, subtitle and picture filled
/// from the library. Pins whose item no longer exists are left out.
/// Used by: Home shortcuts.
pub async fn home_pins() -> anyhow::Result<Vec<HomePin>> {
    let s = state::services()?;
    let lib = s.library.as_ref();
    let mut out = Vec::new();
    for p in read_pins(lib).await? {
        let sid = st::SereneId::from(p.id.as_str());
        let pin = match p.kind {
            PinKind::Playlist => lib.playlist(&sid).await?.map(|x| HomePin {
                kind: p.kind,
                id: p.id.clone(),
                title: x.name,
                subtitle: format!("{} songs", x.track_count),
                artwork_url: x.cover_url,
            }),
            PinKind::Album => lib.album(&sid).await?.map(|x| HomePin {
                kind: p.kind,
                id: p.id.clone(),
                title: x.title,
                subtitle: x.artist_display,
                artwork_url: x.artwork_url,
            }),
            PinKind::Artist => lib.artist(&sid).await?.map(|x| HomePin {
                kind: p.kind,
                id: p.id.clone(),
                title: x.name,
                subtitle: "Artist".into(),
                artwork_url: x.artwork_url,
            }),
            PinKind::Song => lib.track(&sid).await?.map(|x| HomePin {
                kind: p.kind,
                id: p.id.clone(),
                title: x.title,
                subtitle: x.artist_display,
                artwork_url: x.artwork_url,
            }),
        };
        out.extend(pin);
    }
    Ok(out)
}

/// Pin something to Home (at the end). Pinning it twice does nothing; a
/// 7th pin fails with "You can pin up to 6." Used by: long-press menus.
pub async fn pin_to_home(kind: PinKind, id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    let _one = state::LIST_EDIT.lock().await;
    let lib = core.services.library.as_ref();
    let mut pins = read_pins(lib).await?;
    if pins.iter().any(|p| p.kind == kind && p.id == id) {
        return Ok(());
    }
    if pins.len() >= MAX_HOME_PINS {
        anyhow::bail!("You can pin up to {MAX_HOME_PINS}.");
    }
    pins.push(HomePinRef { kind, id });
    write_pins(lib, &pins).await?;
    core.changed();
    Ok(())
}

/// Remove a pin (nothing happens if it isn't pinned). Used by: long-press menus.
pub async fn unpin_from_home(kind: PinKind, id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    let _one = state::LIST_EDIT.lock().await;
    let lib = core.services.library.as_ref();
    let mut pins = read_pins(lib).await?;
    let before = pins.len();
    pins.retain(|p| !(p.kind == kind && p.id == id));
    if pins.len() != before {
        write_pins(lib, &pins).await?;
        core.changed();
    }
    Ok(())
}

/// Put the pins in this order. Pins not listed go to the end in their old
/// order; listed ones that aren't pinned are ignored. Used by: Home edit.
pub async fn reorder_home_pins(order: Vec<HomePinRef>) -> anyhow::Result<()> {
    let core = state::core()?;
    let _one = state::LIST_EDIT.lock().await;
    let lib = core.services.library.as_ref();
    let current = read_pins(lib).await?;
    let mut next: Vec<HomePinRef> = Vec::new();
    for o in order {
        if current.contains(&o) && !next.contains(&o) {
            next.push(o);
        }
    }
    for c in current {
        if !next.contains(&c) {
            next.push(c);
        }
    }
    write_pins(lib, &next).await?;
    core.changed();
    Ok(())
}

// --- on this day -----------------------------------------------------------------

/// A song you played on this month and day in an earlier year.
#[derive(Debug, Clone, PartialEq)]
pub struct OnThisDayItem {
    pub track: Track,
    /// The latest earlier year you played it on this day.
    pub year: i32,
    /// Plays on this day over all earlier years.
    pub play_count: u32,
}

/// Songs you played on today's month and day in earlier years, most played
/// first (`limit` 0 = 20). Empty when there is nothing. Used by: Home.
pub async fn on_this_day(limit: u32) -> anyhow::Result<Vec<OnThisDayItem>> {
    let tz = chrono::Local::now().offset().local_minus_utc() / 60;
    on_this_day_at(st::now_ms(), tz, limit).await
}

/// Plays (not private) on `today`'s month and day in earlier years:
/// track id -> (plays, latest year). Asks the store for one narrow time window
/// per earlier year (the time index makes each tiny) instead of reading the
/// whole play history into memory, so the database isn't held up by a full scan.
pub(crate) async fn plays_on_day_of_earlier_years(
    library: &dyn st::traits::LibraryStore,
    today: chrono::NaiveDate,
) -> anyhow::Result<HashMap<String, (u32, i32)>> {
    use chrono::{DateTime, Datelike, NaiveDate};
    const HOUR_MS: i64 = 3_600_000;
    // Play times are UTC; their local date is shifted by up to +-14 hours.
    const SLACK_MS: i64 = 15 * HOUR_MS;
    let mut by_track: HashMap<String, (u32, i32)> = HashMap::new();
    for year in 1970..today.year() {
        // 29 February only exists in some years.
        let Some(day) = NaiveDate::from_ymd_opt(year, today.month(), today.day()) else {
            continue;
        };
        let start = day
            .and_hms_opt(0, 0, 0)
            .unwrap()
            .and_utc()
            .timestamp_millis();
        let range = st::TimeRange {
            from: Some(start - SLACK_MS),
            to: Some(start + 24 * HOUR_MS + SLACK_MS),
        };
        for e in library.play_events(range, false).await? {
            if e.private {
                continue;
            }
            let d =
                DateTime::from_timestamp_millis(e.started_at + i64::from(e.tz_offset_min) * 60_000)
                    .unwrap_or_default()
                    .naive_utc()
                    .date();
            if d.month() == today.month() && d.day() == today.day() && d.year() < today.year() {
                let x = by_track
                    .entry(e.track_id.0.clone())
                    .or_insert((0, d.year()));
                x.0 += 1;
                x.1 = x.1.max(d.year());
            }
        }
    }
    Ok(by_track)
}

pub(crate) async fn on_this_day_at(
    now_ms: i64,
    tz_offset_min: i32,
    limit: u32,
) -> anyhow::Result<Vec<OnThisDayItem>> {
    use chrono::DateTime;
    let limit = if limit == 0 { 20 } else { limit } as usize;
    let today = DateTime::from_timestamp_millis(now_ms + i64::from(tz_offset_min) * 60_000)
        .unwrap_or_default()
        .naive_utc()
        .date();
    let s = state::services()?;
    let by_track = plays_on_day_of_earlier_years(s.library.as_ref(), today).await?;
    let mut ranked: Vec<(String, u32, i32)> = by_track
        .into_iter()
        .map(|(id, (n, y))| (id, n, y))
        .collect();
    ranked.sort_by(|a, b| b.1.cmp(&a.1).then(b.2.cmp(&a.2)).then(a.0.cmp(&b.0)));
    let mut out = Vec::new();
    for (id, play_count, year) in ranked {
        if out.len() >= limit {
            break;
        }
        let sid = st::SereneId::from(id.as_str());
        let Some(t) = s.library.track(&sid).await? else {
            continue;
        };
        if s.library.is_track_hidden(&t.id).await? {
            continue;
        }
        out.push(OnThisDayItem {
            track: t.into(),
            year,
            play_count,
        });
    }
    Ok(out)
}

// --- snooze ------------------------------------------------------------------------

/// A song kept out of mixes for a while.
#[derive(Debug, Clone, PartialEq)]
pub struct SnoozedTrack {
    pub track: Track,
    pub until_ms: i64,
}

/// Keep a song out of the daily mixes, On Repeat, radio and "keep playing
/// similar" for `days` (0 = 30). Playing it yourself still works.
/// Used by: song menu "Snooze".
pub async fn snooze_track(track_id: String, days: u32) -> anyhow::Result<()> {
    let core = state::core()?;
    let _one = state::LIST_EDIT.lock().await;
    let lib = core.services.library.as_ref();
    let days = if days == 0 { DEFAULT_SNOOZE_DAYS } else { days };
    let now = st::now_ms();
    let mut map: BTreeMap<String, i64> = read_snoozes(lib).await?;
    map.insert(track_id, now + i64::from(days) * DAY_MS);
    write_snoozes(lib, map, now).await?;
    core.changed();
    Ok(())
}

/// End a snooze early. Used by: Snoozed songs list.
pub async fn unsnooze_track(track_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    let _one = state::LIST_EDIT.lock().await;
    let lib = core.services.library.as_ref();
    let mut map = read_snoozes(lib).await?;
    if map.remove(&track_id).is_some() {
        write_snoozes(lib, map, st::now_ms()).await?;
        core.changed();
    }
    Ok(())
}

/// Songs snoozed right now, the ones ending soonest first.
/// Used by: Snoozed songs list.
pub async fn snoozed_tracks() -> anyhow::Result<Vec<SnoozedTrack>> {
    let s = state::services()?;
    let now = st::now_ms();
    let mut active: Vec<(String, i64)> = read_snoozes(s.library.as_ref())
        .await?
        .into_iter()
        .filter(|(_, until)| *until > now)
        .collect();
    active.sort_by_key(|(id, until)| (*until, id.clone()));
    let mut out = Vec::new();
    for (id, until_ms) in active {
        if let Some(t) = s.library.track(&st::SereneId::from(id.as_str())).await? {
            out.push(SnoozedTrack {
                track: t.into(),
                until_ms,
            });
        }
    }
    Ok(out)
}
