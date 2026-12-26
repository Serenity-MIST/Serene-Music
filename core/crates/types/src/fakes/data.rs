//! Sample data with fixed ids, so tests can refer to them as constants.
//!
//! Three invented artists, three albums, twelve songs, two playlists in one
//! folder, likes, saves, follows, pins, two devices and 40 play events over the
//! last 30 days (4 of them private), plus plugin manifests mirroring the real
//! plugins in `plugin-sdk/plugins/` and one fake source plugin `test.source`.

use crate::*;

/// Base time of the sample catalog rows: 2026-11-01T00:00:00Z.
pub const BASE_TIME: UnixMs = 1_793_491_200_000;
/// One day in ms.
pub const DAY_MS: i64 = 86_400_000;
/// One hour in ms.
pub const HOUR_MS: i64 = 3_600_000;

// --- artists ---------------------------------------------------------------
/// "Nova Lights" (electronic, synthpop).
pub const ARTIST_NOVA: &str = "01938a00-0000-7000-8000-00000000a001";
/// "The Quiet Hours" (indie folk).
pub const ARTIST_QUIET: &str = "01938a00-0000-7000-8000-00000000a002";
/// "Sable & June" (soul, r&b).
pub const ARTIST_SABLE: &str = "01938a00-0000-7000-8000-00000000a003";

// --- albums ----------------------------------------------------------------
/// "Neon Tides" by Nova Lights (2025-03-14, tracks 1-5).
pub const ALBUM_NEON: &str = "01938a00-0000-7000-8000-00000000b001";
/// "Slow Light" by The Quiet Hours (2024-09-20, tracks 6-9).
pub const ALBUM_SLOW: &str = "01938a00-0000-7000-8000-00000000b002";
/// "Velvet Weather" EP by Sable & June (2026-11-27, tracks 10-12).
pub const ALBUM_VELVET: &str = "01938a00-0000-7000-8000-00000000b003";

// --- tracks ----------------------------------------------------------------
/// "Neon Tides" (Nova Lights). Has synced lyrics in LRCLIB.
pub const TRACK_01: &str = "01938a00-0000-7000-8000-00000000c001";
/// "Afterglow Avenue" (Nova Lights). Has plain lyrics only.
pub const TRACK_02: &str = "01938a00-0000-7000-8000-00000000c002";
/// "Static Hearts" (Nova Lights).
pub const TRACK_03: &str = "01938a00-0000-7000-8000-00000000c003";
/// "Midnight Arcade" (Nova Lights). Explicit.
pub const TRACK_04: &str = "01938a00-0000-7000-8000-00000000c004";
/// "Paper Satellites" (Nova Lights). Instrumental.
pub const TRACK_05: &str = "01938a00-0000-7000-8000-00000000c005";
/// "Lanterns" (The Quiet Hours).
pub const TRACK_06: &str = "01938a00-0000-7000-8000-00000000c006";
/// "Winter Orchard" (The Quiet Hours).
pub const TRACK_07: &str = "01938a00-0000-7000-8000-00000000c007";
/// "The Long Way Home" (The Quiet Hours).
pub const TRACK_08: &str = "01938a00-0000-7000-8000-00000000c008";
/// "Slow Light" (The Quiet Hours).
pub const TRACK_09: &str = "01938a00-0000-7000-8000-00000000c009";
/// "Velvet Weather" (Sable & June).
pub const TRACK_10: &str = "01938a00-0000-7000-8000-00000000c010";
/// "Honey & Smoke" (Sable & June feat. Nova Lights).
pub const TRACK_11: &str = "01938a00-0000-7000-8000-00000000c011";
/// "Golden Hour Blues" (Sable & June).
pub const TRACK_12: &str = "01938a00-0000-7000-8000-00000000c012";
/// All twelve track ids in album order.
pub const TRACKS: [&str; 12] = [
    TRACK_01, TRACK_02, TRACK_03, TRACK_04, TRACK_05, TRACK_06, TRACK_07, TRACK_08, TRACK_09,
    TRACK_10, TRACK_11, TRACK_12,
];

