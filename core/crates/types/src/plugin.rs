//! Plugin contract: manifest, repo index and every value passed to or from
//! `plugin.js`. These mirror `plugin-sdk/schema/*.schema.json` and
//! `plugin-sdk/types/serene-plugin.d.ts` field for field (camelCase JSON), so
//! the plugin host converts JS values with plain serde.

use crate::catalog::{Artwork, Credit};
use crate::ids::{PluginId, UnixMs};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

// ---------------------------------------------------------------------------
// manifest.json
// ---------------------------------------------------------------------------

/// `manifest.kinds` entries.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PluginKind {
    /// Returns streams.
    Source,
    /// Song info only.
    Metadata,
    /// Reads playlists from other apps.
    Importer,
}

/// `manifest.provides` entries: the functions `plugin.js` exports.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PluginFunction {
    Search,
    GetTrack,
    GetAlbum,
    GetArtist,
    GetPlaylist,
    Related,
    ResolveStream,
    GetLyrics,
    NewReleases,
    ImportPlaylist,
}

impl PluginFunction {
    /// The JS export name, e.g. `"resolveStream"`.
    pub fn js_name(&self) -> &'static str {
        match self {
            PluginFunction::Search => "search",
            PluginFunction::GetTrack => "getTrack",
            PluginFunction::GetAlbum => "getAlbum",
            PluginFunction::GetArtist => "getArtist",
            PluginFunction::GetPlaylist => "getPlaylist",
            PluginFunction::Related => "related",
            PluginFunction::ResolveStream => "resolveStream",
            PluginFunction::GetLyrics => "getLyrics",
            PluginFunction::NewReleases => "newReleases",
            PluginFunction::ImportPlaylist => "importPlaylist",
        }
    }
}

/// `manifest.rateLimit`.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RateLimit {
    pub requests: u32,
    pub per_seconds: f64,
}

/// `manifest.oauth`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OAuthConfig {
    pub provider: String,
    pub authorize_url: String,
    pub token_url: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub revoke_url: Option<String>,
    pub scopes: Vec<String>,
    pub client_id_setting: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub client_secret_setting: Option<String>,
}

/// Setting types. `Secret` values are encrypted with the passphrase before sync.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum SettingType {
    String,
    Secret,
    Boolean,
    Number,
    Select,
}

/// A setting value: string, number or boolean (JSON scalar).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(untagged)]
pub enum SettingValue {
    Bool(bool),
    Number(f64),
    Text(String),
}

/// One `select` option.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SettingOption {
    pub value: SettingValue,
    pub label: String,
}

/// One entry of `manifest.settings`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginSetting {
    pub key: String,
    #[serde(rename = "type")]
    pub setting_type: SettingType,
    pub label: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default)]
    pub required: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub default: Option<SettingValue>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub options: Option<Vec<SettingOption>>,
}

/// `manifest.json`, exactly as `plugin-sdk/schema/manifest.schema.json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginManifest {
    /// Always 1 for now ([`crate::PLUGIN_SDK_VERSION`]).
    pub sdk: u32,
    pub id: PluginId,
    pub name: String,
    /// Semver.
    pub version: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub author: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub homepage: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    /// Entry module. Default `plugin.js`; use [`PluginManifest::entry_file`].
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub entry: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub min_core_version: Option<String>,
    pub kinds: Vec<PluginKind>,
    pub provides: Vec<PluginFunction>,
    /// Metadata fields this provider can supply (for per-field priority).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub fields: Vec<String>,
    /// JS regexes for playlist URLs (importers).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub import_url_patterns: Vec<String>,
    /// Hosts `host.fetch` may reach ("api.deezer.com", "*.dzcdn.net").
    pub domains: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub oauth: Option<OAuthConfig>,
    pub rate_limit: RateLimit,
    /// Per-call limit; the core clamps to 3000..=60000, default 15000.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timeout_ms: Option<u32>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub settings: Vec<PluginSetting>,
}

impl PluginManifest {
    pub fn entry_file(&self) -> &str {
        self.entry.as_deref().unwrap_or("plugin.js")
    }
    /// Per-call time limit after clamping (3000..=60000, default 15000).
    pub fn effective_timeout_ms(&self) -> u32 {
        self.timeout_ms.unwrap_or(15_000).clamp(3_000, 60_000)
    }
    pub fn provides(&self, f: PluginFunction) -> bool {
        self.provides.contains(&f)
    }
    pub fn is_kind(&self, k: PluginKind) -> bool {
        self.kinds.contains(&k)
    }
}

