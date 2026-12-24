//! Importing a whole playlist, by link or from a file, however long it is.
//!
//! Songs go into the new playlist a few at a time as they are found. What is
//! left is kept in two small files (`<data_dir>/imports/`), so an import
//! carries on when the app is opened again, and waits when the signal drops
//! instead of calling every song "not found". Each import leaves a summary
//! in the log.

use crate::models::ImportEvent;
use crate::models::ImportEventKind;
use crate::state::{self, Core};
use futures::StreamExt;
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use serene_types as st;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::AtomicU32;
use std::time::Duration;

/// Songs looked up, then saved together.
const BATCH: usize = 24;
/// Songs looked up at the same time.
const AT_ONCE: usize = 4;
/// MusicBrainz allows one search a second: the most one import may make.
const SLOW_SEARCHES: u32 = 25;
/// Tries for songs whose search failed while other songs were answered.
const SONG_TRIES: u32 = 3;
/// Tries while no source answers at all, before the import rests until the
/// app is opened again.
const SOURCE_TRIES: u32 = 10;
/// Not-found and unsure songs named in the log.
const LOG_SONGS: usize = 40;
/// Below this a match is listed as "to check".
const UNSURE_BELOW: f32 = serene_matcher::UNCERTAIN_BELOW;
/// Shown in place of a song title while the import waits.
const WAITING: &str = "Waiting for the internet…";

/// What a link holds, read before anything is imported.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ImportPreview {
    pub title: String,
    /// Songs that can be read from the link.
    pub total: u32,
    /// False when the app the link is from shows only the first `total`
    /// songs of a longer playlist (Spotify: 100).
    pub complete: bool,
}

/// An import still going, on screen or not.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct RunningImport {
    pub playlist_id: String,
    pub title: String,
    pub done: u32,
    pub total: u32,
    /// No signal, or no source answers: it carries on by itself.
    pub waiting: bool,
}

/// Imports going now, by playlist id.
static RUNNING: Mutex<BTreeMap<String, RunningImport>> = Mutex::new(BTreeMap::new());

/// Read a link without importing it. Used by: Import playlist, to say
/// before the start when only the first songs can be read.
pub async fn preview_import(url: String) -> anyhow::Result<ImportPreview> {
    let core = state::core()?;
    let (_, p) = crate::playlist_tools_api::read_source(&core.services, url.trim(), None).await?;
    Ok(ImportPreview {
        total: p.tracks.len() as u32,
        complete: p.complete,
        title: p.title,
    })
}

/// Imports going now. Cheap. Used by: Import playlist ("Still importing").
pub async fn running_imports() -> anyhow::Result<Vec<RunningImport>> {
    Ok(RUNNING.lock().values().cloned().collect())
}

#[flutter_rust_bridge::frb(ignore)]
/// Where the songs come from.
pub(crate) enum From {
    Link(String),
    File(String),
}

#[flutter_rust_bridge::frb(ignore)]
/// An import part-way, as kept on the phone (the songs are in their own file).
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
struct Job {
    playlist_id: String,
    /// The importer that read the link, or "file".
    read_by: String,
    /// Songs looked up and saved.
    done: usize,
    added: usize,
    /// Songs being added right now; on a restart the playlist's end says
    /// whether they made it.
    adding: Vec<st::SereneId>,
    spent_ms: u64,
    report: st::ImportReport,
}

fn blank(kind: ImportEventKind) -> ImportEvent {
    ImportEvent {
        kind,
        done: 0,
        total: 0,
        current_title: None,
        report: None,
        error: None,
    }
}

/// Import, with any event callback (the stream sink, or a test collector).
pub(crate) async fn run(from: From, emit: impl Fn(ImportEvent) + Send + Sync + 'static) {
    let result = match state::core() {
        Ok(core) => match begin(&core, from).await {
            Ok((job, songs)) => carry_on(&core, job, songs, &emit).await,
            Err(e) => Err(e),
        },
        Err(e) => Err(e),
    };
    match result {
        Ok(report) => emit(ImportEvent {
            done: report.total,
            total: report.total,
            report: Some(report.into()),
            ..blank(ImportEventKind::Done)
        }),
        Err(e) => {
            tracing::warn!(error = %e, "playlist import stopped");
            emit(ImportEvent {
                error: Some(e.to_string()),
                ..blank(ImportEventKind::Failed)
            })
        }
    }
}

