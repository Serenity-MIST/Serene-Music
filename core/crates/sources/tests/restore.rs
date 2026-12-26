//! Restore missing sources: a fresh phone that has only the synced rows.
mod common;

use common::Served;
use serene_sources::{GETTING_SOURCES, Sources, SourcesConfig};
use serene_types::fakes::{FakeLibraryStore, FakePluginRuntime, FakeSecrets, data};
use serene_types::traits::{
    LibraryStore, PluginRuntime, PluginStore, Secrets, SourceManager, SyncStore,
};
use serene_types::*;
use sha2::{Digest, Sha256};
use std::sync::Arc;
use wiremock::MockServer;

struct Phone {
    sources: Arc<Sources>,
    store: Arc<FakeLibraryStore>,
    runtime: Arc<FakePluginRuntime>,
    tmp: tempfile::TempDir,
}

impl Phone {
    fn new() -> Phone {
        let store = Arc::new(FakeLibraryStore::new(DeviceId::new()));
        let runtime = Arc::new(FakePluginRuntime::new());
        let lib: Arc<dyn LibraryStore> = store.clone();
        let secrets = Arc::new(FakeSecrets::new(lib));
        let tmp = tempfile::tempdir().unwrap();
        let sources = Arc::new(Sources::with_config(
            store.clone() as Arc<dyn PluginStore>,
            runtime.clone() as Arc<dyn PluginRuntime>,
            secrets as Arc<dyn Secrets>,
            tmp.path().to_path_buf(),
            SourcesConfig {
                allow_http: true,
                ..SourcesConfig::default()
            },
        ));
        Phone {
            sources,
            store,
            runtime,
            tmp,
        }
    }

    fn dir(&self, id: &str) -> std::path::PathBuf {
        self.tmp.path().join("plugins").join(id)
    }

    fn loaded(&self) -> Vec<String> {
        let mut v: Vec<String> = self.runtime.loaded().into_iter().map(|m| m.id).collect();
        v.sort();
        v
    }

    /// Copy the three synced plugin tables from `from` (what sync would carry).
    async fn receive_sync_from(&self, from: &Phone) {
        let data = from.store.export_all().await.unwrap();
        for t in ["repos", "plugins", "plugin_settings"] {
            let rows = data.tables.get(t).cloned().unwrap_or_default();
            self.store.apply_remote(t, &rows).await.unwrap();
        }
    }
}

const SRC_JS: &str = "export function search() {}\nexport function resolveStream() {}\n";

/// A repo with just the test audio source.
fn source_repo() -> Served {
    let manifest = serde_json::to_vec_pretty(&data::manifest_test_source()).unwrap();
    let js = SRC_JS.as_bytes().to_vec();
    let file = |p: &str, b: &[u8]| RepoFile {
        path: p.into(),
        sha256: hex::encode(Sha256::digest(b)),
        size: b.len() as u64,
    };
    let entry = RepoEntry {
        id: "test.source".into(),
        name: "Test Source".into(),
        version: "1.0.0".into(),
        description: None,
        kinds: vec![PluginKind::Source],
        path: "testsource".into(),
        files: vec![file("manifest.json", &manifest), file("plugin.js", &js)],
        min_core_version: None,
        icon: None,
        changes: Vec::new(),
    };
    let mut real = Served::real();
    real.index.plugins = vec![entry];
    real.index.name = "Test sources".into();
    real.files.clear();
    real.files
        .insert("testsource/manifest.json".into(), manifest);
    real.files.insert("testsource/plugin.js".into(), js);
    real
}

/// Real built-in repo cut down to deezer and itunes.
fn builtin_repo() -> Served {
    let mut s = Served::real();
    s.index
        .plugins
        .retain(|e| e.id == "serene.deezer" || e.id == "serene.itunes");
    s
}

struct World {
    s1: MockServer,
    s2: MockServer,
    r1: Served,
    r2: Served,
    url1: String,
    url2: String,
    a: Phone,
}

/// Phone A: 2 repos, 3 installed sources (deezer disabled), a setting each.
async fn world() -> World {
    let (s1, s2) = (MockServer::start().await, MockServer::start().await);
    let (r1, r2) = (builtin_repo(), source_repo());
    r1.mount(&s1).await;
    r2.mount(&s2).await;
    let (url1, url2) = (
        format!("{}/repo.json", s1.uri()),
        format!("{}/repo.json", s2.uri()),
    );
    let a = Phone::new();
    a.sources.add_repo(&url1).await.unwrap();
    a.sources.add_repo(&url2).await.unwrap();
    a.sources.install(&url1, "serene.deezer").await.unwrap();
    a.sources.install(&url1, "serene.itunes").await.unwrap();
    a.sources.install(&url2, "test.source").await.unwrap();
    a.sources.set_enabled("serene.deezer", false).await.unwrap();
    a.sources
        .set_setting("test.source", "region", SettingValue::Text("us".into()))
        .await
        .unwrap();
    for id in ["serene.deezer", "serene.itunes"] {
        a.store
            .set_plugin_setting(id, "note", &serde_json::json!("hello"), false)
            .await
            .unwrap();
    }
    World {
        s1,
        s2,
        r1,
        r2,
        url1,
        url2,
        a,
    }
}

