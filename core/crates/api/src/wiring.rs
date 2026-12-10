//! Builds the real modules from a [`CoreConfig`]: one SQLite database behind
//! the four store traits, then plugin host, sources, catalog, matcher, queue,
//! downloads and local files, stats, mixes, lyrics, sync and secrets.
//!
//! Used by `init_core` and by the `serene` CLI. Not exposed to Dart.

use serene_types as st;
use serene_types::traits::{
    Catalog, DeviceStore, LibraryStore, Matcher, PluginRuntime, PluginStore, Secrets,
    SourceManager, SyncStore,
};
use std::path::PathBuf;
use std::sync::Arc;

pub use serene_types::traits::Services;

/// Open the database in `config.data_dir` and build every module.
/// Must run inside a tokio runtime (the plugin host captures its handle).
#[flutter_rust_bridge::frb(ignore)]
pub async fn build_services(config: &st::CoreConfig) -> anyhow::Result<Services> {
    Ok(build_services_with_engine(config).await?.0)
}

/// Like [`build_services`], also returning the concrete catalog (the search
/// screen needs its streamed, time-boxed search).
#[flutter_rust_bridge::frb(ignore)]
pub async fn build_services_with_engine(
    config: &st::CoreConfig,
) -> anyhow::Result<(Services, Arc<serene_catalog::CatalogService>)> {
    let data_dir = PathBuf::from(&config.data_dir);
    let store = serene_library::SqliteStore::open(data_dir.join("serene.db")).await?;
    Ok(build_with_engine(
        store,
        config,
        serene_sources::SourcesConfig::default(),
    ))
}

/// Build every module on an already opened store, production settings.
#[flutter_rust_bridge::frb(ignore)]
pub fn build_on_store(store: serene_library::SqliteStore, config: &st::CoreConfig) -> Services {
    build_with(store, config, serene_sources::SourcesConfig::default())
}

/// Like [`build_on_store`] with your own plugin-source settings (the CLI's
/// `--allow-http`, for a plugin repo served from this PC).
#[flutter_rust_bridge::frb(ignore)]
pub fn build_with(
    store: serene_library::SqliteStore,
    config: &st::CoreConfig,
    sources_config: serene_sources::SourcesConfig,
) -> Services {
    build_with_engine(store, config, sources_config).0
}

/// [`build_with`], also returning the concrete catalog.
#[flutter_rust_bridge::frb(ignore)]
pub fn build_with_engine(
    store: serene_library::SqliteStore,
    config: &st::CoreConfig,
    sources_config: serene_sources::SourcesConfig,
) -> (Services, Arc<serene_catalog::CatalogService>) {
    let data_dir = PathBuf::from(&config.data_dir);
    let store = Arc::new(store);
    let library: Arc<dyn LibraryStore> = store.clone();
    let plugin_store: Arc<dyn PluginStore> = store.clone();
    let device_store: Arc<dyn DeviceStore> = store.clone();
    let sync_store: Arc<dyn SyncStore> = store.clone();
    serene_library::register_store(&store);

    let secrets: Arc<dyn Secrets> = Arc::new(serene_secrets::SecretBox::new(library.clone()));
    let env = st::HostEnv {
        sdk: st::PLUGIN_SDK_VERSION,
        core_version: crate::core_api::CORE_VERSION.to_string(),
        platform: config.platform.as_str().to_string(),
        country: config.country.clone(),
        locale: config.locale.clone(),
    };
    let runtime: Arc<dyn PluginRuntime> = Arc::new(serene_plugin_host::QuickJsRuntime::new(
        plugin_store.clone(),
        env,
    ));
    let concrete = Arc::new(serene_sources::Sources::with_config(
        plugin_store.clone(),
        runtime.clone(),
        secrets.clone(),
        data_dir,
        sources_config,
    ));
    let sources: Arc<dyn SourceManager> = concrete.clone();
    register_sources(&sources, &concrete);
    let engine = Arc::new(serene_catalog::CatalogService::new(
        library.clone(),
        sources.clone(),
    ));
    let catalog: Arc<dyn Catalog> = engine.clone();
    let matcher: Arc<dyn Matcher> = Arc::new(serene_matcher::StreamMatcher::new(
        library.clone(),
        device_store.clone(),
        sources.clone(),
        catalog.clone(),
    ));
    let downloads = serene_downloads::DownloadManager::new(
        device_store.clone(),
        library.clone(),
        matcher.clone(),
        PathBuf::from(&config.download_dir),
    );
    downloads.set_plugin_store(plugin_store.clone());
    let local_files = serene_downloads::LocalScanner::new(library.clone(), device_store.clone());
    let sync = serene_sync::SupabaseSync::new(
        library.clone(),
        sync_store.clone(),
        plugin_store.clone(),
        sources.clone(),
        config.device_name.clone(),
    );
    // Playlist cover pictures live in the app's data folder and sync with the account.
    sync.set_data_dir(PathBuf::from(&config.data_dir));
    // Changes that failed 10 times get one more try at the start of every round.
    {
        let store = store.clone();
        sync.set_failed_retry(Arc::new(move || {
            let store = store.clone();
            Box::pin(async move { store.revive_failed_outbox().await.unwrap_or_default() })
        }));
    }
    let services = Services {
        stats: Arc::new(serene_stats::StatsService::new(library.clone())),
        mixes: Arc::new(
            serene_mixes::MixService::new(library.clone(), catalog.clone()).with_shared_history(),
        ),
        lyrics: Arc::new(serene_lyrics::LyricsService::new(
            sources.clone(),
            plugin_store.clone(),
        )),
        queue: Arc::new(serene_queue::Queue::new()),
        library,
        plugin_store,
        device_store,
        sync_store,
        runtime,
        sources,
        catalog,
        matcher,
        downloads,
        local_files,
        sync,
        secrets,
    };
    (services, engine)
}

