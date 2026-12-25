//! Downloads through trouble: another source, a closed app, a lost connection,
//! changed rules, files that are gone.
mod common;

use async_trait::async_trait;
use common::*;
use serene_downloads::DownloadManager;
use serene_types::traits::{Downloads, Matcher};
use serene_types::*;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;
use wiremock::matchers::{header_exists, method, path};
use wiremock::{Mock, ResponseTemplate};

async fn row(env: &Env, id: &str) -> DownloadItem {
    env.dev()
        .download(&SereneId::from(id))
        .await
        .unwrap()
        .unwrap()
}

/// A download that stopped after 1000 bytes of `total`, from `source`.
async fn half_done(env: &Env, id: &str, source: &str, total: u64) {
    env.mgr.download_tracks(&ids(&[id]), false).await.unwrap();
    let mut d = row(env, id).await;
    d.plugin_id = Some("test.source".into());
    d.source_ref = Some(source.into());
    d.bytes_total = Some(total);
    d.bytes_done = 1000;
    env.dev().upsert_download(&d).await.unwrap();
    std::fs::write(env.file_of(id, "part"), vec![7u8; 1000]).unwrap();
}

async fn slow(env: &Env, id: &str, body: Vec<u8>) {
    Mock::given(method("GET"))
        .and(path(format!("/audio/{id}")))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_bytes(body)
                .set_delay(Duration::from_millis(300)),
        )
        .mount(&env.server)
        .await;
}

#[tokio::test]
async fn a_half_download_of_another_source_or_size_starts_again() {
    let env = Env::new(None).await;
    let body = pattern(5000);
    half_done(&env, T01, "another-upload", 5000).await;
    env.serve(T01, body.clone()).await;
    let r = format!("ref-{T02}");
    half_done(&env, T02, &r, 9999).await;
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T02}")))
        .and(header_exists("range"))
        .respond_with(
            ResponseTemplate::new(206)
                .insert_header("Content-Range", "bytes 1000-4999/5000")
                .set_body_bytes(body[1000..].to_vec()),
        )
        .mount(&env.server)
        .await;
    env.serve(T02, body.clone()).await;
    env.mgr.process_queue().await.unwrap();
    for id in [T01, T02] {
        assert_eq!(std::fs::read(env.file_of(id, "bin")).unwrap(), body);
    }
}