// --- library ---------------------------------------------------------------
/// Folder "Moods" holding both playlists.
pub const FOLDER_MOODS: &str = "01938a00-0000-7000-8000-00000000e001";
/// Playlist "Late Night Drives" (5 songs, pinned).
pub const PLAYLIST_LATE_NIGHT: &str = "01938a00-0000-7000-8000-00000000d001";
/// Playlist "Sunday Morning" (4 songs).
pub const PLAYLIST_SUNDAY: &str = "01938a00-0000-7000-8000-00000000d002";
/// Songs of "Late Night Drives", in order.
pub const LATE_NIGHT_TRACKS: [&str; 5] = [TRACK_01, TRACK_04, TRACK_10, TRACK_11, TRACK_06];
/// Songs of "Sunday Morning", in order.
pub const SUNDAY_TRACKS: [&str; 4] = [TRACK_07, TRACK_09, TRACK_12, TRACK_02];
/// Liked songs (newest like first).
pub const LIKED_TRACKS: [&str; 5] = [TRACK_11, TRACK_10, TRACK_06, TRACK_04, TRACK_01];
/// Saved albums.
pub const SAVED_ALBUMS: [&str; 2] = [ALBUM_NEON, ALBUM_VELVET];
/// Followed artists.
pub const FOLLOWED_ARTISTS: [&str; 2] = [ARTIST_NOVA, ARTIST_SABLE];

// --- devices ---------------------------------------------------------------
/// Device "Phone" (android). The sample bundle runs as this device.
pub const DEVICE_PHONE: &str = "01938a00-0000-7000-8000-0000000de001";
/// Device "PC" (windows).
pub const DEVICE_PC: &str = "01938a00-0000-7000-8000-0000000de002";
/// UTC offset of the sample play events (minutes).
pub const SAMPLE_TZ_OFFSET_MIN: i32 = 120;
/// Number of sample play events.
pub const PLAY_EVENT_COUNT: usize = 40;
/// Number of private sample play events (never counted).
pub const PRIVATE_PLAY_EVENT_COUNT: usize = 4;
/// Plays per track index (0-based, album order) in the sample history,
/// private ones included. Track 1 is the most played.
pub const PLAY_WEIGHTS: [usize; 12] = [7, 3, 2, 5, 2, 4, 3, 2, 2, 5, 3, 2];

// --- plugins ---------------------------------------------------------------
/// Mirrors `plugin-sdk/plugins/musicbrainz`.
pub const PLUGIN_MUSICBRAINZ: &str = "serene.musicbrainz";
/// Mirrors `plugin-sdk/plugins/deezer`.
pub const PLUGIN_DEEZER: &str = "serene.deezer";
/// Mirrors `plugin-sdk/plugins/lrclib`.
pub const PLUGIN_LRCLIB: &str = "serene.lrclib";
/// Mirrors `plugin-sdk/plugins/spotify-import`.
pub const PLUGIN_SPOTIFY_IMPORT: &str = "serene.spotify-import";
/// A fake audio source: kinds [source], provides [search, resolveStream, related].
pub const PLUGIN_TEST_SOURCE: &str = "test.source";
/// URL of the sample repo (served by the fake source manager, no network).
pub const SAMPLE_REPO_URL: &str = "https://example.com/serene/repo.json";
/// A playlist link the fake Spotify importer understands.
pub const SAMPLE_IMPORT_URL: &str = "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M";
/// Folder of the fake local music files (see `FakeLocalFiles`).
pub const SAMPLE_LOCAL_FOLDER: &str = "/storage/emulated/0/Music";

/// Short helper: a [`SereneId`] from a constant.
pub fn sid(s: &str) -> SereneId {
    SereneId::from(s)
}

fn credit(id: &str, name: &str, featured: bool) -> ArtistCredit {
    ArtistCredit {
        artist_id: sid(id),
        name: name.to_string(),
        featured,
    }
}

