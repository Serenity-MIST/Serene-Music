//! Sandbox rules, limits and error handling (no network needed except wiremock).
mod common;
use common::*;

use serde_json::json;
use serene_plugin_host::{HostConfig, QuickJsRuntime};
use serene_types::traits::PluginRuntime;
use serene_types::*;
use std::sync::Arc;
use std::time::{Duration, Instant};
use wiremock::MockServer;

#[tokio::test]
async fn probe_blocks_unlisted_domains_and_http() {
    let server = MockServer::start().await;
    let rt = rt(&[("api.deezer.com", &server.uri())]);
    rt.load(real_bundle("runner/fixtures/sandbox-probe"))
        .await
        .unwrap();
    let out = rt
        .call_raw(
            "test.sandbox-probe",
            "search",
            vec![json!({"types": ["track"]})],
        )
        .await
        .unwrap();
    let probe = &out["probe"];
    assert_eq!(probe["https://example.com/"], "blocked_domain");
    assert_eq!(
        probe["http://api.deezer.com/track/3135556"],
        "blocked_domain"
    );
    assert_eq!(
        probe["https://api.deezer.com.evil.example/"],
        "blocked_domain"
    );
    assert!(
        server.received_requests().await.unwrap().is_empty(),
        "nothing may reach the network"
    );
    // Typed call works too and the extra `probe` field is simply ignored.
    let typed = rt
        .search("test.sandbox-probe", &text_query("x"))
        .await
        .unwrap();
    assert!(typed.tracks.is_empty());
}

#[tokio::test]
async fn probe_sees_only_standard_globals() {
    let rt = rt(&[]);
    let mut b = real_bundle("runner/fixtures/sandbox-probe");
    b.settings
        .insert("lang".into(), SettingValue::Text("en".into()));
    rt.load(b).await.unwrap();
    let out = rt
        .call_raw("test.sandbox-probe", "getTrack", vec![json!("x")])
        .await
        .unwrap();
    let g = &out["globals"];
    for n in [
        "fetch",
        "require",
        "process",
        "setTimeout",
        "URL",
        "Buffer",
        "XMLHttpRequest",
    ] {
        assert_eq!(g[n], "undefined", "{n} must not exist");
    }
    assert_eq!(g["host"], "object");
    assert_eq!(g["JSON"], "object");
    assert_eq!(g["Promise"], "function");
    assert_eq!(out["settings"]["lang"], "en");
    assert_eq!(out["env"]["country"], "ZA");
    assert_eq!(out["env"]["platform"], "cli");
}

#[tokio::test]
async fn global_names_have_no_io() {
    let rt = rt(&[]);
    rt.load(inline(
        "t.globals",
        &[],
        &["getTrack"],
        r#"export function getTrack() {
             const names = Object.getOwnPropertyNames(globalThis);
             return { id: "g", title: names.join(","), artists: [], hostKeys: Object.keys(host).sort(), hasAuth: "auth" in host };
           }"#,
    ))
    .await
    .unwrap();
    let out = rt
        .call_raw("t.globals", "getTrack", vec![json!("x")])
        .await
        .unwrap();
    let names: Vec<&str> = out["title"].as_str().unwrap().split(',').collect();
    for bad in [
        "fetch",
        "require",
        "process",
        "setTimeout",
        "setInterval",
        "setImmediate",
        "console",
        "std",
        "os",
        "XMLHttpRequest",
        "WebSocket",
        "Buffer",
        "URL",
        "WebAssembly",
        "readFile",
        "print",
        "scriptArgs",
        "module",
        "exports",
        "import",
        "Deno",
        "Bun",
        "navigator",
        "window",
        "document",
    ] {
        assert!(!names.contains(&bad), "global {bad} exists: {names:?}");
    }
    assert_eq!(out["hasAuth"], false);
    assert_eq!(
        out["hostKeys"],
        json!(["cache", "env", "fetch", "log", "settings", "util"])
    );
}

