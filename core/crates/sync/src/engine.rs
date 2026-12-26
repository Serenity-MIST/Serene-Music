//! The engine: config, status, the background loop, `SyncEngine`.

use crate::auth::StoredSession;
use crate::rest::Api;
use crate::*;
use async_trait::async_trait;
use futures::StreamExt;
use parking_lot::Mutex;
use serde_json::Value;
use std::collections::{BTreeSet, HashMap, HashSet};
use std::sync::{Arc, Weak};
use std::time::Duration;
use tokio::sync::{Notify, broadcast};
use tokio::task::JoinHandle;

const BACKOFF_START: Duration = Duration::from_secs(1);
const BACKOFF_MAX: Duration = Duration::from_secs(60);
/// Someone may be waiting for this device to answer.
const LISTEN_BACKOFF_MAX: Duration = Duration::from_secs(60);
pub(crate) const TICK: Duration = Duration::from_secs(30);

/// A local change (a play, a like, ...) is uploaded after this wait, so a
/// burst of changes shares one upload.
pub const DEBOUNCE: Duration = Duration::from_secs(8);
/// A full round (upload and pull) at least this often while the app runs.
pub const PERIOD: Duration = Duration::from_secs(300);
/// While the live connection is up and rounds find nothing to do, only every
/// this many periods has one (half an hour), to spare the battery.
const QUIET_PERIODS: u32 = 6;
/// A round that got nothing done for this long is given up on, so a hung
/// request can never hold the round lock (and block every later round)
/// forever. A long download that keeps coming in may take as long as it needs.
pub const ROUND_TIMEOUT: Duration = Duration::from_secs(120);

/// When sync rounds run. The defaults are the constants above; tests shorten them.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Schedule {
    pub debounce: Duration,
    pub period: Duration,
    pub round_timeout: Duration,
}

impl Default for Schedule {
    fn default() -> Self {
        Schedule {
            debounce: DEBOUNCE,
            period: PERIOD,
            round_timeout: ROUND_TIMEOUT,
        }
    }
}

/// Marks a round as running; clears the mark however the round ends
/// (done, failed, timed out or cancelled), so it can never stick.
struct RunningMark<'a>(&'a std::sync::atomic::AtomicBool);

impl<'a> RunningMark<'a> {
    fn set(flag: &'a std::sync::atomic::AtomicBool) -> Self {
        flag.store(true, std::sync::atomic::Ordering::SeqCst);
        RunningMark(flag)
    }
}

impl Drop for RunningMark<'_> {
    fn drop(&mut self) {
        self.0.store(false, std::sync::atomic::Ordering::SeqCst);
    }
}

/// Revives the given-up outbox changes for one more try and returns their
/// sequence numbers. The library store provides it (the `SyncStore` trait
/// hides given-up changes); the api wires it in with
/// [`SupabaseSync::set_failed_retry`].
pub type FailedRetry = Arc<dyn Fn() -> futures::future::BoxFuture<'static, Vec<i64>> + Send + Sync>;