#[tokio::test]
async fn a_download_cut_off_by_closing_the_app_goes_on() {
    let env = Env::new(None).await;
    env.serve(T01, pattern(3000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    let mut d = row(&env, T01).await;
    d.status = DownloadStatus::Downloading;
    env.dev().upsert_download(&d).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn asking_for_a_song_while_it_is_saved_by_itself_makes_it_yours() {
    let env = Env::new(None).await;
    env.rules(|r| r.enabled = true).await;
    slow(&env, T01, pattern(3000)).await;
    env.dev()
        .upsert_download(&serene_downloads::kept_for_a_while(&SereneId::from(T01)))
        .await
        .unwrap();
    let mgr = env.mgr.clone();
    let run = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(100)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    run.await.unwrap().unwrap();
    let d = row(&env, T01).await;
    assert_eq!(d.status, DownloadStatus::Done);
    assert_eq!(d.origin, DownloadOrigin::Manual);
}

#[tokio::test]
async fn resuming_right_after_a_pause_carries_on() {
    let env = Env::new(None).await;
    slow(&env, T01, pattern(3000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    let mgr = env.mgr.clone();
    let first = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(100)).await;
    env.mgr.pause_all().await.unwrap();
    env.mgr.resume_all().await.unwrap();
    env.mgr.process_queue().await.unwrap();
    first.await.unwrap().unwrap();
    let s = env.status(T01).await;
    assert_eq!(s, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn a_song_whose_file_is_gone_can_be_downloaded_again() {
    let env = Env::new(None).await;
    env.serve(T01, pattern(3000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    let file = env.file_of(T01, "bin");
    std::fs::remove_file(&file).unwrap();
    let out = env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    assert_eq!((out.queued, out.already_downloaded), (1, 0));
    env.mgr.process_queue().await.unwrap();
    assert!(file.is_file());
    // Its lyrics go with it.
    let lrc = env.file_of(T01, "lrc");
    std::fs::write(&lrc, "a").unwrap();
    env.mgr.remove(&SereneId::from(T01)).await.unwrap();
    assert!(!lrc.exists());
}

#[tokio::test]
async fn choosing_wifi_only_stops_a_running_download() {
    let env = Env::new(None).await;
    env.rules(|r| r.network = NetworkPolicy::Any).await;
    env.set_net(NetworkKind::Mobile, false).await;
    let l = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base = format!("http://{}", l.local_addr().unwrap());
    // A server that never gets to the end.
    tokio::spawn(async move {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let (mut s, _) = l.accept().await.unwrap();
        let _ = s.read(&mut [0u8; 2048]).await;
        let _ = s
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 900000\r\n\r\n")
            .await;
        while s.write_all(&[1u8; 100]).await.is_ok() {
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    });
    let mgr = manager(&env, base, None);
    mgr.set_conditions(DeviceConditions {
        network: NetworkKind::Mobile,
        charging: false,
        free_bytes: None,
    })
    .await
    .unwrap();
    mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    let m = mgr.clone();
    let run = tokio::spawn(async move { m.process_queue().await });
    tokio::time::sleep(Duration::from_millis(300)).await;
    let mut r = mgr.rules().await.unwrap();
    r.network = NetworkPolicy::WifiOnly;
    mgr.set_rules(r).await.unwrap();
    tokio::time::timeout(Duration::from_secs(5), run)
        .await
        .expect("it stops")
        .unwrap()
        .unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::WaitingWifi));
}

fn manager(env: &Env, base: String, look: Option<Arc<Looks>>) -> Arc<DownloadManager> {
    let inner: Arc<dyn Matcher> = Arc::new(TestMatcher {
        inner: serene_types::fakes::FakeBundle::sample().matcher.clone(),
        base,
        format: None,
    });
    let matcher: Arc<dyn Matcher> = Arc::new(Lookup {
        inner,
        looks: look.unwrap_or_default(),
    });
    DownloadManager::new(
        env.store.clone(),
        env.store.clone(),
        matcher,
        env.dir.path().to_path_buf(),
    )
}

/// What the matcher below does and saw.
#[derive(Default)]
struct Looks {
    now: AtomicUsize,
    most: AtomicUsize,
    asked: AtomicUsize,
    /// 0 = finds the song, 1 = no answer, 2 = nobody has it.
    fails: AtomicUsize,
}

struct Lookup {
    inner: Arc<dyn Matcher>,
    looks: Arc<Looks>,
}

#[async_trait]
impl Matcher for Lookup {
    async fn candidates(&self, t: &Track) -> Result<Vec<StreamCandidate>> {
        self.inner.candidates(t).await
    }
    async fn resolve(&self, t: &Track, q: StreamQuality) -> Result<ResolvedStream> {
        let l = &self.looks;
        l.asked.fetch_add(1, Ordering::SeqCst);
        let n = l.now.fetch_add(1, Ordering::SeqCst) + 1;
        l.most.fetch_max(n, Ordering::SeqCst);
        tokio::time::sleep(Duration::from_millis(20)).await;
        l.now.fetch_sub(1, Ordering::SeqCst);
        match l.fails.load(Ordering::SeqCst) {
            1 => Err(SereneError::Network("no route".into())),
            2 => Err(SereneError::NoStream("x".into())),
            _ => self.inner.resolve(t, q).await,
        }
    }
    async fn refresh_if_expiring(&self, s: &ResolvedStream, m: i64) -> Result<ResolvedStream> {
        self.inner.refresh_if_expiring(s, m).await
    }
    async fn pick(&self, c: &StreamCandidate) -> Result<()> {
        self.inner.pick(c).await
    }
    async fn clear_pick(&self, id: &SereneId) -> Result<()> {
        self.inner.clear_pick(id).await
    }
    fn score(&self, t: &Track, c: &ProviderTrack) -> f32 {
        self.inner.score(t, c)
    }
    async fn match_imported(&self, i: &ImportedTrack) -> Result<Option<(Track, f32)>> {
        self.inner.match_imported(i).await
    }
    async fn import_playlist(
        &self,
        url: &str,
        p: Option<Box<dyn Fn(ImportProgress) + Send + Sync>>,
    ) -> Result<ImportReport> {
        self.inner.import_playlist(url, p).await
    }
}

#[tokio::test]
async fn few_lookups_at_once_and_a_lost_connection_costs_no_attempt() {
    let env = Env::new(None).await;
    let looks = Arc::new(Looks::default());
    let mgr = manager(&env, env.server.uri(), Some(looks.clone()));
    mgr.set_conditions(DeviceConditions {
        network: NetworkKind::Wifi,
        charging: true,
        free_bytes: None,
    })
    .await
    .unwrap();
    let songs = add_tracks(&env, "look", 12).await;
    let songs: Vec<SereneId> = songs.iter().map(|s| SereneId::from(s.as_str())).collect();
    looks.fails.store(1, Ordering::SeqCst);
    mgr.download_tracks(&songs, false).await.unwrap();
    mgr.process_queue().await.unwrap();
    assert!(looks.most.load(Ordering::SeqCst) <= 4);
    for d in mgr.list(None).await.unwrap() {
        assert_eq!((d.status, d.attempts), (DownloadStatus::Queued, 0));
    }
    // Not asked again at once.
    mgr.process_queue().await.unwrap();
    assert_eq!(looks.asked.load(Ordering::SeqCst), 12);

    // Nobody has it: an attempt, and the next one later. Asking by hand is now.
    looks.fails.store(2, Ordering::SeqCst);
    mgr.download_tracks(&songs[..1], false).await.unwrap();
    mgr.process_queue().await.unwrap();
    mgr.process_queue().await.unwrap();
    let d = env.dev().download(&songs[0]).await.unwrap().unwrap();
    assert_eq!((d.status, d.attempts), (DownloadStatus::Queued, 1));
    assert_eq!(looks.asked.load(Ordering::SeqCst), 13);
}

#[tokio::test]
async fn a_liked_song_that_failed_is_tried_again_after_some_hours() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.enabled = true;
        r.include_liked = true;
    })
    .await;
    let liked = serene_types::fakes::data::LIKED_TRACKS;
    for (i, hours) in [(0, 1), (1, 7)] {
        let mut d = serene_downloads::kept_for_a_while(&SereneId::from(liked[i]));
        d.smart_reason = Some("liked".into());
        d.status = DownloadStatus::Failed;
        d.attempts = 3;
        d.last_error = Some("no source could play this song".into());
        d.completed_at = Some(now_ms() - hours * 3_600_000);
        env.dev().upsert_download(&d).await.unwrap();
    }
    env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(env.status(liked[0]).await, Some(DownloadStatus::Failed));
    assert_eq!(env.status(liked[1]).await, Some(DownloadStatus::Queued));
}