/// The three sample artists.
pub fn sample_artists() -> Vec<Artist> {
    let a =
        |id: &str, name: &str, sort: &str, mbid: &str, slug: &str, genres: &[&str], bio: &str| {
            Artist {
                id: sid(id),
                name: name.into(),
                sort_name: Some(sort.into()),
                mbid: Some(mbid.into()),
                artwork_url: Some(format!("https://example.com/art/artist-{slug}.jpg")),
                genres: genres.iter().map(|g| g.to_string()).collect(),
                bio: Some(bio.into()),
                created_at: BASE_TIME,
                updated_at: BASE_TIME,
            }
        };
    vec![
        a(
            ARTIST_NOVA,
            "Nova Lights",
            "Nova Lights",
            "6b1d2f8e-1a2b-4c3d-8e4f-00000000a001",
            "nova-lights",
            &["electronic", "synthpop"],
            "Glittering synthpop duo from Rotterdam.",
        ),
        a(
            ARTIST_QUIET,
            "The Quiet Hours",
            "Quiet Hours, The",
            "6b1d2f8e-1a2b-4c3d-8e4f-00000000a002",
            "the-quiet-hours",
            &["indie folk"],
            "Four-piece folk band recording in a converted chapel.",
        ),
        a(
            ARTIST_SABLE,
            "Sable & June",
            "Sable & June",
            "6b1d2f8e-1a2b-4c3d-8e4f-00000000a003",
            "sable-and-june",
            &["soul", "r&b"],
            "Soul duo with a taste for late-night grooves.",
        ),
    ]
}

/// The three sample albums.
pub fn sample_albums() -> Vec<Album> {
    vec![
        Album {
            id: sid(ALBUM_NEON),
            title: "Neon Tides".into(),
            artists: vec![credit(ARTIST_NOVA, "Nova Lights", false)],
            artist_display: "Nova Lights".into(),
            album_type: Some(AlbumType::Album),
            release_date: Some("2025-03-14".into()),
            upc: Some("0196922000011".into()),
            mbid: Some("7c2e3f9a-2b3c-4d4e-9f50-00000000b001".into()),
            label: Some("Glasshouse Records".into()),
            artwork_url: Some("https://example.com/art/neon-tides.jpg".into()),
            track_count: Some(5),
            genres: vec!["electronic".into(), "synthpop".into()],
            created_at: BASE_TIME,
            updated_at: BASE_TIME,
        },
        Album {
            id: sid(ALBUM_SLOW),
            title: "Slow Light".into(),
            artists: vec![credit(ARTIST_QUIET, "The Quiet Hours", false)],
            artist_display: "The Quiet Hours".into(),
            album_type: Some(AlbumType::Album),
            release_date: Some("2024-09-20".into()),
            upc: Some("0196922000028".into()),
            mbid: Some("7c2e3f9a-2b3c-4d4e-9f50-00000000b002".into()),
            label: Some("Hollow Pine".into()),
            artwork_url: Some("https://example.com/art/slow-light.jpg".into()),
            track_count: Some(4),
            genres: vec!["indie folk".into()],
            created_at: BASE_TIME,
            updated_at: BASE_TIME,
        },
        Album {
            id: sid(ALBUM_VELVET),
            title: "Velvet Weather".into(),
            artists: vec![credit(ARTIST_SABLE, "Sable & June", false)],
            artist_display: "Sable & June".into(),
            album_type: Some(AlbumType::Ep),
            release_date: Some("2026-11-27".into()),
            upc: Some("0196922000035".into()),
            mbid: Some("7c2e3f9a-2b3c-4d4e-9f50-00000000b003".into()),
            label: Some("Moonroom".into()),
            artwork_url: Some("https://example.com/art/velvet-weather.jpg".into()),
            track_count: Some(3),
            genres: vec!["soul".into(), "r&b".into()],
            created_at: BASE_TIME,
            updated_at: BASE_TIME,
        },
    ]
}

