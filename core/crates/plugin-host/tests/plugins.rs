//! Real plugins from `plugin-sdk/` through the host, plus cache/util/env/settings/logs.
mod common;
use common::*;

use serde_json::{Value, json};
use serene_plugin_host::{HostConfig, QuickJsRuntime};
use serene_types::traits::{PluginRuntime, PluginStore};
use serene_types::*;
use std::collections::BTreeMap;
use std::time::Duration;
use wiremock::matchers::{method, path, query_param_contains};
use wiremock::{Mock, MockServer, ResponseTemplate};

#[tokio::test]
async fn deezer_search_returns_tracks() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/search/track"))
        .and(query_param_contains("q", "daft"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({
            "data": [{
                "id": 3135556, "title": "Harder, Better, Faster, Stronger", "duration": 224,
                "isrc": "GBDUW0000059", "explicit_lyrics": false, "track_position": 4, "disk_number": 1,
                "artist": {"id": 27, "name": "Daft Punk"},
                "album": {"id": 302127, "title": "Discovery", "cover_medium": "https://cdn/m.jpg", "cover_big": "https://cdn/b.jpg"}
            }],
            "total": 1
        })))
        .expect(1)
        .mount(&server)
        .await;
    let rt = rt(&[("api.deezer.com", &server.uri())]);
    rt.load(real_bundle("plugins/deezer")).await.unwrap();
    let res = rt
        .search("serene.deezer", &text_query("daft punk"))
        .await
        .unwrap();
    assert_eq!(res.tracks.len(), 1);
    let t = &res.tracks[0];
    assert_eq!(t.id, "3135556");
    assert_eq!(t.title, "Harder, Better, Faster, Stronger");
    assert_eq!(t.artists[0].name, "Daft Punk");
    assert_eq!(t.duration_ms, Some(224_000));
    assert_eq!(t.isrc.as_deref(), Some("GBDUW0000059"));
    assert_eq!(t.album.as_ref().unwrap().title, "Discovery");
    assert_eq!(t.album.as_ref().unwrap().artwork.len(), 2);
    // Missing groups come back empty.
    assert!(res.albums.is_empty() && res.artists.is_empty() && res.playlists.is_empty());
}

#[tokio::test]
async fn deezer_get_track_not_found_is_none() {
    let server = MockServer::start().await;
    Mock::given(path("/track/1"))
        .respond_with(ResponseTemplate::new(200).set_body_json(
            json!({"error": {"type": "DataException", "message": "no data", "code": 800}}),
        ))
        .mount(&server)
        .await;
    let rt = rt(&[("api.deezer.com", &server.uri())]);
    rt.load(real_bundle("plugins/deezer")).await.unwrap();
    assert_eq!(rt.get_track("serene.deezer", "1").await.unwrap(), None);
}

#[tokio::test]
async fn deezer_http_error_maps_to_bad_response() {
    let server = MockServer::start().await;
    Mock::given(path("/track/9"))
        .respond_with(ResponseTemplate::new(500))
        .mount(&server)
        .await;
    let rt = rt(&[("api.deezer.com", &server.uri())]);
    rt.load(real_bundle("plugins/deezer")).await.unwrap();
    let e = rt.get_track("serene.deezer", "9").await.unwrap_err();
    let (id, code, msg) = plugin_err(e);
    assert_eq!(
        (id.as_str(), code),
        ("serene.deezer", PluginErrorCode::BadResponse)
    );
    assert!(msg.contains("500"), "{msg}");
}

#[tokio::test]
async fn lrclib_get_lyrics_returns_synced_and_caches() {
    let server = MockServer::start().await;
    let lrc = "[00:01.00] Hello\n[00:05.50] World";
    Mock::given(method("GET"))
        .and(path("/api/get"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({
            "id": 1, "trackName": "Song", "artistName": "Artist", "duration": 200,
            "instrumental": false, "plainLyrics": "Hello\nWorld", "syncedLyrics": lrc
        })))
        .expect(1)
        .mount(&server)
        .await;
    let st = store();
    let mut cfg = HostConfig::default();
    cfg.host_overrides.insert("lrclib.net".into(), server.uri());
    let rt = QuickJsRuntime::with_config(st.clone(), env(), cfg);
    rt.load(real_bundle("plugins/lrclib")).await.unwrap();
    let q = LyricsQuery {
        title: "Song".into(),
        artist: "Artist".into(),
        album: Some("Album".into()),
        duration_ms: Some(200_000),
        isrc: None,
    };
    let first = rt.get_lyrics("serene.lrclib", &q).await.unwrap().unwrap();
    assert_eq!(first.synced.as_deref(), Some(lrc));
    assert_eq!(first.plain.as_deref(), Some("Hello\nWorld"));
    // The second call is answered from host.cache (through the PluginStore):
    // wiremock verifies on drop that /api/get was hit exactly once.
    let second = rt.get_lyrics("serene.lrclib", &q).await.unwrap().unwrap();
    assert_eq!(second, first);
    let key = "https://lrclib.net/api/get?track_name=Song&artist_name=Artist&album_name=Album&duration=200";
    assert!(st.cache_get("serene.lrclib", key).await.unwrap().is_some());
    assert!(st.cache_get("some.other", key).await.unwrap().is_none());
}

