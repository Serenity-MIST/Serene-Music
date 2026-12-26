//! The local relay: the player streams from 127.0.0.1 while the core saves the
//! song, so a song is never downloaded twice (v0.4.0). Fake data only: a
//! wiremock upstream that honours `Range`.

mod common;

use common::*;
use serene_downloads::DownloadManager;
use serene_types::traits::Downloads;
use serene_types::*;
use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;
use wiremock::matchers::{method, path};
use wiremock::{Mock, Request, Respond, ResponseTemplate};

const MIB: usize = 1024 * 1024;

fn sid(id: &str) -> SereneId {
    SereneId::from(id)
}

/// Upstream that answers Range requests from `data`.
struct Ranged {
    data: Arc<Vec<u8>>,
    delay: Duration,
    /// Requests after this many answer 403.
    ok_requests: Option<usize>,
    seen: AtomicUsize,
}

impl Respond for Ranged {
    fn respond(&self, req: &Request) -> ResponseTemplate {
        let n = self.seen.fetch_add(1, Ordering::SeqCst);
        if self.ok_requests.is_some_and(|k| n >= k) {
            return ResponseTemplate::new(403);
        }
        let total = self.data.len();
        let range = req
            .headers
            .get("range")
            .and_then(|v| v.to_str().ok())
            .and_then(|r| r.strip_prefix("bytes="))
            .and_then(|r| r.split_once('-'))
            .map(|(a, b)| {
                let a: usize = a.parse().unwrap();
                let b: usize = b
                    .parse()
                    .map(|b: usize| b.min(total - 1))
                    .unwrap_or(total - 1);
                (a, b)
            });
        let t = match range {
            Some((a, b)) => ResponseTemplate::new(206)
                .insert_header("content-range", format!("bytes {a}-{b}/{total}").as_str())
                .set_body_bytes(self.data[a..=b].to_vec()),
            None => ResponseTemplate::new(200).set_body_bytes(self.data.to_vec()),
        };
        t.insert_header("content-type", "audio/mpeg")
            .set_delay(self.delay)
    }
}

async fn serve_ranged(
    env: &Env,
    id: &str,
    data: Vec<u8>,
    delay_ms: u64,
    ok_requests: Option<usize>,
) {
    Mock::given(method("GET"))
        .and(path(format!("/audio/{id}")))
        .respond_with(Ranged {
            data: Arc::new(data),
            delay: Duration::from_millis(delay_ms),
            ok_requests,
            seen: AtomicUsize::new(0),
        })
        .mount(&env.server)
        .await;
}

fn stream(env: &Env, id: &str) -> ResolvedStream {
    ResolvedStream {
        track_id: sid(id),
        url: format!("{}/audio/{id}", env.server.uri()),
        origin: StreamOrigin::Remote,
        plugin_id: "test.source".into(),
        source_ref: format!("ref-{id}"),
        format: Some(StreamFormat::Mp3),
        bitrate_kbps: Some(128),
        sample_rate_hz: None,
        expires_at: None,
        headers: BTreeMap::new(),
        loudness_lufs: None,
        quality: StreamQuality::Normal,
    }
}

async fn env() -> Env {
    Env::new(Some(StreamFormat::Mp3)).await
}

fn part_of(env: &Env, id: &str) -> std::path::PathBuf {
    env.dir.path().join(format!("{id}.relay"))
}

async fn get(url: &str, range: Option<&str>) -> reqwest::Response {
    let mut r = reqwest::Client::new().get(url);
    if let Some(range) = range {
        r = r.header("Range", range);
    }
    r.send().await.unwrap()
}

