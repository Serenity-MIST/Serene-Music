//! Devices and core start-up config.

use crate::ids::{DeviceId, UnixMs};
use serde::{Deserialize, Serialize};

/// `devices.platform`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Platform {
    Android,
    Windows,
    Cli,
}

impl Platform {
    pub fn as_str(&self) -> &'static str {
        match self {
            Platform::Android => "android",
            Platform::Windows => "windows",
            Platform::Cli => "cli",
        }
    }
}

/// A device that has used this library (`devices` row, synced).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Device {
    pub id: DeviceId,
    pub name: String,
    pub platform: Platform,
    pub first_seen_at: UnixMs,
    pub last_seen_at: UnixMs,
}

/// What the app passes to start the core.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct CoreConfig {
    /// App-private folder for the database, plugins and cache.
    pub data_dir: String,
    /// Where downloads go (may be external storage on Android).
    pub download_dir: String,
    pub cache_dir: String,
    pub platform: Platform,
    /// "Phone", "PC". Used for the stats split.
    pub device_name: String,
    /// ISO 3166-1 alpha-2, for `host.env.country`.
    pub country: String,
    /// BCP 47, for `host.env.locale`.
    pub locale: String,
}
