//! Serene core: `library` module. See README.md and core/CONTRACTS.md.
//!
//! [`SqliteStore`] implements the four store traits of `serene_types::traits`
//! (`LibraryStore`, `PluginStore`, `DeviceStore`, `SyncStore`) on one SQLite
//! file. Layout:
//! - `db`: opening, migrations, the connection lock and the outbox helper.
//! - `wire`: converting SQLite rows to and from the JSON rows Supabase sees.
//! - `library_store`, `plugin_store`, `device_store`, `sync_store`: one trait each.

mod art_guard;
mod db;
mod device_store;
mod library_store;
mod place_keys;
mod plugin_store;
mod sync_store;
pub mod wire;

pub use db::SqliteStore;
pub use library_store::ArtistJoins;

/// Synced setting holding the ids of plays removed from the history (a JSON
/// list of strings). The play rows stay; reads hide them.
pub const DELETED_PLAYS_KEY: &str = "plays.deleted";

static STORES: std::sync::Mutex<Vec<std::sync::Weak<SqliteStore>>> =
    std::sync::Mutex::new(Vec::new());

/// Remember a store that was wrapped in an `Arc`, so code that only holds the
/// trait object (the api) can reach the library-specific methods
/// (`failed_outbox_len`, `reset_failed_outbox`, ...). Call once where the
/// store is wrapped.
pub fn register_store(store: &std::sync::Arc<SqliteStore>) {
    let mut all = STORES.lock().unwrap_or_else(|e| e.into_inner());
    all.retain(|w| w.strong_count() > 0);
    all.push(std::sync::Arc::downgrade(store));
}

/// The registered [`SqliteStore`] behind a `SyncStore` trait object, or `None`
/// if it is a fake (or was never registered).
pub fn store_behind(
    sync_store: &std::sync::Arc<dyn serene_types::traits::SyncStore>,
) -> Option<std::sync::Arc<SqliteStore>> {
    let want = std::sync::Arc::as_ptr(sync_store) as *const ();
    STORES
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .iter()
        .filter_map(std::sync::Weak::upgrade)
        .find(|s| std::sync::Arc::as_ptr(s) as *const () == want)
}

#[cfg(test)]
mod tests_common;