/// Read the songs and make the playlist they go into.
async fn begin(core: &Arc<Core>, from: From) -> anyhow::Result<(Job, Vec<st::ImportedTrack>)> {
    let s = &core.services;
    let started = std::time::Instant::now();
    let (read_by, asked, p) = match from {
        From::Link(url) => {
            let url = url.trim().to_string();
            let (plugin, p) = crate::playlist_tools_api::read_source(s, &url, None).await?;
            (plugin, url, p)
        }
        From::File(path) => {
            let bytes = tokio::fs::read(&path).await?;
            let p = read_csv(&path, &String::from_utf8_lossy(&bytes))?;
            ("file".to_string(), String::new(), p)
        }
    };
    let mut songs = p.tracks;
    songs.sort_by_key(|t| t.position);
    let title = match p.title.trim() {
        "" => "Imported playlist",
        t => t,
    };
    let playlist = s.library.create_playlist(title, None).await?;
    if p.description.is_some() {
        let patch = st::PlaylistPatch {
            description: Some(p.description.clone()),
            ..Default::default()
        };
        s.library.update_playlist(&playlist.id, &patch).await?;
    }
    let report = st::ImportReport {
        playlist_id: Some(playlist.id.clone()),
        source_url: if p.source_url.is_empty() {
            asked.clone()
        } else {
            p.source_url
        },
        title: title.to_string(),
        total: songs.len() as u32,
        warnings: p.warnings,
        complete: p.complete,
        ..Default::default()
    };
    if !asked.is_empty() {
        crate::playlist_tools_api::record_import_origin(s, &asked, &report).await;
    }
    tracing::info!(
        read_by,
        songs = songs.len(),
        whole_playlist = report.complete,
        ms = started.elapsed().as_millis() as u64,
        playlist = %playlist.id,
        "playlist import: songs read"
    );
    let job = Job {
        playlist_id: playlist.id.0,
        read_by,
        report,
        ..Default::default()
    };
    save(core, &songs_path(core, &job.playlist_id), &songs).await;
    save(core, &job_path(core, &job.playlist_id), &job).await;
    core.changed();
    Ok((job, songs))
}

#[flutter_rust_bridge::frb(ignore)]
/// Takes the import off the running list however it ends.
struct OnList(String);

impl Drop for OnList {
    fn drop(&mut self) {
        RUNNING.lock().remove(&self.0);
    }
}

type Found = st::Result<Option<(st::Track, f32)>>;

