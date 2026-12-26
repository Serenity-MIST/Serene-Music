//! Types the Flutter app sees (Dart classes are generated from these).
//!
//! These are api-local copies of the `serene_types` models, shaped for Dart:
//! - ids are plain `String`s;
//! - times, durations and byte counts are `i64` (Dart `int`; `u64` would be `BigInt`);
//! - counts and indexes are `u32`;
//! - JSON values are JSON text (`*_json: String`);
//! - Rust enums that carry data are flattened into a struct with a `kind`
//!   field plus optional fields, so the Dart side needs no `freezed` package;
//! - no generics, no tuples.
//!
//! Conversions from `serene_types` live in `convert.rs`.

use std::collections::HashMap;

// ---------------------------------------------------------------------------
// Core start-up and devices
// ---------------------------------------------------------------------------

/// Which kind of device this is (`devices.platform`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DevicePlatform {
    Android,
    Windows,
    Cli,
}

/// What the app passes to `init_core` at start-up.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CoreConfig {
    /// App-private folder for the database, plugins and cache.
    pub data_dir: String,
    /// Where downloads go (may be external storage on Android).
    pub download_dir: String,
    pub cache_dir: String,
    pub platform: DevicePlatform,
    /// "Phone", "PC". Used for the stats split.
    pub device_name: String,
    /// ISO 3166-1 alpha-2 country code, e.g. "GB".
    pub country: String,
    /// BCP 47 locale, e.g. "en-GB".
    pub locale: String,
}

/// A device that has used this library.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Device {
    pub id: String,
    pub name: String,
    pub platform: DevicePlatform,
    pub first_seen_at: i64,
    pub last_seen_at: i64,
}

/// This install: its device id, name and platform.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceInfo {
    pub device_id: String,
    pub device_name: String,
    pub platform: DevicePlatform,
    pub core_version: String,
}

// ---------------------------------------------------------------------------
// Catalog
// ---------------------------------------------------------------------------

/// What kind of thing an id points at.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EntityType {
    Track,
    Album,
    Artist,
    Playlist,
    Folder,
    /// The Liked Songs collection (pins only; its id is the empty string).
    Liked,
}

/// An artist as it appears on a song or album.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ArtistCredit {
    pub artist_id: String,
    pub name: String,
    /// true for "feat." artists.
    pub featured: bool,
}

/// A credit on a song (writer, producer, ...).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Credit {
    pub name: String,
    /// Stable id of the person: `mbid:<mbid>` when known, else `name:<normalised name>`.
    /// Pass it to `tracks_by_credit` to list their other songs.
    pub person_id: String,
    /// composer, lyricist, writer, producer, performer, featured, engineer, ...
    pub role: String,
    pub detail: Option<String>,
}

/// Album type.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AlbumType {
    Album,
    Single,
    Ep,
    Compilation,
    Live,
    Soundtrack,
    Other,
}

/// A song in the combined catalog.
#[derive(Debug, Clone, PartialEq)]
pub struct Track {
    pub id: String,
    pub title: String,
    /// In credited order; the first is the main artist.
    pub artists: Vec<ArtistCredit>,
    /// "Daft Punk" / "A, B & C". What lists show.
    pub artist_display: String,
    pub album_id: Option<String>,
    pub album_title: Option<String>,
    pub duration_ms: Option<i64>,
    pub isrc: Option<String>,
    pub track_number: Option<u32>,
    pub disc_number: Option<u32>,
    pub explicit: Option<bool>,
    /// "YYYY", "YYYY-MM" or "YYYY-MM-DD".
    pub release_date: Option<String>,
    pub bpm: Option<u32>,
    pub genres: Vec<String>,
    pub credits: Vec<Credit>,
    pub artwork_url: Option<String>,
    pub loudness_lufs: Option<f32>,
    /// true when the song comes from a local file on this device.
    pub is_local: bool,
}

/// An album in the combined catalog.
#[derive(Debug, Clone, PartialEq)]
pub struct Album {
    pub id: String,
    pub title: String,
    pub artists: Vec<ArtistCredit>,
    pub artist_display: String,
    pub album_type: Option<AlbumType>,
    pub release_date: Option<String>,
    pub label: Option<String>,
    pub artwork_url: Option<String>,
    pub track_count: Option<u32>,
    pub genres: Vec<String>,
}