async fn until<F: std::future::Future<Output = bool>>(what: &str, mut f: impl FnMut() -> F) {
    for _ in 0..200 {
        if f().await {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("timed out waiting for: {what}");
}

async fn row(env: &Env, id: &str) -> Option<DownloadItem> {
    env.dev().download(&sid(id)).await.unwrap()
}

/// Start offsets of the upstream Range requests, in arrival order.
async fn upstream_starts(env: &Env) -> Vec<usize> {
    env.server
        .received_requests()
        .await
        .unwrap_or_default()
        .iter()
        .filter(|r| r.url.path().starts_with("/audio/"))
        .filter_map(|r| {
            let h = r.headers.get("range")?.to_str().ok()?;
            h.strip_prefix("bytes=")?.split('-').next()?.parse().ok()
        })
        .collect()
}

/// The play counts (the same rule the player applies).
fn counted(env: &Env, id: &str) {
    env.mgr.relay_mark_counted(&sid(id));
}

/// Every byte of the song is in the temporary file (and the relay has had
/// time to notice).
async fn wait_complete(env: &Env, id: &str, len: usize) {
    until("the whole song is in the temporary file", || async {
        std::fs::metadata(part_of(env, id)).is_ok_and(|m| m.len() == len as u64)
    })
    .await;
    tokio::time::sleep(Duration::from_millis(400)).await;
}

/// Events seen in the next 300 ms.
async fn events_for(stream: &mut serene_types::EventStream<DownloadEvent>) -> Vec<DownloadEvent> {
    use futures::StreamExt;
    let mut out = Vec::new();
    while let Ok(Some(e)) = tokio::time::timeout(Duration::from_millis(300), stream.next()).await {
        out.push(e);
    }
    out
}

async fn wait_done(env: &Env, id: &str) {
    until("the song is cached", || async {
        matches!(row(env, id).await, Some(d) if d.status == DownloadStatus::Done)
    })
    .await;
}

#[tokio::test]
async fn relay_serves_the_upstream_bytes_for_full_and_range_requests() {
    let env = env().await;
    let data = pattern(3 * MIB + 123);
    serve_ranged(&env, T01, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T01)).await.unwrap();
    assert!(url.starts_with("http://127.0.0.1:"), "{url}");
    assert!(url.ends_with(&format!("/{T01}")), "{url}");

    let r = get(&url, None).await;
    assert_eq!(r.status().as_u16(), 200);
    assert_eq!(r.headers()["accept-ranges"], "bytes");
    assert_eq!(
        r.headers()["content-length"],
        data.len().to_string().as_str()
    );
    assert_eq!(r.headers()["content-type"], "audio/mpeg");
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[..]);

    let r = get(&url, Some("bytes=1000000-1999999")).await;
    assert_eq!(r.status().as_u16(), 206);
    assert_eq!(
        r.headers()["content-range"],
        format!("bytes 1000000-1999999/{}", data.len()).as_str()
    );
    assert_eq!(
        r.bytes().await.unwrap().as_ref(),
        &data[1_000_000..2_000_000]
    );

    let r = get(&url, Some("bytes=3000000-")).await;
    assert_eq!(r.status().as_u16(), 206);
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[3_000_000..]);

    let r = get(&url, Some("bytes=-100")).await;
    assert_eq!(r.status().as_u16(), 206);
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[data.len() - 100..]);

    let head = reqwest::Client::new().head(&url).send().await.unwrap();
    assert_eq!(head.status().as_u16(), 200);
    assert_eq!(
        head.headers()["content-length"],
        data.len().to_string().as_str()
    );

    let r = get(&url, Some(&format!("bytes={}-", data.len() + 5))).await;
    assert_eq!(r.status().as_u16(), 416);

    // A wrong token or an unknown song is a 404.
    let bad = url.replacen(url.split('/').nth(3).unwrap(), "not-the-token", 1);
    assert_eq!(get(&bad, None).await.status().as_u16(), 404);
    let other = url.replace(&format!("/{T01}"), "/nope");
    assert_eq!(get(&other, None).await.status().as_u16(), 404);
}

#[tokio::test]
async fn a_full_read_caches_the_song_and_the_next_relay_url_is_the_file() {
    let env = env().await;
    let data = pattern(2 * MIB + 77);
    serve_ranged(&env, T02, data.clone(), 0, None).await;
    let s = stream(&env, T02);
    let url = env.mgr.relay_url(&s).await.unwrap();
    counted(&env, T02);
    let r = get(&url, None).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[..]);
    wait_done(&env, T02).await;

    let d = row(&env, T02).await.unwrap();
    assert_eq!(d.origin, DownloadOrigin::Smart);
    assert_eq!(d.smart_reason.as_deref(), Some("cache"));
    assert_eq!(d.bytes_total, Some(data.len() as u64));
    assert_eq!(d.plugin_id.as_deref(), Some("test.source"));
    assert_eq!(
        d.source_ref.as_deref(),
        Some("ref-".to_string() + T02).as_deref()
    );
    assert_eq!(d.format, Some(StreamFormat::Mp3));
    assert!(d.completed_at.is_some() && d.last_played_at.is_some());
    let file = env.file_of(T02, "mp3");
    assert_eq!(std::fs::read(&file).unwrap(), data);
    assert!(!part_of(&env, T02).exists());
    let usage = env.mgr.storage().await.unwrap();
    assert_eq!(usage.cache_bytes, data.len() as u64);

    let again = env.mgr.relay_url(&s).await.unwrap();
    assert!(again.starts_with("file://"), "{again}");
    // The player's open relay URL still works (a seek opens a new connection).
    let r = get(&url, Some("bytes=100-199")).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[100..200]);
}

#[tokio::test]
async fn it_reads_ahead_to_the_end_while_the_player_has_stopped_reading() {
    let env = env().await;
    let data = pattern(6 * MIB);
    serve_ranged(&env, T03, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T03)).await.unwrap();
    counted(&env, T03);
    // The player reads a few bytes, then pauses (the connection is gone).
    let r = get(&url, Some("bytes=0-1023")).await;
    assert_eq!(r.bytes().await.unwrap().len(), 1024);
    wait_done(&env, T03).await;
    assert_eq!(std::fs::read(env.file_of(T03, "mp3")).unwrap(), data);
    // Fetched in pieces, each song byte once.
    assert!(upstream_starts(&env).await.len() >= 4);
}