/// Look the songs up from `job.done` on, saving them as they are found.
async fn carry_on(
    core: &Arc<Core>,
    mut job: Job,
    songs: Vec<st::ImportedTrack>,
    emit: &(impl Fn(ImportEvent) + Send + Sync),
) -> anyhow::Result<st::ImportReport> {
    let id = job.playlist_id.clone();
    let pid = st::SereneId(id.clone());
    let total = songs.len() as u32;
    {
        let mut r = RUNNING.lock();
        if r.contains_key(&id) {
            anyhow::bail!("this playlist is already being imported");
        }
        r.insert(
            id.clone(),
            RunningImport {
                playlist_id: id.clone(),
                title: job.report.title.clone(),
                done: job.done as u32,
                total,
                waiting: false,
            },
        );
    }
    let _on_list = OnList(id.clone());
    let lib = core.services.library.clone();
    let slow_left = AtomicU32::new(SLOW_SEARCHES);
    let tell = |done: usize, title: &str, waiting: bool| {
        if let Some(r) = RUNNING.lock().get_mut(&id) {
            r.done = r.done.max(done as u32);
            r.waiting = waiting;
        }
        emit(ImportEvent {
            done: done as u32,
            total,
            current_title: Some(title.to_string()),
            ..blank(ImportEventKind::Progress)
        });
    };
    while job.done < songs.len() {
        if lib.playlist(&pid).await?.is_none() {
            forget(core, &id).await;
            anyhow::bail!("the playlist was deleted, so the import stopped");
        }
        let started = std::time::Instant::now();
        let batch = &songs[job.done..(job.done + BATCH).min(songs.len())];
        let found = look_up(core, batch, &slow_left, |n, title, waiting| {
            tell(job.done + n, title, waiting)
        })
        .await?;
        let mut ids = Vec::new();
        for (it, res) in batch.iter().zip(found) {
            let miss = |reason: String| st::ImportMiss {
                position: it.position,
                title: it.raw_title.clone().unwrap_or_else(|| it.title.clone()),
                artists: it.artists.clone(),
                reason,
            };
            match res {
                Ok(Some((t, sure))) => {
                    if sure < UNSURE_BELOW {
                        job.report.uncertain.push(miss(format!(
                            "matched \"{}\" by {} with low confidence ({:.0}%)",
                            t.title,
                            t.artist_display,
                            sure * 100.0
                        )));
                    }
                    ids.push(t.id);
                }
                Ok(None) => job.report.not_found.push(miss("no match found".into())),
                Err(e) => job
                    .report
                    .not_found
                    .push(miss(format!("search failed: {e}"))),
            }
        }
        job.done += batch.len();
        job.added += ids.len();
        job.report.matched = job.added as u32;
        job.spent_ms += started.elapsed().as_millis() as u64;
        job.adding = ids;
        save(core, &job_path(core, &id), &job).await;
        if !job.adding.is_empty() {
            lib.add_to_playlist(&pid, &job.adding, st::InsertAt::End)
                .await?;
        }
        job.adding.clear();
        save(core, &job_path(core, &id), &job).await;
        core.changed();
    }
    lib.set_import_report(&pid, &job.report).await?;
    forget(core, &id).await;
    core.changed();
    log_summary(&job);
    Ok(job.report)
}

/// Look one batch up. Songs whose search failed are tried again; while
/// nothing answers at all it waits instead of giving the songs up.
async fn look_up(
    core: &Arc<Core>,
    batch: &[st::ImportedTrack],
    slow_left: &AtomicU32,
    tell: impl Fn(usize, &str, bool),
) -> anyhow::Result<Vec<Found>> {
    let matcher = &core.services.matcher;
    let mut out: Vec<Option<Found>> = batch.iter().map(|_| None).collect();
    let mut tries = 0u32;
    loop {
        while *core.network.read() == st::NetworkKind::None {
            tell(0, WAITING, true);
            tokio::time::sleep(pause(2)).await;
        }
        let todo: Vec<usize> = (0..batch.len())
            .filter(|i| !matches!(out[*i], Some(Ok(_))))
            .collect();
        let mut results = futures::stream::iter(todo.iter().copied())
            .map(|i| async move { (i, matcher.match_for_import(&batch[i], slow_left).await) })
            .buffered(AT_ONCE);
        while let Some((i, r)) = results.next().await {
            if matches!(r, Err(st::SereneError::Cancelled)) {
                anyhow::bail!("cancelled");
            }
            out[i] = Some(r);
            tell(i + 1, &batch[i].title, false);
        }
        drop(results);
        let failed = out.iter().filter(|r| matches!(r, Some(Err(_)))).count();
        let nothing_answers = failed == todo.len();
        tries += 1;
        if failed == 0 || (!nothing_answers && tries >= SONG_TRIES) {
            return Ok(out.into_iter().flatten().collect());
        }
        // One song a source chokes on is that song's fault, not the signal's.
        if nothing_answers && failed <= 2 && batch.len() > 2 && tries >= SONG_TRIES {
            return Ok(out.into_iter().flatten().collect());
        }
        if tries >= SOURCE_TRIES {
            anyhow::bail!(
                "Your music sources aren't answering. The songs found so far are saved, and the import carries on the next time you open Serene."
            );
        }
        tracing::warn!(
            failed,
            tries,
            "playlist import: searches failed, trying again"
        );
        if nothing_answers {
            tell(0, WAITING, true);
        }
        tokio::time::sleep(pause((5 * u64::from(tries)).min(60))).await;
    }
}

#[cfg(not(test))]
fn pause(secs: u64) -> Duration {
    Duration::from_secs(secs)
}
#[cfg(test)]
fn pause(secs: u64) -> Duration {
    Duration::from_millis(secs)
}