/// Sync with the user's own Supabase project. Build one with [`SupabaseSync::new`].
///
/// `status()` is a cache: it reads `NotConfigured` until the first call that
/// looks at the stores (`configure`, a sign-in, `session`, `start`, ...).
pub struct SupabaseSync {
    pub(crate) library: Arc<dyn LibraryStore>,
    pub(crate) sync_store: Arc<dyn SyncStore>,
    #[allow(dead_code)]
    pub(crate) plugin_store: Arc<dyn PluginStore>,
    pub(crate) sources: Arc<dyn SourceManager>,
    pub(crate) device_name: String,
    pub(crate) http: reqwest::Client,
    pub(crate) status: Mutex<SyncStatus>,
    pub(crate) events: broadcast::Sender<SyncEvent>,
    pub(crate) live: broadcast::Sender<LiveNote>,
    /// Time stamp of the last live note sent.
    pub(crate) live_clock: std::sync::atomic::AtomicI64,
    pub(crate) wake: Notify,
    pub(crate) task: Mutex<Option<JoinHandle<()>>>,
    /// One upload/pull round at a time.
    pub(crate) round_lock: tokio::sync::Mutex<()>,
    pub(crate) session_lock: tokio::sync::Mutex<()>,
    /// The refresh token the server has turned down for good.
    pub(crate) dead_refresh: Mutex<Option<String>>,
    /// One live note of a name at a time (see `do_send_live`).
    pub(crate) live_send: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
    pub(crate) me: Weak<SupabaseSync>,
    /// A catch-up round is already scheduled (see `pull_again_soon`).
    pub(crate) repull_pending: std::sync::atomic::AtomicBool,
    /// The app's data folder (cover pictures live under it). None = covers are not synced.
    pub(crate) data_dir: Mutex<Option<std::path::PathBuf>>,
    /// The session when there is no data folder (tests); never written to the DB.
    pub(crate) mem_session: Mutex<Option<StoredSession>>,
    /// Cover pictures sent / received since the round began (for the log line).
    pub(crate) covers_up: std::sync::atomic::AtomicU32,
    pub(crate) covers_down: std::sync::atomic::AtomicU32,
    /// Gives each given-up outbox change one more try per round (see [`SupabaseSync::set_failed_retry`]).
    pub(crate) failed_retry: Mutex<Option<FailedRetry>>,
    /// When rounds run (debounce, period, timeout).
    pub(crate) schedule: Mutex<Schedule>,
    /// A round is running right now.
    pub(crate) round_running: std::sync::atomic::AtomicBool,
    /// Rounds finished since start (any outcome); lets tests see the schedule.
    pub(crate) rounds_done: std::sync::atomic::AtomicU32,
    /// The app came back (resume): the live loop runs a round at once, no debounce.
    pub(crate) resume_pending: std::sync::atomic::AtomicBool,
    /// The app is back on screen: is the live connection still alive?
    pub(crate) relisten: Notify,
    /// The live connection is up: what others change comes in by itself.
    pub(crate) listening: std::sync::atomic::AtomicBool,
    /// Live notes taken, by key: the newest `updated_at`.
    pub(crate) live_seen: Mutex<HashMap<String, i64>>,
    /// When a round last got something done (see [`SupabaseSync::round`]).
    pub(crate) progress_at: Mutex<tokio::time::Instant>,
    /// A large library is coming in and its playlists aren't full yet.
    pub(crate) filling: std::sync::atomic::AtomicBool,
    /// Playlists fetched ahead of the rest meanwhile.
    pub(crate) hurried: Mutex<HashSet<String>>,
}

