//! [`DownloadManager`]: manual and smart downloads.

use crate::relay::RelayCore;
use crate::tags::{self, Cover};
use crate::util::{
    current_month, ext_for_content_type, ext_for_format, file_url, format_for_ext, same_container,
    sniff_ext,
};
use async_trait::async_trait;
use futures::StreamExt;
use futures::stream::FuturesUnordered;
use serene_types::traits::{DeviceStore, Downloads, LibraryStore, Matcher, PluginStore};
use serene_types::*;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};
use tokio::io::AsyncWriteExt;
use tokio::sync::{Notify, broadcast};
use tokio_util::sync::CancellationToken;

/// One "MB" of a download setting is decimal (1,000,000 bytes), like the
/// pickers in the app: `storage_limit_mb` and `monthly_mobile_cap_mb` are
/// stored and compared in this unit (4300 MB is 4.3 GB). No GiB anywhere.
pub(crate) const MB: u64 = 1_000_000;
const DAY_MS: i64 = 86_400_000;
/// Size guess for a song when no finished download exists to average.
const DEFAULT_TRACK_BYTES: u64 = 8 * MB;
const MAX_ATTEMPTS: u32 = 3;
const PROGRESS_EVERY: Duration = Duration::from_millis(200);
/// Most downloads running at the same time.
const MAX_PARALLEL: usize = 16;
/// A source that answered "too many requests" this often in a row in one
/// queue run is left until the next run.
const MAX_THROTTLE_RETRIES: u32 = 4;
/// Wait before retrying a throttled song when the source gave no hint.
const DEFAULT_RETRY_AFTER: Duration = Duration::from_secs(3);
const MAX_RETRY_AFTER: Duration = Duration::from_secs(30);
/// Wait before carrying on a download whose connection dropped part-way.
const BODY_RETRY_WAIT: Duration = Duration::from_secs(1);
/// Songs looked up at the same time: more only wait for each other at the
/// sources, until all of them give up.
const MAX_LOOKUPS: usize = 4;
/// A song no source could give is asked for again after this.
const LOOKUP_AGAIN: Duration = Duration::from_secs(10 * 60);
/// The same when a source or the connection gave no answer.
const NO_ANSWER_AGAIN: Duration = Duration::from_secs(60);
/// How long a kept song that failed is left alone by a smart pass.
const FAILED_RETRY_MS: i64 = 6 * 3_600_000;
/// How long a queue run waits for the one before it to wind down after a pause.
const WIND_DOWN: Duration = Duration::from_secs(10);

/// Successes in a row that give a slowed-down source one more slot back.
const RAISE_AFTER_OK: u32 = 10;

/// `smart_reason` of a recently played song kept for a while.
pub(crate) const REASON_CACHE: &str = "cache";
/// `smart_reason` of a cached song that was played often enough to stay.
const REASON_PLAYED: &str = "played";
/// How long a recently played song stays, and the window plays are counted in.
const CACHE_DAYS: i64 = 14;
/// Plays this long (or half the song) count as a real listen.
const LISTEN_MS: u64 = 30_000;

/// The play rule: a listen counts at 30 s actually heard, or half the song.
pub fn play_counts(listened_ms: u64, duration_ms: Option<u64>) -> bool {
    listened_ms >= LISTEN_MS
        || duration_ms.is_some_and(|d| d > 0 && listened_ms.saturating_mul(2) >= d)
}
/// How far back "which device plays this song" looks.
const ELSEWHERE_DAYS: i64 = 90;

/// The songs played more often on other devices than on this one.
fn mostly_elsewhere(plays: &[PlayEvent], here: &DeviceId) -> HashSet<SereneId> {
    let mut lead: HashMap<&SereneId, i64> = HashMap::new();
    for p in plays {
        *lead.entry(&p.track_id).or_default() += if p.device_id == *here { -1 } else { 1 };
    }
    lead.into_iter()
        .filter(|(_, n)| *n > 0)
        .map(|(id, _)| id.clone())
        .collect()
}

/// Smart-download size recommendation bounds, in decimal MB.
const RECOMMENDED_MIN_MB: u64 = 2000;
const RECOMMENDED_MAX_MB: u64 = 32000;
/// Device setting that remembers the one-time "smart downloads on" step.
const SMART_ON_KEY: &str = "downloads.smart_on_v040";

/// `last_error` of a song whose source kept answering 403/410 (expired or
/// refused link). Such a row is never retried by itself for a day.
struct ToMeasure {
    id: SereneId,
    path: PathBuf,
    /// Keep the number on the song. False: a saved song that is heard now, for
    /// the log only.
    keep: bool,
}

/// Measures one file at a time, in the background, while no download is
/// running. A file that cannot be decoded is logged once and left alone.
async fn loudness_worker(
    me: std::sync::Weak<DownloadManager>,
    mut rx: tokio::sync::mpsc::UnboundedReceiver<ToMeasure>,
) {
    let mut failed: HashSet<PathBuf> = HashSet::new();
    // Songs whose loudness is in this run's log already.
    let mut logged: HashSet<SereneId> = HashSet::new();
    while let Some(ToMeasure { id, path, keep }) = rx.recv().await {
        if !keep && logged.contains(&id) {
            continue;
        }
        // Wait for a quiet moment: never compete with a download batch.
        loop {
            let Some(m) = me.upgrade() else {
                return;
            };
            if m.lock().active.is_empty() {
                break;
            }
            drop(m);
            tokio::time::sleep(Duration::from_millis(500)).await;
        }
        let Some(m) = me.upgrade() else {
            return;
        };
        if !path.is_file() || failed.contains(&path) {
            continue;
        }
        let p = path.clone();
        let began = std::time::Instant::now();
        match tokio::task::spawn_blocking(move || crate::loudness::measure(&p)).await {
            Ok(Ok(Some(found))) => {
                let lufs = found.lufs;
                let took = began.elapsed().as_millis() as u64;
                tracing::info!(track = %id, took_ms = took, "loudness measured: {lufs:.1} LUFS");
                tracing::info!(track = %id, "loudness of the song itself, {}", found.course_text());
                if keep {
                    m.store_loudness(&id, lufs).await;
                }
                logged.insert(id);
            }
            Ok(Ok(None)) => {}
            Ok(Err(e)) => {
                if failed.insert(path.clone()) {
                    tracing::warn!("loudness of {id} not measured ({}): {e}", path.display());
                }
            }
            Err(e) => tracing::warn!("loudness task failed for {id}: {e}"),
        }
    }
}

/// A body error with its causes, in plain words.
fn describe_body_error(e: &reqwest::Error) -> String {
    let mut s = format!("the connection dropped while downloading ({e}");
    let mut src = std::error::Error::source(e);
    while let Some(x) = src {
        s.push_str(": ");
        s.push_str(&x.to_string());
        src = x.source();
    }
    s.push(')');
    s
}

pub(crate) const REFUSED_ERROR: &str = "couldn't download (the source refused)";
/// How long a refused song is left alone before a smart pass may try again.
const REFUSED_RETRY_MS: i64 = DAY_MS;

struct State {
    conditions: DeviceConditions,
    paused: bool,
    /// Cancelled by `pause_all`; replaced by `resume_all`.
    global: CancellationToken,
    /// The downloads running right now, each with its own stop switch.
    active: HashMap<SereneId, CancellationToken>,
    /// The (plugin, source ref) that last answered 403/410 for a song, in this run.
    refused: HashMap<SereneId, (String, String)>,
    /// Songs that could not be looked up: not tried again before this.
    not_before: HashMap<SereneId, Instant>,
    /// Downloads were resumed: the next queue run may not give up because
    /// the paused one is still winding down.
    resumed: bool,
}

/// Per-source limit on downloads at the same time. A source that says "too
/// many requests" gets half the slots; ten good downloads in a row give one back.
struct SourceLimits {
    sources: Mutex<HashMap<String, SourceSlots>>,
    freed: Notify,
}

struct SourceSlots {
    limit: usize,
    running: usize,
    ok_streak: u32,
}

impl SourceLimits {
    fn new() -> Self {
        SourceLimits {
            sources: Mutex::new(HashMap::new()),
            freed: Notify::new(),
        }
    }

    fn map(&self) -> MutexGuard<'_, HashMap<String, SourceSlots>> {
        self.sources.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn entry<'a>(map: &'a mut HashMap<String, SourceSlots>, plugin: &str) -> &'a mut SourceSlots {
        map.entry(plugin.to_string()).or_insert(SourceSlots {
            limit: MAX_PARALLEL,
            running: 0,
            ok_streak: 0,
        })
    }

    fn limit_of(&self, plugin: &str) -> usize {
        Self::entry(&mut self.map(), plugin).limit
    }

    fn try_take(&self, plugin: &str) -> bool {
        let mut map = self.map();
        let s = Self::entry(&mut map, plugin);
        if s.running < s.limit {
            s.running += 1;
            true
        } else {
            false
        }
    }

    fn give_back(&self, plugin: &str) {
        {
            let mut map = self.map();
            let s = Self::entry(&mut map, plugin);
            s.running = s.running.saturating_sub(1);
        }
        self.freed.notify_waiters();
    }

    /// The source said "too many requests": halve its limit (at least 1).
    fn throttled(&self, plugin: &str) {
        let mut map = self.map();
        let s = Self::entry(&mut map, plugin);
        s.limit = (s.limit / 2).max(1);
        s.ok_streak = 0;
    }

    /// A download from this source finished. Ten in a row on a lowered limit raise it by one.
    fn succeeded(&self, plugin: &str) {
        let raised = {
            let mut map = self.map();
            let s = Self::entry(&mut map, plugin);
            if s.limit >= MAX_PARALLEL {
                false
            } else {
                s.ok_streak += 1;
                if s.ok_streak >= RAISE_AFTER_OK {
                    s.limit += 1;
                    s.ok_streak = 0;
                    true
                } else {
                    false
                }
            }
        };
        if raised {
            self.freed.notify_waiters();
        }
    }
}

