//! [`FakeSyncEngine`] and [`FakeSyncServer`]: sync with an in-memory
//! "Supabase" (users, rows with last-write-wins, snapshots). No network.

use super::stores::row_key;
use super::util::broadcast_stream;
use crate::traits::{LibraryStore, SourceManager, SyncEngine, SyncStore};
use crate::*;
use async_trait::async_trait;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, MutexGuard};
use tokio::sync::broadcast;

/// Sync state key where the fake keeps its pull position.
pub const PULL_KEY: &str = "fake.last_pull_seq";
/// Device setting key where the fake keeps the Supabase config.
pub const CONFIG_KEY: &str = "supabase.config";
const WEEK_MS: i64 = 7 * 86_400_000;

#[derive(Default)]
struct ServerState {
    /// email → (password, user id)
    users: BTreeMap<String, (String, String)>,
    /// (user, table, key) → (server seq, row)
    rows: BTreeMap<(String, String, String), (i64, Value)>,
    seq: i64,
    snapshots: Vec<(String, SnapshotInfo, BackupData)>,
    offline: bool,
}

fn lww(row: &Value) -> (i64, String) {
    (
        row.get("updated_at")
            .and_then(Value::as_i64)
            .unwrap_or(i64::MIN),
        row.get("updated_by")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
    )
}

/// An in-memory stand-in for the user's Supabase project. Clone it to share
/// one "server" between several [`FakeSyncEngine`]s (two devices).
#[derive(Clone, Default)]
pub struct FakeSyncServer {
    inner: Arc<Mutex<ServerState>>,
}

impl FakeSyncServer {
    /// An empty server.
    pub fn new() -> Self {
        Self::default()
    }

    fn lock(&self) -> MutexGuard<'_, ServerState> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Simulate losing the connection (`sync_now` fails with `Network`).
    pub fn set_offline(&self, offline: bool) {
        self.lock().offline = offline;
    }

    /// Rows (tombstones included) stored for a user in a table.
    pub fn row_count(&self, user_id: &str, table: &str) -> usize {
        self.lock()
            .rows
            .keys()
            .filter(|(u, t, _)| u == user_id && t == table)
            .count()
    }

    /// One stored row by key string (see `stores::row_key`).
    pub fn row(&self, user_id: &str, table: &str, key: &str) -> Option<Value> {
        self.lock()
            .rows
            .get(&(user_id.into(), table.into(), key.into()))
            .map(|x| x.1.clone())
    }

    /// Upsert with the server's LWW guard; returns whether the row was written.
    fn upsert(&self, user: &str, table: &str, row: &Value) -> Result<bool> {
        let key = row_key(table, row)?;
        let mut st = self.lock();
        let k = (user.to_string(), table.to_string(), key);
        let write = match st.rows.get(&k) {
            None => true,
            Some(_) if table == "play_events" => false,
            Some((_, old)) => lww(row) > lww(old),
        };
        if write {
            st.seq += 1;
            let seq = st.seq;
            st.rows.insert(k, (seq, row.clone()));
        }
        Ok(write)
    }

    fn rows_since(&self, user: &str, seq: i64) -> (Vec<(String, Value)>, i64) {
        let st = self.lock();
        let mut v: Vec<(i64, String, Value)> = st
            .rows
            .iter()
            .filter(|((u, _, _), (s, _))| u == user && *s > seq)
            .map(|((_, t, _), (s, r))| (*s, t.clone(), r.clone()))
            .collect();
        v.sort_by_key(|x| x.0);
        (v.into_iter().map(|(_, t, r)| (t, r)).collect(), st.seq)
    }
}

struct EngState {
    config: Option<SupabaseConfig>,
    session: Option<AuthSession>,
    running: bool,
    status: SyncStatus,
    last_pull_seq: i64,
}