impl SupabaseSync {
    /// `library` also serves as the device-settings store (config and session).
    pub fn new(
        library: Arc<dyn LibraryStore>,
        sync_store: Arc<dyn SyncStore>,
        plugin_store: Arc<dyn PluginStore>,
        sources: Arc<dyn SourceManager>,
        device_name: String,
    ) -> Arc<Self> {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(60))
            .connect_timeout(Duration::from_secs(15))
            .build()
            .expect("http client");
        let (events, _) = broadcast::channel(256);
        let engine = Arc::new_cyclic(|me| SupabaseSync {
            library,
            sync_store,
            plugin_store,
            sources,
            device_name,
            http,
            status: Mutex::new(SyncStatus::default()),
            events,
            live: broadcast::channel(64).0,
            live_clock: std::sync::atomic::AtomicI64::new(0),
            wake: Notify::new(),
            task: Mutex::new(None),
            round_lock: tokio::sync::Mutex::new(()),
            session_lock: tokio::sync::Mutex::new(()),
            dead_refresh: Mutex::new(None),
            live_send: Mutex::new(HashMap::new()),
            me: me.clone(),
            repull_pending: std::sync::atomic::AtomicBool::new(false),
            data_dir: Mutex::new(None),
            mem_session: Mutex::new(None),
            covers_up: std::sync::atomic::AtomicU32::new(0),
            covers_down: std::sync::atomic::AtomicU32::new(0),
            failed_retry: Mutex::new(None),
            schedule: Mutex::new(Schedule::default()),
            round_running: std::sync::atomic::AtomicBool::new(false),
            rounds_done: std::sync::atomic::AtomicU32::new(0),
            resume_pending: std::sync::atomic::AtomicBool::new(false),
            relisten: Notify::new(),
            listening: std::sync::atomic::AtomicBool::new(false),
            live_seen: Mutex::new(HashMap::new()),
            progress_at: Mutex::new(tokio::time::Instant::now()),
            filling: std::sync::atomic::AtomicBool::new(false),
            hurried: Mutex::new(HashSet::new()),
        });
        crate::register_engine(&engine);
        engine
    }

    /// Wire in the way to give given-up changes (failed 10 times) one more
    /// try at the start of every round. Without it they stay parked until
    /// the app resets them.
    pub fn set_failed_retry(&self, retry: FailedRetry) {
        *self.failed_retry.lock() = Some(retry);
    }

    /// Start of a round: revive the given-up changes once. A change that
    /// fails again goes back out of the queue and is not reported as a new
    /// failure (status stays calm).
    pub(crate) async fn revive_failed(&self) -> HashSet<i64> {
        let retry = self.failed_retry.lock().clone();
        match retry {
            Some(f) => f().await.into_iter().collect(),
            None => HashSet::new(),
        }
    }

    pub(crate) fn emit(&self, ev: SyncEvent) {
        let _ = self.events.send(ev);
    }

    pub(crate) fn update_status(&self, f: impl FnOnce(&mut SyncStatus)) {
        let changed = {
            let mut g = self.status.lock();
            let before = g.clone();
            f(&mut g);
            (*g != before).then(|| g.clone())
        };
        if let Some(status) = changed {
            self.emit(SyncEvent::Status { status });
        }
    }

    pub(crate) fn set_pending(&self, n: u32) {
        self.update_status(|s| s.pending_changes = n);
    }

    fn is_running(&self) -> bool {
        self.task.lock().as_ref().is_some_and(|t| !t.is_finished())
    }

    /// Re-read config and session into the cached status.
    pub(crate) async fn refresh_basic_status(&self) {
        let cfg = self.read_config().await.ok().flatten();
        let session = self.read_session().await.ok().flatten();
        let pending = self.sync_store.outbox_len().await.unwrap_or(0);
        let running = self.is_running();
        self.update_status(|s| {
            s.pending_changes = pending;
            s.signed_in_as = session
                .as_ref()
                .map(|x| x.email.clone().unwrap_or_else(|| "anonymous".into()));
            s.phase = match (&cfg, &session) {
                (None, _) => SyncPhase::NotConfigured,
                (_, None) => SyncPhase::SignedOut,
                _ if running => s.phase,
                _ if pending == 0 => SyncPhase::UpToDate,
                _ => SyncPhase::Syncing,
            };
            if cfg.is_none() || session.is_none() {
                s.last_error = None;
            }
        });
    }

    pub(crate) async fn read_config(&self) -> Result<Option<SupabaseConfig>> {
        match self.library.device_setting(SETTING_CONFIG).await? {
            None | Some(Value::Null) => Ok(None),
            Some(v) => Ok(serde_json::from_value(v).ok()),
        }
    }

    /// Fails at once (no network) when sync isn't set up or nobody is signed in.
    pub(crate) async fn ensure_ready(&self) -> Result<()> {
        if self.read_config().await?.is_none() {
            return Err(SereneError::SyncNotConfigured);
        }
        if self.read_session().await?.is_none() {
            return Err(SereneError::Auth("sign in first".into()));
        }
        Ok(())
    }

    /// Config plus a fresh session, as a ready request builder.
    pub(crate) async fn connect(&self) -> Result<(Api, StoredSession)> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let s = self
            .fresh_session()
            .await?
            .ok_or_else(|| SereneError::Auth("sign in first".into()))?;
        Ok((Api::new(&self.http, &cfg, Some(s.access_token.clone())), s))
    }

    /// Show an error in the status the way the UI expects.
    pub(crate) fn note_error(&self, e: &SereneError) {
        let phase = match e {
            SereneError::Network(_) => SyncPhase::Offline,
            SereneError::SyncNotConfigured => SyncPhase::NotConfigured,
            _ => SyncPhase::Error,
        };
        let msg = e.to_string();
        self.update_status(|s| {
            s.phase = phase;
            s.last_error = Some(msg);
        });
    }

    /// When rounds run now.
    pub fn schedule(&self) -> Schedule {
        *self.schedule.lock()
    }

    /// Change when rounds run (tests use short waits).
    pub fn set_schedule(&self, schedule: Schedule) {
        *self.schedule.lock() = schedule;
    }

    /// True while a round is running (for Settings: "Syncing now").
    pub fn is_round_running(&self) -> bool {
        self.round_running.load(std::sync::atomic::Ordering::SeqCst)
    }

    /// Something was saved or sent: the round is not stuck.
    pub(crate) fn note_progress(&self) {
        *self.progress_at.lock() = tokio::time::Instant::now();
    }

    /// `None` once nothing got done for the round timeout.
    async fn unless_stuck<T>(&self, work: impl std::future::Future<Output = T>) -> Option<T> {
        let limit = self.schedule().round_timeout;
        let began = tokio::time::Instant::now();
        tokio::pin!(work);
        loop {
            let last = began.max(*self.progress_at.lock());
            match tokio::time::timeout_at(last + limit, &mut work).await {
                Ok(v) => return Some(v),
                Err(_) if *self.progress_at.lock() > last => {}
                Err(_) => return None,
            }
        }
    }

    /// Upload then pull. Serialised with other rounds and given up on when
    /// stuck (waiting for a stuck round counts), so a hung round frees the
    /// lock instead of blocking every later round.
    pub(crate) async fn round(&self) -> Result<SyncReport> {
        let started = std::time::Instant::now();
        let r = match self.unless_stuck(self.round_locked()).await {
            Some(r) => r,
            None => {
                let e = SereneError::Network("sync round timed out".into());
                tracing::info!(
                    "sync round: first=false secs={:.1} pushed=0 uploaded=0 downloaded=0 covers_up=0 covers_down=0 parked=0 result=err:{}",
                    started.elapsed().as_secs_f32(),
                    short_error(&e)
                );
                Err(e)
            }
        };
        self.rounds_done
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        r
    }

    /// Logs one line at the start and one at the end (they reach `core-log.txt`).
    async fn round_locked(&self) -> Result<SyncReport> {
        use std::sync::atomic::Ordering::Relaxed;
        let _g = self.round_lock.lock().await;
        let _running = RunningMark::set(&self.round_running);
        let started = std::time::Instant::now();
        let (api, session) = match self.connect().await {
            Ok(x) => x,
            Err(e) => {
                tracing::info!(
                    "sync round: first=false secs={:.1} pushed=0 uploaded=0 downloaded=0 covers_up=0 covers_down=0 parked=0 result=err:{}",
                    started.elapsed().as_secs_f32(),
                    short_error(&e)
                );
                return Err(e);
            }
        };
        let first = self
            .sync_store
            .sync_state(&format!("full_push.v1.{}", session.user_id))
            .await
            .ok()
            .flatten()
            .is_none_or(|v| v.is_null());
        tracing::info!("sync round: start first={first}");
        self.covers_up.store(0, Relaxed);
        self.covers_down.store(0, Relaxed);
        let mut stats = RoundStats::default();
        let r = self.round_inner(&api, &session.user_id, &mut stats).await;
        let result = match &r {
            Ok(_) => "ok".to_string(),
            Err(e) => format!("err:{}", short_error(e)),
        };
        tracing::info!(
            "sync round: first={first} secs={:.1} pushed={} uploaded={} downloaded={} covers_up={} covers_down={} parked={} result={result}",
            started.elapsed().as_secs_f32(),
            stats.pushed,
            stats.uploaded,
            stats.downloaded,
            self.covers_up.load(Relaxed),
            self.covers_down.load(Relaxed),
            self.parked_total().await,
        );
        r
    }

    async fn round_inner(
        &self,
        api: &Api,
        user_id: &str,
        stats: &mut RoundStats,
    ) -> Result<SyncReport> {
        self.update_status(|s| s.phase = SyncPhase::Syncing);
        let mut tables: BTreeSet<String> = BTreeSet::new();
        // Plugins first, so the app can set its sources up while the long
        // part runs (the event goes out as soon as these tables are in).
        let all = self.sync_store.synced_tables();
        let (plugin_tables, other_tables): (Vec<String>, Vec<String>) = all
            .into_iter()
            .partition(|t| PLUGIN_TABLES.contains(&t.as_str()));
        let mut pulled = self.pull_tables(api, plugin_tables, false).await?;
        // First use of this account on this phone: send everything it holds.
        stats.pushed = self.ensure_full_push(api, user_id).await?;
        let revived = self.revive_failed().await;
        let up = self.upload_outbox(api, user_id, &revived).await?;
        stats.uploaded = up.uploaded;
        tables.extend(up.tables.iter().cloned());
        pulled.extend(self.pull_tables(api, other_tables, false).await?);
        self.pull_covers(api, user_id).await;
        let mut report = SyncReport {
            uploaded: up.uploaded,
            ..Default::default()
        };
        for (t, p) in pulled {
            report.downloaded += p.applied;
            report.skipped_older += p.skipped;
            if p.applied > 0 {
                tables.insert(t);
            }
        }
        stats.downloaded = report.downloaded;
        report.tables = tables.into_iter().collect();
        report.finished_at = now_ms();
        let pending = self.sync_store.outbox_len().await?;
        let parked = self.parked_total().await;
        self.update_status(|s| {
            s.pending_changes = pending;
            s.last_synced_at = Some(report.finished_at);
            if up.failed > 0 {
                s.phase = SyncPhase::Error;
                s.last_error = Some(format!("{} change(s) could not be uploaded", up.failed));
            } else {
                s.phase = if pending == 0 {
                    SyncPhase::UpToDate
                } else {
                    SyncPhase::Syncing
                };
                s.last_error = (parked > 0)
                    .then(|| "Some changes could not be saved on this phone".to_string());
            }
        });
        Ok(report)
    }

    /// Upload only, outside a round (used by the realtime loop).
    pub(crate) async fn upload_only(&self) -> Result<()> {
        self.unless_stuck(self.upload_only_locked())
            .await
            .unwrap_or_else(|| Err(SereneError::Network("upload timed out".into())))
    }

    async fn upload_only_locked(&self) -> Result<()> {
        let _g = self.round_lock.lock().await;
        let (api, session) = self.connect().await?;
        let up = self
            .upload_outbox(&api, &session.user_id, &HashSet::new())
            .await?;
        let pending = self.sync_store.outbox_len().await?;
        if up.uploaded > 0 {
            tracing::info!(uploaded = up.uploaded, "local changes uploaded");
        }
        self.update_status(|s| {
            s.pending_changes = pending;
            if up.uploaded > 0 {
                s.last_synced_at = Some(now_ms());
            }
            if up.failed > 0 {
                s.phase = SyncPhase::Error;
                s.last_error = Some(format!("{} change(s) could not be uploaded", up.failed));
            } else if pending == 0 && s.phase != SyncPhase::Offline {
                s.phase = SyncPhase::UpToDate;
                s.last_error = None;
            }
        });
        Ok(())
    }

    /// The background task body. Listening never waits for a round: a long
    /// first download, or one that keeps failing, must not make this device
    /// deaf to a "pause" from another one.
    async fn run(self: Arc<Self>) {
        tokio::join!(self.keep_in_step(), self.keep_listening());
    }

    /// Rounds at the start and every so often; local changes go up in between.
    async fn keep_in_step(&self) {
        let mut backoff = BACKOFF_START;
        loop {
            match self.round().await {
                Ok(_) => {
                    backoff = BACKOFF_START;
                    if let Err(e) = self.snapshot_if_due().await {
                        tracing::warn!(error = %e, "weekly snapshot failed");
                    }
                    let Err(e) = self.rounds_when_due().await;
                    tracing::warn!(error = %e, "sync round failed");
                    self.note_error(&e);
                }
                Err(e) => {
                    tracing::warn!(error = %e, "sync round failed");
                    self.note_error(&e);
                }
            }
            self.wait_or_resume(backoff).await;
            backoff = (backoff * 2).min(BACKOFF_MAX);
        }
    }

    /// Wait before the next try. Only the app coming back ends it early: a
    /// local change (every player retry makes one) would undo the back-off,
    /// and it goes up with the next round anyway.
    async fn wait_or_resume(&self, wait: Duration) {
        let over = tokio::time::sleep(wait);
        tokio::pin!(over);
        loop {
            tokio::select! {
                _ = &mut over => return,
                _ = self.wake.notified() => {
                    if self.resume_pending.swap(false, std::sync::atomic::Ordering::SeqCst) {
                        return;
                    }
                }
            }
        }
    }

    /// Returns when a round fails.
    async fn rounds_when_due(&self) -> Result<std::convert::Infallible> {
        let mut tick = tokio::time::interval_at(tokio::time::Instant::now() + TICK, TICK);
        let period = self.schedule().period;
        let mut periodic = tokio::time::interval_at(tokio::time::Instant::now() + period, period);
        // Periods passed since the last round, and whether that one moved
        // nothing. The start and a resume count as busy.
        let mut skipped = 0;
        let mut quiet = false;
        // When the upload of local changes is due (None = nothing waiting).
        let mut due: Option<tokio::time::Instant> = None;
        loop {
            tokio::select! {
                _ = self.wake.notified() => {
                    // The app is back: a full round now. A local change only
                    // needs an upload, after a short wait so a burst shares
                    // it; what others change comes in live.
                    if self.resume_pending.swap(false, std::sync::atomic::Ordering::SeqCst) {
                        due = None;
                        self.round().await?;
                        (skipped, quiet) = (0, false);
                    } else if due.is_none() {
                        due = Some(tokio::time::Instant::now() + self.schedule().debounce);
                    }
                }
                _ = async { tokio::time::sleep_until(due.unwrap()).await }, if due.is_some() => {
                    due = None;
                    self.upload_only().await?;
                }
                _ = periodic.tick() => {
                    skipped += 1;
                    let live = self.listening.load(std::sync::atomic::Ordering::SeqCst);
                    if quiet && live && skipped < QUIET_PERIODS {
                        continue;
                    }
                    let r = self.round().await?;
                    skipped = 0;
                    quiet = r.uploaded == 0 && r.downloaded == 0 && self.parked_total().await == 0;
                }
                _ = tick.tick() => {
                    self.upload_only().await?;
                }
            }
        }
    }

    /// The live connection, opened again whenever it drops.
    async fn keep_listening(&self) {
        let mut backoff = BACKOFF_START;
        loop {
            let began = tokio::time::Instant::now();
            let ended = self.realtime_session().await;
            self.listening
                .store(false, std::sync::atomic::Ordering::SeqCst);
            if let Err(e) = ended {
                // The status is about the rounds, which go on without it.
                tracing::warn!(error = %e, "realtime stopped");
            }
            // It worked for a while: the next try comes soon again.
            if began.elapsed() > BACKOFF_MAX {
                backoff = BACKOFF_START;
            }
            tokio::select! {
                _ = tokio::time::sleep(backoff) => {}
                _ = self.relisten.notified() => backoff = BACKOFF_START,
            }
            backoff = (backoff * 2).min(LISTEN_BACKOFF_MAX);
        }
    }
}

