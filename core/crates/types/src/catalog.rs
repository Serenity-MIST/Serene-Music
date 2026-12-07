//! Combined-catalog models: one Serene id per song, album and artist.
//!
//! Fields hold the merged "best value" by provider priority with the user's
//! overrides already applied (same as the `tracks`/`albums`/`artists` rows).
//! The UI never sees which provider a field came from.

use crate::ids::{PluginId, SereneId, UnixMs};
use serde::{Deserialize, Serialize};

/// A picture (cover, artist photo).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Artwork {
    pub url: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub width: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub height: Option<u32>,
}

/// A credit on a song (writer, producer, ...). `role` uses the SDK's strings:
/// composer, lyricist, writer, producer, performer, featured, engineer, mixer,
/// arranger, or anything else a provider sends.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Credit {
    pub name: String,
    pub role: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
}

/// An artist as it appears on a track or album.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct ArtistCredit {
    pub artist_id: SereneId,
    pub name: String,
    /// true for "feat." artists (`track_artists.role = 'featured'`).
    pub featured: bool,
}

/// Album type. Same strings as `albums.album_type`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AlbumType {
    #[default]
    Album,
    Single,
    Ep,
    Compilation,
    Live,
    Soundtrack,
    Other,
}

/// A song in the combined catalog (`tracks` row plus its artists).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Track {
    pub id: SereneId,
    pub title: String,
    /// In credited order; the first is the main artist.
    pub artists: Vec<ArtistCredit>,
    /// "Daft Punk" / "A, B & C". What lists show.
    pub artist_display: String,
    pub album_id: Option<SereneId>,
    pub album_title: Option<String>,
    pub duration_ms: Option<u64>,
    /// Upper-case, 12 chars, no dashes.
    pub isrc: Option<String>,
    /// Recording MBID.
    pub mbid: Option<String>,
    pub track_number: Option<u32>,
    pub disc_number: Option<u32>,
    pub explicit: Option<bool>,
    /// "YYYY", "YYYY-MM" or "YYYY-MM-DD".
    pub release_date: Option<String>,
    pub bpm: Option<u32>,
    pub genres: Vec<String>,
    pub credits: Vec<Credit>,
    pub artwork_url: Option<String>,
    /// For volume normalisation, when known.
    pub loudness_lufs: Option<f32>,
    /// true when the song comes from a local file on this device.
    pub is_local: bool,
    pub created_at: UnixMs,
    pub updated_at: UnixMs,
}

/// An album in the combined catalog.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Album {
    pub id: SereneId,
    pub title: String,
    pub artists: Vec<ArtistCredit>,
    pub artist_display: String,
    pub album_type: Option<AlbumType>,
    pub release_date: Option<String>,
    pub upc: Option<String>,
    /// Release-group MBID.
    pub mbid: Option<String>,
    pub label: Option<String>,
    pub artwork_url: Option<String>,
    pub track_count: Option<u32>,
    pub genres: Vec<String>,
    pub created_at: UnixMs,
    pub updated_at: UnixMs,
}

/// An artist in the combined catalog.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Artist {
    pub id: SereneId,
    pub name: String,
    pub sort_name: Option<String>,
    pub mbid: Option<String>,
    pub artwork_url: Option<String>,
    pub genres: Vec<String>,
    pub bio: Option<String>,
    pub created_at: UnixMs,
    pub updated_at: UnixMs,
}

/// An album page: the album and its songs in disc/track order.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct AlbumDetail {
    pub album: Album,
    pub tracks: Vec<Track>,
}

/// An artist page.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct ArtistDetail {
    pub artist: Artist,
    pub top_tracks: Vec<Track>,
    /// Newest first.
    pub albums: Vec<Album>,
    pub similar: Vec<Artist>,
}

/// A playlist that lives on a source/provider (search result), not in the
/// user's library. Opened with `Catalog::remote_playlist`; saving it makes
/// a library [`crate::Playlist`].
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct RemotePlaylist {
    pub plugin_id: PluginId,
    /// The plugin's own playlist id.
    pub provider_ref: String,
    pub title: String,
    pub description: Option<String>,
    pub owner: Option<String>,
    pub artwork_url: Option<String>,
    pub track_count: Option<u32>,
    /// Filled by `get_remote_playlist`; empty in search results.
    pub tracks: Vec<Track>,
}

/// Which search groups to return.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SearchKind {
    Track,
    Album,
    Artist,
    Playlist,
}

impl SearchKind {
    pub const ALL: [SearchKind; 4] = [
        SearchKind::Track,
        SearchKind::Album,
        SearchKind::Artist,
        SearchKind::Playlist,
    ];
}

/// One search across all sources and providers, grouped and de-duplicated.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct SearchResults {
    pub tracks: Vec<Track>,
    pub albums: Vec<Album>,
    pub artists: Vec<Artist>,
    pub playlists: Vec<RemotePlaylist>,
}

/// How a provider item was linked to a Serene id (`provider_links.match_method`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MatchMethod {
    Isrc,
    Mbid,
    Upc,
    Fuzzy,
    Manual,
}

/// Link from a provider's item to a Serene id (`provider_links` row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ProviderLink {
    /// Track, Album or Artist.
    pub entity_type: crate::ids::EntityType,
    pub plugin_id: PluginId,
    /// The plugin's own id for the item.
    pub provider_ref: String,
    pub entity_id: SereneId,
    pub match_method: MatchMethod,
    /// 0.0..=1.0
    pub confidence: f32,
}

/// A user's edit of one field (`overrides` row). Always wins over providers.
/// `field` is the column name (`title`, `artwork_url`, `release_date`, ...),
/// `value` its JSON value.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct MetadataOverride {
    pub entity_type: crate::ids::EntityType,
    pub entity_id: SereneId,
    pub field: String,
    pub value: serde_json::Value,
    pub updated_at: UnixMs,
}

/// Which provider wins for each metadata field. Stored in the synced setting
/// `catalog.provider_priority`. `default_order` applies to fields not listed in
/// `per_field`. Plugin ids first = preferred. Default order (from the schema):
/// MusicBrainz, Deezer, iTunes, Spotify, Last.fm, LRCLIB, YouTube Music last.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct ProviderPriority {
    pub default_order: Vec<PluginId>,
    /// Field name (manifest `fields` strings: "artwork", "title", ...) to order.
    pub per_field: std::collections::BTreeMap<String, Vec<PluginId>>,
}

/// A track before it has a Serene id: what a plugin returned, tagged with the
/// plugin. Input to `Catalog::ingest_track`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ProviderTrackRef {
    pub plugin_id: PluginId,
    pub track: crate::plugin::ProviderTrack,
}