/// The twelve sample songs, in album order (same order as [`TRACKS`]).
pub fn sample_tracks() -> Vec<Track> {
    // (title, duration_ms, album index, track number, explicit, bpm)
    let rows: [(&str, u64, usize, u32, bool, u32); 12] = [
        ("Neon Tides", 222_000, 0, 1, false, 118),
        ("Afterglow Avenue", 245_000, 0, 2, false, 122),
        ("Static Hearts", 198_000, 0, 3, false, 128),
        ("Midnight Arcade", 271_000, 0, 4, true, 110),
        ("Paper Satellites", 236_000, 0, 5, false, 96),
        ("Lanterns", 252_000, 1, 1, false, 84),
        ("Winter Orchard", 227_000, 1, 2, false, 90),
        ("The Long Way Home", 303_000, 1, 3, false, 76),
        ("Slow Light", 280_000, 1, 4, false, 70),
        ("Velvet Weather", 213_000, 2, 1, false, 92),
        ("Honey & Smoke", 239_000, 2, 2, false, 98),
        ("Golden Hour Blues", 260_000, 2, 3, false, 88),
    ];
    let albums = sample_albums();
    let isrc_prefix = ["QZNV125", "QZQH124", "QZSJ126"];
    rows.iter()
        .enumerate()
        .map(|(i, (title, dur, ai, no, explicit, bpm))| {
            let album = &albums[*ai];
            let mut artists = album.artists.clone();
            let mut credits = vec![Credit {
                name: album.artist_display.clone(),
                role: "performer".into(),
                detail: None,
                mbid: None,
            }];
            if i == 10 {
                artists.push(credit(ARTIST_NOVA, "Nova Lights", true));
                credits.push(Credit {
                    name: "Nova Lights".into(),
                    role: "featured".into(),
                    detail: None,
                    mbid: None,
                });
            }
            credits.push(Credit {
                name: "Ines Varga".into(),
                role: "producer".into(),
                detail: None,
                mbid: None,
            });
            let artist_display = if i == 10 {
                "Sable & June feat. Nova Lights".to_string()
            } else {
                album.artist_display.clone()
            };
            Track {
                id: sid(TRACKS[i]),
                title: title.to_string(),
                artists,
                artist_display,
                album_id: Some(album.id.clone()),
                album_title: Some(album.title.clone()),
                duration_ms: Some(*dur),
                isrc: Some(format!("{}{:05}", isrc_prefix[*ai], i + 1)),
                mbid: Some(format!("9d4f5a6b-3c4d-4e5f-a061-{:012}", 0xc000 + i + 1)),
                track_number: Some(*no),
                disc_number: Some(1),
                explicit: Some(*explicit),
                release_date: album.release_date.clone(),
                bpm: Some(*bpm),
                genres: album.genres.clone(),
                credits,
                artwork_url: album.artwork_url.clone(),
                loudness_lufs: Some(-9.5 - i as f32 * 0.25),
                is_local: false,
                created_at: BASE_TIME,
                updated_at: BASE_TIME,
            }
        })
        .collect()
}

/// The sample folder "Moods".
pub fn sample_folders() -> Vec<Folder> {
    vec![Folder {
        id: sid(FOLDER_MOODS),
        parent_id: None,
        name: "Moods".into(),
        position: "V".into(),
        created_at: BASE_TIME,
        updated_at: BASE_TIME,
    }]
}

/// The two sample playlists (counts and durations filled in).
pub fn sample_playlists() -> Vec<Playlist> {
    let tracks = sample_tracks();
    let total = |ids: &[&str]| -> u64 {
        ids.iter()
            .filter_map(|id| tracks.iter().find(|t| t.id.as_str() == *id))
            .filter_map(|t| t.duration_ms)
            .sum()
    };
    vec![
        Playlist {
            id: sid(PLAYLIST_LATE_NIGHT),
            folder_id: Some(sid(FOLDER_MOODS)),
            name: "Late Night Drives".into(),
            description: Some("Neon, rain and empty roads.".into()),
            cover_url: None,
            position: "V".into(),
            track_count: LATE_NIGHT_TRACKS.len() as u32,
            total_duration_ms: total(&LATE_NIGHT_TRACKS),
            import_source_url: None,
            created_at: BASE_TIME,
            updated_at: BASE_TIME + DAY_MS,
        },
        Playlist {
            id: sid(PLAYLIST_SUNDAY),
            folder_id: Some(sid(FOLDER_MOODS)),
            name: "Sunday Morning".into(),
            description: None,
            cover_url: None,
            position: "k".into(),
            track_count: SUNDAY_TRACKS.len() as u32,
            total_duration_ms: total(&SUNDAY_TRACKS),
            import_source_url: None,
            created_at: BASE_TIME,
            updated_at: BASE_TIME + 2 * DAY_MS,
        },
    ]
}

