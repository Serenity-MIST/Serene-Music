//! The recently played cache, promotion, expiry, eviction order and the
//! one-time "smart downloads on" step (v0.4.0, C1).

mod common;

use common::*;
use serene_downloads::{meets_promotion, recommended_mb_for_free};
use serene_types::fakes::data;
use serene_types::traits::Downloads;
use serene_types::*;

const DAY: i64 = 86_400_000;
const HOUR: i64 = 3_600_000;
const MB: u64 = 1_000_000;

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

/// The local day `n` days before today.
fn days_ago(n: u64) -> String {
    (chrono::Local::now().date_naive() - chrono::Days::new(n))
        .format("%Y-%m-%d")
        .to_string()
}

fn sid(id: &str) -> SereneId {
    SereneId::from(id)
}

/// A finished smart/manual row with a real file of `size` bytes.
async fn done_row(
    env: &Env,
    id: &str,
    origin: DownloadOrigin,
    reason: Option<&str>,
    size: u64,
    last_played_ago: i64,
) {
    let path = env.file_of(id, "bin");
    std::fs::write(&path, vec![0u8; size as usize]).unwrap();
    let at = now_ms() - last_played_ago;
    env.dev()
        .upsert_download(&DownloadItem {
            track_id: sid(id),
            origin,
            allow_mobile: false,
            smart_reason: reason.map(String::from),
            status: DownloadStatus::Done,
            plugin_id: None,
            source_ref: None,
            file_path: Some(path.to_string_lossy().into_owned()),
            format: None,
            bitrate_kbps: None,
            bytes_total: Some(size),
            bytes_done: size,
            attempts: 1,
            last_error: None,
            requested_at: at,
            completed_at: Some(at),
            last_played_at: Some(at),
        })
        .await
        .unwrap();
}

async fn listen(env: &Env, id: &str, ms: u64, dur: Option<u64>, private: bool, day: &str) {
    env.mgr
        .record_listen_at(&sid(id), ms, dur, private, now_ms(), day)
        .await
        .unwrap();
}

async fn row(env: &Env, id: &str) -> Option<DownloadItem> {
    env.dev().download(&sid(id)).await.unwrap()
}

// ----- promotion rule --------------------------------------------------------

#[test]
fn promotion_three_days_of_three_plays() {
    assert!(meets_promotion(&[3, 3, 3]));
    assert!(meets_promotion(&[5, 3, 4]));
    assert!(!meets_promotion(&[3, 3]));
    // 2 days x 3 plays + 1 day x 2 plays is not enough on its own.
    assert!(!meets_promotion(&[3, 3, 2]));
}

#[test]
fn promotion_four_days_of_two_plays() {
    assert!(meets_promotion(&[2, 2, 2, 2]));
    assert!(!meets_promotion(&[2, 2, 2]));
    // Days with more plays count towards the "at least 2" rule too.
    assert!(meets_promotion(&[3, 3, 2, 2]));
    assert!(!meets_promotion(&[2, 2, 2, 1]));
}

#[test]
fn promotion_eight_days_of_one_play() {
    assert!(meets_promotion(&[1; 8]));
    assert!(!meets_promotion(&[1; 7]));
    assert!(meets_promotion(&[1, 1, 1, 1, 1, 1, 2, 3]));
    assert!(!meets_promotion(&[1, 1, 1, 1, 1, 1, 2]));
    assert!(!meets_promotion(&[]));
    // Many plays on one day do not make a habit.
    assert!(!meets_promotion(&[50]));
}

// ----- recommended size ------------------------------------------------------

#[test]
fn recommended_size_is_ten_percent_within_bounds() {
    assert_eq!(recommended_mb_for_free(0), 2000);
    assert_eq!(recommended_mb_for_free(5_000 * MB), 2000); // 10 % = 500 MB
    assert_eq!(recommended_mb_for_free(20_000 * MB), 2000); // exactly the minimum
    assert_eq!(recommended_mb_for_free(100_000 * MB), 10_000);
    assert_eq!(recommended_mb_for_free(320_000 * MB), 32_000); // exactly the maximum
    assert_eq!(recommended_mb_for_free(2_000_000 * MB), 32_000);
}

