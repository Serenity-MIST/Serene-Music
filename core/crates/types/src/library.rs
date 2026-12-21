//! The user's library: likes, saved albums, followed artists, hidden items,
//! playlists, folders, pins, recently played, imports.

use crate::catalog::{Album, Artist, Track};
use crate::ids::{EntityType, SereneId, UnixMs};
use crate::playback::ContextType;
use serde::{Deserialize, Serialize};

/// A playlist (`playlists` row). `position` is a fractional index inside its folder.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Playlist {
    pub id: SereneId,
    pub folder_id: Option<SereneId>,
    pub name: String,
    pub description: Option<String>,
    /// Custom cover URL; None = the app draws a mosaic.
    pub cover_url: Option<String>,
    pub position: String,
    pub track_count: u32,
    pub total_duration_ms: u64,
    pub import_source_url: Option<String>,
    pub created_at: UnixMs,
    pub updated_at: UnixMs,
}

/// One entry in a playlist. Items have their own id so the same song can appear twice.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlaylistItem {
    pub id: SereneId,
    pub playlist_id: SereneId,
    pub track: Track,
    /// Fractional index; sort ascending (byte order).
    pub position: String,
    pub added_at: UnixMs,
}

/// Fields to change on a playlist. `None` = leave as is. For the optional
/// fields, `Some(None)` clears them.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct PlaylistPatch {
    pub name: Option<String>,
    pub description: Option<Option<String>>,
    pub cover_url: Option<Option<String>>,
    /// Move to a folder (`Some(None)` = top level).
    pub folder_id: Option<Option<SereneId>>,
}

/// A playlist folder (`folders` row). Folders can nest.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Folder {
    pub id: SereneId,
    pub parent_id: Option<SereneId>,
    pub name: String,
    pub position: String,
    pub created_at: UnixMs,
    pub updated_at: UnixMs,
}

/// Where to put moved/inserted items in an ordered list.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub enum InsertAt {
    Start,
    End,
    /// Right after the item/row with this id.
    After(SereneId),
    /// Right before the item/row with this id.
    Before(SereneId),
}

/// A pinned item at the top of the library (`pins` row).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Pin {
    /// Playlist, Album, Artist, Folder or Liked.
    pub entity_type: EntityType,
    /// Empty string for Liked.
    pub entity_id: String,
    pub position: String,
}

/// Library sort orders (FEATURES: recent, A–Z, by creator).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LibrarySort {
    /// Most recently played or added first.
    #[default]
    Recent,
    Alphabetical,
    /// By artist / playlist owner.
    Creator,
}

/// Filter for the library list.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LibraryFilter {
    #[default]
    All,
    Playlists,
    Albums,
    Artists,
    Downloaded,
}

/// One row in the library list.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum LibraryEntry {
    Liked { count: u32 },
    Playlist { playlist: Playlist },
    Folder { folder: Folder, playlist_count: u32 },
    Album { album: Album, saved_at: UnixMs },
    Artist { artist: Artist, followed_at: UnixMs },
}

/// The library list: pinned items first, then the rest in the chosen order.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct LibraryView {
    pub pinned: Vec<LibraryEntry>,
    pub items: Vec<LibraryEntry>,
}

/// A liked song with when it was liked.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct LikedTrack {
    pub track: Track,
    pub liked_at: UnixMs,
}

/// A hidden song or blocked artist (`hidden` row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct HiddenItem {
    /// Track or Artist.
    pub entity_type: EntityType,
    pub entity_id: SereneId,
    /// Song title or artist name, for the settings list.
    pub display: String,
    pub hidden_at: UnixMs,
}

/// Something played recently (albums/playlists/artists/mixes collapse to one row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RecentItem {
    pub context_type: ContextType,
    /// Album/playlist/artist/mix id; the track id when there's no context.
    pub context_id: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub artwork_url: Option<String>,
    pub last_played_at: UnixMs,
}

/// Offline search over the library (FTS5).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct LibrarySearchResults {
    pub tracks: Vec<Track>,
    pub albums: Vec<Album>,
    pub artists: Vec<Artist>,
    pub playlists: Vec<Playlist>,
}

/// One line of the import "not found" report.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ImportMiss {
    pub position: u32,
    /// Title as the other app showed it.
    pub title: String,
    pub artists: Vec<String>,
    pub reason: String,
}

/// Result of importing a playlist from another app (stored in `import_report_json`).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct ImportReport {
    /// The playlist that was created.
    pub playlist_id: Option<SereneId>,
    pub source_url: String,
    pub title: String,
    pub total: u32,
    pub matched: u32,
    pub not_found: Vec<ImportMiss>,
    /// Matched with low confidence; the user may want to check these.
    pub uncertain: Vec<ImportMiss>,
    /// Copied from the importer (e.g. "Read the first 100 of 340 songs").
    pub warnings: Vec<String>,
    pub complete: bool,
}

/// Import progress, streamed to the UI.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ImportProgress {
    pub done: u32,
    pub total: u32,
    pub current_title: Option<String>,
}

/// A play from an imported listening history (Spotify, Google Takeout), saved
/// by song name straight away and linked to a real track later, in the
/// background. Lives in `history_import_pending`; this device only, never synced.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PendingPlay {
    /// The play's id once it is in `play_events` (stable, so importing the same
    /// file twice adds nothing).
    pub id: String,
    pub started_at: UnixMs,
    pub title: String,
    pub artist: String,
    /// How long it was played; None = unknown.
    pub ms_played: Option<u64>,
}

/// A different song among the waiting imported plays.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PendingSong {
    pub title: String,
    pub artist: String,
    /// Its waiting plays.
    pub plays: u32,
}

/// How much of an imported history is still waiting to be linked.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct PendingCounts {
    /// Songs not tried yet.
    pub songs: u32,
    /// Their plays.
    pub plays: u32,
    /// Songs tried and not found.
    pub unmatched_songs: u32,
    /// Their plays.
    pub unmatched_plays: u32,
}

/// Where an imported song stands.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
pub enum ImportSongStatus {
    /// Counted by name; not looked up yet.
    #[default]
    Waiting,
    /// Linked to a real track (its name-only track was merged into it).
    Found,
    /// Looked up and not found; its plays still count by name.
    NotFound,
}

/// A different song from imported listening histories (`import_songs`,
/// device only). Its plays point at `track_id`, a name-only track made at
/// import, so they count in stats at once; when the song is found that track
/// is merged into the real one.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ImportSong {
    /// Normalised "title|artist".
    pub song_key: String,
    pub title: String,
    pub artist: String,
    pub track_id: SereneId,
    /// Imported plays of it, over every file.
    pub plays: u32,
    pub status: ImportSongStatus,
}

/// One imported history file and how far its songs are.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ImportFileProgress {
    pub name: String,
    /// Plays added from it.
    pub plays: u32,
    /// Different songs in it.
    pub songs: u32,
    pub songs_found: u32,
    pub songs_not_found: u32,
    pub added_at: UnixMs,
}
