mod common;

use common::*;
use serene_types::traits::{DeviceStore, Downloads, LibraryStore, PluginStore};
use serene_types::*;
use wiremock::matchers::{method, path};
use wiremock::{Mock, ResponseTemplate};

const REFUSED: &str = "couldn't download (the source refused)";

async fn refuse(env: &Env, id: &str, status: u16, times: Option<u64>) {
    let mut m = Mock::given(method("GET"))
        .and(path(format!("/audio/{id}")))
        .respond_with(ResponseTemplate::new(status));
    if let Some(n) = times {
        m = m.up_to_n_times(n);
    }
    m.mount(&env.server).await;
}

fn webm_bytes() -> Vec<u8> {
    let mut b = vec![0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81];
    b.extend(pattern(400));
    b
}

#[tokio::test]
async fn a_403_drops_the_cached_link_gets_a_fresh_one_and_succeeds() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    env.mgr.set_plugin_store(env.store.clone());
    let key = format!("stream:ref-{T01}:normal");
    env.store
        .cache_set("test.source", &key, &serde_json::json!("old-link"), 600)
        .await
        .unwrap();
    // First answer 403 (expired link), then the audio.
    refuse(&env, T01, 403, Some(1)).await;
    env.serve(T01, mp3_bytes(40)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    assert_eq!(requests_for(&env, T01).await, 2);
    assert!(
        env.store
            .cache_get("test.source", &key)
            .await
            .unwrap()
            .is_none()
    );
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.attempts, 1, "the 403 counted as an attempt");
}

#[tokio::test]
async fn three_403s_fail_the_song_and_nothing_retries_it() {
    for status in [403, 410] {
        let env = Env::new(Some(StreamFormat::Mp3)).await;
        let mut events = env.mgr.events();
        refuse(&env, T01, status, None).await;
        env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
        // One queue run does all three attempts.
        env.mgr.process_queue().await.unwrap();
        let d = env
            .dev()
            .download(&SereneId::from(T01))
            .await
            .unwrap()
            .unwrap();
        assert_eq!(d.status, DownloadStatus::Failed);
        assert_eq!(d.attempts, 3);
        assert_eq!(d.last_error.as_deref(), Some(REFUSED));
        assert_eq!(requests_for(&env, T01).await, 3);
        let mut failed = false;
        while let Ok(Some(e)) = tokio::time::timeout(
            std::time::Duration::from_millis(50),
            futures::StreamExt::next(&mut events),
        )
        .await
        {
            failed |= matches!(e, DownloadEvent::Failed { .. });
        }
        assert!(failed, "a Failed event was sent");
        // Not by the queue, nor by a smart pass.
        env.mgr.process_queue().await.unwrap();
        env.rules(|r| {
            r.enabled = true;
            r.include_liked = true;
        })
        .await;
        env.mgr.run_smart_pass().await.unwrap();
        env.mgr.process_queue().await.unwrap();
        assert_eq!(requests_for(&env, T01).await, 3);
        assert_eq!(env.status(T01).await, Some(DownloadStatus::Failed));
    }
}

#[tokio::test]
async fn a_refused_cache_song_is_not_queued_again_by_a_listen_but_is_after_a_day() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    env.rules(|r| r.enabled = true).await;
    refuse(&env, T01, 403, None).await;
    let now = now_ms();
    let today = "2026-12-09";
    env.mgr
        .record_listen_at(
            &SereneId::from(T01),
            60_000,
            Some(200_000),
            false,
            now,
            today,
        )
        .await
        .unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Failed));
    let n = requests_for(&env, T01).await;
    env.mgr
        .record_listen_at(
            &SereneId::from(T01),
            60_000,
            Some(200_000),
            false,
            now + 1000,
            today,
        )
        .await
        .unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Failed));
    env.mgr.process_queue().await.unwrap();
    assert_eq!(requests_for(&env, T01).await, n);
    // A day later it may try again.
    env.mgr
        .record_listen_at(
            &SereneId::from(T01),
            60_000,
            Some(200_000),
            false,
            now + 25 * 3_600_000,
            today,
        )
        .await
        .unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Queued));
}

#[tokio::test]
async fn a_429_still_backs_off_without_counting_an_attempt() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T01}")))
        .respond_with(ResponseTemplate::new(429).insert_header("retry-after", "0"))
        .up_to_n_times(2)
        .mount(&env.server)
        .await;
    env.serve(T01, mp3_bytes(40)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.attempts, 0);
    assert_eq!(requests_for(&env, T01).await, 3);
}