/// Sync without a network, against a [`FakeSyncServer`].
///
/// - `sign_in` accepts any email (with an `@`) and non-empty password; the
///   first sign-in creates the account, later ones need the same password.
/// - `sync_now` uploads the outbox (server keeps the newer row per
///   `(updated_at, updated_by)`), then pulls rows changed since the last pull
///   and applies them with [`SyncStore::apply_remote`]. Own echoes are skipped.
/// - `notify_local_change` only bumps `pending_changes`; call `sync_now` to
///   upload (the fake has no background task).
/// - Snapshots live on the server; backup files are **plain JSON** (not gzip).
pub struct FakeSyncEngine {
    store: Arc<dyn SyncStore>,
    library: Arc<dyn LibraryStore>,
    server: FakeSyncServer,
    sources: Option<Arc<dyn SourceManager>>,
    st: Mutex<EngState>,
    tx: broadcast::Sender<SyncEvent>,
}

impl FakeSyncEngine {
    /// An engine for one device. Not configured, signed out.
    pub fn new(
        store: Arc<dyn SyncStore>,
        library: Arc<dyn LibraryStore>,
        server: FakeSyncServer,
    ) -> Self {
        let (tx, _) = broadcast::channel(256);
        FakeSyncEngine {
            store,
            library,
            server,
            sources: None,
            st: Mutex::new(EngState {
                config: None,
                session: None,
                running: false,
                status: SyncStatus::default(),
                last_pull_seq: 0,
            }),
            tx,
        }
    }

    /// Let `restore_everything` reinstall plugins through `sources`.
    pub fn with_sources(mut self, sources: Arc<dyn SourceManager>) -> Self {
        self.sources = Some(sources);
        self
    }

    fn lock(&self) -> MutexGuard<'_, EngState> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn emit(&self, e: SyncEvent) {
        let _ = self.tx.send(e);
    }

    fn idle_phase(st: &EngState) -> SyncPhase {
        if st.config.is_none() {
            SyncPhase::NotConfigured
        } else if st.session.is_none() {
            SyncPhase::SignedOut
        } else if st.running {
            SyncPhase::UpToDate
        } else {
            SyncPhase::Offline
        }
    }

    fn set_status(&self, phase: SyncPhase, error: Option<String>, pending: Option<u32>) {
        let status = {
            let mut st = self.lock();
            st.status.phase = phase;
            st.status.last_error = error;
            if let Some(p) = pending {
                st.status.pending_changes = p;
            }
            st.status.signed_in_as = st.session.as_ref().map(|s| {
                s.email
                    .clone()
                    .unwrap_or_else(|| format!("anonymous ({})", s.user_id))
            });
            st.status.clone()
        };
        self.emit(SyncEvent::Status { status });
    }

    fn refresh_idle(&self) {
        let phase = Self::idle_phase(&self.lock());
        self.set_status(phase, None, None);
    }

    fn require(&self) -> Result<(SupabaseConfig, AuthSession)> {
        let st = self.lock();
        let c = st.config.clone().ok_or(SereneError::SyncNotConfigured)?;
        let s = st
            .session
            .clone()
            .ok_or_else(|| SereneError::Auth("sign in first".into()))?;
        Ok((c, s))
    }

    fn new_session(&self, user_id: String, email: Option<String>) -> AuthSession {
        let s = AuthSession {
            user_id,
            is_anonymous: email.is_none(),
            email,
            expires_at: now_ms() + 3_600_000,
        };
        self.lock().session = Some(s.clone());
        self.emit(SyncEvent::SignedIn { session: s.clone() });
        self.refresh_idle();
        s
    }

    async fn pull(&self, user: &str) -> Result<(u32, u32, BTreeMap<String, u32>)> {
        let since = self.lock().last_pull_seq;
        let (rows, max_seq) = self.server.rows_since(user, since);
        let me = self.library.device_id().0;
        let mut by_table: BTreeMap<String, Vec<Value>> = BTreeMap::new();
        for (t, r) in rows {
            let echo = r.get("updated_by").and_then(Value::as_str) == Some(me.as_str())
                || (t == "play_events"
                    && r.get("device_id").and_then(Value::as_str) == Some(me.as_str()));
            if !echo {
                by_table.entry(t).or_default().push(r);
            }
        }
        let (mut applied, mut skipped) = (0, 0);
        let mut per = BTreeMap::new();
        for t in self.store.synced_tables() {
            if let Some(rows) = by_table.get(&t) {
                let (a, s) = self.store.apply_remote(&t, rows).await?;
                applied += a;
                skipped += s;
                if a > 0 {
                    per.insert(t, a);
                }
            }
        }
        self.lock().last_pull_seq = max_seq;
        self.store.set_sync_state(PULL_KEY, &json!(max_seq)).await?;
        if !per.is_empty() {
            self.emit(SyncEvent::RemoteChanges {
                tables: per.keys().cloned().collect(),
                rows: applied,
            });
        }
        Ok((applied, skipped, per))
    }

    async fn device_name(&self) -> Option<String> {
        let me = self.library.device_id();
        self.library
            .devices()
            .await
            .ok()?
            .into_iter()
            .find(|d| d.id == me)
            .map(|d| d.name)
    }

    async fn make_snapshot(&self, kind: &str) -> Result<SnapshotInfo> {
        let (_, s) = self.require()?;
        self.emit(SyncEvent::Progress {
            label: "Saving snapshot".into(),
            fraction: 0.0,
        });
        let data = self.store.export_all().await?;
        let info = SnapshotInfo {
            id: SereneId::new().0,
            created_at: now_ms(),
            size_bytes: serde_json::to_vec(&data)?.len() as u64,
            kind: kind.into(),
            device_name: self.device_name().await,
        };
        self.server
            .lock()
            .snapshots
            .push((s.user_id, info.clone(), data));
        self.emit(SyncEvent::Progress {
            label: "Saving snapshot".into(),
            fraction: 1.0,
        });
        Ok(info)
    }
}

