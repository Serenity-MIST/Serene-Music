//! `host.fetch` rules against wiremock (original URLs are checked, then rewritten
//! to the mock through `HostConfig::host_overrides`).
mod common;
use common::*;

use serde_json::json;
use serene_types::traits::PluginRuntime;
use std::time::{Duration, Instant};
use wiremock::matchers::{method, path};
use wiremock::{Mock, MockServer, ResponseTemplate};

#[tokio::test]
async fn redirects_are_rechecked() {
    let server = MockServer::start().await;
    let loc = |to: &str| ResponseTemplate::new(302).insert_header("location", to);
    Mock::given(path("/to-evil"))
        .respond_with(loc("https://evil.example/steal"))
        .mount(&server)
        .await;
    Mock::given(path("/to-self"))
        .respond_with(loc("https://lrclib.net/final"))
        .mount(&server)
        .await;
    Mock::given(path("/to-http"))
        .respond_with(loc("http://lrclib.net/final"))
        .mount(&server)
        .await;
    Mock::given(path("/loop"))
        .respond_with(loc("https://lrclib.net/loop"))
        .mount(&server)
        .await;
    Mock::given(path("/final"))
        .respond_with(ResponseTemplate::new(200).set_body_string("done"))
        .mount(&server)
        .await;

    let rt = rt(&[("lrclib.net", &server.uri())]);
    rt.load(inline("t.redir", &["lrclib.net"], &["getTrack"], FETCHER))
        .await
        .unwrap();
    let get = |p: &'static str| {
        let rt = rt.clone();
        async move {
            rt.call_raw(
                "t.redir",
                "getTrack",
                vec![json!(format!("https://lrclib.net{p}"))],
            )
            .await
            .unwrap()
        }
    };
    let evil = get("/to-evil").await;
    assert_eq!(evil["code"], "blocked_domain", "{evil}");
    assert_eq!(evil["name"], "HostError");
    assert_eq!(get("/to-http").await["code"], "blocked_domain");
    let ok = get("/to-self").await;
    assert_eq!(ok["title"], "done");
    assert_eq!(ok["url"], "https://lrclib.net/final");
    assert_eq!(get("/loop").await["code"], "network");
}

#[tokio::test]
async fn wildcard_domain_rules() {
    let server = MockServer::start().await;
    Mock::given(path("/x"))
        .respond_with(ResponseTemplate::new(200).set_body_string("cdn"))
        .mount(&server)
        .await;
    let rt = rt(&[
        ("cdn1.dzcdn.net", &server.uri()),
        ("dzcdn.net", &server.uri()),
    ]);
    rt.load(inline("t.wild", &["*.dzcdn.net"], &["getTrack"], FETCHER))
        .await
        .unwrap();
    let call = |u: &str| {
        let rt = rt.clone();
        let u = u.to_string();
        async move {
            rt.call_raw("t.wild", "getTrack", vec![json!(u)])
                .await
                .unwrap()
        }
    };
    assert_eq!(call("https://cdn1.dzcdn.net/x").await["title"], "cdn");
    assert_eq!(call("https://dzcdn.net/x").await["code"], "blocked_domain");
    assert_eq!(
        call("https://evildzcdn.net/x").await["code"],
        "blocked_domain"
    );
    assert_eq!(
        call("http://cdn1.dzcdn.net/x").await["code"],
        "blocked_domain"
    );
    assert_eq!(call("not a url").await["code"], "bad_request");
    assert_eq!(server.received_requests().await.unwrap().len(), 1);
}

#[tokio::test]
async fn retries_429_honouring_retry_after() {
    let server = MockServer::start().await;
    Mock::given(path("/a"))
        .respond_with(ResponseTemplate::new(429).insert_header("retry-after", "1"))
        .up_to_n_times(1)
        .with_priority(1)
        .mount(&server)
        .await;
    Mock::given(path("/a"))
        .respond_with(ResponseTemplate::new(200).set_body_string("ok"))
        .with_priority(5)
        .mount(&server)
        .await;
    let rt = rt(&[("lrclib.net", &server.uri())]);
    rt.load(inline("t.retry", &["lrclib.net"], &["getTrack"], FETCHER))
        .await
        .unwrap();
    let start = Instant::now();
    let out = rt
        .call_raw("t.retry", "getTrack", vec![json!("https://lrclib.net/a")])
        .await
        .unwrap();
    assert_eq!(out["status"], 200);
    assert_eq!(out["title"], "ok");
    assert!(
        start.elapsed() >= Duration::from_millis(950),
        "must wait Retry-After: {:?}",
        start.elapsed()
    );
    assert_eq!(server.received_requests().await.unwrap().len(), 2);
}

#[tokio::test]
async fn retry_gives_up_after_two_and_wait_is_capped() {
    let server = MockServer::start().await;
    Mock::given(path("/busy"))
        .respond_with(ResponseTemplate::new(503).insert_header("retry-after", "120"))
        .mount(&server)
        .await;
    let rt = rt_with(&[("lrclib.net", &server.uri())], |c| {
        c.max_retry_wait = Duration::from_millis(200)
    });
    rt.load(inline("t.busy", &["lrclib.net"], &["getTrack"], FETCHER))
        .await
        .unwrap();
    let start = Instant::now();
    let out = rt
        .call_raw("t.busy", "getTrack", vec![json!("https://lrclib.net/busy")])
        .await
        .unwrap();
    // Never rejects for an HTTP status: the plugin sees the 503.
    assert_eq!(out["status"], 503);
    assert_eq!(out["ok"], false);
    assert_eq!(
        server.received_requests().await.unwrap().len(),
        3,
        "1 try + 2 retries"
    );
    let took = start.elapsed();
    assert!(
        took >= Duration::from_millis(390) && took < Duration::from_millis(2500),
        "{took:?}"
    );
}

