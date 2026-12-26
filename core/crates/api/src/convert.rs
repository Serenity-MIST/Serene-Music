//! Conversions between `serene_types` models and the api's Dart-facing types
//! in `models.rs`. Private to the crate (not exposed to Dart).

use crate::models as m;
use serene_types as st;

/// Implements `From` both ways for two field-less enums with the same variants.
macro_rules! enum_both_ways {
    ($a:ident, $b:ident, [$($v:ident),* $(,)?]) => {
        impl From<st::$a> for m::$b {
            fn from(x: st::$a) -> Self {
                match x { $(st::$a::$v => m::$b::$v,)* }
            }
        }
        impl From<m::$b> for st::$a {
            fn from(x: m::$b) -> Self {
                match x { $(m::$b::$v => st::$a::$v,)* }
            }
        }
    };
}

enum_both_ways!(Platform, DevicePlatform, [Android, Windows, Cli]);
enum_both_ways!(
    EntityType,
    EntityType,
    [Track, Album, Artist, Playlist, Folder, Liked]
);
enum_both_ways!(
    AlbumType,
    AlbumType,
    [Album, Single, Ep, Compilation, Live, Soundtrack, Other]
);
enum_both_ways!(SearchKind, SearchKind, [Track, Album, Artist, Playlist]);
enum_both_ways!(LibrarySort, LibrarySort, [Recent, Alphabetical, Creator]);
enum_both_ways!(
    LibraryFilter,
    LibraryFilter,
    [All, Playlists, Albums, Artists, Downloaded]
);
enum_both_ways!(
    ContextType,
    ContextType,
    [
        Album, Playlist, Artist, Liked, Mix, Radio, Search, Local, Other
    ]
);
enum_both_ways!(RepeatMode, RepeatMode, [Off, All, One]);
enum_both_ways!(QueueOrigin, QueueOrigin, [Context, User, PlayNext, Radio]);
enum_both_ways!(
    PlayerState,
    PlayerStatus,
    [Idle, Loading, Playing, Paused, Ended, Error]
);
enum_both_ways!(StreamQuality, StreamQuality, [Low, Normal, High, Lossless]);
enum_both_ways!(
    StreamFormat,
    StreamFormat,
    [Mp3, Aac, M4a, Opus, Ogg, Flac, Wav, Webm, Hls, Dash]
);
enum_both_ways!(StreamOrigin, StreamOrigin, [Remote, Downloaded, LocalFile]);
enum_both_ways!(
    MixKind,
    MixKind,
    [Daily, TopSongs, OnRepeat, ReleaseRadar, Radio]
);
enum_both_ways!(NetworkPolicy, NetworkPolicy, [WifiOnly, Any]);
enum_both_ways!(NetworkKind, NetworkKind, [None, Wifi, Mobile, Other]);
enum_both_ways!(DownloadOrigin, DownloadOrigin, [Manual, Smart]);
enum_both_ways!(
    DownloadStatus,
    DownloadStatus,
    [Queued, WaitingWifi, Downloading, Paused, Done, Failed]
);
enum_both_ways!(PluginKind, PluginKind, [Source, Metadata, Importer]);
enum_both_ways!(
    PluginFunction,
    PluginFunction,
    [
        Search,
        GetTrack,
        GetAlbum,
        GetArtist,
        GetPlaylist,
        Related,
        ResolveStream,
        GetLyrics,
        NewReleases,
        ImportPlaylist
    ]
);
enum_both_ways!(
    SettingType,
    SettingType,
    [String, Secret, Boolean, Number, Select]
);
enum_both_ways!(HealthStatus, HealthStatus, [Working, Slow, Down, Unknown]);
enum_both_ways!(
    SyncPhase,
    SyncPhase,
    [NotConfigured, SignedOut, Syncing, UpToDate, Offline, Error]
);

/// u64 -> i64 for Dart (saturating; values never get near i64::MAX in practice).
pub(crate) fn i(x: u64) -> i64 {
    i64::try_from(x).unwrap_or(i64::MAX)
}

/// i64 from Dart -> u64 (negative becomes 0).
pub(crate) fn u(x: i64) -> u64 {
    u64::try_from(x).unwrap_or(0)
}

pub(crate) fn vec<A, B: From<A>>(v: Vec<A>) -> Vec<B> {
    v.into_iter().map(B::from).collect()
}

pub(crate) fn ids(v: Vec<String>) -> Vec<st::SereneId> {
    v.into_iter().map(st::SereneId::from).collect()
}

pub(crate) fn json_text(v: &serde_json::Value) -> String {
    serde_json::to_string(v).unwrap_or_else(|_| "null".to_string())
}

pub(crate) fn parse_json(text: &str) -> anyhow::Result<serde_json::Value> {
    serde_json::from_str(text).map_err(|e| anyhow::anyhow!("invalid JSON value: {e}"))
}

