//! One trait per module. **FROZEN after Wave 0.**
//!
//! Rules for every implementation:
//! - All traits are object-safe and `Send + Sync`; the app holds them as
//!   `Arc<dyn Trait>`. Async methods use `#[async_trait]`.
//! - Modules talk to each other **only through these traits**, never through
//!   another crate's internals. Each implementation takes the traits it needs
//!   as `Arc<dyn ...>` in its constructor (dependency injection); tests pass the
//!   fakes from [`crate::fakes`].
//! - Errors are [`crate::SereneError`]. "Not found" for a lookup returns
//!   `Ok(None)`; for an action on a missing thing it returns `Err(NotFound)`.
//! - Every SQLite access goes through the four store traits
//!   ([`LibraryStore`], [`PluginStore`], [`DeviceStore`], [`SyncStore`]),
//!   all implemented by the `library` crate on one database file.
//!
//! | Trait | Implemented in crate | Wave 1 chat |
//! |---|---|---|
//! | [`PluginRuntime`] | plugin-host | Plugins |
//! | [`SourceManager`] | sources | Plugins |
//! | [`LyricsProvider`] | lyrics | Plugins |
//! | [`LibraryStore`], [`PluginStore`], [`DeviceStore`], [`SyncStore`] | library | Library |
//! | [`QueueEngine`] | queue | Library |
//! | [`Secrets`] | secrets | Library |
//! | [`Catalog`] | catalog | Catalog |
//! | [`Matcher`] | matcher | Catalog |
//! | [`Stats`] | stats | Insights |
//! | [`Mixes`] | mixes | Insights |
//! | [`SyncEngine`] | sync | Sync and downloads |
//! | [`Downloads`] | downloads | Sync and downloads |
//! | [`LocalFiles`] | downloads (module `local_files`) | Sync and downloads |

mod catalog;
mod downloads;
mod insights;
mod lyrics;
mod plugins;
mod queue;
mod secrets;
mod stores;
mod sync;

pub use catalog::*;
pub use downloads::*;
pub use insights::*;
pub use lyrics::*;
pub use plugins::*;
pub use queue::*;
pub use secrets::*;
pub use stores::*;
pub use sync::*;

use std::sync::Arc;

/// Every module behind its trait: what the api layer and the CLI hold.
/// `fakes::services()` builds one from fakes; the Join chat builds the real one.
#[derive(Clone)]
pub struct Services {
    pub library: Arc<dyn LibraryStore>,
    pub plugin_store: Arc<dyn PluginStore>,
    pub device_store: Arc<dyn DeviceStore>,
    pub sync_store: Arc<dyn SyncStore>,
    pub runtime: Arc<dyn PluginRuntime>,
    pub sources: Arc<dyn SourceManager>,
    pub catalog: Arc<dyn Catalog>,
    pub matcher: Arc<dyn Matcher>,
    pub queue: Arc<dyn QueueEngine>,
    pub downloads: Arc<dyn Downloads>,
    pub local_files: Arc<dyn LocalFiles>,
    pub stats: Arc<dyn Stats>,
    pub mixes: Arc<dyn Mixes>,
    pub lyrics: Arc<dyn LyricsProvider>,
    pub sync: Arc<dyn SyncEngine>,
    pub secrets: Arc<dyn Secrets>,
}
