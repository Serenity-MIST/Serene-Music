use crate::config::HostConfig;
use crate::engine::{Engine, EngineFail, Sources};
use crate::limiter::RateLimiter;
use crate::logs::LogBuffer;
use crate::shared::{Deadline, Shared};
use async_trait::async_trait;
use futures::FutureExt;
use parking_lot::{Mutex, RwLock};
use serde::de::DeserializeOwned;
use serde_json::Value;
use serene_types::traits::{PluginRuntime, PluginStore};
use serene_types::*;
use std::collections::{BTreeMap, HashMap};
use std::panic::AssertUnwindSafe;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, oneshot};

/// One call queued for a plugin's worker thread.
struct Call {
    function: &'static str,
    args_json: String,
    /// Fixed when the call is made, so time spent queued counts too.
    deadline: Instant,
    /// When the call was queued (for the `start timing:` lines).
    queued_at: Instant,
    reply: oneshot::Sender<Result<String, SereneError>>,
}

struct PluginHandle {
    manifest: PluginManifest,
    shared: Arc<Shared>,
    tx: mpsc::UnboundedSender<Call>,
}

/// QuickJS implementation of [`PluginRuntime`]. See the crate README.
pub struct QuickJsRuntime {
    store: Arc<dyn PluginStore>,
    env: HostEnv,
    config: Arc<HostConfig>,
    plugins: RwLock<HashMap<String, Arc<PluginHandle>>>,
    // Kept per plugin id across reloads/unloads: the rate limit must not
    // reset by reloading, and logs help to debug a plugin that failed to load.
    limiters: Mutex<HashMap<String, Arc<RateLimiter>>>,
    logs: Mutex<HashMap<String, Arc<LogBuffer>>>,
}

impl QuickJsRuntime {
    /// Production settings. `store` backs `host.cache`; `env` is `host.env`.
    pub fn new(store: Arc<dyn PluginStore>, env: HostEnv) -> Self {
        Self::with_config(store, env, HostConfig::default())
    }

    /// Same, with test seams (see [`HostConfig`]).
    pub fn with_config(store: Arc<dyn PluginStore>, env: HostEnv, config: HostConfig) -> Self {
        QuickJsRuntime {
            store,
            env,
            config: Arc::new(config),
            plugins: RwLock::new(HashMap::new()),
            limiters: Mutex::new(HashMap::new()),
            logs: Mutex::new(HashMap::new()),
        }
    }

    fn handle(&self, plugin_id: &str) -> Result<Arc<PluginHandle>> {
        self.plugins
            .read()
            .get(plugin_id)
            .cloned()
            .ok_or_else(|| SereneError::NotFound(format!("plugin {plugin_id} is not loaded")))
    }

    fn limiter_for(&self, m: &PluginManifest) -> Arc<RateLimiter> {
        let mut map = self.limiters.lock();
        match map.get(&m.id) {
            Some(l) if l.spec() == m.rate_limit => l.clone(),
            _ => {
                let l = Arc::new(RateLimiter::new(m.rate_limit));
                map.insert(m.id.clone(), l.clone());
                l
            }
        }
    }

    fn logs_for(&self, id: &str) -> Arc<LogBuffer> {
        self.logs
            .lock()
            .entry(id.to_string())
            .or_insert_with(|| Arc::new(LogBuffer::new(self.config.log_capacity)))
            .clone()
    }

    /// Call a plugin function with raw JSON arguments and get the raw JSON
    /// result (no conversion into `Provider*` types). Same checks as the typed
    /// calls: `NotFound` if unloaded, `Unsupported` if not in `provides`
    /// (without running JS), `Timeout` and thrown-error mapping. Meant for
    /// tests and tooling.
    pub async fn call_raw(
        &self,
        plugin_id: &str,
        function: &str,
        args: Vec<Value>,
    ) -> Result<Value> {
        let h = self.handle(plugin_id)?;
        let Some(f) = h.manifest.provides.iter().find(|f| f.js_name() == function) else {
            return Err(SereneError::plugin(
                plugin_id,
                PluginErrorCode::Unsupported,
                format!("{plugin_id} does not provide {function}"),
            ));
        };
        let function = f.js_name();
        let args_json = serde_json::to_string(&args)?;
        let queued_at = Instant::now();
        let deadline = queued_at + Duration::from_millis(h.manifest.effective_timeout_ms() as u64);
        let (tx, rx) = oneshot::channel();
        h.tx.send(Call {
            function,
            args_json,
            deadline,
            queued_at,
            reply: tx,
        })
        .map_err(|_| worker_gone(plugin_id))?;
        let raw = rx.await.map_err(|_| worker_gone(plugin_id))??;
        let v: Value = serde_json::from_str(&raw).map_err(|e| {
            SereneError::plugin(
                plugin_id,
                PluginErrorCode::BadResponse,
                format!("host returned bad JSON: {e}"),
            )
        })?;
        if let Some(err) = v.get("err") {
            let code = err.get("code").and_then(Value::as_str).unwrap_or("");
            let message = err
                .get("message")
                .and_then(Value::as_str)
                .unwrap_or("the plugin failed");
            return Err(SereneError::plugin(plugin_id, map_code(code), message));
        }
        Ok(v.get("ok").cloned().unwrap_or(Value::Null))
    }

