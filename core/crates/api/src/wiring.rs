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
    let data_dir = PathBuf::from(&config.data_dir);
    let store = serene_library::SqliteStore::open(data_dir.join("serene.db")).await?;
    Ok(build_on_store(store, config))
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
    let data_dir = PathBuf::from(&config.data_dir);
    let store = Arc::new(store);
    let library: Arc<dyn LibraryStore> = store.clone();
    let plugin_store: Arc<dyn PluginStore> = store.clone();
    let device_store: Arc<dyn DeviceStore> = store.clone();
    let sync_store: Arc<dyn SyncStore> = store;

    let secrets: Arc<dyn Secrets> = Arc::new(serene_secrets::SecretBox::new(library.clone()));
    let env = st::HostEnv {
        sdk: st::PLUGIN_SDK_VERSION,
        core_version: st::CORE_VERSION.to_string(),
        platform: config.platform.as_str().to_string(),
        country: config.country.clone(),
        locale: config.locale.clone(),
    };
    let runtime: Arc<dyn PluginRuntime> = Arc::new(serene_plugin_host::QuickJsRuntime::new(
        plugin_store.clone(),
        env,
    ));
    let sources: Arc<dyn SourceManager> = Arc::new(serene_sources::Sources::with_config(
        plugin_store.clone(),
        runtime.clone(),
        secrets.clone(),
        data_dir,
        sources_config,
    ));
    let catalog: Arc<dyn Catalog> = Arc::new(serene_catalog::CatalogService::new(
        library.clone(),
        sources.clone(),
    ));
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
    let local_files = serene_downloads::LocalScanner::new(library.clone(), device_store.clone());
    let sync = serene_sync::SupabaseSync::new(
        library.clone(),
        sync_store.clone(),
        plugin_store.clone(),
        sources.clone(),
        config.device_name.clone(),
    );
    Services {
        stats: Arc::new(serene_stats::StatsService::new(library.clone())),
        mixes: Arc::new(serene_mixes::MixService::new(
            library.clone(),
            catalog.clone(),
        )),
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
    }
}
