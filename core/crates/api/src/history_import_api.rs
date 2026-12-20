//! Importing a big listening history (Spotify, Google Takeout) in two steps.
//!
//! 1. [`start_history_import`] reads the files a piece at a time (a 50 MB file
//!    is never held whole), leaves out plays under 30 seconds and the same play
//!    logged twice (two accounts open at once), and saves every play by song
//!    name. This takes seconds.
//! 2. A background job then links each different song to a real track, moves
//!    its plays into the history and reports progress
//!    ([`history_import_progress`]). It carries on after a restart
//!    ([`resume_history_import`], also run once the plugins are loaded).

use crate::library_tools_api::{import_event_id, imported_track, parse_time, song_key};
use crate::state::{self, Core};
use futures::StreamExt;
use serde::Deserialize;
use serde::de::{DeserializeSeed, SeqAccess, Visitor};
use serene_types as st;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

/// Plays shorter than this are left out (Spotify counts a stream from 30 s).
const MIN_PLAY_MS: u64 = 30_000;
/// The same song logged twice this close together is one play (two accounts
/// playing at once, or a file imported from both accounts).
const SAME_PLAY_WINDOW_MS: i64 = 60_000;
/// Songs looked up at the same time in the background.
const LINK_CONCURRENCY: usize = 4;
/// Songs taken from the waiting list per round.
const LINK_BATCH: u32 = 32;
/// Plays saved per write.
const SAVE_CHUNK: usize = 5_000;

/// What the fast step of a history import did.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HistoryImportStart {
    /// Files read.
    pub files_read: u32,
    /// Files that could not be read (not a history file, or broken).
    pub files_failed: u32,
    /// Plays saved, to be linked to songs in the background.
    pub plays_saved: u32,
    /// Plays already in your history or already waiting.
    pub already_there: u32,
    /// Plays under 30 seconds, left out.
    pub too_short: u32,
    /// The same play logged twice (for example by two accounts), counted once.
    pub duplicates: u32,
    /// Podcasts, videos and broken rows, left out.
    pub not_music: u32,
    /// Different songs now waiting to be linked.
    pub songs_to_link: u32,
}

/// How the background linking is going.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HistoryImportProgress {
    /// The background job is working now.
    pub running: bool,
    /// Songs still waiting to be looked up.
    pub songs_waiting: u32,
    /// Their plays.
    pub plays_waiting: u32,
    /// Songs linked since the app started.
    pub songs_linked: u32,
    /// Plays added to your history since the app started.
    pub plays_added: u32,
    /// Songs that could not be found (their plays are kept).
    pub songs_not_found: u32,
    /// Plays of those songs.
    pub plays_not_found: u32,
}

// ---------------------------------------------------------------------------
// Reading the files
// ---------------------------------------------------------------------------

#[flutter_rust_bridge::frb(ignore)]
/// One entry of any of the three formats; every other field is ignored.
#[derive(Deserialize, Default)]
#[serde(default)]
struct RawEntry {
    // Spotify, extended (Streaming_History_Audio_*.json).
    ts: Option<String>,
    master_metadata_track_name: Option<String>,
    master_metadata_album_artist_name: Option<String>,
    ms_played: Option<u64>,
    // Spotify, basic (StreamingHistory*.json).
    #[serde(rename = "endTime")]
    end_time: Option<String>,
    #[serde(rename = "trackName")]
    track_name: Option<String>,
    #[serde(rename = "artistName")]
    artist_name: Option<String>,
    #[serde(rename = "msPlayed")]
    ms_played_basic: Option<u64>,
    // Google Takeout (watch-history.json).
    header: Option<String>,
    title: Option<String>,
    subtitles: Option<Vec<RawSubtitle>>,
    time: Option<String>,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Deserialize, Default)]
#[serde(default)]
struct RawSubtitle {
    name: Option<String>,
}

#[flutter_rust_bridge::frb(ignore)]
/// A play read from a file, before it is saved.
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct ReadPlay {
    pub at: i64,
    pub title: String,
    pub artist: String,
    pub ms_played: Option<u64>,
}

#[flutter_rust_bridge::frb(ignore)]
enum Entry {
    Play(ReadPlay),
    NotMusic,
}

