mod common;

use common::*;
use serene_types::fakes::data;
use serene_types::traits::Downloads;
use serene_types::*;

const HOUR: i64 = 3_600_000;
const MB: u64 = 1_000_000;

fn done_bytes(list: &[DownloadItem]) -> u64 {
    list.iter()
        .filter(|d| d.status == DownloadStatus::Done)
        .map(|d| d.bytes_total.unwrap())
        .sum()
}

async fn smart_env() -> Env {
    let env = Env::new(Some(StreamFormat::Mp3)).await;
    env.serve_all(&data::TRACKS, mp3_of_size(300_000)).await;
    env.rules(|r| {
        r.enabled = true;
        r.storage_limit_mb = 1;
    })
    .await;
    env
}

#[tokio::test]
async fn smart_wanted_set_stays_within_the_storage_limit() {
    let env = smart_env().await;
    let limit = MB;
    // One manual download first so the size estimate is known (about 300 KB).
    env.mgr.download_tracks(&ids(&[T03]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    // The five liked songs are wanted, newest like first.
    env.rules(|r| r.include_liked = true).await;

    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.wanted, 5);
    assert_eq!(
        rep.queued, 2,
        "only two more 300 KB songs fit in 1 MB: {rep:?}"
    );
    assert!(rep.blocked_reason.is_none());
    env.mgr.process_queue().await.unwrap();

    let all = env.mgr.list(None).await.unwrap();
    assert!(done_bytes(&all) <= limit, "{} > {limit}", done_bytes(&all));
    let smart: Vec<&DownloadItem> = all
        .iter()
        .filter(|d| d.origin == DownloadOrigin::Smart)
        .collect();
    assert_eq!(smart.len(), 2);
    // Highest priority first: the most recently liked.
    let mut got: Vec<&str> = smart.iter().map(|d| d.track_id.as_str()).collect();
    got.sort();
    // The test likes T11 first and T01 last, so T01 and T04 are the newest.
    let mut want = vec![T01, T04];
    want.sort();
    assert_eq!(got, want);
    for d in &smart {
        assert_eq!(d.smart_reason.as_deref(), Some("liked"));
    }
    // The manual one is untouched.
    let manual = env
        .dev()
        .download(&SereneId::from(T03))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(manual.origin, DownloadOrigin::Manual);
    assert_eq!(manual.status, DownloadStatus::Done);
    assert!(env.file_of(T03, "mp3").is_file());

    // A second pass has nothing more that fits and removes nothing.
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.queued, rep.evicted), (0, 0));
    let usage = env.mgr.storage().await.unwrap();
    assert!(usage.manual_bytes + usage.smart_bytes <= usage.limit_bytes);
}

#[tokio::test]
async fn nothing_is_queued_when_even_one_song_would_not_fit() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 5).await; // no done file: 8 MB guess
    env.rules(|r| r.include_liked = true).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), ( 5, 0));
}

#[tokio::test]
async fn eviction_removes_oldest_played_first_and_never_manual() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 50).await;
    env.mgr.download_tracks(&ids(&[T03]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    env.rules(|r| r.include_liked = true).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.queued, 5);
    env.mgr.process_queue().await.unwrap();
    let all = env.mgr.list(Some(DownloadStatus::Done)).await.unwrap();
    assert_eq!(all.len(), 6);

    // T01 played longest ago ... T06 most recently.
    let now = now_ms();
    for (i, t) in [T01, T04, T10, T11, T06].iter().enumerate() {
        env.dev()
            .touch_download(&SereneId::from(*t), now - (5 - i as i64) * HOUR)
            .await
            .unwrap();
    }
    env.rules(|r| r.storage_limit_mb = 1).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 3, "{rep:?}");
    assert!(rep.freed_bytes > 800_000);
    for gone in [T01, T04, T10] {
        assert!(env.status(gone).await.is_none(), "{gone} should be evicted");
        assert!(!env.file_of(gone, "mp3").exists());
    }
    for kept in [T11, T06, T03] {
        assert_eq!(env.status(kept).await, Some(DownloadStatus::Done));
        assert!(env.file_of(kept, "mp3").is_file());
    }
    let all = env.mgr.list(None).await.unwrap();
    assert!(done_bytes(&all) <= MB);

    // Phase 2: a smart song nobody wants any more goes first, even if played last.
    let path = env.file_of(T07_ID, "mp3");
    std::fs::write(&path, vec![0u8; 200_000]).unwrap();
    env.dev()
        .upsert_download(&DownloadItem {
            track_id: SereneId::from(T07_ID),
            origin: DownloadOrigin::Smart,
            allow_mobile: false,
            smart_reason: Some("liked".into()),
            status: DownloadStatus::Done,
            plugin_id: None,
            source_ref: None,
            file_path: Some(path.to_string_lossy().into_owned()),
            format: None,
            bitrate_kbps: None,
            bytes_total: Some(200_000),
            bytes_done: 200_000,
            attempts: 1,
            last_error: None,
            requested_at: now,
            completed_at: Some(now),
            last_played_at: Some(now),
        })
        .await
        .unwrap();
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 1, "{rep:?}");
    assert_eq!(rep.freed_bytes, 200_000);
    assert!(env.status(T07_ID).await.is_none());
    assert!(!path.exists());
    assert_eq!(env.status(T11).await, Some(DownloadStatus::Done));
    assert_eq!(env.status(T03).await, Some(DownloadStatus::Done));
}

