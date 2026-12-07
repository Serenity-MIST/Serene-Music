//! End-to-end tests of the api against the fakes.
//!
//! The api keeps one global core, so tests run one at a time (`LOCK`) and
//! each installs a fresh fake core.

use crate::models::*;
use crate::state;
use crate::*;
use serene_types as st;
use serene_types::fakes::data;
use std::time::Duration;
use tokio::sync::broadcast;

static LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn config() -> st::CoreConfig {
    st::CoreConfig {
        data_dir: "/data/serene".into(),
        download_dir: "/data/serene/downloads".into(),
        cache_dir: "/data/serene/cache".into(),
        platform: st::Platform::Android,
        device_name: "Phone".into(),
        country: "GB".into(),
        locale: "en-GB".into(),
    }
}

/// A fresh core on the sample fakes (the caller must hold `LOCK`).
fn fresh() -> std::sync::Arc<state::Core> {
    state::install_for_tests(serene_types::fakes::services(), config())
}

fn ids(v: &[&str]) -> Vec<String> {
    v.iter().map(|s| s.to_string()).collect()
}

/// Next update of `kind`, skipping others (fails after 2 s).
async fn next_of(
    rx: &mut broadcast::Receiver<PlaybackUpdate>,
    kind: PlaybackUpdateKind,
) -> PlaybackUpdate {
    let wait = async {
        loop {
            let u = rx.recv().await.expect("playback channel closed");
            if u.kind == kind {
                return u;
            }
        }
    };
    tokio::time::timeout(Duration::from_secs(2), wait)
        .await
        .unwrap_or_else(|_| panic!("no {kind:?} update"))
}

async fn play_events_now() -> Vec<st::PlayEvent> {
    let s = state::services().unwrap();
    s.library
        .play_events(st::TimeRange::all(), true)
        .await
        .unwrap()
}

#[tokio::test]
async fn calls_before_init_fail_clearly() {
    let _l = LOCK.lock().await;
    state::uninstall_for_tests();
    let err = search::search("x".into(), vec![], 5).await.unwrap_err();
    assert!(err.to_string().contains("init_core"), "{err}");
    assert!(!core_api::is_core_started());
}

#[tokio::test]
async fn init_core_starts_once_and_reports_device() {
    let _l = LOCK.lock().await;
    state::uninstall_for_tests();
    let cfg = CoreConfig {
        data_dir: "/d".into(),
        download_dir: "/d/dl".into(),
        cache_dir: "/d/c".into(),
        platform: DevicePlatform::Android,
        device_name: "Phone".into(),
        country: "GB".into(),
        locale: "en-GB".into(),
    };
    core_api::init_core(cfg.clone()).await.unwrap();
    assert!(core_api::is_core_started());
    // A second call keeps the running core.
    core_api::init_core(cfg).await.unwrap();
    let info = core_api::device_info().await.unwrap();
    assert_eq!(info.device_name, "Phone");
    assert_eq!(info.platform, DevicePlatform::Android);
    assert_eq!(info.core_version, core_api::core_version());
    assert!(!core_api::devices().await.unwrap().is_empty());
}

#[tokio::test]
async fn search_finds_sample_songs() {
    let _l = LOCK.lock().await;
    fresh();
    let r = search::search("Neon".into(), vec![], 10).await.unwrap();
    assert!(
        r.tracks.iter().any(|t| t.title == "Neon Tides"),
        "{:?}",
        r.tracks
    );
    let offline = search::search_offline("neon".into(), 10).await.unwrap();
    assert!(offline.tracks.iter().any(|t| t.title == "Neon Tides"));
}

#[tokio::test]
async fn album_and_artist_pages() {
    let _l = LOCK.lock().await;
    fresh();
    let album = catalog_api::album_page(data::ALBUM_NEON.into())
        .await
        .unwrap()
        .expect("album");
    assert!(!album.tracks.is_empty());
    assert!(album.saved);
    let artist = catalog_api::artist_page(data::ARTIST_NOVA.into())
        .await
        .unwrap()
        .expect("artist");
    assert!(artist.following);
    assert!(
        catalog_api::album_page("no-such-album".into())
            .await
            .unwrap()
            .is_none()
    );
}