#[tokio::test]
async fn recommended_limit_follows_reported_free_space() {
    let env = Env::new(None).await;
    assert_eq!(env.mgr.recommended_limit_mb(), None);
    env.mgr
        .set_conditions(DeviceConditions {
            network: NetworkKind::Wifi,
            charging: true,
            free_bytes: Some(80_000 * MB),
        })
        .await
        .unwrap();
    assert_eq!(env.mgr.recommended_limit_mb(), Some(8000));
}

// ----- the one-time step -----------------------------------------------------

async fn report_free(env: &Env, free_mb: u64) {
    env.mgr
        .set_conditions(DeviceConditions {
            network: NetworkKind::Wifi,
            charging: true,
            free_bytes: Some(free_mb * MB),
        })
        .await
        .unwrap();
}

const FLAG: &str = "downloads.smart_on_v040";

#[tokio::test]
async fn smart_off_is_turned_on_with_the_recommended_size_once() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.enabled = false;
        r.storage_limit_mb = 4096;
        r.include_recent_playlists = true;
        r.include_recent_albums = true;
    })
    .await;
    // Free space unknown: nothing happens yet.
    assert!(env.lib().device_setting(FLAG).await.unwrap().is_none());
    env.mgr.run_smart_pass().await.unwrap();
    assert!(!env.mgr.rules().await.unwrap().enabled);

    report_free(&env, 100_000).await;
    let r = env.mgr.rules().await.unwrap();
    assert!(r.enabled);
    assert_eq!(r.storage_limit_mb, 10_000);
    assert!(!r.include_recent_playlists && !r.include_recent_albums);
    assert!(env.lib().device_setting(FLAG).await.unwrap().is_some());

    // The user turns it off and picks a size: never touched again.
    env.rules(|r| {
        r.enabled = false;
        r.storage_limit_mb = 123;
    })
    .await;
    report_free(&env, 200_000).await;
    env.mgr.run_smart_pass().await.unwrap();
    let r = env.mgr.rules().await.unwrap();
    assert!(!r.enabled);
    assert_eq!(r.storage_limit_mb, 123);
}

#[tokio::test]
async fn smart_on_keeps_the_users_size() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.enabled = true;
        r.storage_limit_mb = 777;
        r.include_recent_playlists = true;
        r.include_recent_albums = true;
    })
    .await;
    report_free(&env, 100_000).await;
    let r = env.mgr.rules().await.unwrap();
    assert!(r.enabled);
    assert_eq!(r.storage_limit_mb, 777);
    assert!(!r.include_recent_playlists && !r.include_recent_albums);
    assert!(env.lib().device_setting(FLAG).await.unwrap().is_some());
}

#[tokio::test]
async fn the_flag_stops_a_new_manager_from_repeating_the_step() {
    let env = Env::new(None).await;
    env.lib()
        .set_device_setting(FLAG, &serde_json::json!(true))
        .await
        .unwrap();
    env.rules(|r| {
        r.enabled = false;
        r.storage_limit_mb = 55;
    })
    .await;
    report_free(&env, 100_000).await;
    let r = env.mgr.rules().await.unwrap();
    assert!(!r.enabled);
    assert_eq!(r.storage_limit_mb, 55);
}

#[test]
fn new_default_rules_have_smart_on_and_no_recent_switches() {
    let d = DownloadRules::default();
    assert!(d.enabled && !d.include_recent_playlists && !d.include_recent_albums);
}

// ----- listens ---------------------------------------------------------------

#[tokio::test]
async fn a_listen_counts_at_30_seconds_or_half_the_song() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "l", 4).await;
    let t = today();
    // 29 s of a 3 minute song: no.
    listen(&env, &ids[0], 29_000, Some(180_000), false, &t).await;
    assert!(row(&env, &ids[0]).await.is_none());
    assert!(
        env.dev()
            .play_days(&sid(&ids[0]), "0000")
            .await
            .unwrap()
            .is_empty()
    );
    // 30 s: yes.
    listen(&env, &ids[1], 30_000, Some(180_000), false, &t).await;
    let d = row(&env, &ids[1]).await.expect("cached");
    assert_eq!(d.origin, DownloadOrigin::Smart);
    assert_eq!(d.smart_reason.as_deref(), Some("cache"));
    assert_eq!(d.status, DownloadStatus::Queued);
    assert!(d.last_played_at.is_some());
    // Half of a 40 s song (20 s): yes. 19 s: no.
    listen(&env, &ids[2], 20_000, Some(40_000), false, &t).await;
    assert!(row(&env, &ids[2]).await.is_some());
    listen(&env, &ids[3], 19_000, Some(40_000), false, &t).await;
    assert!(row(&env, &ids[3]).await.is_none());
    // Unknown duration needs the 30 s.
    listen(&env, &ids[3], 29_999, None, false, &t).await;
    assert!(row(&env, &ids[3]).await.is_none());
}