#[tokio::test]
async fn a_seek_far_ahead_is_answered_before_the_fetcher_would_get_there() {
    let env = env().await;
    let data = pattern(24 * MIB);
    serve_ranged(&env, T04, data.clone(), 150, None).await;
    let url = env.mgr.relay_url(&stream(&env, T04)).await.unwrap();
    counted(&env, T04);
    let first = get(&url, Some("bytes=0-99")).await;
    assert_eq!(first.bytes().await.unwrap().as_ref(), &data[..100]);
    let at = 22 * MIB;
    let began = std::time::Instant::now();
    let r = get(&url, Some(&format!("bytes={at}-{}", at + 99))).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[at..at + 100]);
    // Sequentially that is 15 pieces of 150 ms.
    assert!(
        began.elapsed() < Duration::from_millis(1500),
        "{:?}",
        began.elapsed()
    );
    let starts = upstream_starts(&env).await;
    let jump = starts
        .iter()
        .position(|s| *s <= at && at < s + 2 * MIB)
        .expect("a request near the seek");
    assert!(
        starts[..jump].iter().all(|s| *s < 12 * MIB),
        "went sequentially: {starts:?}"
    );
    // Then the gap is filled and the song is cached whole.
    wait_done(&env, T04).await;
    assert_eq!(std::fs::read(env.file_of(T04, "mp3")).unwrap(), data);
}

#[tokio::test]
async fn relay_keep_without_the_song_deletes_the_part_file_and_makes_no_row() {
    let env = env().await;
    serve_ranged(&env, T06, pattern(12 * MIB), 300, None).await;
    env.mgr.relay_url(&stream(&env, T06)).await.unwrap();
    until("the part file exists", || async {
        part_of(&env, T06).exists()
    })
    .await;
    // Keeping the song keeps its file.
    env.mgr.relay_keep(&[sid(T06), sid(T01)]);
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(part_of(&env, T06).exists());
    env.mgr.relay_keep(&[sid(T01), sid(T02)]);
    until("the part file is gone", || async {
        !part_of(&env, T06).exists()
    })
    .await;
    tokio::time::sleep(Duration::from_millis(600)).await;
    assert!(!part_of(&env, T06).exists());
    assert!(row(&env, T06).await.is_none());
    assert!(!env.file_of(T06, "mp3").exists());
}

#[tokio::test]
async fn wifi_only_on_mobile_data_fetches_only_near_what_the_player_asked_for() {
    let env = env().await;
    env.set_net(NetworkKind::Mobile, false).await;
    let data = pattern(20 * MIB);
    serve_ranged(&env, T10, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T10)).await.unwrap();
    let r = get(&url, Some("bytes=0-1023")).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[..1024]);
    tokio::time::sleep(Duration::from_millis(1500)).await;
    let starts = upstream_starts(&env).await;
    assert!(
        starts.iter().all(|s| *s < 6 * MIB),
        "read ahead on mobile data: {starts:?}"
    );
    assert!(row(&env, T10).await.is_none());
    assert!(!env.file_of(T10, "mp3").exists());
    // A seek is still answered.
    let at = 15 * MIB;
    let r = get(&url, Some(&format!("bytes={at}-{}", at + 9))).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[at..at + 10]);
    assert!(row(&env, T10).await.is_none());
    // Wi-Fi is back: the rest is read and the song is cached (the play counted).
    counted(&env, T10);
    env.wifi().await;
    wait_done(&env, T10).await;
    assert_eq!(std::fs::read(env.file_of(T10, "mp3")).unwrap(), data);
}

#[tokio::test]
async fn mobile_data_saves_the_song_playing_and_the_next_two_only() {
    let env = env().await;
    env.set_net(NetworkKind::Mobile, false).await;
    env.rules(|r| r.network = NetworkPolicy::Any).await;
    let data = pattern(8 * MIB);
    for t in [T01, T02, T03, T04] {
        serve_ranged(&env, t, data.clone(), 0, None).await;
        env.mgr.relay_url(&stream(&env, t)).await.unwrap();
    }
    env.mgr
        .relay_keep(&[sid(T01), sid(T02), sid(T03), sid(T04)]);
    counted(&env, T01);
    wait_done(&env, T01).await;
    tokio::time::sleep(Duration::from_millis(1500)).await;
    let highest = |t: &'static str| {
        let env = &env;
        async move {
            env.server
                .received_requests()
                .await
                .unwrap()
                .iter()
                .filter(|r| r.url.path().contains(t))
                .filter_map(|r| r.headers.get("range")?.to_str().ok().map(str::to_string))
                .filter_map(|r| {
                    r.trim_start_matches("bytes=")
                        .split('-')
                        .next()?
                        .parse()
                        .ok()
                })
                .max()
                .unwrap_or(0usize)
        }
    };
    assert!(highest(T02).await > 6 * MIB);
    assert!(highest(T03).await > 6 * MIB);
    assert!(
        highest(T04).await < 6 * MIB,
        "a song not coming up used mobile data"
    );
}