/// Playlist items as `(item_id, playlist_id, track_id, position, added_at)`.
pub fn sample_playlist_items() -> Vec<(String, String, String, String, UnixMs)> {
    let mut out = Vec::new();
    let mut n = 1;
    for (pl, ids) in [
        (PLAYLIST_LATE_NIGHT, &LATE_NIGHT_TRACKS[..]),
        (PLAYLIST_SUNDAY, &SUNDAY_TRACKS[..]),
    ] {
        let keys = super::util::keys_between(None, None, ids.len());
        for (i, t) in ids.iter().enumerate() {
            out.push((
                format!("01938a00-0000-7000-8000-00000000f{n:03}"),
                pl.to_string(),
                t.to_string(),
                keys[i].clone(),
                BASE_TIME + i as i64 * HOUR_MS,
            ));
            n += 1;
        }
    }
    out
}

/// The two sample devices.
pub fn sample_devices() -> Vec<Device> {
    vec![
        Device {
            id: DeviceId(DEVICE_PHONE.into()),
            name: "Phone".into(),
            platform: Platform::Android,
            first_seen_at: BASE_TIME,
            last_seen_at: BASE_TIME,
        },
        Device {
            id: DeviceId(DEVICE_PC.into()),
            name: "PC".into(),
            platform: Platform::Windows,
            first_seen_at: BASE_TIME,
            last_seen_at: BASE_TIME,
        },
    ]
}

/// 40 play events spread over the last 30 days relative to `now`
/// (oldest first), on "Phone" and "PC". Events 9, 19, 29 and 39 are private;
/// every 8th is a skip. Ids are fixed; times move with `now`.
pub fn sample_play_events_at(now: UnixMs) -> Vec<PlayEvent> {
    let tracks = sample_tracks();
    // Interleave the weights so plays spread out over time.
    let mut order = Vec::new();
    for round in 0..*PLAY_WEIGHTS.iter().max().unwrap_or(&0) {
        for (t, w) in PLAY_WEIGHTS.iter().enumerate() {
            if *w > round {
                order.push(t);
            }
        }
    }
    let n = order.len();
    let mut events: Vec<PlayEvent> = order
        .iter()
        .enumerate()
        .map(|(i, &t)| {
            let track = &tracks[t];
            let days_ago = ((n - 1 - i) * 29 / (n - 1)) as i64;
            let started_at = now - days_ago * DAY_MS - ((i as i64 * 5) % 12 + 1) * HOUR_MS;
            let skipped = i % 8 == 7;
            let dur = track.duration_ms.unwrap_or(200_000);
            let (context_type, context_id) = match i % 4 {
                0 => (
                    Some(ContextType::Album),
                    track.album_id.as_ref().map(|a| a.0.clone()),
                ),
                1 if LATE_NIGHT_TRACKS.contains(&TRACKS[t]) => (
                    Some(ContextType::Playlist),
                    Some(PLAYLIST_LATE_NIGHT.to_string()),
                ),
                2 if LIKED_TRACKS.contains(&TRACKS[t]) => (Some(ContextType::Liked), None),
                2 => (Some(ContextType::Search), None),
                _ => (None, None),
            };
            PlayEvent {
                id: sid(&format!("01938a00-0000-7000-8001-{i:012}")),
                track_id: track.id.clone(),
                device_id: DeviceId(if i % 3 == 0 { DEVICE_PC } else { DEVICE_PHONE }.into()),
                started_at,
                seconds_played: if skipped { 15 } else { (dur / 1000) as u32 },
                track_duration_ms: Some(dur),
                completed: !skipped,
                skipped,
                private: i % 10 == 9,
                context_type,
                context_id,
                plugin_id: Some(PLUGIN_TEST_SOURCE.into()),
                tz_offset_min: SAMPLE_TZ_OFFSET_MIN,
            }
        })
        .collect();
    events.sort_by_key(|e| e.started_at);
    events
}