#[tokio::test]
async fn a_short_listen_only_touches_an_existing_row() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "s", 1).await;
    done_row(
        &env,
        &ids[0],
        DownloadOrigin::Smart,
        Some("liked"),
        10,
        5 * HOUR,
    )
    .await;
    let before = row(&env, &ids[0]).await.unwrap().last_played_at.unwrap();
    listen(&env, &ids[0], 1_000, Some(180_000), false, &today()).await;
    let d = row(&env, &ids[0]).await.unwrap();
    assert!(d.last_played_at.unwrap() > before);
    assert_eq!(d.smart_reason.as_deref(), Some("liked"));
    assert!(
        env.dev()
            .play_days(&sid(&ids[0]), "0000")
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn private_listens_cache_but_never_count_towards_promotion() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "p", 1).await;
    for n in 0..10 {
        listen(&env, &ids[0], 60_000, Some(180_000), true, &days_ago(n)).await;
    }
    let d = row(&env, &ids[0]).await.expect("cached");
    assert_eq!(d.smart_reason.as_deref(), Some("cache"));
    assert!(
        env.dev()
            .play_days(&sid(&ids[0]), "0000")
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn a_cached_song_is_promoted_after_three_days_of_three_plays() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "g", 2).await;
    // Song 0: 3 days x 3 plays.
    for n in 0..3 {
        for _ in 0..3 {
            listen(&env, &ids[0], 60_000, Some(180_000), false, &days_ago(n)).await;
        }
    }
    assert_eq!(
        row(&env, &ids[0]).await.unwrap().smart_reason.as_deref(),
        Some("played")
    );
    // Song 1: 2 days x 3 plays and 1 day x 2 plays stays cached.
    for (n, plays) in [(0, 3), (1, 3), (2, 2)] {
        for _ in 0..plays {
            listen(&env, &ids[1], 60_000, Some(180_000), false, &days_ago(n)).await;
        }
    }
    assert_eq!(
        row(&env, &ids[1]).await.unwrap().smart_reason.as_deref(),
        Some("cache")
    );
}

#[tokio::test]
async fn a_failed_cache_row_is_queued_again_by_a_new_listen() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "f", 1).await;
    listen(&env, &ids[0], 60_000, Some(180_000), false, &today()).await;
    let mut d = row(&env, &ids[0]).await.unwrap();
    d.status = DownloadStatus::Failed;
    d.attempts = 3;
    env.dev().upsert_download(&d).await.unwrap();
    listen(&env, &ids[0], 60_000, Some(180_000), false, &today()).await;
    let d = row(&env, &ids[0]).await.unwrap();
    assert_eq!((d.status, d.attempts), (DownloadStatus::Queued, 0));
}

#[tokio::test]
async fn a_song_already_on_the_device_is_not_cached() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "d", 1).await;
    env.dev()
        .upsert_local_file(&LocalFile {
            path: "/x/a.mp3".into(),
            folder_path: "/x".into(),
            track_id: Some(sid(&ids[0])),
            size: 1,
            mtime: 1,
            tags: LocalTags::default(),
        })
        .await
        .unwrap();
    listen(&env, &ids[0], 60_000, Some(180_000), false, &today()).await;
    assert!(row(&env, &ids[0]).await.is_none());
}

#[tokio::test]
async fn nothing_is_cached_while_smart_downloads_are_off() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "o", 1).await;
    env.rules(|r| r.enabled = false).await;
    listen(&env, &ids[0], 60_000, Some(180_000), false, &today()).await;
    assert!(row(&env, &ids[0]).await.is_none());
}

#[tokio::test]
async fn the_trait_method_uses_the_real_clock() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "r", 1).await;
    env.mgr
        .record_listen(&sid(&ids[0]), 31_000, Some(200_000), false)
        .await
        .unwrap();
    assert_eq!(
        env.dev()
            .play_days(&sid(&ids[0]), &days_ago(1))
            .await
            .unwrap(),
        vec![1]
    );
}

// ----- expiry ----------------------------------------------------------------

