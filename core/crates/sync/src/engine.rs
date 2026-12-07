//! The engine: config, status, the background loop, `SyncEngine`.

use crate::auth::StoredSession;
use crate::rest::Api;
use crate::*;
use async_trait::async_trait;
use futures::StreamExt;
use parking_lot::Mutex;
use serde_json::Value;
use std::collections::BTreeSet;
use std::sync::{Arc, Weak};
use std::time::Duration;
use tokio::sync::{Notify, broadcast};
use tokio::task::JoinHandle;

const BACKOFF_START: Duration = Duration::from_secs(1);
const BACKOFF_MAX: Duration = Duration::from_secs(60);
pub(crate) const TICK: Duration = Duration::from_secs(30);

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
    pub(crate) wake: Notify,
    pub(crate) task: Mutex<Option<JoinHandle<()>>>,
    /// One upload/pull round at a time.
    pub(crate) round_lock: tokio::sync::Mutex<()>,
    pub(crate) session_lock: tokio::sync::Mutex<()>,
    pub(crate) me: Weak<SupabaseSync>,
    /// A catch-up round is already scheduled (see `pull_again_soon`).
    pub(crate) repull_pending: std::sync::atomic::AtomicBool,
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
            wake: Notify::new(),
            task: Mutex::new(None),
            round_lock: tokio::sync::Mutex::new(()),
            session_lock: tokio::sync::Mutex::new(()),
            me: me.clone(),
            repull_pending: std::sync::atomic::AtomicBool::new(false),
        });
        crate::register_engine(&engine);
        engine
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

    /// Upload then pull. Serialised with other rounds.
    pub(crate) async fn round(&self) -> Result<SyncReport> {
        let _g = self.round_lock.lock().await;
        let (api, session) = self.connect().await?;
        self.update_status(|s| s.phase = SyncPhase::Syncing);
        let mut tables: BTreeSet<String> = BTreeSet::new();
        let up = self.upload_outbox(&api, &session.user_id).await?;
        tables.extend(up.tables.iter().cloned());
        let pulled = self.pull_all(&api, false).await?;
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
        report.tables = tables.into_iter().collect();
        report.finished_at = now_ms();
        let pending = self.sync_store.outbox_len().await?;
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
                s.last_error = None;
            }
        });
        Ok(report)
    }

    /// Upload only, outside a round (used by the realtime loop).
    pub(crate) async fn upload_only(&self) -> Result<()> {
        let _g = self.round_lock.lock().await;
        let (api, session) = self.connect().await?;
        let up = self.upload_outbox(&api, &session.user_id).await?;
        let pending = self.sync_store.outbox_len().await?;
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

    async fn idle(&self, d: Duration) {
        tokio::select! {
            _ = tokio::time::sleep(d) => {}
            _ = self.wake.notified() => {}
        }
    }

    /// The background task body.
    async fn run(self: Arc<Self>) {
        let mut backoff = BACKOFF_START;
        loop {
            match self.round().await {
                Ok(_) => {
                    backoff = BACKOFF_START;
                    if let Err(e) = self.snapshot_if_due().await {
                        tracing::warn!(error = %e, "weekly snapshot failed");
                    }
                    match self.realtime_session().await {
                        Ok(()) => {}
                        Err(e) => {
                            tracing::warn!(error = %e, "realtime stopped");
                            self.note_error(&e);
                        }
                    }
                }
                Err(e) => {
                    tracing::warn!(error = %e, "sync round failed");
                    self.note_error(&e);
                }
            }
            // Wait (a local change wakes us early), then catch up again.
            self.idle(backoff).await;
            backoff = (backoff * 2).min(BACKOFF_MAX);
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
            self.fresh_session().await?.map(|s| s.public())
        };
        self.refresh_basic_status().await;
        Ok(r)
    }

    async fn start(&self) -> Result<()> {
        if self.is_running() {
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
