//! Bookmarks: save a spot in a song (a talk, a long mix) and jump back to it.
//! Kept as one synced setting (`bookmarks`, a JSON list), so they follow you
//! between devices without a new table.

use crate::state;
use serde::{Deserialize, Serialize};
use serde_json::json;

/// The synced setting that holds every bookmark.
const KEY: &str = "bookmarks";
/// Most bookmarks kept per song.
const MAX_PER_TRACK: usize = 50;
/// Longest label, in characters.
const MAX_LABEL: usize = 60;

/// One saved spot in a song.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Bookmark {
    pub id: String,
    pub track_id: String,
    pub position_ms: u64,
    pub label: Option<String>,
    /// Unix ms.
    pub created_at: i64,
}

async fn load(core: &state::Core) -> anyhow::Result<Vec<Bookmark>> {
    Ok(core
        .services
        .library
        .setting(KEY)
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

async fn save(core: &state::Core, all: &[Bookmark]) -> anyhow::Result<()> {
    core.services.library.set_setting(KEY, &json!(all)).await?;
    core.changed();
    Ok(())
}

/// Save a spot in a song. Returns the new bookmark. Used by: Now Playing "Bookmark".
pub async fn add_bookmark(
    track_id: String,
    position_ms: u64,
    label: Option<String>,
) -> anyhow::Result<Bookmark> {
    let core = state::core()?;
    let mut all = load(&core).await?;
    let label = label
        .map(|l| l.trim().chars().take(MAX_LABEL).collect::<String>())
        .filter(|l| !l.is_empty());
    let now = chrono::Utc::now().timestamp_millis();
    let bookmark = Bookmark {
        id: format!("bm-{now}-{}", all.len()),
        track_id: track_id.clone(),
        position_ms,
        label,
        created_at: now,
    };
    all.push(bookmark.clone());
    // Keep only the newest ones for this song.
    let count = all.iter().filter(|b| b.track_id == track_id).count();
    if count > MAX_PER_TRACK {
        if let Some(oldest) = all
            .iter()
            .filter(|b| b.track_id == track_id)
            .min_by_key(|b| b.created_at)
            .map(|b| b.id.clone())
        {
            all.retain(|b| b.id != oldest);
        }
    }
    save(&core, &all).await?;
    Ok(bookmark)
}

/// The bookmarks of one song, in song order. Used by: Now Playing, song menu.
pub async fn bookmarks(track_id: String) -> anyhow::Result<Vec<Bookmark>> {
    let core = state::core()?;
    let mut mine: Vec<Bookmark> = load(&core)
        .await?
        .into_iter()
        .filter(|b| b.track_id == track_id)
        .collect();
    mine.sort_by_key(|b| (b.position_ms, b.created_at));
    Ok(mine)
}

/// Delete a bookmark. Unknown ids are fine. Used by: Now Playing bookmarks list.
pub async fn remove_bookmark(id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    let mut all = load(&core).await?;
    let before = all.len();
    all.retain(|b| b.id != id);
    if all.len() != before {
        save(&core, &all).await?;
    }
    Ok(())
}