// ---------------------------------------------------------------------------
// repo.json
// ---------------------------------------------------------------------------

/// One file of a plugin in `repo.json`, checked before install.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RepoFile {
    /// Relative to the plugin's `path`.
    pub path: String,
    /// Lower-case hex SHA-256.
    pub sha256: String,
    pub size: u64,
}

/// What one version of a plugin changed, in plain words.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginChange {
    pub version: String,
    pub text: String,
}

/// One plugin listed in `repo.json`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RepoEntry {
    pub id: PluginId,
    pub name: String,
    pub version: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    pub kinds: Vec<PluginKind>,
    /// Folder, relative to repo.json's URL.
    pub path: String,
    pub files: Vec<RepoFile>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub min_core_version: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
    /// What each version changed, newest first. Older repos have none.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub changes: Vec<PluginChange>,
}

/// `repo.json`. Unknown extra fields are ignored when reading.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RepoIndex {
    pub schema_version: u32,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub homepage: Option<String>,
    pub plugins: Vec<RepoEntry>,
}

// ---------------------------------------------------------------------------
// Installed state (repos / plugins tables)
// ---------------------------------------------------------------------------

/// A repo the user added (`repos` row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct RepoInfo {
    pub url: String,
    pub name: Option<String>,
    pub enabled: bool,
    pub added_at: UnixMs,
    /// Last successful fetch of repo.json this session, if any.
    pub last_fetched_at: Option<UnixMs>,
}

/// A plugin from a repo, with what's installed. For the Sources page.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AvailablePlugin {
    pub repo_url: String,
    pub entry: RepoEntry,
    pub installed_version: Option<String>,
    /// true when the repo lists a higher semver than installed.
    pub update_available: bool,
}

/// An installed plugin (`plugins` row + parsed manifest).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InstalledPlugin {
    pub manifest: PluginManifest,
    /// None for plugins added from a local folder (dev/tests).
    pub repo_url: Option<String>,
    pub enabled: bool,
    /// User's order among sources (lower = tried first). None = after ranked ones.
    pub source_rank: Option<i32>,
    pub installed_at: UnixMs,
    pub updated_at: UnixMs,
}

/// Everything the runtime needs to load one plugin.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PluginBundle {
    pub manifest: PluginManifest,
    /// Source of the entry module.
    pub code: String,
    /// Other `.js` files by relative path, for imports between plugin modules.
    pub modules: BTreeMap<String, String>,
    /// Current setting values (secrets already decrypted), passed as `host.settings`.
    pub settings: BTreeMap<String, SettingValue>,
}

/// One `host.log` line.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PluginLogLine {
    pub plugin_id: PluginId,
    pub at: UnixMs,
    /// "debug" | "info" | "warn" | "error"
    pub level: String,
    pub message: String,
    pub data: Option<serde_json::Value>,
}

/// Values the host passes as `host.env`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HostEnv {
    pub sdk: u32,
    pub core_version: String,
    /// "windows" | "android" | "cli"
    pub platform: String,
    /// ISO 3166-1 alpha-2.
    pub country: String,
    /// BCP 47.
    pub locale: String,
}

// ---------------------------------------------------------------------------
// Values exchanged with plugin.js (serene-plugin.d.ts "Shared data types")
// ---------------------------------------------------------------------------

/// `ArtistRef` in the SDK.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderArtistRef {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
}

/// `AlbumRef` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderAlbumRef {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upc: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub artwork: Vec<Artwork>,
}

/// `Track` in the SDK (a provider's song, before matching).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderTrack {
    /// The plugin's opaque id.
    pub id: String,
    pub title: String,
    pub artists: Vec<ProviderArtistRef>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album: Option<ProviderAlbumRef>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub track_number: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub disc_number: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub explicit: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub release_date: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub genres: Vec<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub credits: Vec<Credit>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bpm: Option<u32>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub artwork: Vec<Artwork>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub isrc: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upc: Option<String>,
    /// What the source says this result is: "official_audio", "music_video",
    /// "live", "lyric_video", "upload" or "unknown". Plugins that do not say
    /// leave it out.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kind: Option<String>,
    /// How much the world plays it, 0 to 100, from a catalogue that knows.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub popularity: Option<u32>,
}

