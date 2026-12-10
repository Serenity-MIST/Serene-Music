//! Serene core: `catalog` module. See README.md and core/CONTRACTS.md.
//!
//! [`CatalogService`] implements `serene_types::traits::Catalog`: it links
//! provider items to one Serene id per song/album/artist, merges every field
//! by provider priority, applies the user's overrides last and keeps hidden
//! songs and blocked artists out of search.

mod dedupe;
mod ingest;
pub mod linking;
pub mod merge;
pub mod normalise;
pub mod overrides;
mod remote;
mod search;
mod service;

pub use merge::{
    DEFAULT_PROVIDER_ORDER, PRIORITY_BY_FIELD_SETTING, PRIORITY_SETTING, default_priority,
    priority_from_settings,
};
pub use search::{
    INTERACTIVE_SEARCH_BUDGET, LATE_SEARCH_HARD_LIMIT, PluginFailure, SearchProgress, SearchStats,
};
pub use service::CatalogService;