// --- core -----------------------------------------------------------------

impl From<m::CoreConfig> for st::CoreConfig {
    fn from(c: m::CoreConfig) -> Self {
        st::CoreConfig {
            data_dir: c.data_dir,
            download_dir: c.download_dir,
            cache_dir: c.cache_dir,
            platform: c.platform.into(),
            device_name: c.device_name,
            country: c.country,
            locale: c.locale,
        }
    }
}

impl From<st::Device> for m::Device {
    fn from(d: st::Device) -> Self {
        m::Device {
            id: d.id.0,
            name: d.name,
            platform: d.platform.into(),
            first_seen_at: d.first_seen_at,
            last_seen_at: d.last_seen_at,
        }
    }
}

// --- catalog --------------------------------------------------------------

impl From<st::ArtistCredit> for m::ArtistCredit {
    fn from(a: st::ArtistCredit) -> Self {
        m::ArtistCredit {
            artist_id: a.artist_id.0,
            name: a.name,
            featured: a.featured,
        }
    }
}

/// Stable id of a credited person: `mbid:<mbid>`, else `name:<lower-case name>`.
pub(crate) fn person_id(name: &str, mbid: Option<&str>) -> String {
    match mbid.map(str::trim).filter(|m| !m.is_empty()) {
        Some(m) => format!("mbid:{}", m.to_lowercase()),
        None => format!(
            "name:{}",
            name.split_whitespace()
                .collect::<Vec<_>>()
                .join(" ")
                .to_lowercase()
        ),
    }
}

impl From<st::Credit> for m::Credit {
    fn from(c: st::Credit) -> Self {
        m::Credit {
            person_id: person_id(&c.name, c.mbid.as_deref()),
            name: c.name,
            role: c.role,
            detail: c.detail,
        }
    }
}

impl From<st::Track> for m::Track {
    fn from(t: st::Track) -> Self {
        m::Track {
            id: t.id.0,
            title: t.title,
            artists: vec(t.artists),
            artist_display: t.artist_display,
            album_id: t.album_id.map(|x| x.0),
            album_title: t.album_title,
            duration_ms: t.duration_ms.map(i),
            isrc: t.isrc,
            track_number: t.track_number,
            disc_number: t.disc_number,
            explicit: t.explicit,
            release_date: t.release_date,
            bpm: t.bpm,
            genres: t.genres,
            credits: vec(t.credits),
            artwork_url: t.artwork_url,
            loudness_lufs: t.loudness_lufs,
            is_local: t.is_local,
        }
    }
}

impl From<st::Album> for m::Album {
    fn from(a: st::Album) -> Self {
        m::Album {
            id: a.id.0,
            title: a.title,
            artists: vec(a.artists),
            artist_display: a.artist_display,
            album_type: a.album_type.map(Into::into),
            release_date: a.release_date,
            label: a.label,
            artwork_url: a.artwork_url,
            track_count: a.track_count,
            genres: a.genres,
        }
    }
}

impl From<st::Artist> for m::Artist {
    fn from(a: st::Artist) -> Self {
        m::Artist {
            id: a.id.0,
            name: a.name,
            artwork_url: a.artwork_url,
            genres: a.genres,
            bio: a.bio,
        }
    }
}

impl From<st::RemotePlaylist> for m::RemotePlaylist {
    fn from(p: st::RemotePlaylist) -> Self {
        m::RemotePlaylist {
            plugin_id: p.plugin_id,
            provider_ref: p.provider_ref,
            title: p.title,
            description: p.description,
            owner: p.owner,
            artwork_url: p.artwork_url,
            track_count: p.track_count,
            tracks: vec(p.tracks),
        }
    }
}

impl From<st::SearchResults> for m::SearchResults {
    fn from(r: st::SearchResults) -> Self {
        m::SearchResults {
            tracks: vec(r.tracks),
            albums: vec(r.albums),
            artists: vec(r.artists),
            playlists: vec(r.playlists),
        }
    }
}

impl From<st::MetadataOverride> for m::MetadataOverride {
    fn from(o: st::MetadataOverride) -> Self {
        m::MetadataOverride {
            entity_type: o.entity_type.into(),
            entity_id: o.entity_id.0,
            field: o.field,
            value_json: json_text(&o.value),
            updated_at: o.updated_at,
        }
    }
}

impl From<st::ProviderPriority> for m::ProviderPriority {
    fn from(p: st::ProviderPriority) -> Self {
        m::ProviderPriority {
            default_order: p.default_order,
            per_field: p
                .per_field
                .into_iter()
                .map(|(field, order)| m::FieldPriority { field, order })
                .collect(),
        }
    }
}

impl From<m::ProviderPriority> for st::ProviderPriority {
    fn from(p: m::ProviderPriority) -> Self {
        st::ProviderPriority {
            default_order: p.default_order,
            per_field: p
                .per_field
                .into_iter()
                .map(|f| (f.field, f.order))
                .collect(),
        }
    }
}