/// A taken slot of one source; given back when dropped.
struct SourceSlot {
    limits: Arc<SourceLimits>,
    plugin: String,
}

impl Drop for SourceSlot {
    fn drop(&mut self) {
        self.limits.give_back(&self.plugin);
    }
}

/// Why a download can't run now.
struct Block {
    reason: &'static str,
    /// Status to put on the row.
    status: DownloadStatus,
    /// Nothing at all can run (no network).
    everything: bool,
}

enum Outcome {
    Done,
    /// `pause_all` stopped it; the partial file stays.
    Paused,
    /// `cancel` / `remove` stopped it.
    Aborted,
    /// Conditions changed mid-download; the partial file stays.
    Blocked(Block),
    /// The source said "too many requests"; try again after the wait.
    Throttled(Duration),
    /// The song could not be looked up. `counts`: the sources answered, so it
    /// is a failed attempt; a lost connection is not.
    NotFound {
        error: String,
        counts: bool,
    },
}

/// What one run of a download means for the scheduler.
enum RunEnd {
    Finished,
    /// Put back in the queue (no attempt counted) to be tried after the wait.
    Retry(Duration),
}

/// True when a day-by-day play history is enough to turn a cached song into a
/// download. `per_day_counts` holds the plays of each of the last 14 days
/// (days need not be in a row, days without plays may be left out). Met when
/// any of these is true: 3 days with at least 3 plays, 4 days with at least
/// 2 plays, or 8 days with at least 1 play.
pub fn meets_promotion(per_day_counts: &[u32]) -> bool {
    let days = |at_least: u32| per_day_counts.iter().filter(|&&n| n >= at_least).count();
    days(3) >= 3 || days(2) >= 4 || days(1) >= 8
}

/// Recommended smart-download size in MB for this much free space: 10 %, at
/// least 2000 MB and at most 32000 MB (decimal MB).
pub fn recommended_mb_for_free(free_bytes: u64) -> u32 {
    (free_bytes / 10 / MB).clamp(RECOMMENDED_MIN_MB, RECOMMENDED_MAX_MB) as u32
}

/// "YYYY-MM-DD" of a local date.
fn day_string(d: chrono::NaiveDate) -> String {
    d.format("%Y-%m-%d").to_string()
}

/// Today in local time as "YYYY-MM-DD".
fn local_today() -> String {
    day_string(chrono::Local::now().date_naive())
}

/// The first day of the 14-day window that ends on `today` (today and the 13 before).
fn window_start(today: &str) -> String {
    match chrono::NaiveDate::parse_from_str(today, "%Y-%m-%d") {
        Ok(d) => day_string(d - chrono::Days::new((CACHE_DAYS - 1) as u64)),
        Err(_) => today.to_string(),
    }
}

/// A failed row may be queued again by itself (a play, a smart pass). A song
/// the source refused waits a day (`completed_at` holds when it failed).
fn retry_allowed(d: &DownloadItem, now: UnixMs) -> bool {
    d.last_error.as_deref() != Some(REFUSED_ERROR)
        || d.completed_at
            .is_some_and(|at| now - at >= REFUSED_RETRY_MS)
}

/// May a smart pass try this failed song again? (`completed_at` holds when it
/// failed; older rows have none.)
fn failed_long_ago(d: &DownloadItem, now: UnixMs) -> bool {
    if d.last_error.as_deref() == Some(REFUSED_ERROR) {
        return retry_allowed(d, now);
    }
    d.completed_at.is_none_or(|at| now - at >= FAILED_RETRY_MS)
}

/// Is a finished song's file still there?
fn has_file(d: &DownloadItem) -> bool {
    d.file_path
        .as_deref()
        .is_some_and(|p| Path::new(p).is_file())
}

/// Bytes on the disk of half-saved songs (streams and downloads).
fn half_saved_bytes(dir: &Path) -> u64 {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return 0;
    };
    rd.flatten()
        .filter(|e| {
            e.path()
                .extension()
                .is_some_and(|x| x == "relay" || x == "part")
        })
        .filter_map(|e| e.metadata().ok())
        .map(|m| {
            // A stream file has its full length from the start: count what is in it.
            #[cfg(unix)]
            {
                use std::os::unix::fs::MetadataExt;
                m.len().min(m.blocks() * 512)
            }
            #[cfg(not(unix))]
            m.len()
        })
        .sum()
}

fn is_cache(d: &DownloadItem) -> bool {
    d.origin == DownloadOrigin::Smart && d.smart_reason.as_deref() == Some(REASON_CACHE)
}

fn is_played(d: &DownloadItem) -> bool {
    d.origin == DownloadOrigin::Smart && d.smart_reason.as_deref() == Some(REASON_PLAYED)
}

/// Manual and smart downloads. See the crate README.
pub struct DownloadManager {
    pub(crate) devices: Arc<dyn DeviceStore>,
    library: Arc<dyn LibraryStore>,
    matcher: Arc<dyn Matcher>,
    pub(crate) download_dir: PathBuf,
    pub(crate) client: reqwest::Client,
    /// The local relay (see `relay.rs`).
    pub(crate) relay: Arc<RelayCore>,
    pub(crate) me: std::sync::Weak<DownloadManager>,
    st: Mutex<State>,
    worker: tokio::sync::Mutex<()>,
    /// What the last pass said about songs that wait, so the log says it once.
    said_waiting: Mutex<String>,
    /// One eviction at a time, so two finished downloads don't remove the same song twice.
    evicting: tokio::sync::Mutex<()>,
    /// Makes the one-time smart-downloads step run once.
    smart_on: tokio::sync::Mutex<bool>,
    /// Set once the one-time file-extension repair has run in this process.
    repaired: std::sync::atomic::AtomicBool,
    /// Where plugins keep their cached stream links (see `set_plugin_store`).
    plugin_store: std::sync::OnceLock<Arc<dyn PluginStore>>,
    /// Songs waiting for a background loudness measurement (see `loudness_worker`).
    loudness_tx: std::sync::OnceLock<tokio::sync::mpsc::UnboundedSender<ToMeasure>>,
    sources: Arc<SourceLimits>,
    /// See [`MAX_LOOKUPS`].
    lookups: tokio::sync::Semaphore,
    tx: broadcast::Sender<DownloadEvent>,
}

pub(crate) fn new_item(
    id: &SereneId,
    origin: DownloadOrigin,
    reason: Option<String>,
) -> DownloadItem {
    DownloadItem {
        track_id: id.clone(),
        origin,
        allow_mobile: false,
        smart_reason: reason,
        status: DownloadStatus::Queued,
        plugin_id: None,
        source_ref: None,
        file_path: None,
        format: None,
        bitrate_kbps: None,
        bytes_total: None,
        bytes_done: 0,
        attempts: 0,
        last_error: None,
        requested_at: now_ms(),
        completed_at: None,
        last_played_at: None,
    }
}

/// A queued smart download that is treated like a recently played song: it
/// goes after 14 days without a play, it is the first to make room, and it
/// becomes a lasting download when it is played often. Used by the night work
/// for songs that are likely tomorrow.
pub fn kept_for_a_while(id: &SereneId) -> DownloadItem {
    new_item(id, DownloadOrigin::Smart, Some(REASON_CACHE.into()))
}

/// Back to the start: nothing saved, no failed tries.
fn reset_for_download(d: &mut DownloadItem) {
    d.status = DownloadStatus::Queued;
    d.attempts = 0;
    d.last_error = None;
    d.file_path = None;
    d.bytes_done = 0;
    d.bytes_total = None;
    d.completed_at = None;
}

fn size_of(d: &DownloadItem) -> u64 {
    d.bytes_total.unwrap_or(d.bytes_done)
}

fn blocked(
    rules: &DownloadRules,
    cond: &DeviceConditions,
    mobile_used: u64,
    origin: DownloadOrigin,
    allow_mobile: bool,
) -> Option<Block> {
    if cond.network == NetworkKind::None {
        return Some(Block {
            reason: "no network",
            status: DownloadStatus::Queued,
            everything: true,
        });
    }
    if origin == DownloadOrigin::Smart {
        if !rules.enabled {
            return Some(Block {
                reason: "smart downloads off",
                status: DownloadStatus::Queued,
                everything: false,
            });
        }
        if rules.only_while_charging && !cond.charging {
            return Some(Block {
                reason: "not charging",
                status: DownloadStatus::Queued,
                everything: false,
            });
        }
    }
    if cond.network == NetworkKind::Mobile {
        // Songs Serene picks by itself never use mobile data.
        let ok = origin == DownloadOrigin::Manual
            && (allow_mobile || rules.network == NetworkPolicy::Any);
        if !ok {
            return Some(Block {
                reason: "waiting for Wi-Fi",
                status: DownloadStatus::WaitingWifi,
                everything: false,
            });
        }
        if rules
            .monthly_mobile_cap_mb
            .is_some_and(|c| mobile_used >= c as u64 * MB)
        {
            return Some(Block {
                reason: "mobile data cap reached",
                status: DownloadStatus::WaitingWifi,
                everything: false,
            });
        }
    }
    None
}