fn validate_url(raw: &str) -> Result<String> {
    let trimmed = raw.trim().trim_end_matches('/').to_string();
    let url = url::Url::parse(&trimmed)
        .map_err(|_| SereneError::InvalidInput("the project URL is not a web address".into()))?;
    let host = url
        .host_str()
        .ok_or_else(|| SereneError::InvalidInput("the project URL has no host".into()))?;
    // http is accepted for this machine only, so offline tests can use a mock server.
    let local = matches!(host, "127.0.0.1" | "localhost" | "[::1]");
    match url.scheme() {
        "https" => {}
        "http" if local => {}
        _ => {
            return Err(SereneError::InvalidInput(
                "the project URL must start with https://".into(),
            ));
        }
    }
    Ok(trimmed)
}

#[async_trait]
impl SyncEngine for SupabaseSync {
    async fn configure(&self, config: SupabaseConfig) -> Result<()> {
        let url = validate_url(&config.url)?;
        let key = config.anon_key.trim().to_string();
        if key.is_empty() {
            return Err(SereneError::InvalidInput("the key is empty".into()));
        }
        let cfg = SupabaseConfig { url, anon_key: key };
        self.library
            .set_device_setting(SETTING_CONFIG, &serde_json::to_value(&cfg)?)
            .await?;
        self.refresh_basic_status().await;
        Ok(())
    }