// --- library --------------------------------------------------------------

impl From<st::Playlist> for m::Playlist {
    fn from(p: st::Playlist) -> Self {
        m::Playlist {
            id: p.id.0,
            folder_id: p.folder_id.map(|x| x.0),
            name: p.name,
            description: p.description,
            cover_url: p.cover_url,
            track_count: p.track_count,
            total_duration_ms: i(p.total_duration_ms),
            import_source_url: p.import_source_url,
            created_at: p.created_at,
            updated_at: p.updated_at,
        }
    }
}

impl From<st::PlaylistItem> for m::PlaylistItem {
    fn from(p: st::PlaylistItem) -> Self {
        m::PlaylistItem {
            id: p.id.0,
            playlist_id: p.playlist_id.0,
            track: p.track.into(),
            added_at: p.added_at,
        }
    }
}

impl From<m::PlaylistPatch> for st::PlaylistPatch {
    fn from(p: m::PlaylistPatch) -> Self {
        fn opt(value: Option<String>, clear: bool) -> Option<Option<String>> {
            if clear { Some(None) } else { value.map(Some) }
        }
        st::PlaylistPatch {
            name: p.name,
            description: opt(p.description, p.clear_description),
            cover_url: opt(p.cover_url, p.clear_cover_url),
            folder_id: None,
        }
    }
}

impl From<st::Folder> for m::Folder {
    fn from(f: st::Folder) -> Self {
        m::Folder {
            id: f.id.0,
            parent_id: f.parent_id.map(|x| x.0),
            name: f.name,
            created_at: f.created_at,
            updated_at: f.updated_at,
        }
    }
}

impl TryFrom<m::InsertAt> for st::InsertAt {
    type Error = anyhow::Error;
    fn try_from(a: m::InsertAt) -> anyhow::Result<Self> {
        let need_id = |id: Option<String>| {
            id.filter(|s| !s.is_empty())
                .map(st::SereneId::from)
                .ok_or_else(|| anyhow::anyhow!("invalid input: InsertAt After/Before needs an id"))
        };
        Ok(match a.kind {
            m::InsertAtKind::Start => st::InsertAt::Start,
            m::InsertAtKind::End => st::InsertAt::End,
            m::InsertAtKind::After => st::InsertAt::After(need_id(a.id)?),
            m::InsertAtKind::Before => st::InsertAt::Before(need_id(a.id)?),
        })
    }
}

impl From<st::Pin> for m::Pin {
    fn from(p: st::Pin) -> Self {
        m::Pin {
            entity_type: p.entity_type.into(),
            entity_id: p.entity_id,
        }
    }
}

impl From<st::LibraryEntry> for m::LibraryEntry {
    fn from(e: st::LibraryEntry) -> Self {
        let blank = |kind| m::LibraryEntry {
            kind,
            count: 0,
            playlist: None,
            folder: None,
            album: None,
            artist: None,
            added_at: None,
        };
        match e {
            st::LibraryEntry::Liked { count } => m::LibraryEntry {
                count,
                ..blank(m::LibraryEntryKind::Liked)
            },
            st::LibraryEntry::Playlist { playlist } => m::LibraryEntry {
                playlist: Some(playlist.into()),
                ..blank(m::LibraryEntryKind::Playlist)
            },
            st::LibraryEntry::Folder {
                folder,
                playlist_count,
            } => m::LibraryEntry {
                folder: Some(folder.into()),
                count: playlist_count,
                ..blank(m::LibraryEntryKind::Folder)
            },
            st::LibraryEntry::Album { album, saved_at } => m::LibraryEntry {
                album: Some(album.into()),
                added_at: Some(saved_at),
                ..blank(m::LibraryEntryKind::Album)
            },
            st::LibraryEntry::Artist {
                artist,
                followed_at,
            } => m::LibraryEntry {
                artist: Some(artist.into()),
                added_at: Some(followed_at),
                ..blank(m::LibraryEntryKind::Artist)
            },
        }
    }
}

impl From<st::LibraryView> for m::LibraryView {
    fn from(v: st::LibraryView) -> Self {
        m::LibraryView {
            pinned: vec(v.pinned),
            items: vec(v.items),
        }
    }
}

impl From<st::LikedTrack> for m::LikedTrack {
    fn from(l: st::LikedTrack) -> Self {
        m::LikedTrack {
            track: l.track.into(),
            liked_at: l.liked_at,
        }
    }
}

impl From<st::HiddenItem> for m::HiddenItem {
    fn from(h: st::HiddenItem) -> Self {
        m::HiddenItem {
            entity_type: h.entity_type.into(),
            entity_id: h.entity_id.0,
            display: h.display,
            hidden_at: h.hidden_at,
        }
    }
}