impl DownloadManager {
    /// `download_dir` should be an absolute path (the app's private files
    /// folder); it is created when the first download starts.
    pub fn new(
        device_store: Arc<dyn DeviceStore>,
        library: Arc<dyn LibraryStore>,
        matcher: Arc<dyn Matcher>,
        download_dir: PathBuf,
    ) -> Arc<Self> {
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(15))
            .read_timeout(Duration::from_secs(30))
            .no_gzip()
            .build()
            .unwrap_or_default();
        let (tx, _) = broadcast::channel(512);
        // Temporary relay files from a run that never ended are never kept.
        RelayCore::clean_leftovers(&download_dir);
        Arc::new_cyclic(|me| DownloadManager {
            me: me.clone(),
            relay: RelayCore::new(),
            devices: device_store,
            library,
            matcher,
            download_dir,
            client,
            st: Mutex::new(State {
                conditions: DeviceConditions::default(),
                paused: false,
                global: CancellationToken::new(),
                active: HashMap::new(),
                refused: HashMap::new(),
                not_before: HashMap::new(),
                resumed: false,
            }),
            lookups: tokio::sync::Semaphore::new(MAX_LOOKUPS),
            worker: tokio::sync::Mutex::new(()),
            said_waiting: Mutex::new(String::new()),
            evicting: tokio::sync::Mutex::new(()),
            smart_on: tokio::sync::Mutex::new(false),
            repaired: std::sync::atomic::AtomicBool::new(false),
            plugin_store: std::sync::OnceLock::new(),
            loudness_tx: std::sync::OnceLock::new(),
            sources: Arc::new(SourceLimits::new()),
            tx,
        })
    }

    /// How many downloads of this source may run at the same time right now
    /// (16 unless the source asked us to slow down).
    pub fn source_limit(&self, plugin_id: &str) -> usize {
        self.sources.limit_of(plugin_id)
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub(crate) fn emit(&self, e: DownloadEvent) {
        let _ = self.tx.send(e);
    }

    /// Give the manager the plugin store, so a refused (403/410) stream link can
    /// be thrown away and a fresh one asked for. Set once at start-up; without
    /// it a retry asks the matcher for a source other than the refused one.
    pub fn set_plugin_store(&self, store: Arc<dyn PluginStore>) {
        let _ = self.plugin_store.set(store);
    }

    /// Throw away the plugin's cached link for this stream (every quality),
    /// like the player does after a stream error.
    async fn drop_cached_stream(&self, stream: &ResolvedStream) {
        let Some(store) = self.plugin_store.get() else {
            return;
        };
        if stream.origin != StreamOrigin::Remote {
            return;
        }
        for q in ["low", "normal", "high", "lossless"] {
            let key = format!("stream:{}:{q}", stream.source_ref);
            if let Err(e) = store.cache_delete(&stream.plugin_id, &key).await {
                tracing::debug!(error = %e, "could not drop the cached stream link");
            }
        }
    }

    /// Once per run: a finished file whose extension doesn't match its real
    /// bytes (a webm saved as .m4a, or ".bin") gets the right extension, the
    /// row is updated and a `.lrc` sidecar moves along. Reads 16 bytes a file.
    async fn repair_extensions(&self) {
        if self
            .repaired
            .swap(true, std::sync::atomic::Ordering::SeqCst)
        {
            return;
        }
        if let Err(e) = self.requeue_missing_files().await {
            tracing::warn!("could not look for missing files: {e}");
        }
        let Ok(rows) = self.devices.downloads(Some(DownloadStatus::Done)).await else {
            self.repaired
                .store(false, std::sync::atomic::Ordering::SeqCst);
            return;
        };
        for mut d in rows {
            let Some(old) = d.file_path.clone() else {
                continue;
            };
            let old_path = PathBuf::from(&old);
            let Some(real) = sniff_ext(&old_path) else {
                continue;
            };
            let current = old_path.extension().and_then(|e| e.to_str()).unwrap_or("");
            if same_container(current, real) {
                continue;
            }
            // A file a player is reading through the relay stays where it is.
            if self.relay.has_readers(&d.track_id) {
                continue;
            }
            let new_path = old_path.with_extension(real);
            if new_path.exists() || tokio::fs::rename(&old_path, &new_path).await.is_err() {
                continue;
            }
            let (old_lrc, new_lrc) = (
                old_path.with_extension("lrc"),
                new_path.with_extension("lrc"),
            );
            if old_lrc != new_lrc && old_lrc.is_file() && !new_lrc.exists() {
                let _ = tokio::fs::rename(&old_lrc, &new_lrc).await;
            }
            d.file_path = Some(new_path.to_string_lossy().to_string());
            if let Some(f) = format_for_ext(real) {
                d.format = Some(f);
            }
            if let Err(e) = self.devices.upsert_download(&d).await {
                tracing::warn!(
                    "could not save the repaired file name of {}: {e}",
                    d.track_id
                );
                let _ = tokio::fs::rename(&new_path, &old_path).await;
            } else {
                tracing::info!(
                    "repaired file extension of {}: .{current} -> .{real}",
                    d.track_id
                );
            }
        }
    }

    /// Is it too soon to look this song up again?
    fn waits(&self, id: &SereneId) -> bool {
        self.lock()
            .not_before
            .get(id)
            .is_some_and(|t| *t > Instant::now())
    }

    /// A normal download of this song is running right now.
    pub(crate) fn is_downloading(&self, id: &SereneId) -> bool {
        self.lock().active.contains_key(id)
    }

    pub(crate) fn conditions(&self) -> DeviceConditions {
        self.lock().conditions
    }

    fn part_path(&self, id: &SereneId) -> PathBuf {
        self.download_dir.join(format!("{id}.part"))
    }

    async fn remove_file_quiet(path: &Path) {
        if let Err(e) = tokio::fs::remove_file(path).await {
            if e.kind() != std::io::ErrorKind::NotFound {
                tracing::warn!("could not delete {}: {e}", path.display());
            }
        }
    }

    /// Delete a finished song's file with the lyrics kept beside it.
    async fn remove_song_file(path: &str) {
        let p = Path::new(path);
        Self::remove_file_quiet(p).await;
        Self::remove_file_quiet(&crate::local_lyrics::sidecar_path(p)).await;
    }

    /// Write the row of a running download. What a person or a play may have
    /// changed meanwhile (who asked for it, mobile data, last played) is taken
    /// from the stored row. False: the row is gone (cancelled); nothing written.
    async fn save_running(&self, item: &mut DownloadItem) -> Result<bool> {
        let Some(now) = self.devices.download(&item.track_id).await? else {
            return Ok(false);
        };
        item.origin = now.origin;
        item.smart_reason = now.smart_reason;
        item.allow_mobile = now.allow_mobile;
        item.last_played_at = now.last_played_at;
        item.requested_at = now.requested_at;
        self.devices.upsert_download(item).await?;
        Ok(true)
    }

    /// Nothing runs at the start of a queue run: a row that still says
    /// "downloading" is from an app that was closed in the middle.
    async fn requeue_interrupted(&self) -> Result<()> {
        for mut d in self
            .devices
            .downloads(Some(DownloadStatus::Downloading))
            .await?
        {
            if !self.is_downloading(&d.track_id) {
                d.status = DownloadStatus::Queued;
                self.devices.upsert_download(&d).await?;
            }
        }
        Ok(())
    }

    /// Once per run: a finished song whose file is gone is no longer counted.
    /// One the person asked for is saved again.
    async fn requeue_missing_files(&self) -> Result<()> {
        for mut d in self.devices.downloads(Some(DownloadStatus::Done)).await? {
            if has_file(&d) || self.relay.has_readers(&d.track_id) {
                continue;
            }
            tracing::info!("the file of {} is gone", d.track_id);
            if d.origin == DownloadOrigin::Manual {
                reset_for_download(&mut d);
                self.devices.upsert_download(&d).await?;
            } else {
                self.devices.delete_download(&d.track_id).await?;
                self.emit(DownloadEvent::Removed {
                    track_id: d.track_id.clone(),
                });
            }
        }
        Ok(())
    }

    /// Stop the download of this song if one is running and wait until it lets go of the file.
    async fn stop_active(&self, id: &SereneId) {
        let token = self.lock().active.get(id).cloned();
        let Some(token) = token else { return };
        token.cancel();
        for _ in 0..300 {
            if !self.lock().active.contains_key(id) {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }

    /// Why songs are not saved now, for the log; only when it changed.
    fn say_waiting(&self, waiting: &BTreeMap<&'static str, u32>) {
        let say: Vec<String> = waiting
            .iter()
            .map(|(why, n)| format!("{why}: {n}"))
            .collect();
        let say = say.join(", ");
        let mut said = self.said_waiting.lock().unwrap_or_else(|e| e.into_inner());
        if *said != say {
            if !say.is_empty() {
                tracing::info!("songs wait to be saved ({say})");
            }
            *said = say;
        }
    }

    async fn usage(&self) -> Result<StorageUsage> {
        let rules = self.devices.download_rules().await?;
        let mut u = StorageUsage {
            limit_bytes: rules.storage_limit_mb as u64 * MB,
            ..Default::default()
        };
        for d in self.devices.downloads(Some(DownloadStatus::Done)).await? {
            match d.origin {
                DownloadOrigin::Manual => u.manual_bytes += size_of(&d),
                DownloadOrigin::Smart if is_cache(&d) => u.cache_bytes += size_of(&d),
                DownloadOrigin::Smart => u.smart_bytes += size_of(&d),
            }
            u.files += 1;
        }
        let dir = self.download_dir.clone();
        u.cache_bytes += tokio::task::spawn_blocking(move || half_saved_bytes(&dir))
            .await
            .unwrap_or(0);
        u.mobile_bytes_this_month = self.devices.mobile_usage(&current_month()).await?;
        Ok(u)
    }

    pub(crate) async fn emit_storage(&self) {
        if let Ok(usage) = self.usage().await {
            self.emit(DownloadEvent::Storage { usage });
        }
    }

    // ----- manual requests -------------------------------------------------

    async fn queue_manual(
        &self,
        ids: &[SereneId],
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        let rules = self.devices.download_rules().await?;
        let cond = self.conditions();
        if rules.network == NetworkPolicy::WifiOnly
            && cond.network == NetworkKind::Mobile
            && !allow_mobile
        {
            return Ok(DownloadRequestOutcome {
                needs_mobile_confirmation: true,
                ..Default::default()
            });
        }
        let mut out = DownloadRequestOutcome::default();
        let mut seen = HashSet::new();
        for id in ids.iter().filter(|i| seen.insert((*i).clone())) {
            self.library
                .track(id)
                .await?
                .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
            if self.devices.local_file_for_track(id).await?.is_some() {
                out.already_downloaded += 1;
                continue;
            }
            match self.devices.download(id).await? {
                Some(mut d) => {
                    d.origin = DownloadOrigin::Manual;
                    d.smart_reason = None;
                    d.allow_mobile |= allow_mobile;
                    self.lock().not_before.remove(id);
                    if d.status == DownloadStatus::Done && has_file(&d) {
                        out.already_downloaded += 1;
                    } else {
                        if d.status == DownloadStatus::Done {
                            reset_for_download(&mut d);
                        }
                        if d.status == DownloadStatus::Failed {
                            d.status = DownloadStatus::Queued;
                            d.attempts = 0;
                            d.last_error = None;
                        }
                        out.queued += 1;
                    }
                    self.devices.upsert_download(&d).await?;
                }
                None => {
                    self.devices
                        .upsert_download(&DownloadItem {
                            allow_mobile,
                            ..new_item(id, DownloadOrigin::Manual, None)
                        })
                        .await?;
                    out.queued += 1;
                    self.emit(DownloadEvent::Queued {
                        track_id: id.clone(),
                    });
                }
            }
        }
        Ok(out)
    }

    // ----- eviction --------------------------------------------------------

    /// Remove smart downloads until the done files fit the limit. Manual, smart
    /// and cached files all count towards the limit. Order: recently played
    /// cache first (fewest plays in the last 14 days, then oldest played), then
    /// other smart songs no longer wanted (when `wanted` is known), then the
    /// rest, oldest played first. "played" songs count as wanted. Manual
    /// downloads are never touched. Returns (count, freed bytes).
    pub(crate) async fn evict(
        &self,
        rules: &DownloadRules,
        wanted: Option<&HashSet<SereneId>>,
    ) -> Result<(u32, u64)> {
        let _one_at_a_time = self.evicting.lock().await;
        let limit = rules.storage_limit_mb as u64 * MB;
        let done = self.devices.downloads(Some(DownloadStatus::Done)).await?;
        let mut total: u64 = done.iter().map(size_of).sum();
        if total <= limit {
            return Ok((0, 0));
        }
        let since = window_start(&local_today());
        // (tier, plays in the window, last played) decides the order.
        let mut smart: Vec<((u8, u32, i64), DownloadItem)> = Vec::new();
        // A song a player is reading through the relay right now stays.
        for d in done
            .into_iter()
            .filter(|d| d.origin == DownloadOrigin::Smart && !self.relay.has_readers(&d.track_id))
        {
            let last = d.last_played_at.or(d.completed_at).unwrap_or(0);
            let key = if is_cache(&d) {
                let plays: u32 = self
                    .devices
                    .play_days(&d.track_id, &since)
                    .await?
                    .iter()
                    .sum();
                (0, plays, last)
            } else if is_played(&d) || wanted.is_some_and(|w| w.contains(&d.track_id)) {
                (2, 0, last)
            } else {
                (1, 0, last)
            };
            smart.push((key, d));
        }
        smart.sort_by_key(|(k, _)| *k);
        let (mut count, mut freed) = (0u32, 0u64);
        for (_, d) in smart {
            if total <= limit {
                break;
            }
            let b = size_of(&d);
            if let Some(p) = &d.file_path {
                Self::remove_song_file(p).await;
            }
            self.devices.delete_download(&d.track_id).await?;
            self.emit(DownloadEvent::Removed {
                track_id: d.track_id.clone(),
            });
            total = total.saturating_sub(b);
            count += 1;
            freed += b;
        }
        if count > 0 {
            self.emit_storage().await;
        }
        Ok((count, freed))
    }

    // ----- recently played cache --------------------------------------------

    /// Remove cached songs not played for 14 days (file, partial file and row)
    /// and forget play-day rows older than the window. Songs that became
    /// "played" downloads never expire. Returns how many songs went.
    async fn expire_cache(&self, now: UnixMs, today: &str) -> Result<u32> {
        let cutoff = now - CACHE_DAYS * DAY_MS;
        let mut removed = 0;
        for d in self
            .devices
            .downloads(None)
            .await?
            .into_iter()
            .filter(is_cache)
        {
            if d.last_played_at.unwrap_or(d.requested_at) >= cutoff {
                continue;
            }
            self.stop_active(&d.track_id).await;
            if let Some(p) = &d.file_path {
                Self::remove_song_file(p).await;
            }
            Self::remove_file_quiet(&self.part_path(&d.track_id)).await;
            self.devices.delete_download(&d.track_id).await?;
            self.emit(DownloadEvent::Removed {
                track_id: d.track_id.clone(),
            });
            removed += 1;
        }
        self.devices.prune_play_days(&window_start(today)).await?;
        if removed > 0 {
            self.emit_storage().await;
        }
        Ok(removed)
    }

    /// A listen ended at `now` (local day `today`, "YYYY-MM-DD"). The trait
    /// method [`Downloads::record_listen`] calls this with the real clock.
    pub async fn record_listen_at(
        &self,
        track_id: &SereneId,
        listened_ms: u64,
        duration_ms: Option<u64>,
        private: bool,
        now: UnixMs,
        today: &str,
    ) -> Result<()> {
        let counts = play_counts(listened_ms, duration_ms);
        let rules = self.devices.download_rules().await?;
        let row = self.devices.download(track_id).await?;
        if !counts || !rules.enabled {
            if row.is_some() {
                self.devices.touch_download(track_id, now).await?;
            }
            return Ok(());
        }
        // The play counts: a song the relay still holds as temporary is kept.
        self.relay_mark_counted_impl(track_id);
        self.expire_cache(now, today).await?;
        if !private {
            self.devices.add_play_day(track_id, today).await?;
        }
        match self.devices.download(track_id).await? {
            None => {
                // The relay is saving this song while it streams: no second download.
                if self.relay.covers(track_id) {
                    return Ok(());
                }
                if self.devices.local_file_for_track(track_id).await?.is_some()
                    || self.library.track(track_id).await?.is_none()
                {
                    return Ok(());
                }
                self.devices
                    .upsert_download(&DownloadItem {
                        last_played_at: Some(now),
                        requested_at: now,
                        ..new_item(track_id, DownloadOrigin::Smart, Some(REASON_CACHE.into()))
                    })
                    .await?;
                self.emit(DownloadEvent::Queued {
                    track_id: track_id.clone(),
                });
            }
            Some(mut d) => {
                d.last_played_at = Some(now);
                if is_cache(&d) && d.status == DownloadStatus::Failed && retry_allowed(&d, now) {
                    d.status = DownloadStatus::Queued;
                    d.attempts = 0;
                    d.last_error = None;
                    self.emit(DownloadEvent::Queued {
                        track_id: track_id.clone(),
                    });
                }
                if is_cache(&d) && !private {
                    let since = window_start(today);
                    let days = self.devices.play_days(track_id, &since).await?;
                    if meets_promotion(&days) {
                        d.smart_reason = Some(REASON_PLAYED.into());
                    }
                }
                self.devices.upsert_download(&d).await?;
            }
        }
        Ok(())
    }

    /// The one-time step of 0.4.0: smart downloads are turned on for everyone,
    /// the first time free space is known. Someone who had them off gets the
    /// recommended size too; someone who had them on keeps their size. The two
    /// "recent" switches are turned off for both. Runs once per install.
    async fn ensure_smart_on(&self) -> Result<()> {
        let Some(free) = self.conditions().free_bytes else {
            return Ok(());
        };
        let mut done = self.smart_on.lock().await;
        if *done {
            return Ok(());
        }
        if self.library.device_setting(SMART_ON_KEY).await?.is_none() {
            let mut rules = self.devices.download_rules().await?;
            if !rules.enabled {
                rules.enabled = true;
                rules.storage_limit_mb = recommended_mb_for_free(free);
            }
            rules.include_recent_playlists = false;
            rules.include_recent_albums = false;
            self.devices.set_download_rules(&rules).await?;
            self.library
                .set_device_setting(SMART_ON_KEY, &serde_json::json!(true))
                .await?;
        }
        *done = true;
        Ok(())
    }

    // ----- one download ----------------------------------------------------

    async fn fail_item(&self, id: &SereneId, error: String) -> Result<()> {
        // The row may be gone (cancel/remove): don't bring it back.
        let Some(mut d) = self.devices.download(id).await? else {
            return Ok(());
        };
        // `Network(..)` prints with a prefix; the refused message is stored as is.
        let error = if error.contains(REFUSED_ERROR) {
            REFUSED_ERROR.to_string()
        } else {
            error
        };
        d.attempts += 1;
        d.last_error = Some(error.clone());
        let terminal = d.attempts >= MAX_ATTEMPTS;
        d.status = if terminal {
            DownloadStatus::Failed
        } else {
            DownloadStatus::Queued
        };
        if terminal {
            d.completed_at = Some(now_ms());
        }
        self.devices.upsert_download(&d).await?;
        if terminal {
            self.emit(DownloadEvent::Failed {
                track_id: id.clone(),
                error,
            });
        }
        Ok(())
    }

    async fn run_item(
        &self,
        mut item: DownloadItem,
        rules: &DownloadRules,
        global: &CancellationToken,
    ) -> Result<RunEnd> {
        let id = item.track_id.clone();
        let Some(track) = self.library.track(&id).await? else {
            item.attempts = MAX_ATTEMPTS;
            item.status = DownloadStatus::Failed;
            item.last_error = Some("song not found".into());
            self.devices.upsert_download(&item).await?;
            self.emit(DownloadEvent::Failed {
                track_id: id,
                error: "song not found".into(),
            });
            return Ok(RunEnd::Finished);
        };
        // The relay may have saved it while this was waiting in the queue.
        match self.devices.download(&id).await? {
            Some(d) if d.status == DownloadStatus::Done && has_file(&d) => {
                return Ok(RunEnd::Finished);
            }
            // Paused or cancelled just now.
            Some(d) if d.status == DownloadStatus::Paused => return Ok(RunEnd::Finished),
            None => return Ok(RunEnd::Finished),
            Some(_) => {}
        }
        let token = global.child_token();
        self.lock().active.insert(id.clone(), token.clone());
        item.status = DownloadStatus::Downloading;
        let result = match self.save_running(&mut item).await {
            Ok(true) => {
                self.download_file(&mut item, &track, rules, &token, global)
                    .await
            }
            Ok(false) => Ok(Outcome::Aborted),
            Err(e) => Err(e),
        };
        self.lock().active.remove(&id);
        let mut end = RunEnd::Finished;
        match result {
            Ok(Outcome::Done) => {
                if let Some(p) = &item.plugin_id {
                    self.sources.succeeded(p);
                }
                self.evict(rules, None).await?;
            }
            Ok(Outcome::Throttled(wait)) => {
                if let Some(mut d) = self.devices.download(&id).await? {
                    d.status = DownloadStatus::Queued;
                    d.bytes_done = item.bytes_done;
                    self.devices.upsert_download(&d).await?;
                }
                end = RunEnd::Retry(wait);
            }
            Ok(Outcome::NotFound { error, counts }) => {
                tracing::info!("no link for {id} to download (counts={counts}): {error}");
                let wait = if counts {
                    self.fail_item(&id, error).await?;
                    LOOKUP_AGAIN
                } else {
                    if let Some(mut d) = self.devices.download(&id).await? {
                        d.status = DownloadStatus::Queued;
                        self.devices.upsert_download(&d).await?;
                    }
                    NO_ANSWER_AGAIN
                };
                self.lock()
                    .not_before
                    .insert(id.clone(), Instant::now() + wait);
            }
            Ok(Outcome::Paused) => {
                if let Some(mut d) = self.devices.download(&id).await? {
                    // Resumed again already: back in line.
                    d.status = if self.lock().paused {
                        DownloadStatus::Paused
                    } else {
                        DownloadStatus::Queued
                    };
                    d.bytes_done = item.bytes_done;
                    self.devices.upsert_download(&d).await?;
                }
            }
            Ok(Outcome::Aborted) => {
                Self::remove_file_quiet(&self.part_path(&id)).await;
                self.devices.delete_download(&id).await?;
            }
            Ok(Outcome::Blocked(b)) => {
                if let Some(mut d) = self.devices.download(&id).await? {
                    d.status = b.status;
                    d.bytes_done = item.bytes_done;
                    self.devices.upsert_download(&d).await?;
                }
                self.emit(DownloadEvent::Waiting {
                    reason: b.reason.into(),
                });
            }
            Err(e) => {
                tracing::warn!("download of {id} failed: {e}");
                let refused = matches!(&e, SereneError::Network(m) if m == REFUSED_ERROR);
                self.fail_item(&id, e.to_string()).await?;
                // A refused link is asked for again at once, until the attempts run out.
                if refused
                    && self
                        .devices
                        .download(&id)
                        .await?
                        .is_some_and(|d| d.status == DownloadStatus::Queued)
                {
                    end = RunEnd::Retry(Duration::ZERO);
                }
            }
        }
        Ok(end)
    }

    async fn request(&self, stream: &ResolvedStream, from: u64) -> Result<reqwest::Response> {
        let mut req = self.client.get(&stream.url);
        // Audio is saved byte for byte: never let a server compress the body
        // (a compressed body breaks `Range` resumes and fails to decode).
        if !stream
            .headers
            .iter()
            .any(|(k, _)| k.eq_ignore_ascii_case("accept-encoding"))
        {
            req = req.header("Accept-Encoding", "identity");
        }
        for (k, v) in &stream.headers {
            req = req.header(k, v);
        }
        if from > 0 {
            req = req.header("Range", format!("bytes={from}-"));
        }
        req.send()
            .await
            .map_err(|e| SereneError::Network(e.to_string()))
    }

    async fn download_file(
        &self,
        item: &mut DownloadItem,
        track: &Track,
        rules: &DownloadRules,
        token: &CancellationToken,
        global: &CancellationToken,
    ) -> Result<Outcome> {
        let id = track.id.clone();
        let stopped = |token: &CancellationToken| {
            if token.is_cancelled() && !global.is_cancelled() {
                Outcome::Aborted
            } else {
                Outcome::Paused
            }
        };
        let refused_before = self.lock().refused.get(&id).cloned();
        let turn = tokio::select! {
            _ = token.cancelled() => return Ok(stopped(token)),
            t = self.lookups.acquire() => t.map_err(|_| SereneError::Cancelled)?,
        };
        let found = match refused_before {
            // No plugin store to clear the cached link: ask for another source.
            Some(pair) if self.plugin_store.get().is_none() => {
                match self
                    .matcher
                    .resolve_excluding(track, rules.quality, &[pair])
                    .await
                {
                    Ok(s) => Ok(s),
                    Err(_) => self.matcher.resolve(track, rules.quality).await,
                }
            }
            _ => self.matcher.resolve(track, rules.quality).await,
        };
        drop(turn);
        let stream = match found {
            Ok(s) => s,
            Err(e) => {
                let lost = matches!(
                    e,
                    SereneError::Network(_)
                        | SereneError::Plugin {
                            code: PluginErrorCode::Timeout
                                | PluginErrorCode::Network
                                | PluginErrorCode::RateLimited,
                            ..
                        }
                );
                return Ok(Outcome::NotFound {
                    error: e.to_string(),
                    counts: !lost && self.conditions().network != NetworkKind::None,
                });
            }
        };
        if stream.url.starts_with("file://") {
            return Err(SereneError::InvalidInput(
                "this song is already on the device".into(),
            ));
        }
        // Wait for a free slot of this source (it may have been slowed down).
        let _slot = loop {
            let freed = self.sources.freed.notified();
            tokio::pin!(freed);
            freed.as_mut().enable();
            if self.sources.try_take(&stream.plugin_id) {
                break SourceSlot {
                    limits: self.sources.clone(),
                    plugin: stream.plugin_id.to_string(),
                };
            }
            tokio::select! {
                _ = token.cancelled() => return Ok(stopped(token)),
                _ = freed => {}
            }
        };
        tokio::fs::create_dir_all(&self.download_dir)
            .await
            .map_err(|e| SereneError::Storage(e.to_string()))?;
        let part = self.part_path(&id);
        let mut existing = tokio::fs::metadata(&part)
            .await
            .map(|m| m.len())
            .unwrap_or(0);

        // The rest of another upload does not fit behind this start.
        if existing > 0
            && item.source_ref.as_deref().is_some_and(|r| {
                r != stream.source_ref || item.plugin_id.as_ref() != Some(&stream.plugin_id)
            })
        {
            tracing::info!("download of {id} starts again: another source than before");
            Self::remove_file_quiet(&part).await;
            existing = 0;
        }

        let mut resp = tokio::select! {
            _ = token.cancelled() => return Ok(stopped(token)),
            r = self.request(&stream, existing) => match r {
                Ok(r) => r,
                // No connection at all: not the song's fault.
                Err(e) => return Ok(Outcome::NotFound {
                    error: e.to_string(),
                    counts: false,
                }),
            },
        };
        if existing > 0 && resp.status().as_u16() == 206 {
            // Another size: another file (another quality, or made anew).
            let now = resp
                .headers()
                .get("content-range")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.rsplit('/').next())
                .and_then(|t| t.trim().parse::<u64>().ok());
            if item.source_ref.is_some()
                && now.is_some()
                && item.bytes_total.is_some()
                && now != item.bytes_total
            {
                tracing::info!("download of {id} starts again: the file's size changed");
                Self::remove_file_quiet(&part).await;
                existing = 0;
                resp = self.request(&stream, 0).await?;
            }
        }
        if resp.status().as_u16() == 416 && existing > 0 {
            // The partial file is not usable: start again.
            Self::remove_file_quiet(&part).await;
            existing = 0;
            resp = self.request(&stream, 0).await?;
        }
        let status = resp.status();
        if matches!(status.as_u16(), 403 | 410) {
            // The link expired or was refused: forget it so the next try gets a
            // fresh one. Every one of these counts as an attempt.
            self.drop_cached_stream(&stream).await;
            self.lock().refused.insert(
                id.clone(),
                (stream.plugin_id.to_string(), stream.source_ref.clone()),
            );
            item.plugin_id = Some(stream.plugin_id.clone());
            return Err(SereneError::Network(REFUSED_ERROR.into()));
        }
        if status.as_u16() == 429 {
            self.sources.throttled(&stream.plugin_id);
            let wait = resp
                .headers()
                .get("retry-after")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.trim().parse::<u64>().ok())
                .map(Duration::from_secs)
                .unwrap_or(DEFAULT_RETRY_AFTER)
                .min(MAX_RETRY_AFTER);
            item.plugin_id = Some(stream.plugin_id.clone());
            return Ok(Outcome::Throttled(wait));
        }
        if !status.is_success() {
            return Err(SereneError::Network(format!("server answered {status}")));
        }
        let resumed = existing > 0 && status.as_u16() == 206;
        if resumed {
            // The bytes must carry on exactly where the partial file stops.
            let start = resp
                .headers()
                .get("content-range")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| crate::util::after_prefix(v.trim(), "bytes "))
                .and_then(|v| v.split('-').next())
                .and_then(|v| v.trim().parse::<u64>().ok());
            if start.is_some_and(|s| s != existing) {
                Self::remove_file_quiet(&part).await;
                return Err(SereneError::Network(
                    "the server resumed at the wrong place".into(),
                ));
            }
        }
        if !resumed {
            existing = 0;
        }
        let body_len = resp.content_length();
        let total = if resumed {
            resp.headers()
                .get("content-range")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.rsplit('/').next())
                .and_then(|t| t.trim().parse::<u64>().ok())
                .or(body_len.map(|l| l + existing))
        } else {
            body_len
        };
        let ext = stream
            .format
            .and_then(ext_for_format)
            .or_else(|| {
                resp.headers()
                    .get("content-type")
                    .and_then(|v| v.to_str().ok())
                    .and_then(ext_for_content_type)
            })
            .unwrap_or("bin");
        if let (Some(free), Some(t)) = (self.conditions().free_bytes, total) {
            if t.saturating_sub(existing) > free {
                return Err(SereneError::Storage("not enough free space".into()));
            }
        }

        item.plugin_id = Some(stream.plugin_id.clone());
        item.source_ref = Some(stream.source_ref.clone());
        item.format = stream.format;
        item.bitrate_kbps = stream.bitrate_kbps;
        item.bytes_total = total;
        item.bytes_done = existing;
        if !self.save_running(item).await? {
            return Ok(Outcome::Aborted);
        }

        let mut file = if resumed {
            tokio::fs::OpenOptions::new().append(true).open(&part).await
        } else {
            tokio::fs::File::create(&part).await
        }
        .map_err(|e| SereneError::Storage(e.to_string()))?;

        let mut body = resp.bytes_stream();
        let mut written = existing;
        let mut pending_mobile = 0u64;
        let mut last_flush = Instant::now();
        let mut early: Option<Outcome> = None;
        let started_at = existing;
        let mut body_broke = false;
        let copy: Result<()> = async {
            loop {
                let chunk = tokio::select! {
                    _ = token.cancelled() => {
                        early = Some(stopped(token));
                        break;
                    }
                    c = body.next() => c,
                };
                let Some(chunk) = chunk else { break };
                let chunk = match chunk {
                    Ok(c) => c,
                    Err(e) => {
                        body_broke = true;
                        return Err(SereneError::Network(describe_body_error(&e)));
                    }
                };
                file.write_all(&chunk)
                    .await
                    .map_err(|e| SereneError::Storage(e.to_string()))?;
                written += chunk.len() as u64;
                pending_mobile += chunk.len() as u64;
                if last_flush.elapsed() >= PROGRESS_EVERY {
                    last_flush = Instant::now();
                    item.bytes_done = written;
                    self.emit(DownloadEvent::Progress {
                        track_id: id.clone(),
                        bytes_done: written,
                        bytes_total: total,
                    });
                    let cond = self.conditions();
                    if cond.network == NetworkKind::Mobile && pending_mobile > 0 {
                        self.devices
                            .add_mobile_usage(&current_month(), pending_mobile)
                            .await?;
                    }
                    pending_mobile = 0;
                    if token.is_cancelled() {
                        continue;
                    }
                    if !self.save_running(item).await? {
                        early = Some(Outcome::Aborted);
                        break;
                    }
                    let used = self.devices.mobile_usage(&current_month()).await?;
                    // The rules of now: "Wi-Fi only" may have just been chosen.
                    let rules = self.devices.download_rules().await?;
                    if let Some(b) = blocked(&rules, &cond, used, item.origin, item.allow_mobile) {
                        early = Some(Outcome::Blocked(b));
                        break;
                    }
                }
            }
            Ok(())
        }
        .await;
        item.bytes_done = written;
        let _ = file.flush().await;
        drop(file);
        if pending_mobile > 0 && self.conditions().network == NetworkKind::Mobile {
            self.devices
                .add_mobile_usage(&current_month(), pending_mobile)
                .await?;
        }
        if let Err(e) = copy {
            // The connection dropped part-way (reqwest words this "error
            // decoding response body"). The partial file is kept and the
            // next request carries on from it; this is not a failed attempt
            // while bytes keep arriving.
            if body_broke && written > started_at {
                tracing::debug!("download of {id} was cut off at {written} bytes: {e}");
                return Ok(Outcome::Throttled(BODY_RETRY_WAIT));
            }
            return Err(e);
        }
        if let Some(o) = early {
            return Ok(o);
        }
        if let Some(t) = total {
            if written != t {
                return Err(SereneError::Network(format!(
                    "download ended early ({written} of {t} bytes)"
                )));
            }
        }

        // Finished: move into place, then tags and cover (never fatal).
        // The extension comes from the real bytes; the header/format is the fallback.
        let part_for_sniff = part.clone();
        let sniffed = tokio::task::spawn_blocking(move || sniff_ext(&part_for_sniff))
            .await
            .ok()
            .flatten();
        if sniffed.is_none() {
            // A 200 that is really an error page or JSON is never audio.
            let p = part.clone();
            let kind = tokio::task::spawn_blocking(move || crate::util::not_audio_kind(&p))
                .await
                .ok()
                .flatten();
            if let Some(kind) = kind {
                Self::remove_file_quiet(&part).await;
                item.bytes_done = 0;
                return Err(SereneError::Network(format!(
                    "the source sent {kind} instead of a song"
                )));
            }
        }
        let ext = sniffed.unwrap_or(ext);
        if let Some(f) = format_for_ext(ext) {
            if item
                .format
                .is_some_and(|old| ext_for_format(old) != Some(ext))
            {
                item.format = Some(f);
            }
        }
        self.lock().refused.remove(&id);
        let final_path = self.download_dir.join(format!("{id}.{ext}"));
        tokio::fs::rename(&part, &final_path)
            .await
            .map_err(|e| SereneError::Storage(e.to_string()))?;
        if ext == "webm" {
            // lofty can't tag webm: leave it as it is.
            tracing::debug!("no tags written for {id}: webm can't be tagged");
        } else {
            let cover = self.fetch_cover(track).await;
            let (p, t) = (final_path.clone(), track.clone());
            match tokio::task::spawn_blocking(move || tags::write_tags(&p, &t, cover)).await {
                Ok(Ok(())) => {}
                Ok(Err(e)) => tracing::warn!("could not write tags for {id}: {e}"),
                Err(e) => tracing::warn!("tag task failed for {id}: {e}"),
            }
        }
        crate::util::settle_on_disk(&final_path).await;
        self.note_loudness(&id, &final_path).await;
        let size = tokio::fs::metadata(&final_path)
            .await
            .map(|m| m.len())
            .unwrap_or(written);
        // Cancelled while finishing: undo.
        if token.is_cancelled() && !global.is_cancelled() {
            Self::remove_file_quiet(&final_path).await;
            return Ok(Outcome::Aborted);
        }
        let path_str = final_path.to_string_lossy().to_string();
        item.status = DownloadStatus::Done;
        item.file_path = Some(path_str.clone());
        item.bytes_total = Some(size);
        item.bytes_done = size;
        item.last_error = None;
        item.completed_at = Some(now_ms());
        if !self.save_running(item).await? {
            Self::remove_file_quiet(&final_path).await;
            return Ok(Outcome::Aborted);
        }
        self.emit(DownloadEvent::Progress {
            track_id: id.clone(),
            bytes_done: size,
            bytes_total: Some(size),
        });
        self.emit(DownloadEvent::Done {
            track_id: id,
            file_path: path_str,
        });
        self.emit_storage().await;
        Ok(Outcome::Done)
    }

    /// A finished file: keep the loudness its tag carries (ReplayGain / R128, a
    /// measured tag beats a catalog guess), or, with no tag, queue a measurement
    /// in the background. Never fatal and never on the play path.
    pub(crate) async fn note_loudness(&self, id: &SereneId, path: &Path) {
        let p = path.to_path_buf();
        let found = tokio::task::spawn_blocking(move || tags::read_loudness_lufs(&p))
            .await
            .ok()
            .flatten();
        if let Some(lufs) = found {
            self.store_loudness(id, lufs).await;
            return;
        }
        self.queue_loudness(id, path.to_path_buf(), true);
    }

    fn queue_loudness(&self, id: &SereneId, path: PathBuf, keep: bool) {
        let tx = self.loudness_tx.get_or_init(|| {
            let (tx, rx) = tokio::sync::mpsc::unbounded_channel();
            tokio::spawn(loudness_worker(self.me.clone(), rx));
            tx
        });
        let id = id.clone();
        let _ = tx.send(ToMeasure { id, path, keep });
    }

    /// A saved song is being heard: how loud it is all along goes in the log,
    /// so "the sound goes up and down" can be told from the song itself.
    pub(crate) fn log_loudness_of_saved(&self, id: &SereneId) {
        let (Some(m), Ok(h)) = (self.me.upgrade(), tokio::runtime::Handle::try_current()) else {
            return;
        };
        let id = id.clone();
        h.spawn(async move {
            if let Ok(Some(d)) = m.devices.download(&id).await
                && d.status == DownloadStatus::Done
                && let Some(path) = d.file_path
            {
                m.queue_loudness(&id, path.into(), false);
            }
        });
    }

    /// Keep a loudness on the library song (when it differs from what is there).
    async fn store_loudness(&self, id: &SereneId, lufs: f32) {
        match self.library.track(id).await {
            Ok(Some(mut t)) if t.loudness_lufs.is_none_or(|old| (old - lufs).abs() > 0.05) => {
                t.loudness_lufs = Some(lufs);
                if let Err(e) = self.library.upsert_track(&t).await {
                    tracing::debug!("could not keep the loudness of {id}: {e}");
                }
            }
            _ => {}
        }
    }

    async fn fetch_cover(&self, track: &Track) -> Option<Cover> {
        let url = track.artwork_url.as_deref()?;
        let res = async {
            let resp = self
                .client
                .get(url)
                .timeout(Duration::from_secs(15))
                .send()
                .await?
                .error_for_status()?;
            let data = resp.bytes().await?.to_vec();
            Ok::<_, reqwest::Error>(data)
        }
        .await;
        match res {
            Ok(data) if data.is_empty() => None,
            Ok(data) => {
                let mime = tags::sniff_mime(&data);
                Some(Cover { data, mime })
            }
            Err(e) => {
                tracing::warn!("cover download failed for {}: {e}", track.id);
                None
            }
        }
    }

    // ----- smart pass ------------------------------------------------------

    /// Songs the smart pass wants: those played often enough to stay
    /// ("played" rows), then liked songs and daily mixes when switched on.
    /// Hidden songs and songs already on the device as local files are left out.
    /// The mixes are made from what is played on every device. A phone has less
    /// room than a PC, so it leaves out the songs that are mostly played on
    /// another device; a PC saves them all.
    async fn usually_played_elsewhere(&self) -> Result<HashSet<SereneId>> {
        if !cfg!(target_os = "android") {
            return Ok(HashSet::new());
        }
        let range = TimeRange {
            from: Some(now_ms() - ELSEWHERE_DAYS * DAY_MS),
            to: None,
        };
        let plays = self.library.play_events(range, true).await?;
        Ok(mostly_elsewhere(&plays, &self.library.device_id()))
    }

    async fn wanted_set(
        &self,
        rules: &DownloadRules,
        existing: &[DownloadItem],
    ) -> Result<Vec<(SereneId, String)>> {
        let mut wanted: Vec<(SereneId, String)> = existing
            .iter()
            .filter(|d| is_played(d))
            .map(|d| (d.track_id.clone(), REASON_PLAYED.to_string()))
            .collect();
        if rules.include_liked {
            let n = self.library.liked_count().await?.max(1);
            for l in self
                .library
                .liked_tracks(Page {
                    limit: n,
                    offset: 0,
                })
                .await?
            {
                wanted.push((l.track.id, "liked".into()));
            }
        }
        if rules.include_daily_mixes {
            let elsewhere = self.usually_played_elsewhere().await?;
            for m in self
                .library
                .mixes()
                .await?
                .into_iter()
                .filter(|m| m.kind == MixKind::Daily)
            {
                wanted.extend(
                    m.tracks
                        .into_iter()
                        .filter(|t| !elsewhere.contains(&t.id))
                        .map(|t| (t.id, format!("mix:{}", m.id))),
                );
            }
        }
        let mut seen = HashSet::new();
        wanted.retain(|(id, _)| seen.insert(id.clone()));
        let mut out = Vec::with_capacity(wanted.len());
        for (id, reason) in wanted {
            if self.library.is_track_hidden(&id).await?
                || self.devices.local_file_for_track(&id).await?.is_some()
            {
                continue;
            }
            out.push((id, reason));
        }
        Ok(out)
    }
}