// ---------------------------------------------------------------------------
// Restoring sources that arrived by sync (rows without files)
// ---------------------------------------------------------------------------

type Registry = std::sync::Mutex<Vec<(usize, std::sync::Weak<serene_sources::Sources>)>>;
static SOURCES: Registry = std::sync::Mutex::new(Vec::new());

fn key(s: &Arc<dyn SourceManager>) -> usize {
    Arc::as_ptr(s) as *const () as usize
}

/// Remember the concrete `Sources` behind a `dyn SourceManager`, so the api can
/// call its extra (non-trait) methods. Dead entries are dropped.
fn register_sources(dynamic: &Arc<dyn SourceManager>, concrete: &Arc<serene_sources::Sources>) {
    let mut v = SOURCES.lock().unwrap_or_else(|e| e.into_inner());
    v.retain(|(_, w)| w.strong_count() > 0);
    v.push((key(dynamic), Arc::downgrade(concrete)));
}

/// The concrete `Sources` behind this manager (None for fakes in tests).
#[flutter_rust_bridge::frb(ignore)]
pub(crate) fn concrete_sources(
    dynamic: &Arc<dyn SourceManager>,
) -> Option<Arc<serene_sources::Sources>> {
    let k = key(dynamic);
    let v = SOURCES.lock().unwrap_or_else(|e| e.into_inner());
    v.iter()
        .find(|(x, _)| *x == k)
        .and_then(|(_, w)| w.upgrade())
}

/// Runs "restore missing sources" passes: one at a time, retried with backoff.
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct RestoreDriver {
    sources: Arc<serene_sources::Sources>,
    running: std::sync::atomic::AtomicBool,
    again: std::sync::atomic::AtomicBool,
    wake: tokio::sync::Notify,
    delays: Vec<std::time::Duration>,
}

impl RestoreDriver {
    pub(crate) fn new(
        sources: Arc<serene_sources::Sources>,
        delays: Vec<std::time::Duration>,
    ) -> Arc<Self> {
        Arc::new(RestoreDriver {
            sources,
            running: Default::default(),
            again: Default::default(),
            wake: Default::default(),
            delays,
        })
    }

    /// Run a pass now (or once more after the running one). Returns at once.
    /// Must be called inside the tokio runtime.
    pub(crate) fn trigger(self: &Arc<Self>) {
        use std::sync::atomic::Ordering::SeqCst;
        self.again.store(true, SeqCst);
        self.wake.notify_one();
        if !self.running.swap(true, SeqCst) {
            let me = self.clone();
            tokio::spawn(async move { me.worker().await });
        }
    }

    /// After load_all at start-up: restore only if an enabled source has no files.
    pub(crate) async fn trigger_if_missing(self: &Arc<Self>) {
        match self.sources.needs_restore().await {
            Ok(true) => self.trigger(),
            Ok(false) => {}
            Err(e) => tracing::warn!(error = %e, "sources restore: could not check files"),
        }
    }

    /// Start reacting to sync: remote changes to repos or plugins start a pass at once.
    pub(crate) fn watch_sync(self: &Arc<Self>, sync: &Arc<dyn st::traits::SyncEngine>) {
        use futures::StreamExt;
        let mut events = sync.events();
        let me = self.clone();
        tokio::spawn(async move {
            while let Some(e) = events.next().await {
                if let st::SyncEvent::RemoteChanges { tables, .. } = e {
                    if tables.iter().any(|t| t == "repos" || t == "plugins") {
                        me.trigger();
                    }
                }
            }
        });
    }

    async fn worker(self: Arc<Self>) {
        use std::sync::atomic::Ordering::SeqCst;
        let mut attempt = 0;
        loop {
            self.again.store(false, SeqCst);
            let started = std::time::Instant::now();
            let retry = match self.sources.restore_missing().await {
                Ok(s) => {
                    if !s.busy {
                        tracing::info!(
                            "sources restore: repos={} plugins restored={} skipped={} failed={} secs={:.1}",
                            s.repos,
                            s.restored.len(),
                            s.skipped.len(),
                            s.failed.len(),
                            started.elapsed().as_secs_f32()
                        );
                    }
                    s.needs_retry() || s.busy
                }
                Err(e) => {
                    tracing::warn!(error = %e, "sources restore failed");
                    true
                }
            };
            if self.again.load(SeqCst) {
                attempt = 0;
                continue; // triggered again while running
            }
            if retry && attempt < self.delays.len() {
                let d = self.delays[attempt];
                attempt += 1;
                tokio::select! {
                    _ = tokio::time::sleep(d) => {}
                    _ = self.wake.notified() => { attempt = 0; }
                }
                continue;
            }
            self.running.store(false, SeqCst);
            // A trigger that landed between the check and the store.
            if self.again.load(SeqCst) && !self.running.swap(true, SeqCst) {
                attempt = 0;
                continue;
            }
            return;
        }
    }
}

/// Retry waits after a failed pass.
pub(crate) fn restore_delays() -> Vec<std::time::Duration> {
    [30, 120, 600]
        .into_iter()
        .map(std::time::Duration::from_secs)
        .collect()
}

/// Build a driver for these services and start watching sync (None when the
/// sources manager is not the real one).
#[flutter_rust_bridge::frb(ignore)]
pub(crate) fn start_restore_driver(services: &Services) -> Option<Arc<RestoreDriver>> {
    let sources = concrete_sources(&services.sources)?;
    let d = RestoreDriver::new(sources, restore_delays());
    d.watch_sync(&services.sync);
    Some(d)
}
