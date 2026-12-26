//! Budgeted and streamed search over the fakes. One plugin is made slow by a
//! wrapper around the fake source manager.

use async_trait::async_trait;
use serene_catalog::{CatalogService, SearchProgress};
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::{Catalog, PluginRuntime, SourceManager};
use serene_types::*;
use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// Delegates everything; `search_all` for a slow plugin waits first.
struct Slow {
    inner: Arc<dyn SourceManager>,
    slow: Vec<(String, Duration)>,
    /// Plugins whose search always errors.
    fail: Vec<String>,
    /// Plugins that answer with exactly this.
    fixed: Vec<(String, ProviderSearchResults)>,
    /// Plugins that say they are asked too often, and how often they were.
    too_often: std::sync::Mutex<BTreeMap<String, u32>>,
}

#[async_trait]
impl SourceManager for Slow {
    async fn add_repo(&self, url: &str) -> Result<RepoInfo> {
        self.inner.add_repo(url).await
    }
    async fn remove_repo(&self, url: &str) -> Result<()> {
        self.inner.remove_repo(url).await
    }
    async fn list_repos(&self) -> Result<Vec<RepoInfo>> {
        self.inner.list_repos().await
    }
    async fn refresh_repos(&self) -> Result<Vec<AvailablePlugin>> {
        self.inner.refresh_repos().await
    }
    async fn available_plugins(&self) -> Result<Vec<AvailablePlugin>> {
        self.inner.available_plugins().await
    }
    async fn install(&self, repo_url: &str, plugin_id: &str) -> Result<InstalledPlugin> {
        self.inner.install(repo_url, plugin_id).await
    }
    async fn install_from_dir(&self, dir: &str) -> Result<InstalledPlugin> {
        self.inner.install_from_dir(dir).await
    }
    async fn update(&self, plugin_id: &str) -> Result<InstalledPlugin> {
        self.inner.update(plugin_id).await
    }
    async fn update_all(&self) -> Result<Vec<InstalledPlugin>> {
        self.inner.update_all().await
    }
    async fn uninstall(&self, plugin_id: &str) -> Result<()> {
        self.inner.uninstall(plugin_id).await
    }
    async fn set_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()> {
        self.inner.set_enabled(plugin_id, enabled).await
    }
    async fn installed(&self) -> Result<Vec<InstalledPlugin>> {
        self.inner.installed().await
    }
    async fn load_all(&self) -> Result<Vec<(PluginId, String)>> {
        self.inner.load_all().await
    }
    async fn settings(&self, plugin_id: &str) -> Result<BTreeMap<String, SettingValue>> {
        self.inner.settings(plugin_id).await
    }
    async fn set_setting(&self, plugin_id: &str, key: &str, value: SettingValue) -> Result<()> {
        self.inner.set_setting(plugin_id, key, value).await
    }
    async fn source_order(&self) -> Result<Vec<PluginId>> {
        self.inner.source_order().await
    }
    async fn set_source_order(&self, order: Vec<PluginId>) -> Result<()> {
        self.inner.set_source_order(order).await
    }
    async fn plugins_providing(&self, function: PluginFunction) -> Result<Vec<PluginId>> {
        self.inner.plugins_providing(function).await
    }
    async fn health(&self) -> Result<Vec<SourceHealth>> {
        self.inner.health().await
    }
    async fn record_call(&self, outcome: CallOutcome) -> Result<()> {
        self.inner.record_call(outcome).await
    }
    async fn search_all(
        &self,
        query: &ProviderSearchQuery,
        only: Option<Vec<PluginId>>,
    ) -> Result<Vec<(PluginId, Result<ProviderSearchResults>)>> {
        if let Some(only) = &only {
            for (id, d) in &self.slow {
                if only.contains(id) {
                    tokio::time::sleep(*d).await;
                }
            }
        }
        let mut out = self.inner.search_all(query, only).await?;
        for (id, r) in out.iter_mut() {
            if self.fail.contains(id) {
                *r = Err(SereneError::Network("connection refused".into()));
            }
            if let Some((_, x)) = self.fixed.iter().find(|(p, _)| p == id) {
                *r = Ok(x.clone());
            }
            if let Some(n) = self.too_often.lock().unwrap().get_mut(id) {
                *n += 1;
                *r = Err(SereneError::plugin(
                    id.as_str(),
                    PluginErrorCode::RateLimited,
                    "too many",
                ));
            }
        }
        Ok(out)
    }
    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>> {
        self.inner.resolve_stream(plugin_id, request).await
    }
    fn runtime(&self) -> Arc<dyn PluginRuntime> {
        self.inner.runtime()
    }
}