/// An artist in the combined catalog.
#[derive(Debug, Clone, PartialEq)]
pub struct Artist {
    pub id: String,
    pub name: String,
    pub artwork_url: Option<String>,
    pub genres: Vec<String>,
    pub bio: Option<String>,
}

/// An album page: the album and its songs in disc/track order.
#[derive(Debug, Clone, PartialEq)]
pub struct AlbumPage {
    pub album: Album,
    pub tracks: Vec<Track>,
    /// Saved to the library.
    pub saved: bool,
}

/// An artist page.
#[derive(Debug, Clone, PartialEq)]
pub struct ArtistPage {
    pub artist: Artist,
    pub top_tracks: Vec<Track>,
    /// Newest first.
    pub albums: Vec<Album>,
    pub similar: Vec<Artist>,
    pub following: bool,
}

/// A playlist that lives on a source (from search), not in the library.
#[derive(Debug, Clone, PartialEq)]
pub struct RemotePlaylist {
    pub plugin_id: String,
    pub provider_ref: String,
    pub title: String,
    pub description: Option<String>,
    pub owner: Option<String>,
    pub artwork_url: Option<String>,
    pub track_count: Option<u32>,
    /// Filled when opened; empty in search results.
    pub tracks: Vec<Track>,
}

/// Which search groups to return.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SearchKind {
    Track,
    Album,
    Artist,
    Playlist,
}

/// One search across all sources, grouped.
#[derive(Debug, Clone, PartialEq)]
pub struct SearchResults {
    pub tracks: Vec<Track>,
    pub albums: Vec<Album>,
    pub artists: Vec<Artist>,
    pub playlists: Vec<RemotePlaylist>,
}

/// A user's edit of one field. `value_json` is the field's JSON value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MetadataOverride {
    pub entity_type: EntityType,
    pub entity_id: String,
    pub field: String,
    pub value_json: String,
    pub updated_at: i64,
}

/// Provider order for one metadata field.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FieldPriority {
    /// "artwork", "title", ...
    pub field: String,
    /// Plugin ids, preferred first.
    pub order: Vec<String>,
}

/// Which provider wins for each metadata field.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ProviderPriority {
    /// Plugin ids, preferred first, for fields not listed in `per_field`.
    pub default_order: Vec<String>,
    pub per_field: Vec<FieldPriority>,
}

// ---------------------------------------------------------------------------
// Library
// ---------------------------------------------------------------------------

/// A library playlist.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Playlist {
    pub id: String,
    pub folder_id: Option<String>,
    pub name: String,
    pub description: Option<String>,
    /// Custom cover URL; None = the app draws a mosaic.
    pub cover_url: Option<String>,
    pub track_count: u32,
    pub total_duration_ms: i64,
    pub import_source_url: Option<String>,
    pub created_at: i64,
    pub updated_at: i64,
}

/// One entry in a playlist (the same song can appear twice).
#[derive(Debug, Clone, PartialEq)]
pub struct PlaylistItem {
    /// Item id (not the track id): use it to remove or move this entry.
    pub id: String,
    pub playlist_id: String,
    pub track: Track,
    pub added_at: i64,
}

/// Changes to a playlist. `None` = leave as is; the `clear_*` flags remove a value.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PlaylistPatch {
    pub name: Option<String>,
    pub description: Option<String>,
    pub clear_description: bool,
    pub cover_url: Option<String>,
    pub clear_cover_url: bool,
}

/// A playlist folder. Folders can nest.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Folder {
    pub id: String,
    pub parent_id: Option<String>,
    pub name: String,
    pub created_at: i64,
    pub updated_at: i64,
}

/// Where in an ordered list to insert or move.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InsertAtKind {
    Start,
    End,
    /// Right after the row whose id is `InsertAt.id`.
    After,
    /// Right before the row whose id is `InsertAt.id`.
    Before,
}

/// Where in an ordered list to insert or move. `id` is needed for After/Before.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InsertAt {
    pub kind: InsertAtKind,
    pub id: Option<String>,
}

/// A pinned item at the top of the library.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Pin {
    pub entity_type: EntityType,
    /// Empty for Liked Songs.
    pub entity_id: String,
}

/// Library sort orders.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LibrarySort {
    /// Most recently played or added first.
    Recent,
    Alphabetical,
    /// By artist / playlist owner.
    Creator,
}

/// Filter for the library list.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LibraryFilter {
    All,
    Playlists,
    Albums,
    Artists,
    Downloaded,
}

/// What a library row is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LibraryEntryKind {
    Liked,
    Playlist,
    Folder,
    Album,
    Artist,
}