#[async_trait]
impl Downloads for DownloadManager {
    async fn download_tracks(
        &self,
        track_ids: &[SereneId],
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        self.queue_manual(track_ids, allow_mobile).await
    }

    async fn download_album(
        &self,
        album_id: &SereneId,
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        self.library
            .album(album_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("album {album_id}")))?;
        let ids: Vec<SereneId> = self
            .library
            .album_tracks(album_id)
            .await?
            .into_iter()
            .map(|t| t.id)
            .collect();
        self.queue_manual(&ids, allow_mobile).await
    }

    async fn download_playlist(
        &self,
        playlist_id: &SereneId,
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        self.library
            .playlist(playlist_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("playlist {playlist_id}")))?;
        let ids: Vec<SereneId> = self
            .library
            .playlist_items(playlist_id)
            .await?
            .into_iter()
            .map(|i| i.track.id)
            .collect();
        self.queue_manual(&ids, allow_mobile).await
    }

    async fn remove(&self, track_id: &SereneId) -> Result<()> {
        let d = self
            .devices
            .download(track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("download {track_id}")))?;
        self.stop_active(track_id).await;
        if let Some(p) = &d.file_path {
            Self::remove_song_file(p).await;
        }
        Self::remove_file_quiet(&self.part_path(track_id)).await;
        self.devices.delete_download(track_id).await?;
        self.emit(DownloadEvent::Removed {
            track_id: track_id.clone(),
        });
        self.emit_storage().await;
        Ok(())
    }

    async fn cancel(&self, track_id: &SereneId) -> Result<()> {
        let d = self
            .devices
            .download(track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("download {track_id}")))?;
        if d.status == DownloadStatus::Done {
            return Err(SereneError::InvalidInput(
                "already downloaded; use remove".into(),
            ));
        }
        self.stop_active(track_id).await;
        Self::remove_file_quiet(&self.part_path(track_id)).await;
        self.devices.delete_download(track_id).await?;
        self.emit(DownloadEvent::Removed {
            track_id: track_id.clone(),
        });
        Ok(())
    }

    async fn pause_all(&self) -> Result<()> {
        {
            let mut st = self.lock();
            st.paused = true;
            st.global.cancel();
        }
        for d in self.devices.downloads(None).await? {
            // As it is now: it may have finished since the list was read.
            let Some(mut d) = self.devices.download(&d.track_id).await? else {
                continue;
            };
            if matches!(
                d.status,
                DownloadStatus::Queued | DownloadStatus::Downloading | DownloadStatus::WaitingWifi
            ) {
                d.status = DownloadStatus::Paused;
                self.devices.upsert_download(&d).await?;
            }
        }
        Ok(())
    }

    async fn resume_all(&self) -> Result<()> {
        {
            let mut st = self.lock();
            st.paused = false;
            st.resumed = true;
            st.global = CancellationToken::new();
        }
        for mut d in self.devices.downloads(Some(DownloadStatus::Paused)).await? {
            d.status = DownloadStatus::Queued;
            self.devices.upsert_download(&d).await?;
        }
        Ok(())
    }

    async fn list(&self, status: Option<DownloadStatus>) -> Result<Vec<DownloadItem>> {
        self.devices.downloads(status).await
    }

    async fn rules(&self) -> Result<DownloadRules> {
        self.devices.download_rules().await
    }

    async fn set_rules(&self, rules: DownloadRules) -> Result<()> {
        if ![7, 14, 30].contains(&rules.recent_days) {
            return Err(SereneError::InvalidInput(
                "recent_days must be 7, 14 or 30".into(),
            ));
        }
        if rules.storage_limit_mb == 0 {
            return Err(SereneError::InvalidInput(
                "storage limit must be above 0".into(),
            ));
        }
        self.devices.set_download_rules(&rules).await
    }

    async fn set_conditions(&self, conditions: DeviceConditions) -> Result<()> {
        self.lock().conditions = conditions;
        self.relay
            .set_mobile(conditions.network == NetworkKind::Mobile);
        if conditions.free_bytes.is_some() {
            self.ensure_smart_on().await?;
        }
        Ok(())
    }

    async fn run_smart_pass(&self) -> Result<SmartPassReport> {
        self.repair_extensions().await;
        self.ensure_smart_on().await?;
        let rules = self.devices.download_rules().await?;
        if !rules.enabled {
            return Ok(SmartPassReport {
                blocked_reason: Some("smart downloads off".into()),
                ..Default::default()
            });
        }
        // Expiry only deletes local files, so it runs even when downloading is blocked.
        self.expire_cache(now_ms(), &local_today()).await?;
        let cond = self.conditions();
        let used = self.devices.mobile_usage(&current_month()).await?;
        if let Some(b) = blocked(&rules, &cond, used, DownloadOrigin::Smart, false) {
            return Ok(SmartPassReport {
                blocked_reason: Some(b.reason.into()),
                ..Default::default()
            });
        }
        let all = self.devices.downloads(None).await?;
        let wanted = self.wanted_set(&rules, &all).await?;
        let wanted_ids: HashSet<SereneId> = wanted.iter().map(|(i, _)| i.clone()).collect();
        let mut report = SmartPassReport {
            wanted: wanted.len() as u32,
            ..Default::default()
        };
        let existing: HashMap<SereneId, DownloadItem> = all
            .iter()
            .map(|d| (d.track_id.clone(), d.clone()))
            .collect();

        // Smart songs nobody wants any more and that never started: drop.
        // Cached and "played" songs are never dropped here.
        let mut dropped: HashSet<SereneId> = HashSet::new();
        for d in all.iter().filter(|d| {
            d.origin == DownloadOrigin::Smart
                && !is_cache(d)
                && !is_played(d)
                && !wanted_ids.contains(&d.track_id)
                && matches!(
                    d.status,
                    DownloadStatus::Queued | DownloadStatus::WaitingWifi | DownloadStatus::Failed
                )
        }) {
            Self::remove_file_quiet(&self.part_path(&d.track_id)).await;
            self.devices.delete_download(&d.track_id).await?;
            self.emit(DownloadEvent::Removed {
                track_id: d.track_id.clone(),
            });
            dropped.insert(d.track_id.clone());
        }

        // Queue what is missing, in priority order, while it should fit.
        let done: Vec<&DownloadItem> = all
            .iter()
            .filter(|d| d.status == DownloadStatus::Done)
            .collect();
        let done_bytes: u64 = done.iter().map(|d| size_of(d)).sum();
        let estimate = if done.is_empty() {
            DEFAULT_TRACK_BYTES
        } else {
            (done_bytes / done.len() as u64).max(1)
        };
        let limit = rules.storage_limit_mb as u64 * MB;
        let in_flight = all
            .iter()
            .filter(|d| d.status != DownloadStatus::Done && !dropped.contains(&d.track_id))
            .count() as u64;
        let mut projected = done_bytes + in_flight * estimate;
        for (id, reason) in &wanted {
            if let Some(d) = existing.get(id) {
                // A cached song that is now wanted for another reason stays.
                if is_cache(d) && reason != REASON_PLAYED && d.status != DownloadStatus::Downloading
                {
                    let Some(mut d) = self.devices.download(id).await? else {
                        continue;
                    };
                    d.smart_reason = Some(reason.clone());
                    self.devices.upsert_download(&d).await?;
                }
                // A song that failed is tried again after a while (a day when
                // the source refused it).
                if d.status == DownloadStatus::Failed
                    && d.origin == DownloadOrigin::Smart
                    && failed_long_ago(d, now_ms())
                {
                    let Some(mut d) = self.devices.download(id).await? else {
                        continue;
                    };
                    d.status = DownloadStatus::Queued;
                    d.attempts = 0;
                    d.last_error = None;
                    self.devices.upsert_download(&d).await?;
                    self.emit(DownloadEvent::Queued {
                        track_id: id.clone(),
                    });
                    report.queued += 1;
                }
                continue;
            }
            if projected + estimate > limit {
                continue;
            }
            projected += estimate;
            self.devices
                .upsert_download(&new_item(id, DownloadOrigin::Smart, Some(reason.clone())))
                .await?;
            self.emit(DownloadEvent::Queued {
                track_id: id.clone(),
            });
            report.queued += 1;
        }

        let (evicted, freed) = self.evict(&rules, Some(&wanted_ids)).await?;
        report.evicted = evicted;
        report.freed_bytes = freed;
        Ok(report)
    }

    async fn saving_now(&self) -> Result<u32> {
        // Held by whoever works through the queue: free means nobody does.
        if self.worker.try_lock().is_ok() || self.lock().paused {
            return Ok(0);
        }
        let rules = self.devices.download_rules().await?;
        let cond = self.conditions();
        let used = self.devices.mobile_usage(&current_month()).await?;
        let all = self.devices.downloads(None).await?;
        let moving = all.iter().filter(|d| match d.status {
            DownloadStatus::Downloading => true,
            DownloadStatus::Queued => {
                blocked(&rules, &cond, used, d.origin, d.allow_mobile).is_none()
            }
            _ => false,
        });
        Ok(moving.count() as u32)
    }

    async fn process_queue(&self) -> Result<()> {
        let resumed = std::mem::take(&mut self.lock().resumed);
        let _guard = match self.worker.try_lock() {
            Ok(g) => g,
            Err(_) if resumed => match tokio::time::timeout(WIND_DOWN, self.worker.lock()).await {
                Ok(g) => g,
                Err(_) => return Ok(()),
            },
            Err(_) => return Ok(()),
        };
        self.requeue_interrupted().await?;
        let global = {
            let st = self.lock();
            if st.paused {
                return Ok(());
            }
            st.global.clone()
        };
        self.repair_extensions().await;
        let mut tried: HashSet<SereneId> = HashSet::new();
        let mut waiting: BTreeMap<&'static str, u32> = BTreeMap::new();
        let mut running = FuturesUnordered::new();
        let mut in_flight: HashSet<SereneId> = HashSet::new();
        // Songs a source slowed down: tried again after the wait, a few times.
        let mut throttled: HashMap<SereneId, u32> = HashMap::new();
        let mut retry: Vec<SereneId> = Vec::new();
        let mut retry_at = Instant::now();
        let mut stop_filling = false;
        let mut first_error: Option<SereneError> = None;
        loop {
            // Start downloads while there are free slots.
            if !stop_filling && !global.is_cancelled() && running.len() < MAX_PARALLEL {
                let rules = self.devices.download_rules().await?;
                let cond = self.conditions();
                let mut pending: Vec<DownloadItem> = self
                    .devices
                    .downloads(None)
                    .await?
                    .into_iter()
                    .filter(|d| {
                        matches!(
                            d.status,
                            DownloadStatus::Queued | DownloadStatus::WaitingWifi
                        ) && !tried.contains(&d.track_id)
                            && !in_flight.contains(&d.track_id)
                            && !self.waits(&d.track_id)
                    })
                    .collect();
                pending.sort_by_key(|d| (d.origin == DownloadOrigin::Smart, d.requested_at));
                for mut item in pending {
                    if running.len() >= MAX_PARALLEL {
                        break;
                    }
                    tried.insert(item.track_id.clone());
                    let used = self.devices.mobile_usage(&current_month()).await?;
                    if let Some(b) = blocked(&rules, &cond, used, item.origin, item.allow_mobile) {
                        if item.status != b.status && b.status == DownloadStatus::WaitingWifi {
                            item.status = b.status;
                            self.devices.upsert_download(&item).await?;
                        }
                        let n = waiting.entry(b.reason).or_insert(0);
                        *n += 1;
                        if *n == 1 {
                            self.emit(DownloadEvent::Waiting {
                                reason: b.reason.into(),
                            });
                        }
                        if b.everything {
                            stop_filling = true;
                            break;
                        }
                        continue;
                    }
                    let id = item.track_id.clone();
                    in_flight.insert(id.clone());
                    let (rules, global) = (rules.clone(), &global);
                    running.push(async move {
                        let end = self.run_item(item, &rules, global).await;
                        (id, end)
                    });
                }
            }
            if running.is_empty() {
                // Nothing running: wait for throttled songs, or finish.
                if retry.is_empty() || stop_filling || global.is_cancelled() {
                    break;
                }
                tokio::select! {
                    _ = global.cancelled() => break,
                    _ = tokio::time::sleep_until(retry_at.into()) => {}
                }
                for id in retry.drain(..) {
                    tried.remove(&id);
                }
                continue;
            }
            let Some((id, end)) = running.next().await else {
                continue;
            };
            in_flight.remove(&id);
            match end {
                Ok(RunEnd::Finished) => {}
                Ok(RunEnd::Retry(wait)) => {
                    let n = throttled.entry(id.clone()).or_insert(0);
                    *n += 1;
                    if *n <= MAX_THROTTLE_RETRIES {
                        retry.push(id);
                        retry_at = retry_at.max(Instant::now() + wait);
                    }
                }
                Err(e) => {
                    stop_filling = true;
                    first_error.get_or_insert(e);
                }
            }
            if !retry.is_empty() && Instant::now() >= retry_at {
                for id in retry.drain(..) {
                    tried.remove(&id);
                }
            }
        }
        let slowed = retry.len()
            + throttled
                .values()
                .filter(|n| **n > MAX_THROTTLE_RETRIES)
                .count();
        if slowed > 0 {
            waiting.insert("the source slowed them down", slowed as u32);
        }
        self.say_waiting(&waiting);
        self.emit_storage().await;
        match first_error {
            Some(e) => Err(e),
            None => Ok(()),
        }
    }

    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>> {
        Ok(self
            .devices
            .download(track_id)
            .await?
            .filter(|d| d.status == DownloadStatus::Done)
            .and_then(|d| d.file_path)
            .filter(|p| Path::new(p).is_file())
            .map(|p| file_url(Path::new(&p))))
    }

    async fn mark_played(&self, track_id: &SereneId) -> Result<()> {
        if self.devices.download(track_id).await?.is_some() {
            self.devices.touch_download(track_id, now_ms()).await?;
        }
        Ok(())
    }

    async fn record_listen(
        &self,
        track_id: &SereneId,
        listened_ms: u64,
        duration_ms: Option<u64>,
        private: bool,
    ) -> Result<()> {
        self.record_listen_at(
            track_id,
            listened_ms,
            duration_ms,
            private,
            now_ms(),
            &local_today(),
        )
        .await
    }

    async fn relay_url(&self, stream: &ResolvedStream) -> Result<String> {
        self.relay_url_impl(stream).await
    }

    fn take_refused_link(&self, track_id: &SereneId) -> bool {
        self.relay.refused().remove(track_id)
    }

    fn relay_keep(&self, track_ids: &[SereneId]) {
        self.relay.keep(track_ids);
    }

    fn relay_mark_counted(&self, track_id: &SereneId) {
        self.relay_mark_counted_impl(track_id);
    }

    fn recommended_limit_mb(&self) -> Option<u32> {
        self.conditions().free_bytes.map(recommended_mb_for_free)
    }

    async fn storage(&self) -> Result<StorageUsage> {
        self.usage().await
    }

    fn events(&self) -> EventStream<DownloadEvent> {
        let rx = self.tx.subscribe();
        futures::stream::unfold(rx, |mut rx| async move {
            loop {
                match rx.recv().await {
                    Ok(v) => return Some((v, rx)),
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(broadcast::error::RecvError::Closed) => return None,
                }
            }
        })
        .boxed()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn play(id: &str, song: &str, device: &str) -> PlayEvent {
        serde_json::from_value(serde_json::json!({
            "id": id, "track_id": song, "device_id": device, "started_at": 1,
            "seconds_played": 100, "completed": true, "skipped": false, "private": false,
            "tz_offset_min": 0,
        }))
        .unwrap()
    }

    #[test]
    fn a_song_mostly_played_on_the_pc_is_left_out_on_the_phone() {
        let plays = [
            play("1", "pc-song", "pc"),
            play("2", "pc-song", "pc"),
            play("3", "pc-song", "phone"),
            play("4", "phone-song", "phone"),
            play("5", "phone-song", "phone"),
            play("6", "phone-song", "pc"),
            play("7", "both", "phone"),
            play("8", "both", "pc"),
        ];
        let phone = mostly_elsewhere(&plays, &DeviceId("phone".into()));
        assert_eq!(phone, HashSet::from([SereneId::from("pc-song")]));
        let pc = mostly_elsewhere(&plays, &DeviceId("pc".into()));
        assert_eq!(pc, HashSet::from([SereneId::from("phone-song")]));
        assert!(mostly_elsewhere(&[], &DeviceId("phone".into())).is_empty());
    }
}