/// [`sample_play_events_at`] relative to now.
pub fn sample_play_events() -> Vec<PlayEvent> {
    sample_play_events_at(now_ms())
}

/// LRC lyrics of "Neon Tides" ([`TRACK_01`]), with metadata tags, a
/// multi-tag line and mixed fraction lengths.
pub const NEON_TIDES_LRC: &str = "[ar:Nova Lights]
[ti:Neon Tides]
[al:Neon Tides]
[by:serene-fakes]
[00:12.00]City lights are pulling at the shoreline
[00:17.50]Every window hums a different song
[00:23.250]We ride the static where the signal's thin
[00:29.10]
[00:30.00][01:10.00]Neon tides, carry me home
[00:36.40]Under the glow we're never alone
[01:16.00]Neon tides
";

/// Number of timed lines in [`NEON_TIDES_LRC`] (the double-tag line counts twice).
pub const NEON_TIDES_LINES: usize = 8;

/// Plain lyrics of "Afterglow Avenue" ([`TRACK_02`]).
pub const AFTERGLOW_PLAIN: &str =
    "Down the afterglow avenue\nPast the shops that never close\nI keep a light on just for you\n";

fn manifest(json: &str) -> PluginManifest {
    serde_json::from_str(json).expect("sample manifest parses")
}

/// MusicBrainz manifest (copy of the real one).
pub fn manifest_musicbrainz() -> PluginManifest {
    manifest(
        r#"{
  "sdk": 1, "id": "serene.musicbrainz", "name": "MusicBrainz", "version": "0.1.0",
  "description": "Open music encyclopedia. The catalog's backbone: MusicBrainz IDs, ISRCs, release dates, credits and cover art from the Cover Art Archive.",
  "author": "Serene", "homepage": "https://musicbrainz.org",
  "kinds": ["metadata"],
  "provides": ["search", "getTrack", "getAlbum", "getArtist", "newReleases"],
  "fields": ["title", "artists", "album", "artwork", "releaseDate", "duration", "isrc", "mbid", "credits", "genres", "label", "trackNumber"],
  "domains": ["musicbrainz.org"],
  "rateLimit": { "requests": 1, "perSeconds": 1.1 },
  "timeoutMs": 30000
}"#,
    )
}

/// Deezer manifest (copy of the real one).
pub fn manifest_deezer() -> PluginManifest {
    manifest(
        r#"{
  "sdk": 1, "id": "serene.deezer", "name": "Deezer", "version": "0.1.0",
  "description": "Deezer's public catalog API: ISRC and UPC lookups, large covers, BPM, contributors, related artists and new releases. No key needed.",
  "author": "Serene", "homepage": "https://developers.deezer.com/api",
  "kinds": ["metadata"],
  "provides": ["search", "getTrack", "getAlbum", "getArtist", "getPlaylist", "related", "newReleases"],
  "fields": ["title", "artists", "album", "artwork", "releaseDate", "duration", "isrc", "upc", "genres", "label", "trackNumber", "explicit", "similarArtists", "bpm"],
  "domains": ["api.deezer.com"],
  "rateLimit": { "requests": 45, "perSeconds": 5 },
  "timeoutMs": 20000
}"#,
    )
}

/// LRCLIB manifest (copy of the real one).
pub fn manifest_lrclib() -> PluginManifest {
    manifest(
        r#"{
  "sdk": 1, "id": "serene.lrclib", "name": "LRCLIB", "version": "0.1.0",
  "description": "Free, open synced lyrics database. Returns LRC with timestamps when available, plain lyrics otherwise.",
  "author": "Serene", "homepage": "https://lrclib.net",
  "kinds": ["metadata"], "provides": ["getLyrics"], "fields": ["lyrics"],
  "domains": ["lrclib.net"],
  "rateLimit": { "requests": 5, "perSeconds": 1 },
  "timeoutMs": 20000
}"#,
    )
}