fn q() -> ProviderSearchQuery {
    ProviderSearchQuery {
        text: Some("a".into()),
        ..Default::default()
    }
}

#[tokio::test]
async fn fresh_phone_gets_enabled_sources_back_and_disabled_on_demand() {
    let w = world().await;
    let b = Phone::new();
    b.receive_sync_from(&w.a).await;
    // Only rows, no files.
    assert_eq!(b.sources.installed().await.unwrap().len(), 3);
    assert!(!b.dir("serene.itunes").exists());
    assert!(b.sources.needs_restore().await.unwrap());
    assert_eq!(
        b.sources.pending_restore().await.unwrap(),
        vec!["serene.itunes", "test.source"]
    );

    // Start-up load: missing files fail to load but never touch the rows.
    let failed = b.sources.load_all().await.unwrap();
    assert_eq!(failed.len(), 2);
    assert_eq!(b.sources.installed().await.unwrap().len(), 3);

    // A repo-less source with no files is skipped, never deleted.
    let mut dev = InstalledPlugin {
        manifest: data::manifest_lrclib(),
        repo_url: None,
        enabled: true,
        source_rank: None,
        installed_at: 1,
        updated_at: 1,
    };
    dev.manifest.id = "dev.local".into();
    b.store.save_plugin(&dev, &[]).await.unwrap();

    let sum = b.sources.restore_missing().await.unwrap();
    assert_eq!(sum.repos, 2);
    assert_eq!(sum.restored, vec!["serene.itunes", "test.source"]);
    assert_eq!(sum.skipped.len(), 1);
    assert_eq!(sum.skipped[0].0, "dev.local");
    assert!(sum.failed.is_empty(), "{:?}", sum.failed);
    assert!(b.store.plugin("dev.local").await.unwrap().is_some());

    // Enabled ones: folders valid, loaded. Disabled one: not fetched by the pass.
    for id in ["serene.itunes", "test.source"] {
        assert!(b.dir(id).join("manifest.json").is_file());
        assert!(b.dir(id).join("plugin.js").is_file());
    }
    assert!(!b.dir("serene.deezer").exists());
    assert_eq!(b.loaded(), vec!["serene.itunes", "test.source"]);

    // Flags and settings match phone A.
    for p in w.a.sources.installed().await.unwrap() {
        let on_b = b.store.plugin(&p.manifest.id).await.unwrap().unwrap();
        assert_eq!(on_b.enabled, p.enabled, "{}", p.manifest.id);
        assert_eq!(
            b.store.plugin_settings(&p.manifest.id).await.unwrap(),
            w.a.store.plugin_settings(&p.manifest.id).await.unwrap()
        );
    }

    // Search and resolve work through the runtime.
    let res = b.sources.search_all(&q(), None).await.unwrap();
    assert!(res.iter().any(|(id, r)| id == "test.source" && r.is_ok()));
    let st = b
        .sources
        .resolve_stream(
            "test.source",
            &StreamRequest {
                id: "src-t0".into(),
                quality: StreamQuality::High,
            },
        )
        .await
        .unwrap();
    assert!(st.is_some());

    // A second pass has nothing to do.
    let again = b.sources.restore_missing().await.unwrap();
    assert!(again.restored.is_empty() && again.failed.is_empty());

    // Switching the disabled one on fetches it on demand.
    b.sources.set_enabled("serene.deezer", true).await.unwrap();
    assert!(b.dir("serene.deezer").join("plugin.js").is_file());
    assert!(b.loaded().contains(&"serene.deezer".to_string()));
    let _ = (&w.s1, &w.s2, &w.r1, &w.r2, &w.url1, &w.url2);
}

