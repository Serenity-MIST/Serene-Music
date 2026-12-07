//! In-memory fakes for every trait, returning realistic test data.
//!
//! Wave 1 chats build their own module against the traits and use these fakes
//! for modules other chats own. Everything lives in memory: no network, no
//! SQLite, no real crypto. Every fake is `Send + Sync` and follows the doc
//! comments on its trait.
//!
//! Quick start:
//! ```
//! # #[tokio::main(flavor = "current_thread")] async fn main() {
//! use serene_types::fakes;
//! let s = fakes::services();               // sample library, plugins loaded
//! let liked = s.library.liked_count().await.unwrap();
//! assert!(liked > 0);
//! # }
//! ```
//!
//! - [`data`]: sample artists, albums, songs, playlists, play events, plugin
//!   manifests and lyrics with fixed ids (`data::TRACK_01`, ...).
//! - [`services`] / [`empty_services`]: the whole [`Services`] bundle.
//! - [`FakeBundle`]: the same bundle with the concrete fakes, for tests that
//!   need the extra knobs (failing plugins, virtual files, ...).

pub mod catalog;
pub mod data;
pub mod downloads;
pub mod insights;
pub mod lyrics;
pub mod plugins;
pub mod queue;
pub mod secrets;
pub mod stores;
pub mod sync;
pub use crate::util;

pub use catalog::{FakeCatalog, FakeMatcher};
pub use downloads::{FakeDownloads, FakeLocalFiles, VirtualFile};
pub use insights::{FakeMixes, FakeStats};
pub use lyrics::FakeLyrics;
pub use plugins::{FakePluginRuntime, FakeSourceManager};
pub use queue::FakeQueueEngine;
pub use secrets::FakeSecrets;
pub use stores::FakeLibraryStore;
pub use sync::{FakeSyncEngine, FakeSyncServer};

use crate::ids::DeviceId;
use crate::traits::Services;
use std::sync::Arc;

/// Every fake as its concrete type, plus the [`Services`] bundle built from
/// them. Use it when a test needs a fake's extra methods; otherwise use
/// [`services`].
#[derive(Clone)]
pub struct FakeBundle {
    /// Implements all four store traits on one shared in-memory state.
    pub store: Arc<FakeLibraryStore>,
    pub runtime: Arc<FakePluginRuntime>,
    pub sources: Arc<FakeSourceManager>,
    pub catalog: Arc<FakeCatalog>,
    pub matcher: Arc<FakeMatcher>,
    pub queue: Arc<FakeQueueEngine>,
    pub downloads: Arc<FakeDownloads>,
    pub local_files: Arc<FakeLocalFiles>,
    pub stats: Arc<FakeStats>,
    pub mixes: Arc<FakeMixes>,
    pub lyrics: Arc<FakeLyrics>,
    pub sync: Arc<FakeSyncEngine>,
    /// The fake Supabase the sync engine talks to. Share it with a second
    /// bundle ([`FakeBundle::with_server`]) to test two devices syncing.
    pub server: FakeSyncServer,
    pub secrets: Arc<FakeSecrets>,
    /// The same fakes behind their traits.
    pub services: Services,
}

impl FakeBundle {
    /// Sample library (songs, playlists, likes, plays) on device "Phone",
    /// sample plugins installed and loaded.
    pub fn sample() -> Self {
        Self::build(
            true,
            DeviceId(data::DEVICE_PHONE.to_string()),
            FakeSyncServer::new(),
        )
    }

    /// Empty library (no songs, playlists or plays), sample plugins still
    /// installed and loaded so search and streams work.
    pub fn empty() -> Self {
        Self::build(
            false,
            DeviceId(data::DEVICE_PHONE.to_string()),
            FakeSyncServer::new(),
        )
    }

    /// A bundle for another device sharing `server` (sync tests). `seeded`
    /// picks sample or empty library.
    pub fn with_server(seeded: bool, device_id: DeviceId, server: FakeSyncServer) -> Self {
        Self::build(seeded, device_id, server)
    }

    fn build(seeded: bool, device_id: DeviceId, server: FakeSyncServer) -> Self {
        let store = Arc::new(FakeLibraryStore::new(device_id));
        store.seed_plugins();
        if seeded {
            store.seed_library();
        }
        let runtime = Arc::new(FakePluginRuntime::with_sample_plugins());
        let secrets = Arc::new(FakeSecrets::new(store.clone()));
        let sources = Arc::new(FakeSourceManager::new(
            store.clone(),
            runtime.clone(),
            secrets.clone(),
        ));
        let catalog = Arc::new(FakeCatalog::new(store.clone(), sources.clone()));
        let matcher = Arc::new(FakeMatcher::new(
            store.clone(),
            store.clone(),
            sources.clone(),
            catalog.clone(),
        ));
        let queue = Arc::new(FakeQueueEngine::new());
        let downloads = Arc::new(FakeDownloads::new(
            store.clone(),
            store.clone(),
            matcher.clone(),
        ));
        let local_files = Arc::new(FakeLocalFiles::with_sample_files(
            store.clone(),
            store.clone(),
        ));
        let stats = Arc::new(FakeStats::new(store.clone()));
        let mixes = Arc::new(FakeMixes::new(store.clone(), catalog.clone()));
        let lyrics = Arc::new(FakeLyrics::new(sources.clone()));
        let sync = Arc::new(
            FakeSyncEngine::new(store.clone(), store.clone(), server.clone())
                .with_sources(sources.clone()),
        );
        let services = Services {
            library: store.clone(),
            plugin_store: store.clone(),
            device_store: store.clone(),
            sync_store: store.clone(),
            runtime: runtime.clone(),
            sources: sources.clone(),
            catalog: catalog.clone(),
            matcher: matcher.clone(),
            queue: queue.clone(),
            downloads: downloads.clone(),
            local_files: local_files.clone(),
            stats: stats.clone(),
            mixes: mixes.clone(),
            lyrics: lyrics.clone(),
            sync: sync.clone(),
            secrets: secrets.clone(),
        };
        FakeBundle {
            store,
            runtime,
            sources,
            catalog,
            matcher,
            queue,
            downloads,
            local_files,
            stats,
            mixes,
            lyrics,
            sync,
            server,
            secrets,
            services,
        }
    }
}

/// The full [`Services`] bundle from fakes: one shared [`FakeLibraryStore`]
/// seeded with [`data`], the sample plugins installed and loaded.
pub fn services() -> Services {
    FakeBundle::sample().services
}

/// Like [`services`] but with an empty library (plugins still loaded).
pub fn empty_services() -> Services {
    FakeBundle::empty().services
}