fn slow_catalog(slow: &[(&str, u64)]) -> (CatalogService, FakeBundle) {
    let b = FakeBundle::empty();
    let sources = Arc::new(Slow {
        inner: b.sources.clone(),
        slow: slow
            .iter()
            .map(|(id, ms)| (id.to_string(), Duration::from_millis(*ms)))
            .collect(),
        fail: Vec::new(),
        fixed: Vec::new(),
        too_often: Default::default(),
    });
    (CatalogService::new(b.store.clone(), sources), b)
}

#[tokio::test]
async fn slow_plugin_is_left_out_at_the_budget_and_never_delays_the_rest() {
    // Deezer takes 10 s; the budget is 300 ms.
    let (c, b) = slow_catalog(&[(data::PLUGIN_DEEZER, 10_000)]);
    let t = Instant::now();
    let (r, stats) = c
        .search_progressive(
            "Neon Tides",
            &[SearchKind::Track],
            20,
            Some(Duration::from_millis(300)),
            None,
        )
        .await
        .unwrap();
    let ms = t.elapsed().as_millis();
    println!(
        "slow plugin, 300 ms budget: finished in {ms} ms, plugins asked {}",
        stats.plugins
    );
    assert!(ms < 2_000, "took {ms} ms");
    // The fast plugins still gave their results; Deezer's ("dz-") are not in.
    assert!(r.tracks.iter().any(|t| t.title == "Neon Tides"));
    let links = |id: &SereneId| {
        let store = b.store.clone();
        let id = id.clone();
        async move {
            use serene_types::traits::LibraryStore;
            store.provider_links(EntityType::Track, &id).await.unwrap()
        }
    };
    for t in &r.tracks {
        assert!(
            links(&t.id)
                .await
                .iter()
                .all(|l| l.plugin_id != data::PLUGIN_DEEZER),
            "{} came from the slow plugin",
            t.title
        );
    }
}

