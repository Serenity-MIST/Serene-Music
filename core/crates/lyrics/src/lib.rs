//! Serene core: `lyrics` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.

mod lrc;
mod service;

pub use lrc::{line_at, parse_lrc};
pub use service::{CACHE_PLUGIN_ID, LRCLIB_ID, LyricsService};
