mod common;

use common::*;
use serene_sources::{Sources, SourcesConfig};
use serene_types::fakes::{FakePluginRuntime, FakeSecrets};
use serene_types::traits::{LibraryStore, PluginRuntime, PluginStore, Secrets, SourceManager};
use serene_types::*;
use sha2::{Digest, Sha256};
use std::sync::Arc;

#[tokio::test]
async fn add_repo_and_install_everything() {
    let h = Harness::new().await;
    let info = h.sources.add_repo(&h.repo_url).await.unwrap();
    assert_eq!(info.url, h.repo_url);
    assert_eq!(info.name.as_deref(), Some("Serene built-in providers"));
    assert!(info.last_fetched_at.is_some());
    assert_eq!(h.sources.list_repos().await.unwrap().len(), 1);

    let available = h.sources.available_plugins().await.unwrap();
    assert_eq!(available.len(), h.served.index.plugins.len());
    assert!(
        available
            .iter()
            .all(|a| a.installed_version.is_none() && !a.update_available)
    );

    for e in &h.served.index.plugins {
        let p = h.sources.install(&h.repo_url, &e.id).await.unwrap();
        assert_eq!(p.manifest.id, e.id);
        assert_eq!(p.manifest.version, e.version);
        assert_eq!(p.repo_url.as_deref(), Some(h.repo_url.as_str()));
        assert!(p.enabled);
        // Files on disk are byte-identical to what was served.
        for f in &e.files {
            let on_disk = std::fs::read(h.plugin_dir(&e.id).join(&f.path)).unwrap();
            assert_eq!(on_disk, h.served.file(&e.id, &f.path));
            assert_eq!(on_disk.len() as u64, f.size);
        }
        // The store has the file hashes.
        assert_eq!(h.store.plugin_files(&e.id).await.unwrap(), e.files);
    }
    assert_eq!(
        h.sources.installed().await.unwrap().len(),
        h.served.index.plugins.len()
    );
    assert_eq!(h.runtime.loaded().len(), h.served.index.plugins.len());
    assert!(!h.plugins_root_empty());
    // No temp folders left behind.
    for entry in std::fs::read_dir(h.tmp.path().join("plugins")).unwrap() {
        let name = entry.unwrap().file_name().to_string_lossy().to_string();
        assert!(!name.starts_with('.'), "leftover {name}");
    }
    let available = h.sources.available_plugins().await.unwrap();
    assert!(available.iter().all(|a| a.installed_version.is_some()));
}

#[tokio::test]
async fn available_plugins_works_offline_from_last_fetch() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    h.server.reset().await; // every request now 404s
    let available = h.sources.available_plugins().await.unwrap();
    assert_eq!(available.len(), h.served.index.plugins.len());
}

#[tokio::test]
async fn tampered_file_is_rejected_and_nothing_is_written() {
    let mut h = Harness::new().await;
    let original = h.served.file("serene.deezer", "plugin.js");
    let mut evil = original.clone();
    let n = evil.len() - 3;
    evil[n] ^= 0x01; // same size, different bytes
    h.served.tamper_file("serene.deezer", "plugin.js", evil);
    h.served.mount(&h.server).await;
    h.sources.add_repo(&h.repo_url).await.unwrap();

    let err = h
        .sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::HashMismatch(_)), "{err:?}");
    assert!(h.store.plugin("serene.deezer").await.unwrap().is_none());
    assert!(h.runtime.loaded().is_empty());
    assert!(!h.plugin_dir("serene.deezer").exists());
    assert!(h.plugins_root_empty());
}

#[tokio::test]
async fn size_mismatch_is_rejected() {
    for (label, bytes) in [("longer", Some(b"x".repeat(50_000))), ("shorter", None)] {
        let mut h = Harness::new().await;
        let original = h.served.file("serene.itunes", "plugin.js");
        let bytes = bytes.unwrap_or_else(|| original[..original.len() - 10].to_vec());
        h.served.tamper_file("serene.itunes", "plugin.js", bytes);
        h.served.mount(&h.server).await;
        h.sources.add_repo(&h.repo_url).await.unwrap();
        let err = h
            .sources
            .install(&h.repo_url, "serene.itunes")
            .await
            .unwrap_err();
        assert!(
            matches!(err, SereneError::HashMismatch(_)),
            "{label}: {err:?}"
        );
        assert!(h.store.plugin("serene.itunes").await.unwrap().is_none());
        assert!(h.runtime.loaded().is_empty());
        assert!(h.plugins_root_empty(), "{label}");
    }
}