fn clean(s: Option<String>) -> Option<String> {
    s.map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
}

fn to_entry(e: RawEntry) -> Entry {
    let (title, artist, at, ms_played) = if e.ts.is_some() {
        (
            clean(e.master_metadata_track_name),
            clean(e.master_metadata_album_artist_name),
            e.ts.as_deref().and_then(|t| parse_time(t.trim())),
            e.ms_played,
        )
    } else if e.track_name.is_some() {
        (
            clean(e.track_name),
            clean(e.artist_name),
            e.end_time.as_deref().and_then(|t| parse_time(t.trim())),
            e.ms_played_basic,
        )
    } else if let Some(header) = e.header {
        if header.trim() != "YouTube Music" {
            return Entry::NotMusic;
        }
        let artist = e
            .subtitles
            .and_then(|s| s.into_iter().next())
            .and_then(|s| s.name)
            .map(|n| n.trim().trim_end_matches(" - Topic").trim().to_string());
        let title =
            clean(e.title).map(|t| t.strip_prefix("Watched ").unwrap_or(&t).trim().to_string());
        (
            title,
            clean(artist),
            e.time.as_deref().and_then(|t| parse_time(t.trim())),
            None,
        )
    } else {
        (None, None, None, None)
    };
    match (title, artist, at) {
        (Some(title), Some(artist), Some(at)) if !title.is_empty() => Entry::Play(ReadPlay {
            at,
            title,
            artist,
            ms_played,
        }),
        _ => Entry::NotMusic,
    }
}

#[flutter_rust_bridge::frb(ignore)]
/// Calls `f` for each entry of a JSON list without holding the list.
struct EachEntry<F>(F);

impl<'de, F: FnMut(RawEntry)> DeserializeSeed<'de> for EachEntry<F> {
    type Value = ();
    fn deserialize<D: serde::Deserializer<'de>>(self, d: D) -> Result<(), D::Error> {
        d.deserialize_seq(self)
    }
}

impl<'de, F: FnMut(RawEntry)> Visitor<'de> for EachEntry<F> {
    type Value = ();
    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str("a list of plays")
    }
    fn visit_seq<A: SeqAccess<'de>>(mut self, mut seq: A) -> Result<(), A::Error> {
        while let Some(e) = seq.next_element::<RawEntry>()? {
            (self.0)(e);
        }
        Ok(())
    }
}

#[flutter_rust_bridge::frb(ignore)]
/// Counts from reading, before saving.
#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct ReadCounts {
    pub too_short: u32,
    pub duplicates: u32,
    pub not_music: u32,
}

/// Reads one history file into `out`, a piece at a time.
pub(crate) fn read_history_file(
    reader: impl std::io::Read,
    out: &mut Vec<ReadPlay>,
    counts: &mut ReadCounts,
) -> st::Result<()> {
    let mut de =
        serde_json::Deserializer::from_reader(std::io::BufReader::with_capacity(1 << 16, reader));
    let mut found = Vec::new();
    let mut not_music = 0;
    EachEntry(|e| match to_entry(e) {
        Entry::Play(p) => found.push(p),
        Entry::NotMusic => not_music += 1,
    })
    .deserialize(&mut de)
    .and_then(|_| de.end())
    .map_err(|_| st::SereneError::InvalidInput("that is not a history file".into()))?;
    counts.not_music += not_music;
    out.extend(found);
    Ok(())
}

/// Leaves out plays under 30 seconds and the same play logged twice within a
/// minute (the longer one is kept). Returns the plays left, oldest first.
pub(crate) fn tidy(mut plays: Vec<ReadPlay>, counts: &mut ReadCounts) -> Vec<ReadPlay> {
    plays.retain(|p| {
        let short = p.ms_played.is_some_and(|ms| ms < MIN_PLAY_MS);
        if short {
            counts.too_short += 1;
        }
        !short
    });
    let mut keyed: Vec<(String, ReadPlay)> = plays
        .into_iter()
        .map(|p| (song_key(&p.title, &p.artist), p))
        .collect();
    keyed.sort_by(|a, b| a.0.cmp(&b.0).then(a.1.at.cmp(&b.1.at)));
    let mut kept: Vec<(String, ReadPlay)> = Vec::with_capacity(keyed.len());
    for (key, p) in keyed {
        if let Some((last_key, last)) = kept.last_mut()
            && *last_key == key
            && p.at - last.at <= SAME_PLAY_WINDOW_MS
        {
            counts.duplicates += 1;
            if p.ms_played.unwrap_or(0) > last.ms_played.unwrap_or(0) {
                *last = p;
            }
            continue;
        }
        kept.push((key, p));
    }
    let mut out: Vec<ReadPlay> = kept.into_iter().map(|(_, p)| p).collect();
    out.sort_by_key(|p| p.at);
    out
}