/// One row in the library list. Exactly one of the optional items is set,
/// matching `kind` (none for Liked).
#[derive(Debug, Clone, PartialEq)]
pub struct LibraryEntry {
    pub kind: LibraryEntryKind,
    /// Liked: number of liked songs. Folder: number of playlists inside.
    pub count: u32,
    pub playlist: Option<Playlist>,
    pub folder: Option<Folder>,
    pub album: Option<Album>,
    pub artist: Option<Artist>,
    /// When an album was saved or an artist followed.
    pub added_at: Option<i64>,
}

/// The library list: pinned items first, then the rest in the chosen order.
#[derive(Debug, Clone, PartialEq)]
pub struct LibraryView {
    pub pinned: Vec<LibraryEntry>,
    pub items: Vec<LibraryEntry>,
}

/// A liked song with when it was liked.
#[derive(Debug, Clone, PartialEq)]
pub struct LikedTrack {
    pub track: Track,
    pub liked_at: i64,
}

/// A hidden song or blocked artist.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HiddenItem {
    /// Track or Artist.
    pub entity_type: EntityType,
    pub entity_id: String,
    /// Song title or artist name.
    pub display: String,
    pub hidden_at: i64,
}

/// What started playback.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ContextType {
    Album,
    Playlist,
    Artist,
    Liked,
    Mix,
    Radio,
    Search,
    Local,
    Other,
}

/// Something played recently (albums/playlists/artists/mixes collapse to one row).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecentItem {
    pub context_type: ContextType,
    /// Album/playlist/artist/mix id; the track id when there's no context.
    pub context_id: String,
    pub title: String,
    pub subtitle: Option<String>,
    pub artwork_url: Option<String>,
    pub last_played_at: i64,
}

/// Offline search over the library.
#[derive(Debug, Clone, PartialEq)]
pub struct LibrarySearchResults {
    pub tracks: Vec<Track>,
    pub albums: Vec<Album>,
    pub artists: Vec<Artist>,
    pub playlists: Vec<Playlist>,
}

/// One song an import couldn't match (or matched with low confidence).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ImportMiss {
    pub position: u32,
    pub title: String,
    pub artists: Vec<String>,
    pub reason: String,
}

/// Result of importing a playlist from another app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ImportReport {
    /// The playlist that was created.
    pub playlist_id: Option<String>,
    pub source_url: String,
    pub title: String,
    pub total: u32,
    pub matched: u32,
    pub not_found: Vec<ImportMiss>,
    pub uncertain: Vec<ImportMiss>,
    pub warnings: Vec<String>,
    pub complete: bool,
}

/// What an import update is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImportEventKind {
    /// One more song processed (`done` of `total`).
    Progress,
    /// Finished; `report` is set. Last event.
    Done,
    /// Failed; `error` is set. Last event.
    Failed,
}

/// Progress of `import_playlist`, streamed to the import screen.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ImportEvent {
    pub kind: ImportEventKind,
    pub done: u32,
    pub total: u32,
    pub current_title: Option<String>,
    pub report: Option<ImportReport>,
    pub error: Option<String>,
}

// ---------------------------------------------------------------------------
// Playback
// ---------------------------------------------------------------------------

/// The context a queue was started from.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlayContext {
    pub context_type: ContextType,
    /// Album/playlist/artist/mix id, or None.
    pub context_id: Option<String>,
    /// Shown as "Playing from ...".
    pub title: Option<String>,
}

/// Repeat mode.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RepeatMode {
    Off,
    All,
    One,
}

/// Where a queue item came from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QueueOrigin {
    /// From the album/playlist/... that was played.
    Context,
    /// "Add to queue".
    User,
    /// "Play next".
    PlayNext,
    /// Added by smart radio.
    Radio,
}

/// One queue entry. `uid` is unique within the queue.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QueueItem {
    pub uid: String,
    pub track_id: String,
    pub origin: QueueOrigin,
}

/// The whole queue.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct QueueState {
    /// Play order (already shuffled when shuffle is on).
    pub items: Vec<QueueItem>,
    /// Index into `items` of the current song; meaningless if `items` is empty.
    pub index: u32,
    pub shuffle: bool,
    pub repeat: RepeatMode,
    pub context: Option<PlayContext>,
    /// Where in the current song, for resume.
    pub position_ms: i64,
    pub updated_at: i64,
}