#[tokio::test]
async fn tampered_later_file_leaves_no_partial_install() {
    // manifest.json is fine, plugin.js (second file) is bad: still nothing written.
    let mut h = Harness::new().await;
    h.served
        .tamper_file("serene.lrclib", "plugin.js", b"console.log(1)".to_vec());
    h.served.mount(&h.server).await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    assert!(matches!(
        h.sources.install(&h.repo_url, "serene.lrclib").await,
        Err(SereneError::HashMismatch(_))
    ));
    assert!(h.plugins_root_empty());
}

#[tokio::test]
async fn bad_index_is_invalid_input() {
    let good = Served::real();
    let mut cases: Vec<(&str, Served)> = Vec::new();
    let mut s = good.clone();
    s.index.schema_version = 2;
    cases.push(("schema version", s));
    let mut s = good.clone();
    s.index.plugins[0].version = "not-semver".into();
    cases.push(("semver", s));
    let mut s = good.clone();
    s.index.plugins[0].files[0].path = "../evil.js".into();
    cases.push(("dotdot", s));
    let mut s = good.clone();
    s.index.plugins[0].files[0].path = "/etc/passwd".into();
    cases.push(("absolute", s));
    let mut s = good.clone();
    s.index.plugins[0].files[0].path = "sub\\evil.js".into();
    cases.push(("backslash", s));
    let mut s = good.clone();
    s.index.plugins[0].files[0].sha256 = "ABC".into();
    cases.push(("short hash", s));
    let mut s = good.clone();
    s.index.plugins[0].files[0].sha256 = s.index.plugins[0].files[0].sha256.to_uppercase();
    cases.push(("upper-case hash", s));
    let mut s = good.clone();
    s.index.plugins[0].id = String::new();
    cases.push(("empty id", s));
    let mut s = good.clone();
    s.index.plugins[0].id = "../up".into();
    cases.push(("unsafe id", s));
    let mut s = good.clone();
    s.index.plugins[0].path = "..".into();
    cases.push(("plugin path", s));

    for (label, served) in cases {
        let h = Harness::new().await;
        served.mount(&h.server).await;
        let err = h.sources.add_repo(&h.repo_url).await.unwrap_err();
        assert!(
            matches!(err, SereneError::InvalidInput(_)),
            "{label}: {err:?}"
        );
        assert!(h.sources.list_repos().await.unwrap().is_empty(), "{label}");
    }

    // Not JSON at all.
    let h = Harness::new().await;
    h.server.reset().await;
    wiremock::Mock::given(wiremock::matchers::any())
        .respond_with(wiremock::ResponseTemplate::new(200).set_body_string("<html>hi</html>"))
        .mount(&h.server)
        .await;
    assert!(matches!(
        h.sources.add_repo(&h.repo_url).await,
        Err(SereneError::InvalidInput(_))
    ));
}

#[tokio::test]
async fn http_is_rejected_by_default() {
    let h = Harness::new().await;
    let secure = Sources::new(
        h.store.clone() as Arc<dyn PluginStore>,
        h.runtime.clone() as Arc<dyn PluginRuntime>,
        h.secrets.clone() as Arc<dyn Secrets>,
        h.tmp.path().to_path_buf(),
    );
    assert!(h.repo_url.starts_with("http://"));
    let err = secure.add_repo(&h.repo_url).await.unwrap_err();
    assert!(matches!(err, SereneError::InvalidInput(_)), "{err:?}");
    assert!(matches!(
        secure.add_repo("ftp://example.com/repo.json").await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        secure.add_repo("not a url").await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(secure.list_repos().await.unwrap().is_empty());
    assert!(!SourcesConfig::default().allow_http);
}

#[tokio::test]
async fn manifest_must_match_repo_entry() {
    let mut h = Harness::new().await;
    // The repo says 0.3.0 but the (correctly hashed) manifest says 0.1.0.
    h.served
        .index
        .plugins
        .iter_mut()
        .find(|e| e.id == "serene.deezer")
        .unwrap()
        .version = "0.3.0".into();
    h.served.mount(&h.server).await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    let err = h
        .sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::InvalidInput(_)), "{err:?}");
    assert!(h.plugins_root_empty());
    assert!(h.store.plugin("serene.deezer").await.unwrap().is_none());
}

