//! Edit your listening history: a page of recent plays, removing one play,
//! and plays per day.
//!
//! "Removing" hides the play everywhere (history, stats, mixes): its id goes
//! into the synced setting [`serene_library::DELETED_PLAYS_KEY`] and the
//! library store leaves it out of every read. The play row itself stays in
//! the database, in sync and in backups.

use crate::state;
use serene_types as st;
use std::collections::BTreeMap;

const DAY_MS: i64 = 86_400_000;

/// One play in the history list.
#[derive(Debug, Clone, PartialEq)]
pub struct PlayRow {
    pub play_id: String,
    pub track_id: String,
    pub title: String,
    pub artist: String,
    pub artwork_url: Option<String>,
    pub played_at_ms: i64,
    pub seconds_heard: u32,
}

/// Plays in one local day.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DayPlays {
    /// Local date, `YYYY-MM-DD`.
    pub day: String,
    pub plays: u32,
    pub seconds: u32,
}

/// Your plays, newest first (`limit` 0 = 30). Pass the `played_at_ms` of the
/// last row as `before_ms` to get the next page. Private plays and removed
/// plays are not listed. Used by: Settings > Listening history.
pub async fn recent_plays(limit: u32, before_ms: Option<i64>) -> anyhow::Result<Vec<PlayRow>> {
    let s = state::services()?;
    let limit = if limit == 0 { 30 } else { limit } as usize;
    let lib = s.library.as_ref();
    let gone = removed_ids(lib).await?;
    let first = lib.first_play_at().await?.unwrap_or(i64::MAX);
    let mut to = before_ms;
    let mut span = 30 * DAY_MS;
    let mut out: Vec<PlayRow> = Vec::new();
    loop {
        // A month at a time (longer when there is little), not everything.
        let end = to.unwrap_or_else(|| st::now_ms() + DAY_MS);
        let from = end.saturating_sub(span);
        let range = st::TimeRange {
            from: Some(from),
            to,
        };
        let mut events = lib.play_events(range, false).await?;
        events.retain(|e| !e.private && !gone.contains(&e.id.0));
        events.sort_by(|a, b| b.started_at.cmp(&a.started_at).then(b.id.cmp(&a.id)));
        for e in events {
            // The next page starts before the last row's time, so plays with
            // that same time all belong to this page.
            if out.len() >= limit && out.last().is_some_and(|r| r.played_at_ms != e.started_at) {
                return Ok(out);
            }
            let Some(t) = lib.track(&e.track_id).await? else {
                continue;
            };
            out.push(PlayRow {
                play_id: e.id.0,
                track_id: e.track_id.0,
                title: t.title,
                artist: t.artist_display,
                artwork_url: t.artwork_url,
                played_at_ms: e.started_at,
                seconds_heard: e.seconds_played,
            });
        }
        if out.len() >= limit || from <= first {
            return Ok(out);
        }
        to = Some(from);
        span = span.saturating_mul(4);
    }
}

async fn removed_ids(
    lib: &dyn st::traits::LibraryStore,
) -> st::Result<std::collections::HashSet<String>> {
    Ok(lib
        .setting(serene_library::DELETED_PLAYS_KEY)
        .await?
        .and_then(|v| serde_json::from_value::<Vec<String>>(v).ok())
        .unwrap_or_default()
        .into_iter()
        .collect())
}

/// Remove one play from your history and stats (it is hidden, not erased;
/// the change syncs to your other devices). Removing it twice is fine.
/// Used by: Settings > Listening history.
pub async fn delete_play(play_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    let lib = core.services.library.as_ref();
    let mut list: Vec<String> = lib
        .setting(serene_library::DELETED_PLAYS_KEY)
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    if list.contains(&play_id) {
        return Ok(());
    }
    list.push(play_id);
    lib.set_setting(serene_library::DELETED_PLAYS_KEY, &serde_json::json!(list))
        .await?;
    core.sync_soon();
    crate::changes_api::plays_edited(&core);
    Ok(())
}

/// Plays and seconds heard per local day between `from_ms` (included) and
/// `to_ms` (not included), oldest day first; days with no plays are left out.
/// A play counts on the day it started, by the clock of the device that
/// played it. Private and removed plays are not counted.
/// Used by: Settings > Listening history, calendar.
pub async fn plays_by_day(from_ms: i64, to_ms: i64) -> anyhow::Result<Vec<DayPlays>> {
    let s = state::services()?;
    let events = s
        .library
        .play_events(
            st::TimeRange {
                from: Some(from_ms),
                to: Some(to_ms),
            },
            false,
        )
        .await?;
    let gone = removed_ids(s.library.as_ref()).await?;
    let mut days: BTreeMap<String, (u32, u32)> = BTreeMap::new();
    for e in events {
        if e.private || gone.contains(&e.id.0) {
            continue;
        }
        let day = chrono::DateTime::from_timestamp_millis(
            e.started_at + i64::from(e.tz_offset_min) * 60_000,
        )
        .unwrap_or_default()
        .format("%Y-%m-%d")
        .to_string();
        let x = days.entry(day).or_default();
        x.0 += 1;
        x.1 += e.seconds_played;
    }
    Ok(days
        .into_iter()
        .map(|(day, (plays, seconds))| DayPlays {
            day,
            plays,
            seconds,
        })
        .collect())
}
