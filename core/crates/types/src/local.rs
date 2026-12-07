//! Local music files on this device. Never synced.

use crate::ids::{SereneId, UnixMs};
use serde::{Deserialize, Serialize};

/// A folder the user added (`local_folders` row).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LocalFolder {
    pub path: String,
    pub added_at: UnixMs,
    pub last_scan_at: Option<UnixMs>,
    pub file_count: u32,
}

/// Tags read from a file (`local_files.tags_json`).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct LocalTags {
    pub title: Option<String>,
    pub artists: Vec<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub track_number: Option<u32>,
    pub disc_number: Option<u32>,
    pub year: Option<String>,
    pub genre: Option<String>,
    pub duration_ms: Option<u64>,
    pub isrc: Option<String>,
    pub mbid: Option<String>,
    pub has_cover: bool,
}

/// One scanned file (`local_files` row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LocalFile {
    pub path: String,
    pub folder_path: String,
    pub track_id: Option<SereneId>,
    pub size: u64,
    pub mtime: UnixMs,
    pub tags: LocalTags,
}

/// Result of a scan.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct ScanReport {
    pub folders: u32,
    pub files_seen: u32,
    pub added: u32,
    pub updated: u32,
    pub removed: u32,
    /// Files that couldn't be read, with the reason.
    pub errors: Vec<(String, String)>,
}