/// What an import did, for the log the user can send.
fn log_summary(job: &Job) {
    let r = &job.report;
    tracing::info!(
        read_by = %job.read_by,
        read = r.total,
        whole_playlist = r.complete,
        found = r.matched,
        unsure = r.uncertain.len(),
        not_found = r.not_found.len(),
        seconds = job.spent_ms / 1000,
        playlist = %job.playlist_id,
        "playlist import finished"
    );
    for (what, list) in [("not found", &r.not_found), ("unsure", &r.uncertain)] {
        for m in list.iter().take(LOG_SONGS) {
            tracing::info!(
                "playlist import, {what}: {}. {} - {} ({})",
                m.position + 1,
                m.artists.join(", "),
                m.title,
                m.reason
            );
        }
        if list.len() > LOG_SONGS {
            tracing::info!(
                "playlist import, {what}: and {} more",
                list.len() - LOG_SONGS
            );
        }
    }
}

// --- carrying on after the app was closed -------------------------------------

fn folder(core: &Core) -> PathBuf {
    PathBuf::from(&core.config.data_dir).join("imports")
}

fn job_path(core: &Core, id: &str) -> PathBuf {
    folder(core).join(format!("{id}.job.json"))
}

fn songs_path(core: &Core, id: &str) -> PathBuf {
    folder(core).join(format!("{id}.songs.json"))
}

/// Best effort: an import that can't be kept still runs to its end now.
async fn save(core: &Core, path: &PathBuf, what: &impl Serialize) {
    let write = async {
        // Not `create_dir_all`: a missing data folder is not ours to make.
        match tokio::fs::create_dir(folder(core)).await {
            Err(e) if e.kind() != std::io::ErrorKind::AlreadyExists => return Err(e),
            _ => {}
        }
        let part = path.with_extension("part");
        tokio::fs::write(&part, serde_json::to_vec(what)?).await?;
        tokio::fs::rename(&part, path).await
    };
    if let Err(e) = write.await {
        tracing::warn!(error = %e, "playlist import: progress not kept");
    }
}

async fn forget(core: &Core, id: &str) {
    let _ = tokio::fs::remove_file(job_path(core, id)).await;
    let _ = tokio::fs::remove_file(songs_path(core, id)).await;
}

async fn load<T: serde::de::DeserializeOwned>(path: PathBuf) -> Option<T> {
    serde_json::from_slice(&tokio::fs::read(path).await.ok()?).ok()
}

/// Imports the app was closed in the middle of.
async fn unfinished(core: &Core) -> Vec<Job> {
    let mut out = Vec::new();
    let Ok(mut dir) = tokio::fs::read_dir(folder(core)).await else {
        return out;
    };
    while let Ok(Some(f)) = dir.next_entry().await {
        if f.file_name().to_string_lossy().ends_with(".job.json")
            && let Some(job) = load::<Job>(f.path()).await
        {
            out.push(job);
        }
    }
    out
}

/// Carry on every unfinished import, one after the other. Called once the
/// plugins are loaded.
pub(crate) async fn resume_all(core: &Arc<Core>) {
    for mut job in unfinished(core).await {
        let id = job.playlist_id.clone();
        if RUNNING.lock().contains_key(&id) {
            continue;
        }
        let Some(songs) = load::<Vec<st::ImportedTrack>>(songs_path(core, &id)).await else {
            forget(core, &id).await;
            continue;
        };
        tracing::info!(playlist = %id, done = job.done, of = songs.len(), "playlist import: carrying on");
        let finished = async {
            finish_adding(core, &mut job).await?;
            carry_on(core, job, songs, &|_| {}).await
        };
        if let Err(e) = finished.await {
            tracing::warn!(playlist = %id, error = %e, "playlist import: could not carry on");
        }
    }
}