#[tokio::test]
async fn a_webm_saved_under_an_m4a_header_gets_the_right_extension() {
    let env = Env::new(Some(StreamFormat::M4a)).await;
    env.serve(T01, webm_bytes()).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.status, DownloadStatus::Done);
    assert!(env.file_of(T01, "webm").is_file());
    assert!(!env.file_of(T01, "m4a").exists());
    assert_eq!(
        d.file_path.unwrap(),
        env.file_of(T01, "webm").to_string_lossy()
    );
    assert_eq!(d.format, Some(StreamFormat::Webm));
    // Untagged, bytes as served.
    assert_eq!(
        std::fs::read(env.file_of(T01, "webm")).unwrap(),
        webm_bytes()
    );
}

#[tokio::test]
async fn the_one_time_repair_renames_wrong_extensions_and_moves_the_lyrics() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    let wrong = env.file_of(T01, "m4a");
    std::fs::write(&wrong, webm_bytes()).unwrap();
    std::fs::write(env.file_of(T01, "lrc"), "[00:01.00]hi").unwrap();
    let right = env.file_of(T02, "mp3");
    std::fs::write(&right, mp3_bytes(5)).unwrap();
    for (id, p) in [(T01, &wrong), (T02, &right)] {
        env.dev()
            .upsert_download(&DownloadItem {
                status: DownloadStatus::Done,
                file_path: Some(p.to_string_lossy().to_string()),
                format: Some(StreamFormat::M4a),
                ..done_item(id)
            })
            .await
            .unwrap();
    }
    env.mgr.process_queue().await.unwrap();
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        d.file_path.unwrap(),
        env.file_of(T01, "webm").to_string_lossy()
    );
    assert!(env.file_of(T01, "webm").is_file());
    assert!(!wrong.exists());
    assert!(
        env.file_of(T01, "lrc").is_file(),
        "same base name: sidecar stays"
    );
    // A correct file is left alone.
    assert!(right.is_file());
    let d2 = env
        .dev()
        .download(&SereneId::from(T02))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d2.file_path.unwrap(), right.to_string_lossy());
    // Only once per run: a new wrong file is not touched by a second pass.
    let again = env.file_of(T03, "m4a");
    std::fs::write(&again, webm_bytes()).unwrap();
    env.dev()
        .upsert_download(&DownloadItem {
            status: DownloadStatus::Done,
            file_path: Some(again.to_string_lossy().to_string()),
            ..done_item(T03)
        })
        .await
        .unwrap();
    env.mgr.run_smart_pass().await.unwrap();
    assert!(again.is_file());
}

fn done_item(id: &str) -> DownloadItem {
    DownloadItem {
        track_id: SereneId::from(id),
        origin: DownloadOrigin::Manual,
        allow_mobile: false,
        smart_reason: None,
        status: DownloadStatus::Done,
        plugin_id: None,
        source_ref: None,
        file_path: None,
        format: None,
        bitrate_kbps: None,
        bytes_total: Some(400),
        bytes_done: 400,
        attempts: 0,
        last_error: None,
        requested_at: now_ms(),
        completed_at: Some(now_ms()),
        last_played_at: None,
    }
}

/// A tiny server: the first connection promises the whole file but hangs up
/// part-way; later ones honour `Range`.
async fn cut_off_server(body: Vec<u8>, cut: usize) -> std::net::SocketAddr {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        let mut n = 0;
        loop {
            let Ok((mut sock, _)) = listener.accept().await else {
                return;
            };
            let mut req = Vec::new();
            let mut buf = [0u8; 1024];
            while !req.windows(4).any(|w| w == b"\r\n\r\n") {
                match sock.read(&mut buf).await {
                    Ok(0) | Err(_) => break,
                    Ok(k) => req.extend(&buf[..k]),
                }
            }
            let text = String::from_utf8_lossy(&req).to_lowercase();
            let from = text
                .lines()
                .find_map(|l| l.strip_prefix("range: bytes="))
                .and_then(|r| r.split('-').next())
                .and_then(|r| r.trim().parse::<usize>().ok());
            let total = body.len();
            let head = match from {
                Some(f) => format!(
                    "HTTP/1.1 206 Partial Content\r\ncontent-type: audio/mpeg\r\ncontent-range: bytes {f}-{}/{total}\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
                    total - 1,
                    total - f
                ),
                None => format!(
                    "HTTP/1.1 200 OK\r\ncontent-type: audio/mpeg\r\ncontent-length: {total}\r\nconnection: close\r\n\r\n"
                ),
            };
            let _ = sock.write_all(head.as_bytes()).await;
            let start = from.unwrap_or(0);
            let end = if n == 0 { cut } else { total };
            let _ = sock.write_all(&body[start..end]).await;
            let _ = sock.flush().await;
            n += 1;
            drop(sock);
        }
    });
    addr
}

struct CutEnv {
    store: std::sync::Arc<serene_types::fakes::FakeLibraryStore>,
    mgr: std::sync::Arc<serene_downloads::DownloadManager>,
    dir: tempfile::TempDir,
}

