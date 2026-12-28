//! # serene-api: everything the Flutter app calls
//!
//! flutter_rust_bridge v2 (2.13.0) turns every `pub fn` in the public modules
//! below into a Dart function (doc comments are copied over) and every type
//! in [`models`] into a Dart class/enum. Run codegen after changing anything
//! here: `cd app && flutter_rust_bridge_codegen generate`.
//!
//! - Call `init_core` once at start-up; anything else before that fails with
//!   "The Serene core is not started yet".
//! - Errors are thrown in Dart as exceptions carrying the core's plain-English
//!   message (e.g. "not found: album 123", "secrets are locked").
//! - Live updates are Dart streams: `playback_events`, `download_events`,
//!   `sync_events`, `import_playlist`.
//!
//! The api is a thin layer over `serene_types::traits::Services`; the
//! real modules are built in [`wiring::build_services`].

mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge. This line may not be accurate, and you can change it according to your needs. */

pub mod simple;

pub mod models;

mod ai;
pub mod ai_api;
pub mod bookmarks_api;
pub mod catalog_api;
pub mod changes_api;
pub mod core_api;
pub mod downloads_api;
pub mod features_api;
pub mod friendly_api;
pub mod history_edit_api;
pub mod history_import_api;
pub mod home_extras_api;
pub mod library_api;
pub mod library_tools_api;
pub mod lyrics_api;
pub mod mixes_api;
pub mod moments_api;
mod mpv_guard;
pub mod player;
pub mod playlist_import_api;
pub mod playlist_tools_api;
pub mod profile_api;
pub mod remote_api;
pub mod search;
pub mod secrets_api;
pub mod settings_api;
pub mod share_api;
pub mod sources_api;
pub mod stats_api;
pub mod sync_api;
pub mod theme_api;
pub mod versions_api;
pub mod wrong_song_api;

mod convert;
mod logging;
mod moments;
mod state;
pub mod wiring;

#[cfg(test)]
mod tests;
