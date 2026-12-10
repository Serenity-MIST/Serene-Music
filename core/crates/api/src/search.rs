//! Search. Used by the Search screen.

use crate::frb_generated::StreamSink;
use crate::models::{LibrarySearchResults, SearchKind, SearchResults};
use crate::state;
use serene_catalog::{INTERACTIVE_SEARCH_BUDGET, SearchProgress};
use serene_types as st;
use std::time::Instant;

/// One step of a streamed search.
/// Used by: Search screen.
#[derive(Debug, Clone, PartialEq)]
pub struct SearchUpdate {
    /// Everything found so far, merged and de-duplicated. Each update
    /// replaces the one before it.
    pub results: SearchResults,
    /// `true` on the last update.
    pub done: bool,
    /// Plugin ids still being waited for (empty when `done`).
    pub pending_plugins: Vec<String>,
    /// Sources that errored or missed the 4 s budget so far, each once, so
    /// Browse can show a pill for one failed source. Grows; never shrinks.
    pub failed_plugins: Vec<PluginFailure>,
}

/// A source that gave no results to a search, and why.
/// Used by: Search screen (failed source pill).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PluginFailure {
    pub plugin_id: String,
    /// The name to show (the id when the plugin is not loaded).
    pub plugin_name: String,
    /// "took too long to answer", or the error text.
    pub reason: String,
}

impl From<serene_catalog::PluginFailure> for PluginFailure {
    fn from(f: serene_catalog::PluginFailure) -> Self {
        PluginFailure {
            plugin_id: f.plugin_id,
            plugin_name: f.plugin_name,
            reason: f.reason,
        }
    }
}

impl From<SearchProgress> for SearchUpdate {
    fn from(p: SearchProgress) -> Self {
        SearchUpdate {
            results: p.results.into(),
            done: p.done,
            pending_plugins: p.pending_plugins,
            failed_plugins: p.failed_plugins.into_iter().map(Into::into).collect(),
        }
    }
}

fn kinds_or_all(kinds: Vec<SearchKind>) -> Vec<st::SearchKind> {
    if kinds.is_empty() {
        st::SearchKind::ALL.to_vec()
    } else {
        kinds.into_iter().map(Into::into).collect()
    }
}

/// One search across every source and metadata provider, grouped into songs,
/// albums, artists and playlists, duplicates merged. `kinds` empty = all
/// groups. `limit` is per group (0 = 20). Hidden songs/artists are left out.
/// A source that takes longer than about 4 seconds is left out of the
/// result. Prefer [`search_stream`], which shows results as they arrive.
/// Used by: Search screen (online).
pub async fn search(
    text: String,
    kinds: Vec<SearchKind>,
    limit: u32,
) -> anyhow::Result<SearchResults> {
    let core = state::core()?;
    let services = state::services_with_plugins().await?;
    let started = Instant::now();
    let kinds = kinds_or_all(kinds);
    let limit = if limit == 0 { 20 } else { limit };
    let engine = core.search_engine.read().clone();
    let (results, first_ms, plugins) = match engine {
        Some(engine) => {
            let (r, stats) = engine
                .search_progressive(
                    text.trim(),
                    &kinds,
                    limit,
                    Some(INTERACTIVE_SEARCH_BUDGET),
                    None,
                )
                .await?;
            (r, stats.first_ms, stats.plugins)
        }
        // No concrete catalog (tests on fakes): the plain trait search.
        None => (
            services.catalog.search(text.trim(), &kinds, limit).await?,
            0,
            0,
        ),
    };
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        first_ms,
        plugins,
        songs = results.tracks.len(),
        "api search"
    );
    Ok(results.into())
}

/// The same search as [`search`], sent in steps. The first update comes at
/// once from the library on this device. Then one more arrives each time a
/// source finishes (sources that take over about 4 seconds are left out),
/// every one holding the full merged list so far. A source slower than 4
/// seconds is NOT dropped: an update goes out at 4 s without it (it stays in
/// `pending_plugins`), and another arrives when it answers. A source is given
/// up on (listed in `failed_plugins`) only when it errors or passes 20 s. The
/// last update has `done = true`. The stream closes after it.
/// Used by: Search screen (online).
pub fn search_stream(
    text: String,
    kinds: Vec<SearchKind>,
    limit: u32,
    sink: StreamSink<SearchUpdate>,
) -> anyhow::Result<()> {
    let core = state::core()?;
    state::runtime().spawn(async move {
        state::wait_plugins_ready(&core).await;
        let started = Instant::now();
        let kinds = kinds_or_all(kinds);
        let limit = if limit == 0 { 20 } else { limit };
        let engine = core.search_engine.read().clone();
        let mut open = true;
        let mut first_ms: Option<u64> = None;
        let mut emit = |p: SearchProgress| {
            first_ms.get_or_insert(started.elapsed().as_millis() as u64);
            open = sink.add(SearchUpdate::from(p)).is_ok();
            open
        };
        let outcome = match engine {
            Some(engine) => engine
                .search_progressive_late(
                    text.trim(),
                    &kinds,
                    limit,
                    INTERACTIVE_SEARCH_BUDGET,
                    Some(&mut emit),
                )
                .await
                .map(|(r, s)| (r, s.plugins)),
            None => core
                .services
                .catalog
                .search(text.trim(), &kinds, limit)
                .await
                .map(|r| {
                    emit(SearchProgress {
                        results: r.clone(),
                        done: true,
                        pending_plugins: Vec::new(),
                        failed_plugins: Vec::new(),
                    });
                    (r, 0)
                }),
        };
        match outcome {
            Ok((r, plugins)) => tracing::info!(
                ms = started.elapsed().as_millis() as u64,
                first_ms = first_ms.unwrap_or(0),
                plugins,
                songs = r.tracks.len(),
                "api search"
            ),
            Err(e) => {
                tracing::warn!("search stream failed: {e}");
                let _ = sink.add_error(anyhow::anyhow!(e.to_string()));
            }
        }
    });
    Ok(())
}

/// Search only what's stored on this device (library, played and saved
/// things), works offline, accent-insensitive with prefix matching.
/// `limit` is per group (0 = 20). Used by: Search screen (offline), library filter box.
pub async fn search_offline(text: String, limit: u32) -> anyhow::Result<LibrarySearchResults> {
    let services = state::services()?;
    let limit = if limit == 0 { 20 } else { limit };
    Ok(services.library.search(text.trim(), limit).await?.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn failed_plugins_reach_the_update() {
        let p = SearchProgress {
            done: true,
            failed_plugins: vec![serene_catalog::PluginFailure {
                plugin_id: "serene.deezer".into(),
                plugin_name: "Deezer".into(),
                reason: "took too long to answer".into(),
            }],
            ..Default::default()
        };
        let u = SearchUpdate::from(p);
        assert!(u.done);
        assert_eq!(
            u.failed_plugins,
            vec![PluginFailure {
                plugin_id: "serene.deezer".into(),
                plugin_name: "Deezer".into(),
                reason: "took too long to answer".into(),
            }]
        );
    }
}