#[tokio::test]
async fn failed_download_keeps_row_and_next_pass_restores() {
    let w = world().await;
    let b = Phone::new();
    b.receive_sync_from(&w.a).await;
    // plugin.js of itunes answers 500; the rest is fine.
    w.r1.mount(&w.s1).await;
    wiremock::Mock::given(wiremock::matchers::method("GET"))
        .and(wiremock::matchers::path("/itunes/plugin.js"))
        .respond_with(wiremock::ResponseTemplate::new(500))
        .with_priority(1)
        .mount(&w.s1)
        .await;
    let sum = b.sources.restore_missing().await.unwrap();
    assert_eq!(sum.restored, vec!["test.source"]);
    assert_eq!(sum.failed.len(), 1);
    assert_eq!(sum.failed[0].0, "serene.itunes");
    assert!(sum.needs_retry());
    assert!(b.store.plugin("serene.itunes").await.unwrap().is_some());
    assert!(!b.dir("serene.itunes").exists());
    for e in std::fs::read_dir(b.tmp.path().join("plugins")).unwrap() {
        let n = e.unwrap().file_name().to_string_lossy().to_string();
        assert!(!n.starts_with('.'), "leftover {n}");
    }

    w.r1.mount(&w.s1).await; // server fixed
    let sum = b.sources.restore_missing().await.unwrap();
    assert_eq!(sum.restored, vec!["serene.itunes"]);
    assert!(sum.failed.is_empty());
    assert!(b.dir("serene.itunes").join("plugin.js").is_file());
    assert_eq!(b.loaded(), vec!["serene.itunes", "test.source"]);
}

#[tokio::test]
async fn first_play_fetches_once_even_when_called_twice() {
    let w = world().await;
    let b = Phone::new();
    b.receive_sync_from(&w.a).await;
    let count = || async {
        w.s2.received_requests()
            .await
            .unwrap()
            .iter()
            .filter(|r| r.url.path() == "/testsource/plugin.js")
            .count()
    };
    let before = count().await; // phone A's own install
    let req = StreamRequest {
        id: "src-t0".into(),
        quality: StreamQuality::High,
    };
    let (x, y) = tokio::join!(
        b.sources.resolve_stream("test.source", &req),
        b.sources.resolve_stream("test.source", &req)
    );
    assert!(x.unwrap().is_some());
    assert!(y.unwrap().is_some());
    assert!(b.dir("test.source").join("plugin.js").is_file());
    let hits = count().await - before;
    assert_eq!(hits, 1, "downloaded twice");
}

#[tokio::test]
async fn offline_first_play_is_calm_and_keeps_the_row() {
    let w = world().await;
    let b = Phone::new();
    b.receive_sync_from(&w.a).await;
    w.s2.reset().await; // repo unreachable (404 for everything)
    let req = StreamRequest {
        id: "src-t0".into(),
        quality: StreamQuality::High,
    };
    let err = b
        .sources
        .resolve_stream("test.source", &req)
        .await
        .unwrap_err();
    match &err {
        SereneError::Network(m) => assert!(m.starts_with(GETTING_SOURCES), "{m}"),
        other => panic!("{other:?}"),
    }
    // Search reports it for that source only.
    let res = b.sources.search_all(&q(), None).await.unwrap();
    assert!(res.iter().any(|(id, r)| id == "test.source" && r.is_err()));
    assert!(b.store.plugin("test.source").await.unwrap().is_some());
    assert!(
        b.sources
            .pending_restore()
            .await
            .unwrap()
            .contains(&"test.source".to_string())
    );
    assert!(!b.dir("test.source").exists());

    w.r2.mount(&w.s2).await; // back online
    assert!(
        b.sources
            .resolve_stream("test.source", &req)
            .await
            .unwrap()
            .is_some()
    );
    assert!(
        !b.sources
            .pending_restore()
            .await
            .unwrap()
            .contains(&"test.source".to_string())
    );
}

/// What the server gets for plugins and repos: links and flags, not code.
#[tokio::test]
async fn synced_plugin_rows_hold_no_files() {
    let dir = tempfile::tempdir().unwrap();
    let store = serene_library::SqliteStore::open(dir.path().join("a.db"))
        .await
        .unwrap();
    store
        .add_repo("https://example.com/repo.json", Some("R"))
        .await
        .unwrap();
    let p = InstalledPlugin {
        manifest: data::manifest_test_source(),
        repo_url: Some("https://example.com/repo.json".into()),
        enabled: true,
        source_rank: None,
        installed_at: 1,
        updated_at: 1,
    };
    let file = RepoFile {
        path: "plugin.js".into(),
        sha256: "0".repeat(64),
        size: 1,
    };
    store.save_plugin(&p, &[file]).await.unwrap();
    let all = store.export_all().await.unwrap();
    let plugins = &all.tables["plugins"];
    assert_eq!(plugins.len(), 1);
    let mut cols: Vec<&String> = plugins[0].as_object().unwrap().keys().collect();
    cols.sort();
    println!("plugins columns: {cols:?}");
    for c in ["manifest_json", "kinds_json"] {
        assert!(
            !cols.iter().any(|x| x.as_str() == c),
            "{c} must not be synced"
        );
    }
    for c in ["id", "repo_url", "version", "enabled"] {
        assert!(cols.iter().any(|x| x.as_str() == c), "{c} must be synced");
    }
    let text = serde_json::to_string(&all.tables).unwrap();
    assert!(!text.contains("export function"), "code in a synced row");
    assert!(
        !text.contains(&data::manifest_test_source().name),
        "manifest in a synced row"
    );
    assert!(!text.contains("sha256"), "file hashes in a synced row");
    assert!(!all.tables.contains_key("plugin_files"));
    let repos = all.tables["repos"][0].as_object().unwrap();
    let mut rcols: Vec<&String> = repos.keys().collect();
    rcols.sort();
    println!("repos columns: {rcols:?}");
}

