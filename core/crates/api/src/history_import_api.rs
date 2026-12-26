//! Importing a big listening history (Spotify, Google Takeout).
//!
//! [`start_history_import`] reads the files a piece at a time (a 50 MB file
//! is never held whole) and leaves out plays under 30 seconds and the same
//! play logged twice (two accounts playing at once). Then, file by file, every
//! play goes into the history at once: each different song gets a name-only
//! track the first time it is seen (or a song already in the library with that
//! title and artist), and repeats and later files reuse it. So stats include
//! the whole history within seconds.
//!
//! A background job then looks each waiting song up once and merges its
//! name-only track into the real one, so every play of it follows. It carries
//! on after a restart ([`resume_history_import`], also run once the plugins
//! are loaded). [`history_import_progress`] shows each file's progress.
//!
//! A play's id comes from its time, title and artist, so importing a file
//! again, or two files holding the same plays, never counts a play twice.

use crate::library_tools_api::{import_event_id, imported_track, parse_time, song_key};
use crate::state::{self, Core};
use futures::StreamExt;
use serde::Deserialize;
use serde::de::{DeserializeSeed, SeqAccess, Visitor};
use serene_types as st;
use serene_types::traits::LibraryStore;
use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

/// Plays shorter than this are left out (Spotify counts a stream from 30 s).
const MIN_PLAY_MS: u64 = 30_000;
/// The same song logged twice this close together is one play (two accounts
/// playing at once, or a file imported from both accounts).
const SAME_PLAY_WINDOW_MS: i64 = 60_000;
/// Songs looked up at the same time in the background. Only names are searched
/// (nothing plays), so many go at once; MusicBrainz keeps its own budget and a
/// host that fails is skipped for a while.
const LINK_CONCURRENCY: usize = 32;
/// Lookups one source runs at the same time during an import.
const PER_SOURCE: usize = 4;
/// Songs taken from the waiting list per round.
const LINK_BATCH: u32 = 256;
/// Plays 1.0.1 left waiting, moved over per round.
const LEGACY_BATCH: u32 = 500;

/// What a history import did. Every play is in your history when this returns.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HistoryImportStart {
    /// Files read.
    pub files_read: u32,
    /// Files that could not be read (not a history file, or broken).
    pub files_failed: u32,
    /// Plays added to your history (they count in stats now).
    pub plays_saved: u32,
    /// Plays already in your history, not added again.
    pub already_there: u32,
    /// Plays under 30 seconds, left out.
    pub too_short: u32,
    /// The same play logged twice (for example by two accounts), counted once.
    pub duplicates: u32,
    /// Podcasts, videos and broken rows, left out.
    pub not_music: u32,
    /// Different songs new to Serene, now being looked up in the background.
    pub songs_to_link: u32,
}

/// One imported file and how far its songs are.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HistoryImportFile {
    pub name: String,
    /// Plays added from it.
    pub plays: u32,
    /// Different songs in it.
    pub songs: u32,
    /// Songs found (linked to a real song).
    pub songs_found: u32,
    /// Songs looked up and not found (their plays still count).
    pub songs_not_found: u32,
}

/// How the background lookups are going.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct HistoryImportProgress {
    /// The background job is working now.
    pub running: bool,
    /// Songs still waiting to be looked up, over every file.
    pub songs_waiting: u32,
    /// Every imported file, newest first.
    pub files: Vec<HistoryImportFile>,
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
    /// Which file it came from (index into the files read).
    pub file: usize,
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
            file: 0,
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
    file: usize,
    out: &mut Vec<ReadPlay>,
    counts: &mut ReadCounts,
) -> st::Result<()> {
    let mut de =
        serde_json::Deserializer::from_reader(std::io::BufReader::with_capacity(1 << 16, reader));
    let mut found = Vec::new();
    let mut not_music = 0;
    EachEntry(|e| match to_entry(e) {
        Entry::Play(p) => found.push(ReadPlay { file, ..p }),
        Entry::NotMusic => not_music += 1,
    })
    .deserialize(&mut de)
    .and_then(|_| de.end())
    .map_err(|_| st::SereneError::InvalidInput("that is not a history file".into()))?;
    counts.not_music += not_music;
    out.extend(found);
    Ok(())
}

