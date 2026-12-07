//! Made-for-you mixes. Built on the device, cached in `mixes`, never synced.

use crate::catalog::{Album, Track};
use crate::ids::{SereneId, UnixMs};
use serde::{Deserialize, Serialize};

/// `mixes.kind`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MixKind {
    Daily,
    TopSongs,
    OnRepeat,
    ReleaseRadar,
    Radio,
}

/// A mix (`mixes` row). Ids: "daily:1".."daily:6", "top-songs:2026",
/// "on-repeat", "release-radar", "radio:<seed>".
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Mix {
    pub id: String,
    pub kind: MixKind,
    pub title: String,
    /// e.g. "Daft Punk, Justice and more"
    pub subtitle: Option<String>,
    /// Up to 4 cover URLs for the mosaic.
    pub artwork_urls: Vec<String>,
    pub tracks: Vec<Track>,
    /// For release radar: the new albums.
    pub albums: Vec<Album>,
    pub generated_at: UnixMs,
}

/// What smart radio starts from.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", content = "id", rename_all = "snake_case")]
pub enum RadioSeed {
    Track(SereneId),
    Artist(SereneId),
    Album(SereneId),
    Playlist(SereneId),
}