/// A queue item with its song, for the queue screen.
#[derive(Debug, Clone, PartialEq)]
pub struct QueueEntry {
    pub uid: String,
    pub origin: QueueOrigin,
    pub track: Track,
}

/// The queue screen: current song and what's next, with song details.
#[derive(Debug, Clone, PartialEq)]
pub struct QueueView {
    pub state: QueueState,
    pub current: Option<QueueEntry>,
    pub upcoming: Vec<QueueEntry>,
}

/// What the Flutter player reports about the current song.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlayerStatus {
    Idle,
    Loading,
    Playing,
    Paused,
    /// The song played to the end.
    Ended,
    /// The player failed to play the stream.
    Error,
}

/// Streaming / download quality.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StreamQuality {
    Low,
    Normal,
    High,
    Lossless,
}

/// Audio container/codec.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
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

/// Where the audio comes from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StreamOrigin {
    /// A source plugin's URL.
    Remote,
    /// A finished download on this device.
    Downloaded,
    /// A local music file.
    LocalFile,
}

/// What the player opens: `https://...` or `file://...`, plus headers to send.
#[derive(Debug, Clone, PartialEq)]
pub struct ResolvedStream {
    pub track_id: String,
    pub url: String,
    pub origin: StreamOrigin,
    pub plugin_id: String,
    pub source_ref: String,
    pub format: Option<StreamFormat>,
    pub bitrate_kbps: Option<u32>,
    pub sample_rate_hz: Option<u32>,
    /// Unix ms when `url` stops working; None = doesn't expire.
    pub expires_at: Option<i64>,
    /// HTTP headers the player must send (Referer, ...).
    pub headers: HashMap<String, String>,
    pub loudness_lufs: Option<f32>,
    pub quality: StreamQuality,
}

/// One version of a song a source can play ("switch source").
#[derive(Debug, Clone, PartialEq)]
pub struct StreamCandidate {
    pub track_id: String,
    pub plugin_id: String,
    pub source_ref: String,
    pub title: String,
    pub artist_display: String,
    pub album_title: Option<String>,
    pub duration_ms: Option<i64>,
    /// 0.0..=1.0: how well it matches.
    pub score: f32,
    /// e.g. "Live at Wembley (4:12) · SourceX".
    pub label: String,
    /// true if this is the user's saved pick.
    pub picked: bool,
    /// true if this is the version playing now (the player's current stream).
    /// Set by `stream_candidates`; false elsewhere.
    pub playing: bool,
}

/// What a playback update means.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlaybackUpdateKind {
    /// The queue changed; `queue` is set.
    QueueChanged,
    /// A new current song: load `stream` (seek to `position_ms` if set) and
    /// play if `autoplay`. `track` and `stream` are set.
    NowPlaying,
    /// The next song, for gapless preloading. `track` and `stream` are set.
    Preload,
    /// The current stream URL changed (refreshed before expiry, or switched
    /// source): swap to `stream` at the same position.
    StreamRefreshed,
    /// Sleep timer state: `sleep_remaining_ms`, `sleep_fading`,
    /// `sleep_end_of_track`. All empty/false = timer off.
    SleepTimer,
    /// The player should pause now (sleep timer ran out).
    Pause,
    /// The queue ran out (repeat off).
    QueueEnded,
    /// Something failed; `message` is set. Show it as a small note.
    Error,
    /// The song that is playing got better details (a cover found in the
    /// background): `track` is set. No playback change: just refresh the
    /// song shown (mini player, Now Playing, lock screen).
    TrackUpdated,
    /// The current song is changing: `track` is set and the time is 0. Show it
    /// now; `NowPlaying` with the stream follows.
    TrackChanging,
    /// No source had a sure match for `track`, but some uploads may be it: let
    /// the person choose.
    Choices,
}

/// Playback updates the core streams to the app. Fields not used by `kind` are None.
#[derive(Debug, Clone, PartialEq)]
pub struct PlaybackUpdate {
    pub kind: PlaybackUpdateKind,
    pub queue: Option<QueueState>,
    pub track: Option<Track>,
    pub stream: Option<ResolvedStream>,
    /// NowPlaying: where to start (resume); None = from the start.
    pub position_ms: Option<i64>,
    /// NowPlaying: start playing straight away (false after a restore or when
    /// the sleep timer stopped at the end of a song).
    pub autoplay: bool,
    /// SleepTimer: ms left on a minutes timer; None = no minutes timer.
    pub sleep_remaining_ms: Option<i64>,
    /// SleepTimer: in the fade-out window; lower the volume towards 0 as
    /// `sleep_remaining_ms` runs out.
    pub sleep_fading: bool,
    /// SleepTimer: set to stop at the end of the current song.
    pub sleep_end_of_track: bool,
    pub message: Option<String>,
}