impl From<st::RecentItem> for m::RecentItem {
    fn from(r: st::RecentItem) -> Self {
        m::RecentItem {
            context_type: r.context_type.into(),
            context_id: r.context_id,
            title: r.title,
            subtitle: r.subtitle,
            artwork_url: r.artwork_url,
            last_played_at: r.last_played_at,
        }
    }
}

impl From<st::LibrarySearchResults> for m::LibrarySearchResults {
    fn from(r: st::LibrarySearchResults) -> Self {
        m::LibrarySearchResults {
            tracks: vec(r.tracks),
            albums: vec(r.albums),
            artists: vec(r.artists),
            playlists: vec(r.playlists),
        }
    }
}

impl From<st::ImportMiss> for m::ImportMiss {
    fn from(x: st::ImportMiss) -> Self {
        m::ImportMiss {
            position: x.position,
            title: x.title,
            artists: x.artists,
            reason: x.reason,
        }
    }
}

impl From<st::ImportReport> for m::ImportReport {
    fn from(r: st::ImportReport) -> Self {
        m::ImportReport {
            playlist_id: r.playlist_id.map(|x| x.0),
            source_url: r.source_url,
            title: r.title,
            total: r.total,
            matched: r.matched,
            not_found: vec(r.not_found),
            uncertain: vec(r.uncertain),
            warnings: r.warnings,
            complete: r.complete,
        }
    }
}

// --- playback -------------------------------------------------------------

impl From<st::PlayContext> for m::PlayContext {
    fn from(c: st::PlayContext) -> Self {
        m::PlayContext {
            context_type: c.context_type.into(),
            context_id: c.context_id,
            title: c.title,
        }
    }
}

impl From<m::PlayContext> for st::PlayContext {
    fn from(c: m::PlayContext) -> Self {
        st::PlayContext {
            context_type: c.context_type.into(),
            context_id: c.context_id,
            title: c.title,
        }
    }
}

impl From<st::QueueItem> for m::QueueItem {
    fn from(q: st::QueueItem) -> Self {
        m::QueueItem {
            uid: q.uid,
            track_id: q.track_id.0,
            origin: q.origin.into(),
        }
    }
}

impl From<st::QueueState> for m::QueueState {
    fn from(s: st::QueueState) -> Self {
        m::QueueState {
            items: vec(s.items),
            index: u32::try_from(s.index).unwrap_or(u32::MAX),
            shuffle: s.shuffle,
            repeat: s.repeat.into(),
            context: s.context.map(Into::into),
            position_ms: i(s.position_ms),
            updated_at: s.updated_at,
        }
    }
}

impl From<st::ResolvedStream> for m::ResolvedStream {
    fn from(s: st::ResolvedStream) -> Self {
        m::ResolvedStream {
            track_id: s.track_id.0,
            url: s.url,
            origin: s.origin.into(),
            plugin_id: s.plugin_id,
            source_ref: s.source_ref,
            format: s.format.map(Into::into),
            bitrate_kbps: s.bitrate_kbps,
            sample_rate_hz: s.sample_rate_hz,
            expires_at: s.expires_at,
            headers: s.headers.into_iter().collect(),
            loudness_lufs: s.loudness_lufs,
            quality: s.quality.into(),
        }
    }
}

impl From<st::StreamCandidate> for m::StreamCandidate {
    fn from(c: st::StreamCandidate) -> Self {
        m::StreamCandidate {
            track_id: c.track_id.0,
            plugin_id: c.plugin_id,
            source_ref: c.source_ref,
            title: c.title,
            artist_display: c.artist_display,
            album_title: c.album_title,
            duration_ms: c.duration_ms.map(i),
            score: c.score,
            label: c.label,
            picked: c.picked,
            playing: false,
        }
    }
}

// --- lyrics ---------------------------------------------------------------

impl From<st::LrcLine> for m::LrcLine {
    fn from(l: st::LrcLine) -> Self {
        m::LrcLine {
            start_ms: i(l.start_ms),
            text: l.text,
        }
    }
}

impl From<m::LrcLine> for st::LrcLine {
    fn from(l: m::LrcLine) -> Self {
        st::LrcLine {
            start_ms: u(l.start_ms),
            text: l.text,
        }
    }
}

impl From<st::Lyrics> for m::Lyrics {
    fn from(l: st::Lyrics) -> Self {
        m::Lyrics {
            track_id: l.track_id.0,
            synced: vec(l.synced),
            plain: l.plain,
            instrumental: l.instrumental,
            language: l.language,
        }
    }
}

// --- stats ----------------------------------------------------------------

