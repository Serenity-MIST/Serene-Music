//! Queue, playback context, play events and player events.

use crate::ids::{DeviceId, PluginId, SereneId, UnixMs};
use serde::{Deserialize, Serialize};

/// What started playback (`play_events.context_type`, `playback_state.context_type`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ContextType {
    Album,
    Playlist,
    Artist,
    Liked,
    Mix,
    Radio,
    Search,
    Local,
    #[default]
    Other,
}

/// The context a queue was started from.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct PlayContext {
    pub context_type: ContextType,
    /// Album/playlist/artist/mix id, or None.
    pub context_id: Option<String>,
    /// Shown as "Playing from ...".
    pub title: Option<String>,
}

/// Repeat mode (`playback_state.repeat_mode`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RepeatMode {
    #[default]
    Off,
    All,
    One,
}

/// Where a queue item came from. User-added items ("play next", "add to
/// queue") play before the rest of the context and are not reshuffled.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QueueOrigin {
    #[default]
    Context,
    /// "Add to queue".
    User,
    /// "Play next": plays before earlier `User` items.
    PlayNext,
    /// Added by smart radio.
    Radio,
}

/// One queue entry. `uid` is unique within the queue so the same song can be queued twice.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct QueueItem {
    pub uid: String,
    pub track_id: SereneId,
    pub origin: QueueOrigin,
}

/// The whole queue, as saved for "continue where you left off"
/// (`playback_state` row) and synced to other devices.
///
/// `items` is the play order *as it will be played* (already shuffled when
/// shuffle is on). `original_order` keeps the unshuffled order so turning
/// shuffle off restores it.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct QueueState {
    pub items: Vec<QueueItem>,
    /// Index into `items` of the current song; meaningless if `items` is empty.
    pub index: usize,
    /// Unshuffled order of the context items (uids). Empty when shuffle is off.
    pub original_order: Vec<String>,
    /// Songs already played, most recent last (track ids), capped at 100.
    pub history: Vec<SereneId>,
    pub shuffle: bool,
    pub shuffle_seed: Option<u64>,
    pub repeat: RepeatMode,
    pub context: Option<PlayContext>,
    /// Where in the current song, for resume.
    pub position_ms: u64,
    pub updated_at: UnixMs,
}

impl QueueState {
    pub fn current(&self) -> Option<&QueueItem> {
        self.items.get(self.index)
    }
}

/// One listen (`play_events` row). Append-only, never conflicts in sync.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlayEvent {
    /// UUIDv7 made on the device that played.
    pub id: SereneId,
    pub track_id: SereneId,
    pub device_id: DeviceId,
    pub started_at: UnixMs,
    pub seconds_played: u32,
    pub track_duration_ms: Option<u64>,
    /// Played to (nearly) the end.
    pub completed: bool,
    /// Skipped before 30 s.
    pub skipped: bool,
    /// Private session: kept out of stats, mixes and history.
    pub private: bool,
    pub context_type: Option<ContextType>,
    pub context_id: Option<String>,
    /// Which source played it (`"local"` for local files).
    pub plugin_id: Option<PluginId>,
    /// Device's UTC offset in minutes when played, for the hour-of-day heatmap.
    pub tz_offset_min: i32,
}

/// What the Flutter player reports about the current song.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PlayerState {
    Idle,
    Loading,
    Playing,
    Paused,
    Ended,
    Error,
}

/// Events the core streams to the app about playback (queue changes, the next
/// song to preload, sleep timer). The Flutter player is the clock; the core
/// owns the queue.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum PlaybackEvent {
    /// The queue changed (added, moved, shuffled, restored).
    QueueChanged { state: QueueState },
    /// A new current song. The app should load `stream`.
    NowPlaying {
        track: crate::catalog::Track,
        stream: crate::streams::ResolvedStream,
    },
    /// The next song, for gapless preloading.
    Preload {
        track: crate::catalog::Track,
        stream: crate::streams::ResolvedStream,
    },
    /// The current stream URL was refreshed before it expired; swap at the same position.
    StreamRefreshed {
        stream: crate::streams::ResolvedStream,
    },
    /// Sleep timer state: remaining ms, or None when cancelled/finished.
    SleepTimer {
        remaining_ms: Option<u64>,
        fading: bool,
    },
    /// The queue ran out (repeat off).
    QueueEnded,
    /// Something failed (no stream, ...). Shown as a small message.
    Error { message: String },
}

/// Sleep timer setting.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum SleepTimer {
    /// Stop after this many minutes, fading out over the last `fade_seconds`.
    Minutes { minutes: u32, fade_seconds: u32 },
    /// Stop at the end of the current song.
    EndOfTrack,
}