    async fn call_typed<T: DeserializeOwned>(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        args: Vec<Value>,
    ) -> Result<Option<T>> {
        let v = self.call_raw(plugin_id, function.js_name(), args).await?;
        if v.is_null() {
            return Ok(None);
        }
        serde_json::from_value(v).map(Some).map_err(|e| {
            SereneError::plugin(
                plugin_id,
                PluginErrorCode::BadResponse,
                format!(
                    "{} returned something the SDK types don't accept: {e}",
                    function.js_name()
                ),
            )
        })
    }

    async fn call_required<T: DeserializeOwned + Default>(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        args: Vec<Value>,
    ) -> Result<T> {
        Ok(self
            .call_typed(plugin_id, function, args)
            .await?
            .unwrap_or_default())
    }
}

fn worker_gone(plugin_id: &str) -> SereneError {
    SereneError::plugin(
        plugin_id,
        PluginErrorCode::Script,
        "the plugin's worker stopped unexpectedly",
    )
}

fn map_code(code: &str) -> PluginErrorCode {
    match code {
        "blocked_domain" => PluginErrorCode::BlockedDomain,
        "timeout" => PluginErrorCode::Timeout,
        "network" => PluginErrorCode::Network,
        "rate_limited" => PluginErrorCode::RateLimited,
        "not_found" => PluginErrorCode::NotFound,
        "auth" => PluginErrorCode::Auth,
        "unsupported" => PluginErrorCode::Unsupported,
        "bad_response" => PluginErrorCode::BadResponse,
        _ => PluginErrorCode::Script,
    }
}

fn to_value<T: serde::Serialize>(v: &T) -> Result<Value> {
    Ok(serde_json::to_value(v)?)
}

// ---------------------------------------------------------------------------
// Worker thread
// ---------------------------------------------------------------------------

fn worker(
    shared: Arc<Shared>,
    sources: Sources,
    mut rx: mpsc::UnboundedReceiver<Call>,
    ready: oneshot::Sender<std::result::Result<(), String>>,
    load_deadline: Instant,
) {
    let rt = match tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
    {
        Ok(rt) => rt,
        Err(e) => {
            let _ = ready.send(Err(format!("could not start the plugin's worker: {e}")));
            return;
        }
    };
    rt.block_on(async move {
        // One client for every plugin: the warm-up opens connections on it.
        let client = match crate::client::shared_client() {
            Ok(c) => c,
            Err(msg) => {
                let _ = ready.send(Err(msg));
                return;
            }
        };
        let mut engine = match Engine::build(&shared, &sources, &client, load_deadline).await {
            Ok(e) => {
                let _ = ready.send(Ok(()));
                Some(e)
            }
            Err(msg) => {
                let _ = ready.send(Err(msg));
                return;
            }
        };

        while let Some(call) = rx.recv().await {
            let id = shared.manifest.id.clone();
            let queued_ms = call.queued_at.elapsed().as_millis() as u64;
            shared.stats.reset();
            let ran = Instant::now();
            let outcome =
                AssertUnwindSafe(handle_call(&shared, &sources, &client, &mut engine, &call))
                    .catch_unwind()
                    .await;
            log_call(&shared, call.function, queued_ms, ran.elapsed(), &outcome);
            let reply = match outcome {
                Ok(r) => r,
                Err(_) => {
                    engine = None;
                    Err(SereneError::plugin(
                        &id,
                        PluginErrorCode::Script,
                        "the plugin host hit an internal error",
                    ))
                }
            };
            let _ = call.reply.send(reply);
        }
        drop(engine);
    });
}