#[tokio::test]
async fn smart_downloads_off_hls_and_files_pass_the_url_through() {
    let env = env().await;
    serve_ranged(&env, T01, pattern(MIB), 0, None).await;
    let mut hls = stream(&env, T01);
    hls.format = Some(StreamFormat::Hls);
    assert_eq!(env.mgr.relay_url(&hls).await.unwrap(), hls.url);
    let mut m3u8 = stream(&env, T01);
    m3u8.url = format!("{}/audio/{T01}.m3u8", env.server.uri());
    m3u8.format = None;
    assert_eq!(env.mgr.relay_url(&m3u8).await.unwrap(), m3u8.url);
    let mut file = stream(&env, T01);
    file.url = "file:///data/song.mp3".into();
    file.origin = StreamOrigin::LocalFile;
    assert_eq!(env.mgr.relay_url(&file).await.unwrap(), file.url);
    // Nothing was fetched for any of them.
    assert_eq!(env.audio_requests().await, 0);
}

#[tokio::test]
async fn with_smart_downloads_off_songs_load_ahead_but_are_not_kept() {
    let env = env().await;
    env.rules(|r| r.enabled = false).await;
    let data = pattern(2 * MIB + 500_000);
    serve_ranged(&env, T01, data.clone(), 0, None).await;
    let s = stream(&env, T01);
    let url = env.mgr.relay_url(&s).await.unwrap();
    assert_ne!(url, s.url, "saved while it plays");
    let r = get(&url, None).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[..]);
    // Even a play that counts, and saving the setting again, change nothing.
    env.mgr
        .record_listen(&sid(T01), 60_000, Some(180_000), false)
        .await
        .unwrap();
    env.rules(|r| r.include_liked = false).await;
    tokio::time::sleep(Duration::from_millis(800)).await;
    let r = get(&url, Some("bytes=5-9")).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[5..10]);
    assert!(row(&env, T01).await.is_none());
    env.mgr.relay_keep(&[]);
    until("the temporary file is gone", || async {
        !part_of(&env, T01).exists()
    })
    .await;
    assert!(row(&env, T01).await.is_none());
    assert!(!env.file_of(T01, "mp3").exists());
}

#[tokio::test]
async fn a_song_bigger_than_the_whole_limit_is_not_kept() {
    let env = env().await;
    env.rules(|r| r.storage_limit_mb = 1).await;
    let data = pattern(2 * MIB + 500_000);
    serve_ranged(&env, T11, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T11)).await.unwrap();
    let r = get(&url, None).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[..]);
    tokio::time::sleep(Duration::from_millis(800)).await;
    assert!(row(&env, T11).await.is_none());
    assert!(!env.file_of(T11, "mp3").exists());
    // The player can still seek in it until the song leaves the queue window,
    // then the temporary file goes.
    let r = get(&url, Some("bytes=5-9")).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[5..10]);
    env.mgr.relay_keep(&[]);
    until("the temporary file is gone", || async {
        !part_of(&env, T11).exists()
    })
    .await;
    assert!(row(&env, T11).await.is_none());
}

#[tokio::test]
async fn an_upstream_error_gives_the_player_a_502() {
    let env = env().await;
    // The first answer is fine, every later request is refused (a link that went bad).
    let data = pattern(10 * MIB);
    serve_ranged(&env, T01, data.clone(), 0, Some(1)).await;
    let url = env.mgr.relay_url(&stream(&env, T01)).await.unwrap();
    let r = get(&url, Some("bytes=0-99")).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[..100]);
    let r = get(&url, Some(&format!("bytes={}-", 8 * MIB))).await;
    assert_eq!(r.status().as_u16(), 502);
    assert!(row(&env, T01).await.is_none());

    // A song whose very first answer is refused is not relayed at all.
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T02}")))
        .respond_with(ResponseTemplate::new(403))
        .mount(&env.server)
        .await;
    let s = stream(&env, T02);
    assert_eq!(env.mgr.relay_url(&s).await.unwrap(), s.url);
    // ...and the caller is told once, so it can get another link early.
    assert!(env.mgr.take_refused_link(&sid(T02)));
    assert!(!env.mgr.take_refused_link(&sid(T02)));
    assert!(!env.mgr.take_refused_link(&sid(T01)));
}

#[tokio::test]
async fn leftover_part_files_are_deleted_on_first_use() {
    let env = env().await;
    let a = part_of(&env, "old-song");
    let b = env.dir.path().join("keep-me.mp3");
    std::fs::write(&a, b"stale").unwrap();
    let lrc = env.dir.path().join("keep-me.lrc");
    std::fs::write(&b, b"a real download").unwrap();
    std::fs::write(&lrc, b"[00:01.00]words").unwrap();
    serve_ranged(&env, T01, pattern(MIB), 0, None).await;
    env.mgr.relay_url(&stream(&env, T01)).await.unwrap();
    assert!(!a.exists());
    assert!(b.exists());
    assert!(lrc.exists(), "a lyrics sidecar must survive the cleanup");
}

