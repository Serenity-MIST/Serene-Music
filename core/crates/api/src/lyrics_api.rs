//! Lyrics. Used by the Lyrics view on Now Playing.

use crate::models::{LrcLine, Lyrics};
use crate::{convert, state};
use serene_types as st;

/// Lyrics for a song (timed lines when available, else plain text), or None
/// if no provider has them. Used by: Now Playing lyrics view.
pub async fn lyrics_for_track(track_id: String) -> anyhow::Result<Option<Lyrics>> {
    let s = state::services_with_plugins().await?;
    let Some(track) = s
        .catalog
        .track(&st::SereneId::from(track_id.as_str()))
        .await?
    else {
        anyhow::bail!("{}", st::SereneError::NotFound(format!("song {track_id}")));
    };
    Ok(s.lyrics.lyrics(&track).await?.map(Into::into))
}

/// Index of the line showing at `position_ms` (the last line starting at or
/// before it), or None before the first line. Cheap; call on every position
/// tick. Used by: Now Playing lyrics view (highlight and scroll).
#[flutter_rust_bridge::frb(sync)]
pub fn lyrics_line_at(lines: Vec<LrcLine>, position_ms: i64) -> Option<u32> {
    // Same rule as `Lyrics::line_at`, done here so it works without the core
    // being started and without a round trip to the modules.
    let pos = convert::u(position_ms);
    let lines: Vec<st::LrcLine> = convert::vec(lines);
    let idx = lines.iter().rposition(|l| l.start_ms <= pos)?;
    u32::try_from(idx).ok()
}