#[async_trait]
impl SyncEngine for FakeSyncEngine {
    async fn configure(&self, config: SupabaseConfig) -> Result<()> {
        if !config.url.starts_with("https://") {
            return Err(SereneError::InvalidInput(
                "the project URL must start with https://".into(),
            ));
        }
        if config.anon_key.trim().is_empty() {
            return Err(SereneError::InvalidInput("the anon key is empty".into()));
        }
        self.library
            .set_device_setting(CONFIG_KEY, &serde_json::to_value(&config)?)
            .await?;
        self.lock().config = Some(config);
        self.refresh_idle();
        Ok(())
    }

    async fn config(&self) -> Result<Option<SupabaseConfig>> {
        Ok(self.lock().config.clone())
    }

    async fn clear_config(&self) -> Result<()> {
        let was_signed_in = {
            let mut st = self.lock();
            st.config = None;
            st.running = false;
            st.session.take().is_some()
        };
        self.library
            .set_device_setting(CONFIG_KEY, &Value::Null)
            .await?;
        if was_signed_in {
            self.emit(SyncEvent::SignedOut);
        }
        self.refresh_idle();
        Ok(())
    }

    async fn config_qr_payload(&self) -> Result<String> {
        let c = self
            .lock()
            .config
            .clone()
            .ok_or(SereneError::SyncNotConfigured)?;
        Ok(json!({"url": c.url, "anonKey": c.anon_key}).to_string())
    }

    async fn apply_qr_payload(&self, payload: &str) -> Result<SupabaseConfig> {
        let v: Value = serde_json::from_str(payload)?;
        let url = v.get("url").and_then(Value::as_str);
        let key = v.get("anonKey").and_then(Value::as_str);
        let (Some(url), Some(key)) = (url, key) else {
            return Err(SereneError::InvalidInput(
                "this QR code is not a Serene sync code".into(),
            ));
        };
        let c = SupabaseConfig {
            url: url.into(),
            anon_key: key.into(),
        };
        self.configure(c.clone()).await?;
        Ok(c)
    }