#[tokio::test]
async fn unknown_plugin_is_not_found() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    assert!(matches!(
        h.sources.install(&h.repo_url, "nope.nothing").await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn update_installs_higher_version_and_keeps_user_state() {
    let mut h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    let first = h
        .sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap();
    let installed = first.manifest.version.clone();
    assert_ne!(installed, "0.2.0");

    // Unchanged repo: update is a no-op and returns the same state.
    let same = h.sources.update("serene.deezer").await.unwrap();
    let stored = h.store.plugin("serene.deezer").await.unwrap().unwrap();
    assert_eq!(same, stored);
    assert_eq!(same.manifest, first.manifest);
    assert!(h.sources.update_all().await.unwrap().is_empty());

    // Publish 0.2.0 (changed plugin.js, new hashes).
    h.served.bump("serene.deezer", "0.2.0");
    h.served.mount(&h.server).await;

    // Before refreshing, the cached list still says nothing to update.
    h.sources.refresh_repos().await.unwrap();
    let flag = h
        .sources
        .available_plugins()
        .await
        .unwrap()
        .into_iter()
        .find(|a| a.entry.id == "serene.deezer")
        .unwrap();
    assert!(flag.update_available);
    assert_eq!(flag.installed_version.as_deref(), Some(installed.as_str()));

    h.sources.set_enabled("serene.deezer", false).await.unwrap();
    let updated = h.sources.update("serene.deezer").await.unwrap();
    assert_eq!(updated.manifest.version, "0.2.0");
    assert!(!updated.enabled, "enabled state is kept");
    assert_eq!(updated.installed_at, first.installed_at);
    assert!(updated.updated_at >= first.updated_at);
    assert_eq!(
        std::fs::read(h.plugin_dir("serene.deezer").join("plugin.js")).unwrap(),
        h.served.file("serene.deezer", "plugin.js")
    );
    assert!(h.runtime.loaded().is_empty(), "disabled stays unloaded");
    let stored = h.store.plugin("serene.deezer").await.unwrap().unwrap();
    assert_eq!(stored.manifest.version, "0.2.0");
    // The update is now current.
    let again = h.sources.update("serene.deezer").await.unwrap();
    assert_eq!(again.manifest.version, "0.2.0");
}

#[tokio::test]
async fn update_all_returns_only_updated_plugins() {
    let mut h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    h.sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap();
    h.sources
        .install(&h.repo_url, "serene.itunes")
        .await
        .unwrap();
    h.served.bump("serene.itunes", "9.0.0");
    h.served.mount(&h.server).await;
    let updated = h.sources.update_all().await.unwrap();
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0].manifest.id, "serene.itunes");
    assert_eq!(updated[0].manifest.version, "9.0.0");
    // Enabled plugin was reloaded with the new manifest.
    let loaded = h.runtime.loaded();
    assert_eq!(
        loaded
            .iter()
            .find(|m| m.id == "serene.itunes")
            .unwrap()
            .version,
        "9.0.0"
    );
}

#[tokio::test]
async fn one_plugin_that_fails_does_not_stop_update_all() {
    let mut h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    for id in ["serene.deezer", "serene.itunes"] {
        h.sources.install(&h.repo_url, id).await.unwrap();
    }
    h.served.bump("serene.deezer", "0.2.0");
    h.served.bump("serene.itunes", "0.2.0");
    h.served
        .tamper_file("serene.deezer", "plugin.js", b"evil();".to_vec());
    h.served.mount(&h.server).await;
    let updated = h.sources.update_all().await.unwrap();
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0].manifest.id, "serene.itunes");
    // Only the broken one is left: now it is told.
    assert!(h.sources.update_all().await.is_err());
}

#[tokio::test]
async fn installs_after_the_repo_was_updated() {
    let mut h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    h.served.bump("serene.deezer", "0.2.0");
    h.served.mount(&h.server).await;
    let p = h
        .sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap();
    assert_eq!(p.manifest.version, "0.2.0");
}