/// The history files inside a zip (Spotify's own download as it comes), read
/// without unpacking it. Returns the files read and the damaged ones.
pub(crate) fn read_history_zip(
    path: &str,
    names: &mut Vec<String>,
    plays: &mut Vec<ReadPlay>,
    counts: &mut ReadCounts,
) -> anyhow::Result<(u32, u32)> {
    let mut zip = zip::ZipArchive::new(std::fs::File::open(path)?).map_err(|e| {
        tracing::warn!(error = %e, "history zip: it does not open");
        anyhow::anyhow!("This is not a zip file, or it is damaged. Download it again.")
    })?;
    let mut inside: Vec<String> = zip
        .file_names()
        .filter(|n| crate::library_tools_api::is_history_name(n))
        .map(Into::into)
        .collect();
    if inside.is_empty() {
        anyhow::bail!("There is no listening history in this zip.");
    }
    inside.sort();
    let (mut read, mut damaged) = (0, 0);
    for name in inside {
        // Kept apart, so a file that breaks off half-way adds nothing.
        let (mut its_plays, mut its_counts) = (Vec::new(), ReadCounts::default());
        let done = zip
            .by_name(&name)
            .map_err(anyhow::Error::from)
            .and_then(|f| {
                Ok(read_history_file(
                    f,
                    names.len(),
                    &mut its_plays,
                    &mut its_counts,
                )?)
            });
        if let Err(e) = done {
            tracing::warn!(error = %e, "history zip: a file is damaged");
            damaged += 1;
            continue;
        }
        read += 1;
        names.push(name.rsplit('/').next().unwrap_or(&name).to_string());
        plays.append(&mut its_plays);
        counts.not_music += its_counts.not_music;
    }
    tracing::info!(read, damaged, plays = plays.len(), "history zip read");
    if read == 0 {
        anyhow::bail!("The files in this zip are damaged. Download it again.");
    }
    Ok((read, damaged))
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
// Saving: every play at once, file by file
// ---------------------------------------------------------------------------

/// Read listening-history files (Spotify `Streaming_History_Audio_*.json` or
/// `StreamingHistory*.json`, Google Takeout `watch-history.json`; a path may
/// also be the zip they came in, or a folder, searched with its subfolders) and add every play to your
/// history at once, file by file. Pick the files of both your accounts
/// together: the same play logged by both counts once. Songs new to Serene
/// are then looked up in the background; follow it with
/// [`history_import_progress`]. Fails only if no file could be read.
/// Used by: Settings > History > Import, Extras > Import from a file.
pub async fn start_history_import(paths: Vec<String>) -> anyhow::Result<HistoryImportStart> {
    let core = state::core()?;
    let mut result = HistoryImportStart::default();
    let mut counts = ReadCounts::default();
    let mut plays = Vec::new();
    let mut names: Vec<String> = Vec::new();
    let mut last_error = None;
    for path in &paths {
        if path.to_lowercase().ends_with(".zip") {
            match read_history_zip(path, &mut names, &mut plays, &mut counts) {
                Ok((read, damaged)) => {
                    result.files_read += read;
                    result.files_failed += damaged;
                }
                Err(e) => {
                    result.files_failed += 1;
                    last_error = Some(e);
                }
            }
            continue;
        }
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
            let index = names.len();
            let read = std::fs::File::open(&f)
                .map_err(anyhow::Error::from)
                .and_then(|file| Ok(read_history_file(file, index, &mut plays, &mut counts)?));
            match read {
                Ok(()) => {
                    result.files_read += 1;
                    names.push(
                        f.file_name()
                            .map(|n| n.to_string_lossy().into_owned())
                            .unwrap_or_else(|| "History file".into()),
                    );
                }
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

    let mut by_file: Vec<Vec<ReadPlay>> = vec![Vec::new(); names.len()];
    for p in plays {
        by_file[p.file].push(p);
    }
    for (name, plays) in names.iter().zip(by_file) {
        let saved = save_plays(&core, name, plays).await?;
        result.plays_saved += saved.added;
        result.already_there += saved.already_there;
        result.songs_to_link += saved.new_songs;
        core.changed();
        crate::changes_api::plays_imported(&core);
        crate::changes_api::schedule_mix_rebuild(&core, false);
    }
    spawn_linker(&core);
    Ok(result)
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Default)]
struct Saved {
    added: u32,
    already_there: u32,
    new_songs: u32,
}

/// Id of the name-only track of a song, the same on every phone.
pub(crate) fn name_track_id(title: &str, artist: &str) -> st::SereneId {
    st::SereneId(import_event_id(-1, title, artist))
}

/// Id of the name-only artist made when no artist has the name yet.
fn name_artist_id(artist: &str) -> st::SereneId {
    st::SereneId(import_event_id(-2, "", artist))
}

fn norm(s: &str) -> String {
    s.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
}

/// A song already in the library with this title and artist, if any.
async fn library_song(lib: &dyn LibraryStore, title: &str, artist: &str) -> Option<st::Track> {
    let own = name_track_id(title, artist);
    let found = lib
        .search_tracks(&format!("{title} {artist}"), 8)
        .await
        .ok()?;
    let (t, a) = (norm(title), norm(artist));
    found.into_iter().find(|tr| {
        tr.id != own
            && norm(&tr.title) == t
            && (norm(&tr.artist_display) == a || tr.artists.iter().any(|c| norm(&c.name) == a))
    })
}

/// The track a new song's plays point at: a song already in the library, or
/// a new name-only track (with its artist).
pub(crate) async fn song_track(
    lib: &dyn LibraryStore,
    title: &str,
    artist: &str,
    duration_ms: Option<u64>,
) -> st::Result<(st::SereneId, bool)> {
    if let Some(t) = library_song(lib, title, artist).await {
        return Ok((t.id, true));
    }
    let a = norm(artist);
    let artist_id = match lib
        .find_artist_by_name(artist)
        .await
        .ok()
        .and_then(|list| list.into_iter().find(|x| norm(&x.name) == a))
    {
        Some(x) => x.id,
        None => {
            let id = name_artist_id(artist);
            if lib.artist(&id).await?.is_none() {
                lib.upsert_artist(&st::Artist {
                    id: id.clone(),
                    name: artist.to_string(),
                    ..Default::default()
                })
                .await?;
            }
            id
        }
    };
    let id = name_track_id(title, artist);
    if lib.track(&id).await?.is_none() {
        lib.upsert_track(&st::Track {
            id: id.clone(),
            title: title.to_string(),
            artists: vec![st::ArtistCredit {
                artist_id,
                name: artist.to_string(),
                featured: false,
            }],
            artist_display: artist.to_string(),
            duration_ms,
            ..Default::default()
        })
        .await?;
    }
    Ok((id, false))
}

/// One file's plays into the history in one go.
async fn save_plays(core: &Core, name: &str, plays: Vec<ReadPlay>) -> anyhow::Result<Saved> {
    let lib = core.services.library.clone();
    let device = lib.device_id();
    // Each different song once, with its plays in this file.
    let mut songs: HashMap<String, st::ImportSong> = HashMap::new();
    let mut order = Vec::new();
    for p in &plays {
        let key = song_key(&p.title, &p.artist);
        songs
            .entry(key.clone())
            .and_modify(|s| s.plays += 1)
            .or_insert_with(|| {
                order.push(key.clone());
                st::ImportSong {
                    song_key: key,
                    title: p.title.clone(),
                    artist: p.artist.clone(),
                    track_id: st::SereneId(String::new()),
                    plays: 1,
                    status: st::ImportSongStatus::Waiting,
                }
            });
    }
    // Songs seen before (an earlier file or import) are reused as they are.
    let known: HashMap<String, st::ImportSong> = lib
        .import_songs(&order)
        .await?
        .into_iter()
        .map(|s| (s.song_key.clone(), s))
        .collect();
    let mut saved = Saved::default();
    for key in &order {
        let s = songs.get_mut(key).expect("listed above");
        if let Some(k) = known.get(key) {
            s.track_id = k.track_id.clone();
            s.status = k.status;
            continue;
        }
        let (id, in_library) = song_track(lib.as_ref(), &s.title, &s.artist, None).await?;
        s.track_id = id;
        if in_library {
            s.status = st::ImportSongStatus::Found;
        } else {
            saved.new_songs += 1;
        }
    }
    let events: Vec<st::PlayEvent> = plays
        .iter()
        .map(|p| {
            let track = &songs[&song_key(&p.title, &p.artist)].track_id;
            st::PlayEvent {
                id: st::SereneId(import_event_id(p.at, &p.title, &p.artist)),
                track_id: track.clone(),
                device_id: device.clone(),
                started_at: p.at,
                seconds_played: p.ms_played.map(|ms| (ms / 1000) as u32).unwrap_or(180),
                track_duration_ms: None,
                completed: true,
                skipped: false,
                private: false,
                context_type: None,
                context_id: None,
                plugin_id: None,
                tz_offset_min: 0,
            }
        })
        .collect();
    let list: Vec<st::ImportSong> = order.iter().map(|k| songs[k].clone()).collect();
    saved.added = lib.save_import_file(name, &list, &events).await?;
    saved.already_there = events.len() as u32 - saved.added;
    Ok(saved)
}

// ---------------------------------------------------------------------------
// Looking songs up in the background
// ---------------------------------------------------------------------------

static RUNNING: AtomicBool = AtomicBool::new(false);

/// How the background lookups are going, file by file. Cheap: call it every
/// second while a progress line is on screen.
pub async fn history_import_progress() -> anyhow::Result<HistoryImportProgress> {
    let core = state::core()?;
    let lib = &core.services.library;
    let songs_waiting = lib.waiting_import_songs(u32::MAX).await?.len() as u32;
    let files = lib
        .import_files()
        .await?
        .into_iter()
        .map(|f| HistoryImportFile {
            name: f.name,
            plays: f.plays,
            songs: f.songs,
            songs_found: f.songs_found,
            songs_not_found: f.songs_not_found,
        })
        .collect();
    Ok(HistoryImportProgress {
        running: RUNNING.load(Ordering::SeqCst),
        songs_waiting,
        files,
    })
}

/// Carry on looking up songs left waiting (after a restart, or when the
/// network came back). Does nothing when nothing waits or it is running.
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
            if let Err(e) = move_legacy_plays(&core).await {
                tracing::warn!(error = %e, "history import: could not move waiting plays");
            }
            if let Err(e) = link_waiting(&core).await {
                tracing::warn!(error = %e, "history import: lookups stopped, will retry later");
            }
            RUNNING.store(false, Ordering::SeqCst);
            // Songs saved while the job was finishing are picked up here.
            let more = core
                .services
                .library
                .waiting_import_songs(1)
                .await
                .is_ok_and(|s| !s.is_empty());
            if !more || RUNNING.swap(true, Ordering::SeqCst) {
                break;
            }
        }
    });
}

