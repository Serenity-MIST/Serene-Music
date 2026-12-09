//! Downloads and smart-download rules. Never synced: they belong to each device.

use crate::ids::{PluginId, SereneId, UnixMs};
use crate::streams::{StreamFormat, StreamQuality};
use serde::{Deserialize, Serialize};

/// Which network smart and manual downloads may use (`download_rules.network`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NetworkPolicy {
    #[default]
    WifiOnly,
    /// Wi-Fi and mobile data (until the monthly cap).
    Any,
}

/// Per-device smart-download rules (`download_rules` row, id = 1).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DownloadRules {
    /// Smart downloads on/off.
    pub enabled: bool,
    pub network: NetworkPolicy,
    /// Mobile data cap per calendar month; None = no cap.
    pub monthly_mobile_cap_mb: Option<u32>,
    /// Ignored by the smart pass since 0.4.0.
    pub include_recent_playlists: bool,
    /// Ignored by the smart pass since 0.4.0.
    pub include_recent_albums: bool,
    pub include_liked: bool,
    pub include_daily_mixes: bool,
    /// 7, 14 or 30.
    pub recent_days: u32,
    pub storage_limit_mb: u32,
    pub only_while_charging: bool,
    pub quality: StreamQuality,
}

impl Default for DownloadRules {
    /// Smart downloads are on by default. The two `include_recent_*` flags
    /// are kept for old data but the smart pass ignores them.
    fn default() -> Self {
        DownloadRules {
            enabled: true,
            network: NetworkPolicy::WifiOnly,
            monthly_mobile_cap_mb: None,
            include_recent_playlists: false,
            include_recent_albums: false,
            include_liked: false,
            include_daily_mixes: false,
            recent_days: 14,
            storage_limit_mb: 4096,
            only_while_charging: false,
            quality: StreamQuality::High,
        }
    }
}

/// Alias kept for the name used in the Wave 0 brief.
pub type DownloadRule = DownloadRules;

/// Current network, reported by the app.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NetworkKind {
    #[default]
    None,
    Wifi,
    Mobile,
    /// Ethernet / unknown unmetered.
    Other,
}

/// Device state the app reports whenever it changes; downloads obey it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct DeviceConditions {
    pub network: NetworkKind,
    pub charging: bool,
    /// Free space in the download folder, if known.
    pub free_bytes: Option<u64>,
}

/// `downloads.origin`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DownloadOrigin {
    /// The user asked; never removed automatically.
    Manual,
    /// Smart downloads; oldest-played removed first when over the limit.
    Smart,
}

/// `downloads.status`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DownloadStatus {
    Queued,
    WaitingWifi,
    Downloading,
    Paused,
    Done,
    Failed,
}

/// One download (`downloads` row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct DownloadItem {
    pub track_id: SereneId,
    pub origin: DownloadOrigin,
    /// The user OK'd mobile data for this manual download (survives restarts).
    #[serde(default)]
    pub allow_mobile: bool,
    /// For smart downloads: "cache" (recently played, may expire), "played"
    /// (a cached song played often enough to stay), "liked" or "mix:<id>".
    pub smart_reason: Option<String>,
    pub status: DownloadStatus,
    pub plugin_id: Option<PluginId>,
    pub source_ref: Option<String>,
    pub file_path: Option<String>,
    pub format: Option<StreamFormat>,
    pub bitrate_kbps: Option<u32>,
    pub bytes_total: Option<u64>,
    pub bytes_done: u64,
    pub attempts: u32,
    pub last_error: Option<String>,
    pub requested_at: UnixMs,
    pub completed_at: Option<UnixMs>,
    pub last_played_at: Option<UnixMs>,
}

/// Result of asking for manual downloads.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct DownloadRequestOutcome {
    pub queued: u32,
    pub already_downloaded: u32,
    /// Rules say Wi-Fi only and we're on mobile data: the app should ask
    /// "Download over mobile data?" and call again with `allow_mobile = true`.
    pub needs_mobile_confirmation: bool,
}

/// Download progress streamed to the UI.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum DownloadEvent {
    Queued {
        track_id: SereneId,
    },
    Progress {
        track_id: SereneId,
        bytes_done: u64,
        bytes_total: Option<u64>,
    },
    Done {
        track_id: SereneId,
        file_path: String,
    },
    Failed {
        track_id: SereneId,
        error: String,
    },
    Removed {
        track_id: SereneId,
    },
    /// Waiting for Wi-Fi / charging / under the cap.
    Waiting {
        reason: String,
    },
    /// Storage totals changed.
    Storage {
        usage: StorageUsage,
    },
}

/// Download storage totals.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct StorageUsage {
    pub manual_bytes: u64,
    /// Smart downloads that are kept (liked, daily mixes, played often).
    pub smart_bytes: u64,
    /// Recently played songs kept for a while (smart reason "cache").
    #[serde(default)]
    pub cache_bytes: u64,
    pub limit_bytes: u64,
    pub files: u32,
    /// Mobile data used by downloads this month.
    pub mobile_bytes_this_month: u64,
}

/// What one smart-download pass decided.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct SmartPassReport {
    pub wanted: u32,
    pub queued: u32,
    pub evicted: u32,
    pub freed_bytes: u64,
    /// Why nothing ran, if blocked ("waiting for Wi-Fi", "not charging", ...).
    pub blocked_reason: Option<String>,
}