#[tokio::test]
async fn record_listen_does_not_queue_a_second_download_for_a_relayed_song() {
    let env = env().await;
    let data = pattern(4 * MIB);
    serve_ranged(&env, T01, data.clone(), 250, None).await;
    let s = stream(&env, T01);
    let url = env.mgr.relay_url(&s).await.unwrap();
    let r = get(&url, Some("bytes=0-99")).await;
    r.bytes().await.unwrap();
    // The song is still coming in: a listen must not queue a download.
    env.mgr
        .record_listen(&sid(T01), 60_000, Some(120_000), false)
        .await
        .unwrap();
    assert!(row(&env, T01).await.is_none());
    wait_done(&env, T01).await;
    let before = env.audio_requests().await;
    env.mgr
        .record_listen(&sid(T01), 60_000, Some(120_000), false)
        .await
        .unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(row(&env, T01).await.unwrap().status, DownloadStatus::Done);
    assert_eq!(env.audio_requests().await, before, "downloaded twice");
}

#[tokio::test]
async fn a_queued_cache_row_is_finished_by_the_relay_and_not_downloaded_again() {
    let env = env().await;
    let data = pattern(2 * MIB);
    // An earlier listen left a queued cache row.
    env.mgr
        .record_listen(&sid(T06), 60_000, Some(120_000), false)
        .await
        .unwrap();
    assert_eq!(row(&env, T06).await.unwrap().status, DownloadStatus::Queued);
    serve_ranged(&env, T06, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T06)).await.unwrap();
    counted(&env, T06);
    get(&url, None).await.bytes().await.unwrap();
    wait_done(&env, T06).await;
    let before = env.audio_requests().await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.audio_requests().await, before);
    assert_eq!(
        row(&env, T06).await.unwrap().smart_reason.as_deref(),
        Some("cache")
    );
}

#[tokio::test]
async fn a_refreshed_link_keeps_the_bytes() {
    let env = env().await;
    let data = pattern(8 * MIB);
    serve_ranged(&env, T10, data.clone(), 200, None).await;
    // The refreshed link points at a second path serving the same song.
    Mock::given(method("GET"))
        .and(path("/audio2/t10"))
        .respond_with(Ranged {
            data: Arc::new(data.clone()),
            delay: Duration::ZERO,
            ok_requests: None,
            seen: AtomicUsize::new(0),
        })
        .mount(&env.server)
        .await;
    let s = stream(&env, T10);
    let url = env.mgr.relay_url(&s).await.unwrap();
    counted(&env, T10);
    get(&url, Some("bytes=0-9")).await.bytes().await.unwrap();
    let mut fresh = s.clone();
    fresh.url = format!("{}/audio2/t10", env.server.uri());
    assert_eq!(env.mgr.relay_url(&fresh).await.unwrap(), url);
    wait_done(&env, T10).await;
    assert_eq!(std::fs::read(env.file_of(T10, "mp3")).unwrap(), data);
    let reqs = env.server.received_requests().await.unwrap();
    assert!(reqs.iter().any(|r| r.url.path() == "/audio2/t10"));
    // The first link did not serve the whole song again.
    let first_link = reqs
        .iter()
        .filter(|r| r.url.path() == format!("/audio/{T10}"))
        .count();
    assert!(first_link < 6, "{first_link}");
}

// ----- the play must count before a song is kept ---------------------------------