/// What smart radio starts from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RadioSeedKind {
    Track,
    Artist,
    Album,
    Playlist,
}

/// Audio settings the player applies (per device).
#[derive(Debug, Clone, PartialEq)]
pub struct AudioSettings {
    /// Streaming quality on Wi-Fi.
    pub wifi_quality: StreamQuality,
    /// Streaming quality on mobile data.
    pub mobile_quality: StreamQuality,
    /// Download quality (also saved into the download rules).
    pub download_quality: StreamQuality,
    /// Data saver: always stream at Low.
    pub data_saver: bool,
    /// Volume normalisation using each song's loudness.
    pub normalisation: bool,
    /// Mono audio.
    pub mono: bool,
    /// Left/right balance, -1.0 (left) ..= 1.0 (right); 0.0 = centre.
    pub balance: f32,
}

// ---------------------------------------------------------------------------
// Lyrics
// ---------------------------------------------------------------------------

/// One timed lyric line.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LrcLine {
    pub start_ms: i64,
    pub text: String,
}

/// Lyrics for one song.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Lyrics {
    pub track_id: String,
    /// Sorted by `start_ms`. Empty when only plain lyrics exist.
    pub synced: Vec<LrcLine>,
    pub plain: Option<String>,
    pub instrumental: bool,
    pub language: Option<String>,
}

// ---------------------------------------------------------------------------
// Stats
// ---------------------------------------------------------------------------

/// The period a stat covers.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StatsPeriodKind {
    Today,
    ThisWeek,
    ThisMonth,
    ThisYear,
    /// A calendar year: set `StatsPeriod.year`.
    Year,
    AllTime,
    /// Any range: set `StatsPeriod.from` and `StatsPeriod.to` (unix ms).
    Custom,
}

/// The period a stat covers.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StatsPeriod {
    pub kind: StatsPeriodKind,
    pub year: Option<i32>,
    pub from: Option<i64>,
    pub to: Option<i64>,
}

/// Listening time with the auto-scaled text ("3 h 20 min").
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DurationText {
    pub ms: i64,
    pub text: String,
    pub exact_minutes: i64,
}

/// Listening time on one device.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceTotal {
    pub device_id: String,
    pub device_name: String,
    pub time: DurationText,
}

/// Total listening time with the per-device split.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ListeningTotals {
    pub total: DurationText,
    pub plays: u32,
    pub per_device: Vec<DeviceTotal>,
}

/// A ranked song.
#[derive(Debug, Clone, PartialEq)]
pub struct TopTrack {
    pub rank: u32,
    pub track: Track,
    pub plays: u32,
    pub time: DurationText,
}

/// A ranked artist.
#[derive(Debug, Clone, PartialEq)]
pub struct TopArtist {
    pub rank: u32,
    pub artist: Artist,
    pub plays: u32,
    pub time: DurationText,
}

/// A ranked album.
#[derive(Debug, Clone, PartialEq)]
pub struct TopAlbum {
    pub rank: u32,
    pub album: Album,
    pub plays: u32,
    pub time: DurationText,
}

/// A ranked genre.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TopGenre {
    pub rank: u32,
    pub name: String,
    pub plays: u32,
    pub time: DurationText,
}

/// Listening streaks in consecutive local days.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Streaks {
    pub current_days: u32,
    pub longest_days: u32,
    /// "YYYY-MM-DD"
    pub longest_start: Option<String>,
    pub longest_end: Option<String>,
}

/// When you listen: minutes per weekday and hour.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Heatmap {
    /// 7 x 24 = 168 values, row-major: `minutes[weekday * 24 + hour]`,
    /// weekday 0 = Monday, hour 0..24 local time.
    pub minutes: Vec<u32>,
    pub max_minutes: u32,
}

/// Everything the stats screen shows for one period.
#[derive(Debug, Clone, PartialEq)]
pub struct StatsSummary {
    pub period: StatsPeriod,
    pub totals: ListeningTotals,
    pub top_tracks: Vec<TopTrack>,
    pub top_artists: Vec<TopArtist>,
    pub top_albums: Vec<TopAlbum>,
    pub top_genres: Vec<TopGenre>,
    pub streaks: Streaks,
    pub heatmap: Heatmap,
}