    async fn sign_in(&self, email: &str, password: &str) -> Result<AuthSession> {
        if self.lock().config.is_none() {
            return Err(SereneError::SyncNotConfigured);
        }
        if !email.contains('@') || password.is_empty() {
            return Err(SereneError::Auth("wrong email or password".into()));
        }
        let user_id = {
            let mut srv = self.server.lock();
            match srv.users.get(email) {
                Some((pw, _)) if pw != password => {
                    return Err(SereneError::Auth("wrong email or password".into()));
                }
                Some((_, id)) => id.clone(),
                None => {
                    let id = uuid::Uuid::new_v4().to_string();
                    srv.users
                        .insert(email.into(), (password.into(), id.clone()));
                    id
                }
            }
        };
        Ok(self.new_session(user_id, Some(email.into())))
    }

    async fn sign_up(&self, email: &str, password: &str) -> Result<AuthSession> {
        if self.lock().config.is_none() {
            return Err(SereneError::SyncNotConfigured);
        }
        if !email.contains('@') || password.len() < 6 {
            return Err(SereneError::Auth(
                "use a valid email and a password of 6+ characters".into(),
            ));
        }
        let user_id = {
            let mut srv = self.server.lock();
            if srv.users.contains_key(email) {
                return Err(SereneError::Auth("this email is already registered".into()));
            }
            let id = uuid::Uuid::new_v4().to_string();
            srv.users
                .insert(email.into(), (password.into(), id.clone()));
            id
        };
        Ok(self.new_session(user_id, Some(email.into())))
    }

    async fn sign_in_anonymously(&self) -> Result<AuthSession> {
        if self.lock().config.is_none() {
            return Err(SereneError::SyncNotConfigured);
        }
        Ok(self.new_session(uuid::Uuid::new_v4().to_string(), None))
    }

    async fn sign_out(&self) -> Result<()> {
        {
            let mut st = self.lock();
            st.session = None;
            st.running = false;
        }
        self.emit(SyncEvent::SignedOut);
        self.refresh_idle();
        Ok(())
    }

    async fn session(&self) -> Result<Option<AuthSession>> {
        let mut st = self.lock();
        if let Some(s) = st.session.as_mut() {
            if s.expires_at - now_ms() < 60_000 {
                s.expires_at = now_ms() + 3_600_000;
            }
        }
        Ok(st.session.clone())
    }

    async fn start(&self) -> Result<()> {
        self.require()?;
        if self.lock().running {
            return Ok(());
        }
        self.lock().running = true;
        if let Err(e) = self.sync_now().await {
            let phase = if matches!(e, SereneError::Network(_)) {
                SyncPhase::Offline
            } else {
                SyncPhase::Error
            };
            self.set_status(phase, Some(e.to_string()), None);
        }
        Ok(())
    }

    async fn stop(&self) -> Result<()> {
        self.lock().running = false;
        self.refresh_idle();
        Ok(())
    }

    async fn sync_now(&self) -> Result<SyncReport> {
        let (_, session) = self.require()?;
        let pending = self.store.outbox_len().await?;
        if self.server.lock().offline {
            self.set_status(
                SyncPhase::Offline,
                Some("no connection".into()),
                Some(pending),
            );
            return Err(SereneError::Network("no connection to Supabase".into()));
        }
        self.set_status(SyncPhase::Syncing, None, Some(pending));
        let mut uploaded = 0;
        loop {
            let batch = self.store.outbox(200).await?;
            if batch.is_empty() {
                break;
            }
            let mut seqs = Vec::new();
            for e in &batch {
                match self
                    .server
                    .upsert(&session.user_id, &e.table_name, &e.payload)
                {
                    Ok(_) => seqs.push(e.seq),
                    Err(err) => self.store.fail_outbox(e.seq, &err.to_string()).await?,
                }
            }
            if seqs.is_empty() {
                break;
            }
            uploaded += seqs.len() as u32;
            self.store.ack_outbox(&seqs).await?;
            let remaining = self.store.outbox_len().await?;
            self.emit(SyncEvent::Uploaded {
                rows: seqs.len() as u32,
                remaining,
            });
        }
        let (downloaded, skipped, per) = self.pull(&session.user_id).await?;
        let now = now_ms();
        self.lock().status.last_synced_at = Some(now);
        let phase = if self.lock().running {
            SyncPhase::UpToDate
        } else {
            SyncPhase::Offline
        };
        let remaining = self.store.outbox_len().await?;
        self.set_status(
            if remaining == 0 {
                phase
            } else {
                SyncPhase::Syncing
            },
            None,
            Some(remaining),
        );
        Ok(SyncReport {
            uploaded,
            downloaded,
            skipped_older: skipped,
            tables: per.into_keys().collect(),
            finished_at: now,
        })
    }