/// `Album` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderAlbum {
    pub id: String,
    pub title: String,
    pub artists: Vec<ProviderArtistRef>,
    /// "album" | "single" | "ep" | "compilation" | "live" | "soundtrack" | "other"
    #[serde(default, rename = "type", skip_serializing_if = "Option::is_none")]
    pub album_type: Option<crate::catalog::AlbumType>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub release_date: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub track_count: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub genres: Vec<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub artwork: Vec<Artwork>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tracks: Option<Vec<ProviderTrack>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub isrc: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upc: Option<String>,
}

/// `Artist` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderArtist {
    pub id: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub artwork: Vec<Artwork>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub genres: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bio: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub top_tracks: Option<Vec<ProviderTrack>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub albums: Option<Vec<ProviderAlbum>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub similar: Option<Vec<ProviderArtistRef>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
}

/// `Playlist` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderPlaylist {
    pub id: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub artwork: Vec<Artwork>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub track_count: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tracks: Option<Vec<ProviderTrack>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
}

/// `SearchType` in the SDK.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ProviderSearchType {
    Track,
    Album,
    Artist,
    Playlist,
}

/// `SearchQuery` in the SDK: free text (search box) or structured (matching).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderSearchQuery {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artist: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub isrc: Option<String>,
    pub types: Vec<ProviderSearchType>,
    /// Ask for other versions of the song (remixes, live, covers...).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub versions: Option<bool>,
    /// Also look through ordinary uploads by anyone (a wider search).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub uploads: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub limit: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub offset: Option<u32>,
}

/// `SearchResults` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderSearchResults {
    #[serde(default)]
    pub tracks: Vec<ProviderTrack>,
    #[serde(default)]
    pub albums: Vec<ProviderAlbum>,
    #[serde(default)]
    pub artists: Vec<ProviderArtist>,
    #[serde(default)]
    pub playlists: Vec<ProviderPlaylist>,
}

/// `RelatedQuery.type`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum RelatedSeedType {
    Track,
    Artist,
    Album,
}

/// `RelatedQuery` in the SDK.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RelatedQuery {
    #[serde(rename = "type")]
    pub seed_type: RelatedSeedType,
    pub id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artist: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub limit: Option<u32>,
}

/// `RelatedResults` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RelatedResults {
    #[serde(default)]
    pub tracks: Vec<ProviderTrack>,
    #[serde(default)]
    pub artists: Vec<ProviderArtistRef>,
}

/// `StreamRequest` in the SDK.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamRequest {
    pub id: String,
    pub quality: crate::streams::StreamQuality,
}

/// `Stream` in the SDK.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderStream {
    pub url: String,
    pub format: crate::streams::StreamFormat,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bitrate_kbps: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sample_rate_hz: Option<u32>,
    /// Unix ms when the URL stops working.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expires_at: Option<UnixMs>,
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub headers: BTreeMap<String, String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub loudness_lufs: Option<f32>,
}

/// `LyricsQuery` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LyricsQuery {
    pub title: String,
    pub artist: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub isrc: Option<String>,
}

/// `Lyrics` in the SDK (raw, before LRC parsing).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderLyrics {
    /// LRC text with `[mm:ss.xx]` timestamps.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub synced: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub plain: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub instrumental: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub language: Option<String>,
}

/// `NewReleasesQuery` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NewReleasesQuery {
    #[serde(default)]
    pub artists: Vec<ProviderArtistRef>,
    /// ISO date, "YYYY-MM-DD".
    pub since: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub limit: Option<u32>,
}

/// `ImportedTrack` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportedTrack {
    pub position: u32,
    pub title: String,
    pub artists: Vec<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub album: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub raw_title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source_url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub isrc: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mbid: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub upc: Option<String>,
}

/// `ImportedPlaylist` in the SDK.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportedPlaylist {
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub owner: Option<String>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub artwork: Vec<Artwork>,
    pub source_url: String,
    pub tracks: Vec<ImportedTrack>,
    pub complete: bool,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub warnings: Vec<String>,
}