/// Yearly recap.
#[derive(Debug, Clone, PartialEq)]
pub struct YearRecap {
    pub year: i32,
    pub totals: ListeningTotals,
    pub top_tracks: Vec<TopTrack>,
    pub top_artists: Vec<TopArtist>,
    pub top_albums: Vec<TopAlbum>,
    pub top_genres: Vec<TopGenre>,
    pub new_artists_discovered: u32,
    pub longest_streak_days: u32,
    /// Busiest month, 1..=12.
    pub top_month: Option<u32>,
    /// Minutes per month, 12 entries.
    pub minutes_per_month: Vec<u32>,
}

// ---------------------------------------------------------------------------
// Mixes
// ---------------------------------------------------------------------------

/// Kind of made-for-you mix.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MixKind {
    Daily,
    TopSongs,
    OnRepeat,
    ReleaseRadar,
    Radio,
}

/// A made-for-you mix.
#[derive(Debug, Clone, PartialEq)]
pub struct Mix {
    /// `daily:1`, `top-songs:2026`, `on-repeat`, `release-radar`, `radio:<seed>`.
    pub id: String,
    pub kind: MixKind,
    pub title: String,
    pub subtitle: Option<String>,
    /// Up to 4 cover URLs for the mosaic.
    pub artwork_urls: Vec<String>,
    pub tracks: Vec<Track>,
    /// Release radar: the new albums.
    pub albums: Vec<Album>,
    pub generated_at: i64,
}

// ---------------------------------------------------------------------------
// Downloads and local files
// ---------------------------------------------------------------------------

/// Which network downloads may use.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NetworkPolicy {
    WifiOnly,
    /// Wi-Fi and mobile data (until the monthly cap).
    Any,
}

/// Download and smart-download rules (per device).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadRules {
    /// Smart downloads on/off.
    pub enabled: bool,
    pub network: NetworkPolicy,
    /// Mobile data cap per month in MB; None = no cap.
    pub monthly_mobile_cap_mb: Option<u32>,
    pub include_recent_playlists: bool,
    pub include_recent_albums: bool,
    pub include_liked: bool,
    pub include_daily_mixes: bool,
    /// 7, 14 or 30.
    pub recent_days: u32,
    pub storage_limit_mb: u32,
    pub only_while_charging: bool,
    pub quality: StreamQuality,
}

/// The current network.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NetworkKind {
    None,
    Wifi,
    Mobile,
    /// Ethernet / unknown unmetered.
    Other,
}

/// Device state the app reports whenever it changes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DeviceConditions {
    pub network: NetworkKind,
    pub charging: bool,
    /// Free space in the download folder, if known.
    pub free_bytes: Option<i64>,
}

/// Manual or smart download.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DownloadOrigin {
    Manual,
    Smart,
}

/// Download status.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DownloadStatus {
    Queued,
    WaitingWifi,
    Downloading,
    Paused,
    Done,
    Failed,
}

/// One download.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadItem {
    pub track_id: String,
    pub origin: DownloadOrigin,
    /// Smart downloads: `playlist:<id>`, `album:<id>`, `liked`, `mix:<id>`.
    pub smart_reason: Option<String>,
    pub status: DownloadStatus,
    pub file_path: Option<String>,
    pub format: Option<StreamFormat>,
    pub bitrate_kbps: Option<u32>,
    pub bytes_total: Option<i64>,
    pub bytes_done: i64,
    pub attempts: u32,
    pub last_error: Option<String>,
    pub requested_at: i64,
    pub completed_at: Option<i64>,
    pub last_played_at: Option<i64>,
}

/// Result of asking for manual downloads.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadRequestOutcome {
    pub queued: u32,
    pub already_downloaded: u32,
    /// Wi-Fi only and on mobile data: ask "Download over mobile data?" and
    /// call again with `allow_mobile = true`.
    pub needs_mobile_confirmation: bool,
}

/// Download storage totals.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StorageUsage {
    pub manual_bytes: i64,
    pub smart_bytes: i64,
    /// Recently played songs kept for a while (not counted in `smart_bytes`).
    pub cache_bytes: i64,
    pub limit_bytes: i64,
    pub files: u32,
    /// Mobile data used by downloads this month.
    pub mobile_bytes_this_month: i64,
}

/// What a download update is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DownloadEventKind {
    Queued,
    Progress,
    Done,
    Failed,
    Removed,
    /// Waiting for Wi-Fi / charging / under the cap; `reason` is set.
    Waiting,
    /// Storage totals changed; `usage` is set.
    Storage,
}

