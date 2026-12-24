//! Serene core: `downloads` module. See README.md and core/CONTRACTS.md.
//!
//! - [`DownloadManager`] implements [`serene_types::traits::Downloads`]
//!   (manual and smart downloads, resume, tags, eviction).
//! - [`local_files::LocalScanner`] implements [`serene_types::traits::LocalFiles`].

mod decode;
mod loudness;
mod manager;
mod relay;
mod sound;
mod tags;
mod util;

pub mod local_files;
pub mod local_lyrics;

pub use local_files::LocalScanner;
pub use manager::{
    DownloadManager, kept_for_a_while, meets_promotion, play_counts, recommended_mb_for_free,
};
pub use sound::{Sound, analyse_sound};