// ---------------------------------------------------------------------------
// Step 1: save by name
// ---------------------------------------------------------------------------

/// Read listening-history files (Spotify `Streaming_History_Audio_*.json` or
/// `StreamingHistory*.json`, Google Takeout `watch-history.json`; a path may
/// also be a folder, searched with its subfolders) and save every play at
/// once. Pick the files of both your accounts together: the same play logged
/// by both counts once. The songs are then linked in the background; follow
/// it with [`history_import_progress`]. Fails only if no file could be read.
/// Used by: Settings > History > Import, Extras > Import from a file.
pub async fn start_history_import(paths: Vec<String>) -> anyhow::Result<HistoryImportStart> {
    let core = state::core()?;
    let mut result = HistoryImportStart::default();
    let mut counts = ReadCounts::default();
    let mut plays = Vec::new();
    let mut last_error = None;
    for path in &paths {
        let files = match crate::library_tools_api::history_files(path) {
            Ok(f) if !f.is_empty() => f,
            Ok(_) => {
                result.files_failed += 1;
                last_error = Some(anyhow::anyhow!("no history files in that folder"));
                continue;
            }
            Err(e) => {
                result.files_failed += 1;
                last_error = Some(e);
                continue;
            }
        };
        for f in files {
            let read = std::fs::File::open(&f)
                .map_err(anyhow::Error::from)
                .and_then(|file| Ok(read_history_file(file, &mut plays, &mut counts)?));
            match read {
                Ok(()) => result.files_read += 1,
                Err(e) => {
                    result.files_failed += 1;
                    last_error = Some(e);
                }
            }
        }
    }
    if result.files_read == 0 {
        return Err(last_error.unwrap_or_else(|| anyhow::anyhow!("no history files chosen")));
    }
    let plays = tidy(plays, &mut counts);
    result.too_short = counts.too_short;
    result.duplicates = counts.duplicates;
    result.not_music = counts.not_music;

    let lib = core.services.library.clone();
    let pending: Vec<st::PendingPlay> = plays
        .into_iter()
        .map(|p| st::PendingPlay {
            id: import_event_id(p.at, &p.title, &p.artist),
            started_at: p.at,
            title: p.title,
            artist: p.artist,
            ms_played: p.ms_played,
        })
        .collect();
    for chunk in pending.chunks(SAVE_CHUNK) {
        let added = lib.add_pending_plays(chunk).await?;
        result.plays_saved += added;
        result.already_there += chunk.len() as u32 - added;
    }
    result.songs_to_link = lib.pending_counts().await?.songs;
    {
        let mut run = RUN.lock().unwrap_or_else(|e| e.into_inner());
        run.songs_linked = 0;
        run.plays_added = 0;
    }
    spawn_linker(&core);
    Ok(result)
}

// ---------------------------------------------------------------------------
// Step 2: link in the background
// ---------------------------------------------------------------------------

static RUNNING: AtomicBool = AtomicBool::new(false);

#[flutter_rust_bridge::frb(ignore)]
#[derive(Default)]
struct RunCounts {
    songs_linked: u32,
    plays_added: u32,
}

static RUN: Mutex<RunCounts> = Mutex::new(RunCounts {
    songs_linked: 0,
    plays_added: 0,
});

/// How the background linking is going. Cheap: call it every second while
/// a progress line is on screen.
pub async fn history_import_progress() -> anyhow::Result<HistoryImportProgress> {
    let core = state::core()?;
    let c = core.services.library.pending_counts().await?;
    let run = RUN.lock().unwrap_or_else(|e| e.into_inner());
    Ok(HistoryImportProgress {
        running: RUNNING.load(Ordering::SeqCst),
        songs_waiting: c.songs,
        plays_waiting: c.plays,
        songs_linked: run.songs_linked,
        plays_added: run.plays_added,
        songs_not_found: c.unmatched_songs,
        plays_not_found: c.unmatched_plays,
    })
}