/// Download progress streamed to the app. Fields not used by `kind` are None.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadEvent {
    pub kind: DownloadEventKind,
    pub track_id: Option<String>,
    pub bytes_done: Option<i64>,
    pub bytes_total: Option<i64>,
    pub file_path: Option<String>,
    pub error: Option<String>,
    pub reason: Option<String>,
    pub usage: Option<StorageUsage>,
}

/// What one smart-download pass decided.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SmartPassReport {
    pub wanted: u32,
    pub queued: u32,
    pub evicted: u32,
    pub freed_bytes: i64,
    /// Why nothing ran, if blocked.
    pub blocked_reason: Option<String>,
}

/// A music folder the user added.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LocalFolder {
    pub path: String,
    pub added_at: i64,
    pub last_scan_at: Option<i64>,
    pub file_count: u32,
}

/// A file a scan couldn't read.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScanError {
    pub path: String,
    pub reason: String,
}

/// Result of a local-folder scan.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ScanReport {
    pub folders: u32,
    pub files_seen: u32,
    pub added: u32,
    pub updated: u32,
    pub removed: u32,
    pub errors: Vec<ScanError>,
}

// ---------------------------------------------------------------------------
// Sources and plugins
// ---------------------------------------------------------------------------

/// Kind of plugin.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PluginKind {
    Source,
    Metadata,
    Importer,
}

/// A function a plugin provides.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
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

/// A plugin repo the user added.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RepoInfo {
    pub url: String,
    pub name: Option<String>,
    pub enabled: bool,
    pub added_at: i64,
    pub last_fetched_at: Option<i64>,
}

/// A plugin listed by a repo.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AvailablePlugin {
    pub repo_url: String,
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: Option<String>,
    pub kinds: Vec<PluginKind>,
    pub icon: Option<String>,
    pub installed_version: Option<String>,
    pub update_available: bool,
    /// What each version changed, newest first (empty when the repo says nothing).
    pub changes: Vec<PluginChange>,
}

/// What one version of a plugin changed, in plain words.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PluginChange {
    pub version: String,
    pub text: String,
}

/// Type of a plugin setting.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SettingType {
    String,
    /// Encrypted with the passphrase; never shown in clear.
    Secret,
    Boolean,
    Number,
    Select,
}

/// A plugin setting value. Exactly one field is set.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct SettingValue {
    pub bool_value: Option<bool>,
    pub number_value: Option<f64>,
    pub text_value: Option<String>,
}

/// One choice of a Select setting.
#[derive(Debug, Clone, PartialEq)]
pub struct SettingOption {
    pub value: SettingValue,
    pub label: String,
}

/// A setting a plugin declares (shown on its settings page).
#[derive(Debug, Clone, PartialEq)]
pub struct PluginSettingSpec {
    pub key: String,
    pub setting_type: SettingType,
    pub label: String,
    pub description: Option<String>,
    pub required: bool,
    pub default_value: Option<SettingValue>,
    pub options: Vec<SettingOption>,
}

/// One current setting of a plugin. Secret values come back as "••••".
#[derive(Debug, Clone, PartialEq)]
pub struct PluginSettingValue {
    pub key: String,
    pub value: SettingValue,
}

/// An installed plugin.
#[derive(Debug, Clone, PartialEq)]
pub struct InstalledPlugin {
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: Option<String>,
    pub author: Option<String>,
    pub homepage: Option<String>,
    pub icon: Option<String>,
    pub kinds: Vec<PluginKind>,
    pub provides: Vec<PluginFunction>,
    pub settings: Vec<PluginSettingSpec>,
    pub repo_url: Option<String>,
    pub enabled: bool,
    /// User's source order (lower = tried first); None = by health.
    pub source_rank: Option<i32>,
    pub installed_at: i64,
    pub updated_at: i64,
}

/// A plugin that failed to load at start-up.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PluginLoadFailure {
    pub plugin_id: String,
    pub reason: String,
}

/// Source health shown on the Sources page.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HealthStatus {
    Working,
    Slow,
    Down,
    Unknown,
}

/// A source's health over the last 7 days.
#[derive(Debug, Clone, PartialEq)]
pub struct SourceHealth {
    pub plugin_id: String,
    pub status: HealthStatus,
    pub calls: u32,
    pub failures: u32,
    pub timeouts: u32,
    /// 0.0..=1.0
    pub success_rate: f32,
    pub avg_ms: u32,
    pub last_error: Option<String>,
    pub last_ok_at: Option<i64>,
}