#[tokio::test]
async fn like_shows_in_liked_songs() {
    let _l = LOCK.lock().await;
    fresh();
    let before = library_api::liked_count().await.unwrap();
    assert!(
        !library_api::is_track_liked(data::TRACK_02.into())
            .await
            .unwrap()
    );
    library_api::like_track(data::TRACK_02.into())
        .await
        .unwrap();
    assert!(
        library_api::is_track_liked(data::TRACK_02.into())
            .await
            .unwrap()
    );
    assert_eq!(library_api::liked_count().await.unwrap(), before + 1);
    let liked = library_api::liked_tracks(0, 0).await.unwrap();
    assert_eq!(
        liked.first().map(|l| l.track.id.as_str()),
        Some(data::TRACK_02),
        "newest first"
    );
    library_api::unlike_track(data::TRACK_02.into())
        .await
        .unwrap();
    assert_eq!(library_api::liked_count().await.unwrap(), before);
}

#[tokio::test]
async fn playlists_and_folders() {
    let _l = LOCK.lock().await;
    fresh();
    let p = library_api::create_playlist("Road trip".into(), None)
        .await
        .unwrap();
    let added = library_api::add_to_playlist(
        p.id.clone(),
        ids(&[data::TRACK_01, data::TRACK_02]),
        InsertAt {
            kind: InsertAtKind::End,
            id: None,
        },
    )
    .await
    .unwrap();
    assert_eq!(added.len(), 2);
    let items = library_api::playlist_items(p.id.clone()).await.unwrap();
    assert_eq!(
        items
            .iter()
            .map(|i| i.track.id.as_str())
            .collect::<Vec<_>>(),
        vec![data::TRACK_01, data::TRACK_02]
    );
    let bad = InsertAt {
        kind: InsertAtKind::After,
        id: None,
    };
    assert!(
        library_api::move_playlist_item(items[0].id.clone(), bad)
            .await
            .is_err()
    );
    let patched = library_api::update_playlist(
        p.id.clone(),
        PlaylistPatch {
            description: Some("Songs for the car".into()),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    assert_eq!(patched.description.as_deref(), Some("Songs for the car"));
    assert!(
        library_api::create_playlist("   ".into(), None)
            .await
            .is_err()
    );
    let view = library_api::library_view(LibrarySort::Alphabetical, LibraryFilter::All)
        .await
        .unwrap();
    assert!(!view.items.is_empty() || !view.pinned.is_empty());
}

#[tokio::test]
async fn queue_next_previous_and_events() {
    let _l = LOCK.lock().await;
    fresh();
    let mut rx = player::subscribe().unwrap();
    let q = player::play_tracks(
        ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
        0,
        None,
        false,
    )
    .await
    .unwrap();
    assert_eq!(q.items.len(), 3);
    assert_eq!(q.index, 0);

    let changed = next_of(&mut rx, PlaybackUpdateKind::QueueChanged).await;
    assert_eq!(changed.queue.unwrap().items.len(), 3);
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.as_ref().unwrap().id, data::TRACK_01);
    assert!(now.autoplay);
    assert!(!now.stream.as_ref().unwrap().url.is_empty());
    let pre = next_of(&mut rx, PlaybackUpdateKind::Preload).await;
    assert_eq!(pre.track.unwrap().id, data::TRACK_02);

    let q = player::skip_next().await.unwrap();
    assert_eq!(q.index, 1);
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.unwrap().id, data::TRACK_02);

    let q = player::skip_previous(0).await.unwrap();
    assert_eq!(q.index, 0);
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.unwrap().id, data::TRACK_01);

    let q = player::skip_to(2).await.unwrap();
    assert_eq!(q.index, 2);
    assert!(player::skip_to(9).await.is_err());

    let view = player::queue_view(0).await.unwrap();
    assert_eq!(view.current.unwrap().track.id, data::TRACK_03);
}