/// Carry on linking songs left waiting (after a restart, or when the network
/// came back). Does nothing when nothing waits or it is already running.
pub async fn resume_history_import() -> anyhow::Result<()> {
    let core = state::core()?;
    spawn_linker(&core);
    Ok(())
}

/// Starts the background job unless it is running.
pub(crate) fn spawn_linker(core: &Arc<Core>) {
    if RUNNING.swap(true, Ordering::SeqCst) {
        return;
    }
    let core = core.clone();
    state::runtime().spawn(async move {
        loop {
            if let Err(e) = link_waiting(&core).await {
                tracing::warn!(error = %e, "history import: linking stopped, will retry later");
            }
            RUNNING.store(false, Ordering::SeqCst);
            // Plays saved while the job was finishing are picked up here.
            let more = core
                .services
                .library
                .pending_songs(1)
                .await
                .is_ok_and(|s| !s.is_empty());
            if !more || RUNNING.swap(true, Ordering::SeqCst) {
                break;
            }
        }
    });
}

/// Links waiting songs until none is left. Stops (keeping what waits) when
/// a lookup fails, such as with no network; a song simply not found is marked
/// and skipped.
pub(crate) async fn link_waiting(core: &Core) -> anyhow::Result<()> {
    let lib = core.services.library.clone();
    let matcher = core.services.matcher.clone();
    let device = lib.device_id();
    loop {
        let songs = lib.pending_songs(LINK_BATCH).await?;
        if songs.is_empty() {
            return Ok(());
        }
        let found: Vec<(st::PendingSong, st::Result<Option<st::Track>>)> =
            futures::stream::iter(songs)
                .map(|song| {
                    let matcher = matcher.clone();
                    async move {
                        let item = imported_track(0, song.title.clone(), Some(song.artist.clone()));
                        let hit = matcher.match_imported(&item).await.map(|h| h.map(|h| h.0));
                        (song, hit)
                    }
                })
                .buffered(LINK_CONCURRENCY)
                .collect()
                .await;
        let mut failed = None;
        for (song, hit) in found {
            match hit {
                Ok(Some(track)) => {
                    let plays = lib.pending_plays_for(&song.title, &song.artist).await?;
                    let events: Vec<st::PlayEvent> = plays
                        .iter()
                        .map(|p| play_event(p, &track, &device))
                        .collect();
                    lib.link_pending_song(&song.title, &song.artist, &events)
                        .await?;
                    let mut run = RUN.lock().unwrap_or_else(|e| e.into_inner());
                    run.songs_linked += 1;
                    run.plays_added += events.len() as u32;
                }
                Ok(None) => {
                    lib.mark_pending_unmatched(&song.title, &song.artist)
                        .await?
                }
                Err(e) => failed = Some(e),
            }
        }
        core.changed();
        if let Some(e) = failed {
            return Err(e.into());
        }
    }
}

fn play_event(p: &st::PendingPlay, track: &st::Track, device: &st::DeviceId) -> st::PlayEvent {
    let secs = p
        .ms_played
        .or(track.duration_ms)
        .map(|ms| (ms / 1000) as u32)
        .unwrap_or(180);
    st::PlayEvent {
        id: st::SereneId(p.id.clone()),
        track_id: track.id.clone(),
        device_id: device.clone(),
        started_at: p.started_at,
        seconds_played: secs,
        track_duration_ms: track.duration_ms,
        completed: track
            .duration_ms
            .is_none_or(|d| p.ms_played.is_none_or(|ms| ms * 10 >= d * 9)),
        skipped: false,
        private: false,
        context_type: None,
        context_id: None,
        plugin_id: None,
        tz_offset_min: 0,
    }
}

#[cfg(test)]
mod unit {
    use super::*;

    fn read(json: &str) -> (Vec<ReadPlay>, ReadCounts) {
        let mut out = Vec::new();
        let mut c = ReadCounts::default();
        read_history_file(json.as_bytes(), &mut out, &mut c).unwrap();
        (out, c)
    }