#[tokio::test]
async fn cache_expires_after_14_days_and_played_never_does() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "e", 5).await;
    let almost = 14 * DAY - HOUR; // 13 days 23 h
    done_row(
        &env,
        &ids[0],
        DownloadOrigin::Smart,
        Some("cache"),
        10,
        almost,
    )
    .await;
    done_row(
        &env,
        &ids[1],
        DownloadOrigin::Smart,
        Some("cache"),
        10,
        14 * DAY + HOUR,
    )
    .await;
    done_row(
        &env,
        &ids[2],
        DownloadOrigin::Smart,
        Some("played"),
        10,
        40 * DAY,
    )
    .await;
    done_row(&env, &ids[3], DownloadOrigin::Manual, None, 10, 40 * DAY).await;
    // A queued cache row with no last play uses its request time.
    listen(&env, &ids[4], 60_000, Some(180_000), false, &today()).await;
    let mut q = row(&env, &ids[4]).await.unwrap();
    q.last_played_at = None;
    q.requested_at = now_ms() - 15 * DAY;
    env.dev().upsert_download(&q).await.unwrap();

    env.mgr.run_smart_pass().await.unwrap();
    assert!(row(&env, &ids[0]).await.is_some(), "13 d 23 h stays");
    assert!(env.file_of(&ids[0], "bin").is_file());
    assert!(row(&env, &ids[1]).await.is_none(), "14 d 1 h goes");
    assert!(!env.file_of(&ids[1], "bin").exists());
    assert!(row(&env, &ids[2]).await.is_some(), "played never expires");
    assert!(row(&env, &ids[3]).await.is_some(), "manual never expires");
    assert!(row(&env, &ids[4]).await.is_none(), "uses requested_at");
}

#[tokio::test]
async fn a_new_listen_runs_expiry_and_prunes_old_play_days() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "x", 2).await;
    done_row(
        &env,
        &ids[0],
        DownloadOrigin::Smart,
        Some("cache"),
        10,
        20 * DAY,
    )
    .await;
    env.dev()
        .add_play_day(&sid(&ids[0]), &days_ago(20))
        .await
        .unwrap();
    env.dev()
        .add_play_day(&sid(&ids[0]), &days_ago(13))
        .await
        .unwrap();
    listen(&env, &ids[1], 60_000, Some(180_000), false, &today()).await;
    assert!(row(&env, &ids[0]).await.is_none());
    assert_eq!(
        env.dev().play_days(&sid(&ids[0]), "0000").await.unwrap(),
        vec![1],
        "only the day 13 days ago is left"
    );
}

// ----- smart pass ------------------------------------------------------------

#[tokio::test]
async fn the_pass_keeps_queued_cache_and_played_rows() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "k", 2).await;
    listen(&env, &ids[0], 60_000, Some(180_000), false, &today()).await;
    listen(&env, &ids[1], 60_000, Some(180_000), false, &today()).await;
    let mut p = row(&env, &ids[1]).await.unwrap();
    p.smart_reason = Some("played".into());
    env.dev().upsert_download(&p).await.unwrap();
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.wanted, 1, "{rep:?}");
    assert!(row(&env, &ids[0]).await.is_some());
    assert!(row(&env, &ids[1]).await.is_some());
}

#[tokio::test]
async fn recent_playlists_and_albums_are_ignored() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.include_recent_playlists = true;
        r.include_recent_albums = true;
        r.storage_limit_mb = 500;
    })
    .await;
    env.play(
        ContextType::Playlist,
        env.sunday.as_str(),
        data::TRACK_02,
        HOUR,
    )
    .await;
    env.play(ContextType::Album, data::ALBUM_NEON, data::TRACK_01, HOUR)
        .await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!((rep.wanted, rep.queued), (0, 0));
}

#[tokio::test]
async fn a_cached_song_that_is_liked_stays_as_liked() {
    let env = Env::new(None).await;
    env.rules(|r| {
        r.include_liked = true;
        r.storage_limit_mb = 500;
    })
    .await;
    let liked = data::LIKED_TRACKS[0];
    listen(&env, liked, 60_000, Some(180_000), false, &today()).await;
    assert_eq!(
        row(&env, liked).await.unwrap().smart_reason.as_deref(),
        Some("cache")
    );
    env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(
        row(&env, liked).await.unwrap().smart_reason.as_deref(),
        Some("liked")
    );
}

// ----- eviction order --------------------------------------------------------