impl From<st::StatsPeriod> for m::StatsPeriod {
    fn from(p: st::StatsPeriod) -> Self {
        let k = |kind| m::StatsPeriod {
            kind,
            year: None,
            from: None,
            to: None,
        };
        match p {
            st::StatsPeriod::Today => k(m::StatsPeriodKind::Today),
            st::StatsPeriod::ThisWeek => k(m::StatsPeriodKind::ThisWeek),
            st::StatsPeriod::ThisMonth => k(m::StatsPeriodKind::ThisMonth),
            st::StatsPeriod::ThisYear => k(m::StatsPeriodKind::ThisYear),
            st::StatsPeriod::Year { year } => m::StatsPeriod {
                year: Some(year),
                ..k(m::StatsPeriodKind::Year)
            },
            st::StatsPeriod::AllTime => k(m::StatsPeriodKind::AllTime),
            st::StatsPeriod::Custom { from, to } => m::StatsPeriod {
                from: Some(from),
                to: Some(to),
                ..k(m::StatsPeriodKind::Custom)
            },
        }
    }
}

impl TryFrom<m::StatsPeriod> for st::StatsPeriod {
    type Error = anyhow::Error;
    fn try_from(p: m::StatsPeriod) -> anyhow::Result<Self> {
        Ok(match p.kind {
            m::StatsPeriodKind::Today => st::StatsPeriod::Today,
            m::StatsPeriodKind::ThisWeek => st::StatsPeriod::ThisWeek,
            m::StatsPeriodKind::ThisMonth => st::StatsPeriod::ThisMonth,
            m::StatsPeriodKind::ThisYear => st::StatsPeriod::ThisYear,
            m::StatsPeriodKind::Year => st::StatsPeriod::Year {
                year: p.year.ok_or_else(|| {
                    anyhow::anyhow!("invalid input: StatsPeriod Year needs `year`")
                })?,
            },
            m::StatsPeriodKind::AllTime => st::StatsPeriod::AllTime,
            m::StatsPeriodKind::Custom => match (p.from, p.to) {
                (Some(from), Some(to)) => st::StatsPeriod::Custom { from, to },
                _ => anyhow::bail!("invalid input: StatsPeriod Custom needs `from` and `to`"),
            },
        })
    }
}

impl From<st::DurationText> for m::DurationText {
    fn from(d: st::DurationText) -> Self {
        m::DurationText {
            ms: i(d.ms),
            text: d.text,
            exact_minutes: i(d.exact_minutes),
        }
    }
}

impl From<st::DeviceTotal> for m::DeviceTotal {
    fn from(d: st::DeviceTotal) -> Self {
        m::DeviceTotal {
            device_id: d.device_id.0,
            device_name: d.device_name,
            time: d.time.into(),
        }
    }
}

impl From<st::ListeningTotals> for m::ListeningTotals {
    fn from(t: st::ListeningTotals) -> Self {
        m::ListeningTotals {
            total: t.total.into(),
            plays: t.plays,
            per_device: vec(t.per_device),
        }
    }
}

impl From<st::TopEntry<st::Track>> for m::TopTrack {
    fn from(e: st::TopEntry<st::Track>) -> Self {
        m::TopTrack {
            rank: e.rank,
            track: e.item.into(),
            plays: e.plays,
            time: e.time.into(),
        }
    }
}

impl From<st::TopEntry<st::Artist>> for m::TopArtist {
    fn from(e: st::TopEntry<st::Artist>) -> Self {
        m::TopArtist {
            rank: e.rank,
            artist: e.item.into(),
            plays: e.plays,
            time: e.time.into(),
        }
    }
}

impl From<st::TopEntry<st::Album>> for m::TopAlbum {
    fn from(e: st::TopEntry<st::Album>) -> Self {
        m::TopAlbum {
            rank: e.rank,
            album: e.item.into(),
            plays: e.plays,
            time: e.time.into(),
        }
    }
}

impl From<st::TopEntry<st::Genre>> for m::TopGenre {
    fn from(e: st::TopEntry<st::Genre>) -> Self {
        m::TopGenre {
            rank: e.rank,
            name: e.item.name,
            plays: e.plays,
            time: e.time.into(),
        }
    }
}

impl From<st::Streaks> for m::Streaks {
    fn from(s: st::Streaks) -> Self {
        m::Streaks {
            current_days: s.current_days,
            longest_days: s.longest_days,
            longest_start: s.longest_start,
            longest_end: s.longest_end,
        }
    }
}

impl From<st::Heatmap> for m::Heatmap {
    fn from(h: st::Heatmap) -> Self {
        // Always 7 x 24, padding short rows with zeros.
        let mut minutes = vec![0u32; 7 * 24];
        for (day, row) in h.minutes.iter().take(7).enumerate() {
            for (hour, v) in row.iter().take(24).enumerate() {
                minutes[day * 24 + hour] = *v;
            }
        }
        m::Heatmap {
            minutes,
            max_minutes: h.max_minutes,
        }
    }
}

