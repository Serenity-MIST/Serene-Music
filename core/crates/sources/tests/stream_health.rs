mod common;

use common::*;
use serene_types::traits::SourceManager;
use serene_types::*;

fn call(id: &str, f: PluginFunction, ok: bool, error: Option<&str>) -> CallOutcome {
    CallOutcome {
        plugin_id: id.into(),
        function: f,
        ok,
        timed_out: false,
        duration_ms: 100,
        error: error.map(String::from),
        at: now_ms(),
    }
}

#[tokio::test]
async fn unsupported_is_neither_a_call_nor_a_failure() {
    let h = Harness::new().await;
    h.install_dev_plugin("test.dlp", &["source"], &["search", "resolveStream"])
        .await;
    for _ in 0..5 {
        h.sources
            .record_call(call("test.dlp", PluginFunction::Search, true, None))
            .await
            .unwrap();
    }
    for _ in 0..20 {
        h.sources
            .record_call(call(
                "test.dlp",
                PluginFunction::GetAlbum,
                false,
                Some("plugin test.dlp failed (Unsupported): does not provide getAlbum"),
            ))
            .await
            .unwrap();
    }
    let hl = h.sources.health().await.unwrap();
    assert_eq!((hl[0].calls, hl[0].failures), (5, 0));
    assert_eq!(hl[0].status, HealthStatus::Working);
    assert_eq!(hl[0].last_error, None);
}

#[tokio::test]
async fn failing_streams_beat_good_searches() {
    let h = Harness::new().await;
    h.install_dev_plugin("test.yt", &["source"], &["search", "resolveStream"])
        .await;
    for _ in 0..20 {
        h.sources
            .record_call(call("test.yt", PluginFunction::Search, true, None))
            .await
            .unwrap();
    }
    assert_eq!(
        h.sources.health().await.unwrap()[0].status,
        HealthStatus::Working
    );
    for _ in 0..3 {
        h.sources
            .record_call(call(
                "test.yt",
                PluginFunction::ResolveStream,
                false,
                Some("plugin test.yt failed (Auth): LOGIN_REQUIRED"),
            ))
            .await
            .unwrap();
    }
    assert_eq!(
        h.sources.health().await.unwrap()[0].status,
        HealthStatus::Down
    );
    // One good stream out of four is still not "Working".
    h.sources
        .record_call(call("test.yt", PluginFunction::ResolveStream, true, None))
        .await
        .unwrap();
    assert_ne!(
        h.sources.health().await.unwrap()[0].status,
        HealthStatus::Working
    );
}

#[tokio::test]
async fn plugin_missing_its_key_is_skipped_until_set() {
    let h = Harness::new().await;
    let dir = h.tmp.path().join("dev-keyed");
    std::fs::create_dir_all(&dir).unwrap();
    let manifest = serde_json::json!({
        "sdk": 1, "id": "test.keyed", "name": "Keyed", "version": "1.0.0",
        "kinds": ["metadata"], "provides": ["related"],
        "domains": ["example.com"],
        "rateLimit": { "requests": 10, "perSeconds": 1 },
        "settings": [{ "key": "apiKey", "type": "secret", "label": "API key", "required": true }]
    });
    std::fs::write(dir.join("manifest.json"), manifest.to_string()).unwrap();
    std::fs::write(dir.join("plugin.js"), "export function related() {}\n").unwrap();
    h.sources
        .install_from_dir(dir.to_str().unwrap())
        .await
        .unwrap();
    h.set_up_secrets().await;

    let missing = h
        .sources
        .missing_required_setting("test.keyed")
        .await
        .unwrap()
        .expect("needs a key");
    assert_eq!(missing.key, "apiKey");
    assert_eq!(missing.label, "API key");
    assert!(
        h.sources
            .plugins_providing(PluginFunction::Related)
            .await
            .unwrap()
            .is_empty()
    );

    h.sources
        .set_setting("test.keyed", "apiKey", SettingValue::Text("abc123".into()))
        .await
        .unwrap();
    assert!(
        h.sources
            .missing_required_setting("test.keyed")
            .await
            .unwrap()
            .is_none()
    );
    assert_eq!(
        h.sources
            .plugins_providing(PluginFunction::Related)
            .await
            .unwrap(),
        ["test.keyed"]
    );
}