#[tokio::test]
async fn response_shape_and_request_options() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/echo"))
        .respond_with(
            ResponseTemplate::new(201)
                .insert_header("X-Thing", "Yes")
                .set_body_json(json!({"a": 1})),
        )
        .mount(&server)
        .await;
    let rt = rt(&[("lrclib.net", &server.uri())]);
    rt.load(inline(
        "t.shape",
        &["lrclib.net"],
        &["getTrack"],
        r#"export async function getTrack(u) {
             const r = await host.fetch(u, { method: "POST", body: JSON.stringify({q: 1}), headers: { "X-Custom": "v", "User-Agent": "Mine/1" } });
             return { id: "s", title: "t", artists: [], status: r.status, ok: r.ok, xthing: r.headers["x-thing"], json: r.json() };
           }"#,
    ))
    .await
    .unwrap();
    let out = rt
        .call_raw(
            "t.shape",
            "getTrack",
            vec![json!("https://lrclib.net/echo")],
        )
        .await
        .unwrap();
    assert_eq!(out["status"], 201);
    assert_eq!(out["ok"], true);
    assert_eq!(out["xthing"], "Yes");
    assert_eq!(out["json"], json!({"a": 1}));
    let req = &server.received_requests().await.unwrap()[0];
    assert_eq!(
        req.headers.get("user-agent").unwrap().to_str().unwrap(),
        "Mine/1"
    );
    assert_eq!(req.headers.get("x-custom").unwrap().to_str().unwrap(), "v");
    assert_eq!(String::from_utf8_lossy(&req.body), r#"{"q":1}"#);
}

#[tokio::test]
async fn default_user_agent_is_set() {
    let server = MockServer::start().await;
    Mock::given(path("/ua"))
        .respond_with(ResponseTemplate::new(200))
        .mount(&server)
        .await;
    let rt = rt(&[("lrclib.net", &server.uri())]);
    rt.load(inline("t.ua", &["lrclib.net"], &["getTrack"], FETCHER))
        .await
        .unwrap();
    rt.call_raw("t.ua", "getTrack", vec![json!("https://lrclib.net/ua")])
        .await
        .unwrap();
    let req = &server.received_requests().await.unwrap()[0];
    assert!(
        req.headers
            .get("user-agent")
            .unwrap()
            .to_str()
            .unwrap()
            .starts_with("SereneMusic")
    );
}

#[tokio::test]
async fn fetch_timeout_and_network_errors() {
    let server = MockServer::start().await;
    Mock::given(path("/slow"))
        .respond_with(ResponseTemplate::new(200).set_delay(Duration::from_secs(2)))
        .mount(&server)
        .await;
    let rt = rt(&[
        ("lrclib.net", &server.uri()),
        ("api.deezer.com", "http://127.0.0.1:1"),
    ]);
    rt.load(inline(
        "t.errs",
        &["lrclib.net", "api.deezer.com"],
        &["getTrack"],
        FETCHER,
    ))
    .await
    .unwrap();
    let t = rt
        .call_raw(
            "t.errs",
            "getTrack",
            vec![json!("https://lrclib.net/slow"), json!({"timeoutMs": 200})],
        )
        .await
        .unwrap();
    assert_eq!(t["code"], "timeout", "{t}");
    let n = rt
        .call_raw(
            "t.errs",
            "getTrack",
            vec![json!("https://api.deezer.com/x")],
        )
        .await
        .unwrap();
    assert_eq!(n["code"], "network", "{n}");
}

#[tokio::test]
async fn rate_limit_makes_requests_wait() {
    let server = MockServer::start().await;
    Mock::given(path("/r"))
        .respond_with(ResponseTemplate::new(200).set_body_string("x"))
        .mount(&server)
        .await;
    let rt = rt(&[("lrclib.net", &server.uri())]);
    let code = r#"export async function getTrack() {
                    for (let i = 0; i < 4; i++) await host.fetch("https://lrclib.net/r");
                    return { id: "r", title: "r", artists: [] };
                  }"#;
    rt.load(inline_with(
        "t.rate",
        &["lrclib.net"],
        &["getTrack"],
        code,
        json!({"requests": 2, "perSeconds": 1}),
        10000,
    ))
    .await
    .unwrap();
    let start = Instant::now();
    rt.get_track("t.rate", "x").await.unwrap();
    let took = start.elapsed();
    assert!(
        took >= Duration::from_millis(950),
        "4 requests at 2/s must take >= 1 s, took {took:?}"
    );
    assert!(took < Duration::from_millis(3500), "{took:?}");
    assert_eq!(server.received_requests().await.unwrap().len(), 4);

    // The allowance is per plugin id, so reloading does not reset it.
    let one = r#"export async function getTrack() { await host.fetch("https://lrclib.net/r"); return { id: "r", title: "r", artists: [] }; }"#;
    rt.load(inline_with(
        "t.rate",
        &["lrclib.net"],
        &["getTrack"],
        one,
        json!({"requests": 2, "perSeconds": 1}),
        10000,
    ))
    .await
    .unwrap();
    let s2 = Instant::now();
    let (a, b, c) = tokio::join!(
        rt.get_track("t.rate", "1"),
        rt.get_track("t.rate", "2"),
        rt.get_track("t.rate", "3")
    );
    a.unwrap();
    b.unwrap();
    c.unwrap();
    // 4 earlier requests are still inside (or just left) the 1 s window: at least one of these waited.
    assert!(
        s2.elapsed() >= Duration::from_millis(100),
        "{:?}",
        s2.elapsed()
    );
}