async fn cut_env(addr: std::net::SocketAddr) -> CutEnv {
    use serene_types::fakes::{FakeBundle, FakeLibraryStore, data};
    let store = std::sync::Arc::new(FakeLibraryStore::new(DeviceId(data::DEVICE_PHONE.into())));
    for a in data::sample_artists() {
        store.upsert_artist(&a).await.unwrap();
    }
    for a in data::sample_albums() {
        store.upsert_album(&a).await.unwrap();
    }
    for t in data::sample_tracks() {
        store.upsert_track(&t).await.unwrap();
    }
    let matcher = std::sync::Arc::new(TestMatcher {
        inner: FakeBundle::sample().matcher.clone(),
        base: format!("http://{addr}"),
        format: Some(StreamFormat::Mp3),
    });
    let dir = tempfile::tempdir().unwrap();
    let mgr = serene_downloads::DownloadManager::new(
        store.clone(),
        store.clone(),
        matcher,
        dir.path().to_path_buf(),
    );
    mgr.set_conditions(DeviceConditions {
        network: NetworkKind::Wifi,
        charging: true,
        free_bytes: None,
    })
    .await
    .unwrap();
    CutEnv { store, mgr, dir }
}

#[tokio::test]
async fn a_body_cut_off_mid_stream_is_resumed_in_the_same_run_without_a_failed_attempt() {
    let body = mp3_bytes(4);
    let addr = cut_off_server(body.clone(), 700).await;
    let env = cut_env(addr).await;
    let id = SereneId::from(T01);
    env.mgr
        .download_tracks(std::slice::from_ref(&id), false)
        .await
        .unwrap();
    env.mgr.process_queue().await.unwrap();
    let d = env.store.download(&id).await.unwrap().unwrap();
    assert_eq!(d.status, DownloadStatus::Done);
    assert_eq!(
        d.attempts, 0,
        "bytes arrived, so it was not a failed attempt"
    );
    let got = std::fs::read(d.file_path.unwrap()).unwrap();
    assert!(got.len() >= body.len(), "the whole file arrived");
    assert!(!env.dir.path().join(format!("{T01}.part")).exists());
}

#[tokio::test]
async fn a_body_cut_off_before_any_bytes_counts_an_attempt_and_is_never_done() {
    let body = mp3_bytes(4);
    let addr = cut_off_server(body.clone(), 0).await;
    let env = cut_env(addr).await;
    let id = SereneId::from(T01);
    env.mgr
        .download_tracks(std::slice::from_ref(&id), false)
        .await
        .unwrap();
    env.mgr.process_queue().await.unwrap();
    let d = env.store.download(&id).await.unwrap().unwrap();
    assert_ne!(d.status, DownloadStatus::Done);
    assert_eq!(d.attempts, 1);
    assert!(
        d.last_error
            .as_deref()
            .is_some_and(|e| e.contains("connection dropped")),
        "plain words, not 'error decoding response body': {:?}",
        d.last_error
    );
    assert!(d.file_path.is_none());
    assert!(!env.dir.path().join(format!("{T01}.mp3")).exists());
    assert!(!env.dir.path().join(format!("{T01}.bin")).exists());
    // Retry: resumes and finishes cleanly.
    env.mgr.process_queue().await.unwrap();
    let d = env.store.download(&id).await.unwrap().unwrap();
    assert_eq!(d.status, DownloadStatus::Done);
    let got = std::fs::read(d.file_path.unwrap()).unwrap();
    assert!(got.len() >= body.len());
}

#[tokio::test]
async fn an_error_page_sent_as_200_is_refused_and_never_done() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    env.serve(T01, b"<!DOCTYPE html><html>Please sign in</html>".to_vec())
        .await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    for _ in 0..3 {
        env.mgr.process_queue().await.unwrap();
    }
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.status, DownloadStatus::Failed);
    assert!(d.file_path.is_none());
    assert!(
        d.last_error
            .as_deref()
            .is_some_and(|e| e.contains("a web page")),
        "says which type was refused: {:?}",
        d.last_error
    );
}

#[tokio::test]
async fn downloads_ask_for_an_uncompressed_body() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    env.serve(T01, mp3_bytes(4)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    let want = format!("/audio/{T01}");
    let reqs = env.server.received_requests().await.unwrap();
    let r = reqs.iter().find(|r| r.url.path() == want).unwrap();
    assert_eq!(
        r.headers
            .get("accept-encoding")
            .and_then(|v| v.to_str().ok()),
        Some("identity")
    );
}

/// Requests for one song's audio (other songs a smart pass queues don't count).
async fn requests_for(env: &Env, id: &str) -> usize {
    let want = format!("/audio/{id}");
    env.server
        .received_requests()
        .await
        .unwrap_or_default()
        .iter()
        .filter(|r| r.url.path() == want)
        .count()
}
