//! Library change stream: tells the app when saved data changed, so screens
//! (Home, Stats, Profile, Recap) refresh by themselves.
//!
//! - `Plays`: a listen was saved (stats, recently played, This week).
//! - `Mixes`: the made-for-you mixes were rebuilt (Home "Made for you").
//!
//! After every saved play the core rebuilds the history mixes (On Repeat,
//! Top Songs, and the daily mixes once a day) in the background, then sends
//! `Mixes`. At start it builds any mix that is missing or out of date.

use crate::frb_generated::StreamSink;
use crate::state::{self, Core};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::broadcast;

/// What changed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LibraryChangeKind {
    /// A listen was saved: stats, recently played and "This week" changed.
    Plays,
    /// The made-for-you mixes were rebuilt.
    Mixes,
}

/// One change in the saved library.
#[derive(Debug, Clone)]
pub struct LibraryChange {
    pub kind: LibraryChangeKind,
    /// The song, for `Plays`.
    pub track_id: Option<String>,
}

/// Live library changes (`Plays` after each saved listen, `Mixes` after
/// the mixes are rebuilt). Subscribe once; the stream stays open.
/// Used by: the app's refresh providers (Home, Stats, Profile, Recap).
pub fn library_changes(sink: StreamSink<LibraryChange>) -> anyhow::Result<()> {
    let mut rx = state::core()?.changes.subscribe();
    state::runtime().spawn(async move {
        loop {
            match rx.recv().await {
                Ok(change) => {
                    if sink.add(change).is_err() {
                        break; // Dart closed the stream.
                    }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => {}
                Err(broadcast::error::RecvError::Closed) => break,
            }
        }
    });
    Ok(())
}

/// Wait this long after a play before rebuilding (several quick skips
/// rebuild once).
const REBUILD_DELAY: Duration = Duration::from_secs(2);

/// A listen was saved: tell the app, and rebuild the history mixes soon.
pub(crate) fn play_saved(core: &Arc<Core>, track_id: &str) {
    let _ = core.changes.send(LibraryChange {
        kind: LibraryChangeKind::Plays,
        track_id: Some(track_id.to_string()),
    });
    schedule_mix_rebuild(core, false);
}

/// Rebuild the mixes in the background. `full` also builds Release Radar
/// (network). Calls that arrive while a rebuild runs make it run once more.
pub(crate) fn schedule_mix_rebuild(core: &Arc<Core>, full: bool) {
    {
        let mut r = core.mix_rebuild.lock();
        r.full |= full;
        if r.running {
            r.again = true;
            return;
        }
        r.running = true;
    }
    let core = core.clone();
    state::runtime().spawn(async move {
        loop {
            tokio::time::sleep(REBUILD_DELAY).await;
            let full = {
                let mut r = core.mix_rebuild.lock();
                r.again = false;
                std::mem::take(&mut r.full)
            };
            rebuild_mixes(&core, full).await;
            let _ = core.changes.send(LibraryChange {
                kind: LibraryChangeKind::Mixes,
                track_id: None,
            });
            let mut r = core.mix_rebuild.lock();
            if !r.again {
                r.running = false;
                break;
            }
        }
    });
}

async fn rebuild_mixes(core: &Core, full: bool) {
    use chrono::Datelike;
    let mixes = &core.services.mixes;
    let started = std::time::Instant::now();
    if let Err(e) = mixes.on_repeat().await {
        tracing::debug!(error = %e, "on repeat rebuild failed");
    }
    if let Err(e) = mixes.top_songs(chrono::Local::now().year()).await {
        tracing::debug!(error = %e, "top songs rebuild failed");
    }
    // Rebuilt at most once a day, or when there are none yet.
    if let Err(e) = mixes.daily_mixes(false).await {
        tracing::debug!(error = %e, "daily mixes rebuild failed");
    }
    if full {
        if let Err(e) = mixes.release_radar().await {
            tracing::debug!(error = %e, "release radar rebuild failed");
        }
    }
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        full,
        "mixes rebuilt"
    );
}