/// The app was closed while songs were being added: add them now, unless the
/// end of the playlist shows that they are there.
async fn finish_adding(core: &Core, job: &mut Job) -> anyhow::Result<()> {
    if job.adding.is_empty() {
        return Ok(());
    }
    let lib = &core.services.library;
    let pid = st::SereneId(job.playlist_id.clone());
    if lib.playlist(&pid).await?.is_none() {
        return Ok(()); // `carry_on` says so and forgets it
    }
    let have: Vec<st::SereneId> = lib
        .playlist_items(&pid)
        .await?
        .into_iter()
        .map(|i| i.track.id)
        .collect();
    if !have.ends_with(&job.adding) {
        lib.add_to_playlist(&pid, &job.adding, st::InsertAt::End)
            .await?;
    }
    job.adding.clear();
    save(core, &job_path(core, &job.playlist_id), job).await;
    Ok(())
}

// --- playlist files -----------------------------------------------------------

/// Rows of a CSV file. Quotes may hold separators, line breaks and `""`.
fn csv_rows(text: &str) -> Vec<Vec<String>> {
    let text = text.trim_start_matches('\u{feff}');
    let head = text.lines().next().unwrap_or("");
    let sep = [',', ';', '\t']
        .into_iter()
        .max_by_key(|c| head.matches(*c).count())
        .unwrap_or(',');
    let (mut rows, mut row, mut cell) = (Vec::new(), Vec::new(), String::new());
    let mut quoted = false;
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '"' if quoted && chars.peek() == Some(&'"') => {
                chars.next();
                cell.push('"');
            }
            '"' if quoted => quoted = false,
            '"' if cell.is_empty() => quoted = true,
            '\n' if !quoted => {
                row.push(std::mem::take(&mut cell));
                rows.push(std::mem::take(&mut row));
            }
            '\r' if !quoted => {}
            c if c == sep && !quoted => row.push(std::mem::take(&mut cell)),
            c => cell.push(c),
        }
    }
    if !cell.is_empty() || !row.is_empty() {
        row.push(cell);
        rows.push(row);
    }
    rows
}

/// A playlist exported as CSV (Exportify and the like): the columns are
/// found by name, in any order.
fn read_csv(path: &str, text: &str) -> anyhow::Result<st::ImportedPlaylist> {
    let mut rows = csv_rows(text).into_iter();
    let head: Vec<String> = rows
        .next()
        .unwrap_or_default()
        .iter()
        .map(|h| h.trim().to_lowercase())
        .collect();
    let column = |names: &[&str]| names.iter().find_map(|n| head.iter().position(|h| h == n));
    let title = column(&["track name", "title", "song", "song name", "track", "name"]);
    let artist = column(&["artist name(s)", "artist name", "artists", "artist"]);
    let (Some(title), Some(artist)) = (title, artist) else {
        anyhow::bail!(
            "This file has no song and artist columns. Use a playlist exported as CSV, for example from exportify.app."
        );
    };
    let album = column(&["album name", "album"]);
    let length = column(&["track duration (ms)", "duration (ms)", "duration_ms"]);
    let isrc = column(&["isrc"]);
    let uri = column(&["track uri", "spotify uri", "uri"]);
    let mut tracks = Vec::new();
    for row in rows {
        let get = |i: Option<usize>| {
            i.and_then(|i| row.get(i))
                .map(|v| v.trim().to_string())
                .filter(|v| !v.is_empty())
        };
        let Some(name) = get(Some(title)) else {
            continue;
        };
        tracks.push(st::ImportedTrack {
            position: tracks.len() as u32,
            title: name,
            artists: get(Some(artist))
                .unwrap_or_default()
                .split([',', ';'])
                .map(|a| a.trim().to_string())
                .filter(|a| !a.is_empty())
                .collect(),
            album: get(album),
            duration_ms: get(length).and_then(|v| v.parse().ok()),
            isrc: get(isrc).map(|v| v.to_uppercase()),
            source_id: get(uri),
            ..Default::default()
        });
    }
    if tracks.is_empty() {
        anyhow::bail!("There are no songs in this file.");
    }
    let name = std::path::Path::new(path)
        .file_stem()
        .map(|n| n.to_string_lossy().replace('_', " ").trim().to_string())
        .unwrap_or_default();
    Ok(st::ImportedPlaylist {
        title: name,
        tracks,
        complete: true,
        ..Default::default()
    })
}

#[cfg(test)]
#[path = "playlist_import_tests.rs"]
mod tests;
