//! Serene core: `sync` module. See README.md and core/CONTRACTS.md.
//!
//! [`SupabaseSync`] implements [`serene_types::traits::SyncEngine`]: GoTrue
//! sign-in, PostgREST upload of the outbox, catch-up pulls, Realtime live
//! updates, snapshots in Storage and backup files.

mod auth;
mod backup;
mod covers;
mod engine;
mod live;
mod pull;
mod realtime;
mod rest;
mod snapshot;
#[cfg(test)]
mod tests;
#[cfg(test)]
mod tests_bench;
#[cfg(test)]
mod tests_devices;
#[cfg(test)]
mod tests_fixes;
#[cfg(test)]
mod tests_pull;
#[cfg(test)]
mod tests_schedule;

// The `postgrest` dependency is declared for the workspace but this crate talks
// to PostgREST with plain reqwest calls (bulk upserts need `Prefer` headers).
use postgrest as _;

pub use auth::{
    PROFILE_AVATAR_DIRTY_KEY, PROFILE_AVATAR_KEY, PROFILE_NAME_DIRTY_KEY, PROFILE_NAME_KEY,
    SignUpResult, detect_image_ext, find_local_avatar, remove_local_avatars,
};
pub use covers::{COVERS_SUBDIR, local_cover_path};
pub use engine::{FailedRetry, Schedule, SupabaseSync};

static ENGINES: parking_lot::Mutex<Vec<std::sync::Weak<SupabaseSync>>> =
    parking_lot::Mutex::new(Vec::new());

fn register_engine(engine: &std::sync::Arc<SupabaseSync>) {
    let mut all = ENGINES.lock();
    all.retain(|w| w.strong_count() > 0);
    all.push(std::sync::Arc::downgrade(engine));
}

/// The real sync engine built on this library store, if there is one (the
/// api uses it for the sign-in extras the `SyncEngine` trait doesn't have:
/// password reset and email-code sign-in). None when `Services` holds a fake.
pub fn engine_for_library(
    library: &std::sync::Arc<dyn LibraryStore>,
) -> Option<std::sync::Arc<SupabaseSync>> {
    let want = std::sync::Arc::as_ptr(library) as *const ();
    ENGINES
        .lock()
        .iter()
        .filter_map(std::sync::Weak::upgrade)
        .find(|e| std::sync::Arc::as_ptr(&e.library) as *const () == want)
}

pub(crate) use serene_types::traits::{
    LibraryStore, PluginStore, SourceManager, SyncEngine, SyncStore,
};
pub(crate) use serene_types::*;

/// Device-setting key holding the [`SupabaseConfig`] JSON.
pub const SETTING_CONFIG: &str = "sync.config";
/// Device-setting key that held the session JSON in older installs. The
/// session now lives in [`SESSION_FILE_REL`]; the DB never holds it again.
pub const SETTING_SESSION: &str = "sync.session";
/// Where the session lives, relative to the data folder. Its folder
/// (`private/`) is excluded from Android backups and device transfer
/// (`app/android/app/src/main/res/xml/`); a test keeps the two in step.
pub const SESSION_FILE_REL: &str = "private/session.json";
/// Device-setting key remembering which user the pull cursors belong to.
pub(crate) const SETTING_LAST_USER: &str = "sync.last_user";
/// `sync_state` key prefix of the per-table pull cursor (`pull.<table>`).
pub const PULL_CURSOR_PREFIX: &str = "pull.";
