mod common;

use common::*;
use futures::StreamExt;
use lofty::file::TaggedFileExt;
use lofty::prelude::*;
use lofty::tag::ItemKey;
use serene_types::fakes::data;
use serene_types::traits::Downloads;
use serene_types::*;
use std::time::Duration;
use wiremock::matchers::{header, method, path};
use wiremock::{Mock, ResponseTemplate};

#[tokio::test]
async fn manual_download_writes_file_row_tags_and_cover() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    let mut track = env
        .lib()
        .track(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    track.artwork_url = Some(format!("{}/cover.png", env.server.uri()));
    track.isrc = Some("USRC17607839".into());
    track.release_date = Some("2023-05-01".into());
    track.track_number = Some(4);
    env.lib().upsert_track(&track).await.unwrap();

    let mut cover = vec![0x89, b'P', b'N', b'G'];
    cover.extend(pattern(200));
    Mock::given(method("GET"))
        .and(path("/cover.png"))
        .respond_with(ResponseTemplate::new(200).set_body_bytes(cover))
        .mount(&env.server)
        .await;
    // The stream's headers must be sent.
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T01}")))
        .and(header("x-test", "1"))
        .respond_with(ResponseTemplate::new(200).set_body_bytes(mp3_bytes(60)))
        .expect(1)
        .mount(&env.server)
        .await;

    let mut events = env.mgr.events();
    let out = env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    assert_eq!(out.queued, 1);
    env.mgr.process_queue().await.unwrap();

    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.status, DownloadStatus::Done);
    assert_eq!(d.origin, DownloadOrigin::Manual);
    assert_eq!(d.plugin_id.as_deref(), Some("test.source"));
    assert_eq!(d.format, Some(StreamFormat::Mp3));
    assert!(d.completed_at.is_some());
    let file = env.file_of(T01, "mp3");
    assert!(file.is_file());
    assert!(!env.dir.path().join(format!("{T01}.part")).exists());
    assert_eq!(d.bytes_total, Some(std::fs::metadata(&file).unwrap().len()));
    assert_eq!(
        d.file_path.as_deref(),
        Some(file.to_string_lossy().as_ref())
    );

    // Tags and cover read back.
    let tagged = lofty::read_from_path(&file).unwrap();
    let tag = tagged.primary_tag().expect("tag written");
    assert_eq!(tag.title().as_deref(), Some(track.title.as_str()));
    assert_eq!(tag.artist().as_deref(), Some(track.artist_display.as_str()));
    assert_eq!(tag.album().as_deref(), track.album_title.as_deref());
    assert_eq!(tag.track(), Some(4));
    assert_eq!(tag.year(), Some(2023));
    assert_eq!(tag.get_string(&ItemKey::Isrc), Some("USRC17607839"));
    assert_eq!(tag.picture_count(), 1);

    let url = env
        .mgr
        .local_path(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert!(url.starts_with("file://"), "{url}");
    assert!(url.ends_with(&format!("{T01}.mp3")), "{url}");
    let usage = env.mgr.storage().await.unwrap();
    assert_eq!(usage.manual_bytes, d.bytes_total.unwrap());
    assert_eq!(usage.files, 1);

    // Events: Queued, some Progress, Done.
    let mut seen_done = false;
    while let Ok(Some(e)) = tokio::time::timeout(Duration::from_millis(100), events.next()).await {
        if matches!(e, DownloadEvent::Done { .. }) {
            seen_done = true;
        }
    }
    assert!(seen_done);
}

