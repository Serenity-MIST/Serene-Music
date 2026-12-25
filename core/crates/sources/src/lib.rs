//! Serene core: `sources` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.

mod config;
mod disk;
mod health;
mod manager;
mod restore;
mod validate;

pub use config::SourcesConfig;
pub use health::{health_status, stream_adjusted};
pub use restore::{GETTING_SOURCES, RestoreSummary};
pub use validate::{is_safe_plugin_id, is_safe_rel_path, validate_index};

use serene_types::traits::{PluginRuntime, PluginStore, Secrets};
use serene_types::*;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;
use url::Url;

/// Placeholder returned in place of secret setting values.
pub const SECRET_PLACEHOLDER: &str = "••••";

/// Built-in priority for metadata providers (earlier = asked first).
/// Providers not listed come after, alphabetically by id.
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

const LRCLIB: &str = "serene.lrclib";
const MAX_REDIRECTS: usize = 5;
const MAX_DIR_FILES: usize = 500;

pub(crate) struct Fetched {
    index: RepoIndex,
    at: UnixMs,
}

enum FetchError {
    TooLarge,
    Other(SereneError),
}

impl From<SereneError> for FetchError {
    fn from(e: SereneError) -> Self {
        FetchError::Other(e)
    }
}

/// Repos, installed plugins, settings, health and fallback order. See README.md.
pub struct Sources {
    pub(crate) store: Arc<dyn PluginStore>,
    pub(crate) runtime: Arc<dyn PluginRuntime>,
    pub(crate) secrets: Arc<dyn Secrets>,
    pub(crate) data_dir: PathBuf,
    pub(crate) cfg: SourcesConfig,
    client: reqwest::Client,
    repos: Mutex<HashMap<String, Fetched>>,
    /// Serialises install / update / uninstall / enable so two never write one folder.
    pub(crate) op_lock: tokio::sync::Mutex<()>,
    /// True while `restore_missing` runs (one pass at a time).
    pub(crate) restoring: std::sync::atomic::AtomicBool,
    /// One lock per plugin id: a restore and an on-demand fetch never download it twice.
    pub(crate) fetch_locks: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
    /// Newest stream attempts per plugin (ok?, when); memory only.
    /// When each plugin's last call ended.
    last_end: Mutex<HashMap<String, std::time::Instant>>,
    pub(crate) streams: Mutex<HashMap<String, std::collections::VecDeque<(bool, UnixMs)>>>,
}

impl Sources {
    /// Production setup: HTTPS only, default limits.
    pub fn new(
        store: Arc<dyn PluginStore>,
        runtime: Arc<dyn PluginRuntime>,
        secrets: Arc<dyn Secrets>,
        data_dir: PathBuf,
    ) -> Self {
        Self::with_config(store, runtime, secrets, data_dir, SourcesConfig::default())
    }

    pub fn with_config(
        store: Arc<dyn PluginStore>,
        runtime: Arc<dyn PluginRuntime>,
        secrets: Arc<dyn Secrets>,
        data_dir: PathBuf,
        config: SourcesConfig,
    ) -> Self {
        let allow_http = config.allow_http;
        let policy = reqwest::redirect::Policy::custom(move |attempt| {
            if attempt.previous().len() >= MAX_REDIRECTS {
                attempt.error("too many redirects")
            } else if attempt.url().scheme() == "https" || allow_http {
                attempt.follow()
            } else {
                attempt.error("redirect to a non-https address")
            }
        });
        let client = reqwest::Client::builder()
            .timeout(config.fetch_timeout)
            .redirect(policy)
            .user_agent(concat!("serene-sources/", env!("CARGO_PKG_VERSION")))
            .build()
            .unwrap_or_default();
        Sources {
            store,
            runtime,
            secrets,
            data_dir,
            cfg: config,
            client,
            repos: Mutex::new(HashMap::new()),
            op_lock: tokio::sync::Mutex::new(()),
            restoring: std::sync::atomic::AtomicBool::new(false),
            fetch_locks: Mutex::new(HashMap::new()),
            last_end: Mutex::new(HashMap::new()),
            streams: Mutex::new(HashMap::new()),
        }
    }

