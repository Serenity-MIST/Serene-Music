//! Serene core: `library` module. See README.md and core/CONTRACTS.md.
//!
//! [`SqliteStore`] implements the four store traits of `serene_types::traits`
//! (`LibraryStore`, `PluginStore`, `DeviceStore`, `SyncStore`) on one SQLite
//! file. Layout:
//! - `db`: opening, migrations, the connection lock and the outbox helper.
//! - `wire`: converting SQLite rows to and from the JSON rows Supabase sees.
//! - `library_store`, `plugin_store`, `device_store`, `sync_store`: one trait each.

mod db;
mod device_store;
mod library_store;
mod plugin_store;
mod sync_store;
pub mod wire;

pub use db::SqliteStore;

#[cfg(test)]
mod tests_common;