/// Plays that 1.0.1 left waiting by name go into the history like a file.
async fn move_legacy_plays(core: &Core) -> anyhow::Result<()> {
    let lib = core.services.library.clone();
    loop {
        let songs = lib.pending_songs(LEGACY_BATCH).await?;
        if songs.is_empty() {
            return Ok(());
        }
        let mut plays = Vec::new();
        for s in &songs {
            for p in lib.pending_plays_for(&s.title, &s.artist).await? {
                plays.push(ReadPlay {
                    file: 0,
                    at: p.started_at,
                    title: p.title,
                    artist: p.artist,
                    ms_played: p.ms_played,
                });
            }
        }
        save_plays(core, "Earlier import", plays).await?;
        for s in &songs {
            lib.link_pending_song(&s.title, &s.artist, &[]).await?;
        }
        core.changed();
        crate::changes_api::plays_imported(core);
    }
}

/// Looks waiting songs up until none is left. Stops (keeping what waits) when
/// a lookup fails, such as with no network; a song simply not found is marked.
/// The slow source: only asked once every other source has had a song.
const SLOW_SOURCE: &str = "serene.musicbrainz";
/// Stats are read again at most this often while songs are found.
const STATS_EVERY: std::time::Duration = std::time::Duration::from_secs(10);
/// A source that could not answer rests this long before it gets songs again.
const SOURCE_REST: std::time::Duration = std::time::Duration::from_secs(60);