/// What sync carries for a source is a link: a pulled row has no manifest. It
/// still applies, counts as "to fetch", and the restore pass saves the real
/// manifest without sending the row again.
#[tokio::test]
async fn pulled_row_without_manifest_applies_and_restore_fills_it_in() {
    let server = MockServer::start().await;
    source_repo().mount(&server).await;
    let url = format!("{}/repo.json", server.uri());

    let store = Arc::new(serene_library::SqliteStore::open_in_memory().unwrap());
    let runtime = Arc::new(FakePluginRuntime::new());
    let lib: Arc<dyn LibraryStore> = store.clone();
    let secrets = Arc::new(FakeSecrets::new(lib));
    let tmp = tempfile::tempdir().unwrap();
    let sources = Sources::with_config(
        store.clone() as Arc<dyn PluginStore>,
        runtime.clone() as Arc<dyn PluginRuntime>,
        secrets as Arc<dyn Secrets>,
        tmp.path().to_path_buf(),
        SourcesConfig {
            allow_http: true,
            ..SourcesConfig::default()
        },
    );

    // Rows exactly as the server sends them now: links and flags, no manifest.
    store
        .apply_remote(
            "repos",
            &[serde_json::json!({
                "url": url, "name": "Test sources", "enabled": true,
                "added_at": 1, "updated_at": 10, "updated_by": "dev-a", "deleted": false,
            })],
        )
        .await
        .unwrap();
    let plugin_row = |version: &str| {
        serde_json::json!({
            "id": "test.source", "repo_url": url, "version": version, "enabled": true,
            "source_rank": 3, "installed_at": 1, "updated_at": 10, "updated_by": "dev-a",
            "deleted": false,
            // An old server row may still hold a manifest: it is ignored.
            "manifest_json": {"id": "test.source", "name": "Old", "sdk": 1},
            "kinds_json": ["source"],
        })
    };
    let (applied, _) = store
        .apply_remote("plugins", &[plugin_row("1.0.0")])
        .await
        .unwrap();
    assert_eq!(applied, 1);

    // It shows in the list and is pending, never broken.
    let listed = sources.installed().await.unwrap();
    assert_eq!(listed.len(), 1);
    assert_eq!(listed[0].manifest.id, "test.source");
    assert_eq!(listed[0].manifest.version, "1.0.0");
    assert_ne!(listed[0].manifest.name, "Old");
    assert!(sources.needs_restore().await.unwrap());
    assert_eq!(
        sources.pending_restore().await.unwrap(),
        vec!["test.source"]
    );
    assert!(
        sources
            .plugins_providing(PluginFunction::Search)
            .await
            .unwrap()
            .is_empty()
    );

    let sum = sources.restore_missing().await.unwrap();
    assert_eq!(sum.restored, vec!["test.source"], "{sum:?}");
    assert!(sum.failed.is_empty());

    // The real manifest is saved; flags and order from the row are kept.
    let p = store.plugin("test.source").await.unwrap().unwrap();
    assert_eq!(p.manifest, data::manifest_test_source());
    assert_eq!(p.source_rank, Some(3));
    assert!(p.enabled);
    assert!(!sources.needs_restore().await.unwrap());
    assert!(sources.pending_restore().await.unwrap().is_empty());

    // Saving the manifest did not make a change to send.
    assert_eq!(store.outbox_len().await.unwrap(), 0);

    // A newer version from another phone brings the placeholder back until fetched.
    let mut newer = plugin_row("1.0.1");
    newer["updated_at"] = serde_json::json!(20);
    store.apply_remote("plugins", &[newer]).await.unwrap();
    let p = store.plugin("test.source").await.unwrap().unwrap();
    assert_eq!(p.manifest.version, "1.0.1");
    assert!(p.manifest.kinds.is_empty());
    assert!(sources.needs_restore().await.unwrap());
}
