mod common;

use common::*;
use serene_types::traits::{PluginStore, Secrets, SourceManager};
use serene_types::*;

const YT: &str = "serene.youtube-import";
const SPOTIFY: &str = "serene.spotify-import";

async fn with_youtube() -> Harness {
    with_plugin(YT).await
}

async fn with_plugin(id: &str) -> Harness {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    h.sources.install(&h.repo_url, id).await.unwrap();
    h
}

#[tokio::test]
async fn secret_setting_is_encrypted_and_shown_as_placeholder() {
    let h = with_youtube().await;
    h.set_up_secrets().await;
    h.sources
        .set_setting(YT, "apiKey", SettingValue::Text("AIza-secret-123".into()))
        .await
        .unwrap();

    let shown = h.sources.settings(YT).await.unwrap();
    assert_eq!(shown["apiKey"], SettingValue::Text("••••".into()));

    let raw = h.store.plugin_settings(YT).await.unwrap();
    let (value, is_secret) = &raw["apiKey"];
    assert!(*is_secret);
    assert!(!value.to_string().contains("AIza-secret-123"));
    let blob: EncryptedBlob = serde_json::from_value(value.clone()).unwrap();
    assert_eq!(h.secrets.decrypt(&blob).unwrap(), "AIza-secret-123");

    // The runtime got the clear value.
    assert_eq!(
        h.runtime.settings_of(YT).unwrap()["apiKey"],
        SettingValue::Text("AIza-secret-123".into())
    );

    // Saving the placeholder back changes nothing.
    h.sources
        .set_setting(YT, "apiKey", SettingValue::Text("••••".into()))
        .await
        .unwrap();
    assert_eq!(
        h.runtime.settings_of(YT).unwrap()["apiKey"],
        SettingValue::Text("AIza-secret-123".into())
    );
}