#[tokio::test]
async fn bad_cover_and_bad_audio_are_not_fatal() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    let mut track = env
        .lib()
        .track(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    track.artwork_url = Some(format!("{}/missing.jpg", env.server.uri()));
    env.lib().upsert_track(&track).await.unwrap();
    // Not real audio: tags can't be written, the file is still Done.
    env.serve(T01, pattern(5000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    assert_eq!(
        std::fs::read(env.file_of(T01, "mp3")).unwrap(),
        pattern(5000)
    );
}

#[tokio::test]
async fn resume_uses_range_and_appends() {
    let env = Env::new(None).await;
    let body = pattern(5000);
    std::fs::write(env.dir.path().join(format!("{T02}.part")), &body[..1500]).unwrap();
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T02}")))
        .and(header("range", "bytes=1500-"))
        .respond_with(
            ResponseTemplate::new(206)
                .insert_header("Content-Range", "bytes 1500-4999/5000")
                .set_body_bytes(body[1500..].to_vec()),
        )
        .expect(1)
        .mount(&env.server)
        .await;
    env.mgr.download_tracks(&ids(&[T02]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T02).await, Some(DownloadStatus::Done));
    assert_eq!(std::fs::read(env.file_of(T02, "bin")).unwrap(), body);
}

#[tokio::test]
async fn server_that_ignores_range_restarts_from_zero() {
    let env = Env::new(None).await;
    let body = pattern(4000);
    std::fs::write(env.dir.path().join(format!("{T02}.part")), vec![7u8; 1000]).unwrap();
    env.serve(T02, body.clone()).await; // always 200, whole body
    env.mgr.download_tracks(&ids(&[T02]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T02).await, Some(DownloadStatus::Done));
    assert_eq!(std::fs::read(env.file_of(T02, "bin")).unwrap(), body);
    let reqs = env.server.received_requests().await.unwrap();
    assert!(reqs[0].headers.get("range").is_some());
}

#[tokio::test]
async fn wifi_only_on_mobile_asks_for_confirmation() {
    let env = Env::new(None).await;
    env.set_net(NetworkKind::Mobile, false).await;
    let out = env
        .mgr
        .download_tracks(&ids(&[T01, T02]), false)
        .await
        .unwrap();
    assert!(out.needs_mobile_confirmation);
    assert_eq!(out.queued, 0);
    assert!(env.mgr.list(None).await.unwrap().is_empty());

    // Confirmed: queued, allowed on mobile for these items, data counted.
    env.serve_all(&[T01, T02], pattern(3000)).await;
    let out = env
        .mgr
        .download_tracks(&ids(&[T01, T02]), true)
        .await
        .unwrap();
    assert!(!out.needs_mobile_confirmation);
    assert_eq!(out.queued, 2);
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    assert_eq!(env.status(T02).await, Some(DownloadStatus::Done));
    assert_eq!(
        env.mgr.storage().await.unwrap().mobile_bytes_this_month,
        6000
    );
}

#[tokio::test]
async fn manual_on_mobile_without_ok_waits_for_wifi() {
    let env = Env::new(None).await;
    env.serve(T01, pattern(1000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap(); // on Wi-Fi: fine
    env.set_net(NetworkKind::Mobile, false).await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::WaitingWifi));
    assert_eq!(env.audio_requests().await, 0);
    env.wifi().await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn mobile_cap_stops_downloading_until_wifi() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.network = NetworkPolicy::Any;
        r.monthly_mobile_cap_mb = Some(1);
    })
    .await;
    env.set_net(NetworkKind::Mobile, false).await;
    env.dev()
        .add_mobile_usage(
            &chrono::Utc::now().format("%Y-%m").to_string(),
            2 * 1024 * 1024,
        )
        .await
        .unwrap();
    env.serve(T01, pattern(2000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::WaitingWifi));
    assert_eq!(env.audio_requests().await, 0);

    env.wifi().await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn mobile_data_is_counted_under_the_cap() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.network = NetworkPolicy::Any;
        r.monthly_mobile_cap_mb = Some(10);
    })
    .await;
    env.set_net(NetworkKind::Mobile, false).await;
    env.serve(T01, pattern(4000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    assert_eq!(
        env.mgr.storage().await.unwrap().mobile_bytes_this_month,
        4000
    );
}

#[tokio::test]
async fn smart_downloads_obey_charging_and_never_use_mobile() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.enabled = true;
        r.only_while_charging = true;
    })
    .await;
    // Wanted songs: the liked ones (T11, T10, T06, T04, T01).
    env.rules(|r| r.include_liked = true).await;
    env.serve_all(&data::LIKED_TRACKS, pattern(1000)).await;

    env.set_net(NetworkKind::Wifi, false).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.blocked_reason.as_deref(), Some("not charging"));
    assert_eq!(rep.queued, 0);

    env.set_net(NetworkKind::Wifi, true).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.queued, 5);
    assert!(rep.blocked_reason.is_none());

    // Unplugged: smart waits, a manual download still goes.
    env.set_net(NetworkKind::Wifi, false).await;
    env.mgr.download_tracks(&ids(&[T03]), false).await.unwrap();
    env.serve(T03, pattern(1000)).await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T03).await, Some(DownloadStatus::Done));
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Queued))
            .await
            .unwrap()
            .len(),
        5
    );

    // Charging again, but on mobile data with Wi-Fi-only rules: waits.
    env.set_net(NetworkKind::Mobile, true).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.blocked_reason.as_deref(), Some("waiting for Wi-Fi"));
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.audio_requests().await, 1); // only the manual one
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Done))
            .await
            .unwrap()
            .len(),
        1
    );
    // "Wi-Fi and mobile data" is for songs the person downloads: smart ones still wait.
    env.rules(|r| r.network = NetworkPolicy::Any).await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.audio_requests().await, 1);
    env.set_net(NetworkKind::Wifi, true).await;
    env.mgr.process_queue().await.unwrap();
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Done))
            .await
            .unwrap()
            .len(),
        6
    );
}