    #[test]
    fn reads_all_three_formats_and_skips_non_music() {
        let (p, c) = read(
            r#"[{"ts":"2026-05-01T12:30:00Z","master_metadata_track_name":"T","master_metadata_album_artist_name":"A","ms_played":200000,"platform":"android","episode_name":null},
                {"ts":"2026-05-01T12:40:00Z","master_metadata_track_name":null,"episode_name":"A podcast","ms_played":900000}]"#,
        );
        assert_eq!(p.len(), 1);
        assert_eq!(
            (p[0].title.as_str(), p[0].artist.as_str(), p[0].ms_played),
            ("T", "A", Some(200_000))
        );
        assert_eq!(c.not_music, 1);
        let (p, _) = read(
            r#"[{"endTime":"2023-05-01 12:30","artistName":"A","trackName":"T","msPlayed":200000}]"#,
        );
        assert_eq!(p.len(), 1);
        let (p, c) = read(
            r#"[{"header":"YouTube Music","title":"Watched T","subtitles":[{"name":"A - Topic"}],"time":"2023-05-01T12:30:00Z"},
                {"header":"YouTube","title":"Watched a video","time":"2023-05-01T12:30:00Z"}]"#,
        );
        assert_eq!((p[0].title.as_str(), p[0].artist.as_str()), ("T", "A"));
        assert_eq!(c.not_music, 1);
    }

    #[test]
    fn a_file_that_is_not_a_list_fails() {
        let mut out = Vec::new();
        let mut c = ReadCounts::default();
        assert!(read_history_file(&b"{\"a\":1}"[..], &mut out, &mut c).is_err());
        assert!(read_history_file(&b"[{\"ts\":\"x\"}"[..], &mut out, &mut c).is_err());
    }

    #[test]
    fn tidy_drops_short_plays_and_merges_the_same_play_from_two_accounts() {
        let p = |at: i64, title: &str, ms: u64| ReadPlay {
            at,
            title: title.into(),
            artist: "A".into(),
            ms_played: Some(ms),
        };
        let mut c = ReadCounts::default();
        let kept = tidy(
            vec![
                p(0, "T", 100_000),
                p(20_000, "t ", 180_000), // the same play from the other account: longer, kept
                p(600_000, "T", 100_000), // ten minutes later: a new play
                p(700_000, "U", 5_000),   // too short
            ],
            &mut c,
        );
        assert_eq!(
            c,
            ReadCounts {
                too_short: 1,
                duplicates: 1,
                not_music: 0
            }
        );
        assert_eq!(
            kept.iter()
                .map(|p| (p.at, p.ms_played.unwrap()))
                .collect::<Vec<_>>(),
            [(20_000, 180_000), (600_000, 100_000)]
        );
    }

    #[test]
    fn a_big_history_is_read_quickly() {
        // About 100,000 plays (around 30 MB, the size of a long Spotify history).
        let mut json = String::from("[");
        for i in 0..100_000 {
            if i > 0 {
                json.push(',');
            }
            json.push_str(&format!(
                r#"{{"ts":"2025-01-01T00:00:00Z","platform":"android","ms_played":{},"conn_country":"ZA","ip_addr":"0.0.0.0","master_metadata_track_name":"Song {}","master_metadata_album_artist_name":"Artist {}","master_metadata_album_album_name":"Album","spotify_track_uri":"spotify:track:abc","episode_name":null,"episode_show_name":null,"spotify_episode_uri":null,"reason_start":"trackdone","reason_end":"trackdone","shuffle":false,"skipped":false,"offline":false,"offline_timestamp":null,"incognito_mode":false}}"#,
                60_000 + i,
                i % 5_000,
                i % 700
            ));
        }
        json.push(']');
        let started = std::time::Instant::now();
        let (plays, _) = read(&json);
        let mut c = ReadCounts::default();
        let kept = tidy(plays, &mut c);
        let took = started.elapsed();
        assert_eq!(kept.len() as u32 + c.duplicates, 100_000);
        eprintln!("read {} MB in {:?}", json.len() / 1_000_000, took);
        assert!(took < std::time::Duration::from_secs(20), "took {took:?}");
    }
}