#[tokio::test]
async fn lrclib_miss_returns_none_and_caches_the_miss() {
    let server = MockServer::start().await;
    Mock::given(path("/api/get"))
        .respond_with(ResponseTemplate::new(404))
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(path("/api/search"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .expect(1)
        .mount(&server)
        .await;
    let rt = rt(&[("lrclib.net", &server.uri())]);
    rt.load(real_bundle("plugins/lrclib")).await.unwrap();
    let q = LyricsQuery {
        title: "Nope".into(),
        artist: "Nobody".into(),
        duration_ms: Some(100_000),
        ..Default::default()
    };
    assert_eq!(rt.get_lyrics("serene.lrclib", &q).await.unwrap(), None);
    // Both lookups are served from the cache the second time (a cached JSON null is a hit).
    assert_eq!(rt.get_lyrics("serene.lrclib", &q).await.unwrap(), None);
}

#[tokio::test]
async fn cache_set_get_delete_ttl_and_isolation() {
    let st = store();
    let rt = QuickJsRuntime::new(st.clone(), env());
    let code = r#"
      export function getTrack(op, key, value) {
        if (op === "set") { host.cache.set(key, value); return { id: "c", title: "set", artists: [] }; }
        if (op === "set1") { host.cache.set(key, value, 1); return { id: "c", title: "set", artists: [] }; }
        if (op === "del") { host.cache.delete(key); return { id: "c", title: "del", artists: [] }; }
        const v = host.cache.get(key);
        return { id: "c", title: "get", artists: [], found: v !== undefined, value: v === undefined ? null : v };
      }"#;
    rt.load(inline("t.cache1", &[], &["getTrack"], code))
        .await
        .unwrap();
    rt.load(inline("t.cache2", &[], &["getTrack"], code))
        .await
        .unwrap();
    let call = |p: &'static str, args: Vec<Value>| {
        let rt = &rt;
        async move { rt.call_raw(p, "getTrack", args).await.unwrap() }
    };
    let v = json!({"a": [1, 2, {"b": null}], "s": "é"});
    call("t.cache1", vec![json!("set"), json!("k"), v.clone()]).await;
    let got = call("t.cache1", vec![json!("get"), json!("k")]).await;
    assert_eq!(got["found"], true);
    assert_eq!(got["value"], v);
    assert_eq!(
        call("t.cache2", vec![json!("get"), json!("k")]).await["found"],
        false,
        "caches are per plugin"
    );
    // A cached JSON null is a hit.
    call("t.cache1", vec![json!("set"), json!("n"), Value::Null]).await;
    assert_eq!(
        call("t.cache1", vec![json!("get"), json!("n")]).await["found"],
        true
    );
    assert!(st.cache_get("t.cache1", "k").await.unwrap().is_some());
    call("t.cache1", vec![json!("del"), json!("k")]).await;
    assert_eq!(
        call("t.cache1", vec![json!("get"), json!("k")]).await["found"],
        false
    );
    // A short ttl expires.
    call("t.cache1", vec![json!("set1"), json!("short"), json!(1)]).await;
    assert_eq!(
        call("t.cache1", vec![json!("get"), json!("short")]).await["found"],
        true
    );
    tokio::time::sleep(Duration::from_millis(1200)).await;
    assert_eq!(
        call("t.cache1", vec![json!("get"), json!("short")]).await["found"],
        false
    );
}

#[tokio::test]
async fn cache_bridge_works_on_a_current_thread_runtime() {
    // #[tokio::test] is current-thread: proves the sync bridge never needs a spare worker.
    let rt = rt(&[]);
    rt.load(inline(
        "t.cache3",
        &[],
        &["getTrack"],
        r#"export function getTrack() {
             for (let i = 0; i < 50; i++) { host.cache.set("k" + i, i); }
             let sum = 0; for (let i = 0; i < 50; i++) sum += host.cache.get("k" + i);
             return { id: "c", title: String(sum), artists: [] };
           }"#,
    ))
    .await
    .unwrap();
    assert_eq!(
        rt.get_track("t.cache3", "x").await.unwrap().unwrap().title,
        "1225"
    );
}