/// One `start timing:` line per plugin call: info when the whole call (queue
/// wait and run) took 300 ms or more, else debug. Never has a URL or the
/// plugin's own error text, only the error code.
fn log_call(
    sh: &Shared,
    function: &str,
    queued_ms: u64,
    ran: Duration,
    outcome: &std::thread::Result<Result<String, SereneError>>,
) {
    use std::sync::atomic::Ordering::Relaxed;
    let run_ms = ran.as_millis() as u64;
    let total = queued_ms + run_ms;
    let result = match outcome {
        Ok(Ok(_)) => "ok".to_string(),
        Ok(Err(SereneError::Plugin { code, .. })) => format!("err:{code:?}"),
        Ok(Err(_)) => "err".to_string(),
        Err(_) => "err:panic".to_string(),
    };
    let st = &sh.stats;
    macro_rules! line {
        ($lvl:ident) => {
            tracing::$lvl!(
                "start timing: plugin call plugin={} fn={function} ms={total} queued_ms={queued_ms} run_ms={run_ms} fetches={} fetch_ms={} limiter_ms={} retry_ms={} rebuild_ms={} result={result}",
                sh.manifest.id,
                st.fetches.load(Relaxed),
                st.fetch_ms.load(Relaxed),
                st.limiter_ms.load(Relaxed),
                st.retry_ms.load(Relaxed),
                st.rebuild_ms.load(Relaxed),
            )
        };
    }
    if total >= SLOW_CALL_MS {
        line!(info)
    } else {
        line!(debug)
    }
}

/// A plugin call at least this long (queue wait included) is logged at info.
const SLOW_CALL_MS: u64 = 300;

async fn handle_call(
    shared: &Arc<Shared>,
    sources: &Sources,
    client: &reqwest::Client,
    engine: &mut Option<Engine>,
    call: &Call,
) -> Result<String, SereneError> {
    let id = &shared.manifest.id;
    let timeout_err = || {
        SereneError::plugin(
            id,
            PluginErrorCode::Timeout,
            format!(
                "{}.{} took longer than {} ms",
                id,
                call.function,
                shared.manifest.effective_timeout_ms()
            ),
        )
    };
    if Instant::now() >= call.deadline {
        return Err(timeout_err());
    }
    if engine.is_none() {
        // After a timeout the old JS state is thrown away and rebuilt.
        let rebuilding = Instant::now();
        let built = Engine::build(shared, sources, client, call.deadline).await;
        crate::shared::CallStats::add(&shared.stats.rebuild_ms, rebuilding.elapsed());
        match built {
            Ok(e) => *engine = Some(e),
            Err(msg) => return Err(SereneError::plugin(id, PluginErrorCode::Script, msg)),
        }
    }
    let eng = engine.as_mut().expect("engine just built");
    match eng
        .call(shared, call.function, call.args_json.clone(), call.deadline)
        .await
    {
        Ok(s) => Ok(s),
        Err(EngineFail::Timeout) => {
            *engine = None;
            Err(timeout_err())
        }
        Err(EngineFail::Other(msg)) => {
            *engine = None;
            Err(SereneError::plugin(id, PluginErrorCode::Script, msg))
        }
    }
}

// ---------------------------------------------------------------------------
// PluginRuntime
// ---------------------------------------------------------------------------

#[async_trait]
impl PluginRuntime for QuickJsRuntime {
    async fn load(&self, bundle: PluginBundle) -> Result<()> {
        let manifest = bundle.manifest.clone();
        if manifest.sdk != PLUGIN_SDK_VERSION {
            return Err(SereneError::InvalidInput(format!(
                "plugin {} needs SDK {}, this app supports SDK {}",
                manifest.id, manifest.sdk, PLUGIN_SDK_VERSION
            )));
        }
        let id = manifest.id.clone();

        // Defaults from the manifest, then the user's values on top.
        let mut settings: BTreeMap<String, SettingValue> = BTreeMap::new();
        for s in &manifest.settings {
            if let Some(d) = &s.default {
                settings.insert(s.key.clone(), d.clone());
            }
        }
        settings.extend(bundle.settings.clone());
        let settings_json = serde_json::to_string(&settings)?;

        let shared = Arc::new(Shared {
            manifest: manifest.clone(),
            config: self.config.clone(),
            env: self.env.clone(),
            store: self.store.clone(),
            handle: tokio::runtime::Handle::current(),
            limiter: self.limiter_for(&manifest),
            logs: self.logs_for(&id),
            settings_json: Mutex::new(Arc::new(settings_json)),
            deadline: Deadline::new(),
            stats: crate::shared::CallStats::default(),
            host_failures: Mutex::new(Default::default()),
        });
        let sources = Sources::new(manifest.entry_file(), bundle.code, &bundle.modules);
        let (tx, rx) = mpsc::unbounded_channel();
        let (ready_tx, ready_rx) = oneshot::channel();
        let load_deadline =
            Instant::now() + Duration::from_millis(manifest.effective_timeout_ms() as u64);

        let sh = shared.clone();
        std::thread::Builder::new()
            .name(format!("serene-plugin-{id}"))
            .stack_size(8 * 1024 * 1024)
            .spawn(move || worker(sh, sources, rx, ready_tx, load_deadline))
            .map_err(|e| {
                SereneError::plugin(
                    &id,
                    PluginErrorCode::Script,
                    format!("could not start a worker thread: {e}"),
                )
            })?;

        match ready_rx.await {
            Ok(Ok(())) => {}
            Ok(Err(msg)) => return Err(SereneError::plugin(&id, PluginErrorCode::Script, msg)),
            Err(_) => return Err(worker_gone(&id)),
        }
        let new = Arc::new(PluginHandle {
            manifest,
            shared,
            tx,
        });
        // The old instance (if any) drops here; its worker thread then ends.
        self.plugins.write().insert(id, new);
        Ok(())
    }