#[tokio::test]
async fn plain_settings_and_validation() {
    let h = with_plugin(SPOTIFY).await;
    h.set_up_secrets().await;
    let manifest = h.sources.installed().await.unwrap()[0].manifest.clone();
    let plain = manifest
        .settings
        .iter()
        .find(|s| s.setting_type == SettingType::String)
        .expect("a plain string setting");
    h.sources
        .set_setting(SPOTIFY, &plain.key, SettingValue::Text("abc".into()))
        .await
        .unwrap();
    assert_eq!(
        h.sources.settings(SPOTIFY).await.unwrap()[&plain.key],
        SettingValue::Text("abc".into())
    );
    assert!(matches!(
        h.sources
            .set_setting(SPOTIFY, "no-such-key", SettingValue::Bool(true))
            .await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        h.sources
            .set_setting(SPOTIFY, &plain.key, SettingValue::Bool(true))
            .await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        h.sources.settings("nope").await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn locked_secrets_load_without_them_and_return_when_unlocked() {
    let h = with_youtube().await;
    h.set_up_secrets().await;
    h.sources
        .set_setting(YT, "apiKey", SettingValue::Text("k-1".into()))
        .await
        .unwrap();

    h.secrets.lock();
    // Can't store a new secret while locked.
    assert!(matches!(
        h.sources
            .set_setting(YT, "apiKey", SettingValue::Text("k-2".into()))
            .await,
        Err(SereneError::Locked)
    ));
    // The plugin still loads, minus its secret; the placeholder is still shown.
    assert!(h.sources.load_all().await.unwrap().is_empty());
    assert!(!h.runtime.settings_of(YT).unwrap().contains_key("apiKey"));
    assert_eq!(
        h.sources.settings(YT).await.unwrap()["apiKey"],
        SettingValue::Text("••••".into())
    );

    h.secrets.unlock("correct horse battery").await.unwrap();
    assert!(h.sources.load_all().await.unwrap().is_empty());
    assert_eq!(
        h.runtime.settings_of(YT).unwrap()["apiKey"],
        SettingValue::Text("k-1".into())
    );
}

#[tokio::test]
async fn health_status_thresholds() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    for id in [
        "serene.deezer",
        "serene.itunes",
        "serene.lrclib",
        "serene.musicbrainz",
        "serene.spotify-import",
    ] {
        h.sources.install(&h.repo_url, id).await.unwrap();
    }
    let rec = |id: &'static str, ok: bool, ms: u32| {
        let o = h.outcome(id, ok, ms);
        async { h.sources.record_call(o).await.unwrap() }
    };
    // deezer: 10 fast successes -> Working
    for _ in 0..10 {
        rec("serene.deezer", true, 100).await;
    }
    // itunes: 2 calls only -> Unknown
    rec("serene.itunes", true, 100).await;
    rec("serene.itunes", true, 100).await;
    // lrclib: all ok but slow -> Slow
    for _ in 0..4 {
        rec("serene.lrclib", true, 4500).await;
    }
    // musicbrainz: 3 of 4 fail -> Down
    rec("serene.musicbrainz", true, 100).await;
    for _ in 0..3 {
        rec("serene.musicbrainz", false, 100).await;
    }
    // spotify-import: 1 failure in 5 (80%) -> Slow
    for _ in 0..4 {
        rec("serene.spotify-import", true, 100).await;
    }
    rec("serene.spotify-import", false, 100).await;

    let health = h.sources.health().await.unwrap();
    let get = |id: &str| health.iter().find(|x| x.plugin_id == id).unwrap().clone();
    assert_eq!(get("serene.deezer").status, HealthStatus::Working);
    assert_eq!(get("serene.deezer").calls, 10);
    assert_eq!(get("serene.itunes").status, HealthStatus::Unknown);
    assert_eq!(get("serene.lrclib").status, HealthStatus::Slow);
    assert_eq!(get("serene.musicbrainz").status, HealthStatus::Down);
    assert_eq!(get("serene.musicbrainz").failures, 3);
    assert_eq!(
        get("serene.musicbrainz").last_error.as_deref(),
        Some("boom")
    );
    assert_eq!(get("serene.spotify-import").status, HealthStatus::Slow);
    assert_eq!(health.len(), 5);
}

#[tokio::test]
async fn installed_plugin_without_calls_is_unknown() {
    let h = with_youtube().await;
    let health = h.sources.health().await.unwrap();
    assert_eq!(health.len(), 1);
    assert_eq!(health[0].status, HealthStatus::Unknown);
    assert_eq!(health[0].calls, 0);
}

#[tokio::test]
async fn down_source_falls_behind_a_working_one() {
    let h = Harness::new().await;
    h.install_dev_plugin("test.a", &["source"], &["search", "resolveStream"])
        .await;
    h.install_dev_plugin("test.b", &["source"], &["search", "resolveStream"])
        .await;
    // No history: ties broken by id.
    assert_eq!(
        h.sources.source_order().await.unwrap(),
        ["test.a", "test.b"]
    );

    for _ in 0..4 {
        h.sources
            .record_call(h.outcome("test.a", false, 50))
            .await
            .unwrap();
        h.sources
            .record_call(h.outcome("test.b", true, 50))
            .await
            .unwrap();
    }
    assert_eq!(
        h.sources.source_order().await.unwrap(),
        ["test.b", "test.a"]
    );

    // The user's own order beats health.
    h.sources
        .set_source_order(vec!["test.a".into(), "test.b".into()])
        .await
        .unwrap();
    assert_eq!(
        h.sources.source_order().await.unwrap(),
        ["test.a", "test.b"]
    );
    h.sources
        .set_source_order(vec!["test.b".into()])
        .await
        .unwrap();
    assert_eq!(
        h.sources.source_order().await.unwrap(),
        ["test.b", "test.a"]
    );

    // Disabled sources drop out; unknown / non-source ids are refused.
    h.sources.set_enabled("test.b", false).await.unwrap();
    assert_eq!(h.sources.source_order().await.unwrap(), ["test.a"]);
    assert!(matches!(
        h.sources.set_source_order(vec!["ghost".into()]).await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn plugins_providing_orders_sources_then_metadata() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    for id in [
        "serene.lrclib",
        "serene.itunes",
        "serene.deezer",
        "serene.musicbrainz",
    ] {
        h.sources.install(&h.repo_url, id).await.unwrap();
    }
    h.install_dev_plugin("test.src", &["source"], &["search", "resolveStream"])
        .await;
    let search = h
        .sources
        .plugins_providing(PluginFunction::Search)
        .await
        .unwrap();
    assert_eq!(search[0], "test.src");
    let meta: Vec<&str> = search[1..].iter().map(String::as_str).collect();
    // Built-in priority order: musicbrainz, deezer, itunes, ..., lrclib.
    // (lrclib only provides getLyrics, so it is not in the search list.)
    assert_eq!(
        meta,
        ["serene.musicbrainz", "serene.deezer", "serene.itunes"]
    );
    let lyrics = h
        .sources
        .plugins_providing(PluginFunction::GetLyrics)
        .await
        .unwrap();
    assert_eq!(lyrics[0], "serene.lrclib");
    let streams = h
        .sources
        .plugins_providing(PluginFunction::ResolveStream)
        .await
        .unwrap();
    assert_eq!(streams, ["test.src"]);
    // Disabled plugins are skipped.
    h.sources.set_enabled("serene.deezer", false).await.unwrap();
    let search = h
        .sources
        .plugins_providing(PluginFunction::Search)
        .await
        .unwrap();
    assert!(!search.contains(&"serene.deezer".to_string()));
}

#[tokio::test]
async fn search_all_survives_one_failing_plugin_and_records_health() {
    let h = Harness::new().await;
    h.sources.add_repo(&h.repo_url).await.unwrap();
    for id in ["serene.deezer", "serene.itunes", "serene.musicbrainz"] {
        h.sources.install(&h.repo_url, id).await.unwrap();
    }
    h.runtime
        .fail_plugin("serene.deezer", PluginErrorCode::Timeout);
    let q = ProviderSearchQuery {
        text: Some("Neon Tides".into()),
        ..Default::default()
    };
    let results = h.sources.search_all(&q, None).await.unwrap();
    assert_eq!(results.len(), 3);
    for (id, res) in &results {
        if id == "serene.deezer" {
            assert!(matches!(
                res,
                Err(SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                })
            ));
        } else {
            // (the fake runtime only has canned tracks for musicbrainz and deezer)
            let r = res.as_ref().unwrap_or_else(|e| panic!("{id}: {e:?}"));
            assert_eq!(id == "serene.musicbrainz", !r.tracks.is_empty(), "{id}");
        }
    }

    let health = h.sources.health().await.unwrap();
    let dz = health
        .iter()
        .find(|x| x.plugin_id == "serene.deezer")
        .unwrap();
    assert_eq!((dz.calls, dz.failures, dz.timeouts), (1, 1, 1));
    assert!(dz.last_error.is_some());
    let mb = health
        .iter()
        .find(|x| x.plugin_id == "serene.musicbrainz")
        .unwrap();
    assert_eq!((mb.calls, mb.failures), (1, 0));
    assert!(mb.last_ok_at.is_some());

    // `only` narrows the set.
    let only = h
        .sources
        .search_all(&q, Some(vec!["serene.itunes".into()]))
        .await
        .unwrap();
    assert_eq!(only.len(), 1);
    assert_eq!(only[0].0, "serene.itunes");
}

#[tokio::test]
async fn resolve_stream_records_health() {
    let h = Harness::new().await;
    h.install_dev_plugin("test.source", &["source"], &["search", "resolveStream"])
        .await;
    let req = StreamRequest {
        id: "src-t0".into(),
        quality: StreamQuality::High,
    };
    let s = h.sources.resolve_stream("test.source", &req).await.unwrap();
    assert!(s.is_some());
    h.runtime
        .fail_plugin("test.source", PluginErrorCode::Network);
    assert!(h.sources.resolve_stream("test.source", &req).await.is_err());
    let health = h.sources.health().await.unwrap();
    assert_eq!((health[0].calls, health[0].failures), (2, 1));
    assert_eq!(h.sources.runtime().loaded().len(), 1);
}