impl From<st::StatsSummary> for m::StatsSummary {
    fn from(s: st::StatsSummary) -> Self {
        m::StatsSummary {
            period: s.period.into(),
            totals: s.totals.into(),
            top_tracks: vec(s.top_tracks),
            top_artists: vec(s.top_artists),
            top_albums: vec(s.top_albums),
            top_genres: vec(s.top_genres),
            streaks: s.streaks.into(),
            heatmap: s.heatmap.into(),
        }
    }
}

impl From<st::YearRecap> for m::YearRecap {
    fn from(r: st::YearRecap) -> Self {
        m::YearRecap {
            year: r.year,
            totals: r.totals.into(),
            top_tracks: vec(r.top_tracks),
            top_artists: vec(r.top_artists),
            top_albums: vec(r.top_albums),
            top_genres: vec(r.top_genres),
            new_artists_discovered: r.new_artists_discovered,
            longest_streak_days: r.longest_streak_days,
            top_month: r.top_month,
            minutes_per_month: r.minutes_per_month,
        }
    }
}

// --- mixes ----------------------------------------------------------------

impl From<st::Mix> for m::Mix {
    fn from(x: st::Mix) -> Self {
        m::Mix {
            id: x.id,
            kind: x.kind.into(),
            title: x.title,
            subtitle: x.subtitle,
            artwork_urls: x.artwork_urls,
            tracks: vec(x.tracks),
            albums: vec(x.albums),
            generated_at: x.generated_at,
        }
    }
}

// --- downloads ------------------------------------------------------------

impl From<st::DownloadRules> for m::DownloadRules {
    fn from(r: st::DownloadRules) -> Self {
        m::DownloadRules {
            enabled: r.enabled,
            network: r.network.into(),
            monthly_mobile_cap_mb: r.monthly_mobile_cap_mb,
            include_recent_playlists: r.include_recent_playlists,
            include_recent_albums: r.include_recent_albums,
            include_liked: r.include_liked,
            include_daily_mixes: r.include_daily_mixes,
            recent_days: r.recent_days,
            storage_limit_mb: r.storage_limit_mb,
            only_while_charging: r.only_while_charging,
            quality: r.quality.into(),
        }
    }
}

impl From<m::DownloadRules> for st::DownloadRules {
    fn from(r: m::DownloadRules) -> Self {
        st::DownloadRules {
            enabled: r.enabled,
            network: r.network.into(),
            monthly_mobile_cap_mb: r.monthly_mobile_cap_mb,
            include_recent_playlists: r.include_recent_playlists,
            include_recent_albums: r.include_recent_albums,
            include_liked: r.include_liked,
            include_daily_mixes: r.include_daily_mixes,
            recent_days: r.recent_days,
            storage_limit_mb: r.storage_limit_mb,
            only_while_charging: r.only_while_charging,
            quality: r.quality.into(),
        }
    }
}

impl From<m::DeviceConditions> for st::DeviceConditions {
    fn from(c: m::DeviceConditions) -> Self {
        st::DeviceConditions {
            network: c.network.into(),
            charging: c.charging,
            free_bytes: c.free_bytes.map(u),
        }
    }
}

impl From<st::DownloadItem> for m::DownloadItem {
    fn from(d: st::DownloadItem) -> Self {
        m::DownloadItem {
            track_id: d.track_id.0,
            origin: d.origin.into(),
            smart_reason: d.smart_reason,
            status: d.status.into(),
            file_path: d.file_path,
            format: d.format.map(Into::into),
            bitrate_kbps: d.bitrate_kbps,
            bytes_total: d.bytes_total.map(i),
            bytes_done: i(d.bytes_done),
            attempts: d.attempts,
            last_error: d.last_error,
            requested_at: d.requested_at,
            completed_at: d.completed_at,
            last_played_at: d.last_played_at,
        }
    }
}

impl From<st::DownloadRequestOutcome> for m::DownloadRequestOutcome {
    fn from(o: st::DownloadRequestOutcome) -> Self {
        m::DownloadRequestOutcome {
            queued: o.queued,
            already_downloaded: o.already_downloaded,
            needs_mobile_confirmation: o.needs_mobile_confirmation,
        }
    }
}

impl From<st::StorageUsage> for m::StorageUsage {
    fn from(s: st::StorageUsage) -> Self {
        m::StorageUsage {
            manual_bytes: i(s.manual_bytes),
            smart_bytes: i(s.smart_bytes),
            cache_bytes: i(s.cache_bytes),
            limit_bytes: i(s.limit_bytes),
            files: s.files,
            mobile_bytes_this_month: i(s.mobile_bytes_this_month),
        }
    }
}