    pub(crate) fn repos_lock(&self) -> MutexGuard<'_, HashMap<String, Fetched>> {
        self.repos.lock().unwrap_or_else(|e| e.into_inner())
    }

    // ---------------------------------------------------------------- network

    /// Parse and scheme-check a repo URL.
    pub(crate) fn parse_repo_url(&self, url: &str) -> Result<Url> {
        let u = Url::parse(url.trim())
            .map_err(|_| SereneError::InvalidInput(format!("{url:?} is not a valid link")))?;
        let ok = u.scheme() == "https" || (self.cfg.allow_http && u.scheme() == "http");
        if !ok || u.host_str().is_none() {
            return Err(SereneError::InvalidInput(
                "repo links must start with https://".into(),
            ));
        }
        Ok(u)
    }

    async fn get_bytes(&self, url: &Url, cap: u64) -> std::result::Result<Vec<u8>, FetchError> {
        let net = |e: reqwest::Error| SereneError::Network(format!("could not fetch {url}: {e}"));
        let mut resp = self.client.get(url.clone()).send().await.map_err(net)?;
        if !resp.status().is_success() {
            return Err(SereneError::Network(format!("{url} returned {}", resp.status())).into());
        }
        if resp.content_length().is_some_and(|l| l > cap) {
            return Err(FetchError::TooLarge);
        }
        let mut out = Vec::new();
        while let Some(chunk) = resp.chunk().await.map_err(net)? {
            if out.len() as u64 + chunk.len() as u64 > cap {
                return Err(FetchError::TooLarge);
            }
            out.extend_from_slice(&chunk);
        }
        Ok(out)
    }

    /// Fetch, parse and validate repo.json; remember it for offline use.
    pub(crate) async fn fetch_repo(&self, url: &str) -> Result<RepoIndex> {
        let u = self.parse_repo_url(url)?;
        let bytes = match self.get_bytes(&u, self.cfg.max_file_bytes).await {
            Ok(b) => b,
            Err(FetchError::TooLarge) => {
                return Err(SereneError::InvalidInput(format!("{url} is too large")));
            }
            Err(FetchError::Other(e)) => return Err(e),
        };
        let body = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(&bytes);
        let index: RepoIndex = serde_json::from_slice(body).map_err(|e| {
            SereneError::InvalidInput(format!("{url} is not a valid repo.json: {e}"))
        })?;
        validate::validate_index(&index, self.cfg.max_file_bytes)?;
        self.repos_lock().insert(
            url.to_string(),
            Fetched {
                index: index.clone(),
                at: now_ms(),
            },
        );
        Ok(index)
    }

    /// The cached index of a repo, if fetched this session.
    pub(crate) fn cached_index(&self, url: &str) -> Option<RepoIndex> {
        self.repos_lock().get(url).map(|f| f.index.clone())
    }

    pub(crate) fn fetched_at(&self, url: &str) -> Option<UnixMs> {
        self.repos_lock().get(url).map(|f| f.at)
    }

    /// Fresh index, falling back to the cached one if the fetch fails.
    pub(crate) async fn fresh_or_cached(&self, url: &str) -> Result<RepoIndex> {
        match self.fetch_repo(url).await {
            Ok(i) => Ok(i),
            Err(e) => self.cached_index(url).ok_or(e),
        }
    }

    // ---------------------------------------------------------------- install

    /// Download and verify every file of `entry`. Nothing is written.
    pub(crate) async fn download_entry(
        &self,
        repo_url: &str,
        entry: &RepoEntry,
    ) -> Result<Vec<(String, Vec<u8>)>> {
        let base = self.parse_repo_url(repo_url)?;
        let mut files = Vec::new();
        for f in &entry.files {
            let mismatch = || SereneError::HashMismatch(format!("{}/{}", entry.id, f.path));
            let url = base
                .join(&format!("{}/{}", entry.path, f.path))
                .map_err(|_| SereneError::InvalidInput(format!("bad file link for {}", f.path)))?;
            // One byte of slack lets an over-long file be caught as a size mismatch.
            let cap = (f.size + 1).min(self.cfg.max_file_bytes + 1);
            let bytes = match self.get_bytes(&url, cap).await {
                Ok(b) => b,
                Err(FetchError::TooLarge) => return Err(mismatch()),
                Err(FetchError::Other(e)) => return Err(e),
            };
            if bytes.len() as u64 != f.size || hex::encode(Sha256::digest(&bytes)) != f.sha256 {
                return Err(mismatch());
            }
            files.push((f.path.clone(), bytes));
        }
        Ok(files)
    }

    /// Install `entry` from a repo. Caller holds `op_lock`.
    pub(crate) async fn install_entry(
        &self,
        repo_url: &str,
        entry: &RepoEntry,
    ) -> Result<InstalledPlugin> {
        let files = self.download_entry(repo_url, entry).await?;
        self.finish_install(
            files,
            entry.files.clone(),
            Some(repo_url.to_string()),
            Some((&entry.id, &entry.version)),
        )
        .await
    }

    /// Everything after the files are in memory and verified. Caller holds `op_lock`.
    pub(crate) async fn finish_install(
        &self,
        files: Vec<(String, Vec<u8>)>,
        rows: Vec<RepoFile>,
        repo_url: Option<String>,
        expect: Option<(&str, &str)>,
    ) -> Result<InstalledPlugin> {
        let manifest_bytes = files
            .iter()
            .find(|(p, _)| p == "manifest.json")
            .map(|(_, b)| b.as_slice())
            .ok_or_else(|| SereneError::InvalidInput("manifest.json is missing".into()))?;
        let manifest_bytes = manifest_bytes
            .strip_prefix(&[0xEF, 0xBB, 0xBF])
            .unwrap_or(manifest_bytes);
        let manifest: PluginManifest = serde_json::from_slice(manifest_bytes)
            .map_err(|e| SereneError::InvalidInput(format!("bad manifest.json: {e}")))?;
        if !validate::is_safe_plugin_id(&manifest.id) {
            return Err(SereneError::InvalidInput(format!(
                "bad plugin id {:?}",
                manifest.id
            )));
        }
        if !validate::is_semver(&manifest.version) {
            return Err(SereneError::InvalidInput(format!(
                "{} has a bad version {:?}",
                manifest.id, manifest.version
            )));
        }
        if let Some((id, version)) = expect {
            if manifest.id != id || manifest.version != version {
                return Err(SereneError::InvalidInput(format!(
                    "manifest says {} {} but the repo lists {id} {version}",
                    manifest.id, manifest.version
                )));
            }
        }
        let js: Vec<(String, Vec<u8>)> = files
            .iter()
            .filter(|(p, _)| p.ends_with(".js"))
            .cloned()
            .collect();
        // Fail before touching disk if the entry module is missing or not text.
        disk::split_js(js, manifest.entry_file())?;

        let previous = self.store.plugin(&manifest.id).await?;
        let swap = disk::write_plugin_dir(&self.data_dir, &manifest.id, &files).await?;
        let now = now_ms();
        let plugin = InstalledPlugin {
            manifest: manifest.clone(),
            repo_url,
            enabled: previous.as_ref().is_none_or(|p| p.enabled),
            source_rank: previous.as_ref().and_then(|p| p.source_rank),
            installed_at: previous.as_ref().map_or(now, |p| p.installed_at),
            updated_at: now,
        };
        if plugin.enabled {
            if let Err(e) = self.load_from_disk(&manifest).await {
                swap.rollback().await;
                self.restore_runtime(&manifest.id, previous.as_ref()).await;
                return Err(e);
            }
        }
        if let Err(e) = self.store.save_plugin(&plugin, &rows).await {
            swap.rollback().await;
            self.restore_runtime(&manifest.id, previous.as_ref()).await;
            return Err(e);
        }
        swap.commit().await;
        Ok(plugin)
    }

    /// After a failed install: put the runtime back as it was (best effort).
    async fn restore_runtime(&self, id: &str, previous: Option<&InstalledPlugin>) {
        let _ = self.runtime.unload(id).await;
        if let Some(p) = previous.filter(|p| p.enabled) {
            if let Err(e) = self.load_from_disk(&p.manifest).await {
                tracing::warn!("could not reload previous {id}: {e}");
            }
        }
    }

    /// Read the plugin's `.js` files from disk and load it into the runtime.
    pub(crate) async fn load_from_disk(&self, manifest: &PluginManifest) -> Result<()> {
        let files = disk::read_tree(
            &disk::plugin_dir(&self.data_dir, &manifest.id),
            true,
            self.cfg.max_file_bytes,
            MAX_DIR_FILES,
        )
        .await?;
        let (code, modules) = disk::split_js(files, manifest.entry_file())?;
        let settings = self.runtime_settings(manifest).await?;
        let _ = self.runtime.unload(&manifest.id).await;
        self.runtime
            .load(PluginBundle {
                manifest: manifest.clone(),
                code,
                modules,
                settings,
            })
            .await
    }

    pub(crate) async fn install_dir(&self, dir: &str) -> Result<InstalledPlugin> {
        let root = std::path::Path::new(dir);
        let files = disk::read_tree(root, false, self.cfg.max_file_bytes, MAX_DIR_FILES)
            .await
            .map_err(|e| match e {
                SereneError::Storage(m) => {
                    SereneError::InvalidInput(format!("cannot read plugin folder {dir}: {m}"))
                }
                other => other,
            })?;
        let rows = files
            .iter()
            .map(|(p, b)| RepoFile {
                path: p.clone(),
                sha256: hex::encode(Sha256::digest(b)),
                size: b.len() as u64,
            })
            .collect();
        self.finish_install(files, rows, None, None).await
    }

    // --------------------------------------------------------------- settings

    /// `host.settings` for a plugin: manifest defaults, then stored values
    /// (secrets decrypted; skipped when locked or undecryptable). Values for
    /// keys the manifest no longer has are dropped.
    pub(crate) async fn runtime_settings(
        &self,
        manifest: &PluginManifest,
    ) -> Result<BTreeMap<String, SettingValue>> {
        let stored = self.store.plugin_settings(&manifest.id).await?;
        let mut out = BTreeMap::new();
        for s in &manifest.settings {
            if let Some(d) = &s.default {
                out.insert(s.key.clone(), d.clone());
            }
        }
        for (k, (v, secret)) in stored {
            if !manifest.settings.iter().any(|s| s.key == k) {
                continue;
            }
            if secret {
                let Ok(blob) = serde_json::from_value::<EncryptedBlob>(v) else {
                    continue;
                };
                match self.secrets.decrypt(&blob) {
                    Ok(plain) => {
                        out.insert(k, SettingValue::Text(plain));
                    }
                    Err(SereneError::Locked) => {}
                    Err(e) => tracing::warn!("could not decrypt {k} of {}: {e}", manifest.id),
                }
            } else if let Ok(sv) = serde_json::from_value::<SettingValue>(v) {
                out.insert(k, sv);
            }
        }
        Ok(out)
    }

    // ------------------------------------------------------------------ calls

    fn call_limit(&self, plugin_id: &str) -> Duration {
        let ms = self
            .runtime
            .loaded()
            .iter()
            .find(|m| m.id == plugin_id)
            .map_or(15_000, |m| m.effective_timeout_ms());
        Duration::from_millis(ms as u64) + self.cfg.call_grace
    }

    /// Record one call outcome for health. "Not implemented" (Unsupported)
    /// answers are dropped: they are not the source's fault. Stream attempts
    /// are also kept (newest few, in memory) to judge whether a source can play.
    pub(crate) async fn record_outcome(&self, outcome: &CallOutcome) -> Result<()> {
        if !outcome.ok && health::is_unsupported(outcome.error.as_deref()) {
            return Ok(());
        }
        if outcome.function == PluginFunction::ResolveStream {
            let mut m = self.streams.lock().unwrap_or_else(|e| e.into_inner());
            let q = m.entry(outcome.plugin_id.clone()).or_default();
            q.push_back((outcome.ok, outcome.at));
            while q.len() > health::STREAM_WINDOW {
                q.pop_front();
            }
        }
        self.store.record_health(outcome).await
    }

    /// Stream results (true = a stream came back) from the last day, oldest first.
    pub(crate) fn recent_streams(&self, plugin_id: &str, now: UnixMs) -> Vec<bool> {
        let m = self.streams.lock().unwrap_or_else(|e| e.into_inner());
        m.get(plugin_id)
            .map(|q| {
                q.iter()
                    .filter(|(_, at)| now - *at <= health::STREAM_MAX_AGE_MS)
                    .map(|(ok, _)| *ok)
                    .collect()
            })
            .unwrap_or_default()
    }

    /// The first required setting the user hasn't filled in (a secret counts
    /// as filled when one is stored, even while secrets are locked).
    pub async fn missing_required_setting(&self, plugin_id: &str) -> Result<Option<PluginSetting>> {
        let p = self.installed_plugin(plugin_id).await?;
        if !p.manifest.settings.iter().any(|s| s.required) {
            return Ok(None);
        }
        let stored = self.store.plugin_settings(plugin_id).await?;
        for s in p.manifest.settings.iter().filter(|s| s.required) {
            let filled = match stored.get(&s.key) {
                Some((_, true)) => true,
                Some((v, false)) => match serde_json::from_value::<SettingValue>(v.clone()) {
                    Ok(SettingValue::Text(t)) => !t.trim().is_empty(),
                    Ok(_) => true,
                    Err(_) => false,
                },
                None => {
                    matches!(&s.default, Some(d) if !matches!(d, SettingValue::Text(t) if t.trim().is_empty()))
                }
            };
            if !filled {
                return Ok(Some(s.clone()));
            }
        }
        Ok(None)
    }

    /// Run one plugin call, record its outcome for health, return its result.
    pub(crate) async fn timed<T>(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        fut: impl std::future::Future<Output = Result<T>>,
    ) -> Result<T> {
        let started = std::time::Instant::now();
        let res = match tokio::time::timeout(self.call_limit(plugin_id), fut).await {
            Ok(r) => r,
            Err(_) => Err(SereneError::plugin(
                plugin_id,
                PluginErrorCode::Timeout,
                "the call took too long",
            )),
        };
        // A plugin does one call at a time. The time spent behind another one
        // says nothing about the source.
        let ran = {
            let now = std::time::Instant::now();
            let mut m = self.last_end.lock().unwrap_or_else(|e| e.into_inner());
            let before = m.insert(plugin_id.to_string(), now).unwrap_or(started);
            now.duration_since(before.max(started))
        };
        let err = res.as_ref().err();
        let outcome = CallOutcome {
            plugin_id: plugin_id.into(),
            function,
            ok: res.is_ok(),
            timed_out: matches!(
                err,
                Some(SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                })
            ),
            duration_ms: ran.as_millis().min(u32::MAX as u128) as u32,
            error: err.map(|e| e.to_string()),
            at: now_ms(),
        };
        if let Err(e) = self.record_outcome(&outcome).await {
            tracing::warn!("could not record health for {plugin_id}: {e}");
        }
        res
    }

    pub(crate) async fn installed_plugin(&self, plugin_id: &str) -> Result<InstalledPlugin> {
        self.store
            .plugin(plugin_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("plugin {plugin_id}")))
    }

    pub(crate) fn lrclib_id() -> &'static str {
        LRCLIB
    }
}
