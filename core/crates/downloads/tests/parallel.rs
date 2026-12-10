//! Up to 16 downloads at once, stopping one while the rest go on, and the
//! per-source slow-down after "too many requests" (v0.4.0, C2).

mod common;

use common::*;
use serene_types::traits::Downloads;
use serene_types::*;
use std::sync::Arc;
use std::time::Duration;
use wiremock::matchers::{method, path, path_regex};
use wiremock::{Mock, ResponseTemplate};

async fn serve_slowly(env: &Env, delay_ms: u64) {
    Mock::given(method("GET"))
        .and(path_regex("^/audio/.*"))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_bytes(pattern(50_000))
                .set_delay(Duration::from_millis(delay_ms)),
        )
        .mount(&env.server)
        .await;
}

async fn queue(env: &Env, ids: &[String]) {
    let list: Vec<SereneId> = ids.iter().map(|s| SereneId::from(s.as_str())).collect();
    env.mgr.download_tracks(&list, false).await.unwrap();
}

async fn count(env: &Env, status: DownloadStatus) -> usize {
    env.mgr.list(Some(status)).await.unwrap().len()
}

#[tokio::test]
async fn up_to_sixteen_run_at_once() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "par", 20).await;
    serve_slowly(&env, 400).await;
    queue(&env, &ids).await;

    let mgr = env.mgr.clone();
    let worker = tokio::spawn(async move { mgr.process_queue().await });
    let mut peak = 0;
    while !worker.is_finished() {
        peak = peak.max(count(&env, DownloadStatus::Downloading).await);
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    worker.await.unwrap().unwrap();
    assert!(peak > 1, "never ran in parallel (peak {peak})");
    assert!(peak <= 16, "ran {peak} at once");
    assert_eq!(count(&env, DownloadStatus::Done).await, 20);
    for id in &ids {
        assert!(env.file_of(id, "bin").is_file());
    }
}

#[tokio::test]
async fn a_second_call_while_running_does_nothing() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "one", 4).await;
    serve_slowly(&env, 200).await;
    queue(&env, &ids).await;
    let mgr = env.mgr.clone();
    let worker = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(80)).await;
    env.mgr.process_queue().await.unwrap(); // returns at once
    assert!(!worker.is_finished());
    worker.await.unwrap().unwrap();
    assert_eq!(count(&env, DownloadStatus::Done).await, 4);
    assert_eq!(env.audio_requests().await, 4);
}

#[tokio::test]
async fn cancel_and_remove_stop_one_running_song_and_the_rest_go_on() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "stop", 12).await;
    serve_slowly(&env, 500).await;
    queue(&env, &ids).await;
    let mgr = env.mgr.clone();
    let worker = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert!(count(&env, DownloadStatus::Downloading).await > 2);

    env.mgr
        .cancel(&SereneId::from(ids[0].as_str()))
        .await
        .unwrap();
    env.mgr
        .remove(&SereneId::from(ids[1].as_str()))
        .await
        .unwrap();
    worker.await.unwrap().unwrap();

    for gone in &ids[..2] {
        assert!(env.status(gone).await.is_none(), "{gone}");
        assert!(!env.file_of(gone, "bin").exists());
        assert!(!env.dir.path().join(format!("{gone}.part")).exists());
    }
    assert_eq!(count(&env, DownloadStatus::Done).await, 10);
}

#[tokio::test]
async fn pause_all_stops_everything_that_is_running() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "pz", 6).await;
    serve_slowly(&env, 600).await;
    queue(&env, &ids).await;
    let mgr = env.mgr.clone();
    let worker = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(150)).await;
    env.mgr.pause_all().await.unwrap();
    worker.await.unwrap().unwrap();
    assert_eq!(count(&env, DownloadStatus::Done).await, 0);
    assert_eq!(count(&env, DownloadStatus::Paused).await, 6);
    env.mgr.resume_all().await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(count(&env, DownloadStatus::Done).await, 6);
}

#[tokio::test]
async fn too_many_requests_slows_only_that_source_and_costs_no_attempt() {
    let env = Env::new(None).await;
    let slow = add_tracks(&env, "par", 1).await;
    let other = add_tracks(&env, "other", 1).await;
    Mock::given(method("GET"))
        .and(path(format!("/audio/{}", slow[0])))
        .respond_with(ResponseTemplate::new(429).insert_header("retry-after", "0"))
        .mount(&env.server)
        .await;
    env.serve(&other[0], pattern(1000)).await;
    queue(&env, &[slow[0].clone(), other[0].clone()]).await;

    assert_eq!(env.mgr.source_limit("test.source"), 16);
    env.mgr.process_queue().await.unwrap();

    let d = env
        .dev()
        .download(&SereneId::from(slow[0].as_str()))
        .await
        .unwrap()
        .expect("still queued");
    assert_eq!(d.status, DownloadStatus::Queued);
    assert_eq!(d.attempts, 0, "a 429 is not a failed attempt");
    assert_eq!(env.status(&other[0]).await, Some(DownloadStatus::Done));
    // One first try and four retries: 16 -> 8 -> 4 -> 2 -> 1 -> 1.
    assert_eq!(env.mgr.source_limit("test.source"), 1);
    assert_eq!(env.mgr.source_limit("other.source"), 16);
}

#[tokio::test]
async fn a_slowed_source_gets_a_slot_back_after_ten_good_downloads() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "ten", 12).await;
    // The first song is refused once, straight away; the rest answer a little later.
    Mock::given(method("GET"))
        .and(path(format!("/audio/{}", ids[0])))
        .respond_with(ResponseTemplate::new(429).insert_header("retry-after", "0"))
        .up_to_n_times(1)
        .mount(&env.server)
        .await;
    serve_slowly(&env, 300).await;
    queue(&env, &ids).await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(count(&env, DownloadStatus::Done).await, 12);
    for d in env.mgr.list(None).await.unwrap() {
        assert_eq!(d.attempts, 0);
    }
    // 16 -> 8 on the refusal, +1 after the tenth success in a row.
    assert_eq!(env.mgr.source_limit("test.source"), 9);
}

#[tokio::test]
async fn the_manager_can_be_shared_between_tasks() {
    // `process_queue` and `cancel` take `&self`, so an `Arc` is all a caller needs.
    let env = Env::new(None).await;
    let m: Arc<dyn Downloads> = env.mgr.clone();
    m.process_queue().await.unwrap();
}