    async fn config(&self) -> Result<Option<SupabaseConfig>> {
        self.read_config().await
    }

    async fn clear_config(&self) -> Result<()> {
        self.do_sign_out().await?;
        self.library
            .set_device_setting(SETTING_CONFIG, &Value::Null)
            .await?;
        self.refresh_basic_status().await;
        Ok(())
    }

    async fn config_qr_payload(&self) -> Result<String> {
        let c = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        Ok(serde_json::json!({"url": c.url, "anonKey": c.anon_key}).to_string())
    }

    async fn apply_qr_payload(&self, payload: &str) -> Result<SupabaseConfig> {
        let v: Value = serde_json::from_str(payload.trim()).map_err(|_| {
            SereneError::InvalidInput("that QR code is not a Serene setup code".into())
        })?;
        let (Some(url), Some(key)) = (
            v.get("url").and_then(Value::as_str),
            v.get("anonKey").and_then(Value::as_str),
        ) else {
            return Err(SereneError::InvalidInput(
                "that QR code is not a Serene setup code".into(),
            ));
        };
        self.configure(SupabaseConfig {
            url: url.into(),
            anon_key: key.into(),
        })
        .await?;
        self.read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)
    }

    async fn sign_in(&self, email: &str, password: &str) -> Result<AuthSession> {
        self.do_sign_in(email, password).await
    }

    async fn sign_up(&self, email: &str, password: &str) -> Result<AuthSession> {
        self.do_sign_up(email, password).await
    }

    async fn sign_in_anonymously(&self) -> Result<AuthSession> {
        self.do_sign_in_anonymously().await
    }

    async fn sign_out(&self) -> Result<()> {
        self.do_sign_out().await
    }

    async fn session(&self) -> Result<Option<AuthSession>> {
        let r = if self.read_config().await?.is_none() {
            None
        } else {
            match self.fresh_session().await {
                Ok(s) => s.map(|s| s.public()),
                // No signal or a server fault is not a sign-out: still signed in.
                Err(e) if !matches!(e, SereneError::Auth(_)) => {
                    tracing::info!(error = %e, "keeping the sign-in: it could not be renewed now");
                    self.read_session().await?.map(|s| s.public())
                }
                Err(e) => return Err(e),
            }
        };
        self.refresh_basic_status().await;
        Ok(r)
    }

    async fn start(&self) -> Result<()> {
        if self.is_running() {
            // The app is back (resume): catch up now instead of waiting.
            self.resume_pending
                .store(true, std::sync::atomic::Ordering::SeqCst);
            self.wake.notify_one();
            self.relisten.notify_one();
            return Ok(());
        }
        let cfg = self.read_config().await?;
        if cfg.is_none() {
            return Err(SereneError::SyncNotConfigured);
        }
        if self.read_session().await?.is_none() {
            return Err(SereneError::Auth("sign in first".into()));
        }
        let me = self
            .me
            .upgrade()
            .ok_or_else(|| SereneError::Other("sync engine is shutting down".into()))?;
        self.update_status(|s| s.phase = SyncPhase::Syncing);
        let mut slot = self.task.lock();
        if slot.as_ref().is_some_and(|t| !t.is_finished()) {
            return Ok(());
        }
        *slot = Some(tokio::spawn(me.run()));
        Ok(())
    }

    async fn stop(&self) -> Result<()> {
        if let Some(t) = self.task.lock().take() {
            t.abort();
        }
        self.listening
            .store(false, std::sync::atomic::Ordering::SeqCst);
        self.refresh_basic_status().await;
        Ok(())
    }

    async fn sync_now(&self) -> Result<SyncReport> {
        // Local checks only: fail at once when not set up or signed out.
        if let Err(e) = self.ensure_ready().await {
            self.note_error(&e);
            return Err(e);
        }
        match self.round().await {
            Ok(r) => Ok(r),
            Err(e) => {
                self.note_error(&e);
                Err(e)
            }
        }
    }

    fn notify_local_change(&self) {
        self.wake.notify_one();
    }

    fn status(&self) -> SyncStatus {
        self.status.lock().clone()
    }

    fn events(&self) -> EventStream<SyncEvent> {
        let rx = self.events.subscribe();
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

    async fn send_live(&self, name: &str, value: Value) -> Result<()> {
        self.do_send_live(name, value).await
    }

    fn live_notes(&self) -> EventStream<LiveNote> {
        let rx = self.live.subscribe();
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

    async fn snapshot_now(&self) -> Result<SnapshotInfo> {
        self.take_snapshot("manual").await
    }

    async fn snapshot_if_due(&self) -> Result<Option<SnapshotInfo>> {
        self.do_snapshot_if_due().await
    }

    async fn snapshots(&self) -> Result<Vec<SnapshotInfo>> {
        self.list_snapshots().await
    }

    async fn restore_snapshot(&self, id: &str) -> Result<RestoreReport> {
        self.do_restore_snapshot(id).await
    }

    async fn export_backup(&self, path: &str) -> Result<SnapshotInfo> {
        self.do_export_backup(path).await
    }

    async fn import_backup(&self, path: &str) -> Result<RestoreReport> {
        self.do_import_backup(path).await
    }

    async fn restore_everything(&self) -> Result<RestoreReport> {
        self.do_restore_everything().await
    }
}

/// Plugin tables are pulled before anything else.
const PLUGIN_TABLES: [&str; 3] = ["repos", "plugins", "plugin_settings"];

/// Numbers for the one-line round summary in the log.
#[derive(Default)]
struct RoundStats {
    pushed: u32,
    uploaded: u32,
    downloaded: u32,
}

/// An error as one short log-friendly phrase.
fn short_error(e: &SereneError) -> String {
    let s: String = e.to_string().replace(['\n', '\r'], " ");
    s.chars().take(60).collect()
}