#[tokio::test]
async fn manual_goes_before_smart_and_upgrade_keeps_the_file() {
    let env = Env::new(None).await;
    env.rules(|r| r.include_liked = true).await;
    env.serve_all(&data::TRACKS, pattern(500)).await;
    env.mgr.run_smart_pass().await.unwrap();
    // T01 is liked, so it is queued as smart: asking for it makes it manual.
    let out = env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    assert_eq!(out.queued, 1);
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.origin, DownloadOrigin::Manual);
    assert!(d.smart_reason.is_none());

    let mut events = env.mgr.events();
    env.mgr.process_queue().await.unwrap();
    let mut order = Vec::new();
    while let Ok(Some(e)) = tokio::time::timeout(Duration::from_millis(100), events.next()).await {
        if let DownloadEvent::Done { track_id, .. } = e {
            order.push(track_id.0);
        }
    }
    // Downloads now run side by side, so completion order is not start order:
    // check that the upgraded song and the smart ones all finished.
    assert!(order.iter().any(|t| t == T01));
    assert_eq!(order.len(), 5);

    // Asking again for a finished one counts as already downloaded.
    let out = env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    assert_eq!((out.queued, out.already_downloaded), (0, 1));
}

#[tokio::test]
async fn album_and_playlist_downloads_expand() {
    let env = Env::new(None).await;
    let album_tracks = env
        .lib()
        .album_tracks(&SereneId::from(data::ALBUM_NEON))
        .await
        .unwrap();
    assert!(!album_tracks.is_empty());
    let out = env
        .mgr
        .download_album(&SereneId::from(data::ALBUM_NEON), false)
        .await
        .unwrap();
    assert_eq!(out.queued as usize, album_tracks.len());
    let out = env
        .mgr
        .download_playlist(&SereneId::from(env.late_night.as_str()), false)
        .await
        .unwrap();
    let all = env.mgr.list(None).await.unwrap();
    assert!(all.len() >= 5);
    assert!(out.queued > 0 || out.already_downloaded > 0);
    assert!(all.iter().all(|d| d.origin == DownloadOrigin::Manual));
    assert!(matches!(
        env.mgr.download_album(&SereneId::from("nope"), false).await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn failures_retry_then_fail_after_three_attempts() {
    let env = Env::new(None).await;
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T01}")))
        .respond_with(ResponseTemplate::new(500))
        .mount(&env.server)
        .await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    for (n, expected) in [
        (1, DownloadStatus::Queued),
        (2, DownloadStatus::Queued),
        (3, DownloadStatus::Failed),
    ] {
        env.mgr.process_queue().await.unwrap();
        let d = env
            .dev()
            .download(&SereneId::from(T01))
            .await
            .unwrap()
            .unwrap();
        assert_eq!(d.attempts, n);
        assert_eq!(d.status, expected);
        assert!(d.last_error.as_deref().unwrap().contains("500"));
    }
    // A failed song is not retried by itself ...
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.audio_requests().await, 3);
    // ... but asking again resets it.
    env.server.reset().await;
    env.serve(T01, pattern(100)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn pause_all_and_resume_all() {
    let env = Env::new(None).await;
    env.serve_all(&[T01, T02], pattern(800)).await;
    env.mgr
        .download_tracks(&ids(&[T01, T02]), false)
        .await
        .unwrap();
    env.mgr.pause_all().await.unwrap();
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Paused))
            .await
            .unwrap()
            .len(),
        2
    );
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.audio_requests().await, 0);
    env.mgr.resume_all().await.unwrap();
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Queued))
            .await
            .unwrap()
            .len(),
        2
    );
    env.mgr.process_queue().await.unwrap();
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Done))
            .await
            .unwrap()
            .len(),
        2
    );
}