#[tokio::test]
async fn failed_update_keeps_the_old_version() {
    let mut h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    let first = h
        .sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap();
    let before = std::fs::read(h.plugin_dir("serene.deezer").join("plugin.js")).unwrap();
    h.served.bump("serene.deezer", "0.2.0");
    h.served
        .tamper_file("serene.deezer", "plugin.js", b"evil();".to_vec());
    h.served.mount(&h.server).await;
    assert!(matches!(
        h.sources.update("serene.deezer").await,
        Err(SereneError::HashMismatch(_))
    ));
    assert_eq!(
        std::fs::read(h.plugin_dir("serene.deezer").join("plugin.js")).unwrap(),
        before
    );
    let p = h.store.plugin("serene.deezer").await.unwrap().unwrap();
    assert_eq!(p.manifest.version, first.manifest.version);
    assert_eq!(h.runtime.loaded().len(), 1);
}

#[tokio::test]
async fn uninstall_removes_files_row_and_runtime() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    h.sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap();
    h.sources
        .install(&h.repo_url, "serene.itunes")
        .await
        .unwrap();
    assert!(h.plugin_dir("serene.deezer").exists());
    h.sources.uninstall("serene.deezer").await.unwrap();
    assert!(!h.plugin_dir("serene.deezer").exists());
    assert!(h.plugin_dir("serene.itunes").exists());
    assert!(h.store.plugin("serene.deezer").await.unwrap().is_none());
    assert_eq!(h.runtime.loaded().len(), 1);
    assert!(matches!(
        h.sources.uninstall("serene.deezer").await,
        Err(SereneError::NotFound(_))
    ));
    // Repo removal keeps installed plugins.
    h.sources.remove_repo(&h.repo_url).await.unwrap();
    assert!(h.sources.available_plugins().await.unwrap().is_empty());
    assert_eq!(h.sources.installed().await.unwrap().len(), 1);
}

#[tokio::test]
async fn set_enabled_loads_and_unloads() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    h.sources
        .install(&h.repo_url, "serene.deezer")
        .await
        .unwrap();
    h.sources.set_enabled("serene.deezer", false).await.unwrap();
    assert!(h.runtime.loaded().is_empty());
    assert!(
        !h.store
            .plugin("serene.deezer")
            .await
            .unwrap()
            .unwrap()
            .enabled
    );
    h.sources.set_enabled("serene.deezer", true).await.unwrap();
    assert_eq!(h.runtime.loaded().len(), 1);
}

#[tokio::test]
async fn install_from_dir_copies_and_hashes_without_a_repo() {
    let h = Harness::new().await;
    let src = plugins_dir().join("lrclib");
    let p = h
        .sources
        .install_from_dir(src.to_str().unwrap())
        .await
        .unwrap();
    assert_eq!(p.manifest.id, "serene.lrclib");
    assert_eq!(p.repo_url, None);
    let rows = h.store.plugin_files("serene.lrclib").await.unwrap();
    assert_eq!(rows.len(), 2);
    for r in rows {
        let bytes = std::fs::read(h.plugin_dir("serene.lrclib").join(&r.path)).unwrap();
        assert_eq!(r.size, bytes.len() as u64);
        assert_eq!(r.sha256, hex::encode(Sha256::digest(&bytes)));
    }
    assert_eq!(h.runtime.loaded().len(), 1);
    // A missing folder is a clear error, not a panic.
    let err = h
        .sources
        .install_from_dir(h.tmp.path().join("nope").to_str().unwrap())
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::InvalidInput(_)), "{err:?}");
}

#[tokio::test]
async fn load_all_reports_failures_without_stopping() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    for id in ["serene.deezer", "serene.itunes", "serene.lrclib"] {
        h.sources.install(&h.repo_url, id).await.unwrap();
    }
    // A fresh app start: new runtime, same store and files. One plugin's folder is gone.
    std::fs::remove_dir_all(h.plugin_dir("serene.itunes")).unwrap();
    let runtime = Arc::new(FakePluginRuntime::new());
    let lib: Arc<dyn LibraryStore> = h.store.clone();
    let sources = Sources::with_config(
        h.store.clone() as Arc<dyn PluginStore>,
        runtime.clone() as Arc<dyn PluginRuntime>,
        Arc::new(FakeSecrets::new(lib)) as Arc<dyn Secrets>,
        h.tmp.path().to_path_buf(),
        SourcesConfig::default(),
    );
    let failed = sources.load_all().await.unwrap();
    assert_eq!(failed.len(), 1);
    assert_eq!(failed[0].0, "serene.itunes");
    assert_eq!(runtime.loaded().len(), 2);
}
