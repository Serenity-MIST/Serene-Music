//! The network warm-up: it opens a pooled connection on the same client
//! `host.fetch` uses, and a failure of it is harmless.
mod common;
use common::*;

use serde_json::json;
use serene_plugin_host::{HostConfig, warm_up_with};
use serene_types::traits::PluginRuntime;
use std::sync::Arc;
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

/// A tiny keep-alive HTTP/1.1 server that counts connections and records the
/// request line of every request.
struct Local {
    addr: String,
    connections: Arc<AtomicUsize>,
    requests: Arc<Mutex<Vec<String>>>,
}

async fn local_server() -> Local {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = format!("http://{}", listener.local_addr().unwrap());
    let connections = Arc::new(AtomicUsize::new(0));
    let requests = Arc::new(Mutex::new(Vec::new()));
    let (c, r) = (connections.clone(), requests.clone());
    tokio::spawn(async move {
        loop {
            let Ok((mut sock, _)) = listener.accept().await else {
                return;
            };
            c.fetch_add(1, Ordering::SeqCst);
            let r = r.clone();
            tokio::spawn(async move {
                let mut buf = Vec::new();
                let mut chunk = [0u8; 2048];
                loop {
                    let Ok(n) = sock.read(&mut chunk).await else {
                        return;
                    };
                    if n == 0 {
                        return;
                    }
                    buf.extend_from_slice(&chunk[..n]);
                    while let Some(end) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                        let head = String::from_utf8_lossy(&buf[..end]).to_string();
                        buf.drain(..end + 4);
                        let line = head.lines().next().unwrap_or("").to_string();
                        let head_only = line.starts_with("HEAD");
                        r.lock().unwrap().push(line);
                        let reply: &[u8] = if head_only {
                            b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"
                        } else {
                            b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nhi"
                        };
                        if sock.write_all(reply).await.is_err() {
                            return;
                        }
                    }
                }
            });
        }
    });
    Local {
        addr,
        connections,
        requests,
    }
}

fn config_for(host: &str, base: &str) -> HostConfig {
    let mut cfg = HostConfig::default();
    cfg.host_overrides.insert(host.into(), base.into());
    cfg
}

/// The warm-up's connection is the one the plugin's first `host.fetch` uses:
/// one connection in all, a HEAD then a GET on it.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn the_first_fetch_reuses_the_warm_connection() {
    let server = local_server().await;
    let rt = rt(&[("warm.example.test", &server.addr)]);
    let bundle = inline("t.warm", &["warm.example.test"], &["getTrack"], FETCHER);
    let manifest = bundle.manifest.clone();
    rt.load(bundle).await.unwrap();

    let report = warm_up_with(&manifest, &config_for("warm.example.test", &server.addr))
        .await
        .expect("a host to warm");
    assert!(report.ok, "{report:?}");
    assert_eq!(report.host, "warm.example.test");
    assert_eq!(report.status, Some(200));
    assert_eq!(server.connections.load(Ordering::SeqCst), 1);

    let out = rt
        .call_raw(
            "t.warm",
            "getTrack",
            vec![json!("https://warm.example.test/first")],
        )
        .await
        .unwrap();
    assert_eq!(out["title"], "hi", "{out}");
    assert_eq!(
        server.connections.load(Ordering::SeqCst),
        1,
        "the fetch opened a second connection instead of reusing the warm one"
    );
    let seen = server.requests.lock().unwrap().clone();
    assert_eq!(seen.len(), 2, "{seen:?}");
    assert!(seen[0].starts_with("HEAD / "), "{seen:?}");
    assert!(seen[1].starts_with("GET /first "), "{seen:?}");
}

/// A warm-up that cannot connect gives a report, not an error or a panic,
/// and the plugin still works afterwards.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_failed_warm_up_is_harmless() {
    let bundle = inline("t.cold", &["cold.example.test"], &["getTrack"], FETCHER);
    let manifest = bundle.manifest.clone();
    // Nothing listens on port 1.
    let dead = config_for("cold.example.test", "http://127.0.0.1:1");
    let report = warm_up_with(&manifest, &dead).await.expect("a host to warm");
    assert!(!report.ok);
    assert_eq!(report.status, None);
    assert!(report.error.is_some());
    assert!(report.ms < 5_000);

    // The runtime is untouched: a call after the failed warm-up works.
    let server = local_server().await;
    let rt = rt(&[("cold.example.test", &server.addr)]);
    rt.load(bundle).await.unwrap();
    let out = rt
        .call_raw(
            "t.cold",
            "getTrack",
            vec![json!("https://cold.example.test/x")],
        )
        .await
        .unwrap();
    assert_eq!(out["title"], "hi", "{out}");
}

/// Only a plain host can be warmed: a wildcard-only manifest has none.
#[tokio::test]
async fn a_wildcard_only_manifest_has_nothing_to_warm() {
    let wild = inline("t.wild", &["*.dzcdn.net"], &["getTrack"], FETCHER).manifest;
    assert!(
        warm_up_with(&wild, &HostConfig::default())
            .await
            .is_none()
    );
    // The first plain host wins, wherever it sits in the list.
    let mixed = inline(
        "t.mixed",
        &["*.cdn.test", "first.example.test", "second.example.test"],
        &["getTrack"],
        FETCHER,
    )
    .manifest;
    let server = local_server().await;
    let report = warm_up_with(&mixed, &config_for("first.example.test", &server.addr))
        .await
        .unwrap();
    assert_eq!(report.host, "first.example.test");
    assert!(report.ok);
}