#[tokio::test]
async fn stream_emits_library_first_then_each_plugin_then_done() {
    let (c, b) = slow_catalog(&[(data::PLUGIN_DEEZER, 10_000)]);
    // The library already has the song (stored by an earlier plain search), so
    // the first update is not empty.
    let plain = CatalogService::new(b.store.clone(), b.sources.clone());
    plain
        .search("Neon Tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    let mut updates: Vec<(u128, SearchProgress)> = Vec::new();
    let t = Instant::now();
    let mut emit = |p: SearchProgress| {
        updates.push((t.elapsed().as_millis(), p));
        true
    };
    let (final_r, _) = c
        .search_progressive(
            "Neon Tides",
            &[SearchKind::Track],
            20,
            Some(Duration::from_millis(400)),
            Some(&mut emit),
        )
        .await
        .unwrap();
    let total = t.elapsed().as_millis();
    for (ms, u) in &updates {
        println!(
            "update at {ms} ms: songs={} done={} pending={:?}",
            u.results.tracks.len(),
            u.done,
            u.pending_plugins
        );
    }
    println!("stream finished at {total} ms");
    assert!(updates.len() >= 3, "{} updates", updates.len());
    // 1: the library, at once, everything still pending.
    let (first_ms, first) = &updates[0];
    assert!(*first_ms < 200, "first update at {first_ms} ms");
    assert!(!first.done);
    assert!(!first.pending_plugins.is_empty());
    assert!(first.results.tracks.iter().any(|t| t.title == "Neon Tides"));
    // Pending shrinks; only the last is done, and it names nobody.
    let last = &updates.last().unwrap().1;
    assert!(last.done && last.pending_plugins.is_empty());
    assert!(updates[..updates.len() - 1].iter().all(|(_, u)| !u.done));
    assert!(
        updates
            .windows(2)
            .all(|w| w[1].1.pending_plugins.len() <= w[0].1.pending_plugins.len())
    );
    assert_eq!(&last.results, &final_r);
    assert!(total < 3_000, "took {total} ms");
}

#[tokio::test]
async fn stream_result_equals_the_plain_search() {
    let (c, _b) = slow_catalog(&[]);
    let plain = c.search("Nova Lights", &[], 20).await.unwrap();
    let mut last: Option<SearchProgress> = None;
    let mut emit = |p: SearchProgress| {
        last = Some(p);
        true
    };
    let (streamed, _) = c
        .search_progressive("Nova Lights", &[], 20, None, Some(&mut emit))
        .await
        .unwrap();
    let last = last.unwrap();
    assert!(last.done);
    assert_eq!(plain, streamed);
    assert_eq!(plain, last.results);
    assert!(!plain.artists.is_empty());
}

#[tokio::test]
async fn stream_stops_when_the_listener_goes() {
    let (c, _b) = slow_catalog(&[]);
    let mut n = 0;
    let mut emit = |_: SearchProgress| {
        n += 1;
        false
    };
    c.search_progressive(
        "Neon Tides",
        &[SearchKind::Track],
        20,
        None,
        Some(&mut emit),
    )
    .await
    .unwrap();
    assert_eq!(n, 1);
}

/// A plugin that errors and one that misses the budget are both reported, once,
/// by id and name, in every update after they finish and in the last one.
#[tokio::test]
async fn failed_and_late_plugins_are_reported() {
    let b = FakeBundle::empty();
    let sources = Arc::new(Slow {
        inner: b.sources.clone(),
        slow: vec![(
            data::PLUGIN_DEEZER.to_string(),
            Duration::from_millis(10_000),
        )],
        fail: vec![data::PLUGIN_MUSICBRAINZ.to_string()],
        fixed: Vec::new(),
        too_often: Default::default(),
    });
    let c = CatalogService::new(b.store.clone(), sources);
    let mut updates: Vec<SearchProgress> = Vec::new();
    let mut emit = |p: SearchProgress| {
        updates.push(p);
        true
    };
    c.search_progressive(
        "Neon Tides",
        &[SearchKind::Track],
        20,
        Some(Duration::from_millis(300)),
        Some(&mut emit),
    )
    .await
    .unwrap();
    let last = updates.last().unwrap();
    assert!(last.done);
    let mut ids: Vec<&str> = last
        .failed_plugins
        .iter()
        .map(|f| f.plugin_id.as_str())
        .collect();
    ids.sort();
    assert_eq!(ids, [data::PLUGIN_DEEZER, data::PLUGIN_MUSICBRAINZ]);
    let deezer = last
        .failed_plugins
        .iter()
        .find(|f| f.plugin_id == data::PLUGIN_DEEZER)
        .unwrap();
    assert_eq!(deezer.reason, "took too long to answer");
    assert!(!deezer.plugin_name.is_empty());
    let mb = last
        .failed_plugins
        .iter()
        .find(|f| f.plugin_id == data::PLUGIN_MUSICBRAINZ)
        .unwrap();
    assert!(mb.reason.contains("connection refused"), "{}", mb.reason);
    // Only grows, and the first (library) update has none.
    assert!(updates[0].failed_plugins.is_empty());
    assert!(
        updates
            .windows(2)
            .all(|w| w[1].failed_plugins.len() >= w[0].failed_plugins.len())
    );
}

#[tokio::test]
async fn a_healthy_search_reports_no_failures() {
    let (c, _b) = slow_catalog(&[]);
    let mut last: Option<SearchProgress> = None;
    let mut emit = |p: SearchProgress| {
        last = Some(p);
        true
    };
    c.search_progressive(
        "Neon Tides",
        &[SearchKind::Track],
        20,
        None,
        Some(&mut emit),
    )
    .await
    .unwrap();
    assert!(last.unwrap().failed_plugins.is_empty());
}

/// A source that misses the budget is not dropped: one update goes out at the
/// budget without it, and a later update (the last) has its results and no
/// failure for it.
#[tokio::test]
async fn late_search_keeps_the_slow_plugin_and_delivers_it_when_it_answers() {
    let (c, b) = slow_catalog(&[(data::PLUGIN_DEEZER, 1_200)]);
    let mut updates: Vec<(u128, SearchProgress)> = Vec::new();
    let t = Instant::now();
    let mut emit = |p: SearchProgress| {
        updates.push((t.elapsed().as_millis(), p));
        true
    };
    let (final_r, _) = c
        .search_progressive_late(
            "Neon Tides",
            &[SearchKind::Track],
            20,
            Duration::from_millis(300),
            Some(&mut emit),
        )
        .await
        .unwrap();
    // The update at the budget: Deezer still pending, not failed.
    let at_budget = updates
        .iter()
        .find(|(ms, u)| *ms >= 250 && *ms < 1_000 && !u.done)
        .expect("an update at the budget");
    assert!(
        at_budget
            .1
            .pending_plugins
            .iter()
            .any(|p| p == data::PLUGIN_DEEZER)
    );
    assert!(at_budget.1.failed_plugins.is_empty());
    // The last update: done, nothing pending, no failure, Deezer's songs in.
    let last = &updates.last().unwrap().1;
    assert!(last.done);
    assert!(last.pending_plugins.is_empty());
    assert!(last.failed_plugins.is_empty(), "{:?}", last.failed_plugins);
    assert_eq!(last.results, final_r);
    use serene_types::traits::LibraryStore;
    let mut from_deezer = false;
    for t in &final_r.tracks {
        let links = b
            .store
            .provider_links(EntityType::Track, &t.id)
            .await
            .unwrap();
        from_deezer |= links.iter().any(|l| l.plugin_id == data::PLUGIN_DEEZER);
    }
    assert!(
        from_deezer,
        "the late plugin's results are in the final list"
    );
}

/// Typing "neon", then "neon tides": the first search must not go on beside
/// the second and keep the sources and the library busy.
#[tokio::test]
async fn a_newer_search_ends_the_one_before() {
    let (c, _b) = slow_catalog(&[(data::PLUGIN_DEEZER, 10_000)]);
    let t = Instant::now();
    let mut last: Option<SearchProgress> = None;
    let mut emit = |p: SearchProgress| {
        last = Some(p);
        true
    };
    let old = c.search_progressive_late(
        "Neon",
        &[SearchKind::Track],
        20,
        Duration::from_secs(4),
        Some(&mut emit),
    );
    let newer = async {
        tokio::time::sleep(Duration::from_millis(200)).await;
        let next = c.search_progressive_late(
            "Neon Tides",
            &[SearchKind::Track],
            20,
            Duration::from_secs(4),
            None,
        );
        // Only its start matters here.
        let _ = tokio::time::timeout(Duration::from_millis(300), next).await;
    };
    let (old, ()) = tokio::join!(old, newer);
    old.unwrap();
    assert!(t.elapsed() < Duration::from_secs(2), "{:?}", t.elapsed());
    let last = last.unwrap();
    assert!(last.done, "whoever still listens is told that it ended");
    assert!(last.results.tracks.iter().any(|t| t.title == "Neon Tides"));
}

/// The page of an artist without a photo asks for one, but shows the songs
/// when the answer does not come.
#[tokio::test]
async fn an_artist_page_does_not_wait_long_for_a_photo() {
    let (c, _b) = slow_catalog(&[(data::PLUGIN_DEEZER, 30_000)]);
    let found = c
        .ingest_artist(
            data::PLUGIN_TEST_SOURCE,
            &ProviderArtist {
                id: "nobody-1".into(),
                name: "Nobody Known".into(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    let t = Instant::now();
    let page = c.artist(&found.id).await.unwrap().unwrap();
    assert_eq!(page.artist.name, "Nobody Known");
    assert!(t.elapsed() < Duration::from_secs(8), "{:?}", t.elapsed());
}

/// Back from an album page, or the same words typed again: the answers are
/// still here, so nobody is asked and nothing waits.
#[tokio::test]
async fn the_same_search_again_is_there_at_once() {
    let (c, _b) = slow_catalog(&[(data::PLUGIN_DEEZER, 700)]);
    let search = || {
        c.search_progressive_late(
            "Neon Tides",
            &[SearchKind::Track],
            20,
            Duration::from_secs(4),
            None,
        )
    };
    let t = Instant::now();
    let (first, _) = search().await.unwrap();
    assert!(t.elapsed() >= Duration::from_millis(700));
    let t = Instant::now();
    let (again, _) = search().await.unwrap();
    assert!(
        t.elapsed() < Duration::from_millis(300),
        "{:?}",
        t.elapsed()
    );
    assert!(!first.tracks.is_empty());
    let ids = |r: &SearchResults| r.tracks.iter().map(|t| t.id.clone()).collect::<Vec<_>>();
    assert_eq!(ids(&first), ids(&again));
}

/// The best matches of every source are shown before the rest of any source
/// is stored, and in the end everything is there.
#[tokio::test]
async fn the_best_of_every_source_comes_before_the_rest() {
    let b = FakeBundle::empty();
    let answer = |p: &str| ProviderSearchResults {
        tracks: (0..30)
            .map(|i| ProviderTrack {
                id: format!("{p}-{i}"),
                title: format!("{p} song {i}"),
                artists: vec![ProviderArtistRef {
                    id: None,
                    name: format!("{p} singer"),
                    mbid: None,
                }],
                ..Default::default()
            })
            .collect(),
        ..Default::default()
    };
    let two = [data::PLUGIN_DEEZER, data::PLUGIN_MUSICBRAINZ];
    let sources = Arc::new(Slow {
        inner: b.sources.clone(),
        slow: Vec::new(),
        fail: Vec::new(),
        fixed: two.iter().map(|p| (p.to_string(), answer(p))).collect(),
        too_often: Default::default(),
    });
    let c = CatalogService::new(b.store.clone(), sources);
    let mut updates: Vec<SearchProgress> = Vec::new();
    let mut emit = |p: SearchProgress| {
        updates.push(p);
        true
    };
    let (all, _) = c
        .search_progressive("song", &[SearchKind::Track], 100, None, Some(&mut emit))
        .await
        .unwrap();
    let count = |u: &SearchProgress, p: &str| {
        let start = format!("{p} song ");
        u.results
            .tracks
            .iter()
            .filter(|t| t.title.starts_with(&start))
            .count()
    };
    let both = updates
        .iter()
        .find(|u| two.iter().all(|p| count(u, p) > 0))
        .unwrap();
    for p in two {
        assert_eq!(count(both, p), 8, "{p}");
        let mut titles: Vec<&str> = all
            .tracks
            .iter()
            .filter(|t| t.title.starts_with(p))
            .map(|t| t.title.as_str())
            .collect();
        let mut want: Vec<String> = (0..30).map(|i| format!("{p} song {i}")).collect();
        titles.sort();
        want.sort();
        assert_eq!(titles, want, "every one is there in the end");
    }
}

/// A source that says it is asked too often is not asked again at once: the
/// next search does not wait for the same no, and still names it.
#[tokio::test]
async fn a_source_asked_too_often_is_left_alone_for_a_while() {
    let b = FakeBundle::empty();
    let mb = data::PLUGIN_MUSICBRAINZ;
    let sources = Arc::new(Slow {
        inner: b.sources.clone(),
        slow: vec![(mb.to_string(), Duration::from_millis(50))],
        fail: Vec::new(),
        fixed: Vec::new(),
        too_often: std::sync::Mutex::new(BTreeMap::from([(mb.to_string(), 0)])),
    });
    let c = CatalogService::new(b.store.clone(), sources.clone());
    for text in ["Neon Tides", "Nova Lights"] {
        let mut last: Option<SearchProgress> = None;
        let mut emit = |p: SearchProgress| {
            last = Some(p);
            true
        };
        c.search_progressive(text, &[SearchKind::Track], 20, None, Some(&mut emit))
            .await
            .unwrap();
        let failed = last.unwrap().failed_plugins;
        assert_eq!(failed.len(), 1, "{text}");
        assert_eq!(failed[0].plugin_id, mb);
    }
    assert_eq!(sources.too_often.lock().unwrap()[mb], 1);
}
