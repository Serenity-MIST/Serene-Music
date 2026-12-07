//! Lyrics after LRC parsing.

use crate::ids::{PluginId, SereneId};
use serde::{Deserialize, Serialize};

/// One timed lyric line.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LrcLine {
    /// Start time from the `[mm:ss.xx]` tag, after any `[offset:]`.
    pub start_ms: u64,
    pub text: String,
}

/// Lyrics for one song.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Lyrics {
    pub track_id: SereneId,
    /// Sorted by `start_ms`. Empty when only plain lyrics exist.
    pub synced: Vec<LrcLine>,
    pub plain: Option<String>,
    pub instrumental: bool,
    pub language: Option<String>,
    /// Which provider gave them (internal; the UI doesn't show it).
    pub plugin_id: Option<PluginId>,
}

impl Lyrics {
    pub fn is_synced(&self) -> bool {
        !self.synced.is_empty()
    }
}