impl From<st::DownloadEvent> for m::DownloadEvent {
    fn from(e: st::DownloadEvent) -> Self {
        let blank = |kind, track_id: Option<st::SereneId>| m::DownloadEvent {
            kind,
            track_id: track_id.map(|x| x.0),
            bytes_done: None,
            bytes_total: None,
            file_path: None,
            error: None,
            reason: None,
            usage: None,
        };
        use m::DownloadEventKind as K;
        match e {
            st::DownloadEvent::Queued { track_id } => blank(K::Queued, Some(track_id)),
            st::DownloadEvent::Progress {
                track_id,
                bytes_done,
                bytes_total,
            } => m::DownloadEvent {
                bytes_done: Some(i(bytes_done)),
                bytes_total: bytes_total.map(i),
                ..blank(K::Progress, Some(track_id))
            },
            st::DownloadEvent::Done {
                track_id,
                file_path,
            } => m::DownloadEvent {
                file_path: Some(file_path),
                ..blank(K::Done, Some(track_id))
            },
            st::DownloadEvent::Failed { track_id, error } => m::DownloadEvent {
                error: Some(error),
                ..blank(K::Failed, Some(track_id))
            },
            st::DownloadEvent::Removed { track_id } => blank(K::Removed, Some(track_id)),
            st::DownloadEvent::Waiting { reason } => m::DownloadEvent {
                reason: Some(reason),
                ..blank(K::Waiting, None)
            },
            st::DownloadEvent::Storage { usage } => m::DownloadEvent {
                usage: Some(usage.into()),
                ..blank(K::Storage, None)
            },
        }
    }
}

impl From<st::SmartPassReport> for m::SmartPassReport {
    fn from(r: st::SmartPassReport) -> Self {
        m::SmartPassReport {
            wanted: r.wanted,
            queued: r.queued,
            evicted: r.evicted,
            freed_bytes: i(r.freed_bytes),
            blocked_reason: r.blocked_reason,
        }
    }
}

impl From<st::LocalFolder> for m::LocalFolder {
    fn from(f: st::LocalFolder) -> Self {
        m::LocalFolder {
            path: f.path,
            added_at: f.added_at,
            last_scan_at: f.last_scan_at,
            file_count: f.file_count,
        }
    }
}

impl From<st::ScanReport> for m::ScanReport {
    fn from(r: st::ScanReport) -> Self {
        m::ScanReport {
            folders: r.folders,
            files_seen: r.files_seen,
            added: r.added,
            updated: r.updated,
            removed: r.removed,
            errors: r
                .errors
                .into_iter()
                .map(|(path, reason)| m::ScanError { path, reason })
                .collect(),
        }
    }
}

// --- sources --------------------------------------------------------------

impl From<st::RepoInfo> for m::RepoInfo {
    fn from(r: st::RepoInfo) -> Self {
        m::RepoInfo {
            url: r.url,
            name: r.name,
            enabled: r.enabled,
            added_at: r.added_at,
            last_fetched_at: r.last_fetched_at,
        }
    }
}

impl From<st::AvailablePlugin> for m::AvailablePlugin {
    fn from(a: st::AvailablePlugin) -> Self {
        m::AvailablePlugin {
            repo_url: a.repo_url,
            id: a.entry.id,
            name: a.entry.name,
            version: a.entry.version,
            description: a.entry.description,
            kinds: vec(a.entry.kinds),
            icon: a.entry.icon,
            installed_version: a.installed_version,
            update_available: a.update_available,
            changes: a
                .entry
                .changes
                .into_iter()
                .map(|c| m::PluginChange {
                    version: c.version,
                    text: c.text,
                })
                .collect(),
        }
    }
}

impl From<st::SettingValue> for m::SettingValue {
    fn from(v: st::SettingValue) -> Self {
        match v {
            st::SettingValue::Bool(b) => m::SettingValue {
                bool_value: Some(b),
                ..Default::default()
            },
            st::SettingValue::Number(n) => m::SettingValue {
                number_value: Some(n),
                ..Default::default()
            },
            st::SettingValue::Text(t) => m::SettingValue {
                text_value: Some(t),
                ..Default::default()
            },
        }
    }
}

impl TryFrom<m::SettingValue> for st::SettingValue {
    type Error = anyhow::Error;
    fn try_from(v: m::SettingValue) -> anyhow::Result<Self> {
        match (v.bool_value, v.number_value, v.text_value) {
            (Some(b), None, None) => Ok(st::SettingValue::Bool(b)),
            (None, Some(n), None) => Ok(st::SettingValue::Number(n)),
            (None, None, Some(t)) => Ok(st::SettingValue::Text(t)),
            _ => anyhow::bail!(
                "invalid input: a setting value needs exactly one of bool/number/text"
            ),
        }
    }
}

impl From<st::PluginSetting> for m::PluginSettingSpec {
    fn from(s: st::PluginSetting) -> Self {
        m::PluginSettingSpec {
            key: s.key,
            setting_type: s.setting_type.into(),
            label: s.label,
            description: s.description,
            required: s.required,
            default_value: s.default.map(Into::into),
            options: s
                .options
                .unwrap_or_default()
                .into_iter()
                .map(|o| m::SettingOption {
                    value: o.value.into(),
                    label: o.label,
                })
                .collect(),
        }
    }
}