/// One `host.log` line of a plugin.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PluginLogLine {
    pub plugin_id: String,
    pub at: i64,
    /// "debug", "info", "warn", "error"
    pub level: String,
    pub message: String,
    pub data_json: Option<String>,
}

// ---------------------------------------------------------------------------
// Sync
// ---------------------------------------------------------------------------

/// Supabase project URL and public anon key (never the service-role key).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SupabaseConfig {
    pub url: String,
    pub anon_key: String,
}

/// The signed-in account (tokens stay in the core).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuthSession {
    pub user_id: String,
    pub email: Option<String>,
    pub is_anonymous: bool,
    pub expires_at: i64,
}

/// Overall sync state.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncPhase {
    NotConfigured,
    SignedOut,
    Syncing,
    UpToDate,
    Offline,
    Error,
}

/// Sync status for the settings screen.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncStatus {
    pub phase: SyncPhase,
    pub pending_changes: u32,
    pub last_synced_at: Option<i64>,
    pub last_error: Option<String>,
    pub signed_in_as: Option<String>,
    /// Changes that could not be sent even after many tries (kept, retried
    /// every sync round). Filled by `sync_status()`; 0 in live `SyncEvent` statuses.
    pub failed_changes: u32,
    /// A sync round is running right now. Filled by `sync_status()`; false in
    /// live `SyncEvent` statuses (call `sync_status()` when one arrives).
    pub round_running: bool,
}

/// What a sync update is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncEventKind {
    /// `status` is set.
    Status,
    /// Rows from another device were applied: refresh screens showing `tables`.
    RemoteChanges,
    /// Upload progress: `rows` uploaded, `remaining` left.
    Uploaded,
    /// `session` is set.
    SignedIn,
    SignedOut,
    /// Restore/snapshot progress: `label` and `fraction`.
    Progress,
}

/// Live sync updates. Fields not used by `kind` are None/empty.
#[derive(Debug, Clone, PartialEq)]
pub struct SyncEvent {
    pub kind: SyncEventKind,
    pub status: Option<SyncStatus>,
    pub tables: Vec<String>,
    pub rows: Option<u32>,
    pub remaining: Option<u32>,
    pub session: Option<AuthSession>,
    pub label: Option<String>,
    pub fraction: Option<f32>,
}

/// Result of one sync round.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SyncReport {
    pub uploaded: u32,
    pub downloaded: u32,
    pub skipped_older: u32,
    pub tables: Vec<String>,
    pub finished_at: i64,
}

/// A backup snapshot.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SnapshotInfo {
    pub id: String,
    pub created_at: i64,
    pub size_bytes: i64,
    /// "weekly", "manual", "export"
    pub kind: String,
    pub device_name: Option<String>,
}

/// Rows restored into one table.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TableCount {
    pub table: String,
    pub rows: u32,
}

/// What a restore brought back.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RestoreReport {
    pub tables: Vec<TableCount>,
    pub plugins_reinstalled: u32,
    pub plugins_failed: Vec<String>,
    pub finished_at: i64,
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

/// One stored setting; `value_json` is its JSON value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SettingEntry {
    pub key: String,
    pub value_json: String,
}

// ---------------------------------------------------------------------------
// Fix round (Core and data): song versions
// ---------------------------------------------------------------------------

/// What kind of version of a song something is, worked out from its title.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VersionKind {
    Remix,
    Live,
    Slowed,
    SpedUp,
    Cover,
    Acoustic,
    Other,
}

/// Another version of a song (see `other_versions`).
#[derive(Debug, Clone, PartialEq)]
pub struct TrackVersion {
    /// Already in the library database, so it can be played.
    pub track: Track,
    pub version_kind: VersionKind,
}

/// Where a song plays from when it is both on the phone and online.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PlayOrder {
    /// A downloaded copy (or local file) first, then the online sources.
    PhoneFirst,
    /// The online sources first; the phone copy only if they all fail.
    OnlineFirst,
}

/// A plugin that cannot work until a required setting (usually an API key) is
/// filled in. It is not called at all until then.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SourceNeedsKey {
    pub plugin_id: String,
    /// The setting key to fill in (e.g. "apiKey").
    pub key: String,
    /// The label the user sees for that field (e.g. "API key").
    pub label: String,
}
