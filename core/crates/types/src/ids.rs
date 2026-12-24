//! Ids and time.

use serde::{Deserialize, Serialize};
use std::fmt;

/// Unix time in milliseconds, UTC. Same as every `*_at` column in SQLite.
pub type UnixMs = i64;

/// Now, as [`UnixMs`].
pub fn now_ms() -> UnixMs {
    chrono::Utc::now().timestamp_millis()
}

/// One Serene id for a song, album, artist, playlist, folder, playlist item or
/// play event. A UUIDv7 string, made by the core, so rows made on two devices
/// never collide and sort roughly by creation time.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(transparent)]
pub struct SereneId(pub String);

impl SereneId {
    /// A fresh UUIDv7 id.
    pub fn new() -> Self {
        SereneId(uuid::Uuid::now_v7().to_string())
    }
    /// Wrap an existing id string (from the database, sync or the UI). Not validated.
    pub fn from_string(s: impl Into<String>) -> Self {
        SereneId(s.into())
    }
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl Default for SereneId {
    fn default() -> Self {
        Self::new()
    }
}

impl fmt::Display for SereneId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl From<&str> for SereneId {
    fn from(s: &str) -> Self {
        SereneId(s.to_string())
    }
}

impl From<String> for SereneId {
    fn from(s: String) -> Self {
        SereneId(s)
    }
}

/// This install's id. Made once (UUIDv7) and kept in `device_settings`.
/// Used as `updated_by` on every synced row and as the last-write-wins tie-breaker.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(transparent)]
pub struct DeviceId(pub String);

impl DeviceId {
    pub fn new() -> Self {
        DeviceId(uuid::Uuid::now_v7().to_string())
    }
    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl Default for DeviceId {
    fn default() -> Self {
        Self::new()
    }
}

impl fmt::Display for DeviceId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

/// A plugin's manifest id, e.g. `"serene.musicbrainz"`. Stable forever.
pub type PluginId = String;

/// The plugin id used for songs that play from local files.
pub const LOCAL_PLUGIN_ID: &str = "local";

/// Synced setting, followed by a song's id: the uploads never to use for it,
/// as a list of `[plugin id, source id]`.
pub const WRONG_UPLOADS_PREFIX: &str = "wrong_uploads.";

/// What kind of thing a Serene id points at. Matches the `entity_type`
/// columns (`overrides`, `provider_links`, `hidden`, `pins`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EntityType {
    Track,
    Album,
    Artist,
    Playlist,
    Folder,
    /// The Liked Songs collection (pins only; its id is the empty string).
    Liked,
}

impl EntityType {
    /// The string stored in SQLite / Supabase.
    pub fn as_str(&self) -> &'static str {
        match self {
            EntityType::Track => "track",
            EntityType::Album => "album",
            EntityType::Artist => "artist",
            EntityType::Playlist => "playlist",
            EntityType::Folder => "folder",
            EntityType::Liked => "liked",
        }
    }
}

/// A time window `[from, to)` in unix ms. `None` means unbounded on that side.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct TimeRange {
    pub from: Option<UnixMs>,
    pub to: Option<UnixMs>,
}

impl TimeRange {
    pub fn all() -> Self {
        TimeRange::default()
    }
    pub fn contains(&self, t: UnixMs) -> bool {
        self.from.is_none_or(|f| t >= f) && self.to.is_none_or(|e| t < e)
    }
}

/// Limit/offset paging for long lists.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Page {
    pub limit: u32,
    pub offset: u32,
}

impl Default for Page {
    fn default() -> Self {
        Page {
            limit: 50,
            offset: 0,
        }
    }
}