const T07_ID: &str = data::TRACK_07;

#[tokio::test]
async fn manual_downloads_alone_over_the_limit_are_never_removed() {
    let env = smart_env().await;
    env.mgr
        .download_tracks(&ids(&[T01, T02, T03, T04]), false)
        .await
        .unwrap();
    env.mgr.process_queue().await.unwrap();
    env.rules(|r| r.include_liked = true).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 0);
    assert_eq!(
        env.mgr
            .list(Some(DownloadStatus::Done))
            .await
            .unwrap()
            .len(),
        4
    );
}

#[tokio::test]
async fn smart_off_reports_and_removes_nothing() {
    let env = smart_env().await;
    env.mgr.download_tracks(&ids(&[T01]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    env.rules(|r| r.enabled = false).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.blocked_reason.as_deref(), Some("smart downloads off"));
    assert_eq!((rep.wanted, rep.queued, rep.evicted), (0, 0, 0));
    assert_eq!(env.status(T01).await, Some(DownloadStatus::Done));
}

#[tokio::test]
async fn queued_smart_songs_no_longer_wanted_are_dropped() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 100).await;
    env.rules(|r| r.include_liked = true).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.queued, 5);
    env.rules(|r| r.include_liked = false).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), (0, 0));
    assert!(env.mgr.list(None).await.unwrap().is_empty());
}

#[tokio::test]
async fn hidden_and_local_songs_are_skipped() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 100).await;
    env.rules(|r| r.include_liked = true).await;
    env.lib()
        .hide(EntityType::Track, &SereneId::from(T04))
        .await
        .unwrap();
    env.dev()
        .upsert_local_file(&LocalFile {
            path: "/x/a.mp3".into(),
            folder_path: "/x".into(),
            track_id: Some(SereneId::from(T06)),
            size: 1,
            mtime: 1,
            tags: LocalTags::default(),
        })
        .await
        .unwrap();
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), (3, 3));
    let mut got: Vec<String> = env
        .mgr
        .list(None)
        .await
        .unwrap()
        .into_iter()
        .map(|d| d.track_id.0)
        .collect();
    got.sort();
    let mut want = vec![T11.to_string(), T10.to_string(), T01.to_string()];
    want.sort();
    assert_eq!(got, want);
}

#[tokio::test]
async fn reasons_cover_liked_and_daily_mixes() {
    let env = smart_env().await;
    env.rules(|r| {
        r.storage_limit_mb = 500;
        r.include_liked = true;
        r.include_daily_mixes = true;
    })
    .await;
    let mix_track = data::TRACKS
        .iter()
        .find(|t| !data::LIKED_TRACKS.contains(t))
        .expect("a track that is not liked");
    let track = env
        .lib()
        .track(&SereneId::from(*mix_track))
        .await
        .unwrap()
        .unwrap();
    env.lib()
        .save_mixes(&[Mix {
            id: "daily:1".into(),
            kind: MixKind::Daily,
            title: "Daily Mix 1".into(),
            subtitle: None,
            artwork_urls: vec![],
            tracks: vec![track],
            albums: vec![],
            generated_at: now_ms(),
        }])
        .await
        .unwrap();
    env.mgr.run_smart_pass().await.unwrap();
    let list = env.mgr.list(None).await.unwrap();
    let reason = |id: &str| {
        list.iter()
            .find(|d| d.track_id.as_str() == id)
            .and_then(|d| d.smart_reason.clone())
    };
    assert_eq!(reason(mix_track), Some("mix:daily:1".to_string()));
    assert_eq!(reason(data::LIKED_TRACKS[0]), Some("liked".to_string()));
    assert_eq!(list.len(), data::LIKED_TRACKS.len() + 1);
}

#[tokio::test]
async fn storage_limit_is_decimal_megabytes() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 4300).await;
    let usage = env.mgr.storage().await.unwrap();
    assert_eq!(usage.limit_bytes, 4_300_000_000);
}