    async fn unload(&self, plugin_id: &str) -> Result<()> {
        self.plugins.write().remove(plugin_id);
        Ok(())
    }

    fn loaded(&self) -> Vec<PluginManifest> {
        let mut v: Vec<PluginManifest> = self
            .plugins
            .read()
            .values()
            .map(|h| h.manifest.clone())
            .collect();
        v.sort_by(|a, b| a.id.cmp(&b.id));
        v
    }

    async fn update_settings(
        &self,
        plugin_id: &str,
        settings: BTreeMap<String, SettingValue>,
    ) -> Result<()> {
        let h = self.handle(plugin_id)?;
        let json = serde_json::to_string(&settings)?;
        *h.shared.settings_json.lock() = Arc::new(json);
        Ok(())
    }

    async fn search(
        &self,
        plugin_id: &str,
        query: &ProviderSearchQuery,
    ) -> Result<ProviderSearchResults> {
        self.call_required(plugin_id, PluginFunction::Search, vec![to_value(query)?])
            .await
    }

    async fn get_track(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderTrack>> {
        self.call_typed(plugin_id, PluginFunction::GetTrack, vec![Value::from(id)])
            .await
    }

    async fn get_album(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderAlbum>> {
        self.call_typed(plugin_id, PluginFunction::GetAlbum, vec![Value::from(id)])
            .await
    }

    async fn get_artist(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderArtist>> {
        self.call_typed(plugin_id, PluginFunction::GetArtist, vec![Value::from(id)])
            .await
    }

    async fn get_playlist(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderPlaylist>> {
        self.call_typed(
            plugin_id,
            PluginFunction::GetPlaylist,
            vec![Value::from(id)],
        )
        .await
    }

    async fn related(&self, plugin_id: &str, query: &RelatedQuery) -> Result<RelatedResults> {
        self.call_required(plugin_id, PluginFunction::Related, vec![to_value(query)?])
            .await
    }

    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>> {
        self.call_typed(
            plugin_id,
            PluginFunction::ResolveStream,
            vec![to_value(request)?],
        )
        .await
    }

    async fn get_lyrics(
        &self,
        plugin_id: &str,
        query: &LyricsQuery,
    ) -> Result<Option<ProviderLyrics>> {
        self.call_typed(plugin_id, PluginFunction::GetLyrics, vec![to_value(query)?])
            .await
    }

    async fn new_releases(
        &self,
        plugin_id: &str,
        query: &NewReleasesQuery,
    ) -> Result<Vec<ProviderAlbum>> {
        self.call_required(
            plugin_id,
            PluginFunction::NewReleases,
            vec![to_value(query)?],
        )
        .await
    }

    async fn import_playlist(&self, plugin_id: &str, url: &str) -> Result<ImportedPlaylist> {
        self.call_typed(
            plugin_id,
            PluginFunction::ImportPlaylist,
            vec![Value::from(url)],
        )
        .await?
        .ok_or_else(|| {
            SereneError::plugin(
                plugin_id,
                PluginErrorCode::BadResponse,
                "importPlaylist returned nothing",
            )
        })
    }

    fn recent_logs(&self, plugin_id: &str, limit: usize) -> Vec<PluginLogLine> {
        match self.logs.lock().get(plugin_id) {
            Some(l) => l.recent(limit),
            None => Vec::new(),
        }
    }
}