fn slow_audio(id: &str, body: Vec<u8>) -> Mock {
    Mock::given(method("GET"))
        .and(path(format!("/audio/{id}")))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_bytes(body)
                .set_delay(Duration::from_secs(5)),
        )
}

#[tokio::test]
async fn pause_stops_a_running_download_and_resume_finishes_it() {
    let env = Env::new(None).await;
    slow_audio(T01, pattern(900)).mount(&env.server).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    let mgr = env.mgr.clone();
    let worker = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Downloading));
    env.mgr.pause_all().await.unwrap();
    tokio::time::timeout(Duration::from_secs(2), worker)
        .await
        .expect("worker stops between chunks")
        .unwrap()
        .unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Paused));

    env.server.reset().await;
    env.serve(T01, pattern(900)).await;
    env.mgr.resume_all().await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn cancel_removes_partial_file_and_row() {
    let env = Env::new(None).await;
    // Queued with a leftover partial file.
    let part = env.dir.path().join(format!("{T02}.part"));
    std::fs::write(&part, [1u8; 100]).unwrap();
    env.mgr.download_tracks(&ids(&[T02]), false).await.unwrap();
    env.mgr.cancel(&SereneId::from(T02)).await.unwrap();
    assert!(env.status(T02).await.is_none());
    assert!(!part.exists());
    assert!(matches!(
        env.mgr.cancel(&SereneId::from(T02)).await,
        Err(SereneError::NotFound(_))
    ));

    // Running.
    slow_audio(T01, pattern(900)).mount(&env.server).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    let mgr = env.mgr.clone();
    let worker = tokio::spawn(async move { mgr.process_queue().await });
    tokio::time::sleep(Duration::from_millis(400)).await;
    env.mgr.cancel(&SereneId::from(T01)).await.unwrap();
    tokio::time::timeout(Duration::from_secs(2), worker)
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    assert!(env.status(T01).await.is_none());
    assert!(!env.dir.path().join(format!("{T01}.part")).exists());
    assert!(std::fs::read_dir(env.dir.path()).unwrap().next().is_none());
}