    fn notify_local_change(&self) {
        let (phase, pending) = {
            let st = self.lock();
            (st.status.phase, st.status.pending_changes + 1)
        };
        self.set_status(phase, None, Some(pending));
    }

    fn status(&self) -> SyncStatus {
        self.lock().status.clone()
    }

    fn events(&self) -> EventStream<SyncEvent> {
        broadcast_stream(&self.tx)
    }

    async fn snapshot_now(&self) -> Result<SnapshotInfo> {
        self.make_snapshot("manual").await
    }

    async fn snapshot_if_due(&self) -> Result<Option<SnapshotInfo>> {
        let (_, s) = self.require()?;
        let last = self
            .server
            .lock()
            .snapshots
            .iter()
            .filter(|x| x.0 == s.user_id)
            .map(|x| x.1.created_at)
            .max();
        if last.is_some_and(|t| now_ms() - t < WEEK_MS) {
            return Ok(None);
        }
        Ok(Some(self.make_snapshot("weekly").await?))
    }

    async fn snapshots(&self) -> Result<Vec<SnapshotInfo>> {
        let (_, s) = self.require()?;
        let mut v: Vec<SnapshotInfo> = self
            .server
            .lock()
            .snapshots
            .iter()
            .filter(|x| x.0 == s.user_id)
            .map(|x| x.1.clone())
            .collect();
        v.sort_by_key(|s| std::cmp::Reverse(s.created_at));
        Ok(v)
    }

    async fn restore_snapshot(&self, id: &str) -> Result<RestoreReport> {
        let (_, s) = self.require()?;
        let data = self
            .server
            .lock()
            .snapshots
            .iter()
            .find(|x| x.0 == s.user_id && x.1.id == id)
            .map(|x| x.2.clone())
            .ok_or_else(|| SereneError::NotFound(format!("snapshot {id}")))?;
        self.store.import_all(&data).await
    }

    async fn export_backup(&self, path: &str) -> Result<SnapshotInfo> {
        let data = self.store.export_all().await?;
        let bytes = serde_json::to_vec_pretty(&data)?;
        tokio::fs::write(path, &bytes).await?;
        Ok(SnapshotInfo {
            id: SereneId::new().0,
            created_at: data.created_at,
            size_bytes: bytes.len() as u64,
            kind: "export".into(),
            device_name: self.device_name().await,
        })
    }

    async fn import_backup(&self, path: &str) -> Result<RestoreReport> {
        let bytes = tokio::fs::read(path).await?;
        let data: BackupData = serde_json::from_slice(&bytes)?;
        self.store.import_all(&data).await
    }

    async fn restore_everything(&self) -> Result<RestoreReport> {
        let (_, s) = self.require()?;
        if self.server.lock().offline {
            return Err(SereneError::Network("no connection to Supabase".into()));
        }
        self.lock().last_pull_seq = 0;
        self.emit(SyncEvent::Progress {
            label: "Restoring your library".into(),
            fraction: 0.0,
        });
        let (_, _, per) = self.pull(&s.user_id).await?;
        let mut report = RestoreReport {
            tables: per.into_iter().collect(),
            ..Default::default()
        };
        if let Some(sources) = &self.sources {
            for p in sources.installed().await? {
                let Some(repo) = p.repo_url.clone() else {
                    continue;
                };
                match sources.install(&repo, &p.manifest.id).await {
                    Ok(_) => report.plugins_reinstalled += 1,
                    Err(_) => report.plugins_failed.push(p.manifest.id.clone()),
                }
            }
        }
        self.emit(SyncEvent::Progress {
            label: "Restoring your library".into(),
            fraction: 1.0,
        });
        report.finished_at = now_ms();
        Ok(report)
    }
}