/// Spotify import manifest (copy of the real one).
pub fn manifest_spotify_import() -> PluginManifest {
    manifest(
        r#"{
  "sdk": 1, "id": "serene.spotify-import", "name": "Spotify import", "version": "0.1.0",
  "description": "Imports public Spotify playlists and albums.",
  "author": "Serene", "homepage": "https://developer.spotify.com/documentation/web-api",
  "kinds": ["importer"], "provides": ["importPlaylist"],
  "importUrlPatterns": [
    "^https?://open\\.spotify\\.com/(intl-[a-z-]+/)?(embed/)?(playlist|album)/[A-Za-z0-9]{22}",
    "^spotify:(playlist|album):[A-Za-z0-9]{22}$"
  ],
  "domains": ["open.spotify.com", "api.spotify.com", "accounts.spotify.com"],
  "rateLimit": { "requests": 10, "perSeconds": 1 },
  "timeoutMs": 60000,
  "settings": [
    { "key": "clientId", "type": "string", "label": "Client ID" },
    { "key": "clientSecret", "type": "secret", "label": "Client secret" }
  ]
}"#,
    )
}

/// The fake audio source `test.source`: kinds [source], provides
/// [search, resolveStream, related]. Streams come from `stream.example.com`
/// and expire after one hour. Has a `quality` select setting.
pub fn manifest_test_source() -> PluginManifest {
    manifest(
        r#"{
  "sdk": 1, "id": "test.source", "name": "Test Source", "version": "1.0.0",
  "description": "Fake audio source for tests. Returns https://stream.example.com URLs that expire after one hour.",
  "author": "Serene tests",
  "kinds": ["source"], "provides": ["search", "resolveStream", "related"],
  "domains": ["stream.example.com", "*.example.com"],
  "rateLimit": { "requests": 10, "perSeconds": 1 },
  "timeoutMs": 10000,
  "settings": [
    { "key": "region", "type": "select", "label": "Region", "default": "eu",
      "options": [ { "value": "eu", "label": "Europe" }, { "value": "us", "label": "United States" } ] },
    { "key": "apiKey", "type": "secret", "label": "API key" }
  ]
}"#,
    )
}

/// Every sample manifest: musicbrainz, deezer, lrclib, spotify-import, test.source.
pub fn sample_manifests() -> Vec<PluginManifest> {
    vec![
        manifest_musicbrainz(),
        manifest_deezer(),
        manifest_lrclib(),
        manifest_spotify_import(),
        manifest_test_source(),
    ]
}

/// The sample repo index at [`SAMPLE_REPO_URL`], listing every sample plugin.
/// Hashes are made up (fakes don't check them).
pub fn sample_repo_index() -> RepoIndex {
    RepoIndex {
        schema_version: 1,
        name: "Serene sample repo".into(),
        description: Some("Sample plugins for tests.".into()),
        homepage: Some("https://example.com/serene".into()),
        plugins: sample_manifests()
            .into_iter()
            .map(|m| {
                let folder = m.id.rsplit('.').next().unwrap_or(&m.id).to_string();
                let h = |p: &str| {
                    format!(
                        "{:016x}",
                        super::util::fnv1a(format!("{}/{p}", m.id).as_bytes())
                    )
                    .repeat(4)
                };
                RepoEntry {
                    id: m.id.clone(),
                    name: m.name.clone(),
                    version: m.version.clone(),
                    description: m.description.clone(),
                    kinds: m.kinds.clone(),
                    path: folder,
                    files: vec![
                        RepoFile {
                            path: "manifest.json".into(),
                            sha256: h("manifest.json"),
                            size: 700,
                        },
                        RepoFile {
                            path: "plugin.js".into(),
                            sha256: h("plugin.js"),
                            size: 4000,
                        },
                    ],
                    min_core_version: None,
                    icon: None,
                    changes: Vec::new(),
                }
            })
            .collect(),
    }
}

/// Default metadata provider order: the ids `0001_initial.sql` seeds into
/// `catalog.provider_priority`.
pub const DEFAULT_PROVIDER_ORDER: [&str; 8] = [
    "serene.musicbrainz",
    "serene.deezer",
    "serene.itunes",
    "serene.lrclib",
    "serene.lastfm",
    "serene.listenbrainz",
    "serene.spotify",
    "serene.ytmusic",
];