/// Find the waiting songs. The sources share the work: each song goes to one
/// source, spread round them, so Deezer, YouTube Music and the rest search at
/// the same time. A song a source does not find goes to the next source on a
/// later round; MusicBrainz (slow) only gets songs nobody else found. A song
/// every source missed is "not found" (its plays still count).
pub(crate) async fn link_waiting(core: &Core) -> anyhow::Result<()> {
    let lib = core.services.library.clone();
    let matcher = core.services.matcher.clone();
    let sources = matcher.import_sources().await.unwrap_or_default();
    // Which sources already missed each song, and which sources are resting.
    let mut tried: HashMap<String, Vec<st::PluginId>> = HashMap::new();
    let mut resting: HashMap<st::PluginId, std::time::Instant> = HashMap::new();
    let mut turn = 0usize;
    loop {
        core.songs_have_loaded().await;
        let songs = lib.waiting_import_songs(LINK_BATCH).await?;
        if songs.is_empty() {
            return Ok(());
        }
        let now = std::time::Instant::now();
        resting.retain(|_, until| *until > now);
        let mut jobs = Vec::new();
        let mut waiting_on_rest = false;
        for song in songs {
            let missed = tried.get(&song.song_key);
            let left: Vec<&st::PluginId> = sources
                .iter()
                .filter(|s| missed.is_none_or(|m| !m.contains(s)))
                .collect();
            if sources.is_empty() {
                jobs.push((song, None));
                continue;
            }
            if left.is_empty() {
                lib.set_import_song_status(&song.song_key, st::ImportSongStatus::NotFound)
                    .await?;
                tried.remove(&song.song_key);
                continue;
            }
            let fast: Vec<&st::PluginId> =
                left.iter().copied().filter(|s| *s != SLOW_SOURCE).collect();
            let pool = if fast.is_empty() { left } else { fast };
            let ready: Vec<&st::PluginId> = pool
                .into_iter()
                .filter(|s| !resting.contains_key(*s))
                .collect();
            if ready.is_empty() {
                waiting_on_rest = true;
                continue;
            }
            let pick = ready[turn % ready.len()].clone();
            turn += 1;
            jobs.push((song, Some(pick)));
        }
        if jobs.is_empty() {
            if waiting_on_rest {
                let wake = resting.values().min().copied().unwrap_or(now + SOURCE_REST);
                tokio::time::sleep(wake.saturating_duration_since(now)).await;
            }
            continue;
        }
        let total = jobs.len();
        // Each song is saved as soon as its lookup ends, so progress moves song by song.
        // Each source has its own lane of a few lookups at a time: sending one
        // source dozens at once only queues them behind its speed limit until
        // they time out (iTunes did this 191 times in one import).
        let mut lanes: Vec<(Option<st::PluginId>, Vec<_>)> = Vec::new();
        for (song, source) in jobs {
            match lanes.iter_mut().find(|(s, _)| *s == source) {
                Some((_, list)) => list.push(song),
                None => lanes.push((source, vec![song])),
            }
        }
        let streams = lanes.into_iter().map(|(source, list)| {
            let width = if source.is_some() {
                PER_SOURCE
            } else {
                LINK_CONCURRENCY
            };
            let matcher = matcher.clone();
            futures::stream::iter(list)
                .map(move |song| {
                    let matcher = matcher.clone();
                    let source = source.clone();
                    async move {
                        let item = imported_track(0, song.title.clone(), Some(song.artist.clone()));
                        let hit = match &source {
                            Some(p) => matcher.match_imported_on(&item, p).await,
                            None => matcher.match_imported(&item).await,
                        };
                        (song, source, hit.map(|h| h.map(|h| h.0)))
                    }
                })
                .buffer_unordered(width)
                .boxed()
        });
        let mut found = futures::stream::select_all(streams);
        let mut errors = 0usize;
        let mut last_error = None;
        let mut told = std::time::Instant::now();
        // A song being loaded goes first; the rest is asked for again after it.
        let mut gave_way = false;
        while let Some((song, source, hit)) = tokio::select! {
            r = found.next() => r,
            _ = core.a_song_loads() => {
                gave_way = true;
                None
            }
        } {
            match hit {
                Ok(Some(track)) => {
                    // The library may have joined the find with the name already
                    // (it then has the source's link), or found it before.
                    let now = lib.track(&song.track_id).await?.map(|t| t.id);
                    let status = if track.id == song.track_id {
                        let links = lib.provider_links(st::EntityType::Track, &track.id).await?;
                        if links.is_empty() {
                            st::ImportSongStatus::NotFound
                        } else {
                            st::ImportSongStatus::Found
                        }
                    } else if now.is_some_and(|n| n != song.track_id) {
                        st::ImportSongStatus::Found
                    } else {
                        match lib
                            .merge_entities(st::EntityType::Track, &song.track_id, &track.id)
                            .await
                        {
                            Ok(()) => st::ImportSongStatus::Found,
                            Err(e) => {
                                tracing::warn!(song = %song.song_key, error = %e, "history import: merge failed");
                                st::ImportSongStatus::NotFound
                            }
                        }
                    };
                    lib.set_import_song_status(&song.song_key, status).await?;
                    tried.remove(&song.song_key);
                }
                Ok(None) => match source {
                    // Not on this source: the next round tries another one.
                    Some(p) => tried.entry(song.song_key.clone()).or_default().push(p),
                    None => {
                        lib.set_import_song_status(&song.song_key, st::ImportSongStatus::NotFound)
                            .await?
                    }
                },
                Err(st::SereneError::Cancelled) => return Err(st::SereneError::Cancelled.into()),
                Err(e) => {
                    errors += 1;
                    if let Some(p) = source {
                        tracing::warn!(source = %p, error = %e, "history import: source resting");
                        resting.insert(p, std::time::Instant::now() + SOURCE_REST);
                    }
                    last_error = Some(e);
                }
            }
            // Stats follow along, not only at the end of a round.
            if told.elapsed() >= STATS_EVERY {
                told = std::time::Instant::now();
                crate::changes_api::plays_imported(core);
            }
        }
        core.changed();
        crate::changes_api::plays_imported(core);
        if gave_way {
            continue;
        }
        // Every lookup failed (no internet): stop; it carries on next time.
        if errors == total {
            if let Some(e) = last_error {
                return Err(e.into());
            }
        }
    }
}

#[cfg(test)]
mod unit {
    use super::*;

    fn read(json: &str) -> (Vec<ReadPlay>, ReadCounts) {
        let mut out = Vec::new();
        let mut c = ReadCounts::default();
        read_history_file(json.as_bytes(), 0, &mut out, &mut c).unwrap();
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
        assert!(read_history_file(&b"{\"a\":1}"[..], 0, &mut out, &mut c).is_err());
        assert!(read_history_file(&b"[{\"ts\":\"x\"}"[..], 0, &mut out, &mut c).is_err());
    }

    #[test]
    fn tidy_drops_short_plays_and_merges_the_same_play_from_two_accounts() {
        let p = |at: i64, title: &str, ms: u64| ReadPlay {
            file: 0,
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