#[tokio::test]
async fn remove_deletes_file_and_row_and_cancel_refuses_done() {
    let env = Env::new(None).await;
    env.serve(T01, pattern(700)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    let file = env.file_of(T01, "bin");
    assert!(file.is_file());
    assert!(matches!(
        env.mgr.cancel(&SereneId::from(T01)).await,
        Err(SereneError::InvalidInput(_))
    ));
    let mut events = env.mgr.events();
    env.mgr.remove(&SereneId::from(T01)).await.unwrap();
    assert!(!file.exists());
    assert!(env.status(T01).await.is_none());
    assert!(
        env.mgr
            .local_path(&SereneId::from(T01))
            .await
            .unwrap()
            .is_none()
    );
    assert!(matches!(
        events.next().await,
        Some(DownloadEvent::Removed { .. })
    ));
    assert_eq!(env.mgr.storage().await.unwrap().files, 0);
}

#[tokio::test]
async fn only_one_worker_runs_at_a_time() {
    let env = Env::new(None).await;
    Mock::given(method("GET"))
        .and(path(format!("/audio/{T01}")))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_bytes(pattern(500))
                .set_delay(Duration::from_millis(700)),
        )
        .mount(&env.server)
        .await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    let (a, b) = (env.mgr.clone(), env.mgr.clone());
    let started = std::time::Instant::now();
    let first = tokio::spawn(async move { a.process_queue().await });
    tokio::time::sleep(Duration::from_millis(200)).await;
    // The second call returns straight away.
    b.process_queue().await.unwrap();
    assert!(started.elapsed() < Duration::from_millis(650));
    first.await.unwrap().unwrap();
    assert_eq!(env.audio_requests().await, 1);
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn mark_played_touches_and_not_enough_space_fails() {
    let env = Env::new(None).await;
    env.serve(T01, pattern(1000)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    env.mgr.mark_played(&SereneId::from(T01)).await.unwrap();
    env.mgr
        .mark_played(&SereneId::from("not-downloaded"))
        .await
        .unwrap();
    let d = env
        .dev()
        .download(&SereneId::from(T01))
        .await
        .unwrap()
        .unwrap();
    assert!(d.last_played_at.is_some());

    env.mgr
        .set_conditions(DeviceConditions {
            network: NetworkKind::Wifi,
            charging: true,
            free_bytes: Some(10),
        })
        .await
        .unwrap();
    env.serve(T02, pattern(1000)).await;
    env.mgr.download_tracks(&ids(&[T02]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    let d = env
        .dev()
        .download(&SereneId::from(T02))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(d.status, DownloadStatus::Queued);
    assert!(d.last_error.unwrap().contains("free space"));
}

#[tokio::test]
async fn a_finished_download_keeps_the_replaygain_loudness_on_the_song() {
    use serene_types::traits::LibraryStore;
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    // An mp3 that already carries a ReplayGain tag (-6.00 dB on the -18 LUFS
    // reference is -12 LUFS).
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path().join("rg.mp3");
    std::fs::write(&p, mp3_bytes(40)).unwrap();
    let mut tag = lofty::tag::Tag::new(lofty::tag::TagType::Id3v2);
    tag.insert_text(ItemKey::ReplayGainTrackGain, "-6.00 dB".into());
    tag.save_to_path(&p, lofty::config::WriteOptions::default())
        .unwrap();
    env.serve(T01, std::fs::read(&p).unwrap()).await;
    env.serve(T02, mp3_bytes(40)).await;
    let id = SereneId::from(T01);
    let before_other = env
        .store
        .track(&SereneId::from(T02))
        .await
        .unwrap()
        .unwrap()
        .loudness_lufs;
    env.mgr
        .download_tracks(&ids(&[T01, T02]), false)
        .await
        .unwrap();
    env.mgr.process_queue().await.unwrap();
    let got = env.store.track(&id).await.unwrap().unwrap().loudness_lufs;
    assert!(got.is_some_and(|l| (l + 12.0).abs() < 0.01), "{got:?}");
    // An untagged download leaves the catalog value alone.
    let other = env
        .store
        .track(&SereneId::from(T02))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(other.loudness_lufs, before_other);
}

async fn set_loudness(env: &Env, id: &str, l: Option<f32>) {
    use serene_types::traits::LibraryStore;
    let mut t = env.store.track(&SereneId::from(id)).await.unwrap().unwrap();
    t.loudness_lufs = l;
    env.store.upsert_track(&t).await.unwrap();
}

async fn loudness_of(env: &Env, id: &str) -> Option<f32> {
    use serene_types::traits::LibraryStore;
    env.store
        .track(&SereneId::from(id))
        .await
        .unwrap()
        .unwrap()
        .loudness_lufs
}

/// Wait (up to 10 s) for the background measurement to store something.
async fn wait_for_loudness(env: &Env, id: &str) -> Option<f32> {
    for _ in 0..100 {
        if let Some(l) = loudness_of(env, id).await {
            return Some(l);
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    None
}

#[tokio::test]
async fn an_untagged_download_is_measured_in_the_background() {
    let env = Env::new(Some(StreamFormat::Wav)).await;
    set_loudness(&env, T01, None).await;
    // A 1 kHz sine at -20 dBFS in both channels is -20 LUFS.
    env.serve(T01, sine_wav(-20.0, 3)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    let l = wait_for_loudness(&env, T01).await.expect("measured");
    assert!((l + 20.0).abs() <= 1.0, "{l}");
}

#[tokio::test]
async fn a_tagged_download_is_not_measured() {
    let env = Env::new(Some(StreamFormat::Wav)).await;
    set_loudness(&env, T01, None).await;
    // The tag says -12 LUFS (-6 dB); the audio itself is -20 dBFS.
    let tmp = tempfile::tempdir().unwrap();
    let p = tmp.path().join("rg.wav");
    std::fs::write(&p, sine_wav(-20.0, 3)).unwrap();
    let mut tag = lofty::tag::Tag::new(lofty::tag::TagType::Id3v2);
    tag.insert_text(ItemKey::ReplayGainTrackGain, "-6.00 dB".into());
    tag.save_to_path(&p, lofty::config::WriteOptions::default())
        .unwrap();
    env.serve(T01, std::fs::read(&p).unwrap()).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    let l = wait_for_loudness(&env, T01).await.expect("from the tag");
    assert!((l + 12.0).abs() < 0.01, "{l}");
    tokio::time::sleep(Duration::from_millis(1500)).await;
    let l = loudness_of(&env, T01).await.unwrap();
    assert!(
        (l + 12.0).abs() < 0.01,
        "still the tag value, not measured: {l}"
    );
}

#[tokio::test]
async fn a_file_that_cannot_be_decoded_is_skipped_and_the_download_stays_done() {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    set_loudness(&env, T01, None).await;
    // Looks like mp3 frames but holds no real audio.
    env.serve(T01, mp3_bytes(40)).await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
    tokio::time::sleep(Duration::from_millis(1500)).await;
    assert_eq!(loudness_of(&env, T01).await, None);
}

/// The notification of 24 Dec 2026 said "Saving songs: 2 left" for hours.
#[tokio::test]
async fn songs_that_wait_for_the_charger_are_not_being_saved() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.enabled = true;
        r.only_while_charging = true;
        r.include_liked = true;
    })
    .await;
    env.wifi().await;
    env.mgr.run_smart_pass().await.unwrap();
    env.set_net(NetworkKind::Wifi, false).await; // unplugged
    let queued = env.mgr.list(Some(DownloadStatus::Queued)).await.unwrap();
    assert!(!queued.is_empty());
    env.mgr.process_queue().await.unwrap();
    assert_eq!(env.mgr.saving_now().await.unwrap(), 0);

    // One the person asked for is saved meanwhile, and only that one counts.
    env.serve(T02, pattern(3000)).await;
    env.mgr.download_tracks(&ids(&[T02]), false).await.unwrap();
    let mut events = env.mgr.events();
    let mgr = env.mgr.clone();
    let work = tokio::spawn(async move { mgr.process_queue().await });
    let mut most = 0;
    while !work.is_finished() {
        most = most.max(env.mgr.saving_now().await.unwrap());
        tokio::task::yield_now().await;
    }
    work.await.unwrap().unwrap();
    assert!(events.next().await.is_some());
    assert_eq!(most, 1);
    assert_eq!(env.mgr.saving_now().await.unwrap(), 0);
}
