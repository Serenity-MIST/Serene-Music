//! Streams: candidates from sources, the resolved URL the player opens, and
//! source health.

use crate::ids::{PluginId, SereneId, UnixMs};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// `StreamQuality` in the SDK.
#[derive(
    Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Default, Serialize, Deserialize,
)]
#[serde(rename_all = "lowercase")]
pub enum StreamQuality {
    Low,
    Normal,
    #[default]
    High,
    Lossless,
}

/// `Stream.format` in the SDK.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum StreamFormat {
    Mp3,
    Aac,
    M4a,
    Opus,
    Ogg,
    Flac,
    Wav,
    Webm,
    Hls,
    Dash,
}

/// One version of a song a source can play, scored against the catalog track.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StreamCandidate {
    /// The catalog song this candidate is for.
    pub track_id: SereneId,
    pub plugin_id: PluginId,
    /// Source plugin's own track id (passed to `resolveStream`).
    pub source_ref: String,
    pub title: String,
    pub artist_display: String,
    pub album_title: Option<String>,
    pub duration_ms: Option<u64>,
    /// 0.0..=1.0: how well it matches (title, artists, length, ISRC).
    pub score: f32,
    /// What the user sees in "switch source", e.g. "Live at Wembley (4:12) · SourceX".
    pub label: String,
    /// true if this is the user's saved pick (`stream_picks`).
    pub picked: bool,
}

/// Where the audio comes from.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StreamOrigin {
    /// A source plugin's URL.
    Remote,
    /// A finished download on this device.
    Downloaded,
    /// A local music file.
    LocalFile,
}

/// What the player opens. `url` is `https://...` for remote streams or
/// `file://...` for downloads and local files.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ResolvedStream {
    pub track_id: SereneId,
    pub url: String,
    pub origin: StreamOrigin,
    /// `"local"` for local files and downloads of local files.
    pub plugin_id: PluginId,
    pub source_ref: String,
    pub format: Option<StreamFormat>,
    pub bitrate_kbps: Option<u32>,
    pub sample_rate_hz: Option<u32>,
    /// Unix ms when `url` stops working; None = doesn't expire.
    pub expires_at: Option<UnixMs>,
    /// Headers the player must send (Referer, ...).
    pub headers: BTreeMap<String, String>,
    pub loudness_lufs: Option<f32>,
    pub quality: StreamQuality,
}

impl ResolvedStream {
    /// true if the link expires within `margin_ms` of `now`.
    pub fn expires_within(&self, now: UnixMs, margin_ms: i64) -> bool {
        self.expires_at.is_some_and(|e| e - now <= margin_ms)
    }
}

/// Health shown on the Sources page.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum HealthStatus {
    /// Mostly succeeding and fast.
    Working,
    /// Succeeding but slow (average over ~3 s) or some failures.
    Slow,
    /// Mostly failing recently.
    Down,
    /// Not enough calls to judge.
    Unknown,
}

/// A source's health over the last 7 days (`source_health` rows summed).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SourceHealth {
    pub plugin_id: PluginId,
    pub status: HealthStatus,
    pub calls: u32,
    pub failures: u32,
    pub timeouts: u32,
    /// 0.0..=1.0
    pub success_rate: f32,
    pub avg_ms: u32,
    pub last_error: Option<String>,
    pub last_ok_at: Option<UnixMs>,
}

/// The outcome of one plugin call, recorded for health.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CallOutcome {
    pub plugin_id: PluginId,
    pub function: crate::plugin::PluginFunction,
    pub ok: bool,
    pub timed_out: bool,
    pub duration_ms: u32,
    pub error: Option<String>,
    pub at: UnixMs,
}