#[tokio::test]
async fn util_and_env() {
    let rt = rt(&[]);
    rt.load(inline(
        "t.util",
        &[],
        &["getTrack"],
        r#"export function getTrack() {
             const enc = host.util.base64Encode("héllo ✓");
             return { id: "u", title: "u", artists: [], enc, dec: host.util.base64Decode(enc),
                      html: host.util.htmlDecode("Tom &amp; Jerry&#39;s &quot;x&quot; &#x41; &lt;b&gt;"),
                      env: host.env, frozen: Object.isFrozen(host.env) };
           }"#,
    ))
    .await
    .unwrap();
    let o = rt
        .call_raw("t.util", "getTrack", vec![json!("x")])
        .await
        .unwrap();
    assert_eq!(o["enc"], "aMOpbGxvIOKckw==");
    assert_eq!(o["dec"], "héllo ✓");
    assert_eq!(o["html"], "Tom & Jerry's \"x\" A <b>");
    assert_eq!(
        o["env"],
        json!({"sdk": 1, "coreVersion": "0.0.0-test", "platform": "cli", "country": "ZA", "locale": "en-ZA"})
    );
    assert_eq!(o["frozen"], true);
}

#[tokio::test]
async fn settings_defaults_and_update() {
    let rt = rt(&[]);
    let mut b = inline(
        "t.settings",
        &[],
        &["getTrack"],
        r#"export function getTrack() {
             let wrote = false;
             try { host.settings.x = 1; wrote = host.settings.x === 1; } catch (e) {}
             return { id: "s", title: JSON.stringify(host.settings), artists: [], wrote };
           }"#,
    );
    b.manifest.settings.push(PluginSetting {
        key: "region".into(),
        setting_type: SettingType::String,
        label: "Region".into(),
        description: None,
        required: false,
        default: Some(SettingValue::Text("za".into())),
        options: None,
    });
    b.settings
        .insert("quality".into(), SettingValue::Text("high".into()));
    rt.load(b).await.unwrap();
    let t = rt.get_track("t.settings", "x").await.unwrap().unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&t.title).unwrap(),
        json!({"region": "za", "quality": "high"})
    );
    assert_eq!(
        rt.call_raw("t.settings", "getTrack", vec![json!("x")])
            .await
            .unwrap()["wrote"],
        false
    );

    let mut s = BTreeMap::new();
    s.insert("key".into(), SettingValue::Text("sekret".into()));
    s.insert("n".into(), SettingValue::Number(3.0));
    s.insert("on".into(), SettingValue::Bool(true));
    rt.update_settings("t.settings", s).await.unwrap();
    let t = rt.get_track("t.settings", "x").await.unwrap().unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&t.title).unwrap(),
        json!({"key": "sekret", "n": 3, "on": true})
    );
    assert!(matches!(
        rt.update_settings("nope", BTreeMap::new()).await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn logs_are_kept_newest_last_and_capped() {
    let rt = rt(&[]);
    rt.load(inline(
        "t.logs",
        &[],
        &["getTrack", "getAlbum"],
        r#"export function getTrack() {
             host.log("debug", "one");
             host.log("info", "two", { n: 2 });
             host.log("warn", "three");
             host.log("error", "four");
             return null;
           }
           export function getAlbum() { for (let i = 0; i < 600; i++) host.log("info", "line " + i); return null; }"#,
    ))
    .await
    .unwrap();
    assert_eq!(rt.get_track("t.logs", "x").await.unwrap(), None);
    let l = rt.recent_logs("t.logs", 3);
    assert_eq!(
        l.iter().map(|x| x.message.as_str()).collect::<Vec<_>>(),
        ["two", "three", "four"]
    );
    assert_eq!(l[0].level, "info");
    assert_eq!(l[0].data, Some(json!({"n": 2})));
    assert_eq!(l[0].plugin_id, "t.logs");
    assert!(l[0].at > 0);
    assert_eq!(rt.recent_logs("t.logs", 100).len(), 4);
    rt.get_album("t.logs", "x").await.unwrap();
    let all = rt.recent_logs("t.logs", 10_000);
    assert_eq!(all.len(), 500);
    assert_eq!(all.last().unwrap().message, "line 599");
    assert!(rt.recent_logs("unknown", 5).is_empty());
}