#[tokio::test]
async fn a_complete_file_stays_temporary_until_the_play_counts() {
    let env = env().await;
    let mut ev = env.mgr.events();
    let data = pattern(2 * MIB + 5);
    serve_ranged(&env, T02, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    assert_eq!(
        get(&url, None).await.bytes().await.unwrap().as_ref(),
        &data[..]
    );
    wait_complete(&env, T02, data.len()).await;
    assert!(part_of(&env, T02).exists());
    assert!(row(&env, T02).await.is_none());
    assert!(!env.file_of(T02, "mp3").exists());
    // No saved song yet, but the room it takes is told.
    let u = env.mgr.storage().await.unwrap();
    assert_eq!(u.files, 0);
    assert!(u.cache_bytes >= data.len() as u64, "{}", u.cache_bytes);
    let seen = events_for(&mut ev).await;
    assert!(
        !seen.iter().any(|e| matches!(
            e,
            DownloadEvent::Done { .. } | DownloadEvent::Storage { .. }
        )),
        "{seen:?}"
    );
    // Still playable from the relay (seeking).
    let r = get(&url, Some("bytes=10-19")).await;
    assert_eq!(r.bytes().await.unwrap().as_ref(), &data[10..20]);
    // Left before the play counted: the file goes and no row appears.
    env.mgr.relay_keep(&[sid(T01), sid(T03)]);
    until("the temporary file is gone", || async {
        !part_of(&env, T02).exists()
    })
    .await;
    assert!(row(&env, T02).await.is_none());
    assert!(!env.file_of(T02, "mp3").exists());
    assert_eq!(env.mgr.storage().await.unwrap().cache_bytes, 0);
    let seen = events_for(&mut ev).await;
    assert!(
        !seen.iter().any(|e| matches!(
            e,
            DownloadEvent::Done { .. } | DownloadEvent::Storage { .. }
        )),
        "{seen:?}"
    );
}

#[tokio::test]
async fn counting_the_play_of_a_complete_file_keeps_it_as_a_cache_download() {
    let env = env().await;
    let data = pattern(2 * MIB + 5);
    serve_ranged(&env, T02, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    get(&url, None).await.bytes().await.unwrap();
    wait_complete(&env, T02, data.len()).await;
    assert!(row(&env, T02).await.is_none());
    let mut ev = env.mgr.events();
    counted(&env, T02);
    counted(&env, T02); // twice is the same as once
    wait_done(&env, T02).await;
    let d = row(&env, T02).await.unwrap();
    assert_eq!(d.smart_reason.as_deref(), Some("cache"));
    assert_eq!(std::fs::read(env.file_of(T02, "mp3")).unwrap(), data);
    assert!(!part_of(&env, T02).exists());
    assert_eq!(
        env.mgr.storage().await.unwrap().cache_bytes,
        data.len() as u64
    );
    let seen = events_for(&mut ev).await;
    assert_eq!(
        seen.iter()
            .filter(|e| matches!(e, DownloadEvent::Done { .. }))
            .count(),
        1,
        "{seen:?}"
    );
}

#[tokio::test]
async fn a_counted_song_still_coming_in_keeps_fetching_after_it_is_left() {
    let env = env().await;
    let data = pattern(10 * MIB);
    serve_ranged(&env, T06, data.clone(), 200, None).await;
    let url = env.mgr.relay_url(&stream(&env, T06)).await.unwrap();
    get(&url, Some("bytes=0-99")).await.bytes().await.unwrap();
    until("the part file exists", || async {
        part_of(&env, T06).exists()
    })
    .await;
    counted(&env, T06);
    assert!(row(&env, T06).await.is_none(), "not complete yet");
    // The song is left (skipped): the session goes on to the end.
    env.mgr.relay_keep(&[sid(T01), sid(T02)]);
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(part_of(&env, T06).exists());
    wait_done(&env, T06).await;
    assert_eq!(std::fs::read(env.file_of(T06, "mp3")).unwrap(), data);
    assert_eq!(
        row(&env, T06).await.unwrap().smart_reason.as_deref(),
        Some("cache")
    );
    assert!(!part_of(&env, T06).exists());
    // A counted session that finished is gone: a new look at the window changes nothing.
    env.mgr.relay_keep(&[]);
    assert!(env.file_of(T06, "mp3").exists());
}

#[tokio::test]
async fn a_counted_song_left_while_read_ahead_is_held_back_is_deleted() {
    let env = env().await;
    env.set_net(NetworkKind::Mobile, false).await;
    let data = pattern(20 * MIB);
    serve_ranged(&env, T10, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T10)).await.unwrap();
    get(&url, Some("bytes=0-1023")).await.bytes().await.unwrap();
    until("the part file exists", || async {
        part_of(&env, T10).exists()
    })
    .await;
    counted(&env, T10);
    env.mgr.relay_keep(&[sid(T01)]);
    until("the part file is gone", || async {
        !part_of(&env, T10).exists()
    })
    .await;
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(!part_of(&env, T10).exists());
    assert!(row(&env, T10).await.is_none());
    assert!(!env.file_of(T10, "mp3").exists());
}

#[tokio::test]
async fn the_preloaded_next_song_is_deleted_when_it_never_counts() {
    let env = env().await;
    let data = pattern(2 * MIB);
    serve_ranged(&env, T02, data.clone(), 0, None).await;
    // The next song is preloaded: its session starts and runs to the end.
    env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    wait_complete(&env, T02, data.len()).await;
    env.mgr.relay_keep(&[sid(T01), sid(T02)]);
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(part_of(&env, T02).exists());
    assert!(row(&env, T02).await.is_none());
    // The queue moved on without playing it.
    env.mgr.relay_keep(&[sid(T03)]);
    until("the temporary file is gone", || async {
        !part_of(&env, T02).exists()
    })
    .await;
    assert!(row(&env, T02).await.is_none());
    assert!(!env.file_of(T02, "mp3").exists());
}

#[tokio::test]
async fn replaying_a_live_temporary_song_reuses_its_bytes() {
    let env = env().await;
    let data = pattern(3 * MIB);
    serve_ranged(&env, T03, data.clone(), 0, None).await;
    let s = stream(&env, T03);
    let url = env.mgr.relay_url(&s).await.unwrap();
    wait_complete(&env, T03, data.len()).await;
    let before = upstream_starts(&env).await;
    // "Previous" restarts the same song: it is still in the window.
    env.mgr.relay_keep(&[sid(T03)]);
    assert_eq!(env.mgr.relay_url(&s).await.unwrap(), url);
    assert_eq!(
        get(&url, None).await.bytes().await.unwrap().as_ref(),
        &data[..]
    );
    assert_eq!(upstream_starts(&env).await, before, "fetched again");
    assert!(row(&env, T03).await.is_none());
}

#[tokio::test]
async fn temporary_files_are_deleted_when_the_manager_is_created() {
    let env = env().await;
    let partial = part_of(&env, "stopped-half-way");
    let complete = part_of(&env, "finished-never-counted");
    let real = env.dir.path().join("keep-me.mp3");
    std::fs::write(&partial, b"half").unwrap();
    std::fs::write(&complete, pattern(MIB)).unwrap();
    std::fs::write(&real, b"a real download").unwrap();
    let _next_start = DownloadManager::new(
        env.store.clone(),
        env.store.clone(),
        serene_types::fakes::FakeBundle::sample().matcher.clone(),
        env.dir.path().to_path_buf(),
    );
    assert!(!partial.exists());
    assert!(!complete.exists());
    assert!(real.exists());
}

#[tokio::test]
async fn the_window_keeps_three_songs_back_and_deletes_the_fourth() {
    let env = env().await;
    let data = pattern(MIB);
    let songs = [T01, T02, T03, T04];
    for id in songs {
        serve_ranged(&env, id, data.clone(), 0, None).await;
        env.mgr.relay_url(&stream(&env, id)).await.unwrap();
        wait_complete(&env, id, data.len()).await;
    }
    // Now playing a fifth song: the window is it plus the last three back.
    env.mgr
        .relay_keep(&[sid(T06), sid(T04), sid(T03), sid(T02)]);
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(!part_of(&env, T01).exists(), "the fourth back is deleted");
    for id in [T02, T03, T04] {
        assert!(part_of(&env, id).exists(), "{id} is still in the window");
    }
    // Going back to one of them reuses its bytes.
    let before = upstream_starts(&env).await;
    let url = env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    assert_eq!(
        get(&url, None).await.bytes().await.unwrap().as_ref(),
        &data[..]
    );
    assert_eq!(upstream_starts(&env).await, before, "fetched again");
}

// ----- 1.1.2 ---------------------------------------------------------------------

/// Another source for the same song.
fn other_source(env: &Env, id: &str, at: &str) -> ResolvedStream {
    ResolvedStream {
        url: format!("{}{at}", env.server.uri()),
        source_ref: "another".into(),
        ..stream(env, id)
    }
}

#[tokio::test]
async fn a_dead_new_link_never_costs_the_copy_already_saved() {
    let env = env().await;
    let data = pattern(MIB);
    serve_ranged(&env, T02, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    wait_complete(&env, T02, MIB).await;
    // The new source's link is refused: the saved copy plays, nothing is "refused".
    Mock::given(path("/dead"))
        .respond_with(ResponseTemplate::new(403))
        .mount(&env.server)
        .await;
    let dead = other_source(&env, T02, "/dead");
    assert_eq!(env.mgr.relay_url(&dead).await.unwrap(), url);
    assert!(!env.mgr.take_refused_link(&sid(T02)));
    assert_eq!(get(&url, None).await.bytes().await.unwrap(), data);
}

#[tokio::test]
async fn a_new_source_that_answers_replaces_the_old_copy() {
    let env = env().await;
    serve_ranged(&env, T02, pattern(MIB), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    wait_complete(&env, T02, MIB).await;
    let new = vec![7u8; MIB + 9];
    Mock::given(path("/new"))
        .respond_with(Ranged {
            data: Arc::new(new.clone()),
            delay: Duration::ZERO,
            ok_requests: None,
            seen: AtomicUsize::new(0),
        })
        .mount(&env.server)
        .await;
    assert_eq!(
        env.mgr
            .relay_url(&other_source(&env, T02, "/new"))
            .await
            .unwrap(),
        url
    );
    assert_eq!(get(&url, None).await.bytes().await.unwrap(), new);
}

#[tokio::test]
async fn a_slow_song_does_not_hold_up_another() {
    let env = env().await;
    serve_ranged(&env, T02, pattern(MIB), 3_000, None).await;
    serve_ranged(&env, T10, pattern(MIB), 0, None).await;
    let (mgr, slow) = (env.mgr.clone(), stream(&env, T02));
    let waiting = tokio::spawn(async move { mgr.relay_url(&slow).await });
    tokio::time::sleep(Duration::from_millis(100)).await;
    let began = std::time::Instant::now();
    env.mgr.relay_url(&stream(&env, T10)).await.unwrap();
    assert!(began.elapsed() < Duration::from_millis(1_500));
    waiting.await.unwrap().unwrap();
}

#[tokio::test]
async fn a_song_saved_whole_before_plays_without_its_source() {
    let env = env().await;
    let data = pattern(MIB + 3);
    std::fs::write(part_of(&env, T02), &data).unwrap();
    let map = serde_json::json!({
        "source_ref": format!("ref-{T02}"), "total": data.len(), "have": "1".repeat(17),
    });
    std::fs::write(
        env.dir.path().join(format!("{T02}.relaymap")),
        map.to_string(),
    )
    .unwrap();
    // Nothing is served: like being offline.
    let url = env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    let r = get(&url, None).await;
    assert_eq!(r.headers()["content-type"], "audio/mpeg");
    assert_eq!(r.bytes().await.unwrap(), data);
    assert!(upstream_starts(&env).await.is_empty());
}

/// Serves `data` at `/again`, and a stream of `id` that points there.
async fn another_version(env: &Env, id: &str, data: Vec<u8>) -> ResolvedStream {
    Mock::given(path("/again"))
        .respond_with(Ranged {
            data: Arc::new(data),
            delay: Duration::ZERO,
            ok_requests: None,
            seen: AtomicUsize::new(0),
        })
        .mount(&env.server)
        .await;
    ResolvedStream {
        url: format!("{}/again", env.server.uri()),
        ..stream(env, id)
    }
}

/// The 26 Dec 2026 log: a song stopped at 1:36 because its new link was
/// another version, and nobody asked for that one until the sound ran out.
#[tokio::test]
async fn a_new_link_to_another_version_never_mixes_the_two() {
    let env = env().await;
    // Two pieces come, then the link dies.
    let first = pattern(8 * MIB);
    serve_ranged(&env, T10, first.clone(), 0, Some(2)).await;
    let url = env.mgr.relay_url(&stream(&env, T10)).await.unwrap();
    until("the first link died", || async {
        upstream_starts(&env).await.len() >= 3
    })
    .await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    let other = vec![9u8; 7 * MIB];
    let again = another_version(&env, T10, other.clone()).await;
    env.mgr.relay_url(&again).await.unwrap();
    // Nobody asks again, yet the new version is saved.
    wait_complete(&env, T10, other.len()).await;

    // The player still at the old address gets the old version's saved part
    // and nothing of the new one.
    let part = get(&url, Some("bytes=1048576-2097151")).await;
    assert_eq!(part.bytes().await.unwrap(), first[MIB..2 * MIB]);
    assert!(get(&url, Some("bytes=6291456-")).await.status().as_u16() >= 500);

    // Its next try gets the whole new version, from another address.
    let new_url = env.mgr.relay_url(&again).await.unwrap();
    assert_ne!(new_url, url);
    assert_eq!(get(&new_url, None).await.bytes().await.unwrap(), other);
    // Leaving the song takes both files with it.
    env.mgr.relay_keep(&[]);
    until("no file is left", || async {
        std::fs::read_dir(env.dir.path())
            .unwrap()
            .flatten()
            .all(|f| !f.file_name().to_string_lossy().contains("relay"))
    })
    .await;
}

/// A play that counted before the change still keeps the song.
#[tokio::test]
async fn a_new_version_of_a_song_that_counted_is_kept() {
    let env = env().await;
    serve_ranged(&env, T10, pattern(8 * MIB), 0, Some(2)).await;
    env.mgr.relay_url(&stream(&env, T10)).await.unwrap();
    until("the first link died", || async {
        upstream_starts(&env).await.len() >= 3
    })
    .await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    counted(&env, T10);
    let other = vec![9u8; 7 * MIB];
    let again = another_version(&env, T10, other.clone()).await;
    env.mgr.relay_url(&again).await.unwrap();
    wait_done(&env, T10).await;
    let saved = row(&env, T10).await.unwrap().file_path.unwrap();
    assert_eq!(std::fs::read(saved).unwrap(), other);
}

/// The 26 Dec 2026 log: "another size now (Some(0), was 6789828)".
#[tokio::test]
async fn an_empty_answer_is_tried_again_and_not_taken_for_another_version() {
    let env = env().await;
    let data = pattern(4 * MIB);
    // The second question gets nothing, once.
    Mock::given(path(format!("/audio/{T10}")))
        .and(wiremock::matchers::header("range", "bytes=1572864-3145727"))
        .respond_with(ResponseTemplate::new(200))
        .up_to_n_times(1)
        .with_priority(1)
        .mount(&env.server)
        .await;
    serve_ranged(&env, T10, data.clone(), 0, None).await;
    let url = env.mgr.relay_url(&stream(&env, T10)).await.unwrap();
    assert_eq!(get(&url, None).await.bytes().await.unwrap(), data);
}

#[tokio::test]
async fn the_song_playing_loads_its_start_before_the_next_one_asks() {
    let env = env().await;
    env.set_net(NetworkKind::Mobile, false).await;
    env.rules(|r| r.network = NetworkPolicy::Any).await;
    let data = pattern(4 * MIB);
    serve_ranged(&env, T01, data.clone(), 700, None).await;
    serve_ranged(&env, T02, data, 0, None).await;
    env.mgr.relay_keep(&[sid(T01), sid(T02)]);
    let (one, two) = (stream(&env, T01), stream(&env, T02));
    let started = std::time::Instant::now();
    let next = async {
        env.mgr.relay_url(&two).await.unwrap();
        started.elapsed()
    };
    let (playing, next) = tokio::join!(env.mgr.relay_url(&one), next);
    assert!(playing.unwrap().starts_with("http://127.0.0.1"));
    assert!(next >= Duration::from_millis(700), "asked after {next:?}");
    assert!(next < Duration::from_secs(5), "waited too long: {next:?}");
}

#[tokio::test]
async fn the_next_song_does_not_wait_for_one_the_relay_never_sees() {
    let env = env().await;
    serve_ranged(&env, T02, pattern(MIB), 0, None).await;
    // T01 plays from a file.
    env.mgr.relay_keep(&[sid(T01), sid(T02)]);
    let started = std::time::Instant::now();
    env.mgr.relay_url(&stream(&env, T02)).await.unwrap();
    assert!(started.elapsed() < Duration::from_secs(2));
}
