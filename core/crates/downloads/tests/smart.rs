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
async fn smart_recent_set_stays_within_the_storage_limit() {
    let env = smart_env().await;
    let limit = MB;
    // One manual download first so the size estimate is known (about 300 KB).
    env.mgr.download_tracks(&ids(&[T03]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    // Late-night playlist played most recently, Sunday before it.
    env.play(ContextType::Playlist, env.sunday.as_str(), T02, 2 * HOUR)
        .await;
    env.play(ContextType::Playlist, env.late_night.as_str(), T01, HOUR)
        .await;

    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.wanted, 9);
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
    // Highest priority first: the most recent playlist.
    let mut got: Vec<&str> = smart.iter().map(|d| d.track_id.as_str()).collect();
    got.sort();
    assert_eq!(got, vec![T01, T04]);
    for d in &smart {
        assert_eq!(
            d.smart_reason.as_deref(),
            Some(format!("playlist:{}", env.late_night.as_str()).as_str())
        );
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
    env.play(ContextType::Playlist, env.sunday.as_str(), T02, HOUR)
        .await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), (4, 0));
}

#[tokio::test]
async fn eviction_removes_oldest_played_first_and_never_manual() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 50).await;
    env.mgr.download_tracks(&ids(&[T03]), false).await.unwrap();
    env.mgr.process_queue().await.unwrap();
    env.play(ContextType::Playlist, env.late_night.as_str(), T01, HOUR)
        .await;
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
    env.play(ContextType::Playlist, env.sunday.as_str(), T02, HOUR)
        .await;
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
    env.play(ContextType::Playlist, env.sunday.as_str(), T02, HOUR)
        .await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.queued, 4);
    env.rules(|r| r.include_recent_playlists = false).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), (0, 0));
    assert!(env.mgr.list(None).await.unwrap().is_empty());
}

#[tokio::test]
async fn old_plays_are_outside_the_recent_window() {
    let env = smart_env().await;
    env.rules(|r| {
        r.storage_limit_mb = 100;
        r.recent_days = 7;
    })
    .await;
    env.play(
        ContextType::Playlist,
        env.sunday.as_str(),
        T02,
        9 * 24 * HOUR,
    )
    .await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.wanted, 0);
}

#[tokio::test]
async fn hidden_and_local_songs_are_skipped() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 100).await;
    env.play(ContextType::Playlist, env.sunday.as_str(), T02, HOUR)
        .await;
    env.lib()
        .hide(EntityType::Track, &SereneId::from(data::TRACK_07))
        .await
        .unwrap();
    env.dev()
        .upsert_local_file(&LocalFile {
            path: "/x/a.mp3".into(),
            folder_path: "/x".into(),
            track_id: Some(SereneId::from(data::TRACK_09)),
            size: 1,
            mtime: 1,
            tags: LocalTags::default(),
        })
        .await
        .unwrap();
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), (2, 2));
    let mut got: Vec<String> = env
        .mgr
        .list(None)
        .await
        .unwrap()
        .into_iter()
        .map(|d| d.track_id.0)
        .collect();
    got.sort();
    assert_eq!(
        got,
        vec![data::TRACK_02.to_string(), data::TRACK_12.to_string()]
    );
}

#[tokio::test]
async fn reasons_cover_albums_liked_and_daily_mixes() {
    let env = smart_env().await;
    env.rules(|r| {
        r.storage_limit_mb = 500;
        r.include_liked = true;
        r.include_daily_mixes = true;
    })
    .await;
    env.play(ContextType::Album, data::ALBUM_NEON, T01, HOUR)
        .await;
    let album_ids: Vec<String> = env
        .lib()
        .album_tracks(&SereneId::from(data::ALBUM_NEON))
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id.0)
        .collect();
    let mix_track = data::TRACKS
        .iter()
        .find(|t| !album_ids.iter().any(|a| a == **t) && !data::LIKED_TRACKS.contains(t))
        .expect("a track in neither");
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
    assert_eq!(
        reason(&album_ids[0]),
        Some(format!("album:{}", data::ALBUM_NEON))
    );
    assert_eq!(reason(mix_track), Some("mix:daily:1".to_string()));
    let liked_only = data::LIKED_TRACKS
        .iter()
        .find(|t| !album_ids.iter().any(|a| a == **t))
        .expect("a liked song outside the album");
    assert_eq!(reason(liked_only), Some("liked".to_string()));
}

#[tokio::test]
async fn storage_limit_is_decimal_megabytes() {
    let env = smart_env().await;
    env.rules(|r| r.storage_limit_mb = 4300).await;
    let usage = env.mgr.storage().await.unwrap();
    assert_eq!(usage.limit_bytes, 4_300_000_000);
}
