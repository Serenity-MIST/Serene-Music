//! Serene core: `lyrics` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.

mod lrc;
mod service;

pub use lrc::{LineWords, LyricWord, line_at, parse_lrc, parse_lrc_words};
pub use service::{
    CACHE_PLUGIN_ID, LRCLIB_ID, LyricsService, words_from_json, words_key, words_to_json,
};
