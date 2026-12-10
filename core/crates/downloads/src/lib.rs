//! Serene core: `downloads` module. See README.md and core/CONTRACTS.md.
//!
//! - [`DownloadManager`] implements [`serene_types::traits::Downloads`]
//!   (manual and smart downloads, resume, tags, eviction).
//! - [`local_files::LocalScanner`] implements [`serene_types::traits::LocalFiles`].

mod loudness;
mod manager;
mod relay;
mod tags;
mod util;

pub mod local_files;
pub mod local_lyrics;

pub use local_files::LocalScanner;
pub use manager::{DownloadManager, meets_promotion, play_counts, recommended_mb_for_free};