#[tokio::test]
async fn imports_limited_to_bundle() {
    let rt = rt(&[]);
    let mut b = inline(
        "t.imports",
        &[],
        &["getTrack"],
        r#"import { twice } from "./lib/util.js";
           export function getTrack(x) { return { id: "i", title: String(twice(21)), artists: [] }; }"#,
    );
    b.modules.insert(
        "lib/util.js".into(),
        "import { k } from '../k.js'; export const twice = (n) => n * k;".into(),
    );
    b.modules
        .insert("k.js".into(), "export const k = 2;".into());
    rt.load(b).await.unwrap();
    let t = rt.get_track("t.imports", "x").await.unwrap().unwrap();
    assert_eq!(t.title, "42");

    for spec in [
        "./missing.js",
        "fs",
        "node:fs",
        "https://evil.example/x.js",
        "/etc/passwd",
        "../../outside.js",
    ] {
        let code = format!(r#"import "{spec}"; export function getTrack() {{ return null; }}"#);
        let err = rt
            .load(inline("t.imports2", &[], &["getTrack"], &code))
            .await
            .unwrap_err();
        assert_eq!(
            plugin_err(err).1,
            PluginErrorCode::Script,
            "import of {spec} must fail"
        );
    }
}

#[tokio::test]
async fn slow_call_times_out_and_runtime_stays_usable() {
    let server = MockServer::start().await;
    let rt = rt(&[("api.deezer.com", &server.uri())]);
    rt.load(real_bundle("runner/fixtures/sandbox-probe"))
        .await
        .unwrap();
    rt.load(inline(
        "t.fast",
        &[],
        &["getTrack"],
        r#"export function getTrack(x) { return { id: x, title: "fast", artists: [] }; }"#,
    ))
    .await
    .unwrap();

    let start = Instant::now();
    let slow = {
        let rt = rt.clone();
        tokio::spawn(async move {
            rt.get_lyrics("test.sandbox-probe", &LyricsQuery::default())
                .await
        })
    };
    // Another plugin is not blocked while the first one hangs.
    tokio::time::sleep(Duration::from_millis(100)).await;
    let t = Instant::now();
    assert_eq!(
        rt.get_track("t.fast", "a").await.unwrap().unwrap().title,
        "fast"
    );
    assert!(t.elapsed() < Duration::from_millis(1500));

    let err = slow.await.unwrap().unwrap_err();
    assert_eq!(plugin_err(err).1, PluginErrorCode::Timeout);
    let took = start.elapsed();
    assert!(
        took >= Duration::from_millis(2900) && took < Duration::from_millis(6000),
        "{took:?}"
    );

    // The timed-out plugin answers again (its JS state is rebuilt).
    let out = rt
        .call_raw("test.sandbox-probe", "getTrack", vec![json!("x")])
        .await
        .unwrap();
    assert_eq!(out["id"], "probe");
}

#[tokio::test]
async fn cpu_loop_is_interrupted() {
    let rt = rt(&[]);
    rt.load(inline(
        "t.spin",
        &[],
        &["getTrack", "getAlbum"],
        r#"export function getTrack() { while (true) {} }
           export function getAlbum(id) { return { id, title: "ok", artists: [] }; }"#,
    ))
    .await
    .unwrap();
    let start = Instant::now();
    let err = rt.get_track("t.spin", "x").await.unwrap_err();
    assert_eq!(plugin_err(err).1, PluginErrorCode::Timeout);
    assert!(start.elapsed() < Duration::from_millis(6000));
    assert_eq!(rt.get_album("t.spin", "z").await.unwrap().unwrap().id, "z");
}

#[tokio::test]
async fn memory_and_stack_limits_are_errors_not_crashes() {
    let rt = rt_with(&[], |c| c.memory_limit_bytes = 16 * 1024 * 1024);
    rt.load(inline(
        "t.limits",
        &[],
        &["getTrack", "getAlbum", "getArtist"],
        r#"export function getTrack() { let s = "xxxxxxxx"; while (true) { s += s; } }
           export function getAlbum() { const f = () => f() + 1; return f(); }
           export function getArtist(id) { return { id, name: "alive" }; }"#,
    ))
    .await
    .unwrap();
    let e = rt.get_track("t.limits", "x").await.unwrap_err();
    assert_eq!(plugin_err(e).1, PluginErrorCode::Script);
    let e = rt.get_album("t.limits", "x").await.unwrap_err();
    assert_eq!(plugin_err(e).1, PluginErrorCode::Script);
    assert_eq!(
        rt.get_artist("t.limits", "q").await.unwrap().unwrap().name,
        "alive"
    );
}

#[tokio::test]
async fn unsupported_and_not_found() {
    let rt = rt(&[]);
    rt.load(real_bundle("plugins/lrclib")).await.unwrap();
    let e = rt
        .search("serene.lrclib", &text_query("x"))
        .await
        .unwrap_err();
    assert_eq!(plugin_err(e).1, PluginErrorCode::Unsupported);
    let e = rt
        .call_raw("serene.lrclib", "notAThing", vec![])
        .await
        .unwrap_err();
    assert_eq!(plugin_err(e).1, PluginErrorCode::Unsupported);
    assert!(matches!(
        rt.get_track("ghost", "1").await,
        Err(SereneError::NotFound(_))
    ));
    assert!(matches!(
        rt.search("ghost", &text_query("x")).await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn result_conversion_and_error_codes() {
    let rt = rt(&[]);
    rt.load(inline(
        "t.conv",
        &[],
        &["search", "getTrack", "getAlbum", "getArtist", "getPlaylist", "resolveStream", "newReleases", "importPlaylist"],
        r#"
        export function search(q) { if (q.text === "undef") return undefined; if (q.text === "bad") return { tracks: "nope" }; return { tracks: [{ id: "1", title: "T", artists: [{ name: "A" }] }], extra: 1 }; }
        export function getTrack(id) {
          if (id === "null") return null;
          if (id === "undef") return undefined;
          if (id === "bad") return { foo: 1 };
          if (id === "cyc") { const o = { id: "1", title: "t", artists: [] }; o.self = o; return o; }
          if (id === "auth") throw { code: "auth", message: "need key" };
          if (id === "rate") throw Object.assign(new Error("slow down"), { code: "rate_limited" });
          if (id === "nf") throw { code: "not_found" };
          if (id === "weird") throw { code: "something_else", message: "w" };
          if (id === "plain") throw new Error("boom");
          if (id === "str") throw "just a string";
          return { id, title: "ok", artists: [] };
        }
        export async function getAlbum(id) { await Promise.resolve(); throw Object.assign(new Error("later"), { code: "network" }); }
        export function getArtist() { return { id: "a", name: "N" }; }
        export function getPlaylist() { return { id: "p", title: "P", trackCount: 2 }; }
        export function resolveStream() { return { url: "https://x/y.mp3", format: "mp3" }; }
        export function newReleases() { return []; }
        export function importPlaylist() { return null; }
        "#,
    ))
    .await
    .unwrap();
    let c = |id: &str| {
        let rt = rt.clone();
        let id = id.to_string();
        async move { rt.get_track("t.conv", &id).await }
    };
    assert_eq!(c("null").await.unwrap(), None);
    assert_eq!(c("undef").await.unwrap(), None);
    assert_eq!(c("fine").await.unwrap().unwrap().title, "ok");
    assert_eq!(
        plugin_err(c("bad").await.unwrap_err()).1,
        PluginErrorCode::BadResponse
    );
    assert_eq!(
        plugin_err(c("cyc").await.unwrap_err()).1,
        PluginErrorCode::BadResponse
    );
    let (pid, code, msg) = plugin_err(c("auth").await.unwrap_err());
    assert_eq!(
        (pid.as_str(), code, msg.as_str()),
        ("t.conv", PluginErrorCode::Auth, "need key")
    );
    assert_eq!(
        plugin_err(c("rate").await.unwrap_err()).1,
        PluginErrorCode::RateLimited
    );
    assert_eq!(
        plugin_err(c("nf").await.unwrap_err()).1,
        PluginErrorCode::NotFound
    );
    assert_eq!(
        plugin_err(c("weird").await.unwrap_err()).1,
        PluginErrorCode::Script
    );
    let (_, code, msg) = plugin_err(c("plain").await.unwrap_err());
    assert_eq!((code, msg.as_str()), (PluginErrorCode::Script, "boom"));
    let (_, code, msg) = plugin_err(c("str").await.unwrap_err());
    assert_eq!(
        (code, msg.as_str()),
        (PluginErrorCode::Script, "just a string")
    );
    assert_eq!(
        plugin_err(rt.get_album("t.conv", "1").await.unwrap_err()).1,
        PluginErrorCode::Network
    );

    let r = rt.search("t.conv", &text_query("x")).await.unwrap();
    assert_eq!(r.tracks[0].artists[0].name, "A");
    assert_eq!(
        rt.search("t.conv", &text_query("undef")).await.unwrap(),
        ProviderSearchResults::default()
    );
    assert_eq!(
        plugin_err(rt.search("t.conv", &text_query("bad")).await.unwrap_err()).1,
        PluginErrorCode::BadResponse
    );
    assert_eq!(
        rt.get_artist("t.conv", "a").await.unwrap().unwrap().name,
        "N"
    );
    assert_eq!(
        rt.get_playlist("t.conv", "p")
            .await
            .unwrap()
            .unwrap()
            .track_count,
        Some(2)
    );
    let s = rt
        .resolve_stream(
            "t.conv",
            &StreamRequest {
                id: "1".into(),
                quality: StreamQuality::High,
            },
        )
        .await
        .unwrap()
        .unwrap();
    assert_eq!(s.url, "https://x/y.mp3");
    assert!(
        rt.new_releases(
            "t.conv",
            &NewReleasesQuery {
                since: "2026-01-01".into(),
                ..Default::default()
            }
        )
        .await
        .unwrap()
        .is_empty()
    );
    assert_eq!(
        plugin_err(rt.import_playlist("t.conv", "https://x").await.unwrap_err()).1,
        PluginErrorCode::BadResponse
    );
}

#[tokio::test]
async fn load_failures_reload_and_unload() {
    let rt = rt(&[]);
    // Syntax error.
    let e = rt
        .load(inline(
            "t.life",
            &[],
            &["getTrack"],
            "export function getTrack( {",
        ))
        .await
        .unwrap_err();
    assert_eq!(plugin_err(e).1, PluginErrorCode::Script);
    // Throws while evaluating.
    let e = rt
        .load(inline(
            "t.life",
            &[],
            &["getTrack"],
            "throw new Error('top-level boom');",
        ))
        .await
        .unwrap_err();
    let (_, code, msg) = plugin_err(e);
    assert_eq!(code, PluginErrorCode::Script);
    assert!(msg.contains("top-level boom"), "{msg}");
    // Manifest provides something the module doesn't export.
    let e = rt
        .load(inline(
            "t.life",
            &[],
            &["getTrack", "getAlbum"],
            "export function getTrack() { return null; }",
        ))
        .await
        .unwrap_err();
    assert_eq!(plugin_err(e).1, PluginErrorCode::Script);
    // Unsupported SDK.
    let mut b = inline(
        "t.life",
        &[],
        &["getTrack"],
        "export function getTrack() { return null; }",
    );
    b.manifest.sdk = PLUGIN_SDK_VERSION + 1;
    assert!(matches!(
        rt.load(b).await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(rt.loaded().is_empty());

    // Load, reload (replaces), unload.
    let v = |n: &str| {
        inline(
            "t.life",
            &[],
            &["getTrack"],
            &format!(
                r#"export function getTrack(id) {{ return {{ id, title: "{n}", artists: [] }}; }}"#
            ),
        )
    };
    rt.load(v("one")).await.unwrap();
    assert_eq!(
        rt.get_track("t.life", "x").await.unwrap().unwrap().title,
        "one"
    );
    rt.load(v("two")).await.unwrap();
    assert_eq!(rt.loaded().len(), 1);
    assert_eq!(
        rt.get_track("t.life", "x").await.unwrap().unwrap().title,
        "two"
    );
    // A failed reload keeps the working instance.
    assert!(
        rt.load(inline("t.life", &[], &["getTrack"], "syntax error here"))
            .await
            .is_err()
    );
    assert_eq!(
        rt.get_track("t.life", "x").await.unwrap().unwrap().title,
        "two"
    );
    rt.unload("t.life").await.unwrap();
    rt.unload("t.life").await.unwrap();
    assert!(rt.loaded().is_empty());
    assert!(matches!(
        rt.get_track("t.life", "x").await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn real_plugins_all_load() {
    let rt = rt(&[]);
    for d in [
        "deezer",
        "itunes",
        "lrclib",
        "musicbrainz",
        "spotify-import",
        "youtube-import",
    ] {
        let b = real_bundle(&format!("plugins/{d}"));
        let id = b.manifest.id.clone();
        rt.load(b).await.unwrap_or_else(|e| panic!("{d}: {e}"));
        assert!(rt.loaded().iter().any(|m| m.id == id));
    }
    assert_eq!(rt.loaded().len(), 6);
}

#[tokio::test]
async fn concurrent_calls_to_one_plugin_all_answer() {
    let rt = rt(&[]);
    rt.load(inline(
        "t.conc",
        &[],
        &["getTrack"],
        r#"export async function getTrack(id) { await Promise.resolve(); return { id, title: id, artists: [] }; }"#,
    ))
    .await
    .unwrap();
    let futs: Vec<_> = (0..20)
        .map(|i| {
            let rt = rt.clone();
            tokio::spawn(async move {
                rt.get_track("t.conc", &i.to_string())
                    .await
                    .unwrap()
                    .unwrap()
                    .id
            })
        })
        .collect();
    for (i, f) in futs.into_iter().enumerate() {
        assert_eq!(f.await.unwrap(), i.to_string());
    }
}

const WAITER: &str = r#"
    const ran = [];
    export async function search(q) {
      ran.push(q.text);
      if (q.text === "slow") { try { await host.fetch("https://slow.example.test/"); } catch (e) {} }
      return { tracks: [{ id: ran.join(","), title: q.text, artists: [] }] };
    }
    export async function resolveStream(r) { ran.push("stream"); return { url: "https://x.example.test/a", format: "m4a" }; }"#;

async fn waiter(
    delay: Duration,
    tweak: impl FnOnce(&mut HostConfig),
) -> (Arc<QuickJsRuntime>, wiremock::MockServer) {
    let server = wiremock::MockServer::start().await;
    wiremock::Mock::given(wiremock::matchers::any())
        .respond_with(wiremock::ResponseTemplate::new(200).set_delay(delay))
        .mount(&server)
        .await;
    let rt = rt_with(&[("slow.example.test", &server.uri())], tweak);
    rt.load(inline(
        "t.wait",
        &["slow.example.test"],
        &["search", "resolveStream"],
        WAITER,
    ))
    .await
    .unwrap();
    (rt, server)
}

fn ask(
    rt: &Arc<QuickJsRuntime>,
    f: &'static str,
    text: &'static str,
) -> tokio::task::JoinHandle<Result<serde_json::Value>> {
    let rt = rt.clone();
    tokio::spawn(async move { rt.call_raw("t.wait", f, vec![json!({"text": text})]).await })
}

#[tokio::test]
async fn a_stream_goes_first_and_calls_nobody_waits_for_are_skipped() {
    let (rt, _server) = waiter(Duration::from_millis(400), |_| {}).await;
    let slow = ask(&rt, "search", "slow");
    tokio::time::sleep(Duration::from_millis(100)).await;
    let left = ask(&rt, "search", "left");
    let last = ask(&rt, "search", "last");
    tokio::time::sleep(Duration::from_millis(50)).await;
    let stream = ask(&rt, "resolveStream", "");
    tokio::time::sleep(Duration::from_millis(50)).await;
    left.abort();
    slow.await.unwrap().unwrap();
    stream.await.unwrap().unwrap();
    let out = last.await.unwrap().unwrap();
    assert_eq!(out["tracks"][0]["id"], "slow,stream,last");
}

#[tokio::test]
async fn waiting_for_a_turn_has_its_own_limit() {
    let (rt, _server) = waiter(Duration::from_millis(600), |c| {
        c.max_queue_wait = Duration::from_millis(100)
    })
    .await;
    let slow = ask(&rt, "search", "slow");
    tokio::time::sleep(Duration::from_millis(100)).await;
    let err = ask(&rt, "search", "b").await.unwrap().unwrap_err();
    let (_, code, message) = plugin_err(err);
    assert_eq!(code, PluginErrorCode::Timeout);
    assert!(message.contains("turn"), "{message}");
    slow.await.unwrap().unwrap();
}

#[tokio::test]
async fn a_search_nobody_waits_for_is_cut_short_when_a_song_waits() {
    let (rt, _server) = waiter(Duration::from_secs(5), |_| {}).await;
    let slow = ask(&rt, "search", "slow");
    tokio::time::sleep(Duration::from_millis(100)).await;
    slow.abort();
    let started = std::time::Instant::now();
    ask(&rt, "resolveStream", "").await.unwrap().unwrap();
    assert!(started.elapsed() < Duration::from_secs(2), "{started:?}");
    // The plugin kept what it remembers.
    let out = ask(&rt, "search", "last").await.unwrap().unwrap();
    assert_eq!(out["tracks"][0]["id"], "slow,stream,last");
}
