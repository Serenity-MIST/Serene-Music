//! Search. Used by the Search screen.

use crate::models::{LibrarySearchResults, SearchKind, SearchResults};
use crate::state;
use serene_types as st;

/// One search across every source and metadata provider, grouped into songs,
/// albums, artists and playlists, duplicates merged. `kinds` empty = all
/// groups. `limit` is per group (0 = 20). Hidden songs/artists are left out.
/// Used by: Search screen (online).
pub async fn search(
    text: String,
    kinds: Vec<SearchKind>,
    limit: u32,
) -> anyhow::Result<SearchResults> {
    let services = state::services()?;
    let kinds: Vec<st::SearchKind> = if kinds.is_empty() {
        st::SearchKind::ALL.to_vec()
    } else {
        kinds.into_iter().map(Into::into).collect()
    };
    let limit = if limit == 0 { 20 } else { limit };
    Ok(services
        .catalog
        .search(text.trim(), &kinds, limit)
        .await?
        .into())
}

/// Search only what's stored on this device (library, played and saved
/// things), works offline, accent-insensitive with prefix matching.
/// `limit` is per group (0 = 20). Used by: Search screen (offline), library filter box.
pub async fn search_offline(text: String, limit: u32) -> anyhow::Result<LibrarySearchResults> {
    let services = state::services()?;
    let limit = if limit == 0 { 20 } else { limit };
    Ok(services.library.search(text.trim(), limit).await?.into())
}