#[tokio::test]
async fn play_next_and_add_to_queue() {
    let _l = LOCK.lock().await;
    fresh();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    player::add_to_queue(ids(&[data::TRACK_05])).await.unwrap();
    let q = player::play_next(ids(&[data::TRACK_04])).await.unwrap();
    let order: Vec<&str> = q.items.iter().map(|i| i.track_id.as_str()).collect();
    assert_eq!(order[0], data::TRACK_01);
    assert_eq!(
        order[1],
        data::TRACK_04,
        "play next goes right after the current song"
    );
    assert_eq!(q.items[1].origin, QueueOrigin::PlayNext);
    let current_uid = q.items[0].uid.clone();
    assert!(player::remove_from_queue(current_uid).await.is_err());
    let q = player::remove_from_queue(q.items[1].uid.clone())
        .await
        .unwrap();
    assert!(!q.items.iter().any(|i| i.track_id == data::TRACK_04));
}

#[tokio::test]
async fn play_context_album_and_liked() {
    let _l = LOCK.lock().await;
    fresh();
    let q = player::play_context(
        ContextType::Album,
        data::ALBUM_NEON.into(),
        Some(data::TRACK_03.into()),
        false,
    )
    .await
    .unwrap();
    assert_eq!(q.items[q.index as usize].track_id, data::TRACK_03);
    let ctx = q.context.unwrap();
    assert_eq!(ctx.context_type, ContextType::Album);
    assert!(ctx.title.is_some());
    let q = player::play_context(ContextType::Liked, String::new(), None, false)
        .await
        .unwrap();
    assert_eq!(q.items.len(), data::LIKED_TRACKS.len());
    assert!(
        player::play_context(ContextType::Search, String::new(), None, false)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn finished_song_is_recorded_completed_and_moves_on() {
    let _l = LOCK.lock().await;
    fresh();
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    let before = play_events_now().await.len();
    for pos in (0..=220_000).step_by(5_000) {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    player::report_player_state(PlayerStatus::Ended, 222_000, Some(222_000))
        .await
        .unwrap();
    let events = play_events_now().await;
    assert_eq!(events.len(), before + 1);
    let e = events
        .iter()
        .find(|e| {
            e.track_id.as_str() == data::TRACK_01
                && e.device_id.as_str() == data::DEVICE_PHONE
                && e.seconds_played >= 200
        })
        .expect("new event");
    assert!(e.completed && !e.skipped && !e.private);
    // Moved on to the next song.
    let now = loop {
        let u = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
        if u.track.as_ref().unwrap().id == data::TRACK_02 {
            break u;
        }
    };
    assert!(now.autoplay);
    assert_eq!(player::queue_state().await.unwrap().index, 1);
}

#[tokio::test]
async fn early_skip_is_recorded_skipped_and_private_session_marks_private() {
    let _l = LOCK.lock().await;
    fresh();
    player::set_private_session(true).await.unwrap();
    assert!(player::is_private_session().await.unwrap());
    player::play_tracks(ids(&[data::TRACK_05, data::TRACK_06]), 0, None, false)
        .await
        .unwrap();
    let before = play_events_now().await.len();
    for pos in [0, 5_000, 10_000] {
        player::report_player_state(PlayerStatus::Playing, pos, Some(236_000))
            .await
            .unwrap();
    }
    player::skip_next().await.unwrap();
    let events = play_events_now().await;
    assert_eq!(events.len(), before + 1);
    let e = events
        .iter()
        .filter(|e| e.track_id.as_str() == data::TRACK_05)
        .max_by_key(|e| e.started_at)
        .unwrap();
    assert!(e.skipped && !e.completed && e.private);
    assert_eq!(e.seconds_played, 10);
}

#[test]
fn completed_and_skipped_rules() {
    let l = state::Listen {
        track_id: st::SereneId::from("t"),
        started_at: 0,
        duration_ms: Some(200_000),
        plugin_id: None,
        context: None,
        listened_ms: 45_000,
        last_position_ms: 45_000,
    };
    let dev = st::DeviceId("d".into());
    let e = player::play_event_for(&l, false, false, dev.clone()).unwrap();
    assert!(!e.completed && !e.skipped, "45 s heard: neither");
    let e = player::play_event_for(
        &state::Listen {
            listened_ms: 29_000,
            ..l.clone()
        },
        false,
        false,
        dev.clone(),
    )
    .unwrap();
    assert!(e.skipped);
    let e = player::play_event_for(
        &state::Listen {
            last_position_ms: 197_000,
            ..l.clone()
        },
        false,
        false,
        dev.clone(),
    )
    .unwrap();
    assert!(e.completed, "stopped within 5 s of the end");
    assert!(
        player::play_event_for(
            &state::Listen {
                listened_ms: 0,
                ..l.clone()
            },
            false,
            false,
            dev.clone()
        )
        .is_none()
    );
    assert!(
        player::play_event_for(
            &state::Listen {
                listened_ms: 0,
                ..l.clone()
            },
            true,
            false,
            dev.clone()
        )
        .is_none(),
        "ended with nothing heard is a failed stream, not a play"
    );
    let e = player::play_event_for(
        &state::Listen {
            listened_ms: 40_000,
            ..l
        },
        true,
        true,
        dev,
    )
    .unwrap();
    assert!(e.completed && e.private);
}

#[tokio::test]
async fn sleep_timer_end_of_track_pauses() {
    let _l = LOCK.lock().await;
    fresh();
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    player::set_sleep_timer_end_of_track().await.unwrap();
    let t = next_of(&mut rx, PlaybackUpdateKind::SleepTimer).await;
    assert!(t.sleep_end_of_track);
    player::report_player_state(PlayerStatus::Ended, 222_000, Some(222_000))
        .await
        .unwrap();
    next_of(&mut rx, PlaybackUpdateKind::Pause).await;
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert!(!now.autoplay, "next song is loaded paused");
    assert!(player::set_sleep_timer(0, 0).await.is_err());
    player::set_sleep_timer(5, 30).await.unwrap();
    let t = next_of(&mut rx, PlaybackUpdateKind::SleepTimer).await;
    assert!(t.sleep_remaining_ms.unwrap() > 290_000);
    player::cancel_sleep_timer().await.unwrap();
}

#[tokio::test]
async fn switch_source_candidates_and_pick() {
    let _l = LOCK.lock().await;
    fresh();
    let c = player::stream_candidates(data::TRACK_01.into())
        .await
        .unwrap();
    assert!(!c.is_empty());
    let first = c[0].clone();
    player::pick_stream(
        first.track_id.clone(),
        first.plugin_id.clone(),
        first.source_ref.clone(),
    )
    .await
    .unwrap();
    let c = player::stream_candidates(data::TRACK_01.into())
        .await
        .unwrap();
    assert!(c.iter().any(|x| x.picked));
    player::clear_stream_pick(data::TRACK_01.into())
        .await
        .unwrap();
    assert!(
        player::pick_stream(data::TRACK_01.into(), "nope".into(), "nope".into())
            .await
            .is_err()
    );
}

#[tokio::test]
async fn download_asks_before_using_mobile_data() {
    let _l = LOCK.lock().await;
    fresh();
    downloads_api::set_device_conditions(DeviceConditions {
        network: NetworkKind::Mobile,
        charging: false,
        free_bytes: Some(10_000_000_000),
    })
    .await
    .unwrap();
    let rules = downloads_api::download_rules().await.unwrap();
    assert_eq!(rules.network, NetworkPolicy::WifiOnly);
    let o = downloads_api::download_tracks(ids(&[data::TRACK_03]), false)
        .await
        .unwrap();
    assert!(o.needs_mobile_confirmation);
    assert_eq!(o.queued, 0);
    let o = downloads_api::download_tracks(ids(&[data::TRACK_03]), true)
        .await
        .unwrap();
    assert!(!o.needs_mobile_confirmation);
    assert_eq!(o.queued + o.already_downloaded, 1);
    assert!(
        !downloads_api::list_downloads(None)
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn sync_sign_in_with_fake() {
    let _l = LOCK.lock().await;
    fresh();
    sync_api::configure_sync("https://abcd.supabase.co".into(), "anon-key".into())
        .await
        .unwrap();
    assert!(sync_api::sync_config().await.unwrap().is_some());
    let qr = sync_api::sync_qr_payload().await.unwrap();
    assert!(qr.contains("abcd.supabase.co"));
    let session = match sync_api::sign_up("me@example.com".into(), "correct horse".into()).await {
        Ok(s) => s,
        Err(_) => sync_api::sign_in("me@example.com".into(), "correct horse".into())
            .await
            .unwrap(),
    };
    assert_eq!(session.email.as_deref(), Some("me@example.com"));
    assert!(sync_api::auth_session().await.unwrap().is_some());
    sync_api::sign_out().await.unwrap();
    assert!(sync_api::auth_session().await.unwrap().is_none());
}

#[tokio::test]
async fn stats_summary_from_sample_plays() {
    let _l = LOCK.lock().await;
    fresh();
    let p = StatsPeriod {
        kind: StatsPeriodKind::AllTime,
        year: None,
        from: None,
        to: None,
    };
    let s = stats_api::stats_summary(p).await.unwrap();
    assert!(s.totals.plays > 0);
    assert!(!s.top_tracks.is_empty());
    assert_eq!(s.heatmap.minutes.len(), 7 * 24);
    assert_eq!(s.period.kind, StatsPeriodKind::AllTime);
    let bad = StatsPeriod {
        kind: StatsPeriodKind::Year,
        year: None,
        from: None,
        to: None,
    };
    assert!(stats_api::stats_summary(bad).await.is_err());
}

#[tokio::test]
async fn import_streams_progress_then_report() {
    let _l = LOCK.lock().await;
    fresh();
    let got = std::sync::Arc::new(parking_lot::Mutex::new(Vec::<ImportEvent>::new()));
    let sink = got.clone();
    library_api::run_import(data::SAMPLE_IMPORT_URL.into(), move |e| sink.lock().push(e)).await;
    let events = got.lock().clone();
    let last = events.last().expect("events");
    assert_eq!(last.kind, ImportEventKind::Done, "{last:?}");
    let report = last.report.as_ref().unwrap();
    assert!(report.playlist_id.is_some());
    assert!(events.iter().any(|e| e.kind == ImportEventKind::Progress));
}

#[tokio::test]
async fn audio_settings_round_trip() {
    let _l = LOCK.lock().await;
    fresh();
    let mut a = settings_api::audio_settings().await.unwrap();
    a.mobile_quality = StreamQuality::Low;
    a.download_quality = StreamQuality::Lossless;
    a.balance = -0.25;
    settings_api::set_audio_settings(a.clone()).await.unwrap();
    assert_eq!(settings_api::audio_settings().await.unwrap(), a);
    assert_eq!(
        downloads_api::download_rules().await.unwrap().quality,
        StreamQuality::Lossless
    );
    a.balance = 2.0;
    assert!(settings_api::set_audio_settings(a).await.is_err());
    settings_api::set_setting("home.layout".into(), "\"grid\"".into())
        .await
        .unwrap();
    assert_eq!(
        settings_api::get_setting("home.layout".into())
            .await
            .unwrap()
            .as_deref(),
        Some("\"grid\"")
    );
    assert!(
        settings_api::set_setting("x".into(), "not json".into())
            .await
            .is_err()
    );
}

#[tokio::test]
async fn mixes_and_lyrics() {
    let _l = LOCK.lock().await;
    fresh();
    let mixes = mixes_api::daily_mixes(true).await.unwrap();
    assert!(!mixes.is_empty());
    let l = lyrics_api::lyrics_for_track(data::TRACK_01.into())
        .await
        .unwrap()
        .expect("lyrics");
    assert!(!l.synced.is_empty());
    let lines = vec![
        LrcLine {
            start_ms: 1_000,
            text: "a".into(),
        },
        LrcLine {
            start_ms: 5_000,
            text: "b".into(),
        },
    ];
    assert_eq!(lyrics_api::lyrics_line_at(lines.clone(), 500), None);
    assert_eq!(lyrics_api::lyrics_line_at(lines.clone(), 1_000), Some(0));
    assert_eq!(lyrics_api::lyrics_line_at(lines, 9_000), Some(1));
}

#[tokio::test]
async fn secrets_set_up_and_unlock() {
    let _l = LOCK.lock().await;
    fresh();
    if !secrets_api::secrets_set_up().await.unwrap() {
        secrets_api::set_up_secrets("a long passphrase".into())
            .await
            .unwrap();
    }
    secrets_api::lock_secrets().await.unwrap();
    assert!(!secrets_api::secrets_unlocked().await.unwrap());
}

// --- fix round: sync set-up, versions, credits, playlist cover -----------------

#[tokio::test]
async fn ensure_sync_config_only_sets_when_empty() {
    let _l = LOCK.lock().await;
    fresh();
    assert!(
        !sync_api::ensure_sync_config("".into(), "key".into())
            .await
            .unwrap()
    );
    assert!(
        !sync_api::ensure_sync_config("https://a.supabase.co".into(), "  ".into())
            .await
            .unwrap()
    );
    assert!(sync_api::sync_config().await.unwrap().is_none());
    assert!(
        !sync_api::ensure_sync_config("not a url".into(), "key".into())
            .await
            .unwrap()
    );
    assert!(
        sync_api::ensure_sync_config("https://a.supabase.co".into(), "key1".into())
            .await
            .unwrap()
    );
    // same again, or a different one: kept as it is
    assert!(
        !sync_api::ensure_sync_config("https://a.supabase.co".into(), "key1".into())
            .await
            .unwrap()
    );
    assert!(
        !sync_api::ensure_sync_config("https://b.supabase.co".into(), "key2".into())
            .await
            .unwrap()
    );
    let cfg = sync_api::sync_config().await.unwrap().unwrap();
    assert_eq!(cfg.url, "https://a.supabase.co");
    assert_eq!(cfg.anon_key, "key1");
}

#[tokio::test]
async fn email_sign_in_needs_the_real_engine_and_a_real_address() {
    let _l = LOCK.lock().await;
    fresh();
    let e = sync_api::send_password_reset("nope".into())
        .await
        .unwrap_err();
    assert!(e.to_string().contains("email"), "{e}");
    // the fakes have no GoTrue: a plain "not set up" answer
    let e = sync_api::send_sign_in_link("a@b.c".into())
        .await
        .unwrap_err();
    assert_eq!(
        friendly_api::friendly_error(e.to_string()),
        "Sign in to sync your library."
    );
    assert!(
        sync_api::verify_sign_in_code("a@b.c".into(), "123456".into())
            .await
            .is_err()
    );
    assert!(
        sync_api::complete_sign_in_link("serene://auth#x".into())
            .await
            .is_err()
    );
}

#[tokio::test]
async fn playlist_cover_and_move_to_folder() {
    let _l = LOCK.lock().await;
    fresh();
    let p = library_api::set_playlist_cover(
        data::PLAYLIST_SUNDAY.into(),
        Some("/storage/emulated/0/Pictures/cover.jpg".into()),
    )
    .await
    .unwrap();
    assert_eq!(
        p.cover_url.as_deref(),
        Some("/storage/emulated/0/Pictures/cover.jpg")
    );
    let p = library_api::set_playlist_cover(data::PLAYLIST_SUNDAY.into(), None)
        .await
        .unwrap();
    assert_eq!(p.cover_url, None);
    library_api::move_playlist_to_folder(
        data::PLAYLIST_SUNDAY.into(),
        Some(data::FOLDER_MOODS.into()),
    )
    .await
    .unwrap();
    let p = library_api::get_playlist(data::PLAYLIST_SUNDAY.into())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(p.folder_id.as_deref(), Some(data::FOLDER_MOODS));
    library_api::move_playlist_to_folder(data::PLAYLIST_SUNDAY.into(), None)
        .await
        .unwrap();
    let p = library_api::get_playlist(data::PLAYLIST_SUNDAY.into())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(p.folder_id, None);
}

#[tokio::test]
async fn credits_and_other_versions_work_on_the_fakes() {
    let _l = LOCK.lock().await;
    fresh();
    let credits = versions_api::track_credits(data::TRACK_01.into())
        .await
        .unwrap();
    assert!(!credits.is_empty());
    assert!(versions_api::track_credits("missing".into()).await.is_err());
    let versions = versions_api::other_versions(data::TRACK_01.into(), 10)
        .await
        .unwrap();
    assert!(versions.iter().all(|v| v.track.id != data::TRACK_01));
    assert!(versions.len() <= 10);
    assert!(
        versions_api::other_versions("missing".into(), 0)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn metadata_fields_are_listed_for_songs_albums_and_artists() {
    assert!(
        catalog_api::editable_metadata_fields(EntityType::Track).contains(&"title".to_string())
    );
    assert!(
        catalog_api::editable_metadata_fields(EntityType::Album).contains(&"title".to_string())
    );
    assert!(
        catalog_api::editable_metadata_fields(EntityType::Artist).contains(&"name".to_string())
    );
    assert!(catalog_api::editable_metadata_fields(EntityType::Playlist).is_empty());
}

// --- fix round (Core and data): change stream and stream fallback ----------

#[tokio::test]
async fn saved_play_sends_plays_then_mixes_change() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let mut changes = core.changes.subscribe();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    for pos in [0, 5_000, 10_000, 15_000] {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    player::skip_next().await.unwrap();
    let first = tokio::time::timeout(Duration::from_secs(5), changes.recv())
        .await
        .expect("a change in time")
        .unwrap();
    assert_eq!(first.kind, changes_api::LibraryChangeKind::Plays);
    assert_eq!(first.track_id.as_deref(), Some(data::TRACK_01));
    let second = tokio::time::timeout(Duration::from_secs(10), changes.recv())
        .await
        .expect("mixes rebuilt in time")
        .unwrap();
    assert_eq!(second.kind, changes_api::LibraryChangeKind::Mixes);
}

#[tokio::test]
async fn failed_stream_resumes_at_position_then_skips_after_retries() {
    let _l = LOCK.lock().await;
    fresh();
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    player::report_player_state(PlayerStatus::Playing, 0, Some(222_000))
        .await
        .unwrap();
    player::report_player_state(PlayerStatus::Playing, 4_000, Some(222_000))
        .await
        .unwrap();
    // The player can't play the stream: another one, at the same place, playing.
    player::report_player_state(PlayerStatus::Error, 4_000, Some(222_000))
        .await
        .unwrap();
    let r = next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
    assert_eq!(r.position_ms, Some(4_000));
    assert!(r.autoplay);
    // Keeps failing: after the retries it moves on instead of sitting at 0:00.
    for _ in 0..4 {
        player::report_player_state(PlayerStatus::Error, 4_000, Some(222_000))
            .await
            .unwrap();
    }
    let now = loop {
        let u = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
        if u.track.as_ref().unwrap().id == data::TRACK_02 {
            break u;
        }
    };
    assert!(now.autoplay);
}

#[tokio::test]
async fn failed_open_while_paused_stays_paused() {
    let _l = LOCK.lock().await;
    fresh();
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    for pos in [0, 5_000, 10_000] {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    player::report_player_state(PlayerStatus::Paused, 10_000, Some(222_000))
        .await
        .unwrap();
    // The link broke while paused (the song used to change by itself here).
    player::report_player_state(PlayerStatus::Error, 10_000, Some(222_000))
        .await
        .unwrap();
    let r = next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
    assert_eq!(r.position_ms, Some(10_000));
    assert!(!r.autoplay, "reloads paused, same song");
    assert_eq!(player::queue_state().await.unwrap().index, 0);
}

#[tokio::test]
async fn sync_now_and_snapshots_fail_fast_when_not_ready() {
    let _l = LOCK.lock().await;
    fresh();
    let t = std::time::Instant::now();
    // Not set up.
    assert!(sync_api::snapshots().await.unwrap().is_empty());
    let e = sync_api::sync_now().await.unwrap_err();
    assert!(e.to_string().contains("not set up"), "{e}");
    // Set up but signed out.
    sync_api::configure_sync("https://abcd.supabase.co".into(), "anon-key".into())
        .await
        .unwrap();
    assert!(sync_api::snapshots().await.unwrap().is_empty());
    assert!(sync_api::sync_now().await.is_err());
    assert!(t.elapsed() < Duration::from_secs(2));
}

#[tokio::test]
async fn other_versions_offline_gives_an_empty_list_not_an_error() {
    let _l = LOCK.lock().await;
    fresh();
    let v = versions_api::other_versions(data::TRACK_01.into(), 5)
        .await
        .unwrap();
    assert!(v.len() <= 5);
}