#[tokio::test]
async fn eviction_takes_cache_first_least_played_then_oldest_never_manual() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "v", 7).await;
    env.rules(|r| r.storage_limit_mb = 2).await; // 2,000,000 bytes
    let size = 400_000;
    // Cache rows: A 1 play, oldest; B 5 plays, older; C 1 play, newer.
    done_row(
        &env,
        &ids[0],
        DownloadOrigin::Smart,
        Some("cache"),
        size,
        5 * HOUR,
    )
    .await;
    done_row(
        &env,
        &ids[1],
        DownloadOrigin::Smart,
        Some("cache"),
        size,
        9 * HOUR,
    )
    .await;
    done_row(
        &env,
        &ids[2],
        DownloadOrigin::Smart,
        Some("cache"),
        size,
        HOUR,
    )
    .await;
    // Another smart song (not wanted: liked switch is off) and a manual one.
    done_row(
        &env,
        &ids[3],
        DownloadOrigin::Smart,
        Some("liked"),
        size,
        30 * HOUR,
    )
    .await;
    done_row(&env, &ids[4], DownloadOrigin::Manual, None, size, 99 * HOUR).await;
    env.dev()
        .add_play_day(&sid(&ids[0]), &today())
        .await
        .unwrap();
    for _ in 0..5 {
        env.dev()
            .add_play_day(&sid(&ids[1]), &today())
            .await
            .unwrap();
    }
    env.dev()
        .add_play_day(&sid(&ids[2]), &today())
        .await
        .unwrap();

    // 2.0 MB used, 2 MB limit: nothing goes.
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 0, "{rep:?}");

    // Add 3 songs' worth of room trouble: limit 1 MB means 3 must go: A, C, B.
    env.rules(|r| r.storage_limit_mb = 1).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 3, "{rep:?}");
    assert_eq!(rep.freed_bytes, 3 * size);
    for gone in [&ids[0], &ids[2], &ids[1]] {
        assert!(row(&env, gone).await.is_none(), "{gone}");
        assert!(!env.file_of(gone, "bin").exists());
    }
    assert!(row(&env, &ids[3]).await.is_some());
    assert!(row(&env, &ids[4]).await.is_some());

    // The unwanted smart song goes before manual ever does.
    env.rules(|r| r.storage_limit_mb = 1).await;
    done_row(
        &env,
        &ids[5],
        DownloadOrigin::Smart,
        Some("cache"),
        size,
        HOUR,
    )
    .await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 1, "{rep:?}");
    assert!(
        row(&env, &ids[5]).await.is_none(),
        "cache before other smart"
    );
    done_row(&env, &ids[6], DownloadOrigin::Manual, None, 900_000, HOUR).await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 1, "{rep:?}");
    assert!(row(&env, &ids[3]).await.is_none());
    assert!(row(&env, &ids[4]).await.is_some());
    assert!(row(&env, &ids[6]).await.is_some());
}

#[tokio::test]
async fn played_songs_count_as_wanted_when_evicting() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "w", 2).await;
    env.rules(|r| r.storage_limit_mb = 1).await;
    // The played song was heard longer ago than the unwanted liked one.
    done_row(
        &env,
        &ids[0],
        DownloadOrigin::Smart,
        Some("played"),
        600_000,
        20 * HOUR,
    )
    .await;
    done_row(
        &env,
        &ids[1],
        DownloadOrigin::Smart,
        Some("liked"),
        600_000,
        HOUR,
    )
    .await;
    let rep = env.mgr.run_smart_pass().await.unwrap();
    assert_eq!(rep.evicted, 1, "{rep:?}");
    assert!(row(&env, &ids[0]).await.is_some());
    assert!(row(&env, &ids[1]).await.is_none());
}

#[tokio::test]
async fn storage_reports_cache_apart_from_smart() {
    let env = Env::new(None).await;
    let ids = add_tracks(&env, "u", 3).await;
    done_row(
        &env,
        &ids[0],
        DownloadOrigin::Smart,
        Some("cache"),
        100,
        HOUR,
    )
    .await;
    done_row(
        &env,
        &ids[1],
        DownloadOrigin::Smart,
        Some("played"),
        200,
        HOUR,
    )
    .await;
    done_row(&env, &ids[2], DownloadOrigin::Manual, None, 400, HOUR).await;
    let u = env.mgr.storage().await.unwrap();
    assert_eq!(
        (u.cache_bytes, u.smart_bytes, u.manual_bytes),
        (100, 200, 400)
    );
}