impl From<st::InstalledPlugin> for m::InstalledPlugin {
    fn from(p: st::InstalledPlugin) -> Self {
        let mf = p.manifest;
        m::InstalledPlugin {
            id: mf.id,
            name: mf.name,
            version: mf.version,
            description: mf.description,
            author: mf.author,
            homepage: mf.homepage,
            icon: mf.icon,
            kinds: vec(mf.kinds),
            provides: vec(mf.provides),
            settings: vec(mf.settings),
            repo_url: p.repo_url,
            enabled: p.enabled,
            source_rank: p.source_rank,
            installed_at: p.installed_at,
            updated_at: p.updated_at,
        }
    }
}

impl From<st::SourceHealth> for m::SourceHealth {
    fn from(h: st::SourceHealth) -> Self {
        m::SourceHealth {
            plugin_id: h.plugin_id,
            status: h.status.into(),
            calls: h.calls,
            failures: h.failures,
            timeouts: h.timeouts,
            success_rate: h.success_rate,
            avg_ms: h.avg_ms,
            last_error: h.last_error,
            last_ok_at: h.last_ok_at,
        }
    }
}

impl From<st::PluginLogLine> for m::PluginLogLine {
    fn from(l: st::PluginLogLine) -> Self {
        m::PluginLogLine {
            plugin_id: l.plugin_id,
            at: l.at,
            level: l.level,
            message: l.message,
            data_json: l.data.as_ref().map(json_text),
        }
    }
}

// --- sync -----------------------------------------------------------------

impl From<st::SupabaseConfig> for m::SupabaseConfig {
    fn from(c: st::SupabaseConfig) -> Self {
        m::SupabaseConfig {
            url: c.url,
            anon_key: c.anon_key,
        }
    }
}

impl From<st::AuthSession> for m::AuthSession {
    fn from(s: st::AuthSession) -> Self {
        m::AuthSession {
            user_id: s.user_id,
            email: s.email,
            is_anonymous: s.is_anonymous,
            expires_at: s.expires_at,
        }
    }
}

impl From<st::SyncStatus> for m::SyncStatus {
    fn from(s: st::SyncStatus) -> Self {
        m::SyncStatus {
            phase: s.phase.into(),
            pending_changes: s.pending_changes,
            last_synced_at: s.last_synced_at,
            last_error: s.last_error,
            signed_in_as: s.signed_in_as,
            failed_changes: 0,
            round_running: false,
        }
    }
}

impl From<st::SyncEvent> for m::SyncEvent {
    fn from(e: st::SyncEvent) -> Self {
        use m::SyncEventKind as K;
        let blank = |kind| m::SyncEvent {
            kind,
            status: None,
            tables: Vec::new(),
            rows: None,
            remaining: None,
            session: None,
            label: None,
            fraction: None,
        };
        match e {
            st::SyncEvent::Status { status } => m::SyncEvent {
                status: Some(status.into()),
                ..blank(K::Status)
            },
            st::SyncEvent::RemoteChanges { tables, rows } => m::SyncEvent {
                tables,
                rows: Some(rows),
                ..blank(K::RemoteChanges)
            },
            st::SyncEvent::Uploaded { rows, remaining } => m::SyncEvent {
                rows: Some(rows),
                remaining: Some(remaining),
                ..blank(K::Uploaded)
            },
            st::SyncEvent::SignedIn { session } => m::SyncEvent {
                session: Some(session.into()),
                ..blank(K::SignedIn)
            },
            st::SyncEvent::SignedOut => blank(K::SignedOut),
            st::SyncEvent::Progress { label, fraction } => m::SyncEvent {
                label: Some(label),
                fraction: Some(fraction),
                ..blank(K::Progress)
            },
        }
    }
}

impl From<st::SyncReport> for m::SyncReport {
    fn from(r: st::SyncReport) -> Self {
        m::SyncReport {
            uploaded: r.uploaded,
            downloaded: r.downloaded,
            skipped_older: r.skipped_older,
            tables: r.tables,
            finished_at: r.finished_at,
        }
    }
}

impl From<st::SnapshotInfo> for m::SnapshotInfo {
    fn from(s: st::SnapshotInfo) -> Self {
        m::SnapshotInfo {
            id: s.id,
            created_at: s.created_at,
            size_bytes: i(s.size_bytes),
            kind: s.kind,
            device_name: s.device_name,
        }
    }
}

impl From<st::RestoreReport> for m::RestoreReport {
    fn from(r: st::RestoreReport) -> Self {
        m::RestoreReport {
            tables: r
                .tables
                .into_iter()
                .map(|(table, rows)| m::TableCount { table, rows })
                .collect(),
            plugins_reinstalled: r.plugins_reinstalled,
            plugins_failed: r.plugins_failed,
            finished_at: r.finished_at,
        }
    }
}
