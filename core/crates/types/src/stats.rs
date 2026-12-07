//! Listening stats. Private plays are never counted.

use crate::catalog::{Album, Artist, Track};
use crate::ids::{DeviceId, UnixMs};
use serde::{Deserialize, Serialize};

/// The period a stat covers. Calendar periods use the device's local time.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum StatsPeriod {
    Today,
    ThisWeek,
    ThisMonth,
    ThisYear,
    /// A calendar year, e.g. 2026.
    Year {
        year: i32,
    },
    AllTime,
    /// Any range in unix ms.
    Custom {
        from: UnixMs,
        to: UnixMs,
    },
}

/// Listening time with the auto-scaled text (FEATURES: 45 min, 3 h 20 min,
/// 2 d 4 h, 18 d 6 h). Tap shows `exact_minutes`.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct DurationText {
    pub ms: u64,
    /// "3 h 20 min"
    pub text: String,
    pub exact_minutes: u64,
}

/// Time on one device.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceTotal {
    pub device_id: DeviceId,
    /// "Phone", "PC"
    pub device_name: String,
    pub time: DurationText,
}

/// Total listening time with the per-device split under it.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct ListeningTotals {
    pub total: DurationText,
    pub plays: u32,
    pub per_device: Vec<DeviceTotal>,
}

/// A ranked entry in a top list.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TopEntry<T> {
    pub rank: u32,
    pub item: T,
    pub plays: u32,
    pub time: DurationText,
}

/// A genre in a top list.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Genre {
    pub name: String,
}

/// Listening streaks, in consecutive local days with at least one play.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct Streaks {
    pub current_days: u32,
    pub longest_days: u32,
    /// "YYYY-MM-DD" of the longest streak's first day.
    pub longest_start: Option<String>,
    pub longest_end: Option<String>,
}

/// When you listen: minutes per weekday (0 = Monday) and hour (0..24, local).
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct Heatmap {
    /// `minutes[weekday][hour]`, 7 x 24.
    pub minutes: Vec<Vec<u32>>,
    pub max_minutes: u32,
}

/// Everything the stats screen shows for one period.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct StatsSummary {
    pub period: StatsPeriod,
    pub totals: ListeningTotals,
    pub top_tracks: Vec<TopEntry<Track>>,
    pub top_artists: Vec<TopEntry<Artist>>,
    pub top_albums: Vec<TopEntry<Album>>,
    pub top_genres: Vec<TopEntry<Genre>>,
    pub streaks: Streaks,
    pub heatmap: Heatmap,
}

/// Yearly recap.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct YearRecap {
    pub year: i32,
    pub totals: ListeningTotals,
    pub top_tracks: Vec<TopEntry<Track>>,
    pub top_artists: Vec<TopEntry<Artist>>,
    pub top_albums: Vec<TopEntry<Album>>,
    pub top_genres: Vec<TopEntry<Genre>>,
    pub new_artists_discovered: u32,
    pub longest_streak_days: u32,
    /// Busiest month, 1..=12.
    pub top_month: Option<u32>,
    /// Minutes per month, 12 entries.
    pub minutes_per_month: Vec<u32>,
}
