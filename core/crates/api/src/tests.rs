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

pub(crate) static LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

pub(crate) fn config() -> st::CoreConfig {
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
pub(crate) fn fresh() -> std::sync::Arc<state::Core> {
    state::install_for_tests(serene_types::fakes::services(), config())
}

pub(crate) fn ids(v: &[&str]) -> Vec<String> {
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
    let root = temp_dir("init-core");
    let cfg = CoreConfig {
        data_dir: root.to_string_lossy().into_owned(),
        download_dir: root.join("dl").to_string_lossy().into_owned(),
        cache_dir: root.join("c").to_string_lossy().into_owned(),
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

/// With the real catalog installed, `search` takes the budgeted path, and the
/// streamed engine call ends on the same result (a `StreamSink` can't be built
/// outside the bridge, so the stream is driven through the engine directly).
#[tokio::test]
async fn search_uses_the_budgeted_engine_and_the_stream_ends_on_the_same_result() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let s = state::services().unwrap();
    let engine = std::sync::Arc::new(serene_catalog::CatalogService::new(
        s.library.clone(),
        s.sources.clone(),
    ));
    *core.search_engine.write() = Some(engine.clone());
    let plain = search::search("Neon".into(), vec![], 10).await.unwrap();
    assert!(plain.tracks.iter().any(|t| t.title == "Neon Tides"));
    // An engine that has not answered this search yet: the first one still
    // knows the answers and gives them in one update.
    let engine = serene_catalog::CatalogService::new(s.library.clone(), s.sources.clone());
    let mut updates: Vec<serene_catalog::SearchProgress> = Vec::new();
    let mut emit = |p: serene_catalog::SearchProgress| {
        updates.push(p);
        true
    };
    let kinds = st::SearchKind::ALL.to_vec();
    let (streamed, _) = engine
        .search_progressive(
            "Neon",
            &kinds,
            10,
            Some(serene_catalog::INTERACTIVE_SEARCH_BUDGET),
            Some(&mut emit),
        )
        .await
        .unwrap();
    assert!(updates.len() >= 2 && updates.last().unwrap().done);
    assert!(updates[..updates.len() - 1].iter().all(|u| !u.done));
    let streamed: SearchResults = streamed.into();
    assert_eq!(plain, streamed);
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
        relay_told: false,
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
            relay_told: false,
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
async fn recommended_download_limit_follows_free_space() {
    let _l = LOCK.lock().await;
    fresh();
    assert_eq!(
        downloads_api::recommended_download_limit_mb()
            .await
            .unwrap(),
        None
    );
    // The test core uses the fake Downloads, which never recommends a size;
    // the real maths is covered in the downloads crate (tests/cache.rs).
    downloads_api::set_device_conditions(DeviceConditions {
        network: NetworkKind::Wifi,
        charging: false,
        free_bytes: Some(100_000_000_000),
    })
    .await
    .unwrap();
    assert_eq!(
        downloads_api::recommended_download_limit_mb()
            .await
            .unwrap(),
        None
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
    let seen = playlist_import_api::preview_import(data::SAMPLE_IMPORT_URL.into())
        .await
        .unwrap();
    assert!(seen.total > 0);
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
    let dir = std::env::temp_dir().join(format!("serene-cover-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let mut cfg = config();
    cfg.data_dir = dir.to_string_lossy().into_owned();
    state::install_for_tests(serene_types::fakes::services(), cfg);
    // A picture file is copied into the app's folder; a web address is kept.
    let picked = std::env::temp_dir().join("serene-test-picked-cover.jpg");
    std::fs::write(&picked, [0xFF, 0xD8, 0xFF, 1, 2, 3]).unwrap();
    let p = library_api::set_playlist_cover(
        data::PLAYLIST_SUNDAY.into(),
        Some(picked.to_string_lossy().into_owned()),
    )
    .await
    .unwrap();
    let kept = p.cover_url.clone().unwrap();
    assert!(
        kept.replace('\\', "/")
            .ends_with(&format!("playlist_covers/{}.jpg", data::PLAYLIST_SUNDAY))
    );
    assert_eq!(
        std::fs::read(&kept).unwrap(),
        vec![0xFF, 0xD8, 0xFF, 1, 2, 3]
    );
    let _ = std::fs::remove_file(&picked);
    let p = library_api::set_playlist_cover(
        data::PLAYLIST_SUNDAY.into(),
        Some("cover://lantern".into()),
    )
    .await
    .unwrap();
    assert_eq!(p.cover_url.as_deref(), Some("cover://lantern"));
    let p = library_api::set_playlist_cover(
        data::PLAYLIST_SUNDAY.into(),
        Some("https://example.com/cover.jpg".into()),
    )
    .await
    .unwrap();
    assert_eq!(
        p.cover_url.as_deref(),
        Some("https://example.com/cover.jpg")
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

// --- playlist tools: already imported, update, duplicates, covers ---------------

async fn import_sample() -> String {
    let got = std::sync::Arc::new(parking_lot::Mutex::new(Vec::<ImportEvent>::new()));
    let sink = got.clone();
    library_api::run_import(data::SAMPLE_IMPORT_URL.into(), move |e| sink.lock().push(e)).await;
    let events = got.lock().clone();
    let last = events.last().expect("events");
    assert_eq!(last.kind, ImportEventKind::Done, "{last:?}");
    last.report.as_ref().unwrap().playlist_id.clone().unwrap()
}

#[tokio::test]
async fn imported_playlist_is_found_again_and_updates_only_new_songs() {
    let _l = LOCK.lock().await;
    fresh();
    let none = playlist_tools_api::imported_playlist_for(
        "x".into(),
        None,
        Some(data::SAMPLE_IMPORT_URL.into()),
    )
    .await
    .unwrap();
    assert!(none.is_none());

    let pid = import_sample().await;
    let by_url = playlist_tools_api::imported_playlist_for(
        "any".into(),
        None,
        Some(format!("{}?si=zzz", data::SAMPLE_IMPORT_URL)),
    )
    .await
    .unwrap()
    .expect("found by link");
    assert_eq!(by_url.playlist_id, pid);
    assert!(by_url.song_count > 0);

    let origin = playlist_tools_api::playlist_origin(pid.clone())
        .await
        .unwrap()
        .expect("origin");
    assert!(origin.url.contains("37i9dQZF1DXcBWIGoYBM5M"));
    let by_id = playlist_tools_api::imported_playlist_for(
        origin.plugin_id.clone(),
        Some("37i9dQZF1DXcBWIGoYBM5M".into()),
        None,
    )
    .await
    .unwrap()
    .expect("found by id");
    assert_eq!(by_id.playlist_id, pid);

    let batch = playlist_tools_api::imported_playlists_for(vec![
        playlist_tools_api::PlaylistSourceRef {
            plugin_id: "any".into(),
            source_id: None,
            url: Some(data::SAMPLE_IMPORT_URL.into()),
        },
        playlist_tools_api::PlaylistSourceRef {
            plugin_id: "any".into(),
            source_id: Some("nope".into()),
            url: None,
        },
    ])
    .await
    .unwrap();
    assert!(batch[0].is_some() && batch[1].is_none());

    // Nothing new: everything is skipped.
    let before = library_api::playlist_items(pid.clone()).await.unwrap();
    let r = playlist_tools_api::update_imported_playlist(pid.clone())
        .await
        .unwrap();
    assert_eq!(r.added, 0);
    assert_eq!(r.skipped_existing as usize, before.len());

    // Remove one song: update brings back exactly that one.
    library_api::remove_playlist_items(vec![before[0].id.clone()])
        .await
        .unwrap();
    let r = playlist_tools_api::update_imported_playlist(pid.clone())
        .await
        .unwrap();
    assert_eq!(r.added, 1);
    assert_eq!(r.skipped_existing as usize, before.len() - 1);
    assert_eq!(
        library_api::playlist_items(pid.clone())
            .await
            .unwrap()
            .len(),
        before.len()
    );

    // A deleted playlist is no longer "already imported".
    library_api::delete_playlist(pid).await.unwrap();
    assert!(
        playlist_tools_api::imported_playlist_for(
            "any".into(),
            None,
            Some(data::SAMPLE_IMPORT_URL.into())
        )
        .await
        .unwrap()
        .is_none()
    );
}

#[tokio::test]
async fn update_of_a_hand_made_playlist_fails_clearly() {
    let _l = LOCK.lock().await;
    fresh();
    let p = library_api::create_playlist("Mine".into(), None)
        .await
        .unwrap();
    assert!(
        playlist_tools_api::playlist_origin(p.id.clone())
            .await
            .unwrap()
            .is_none()
    );
    let err = playlist_tools_api::update_imported_playlist(p.id)
        .await
        .unwrap_err();
    assert!(err.to_string().contains("not imported"), "{err}");
}

#[tokio::test]
async fn duplicate_checks_and_covers() {
    let _l = LOCK.lock().await;
    fresh();
    let a = library_api::create_playlist("A".into(), None)
        .await
        .unwrap();
    let b = library_api::create_playlist("B".into(), None)
        .await
        .unwrap();
    let empty = library_api::create_playlist("Empty".into(), None)
        .await
        .unwrap();
    library_api::add_to_playlist(
        a.id.clone(),
        ids(&[data::TRACK_01, data::TRACK_02]),
        end_of_list(),
    )
    .await
    .unwrap();
    library_api::add_to_playlist(b.id.clone(), ids(&[data::TRACK_02]), end_of_list())
        .await
        .unwrap();

    let present = playlist_tools_api::songs_already_in_playlist(
        a.id.clone(),
        ids(&[
            data::TRACK_02,
            data::TRACK_03,
            data::TRACK_02,
            data::TRACK_01,
        ]),
    )
    .await
    .unwrap();
    assert_eq!(present, ids(&[data::TRACK_02, data::TRACK_01]));
    let mut has2 = playlist_tools_api::playlists_containing(data::TRACK_02.into())
        .await
        .unwrap();
    has2.sort();
    // The sample library has "Sunday Morning", which holds TRACK_02 (see
    // `data::SUNDAY_TRACKS`); no sample playlist holds TRACK_03.
    let mut want = vec![
        data::PLAYLIST_SUNDAY.to_string(),
        a.id.clone(),
        b.id.clone(),
    ];
    want.sort();
    assert_eq!(has2, want);
    assert!(
        playlist_tools_api::playlists_containing(data::TRACK_03.into())
            .await
            .unwrap()
            .is_empty()
    );

    let covers = playlist_tools_api::playlist_cover_urls(a.id.clone())
        .await
        .unwrap();
    assert!(covers.len() <= 4);
    let mut uniq = covers.clone();
    uniq.dedup();
    assert_eq!(uniq, covers);
    assert!(covers.iter().all(|u| !u.trim().is_empty()));
    assert!(
        playlist_tools_api::playlist_cover_urls(empty.id)
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn profile_name_and_picture_are_kept_locally() {
    let _l = LOCK.lock().await;
    let dir = std::env::temp_dir().join(format!("serene-profile-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let mut cfg = config();
    cfg.data_dir = dir.to_string_lossy().into_owned();
    let core = state::install_for_tests(serene_types::fakes::services(), cfg);
    let mut changes = core.changes.subscribe();

    let p = profile_api::get_profile().await.unwrap();
    assert_eq!(p.display_name, None);
    assert_eq!(p.avatar_path, None);

    profile_api::set_display_name(Some(format!("  {}  ", "x".repeat(60))))
        .await
        .unwrap();
    let p = profile_api::get_profile().await.unwrap();
    assert_eq!(p.display_name.as_deref(), Some("x".repeat(40).as_str()));
    let change = changes.recv().await.unwrap();
    assert_eq!(change.kind, changes_api::LibraryChangeKind::Profile);

    let src = dir.join("pick.bin");
    std::fs::write(&src, [0x89u8, 0x50, 0x4E, 0x47, 2, 3]).unwrap();
    profile_api::set_avatar(Some(src.to_string_lossy().into_owned()))
        .await
        .unwrap();
    let p = profile_api::get_profile().await.unwrap();
    let saved = p.avatar_path.expect("picture saved");
    assert!(
        saved.ends_with("avatar.png"),
        "the format comes from the bytes: {saved}"
    );
    assert_eq!(
        std::fs::read(&saved).unwrap(),
        vec![0x89, 0x50, 0x4E, 0x47, 2, 3]
    );

    // A JPEG replaces the PNG: only one avatar file is left.
    std::fs::write(&src, [0xFFu8, 0xD8, 0xFF, 1]).unwrap();
    profile_api::set_avatar(Some(src.to_string_lossy().into_owned()))
        .await
        .unwrap();
    assert!(!dir.join("avatar.png").exists());
    assert!(dir.join("avatar.jpg").exists());
    // Not a picture: refused, and the old one stays.
    std::fs::write(&src, b"hello").unwrap();
    assert!(
        profile_api::set_avatar(Some(src.to_string_lossy().into_owned()))
            .await
            .is_err()
    );
    assert!(dir.join("avatar.jpg").exists());

    profile_api::clear_avatar().await.unwrap();
    profile_api::set_display_name(Some("   ".into()))
        .await
        .unwrap();
    let p = profile_api::get_profile().await.unwrap();
    assert_eq!((p.display_name, p.avatar_path), (None, None));
    state::uninstall_for_tests();
}

fn end_of_list() -> InsertAt {
    InsertAt {
        kind: InsertAtKind::End,
        id: None,
    }
}

// --- home extras: pins, on this day, snooze ----------------------------------------

#[tokio::test]
async fn home_pins_limit_order_and_titles() {
    use home_extras_api::*;
    let _l = LOCK.lock().await;
    fresh();
    let p = library_api::create_playlist("Gym".into(), None)
        .await
        .unwrap();
    pin_to_home(PinKind::Playlist, p.id.clone()).await.unwrap();
    pin_to_home(PinKind::Playlist, p.id.clone()).await.unwrap(); // twice: no-op
    pin_to_home(PinKind::Song, data::TRACK_01.into())
        .await
        .unwrap();
    pin_to_home(PinKind::Album, data::ALBUM_NEON.into())
        .await
        .unwrap();
    pin_to_home(PinKind::Artist, data::ARTIST_NOVA.into())
        .await
        .unwrap();
    let pins = home_pins().await.unwrap();
    assert_eq!(pins.len(), 4);
    assert_eq!(pins[0].title, "Gym");
    assert_eq!(pins[1].kind, PinKind::Song);
    assert!(pins.iter().all(|p| !p.title.is_empty()));

    reorder_home_pins(vec![HomePinRef {
        kind: PinKind::Artist,
        id: data::ARTIST_NOVA.into(),
    }])
    .await
    .unwrap();
    let pins = home_pins().await.unwrap();
    assert_eq!(pins[0].kind, PinKind::Artist);
    assert_eq!(pins.len(), 4);

    pin_to_home(PinKind::Song, data::TRACK_02.into())
        .await
        .unwrap();
    pin_to_home(PinKind::Song, data::TRACK_03.into())
        .await
        .unwrap();
    let err = pin_to_home(PinKind::Song, data::TRACK_04.into())
        .await
        .unwrap_err();
    assert_eq!(err.to_string(), "You can pin up to 6.");

    unpin_from_home(PinKind::Song, data::TRACK_03.into())
        .await
        .unwrap();
    assert_eq!(home_pins().await.unwrap().len(), 5);
    pin_to_home(PinKind::Song, data::TRACK_04.into())
        .await
        .unwrap();
    // A deleted playlist drops out of the list.
    library_api::delete_playlist(p.id).await.unwrap();
    assert_eq!(home_pins().await.unwrap().len(), 5);
}

#[tokio::test]
async fn on_this_day_counts_earlier_years_only() {
    use chrono::NaiveDate;
    let _l = LOCK.lock().await;
    let core = fresh();
    let at = |y: i32, m: u32, d: u32| {
        NaiveDate::from_ymd_opt(y, m, d)
            .unwrap()
            .and_hms_opt(12, 0, 0)
            .unwrap()
            .and_utc()
            .timestamp_millis()
    };
    let ev = |track: &str, when: i64, private: bool| st::PlayEvent {
        id: st::SereneId::from(format!("e{when}{track}{private}").as_str()),
        track_id: st::SereneId::from(track),
        device_id: st::DeviceId("dev".into()),
        started_at: when,
        seconds_played: 120,
        track_duration_ms: Some(200_000),
        completed: true,
        skipped: false,
        private,
        context_type: None,
        context_id: None,
        plugin_id: None,
        tz_offset_min: 0,
    };
    let lib = &core.services.library;
    for e in [
        ev(data::TRACK_01, at(2024, 6, 15), false),
        ev(data::TRACK_01, at(2025, 6, 15), false),
        ev(data::TRACK_02, at(2025, 6, 15), false),
        ev(data::TRACK_03, at(2025, 6, 16), false), // other day
        ev(data::TRACK_04, at(2025, 6, 15), true),  // private
        ev(data::TRACK_05, at(2026, 6, 15), false), // this year
    ] {
        lib.record_play(&e).await.unwrap();
    }
    let got = home_extras_api::on_this_day_at(at(2026, 6, 15), 0, 10)
        .await
        .unwrap();
    let ids: Vec<&str> = got.iter().map(|i| i.track.id.as_str()).collect();
    assert_eq!(ids, vec![data::TRACK_01, data::TRACK_02]);
    assert_eq!((got[0].play_count, got[0].year), (2, 2025));
    assert_eq!(got[1].play_count, 1);
    assert_eq!(
        home_extras_api::on_this_day_at(at(2026, 6, 15), 0, 1)
            .await
            .unwrap()
            .len(),
        1
    );
    assert!(
        home_extras_api::on_this_day_at(at(2026, 3, 1), 0, 10)
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn snooze_round_trip_and_mixes_skip_it() {
    let _l = LOCK.lock().await;
    fresh();
    assert!(home_extras_api::snoozed_tracks().await.unwrap().is_empty());
    home_extras_api::snooze_track(data::TRACK_01.into(), 30)
        .await
        .unwrap();
    home_extras_api::snooze_track(data::TRACK_02.into(), 0)
        .await
        .unwrap(); // 0 = the 30 day default
    let list = home_extras_api::snoozed_tracks().await.unwrap();
    assert_eq!(list.len(), 2);
    let now = st::now_ms();
    for s in &list {
        let days = (s.until_ms - now) / 86_400_000;
        assert!((29..=30).contains(&days), "{days}");
    }
    // (That the mixes skip them is tested in the mixes crate: the api fakes
    // use a fake mixes module.) Playing one on purpose still works.
    assert!(
        player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
            .await
            .is_ok()
    );

    home_extras_api::unsnooze_track(data::TRACK_01.into())
        .await
        .unwrap();
    let list = home_extras_api::snoozed_tracks().await.unwrap();
    assert_eq!(list.len(), 1);
    assert_eq!(list[0].track.id, data::TRACK_02);
}

#[tokio::test]
async fn bookmarks_are_saved_listed_in_order_and_removed() {
    let _l = LOCK.lock().await;
    fresh();
    let a = bookmarks_api::add_bookmark(data::TRACK_01.into(), 90_000, Some("  chorus  ".into()))
        .await
        .unwrap();
    bookmarks_api::add_bookmark(data::TRACK_01.into(), 10_000, None)
        .await
        .unwrap();
    bookmarks_api::add_bookmark(data::TRACK_02.into(), 5_000, Some("   ".into()))
        .await
        .unwrap();
    assert_eq!(a.label.as_deref(), Some("chorus"));
    let list = bookmarks_api::bookmarks(data::TRACK_01.into())
        .await
        .unwrap();
    assert_eq!(
        list.iter().map(|b| b.position_ms).collect::<Vec<_>>(),
        vec![10_000, 90_000]
    );
    assert_eq!(
        bookmarks_api::bookmarks(data::TRACK_02.into())
            .await
            .unwrap()[0]
            .label,
        None
    );
    bookmarks_api::remove_bookmark(a.id.clone()).await.unwrap();
    bookmarks_api::remove_bookmark("nope".into()).await.unwrap();
    let list = bookmarks_api::bookmarks(data::TRACK_01.into())
        .await
        .unwrap();
    assert_eq!(list.len(), 1);
    state::uninstall_for_tests();
}

// --- library tools: skip, ratings, smart playlists, age, history, m3u ----------------

#[tokio::test]
async fn skip_in_playlist_and_ratings() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let p = library_api::create_playlist("P".into(), None)
        .await
        .unwrap();
    assert!(
        library_tools_api::skipped_in_playlist(p.id.clone())
            .await
            .unwrap()
            .is_empty()
    );
    library_tools_api::set_skipped_in_playlist(p.id.clone(), data::TRACK_02.into(), true)
        .await
        .unwrap();
    library_tools_api::set_skipped_in_playlist(p.id.clone(), data::TRACK_02.into(), true)
        .await
        .unwrap();
    assert_eq!(
        library_tools_api::skipped_in_playlist(p.id.clone())
            .await
            .unwrap(),
        ids(&[data::TRACK_02])
    );
    // The player helper keeps the tapped song even when it is skipped.
    let all = ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]);
    let (q, start) =
        library_tools_api::without_skipped(&core.services, &p.id, all.clone(), 2).await;
    assert_eq!((q, start), (ids(&[data::TRACK_01, data::TRACK_03]), 1));
    let (q, start) =
        library_tools_api::without_skipped(&core.services, &p.id, all.clone(), 1).await;
    assert_eq!((q.len(), start), (3, 1));
    library_tools_api::set_skipped_in_playlist(p.id.clone(), data::TRACK_02.into(), false)
        .await
        .unwrap();
    assert!(
        library_tools_api::skipped_in_playlist(p.id)
            .await
            .unwrap()
            .is_empty()
    );

    assert_eq!(
        library_tools_api::rating(EntityType::Track, data::TRACK_01.into())
            .await
            .unwrap(),
        None
    );
    library_tools_api::set_rating(EntityType::Track, data::TRACK_01.into(), Some(4))
        .await
        .unwrap();
    library_tools_api::set_rating(EntityType::Album, data::ALBUM_NEON.into(), Some(5))
        .await
        .unwrap();
    assert_eq!(
        library_tools_api::rating(EntityType::Track, data::TRACK_01.into())
            .await
            .unwrap(),
        Some(4)
    );
    let r = library_tools_api::ratings(EntityType::Track).await.unwrap();
    assert_eq!(
        r,
        vec![library_tools_api::RatingEntry {
            id: data::TRACK_01.into(),
            stars: 4
        }]
    );
    assert!(
        library_tools_api::set_rating(EntityType::Track, data::TRACK_01.into(), Some(6))
            .await
            .is_err()
    );
    assert!(
        library_tools_api::set_rating(EntityType::Artist, "x".into(), Some(3))
            .await
            .is_err()
    );
    library_tools_api::set_rating(EntityType::Track, data::TRACK_01.into(), None)
        .await
        .unwrap();
    assert!(
        library_tools_api::ratings(EntityType::Track)
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn smart_playlist_rules_pick_songs() {
    use library_tools_api::{SmartRule, SmartRuleField as F};
    let _l = LOCK.lock().await;
    let core = fresh();
    let lib = &core.services.library;
    let rule = |field, value: &str| SmartRule {
        field,
        value: value.into(),
    };
    assert!(
        library_tools_api::create_smart_playlist("Bad".into(), vec![rule(F::DurationOverS, "abc")])
            .await
            .is_err()
    );
    assert!(
        library_tools_api::create_smart_playlist("None".into(), vec![])
            .await
            .is_err()
    );

    lib.like_track(&st::SereneId::from(data::TRACK_01))
        .await
        .unwrap();
    lib.like_track(&st::SereneId::from(data::TRACK_02))
        .await
        .unwrap();
    library_tools_api::set_rating(EntityType::Track, data::TRACK_01.into(), Some(5))
        .await
        .unwrap();
    library_tools_api::set_rating(EntityType::Track, data::TRACK_02.into(), Some(2))
        .await
        .unwrap();

    let p = library_tools_api::create_smart_playlist(
        "Loved".into(),
        vec![rule(F::Liked, ""), rule(F::RatingAtLeast, "4")],
    )
    .await
    .unwrap();
    let got = library_tools_api::smart_playlist_tracks(p.id.clone())
        .await
        .unwrap();
    assert_eq!(
        got.iter().map(|t| t.id.clone()).collect::<Vec<_>>(),
        vec![data::TRACK_01.to_string()]
    );

    // Change the rules: the same playlist now picks both liked songs.
    library_tools_api::update_smart_playlist(p.id.clone(), vec![rule(F::Liked, "")])
        .await
        .unwrap();
    let got = library_tools_api::smart_playlist_tracks(p.id.clone())
        .await
        .unwrap();
    // The sample library likes `data::LIKED_TRACKS` (5 songs, TRACK_01 among
    // them); we liked TRACK_02 on top, so the playlist holds exactly those 6.
    let sorted_ids = |v: Vec<Track>| {
        let mut x: Vec<String> = v.into_iter().map(|t| t.id).collect();
        x.sort();
        x
    };
    let mut liked_all: Vec<String> = data::LIKED_TRACKS.iter().map(|s| s.to_string()).collect();
    liked_all.push(data::TRACK_02.to_string());
    liked_all.sort();
    assert_eq!(sorted_ids(got), liked_all);
    let stored = library_tools_api::smart_playlist_rules(p.id.clone())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(stored, vec![rule(F::Liked, "")]);

    // Not played in 30 days: nothing was played, so the liked songs qualify.
    library_tools_api::update_smart_playlist(
        p.id.clone(),
        vec![rule(F::Liked, ""), rule(F::NotPlayedWithinDays, "30")],
    )
    .await
    .unwrap();
    // The sample plays (non-private ones count) all fall in the last 30 days.
    let played_set: std::collections::HashSet<String> = data::sample_play_events()
        .iter()
        .filter(|e| !e.private)
        .map(|e| e.track_id.0.clone())
        .collect();
    let want_not: Vec<String> = liked_all
        .iter()
        .filter(|t| !played_set.contains(*t))
        .cloned()
        .collect();
    let want_played: Vec<String> = liked_all
        .iter()
        .filter(|t| played_set.contains(*t))
        .cloned()
        .collect();
    let not_played = library_tools_api::smart_playlist_tracks(p.id.clone())
        .await
        .unwrap();
    assert_eq!(sorted_ids(not_played), want_not);
    // Played within 30 days: the other half of the liked songs.
    library_tools_api::update_smart_playlist(
        p.id.clone(),
        vec![rule(F::Liked, ""), rule(F::PlayedWithinDays, "30")],
    )
    .await
    .unwrap();
    let played = library_tools_api::smart_playlist_tracks(p.id.clone())
        .await
        .unwrap();
    assert_eq!(sorted_ids(played), want_played);

    // Ordinary playlists are not smart.
    let plain = library_api::create_playlist("Plain".into(), None)
        .await
        .unwrap();
    assert!(
        library_tools_api::smart_playlist_rules(plain.id.clone())
            .await
            .unwrap()
            .is_none()
    );
    assert!(
        library_tools_api::smart_playlist_tracks(plain.id)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn listening_age_and_genres() {
    use chrono::NaiveDate;
    let _l = LOCK.lock().await;
    let core = fresh();
    let lib = &core.services.library;
    assert!(
        library_tools_api::listening_age(2025)
            .await
            .unwrap()
            .is_none()
    );
    assert_eq!(library_tools_api::genres_explored(2025).await.unwrap(), 0);

    let mut a = lib
        .track(&st::SereneId::from(data::TRACK_01))
        .await
        .unwrap()
        .unwrap();
    a.release_date = Some("1994-05-01".into());
    a.genres = vec!["Rock".into(), "Grunge".into()];
    lib.upsert_track(&a).await.unwrap();
    let mut b = lib
        .track(&st::SereneId::from(data::TRACK_02))
        .await
        .unwrap()
        .unwrap();
    b.release_date = Some("1998".into());
    b.genres = vec!["rock".into()];
    lib.upsert_track(&b).await.unwrap();
    let mut c = lib
        .track(&st::SereneId::from(data::TRACK_03))
        .await
        .unwrap()
        .unwrap();
    c.release_date = Some("2021-01-01".into());
    c.genres = vec!["Pop".into()];
    lib.upsert_track(&c).await.unwrap();
    let at = NaiveDate::from_ymd_opt(2025, 3, 3)
        .unwrap()
        .and_hms_opt(12, 0, 0)
        .unwrap()
        .and_utc()
        .timestamp_millis();
    for (i, t) in [
        data::TRACK_01,
        data::TRACK_01,
        data::TRACK_02,
        data::TRACK_03,
    ]
    .iter()
    .enumerate()
    {
        lib.record_play(&st::PlayEvent {
            id: st::SereneId::from(format!("age{i}").as_str()),
            track_id: st::SereneId::from(*t),
            device_id: st::DeviceId("dev".into()),
            started_at: at + i as i64,
            seconds_played: 100,
            track_duration_ms: None,
            completed: true,
            skipped: false,
            private: false,
            context_type: None,
            context_id: None,
            plugin_id: None,
            tz_offset_min: 0,
        })
        .await
        .unwrap();
    }
    let age = library_tools_api::listening_age(2025)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(age.peak_decade, 1990);
    assert_eq!(age.median_release_year, 1998);
    let total: f32 = age.share_by_decade.iter().map(|d| d.share).sum();
    assert!((total - 1.0).abs() < 0.001);
    assert_eq!(age.share_by_decade[0].decade, 1990);
    assert!(
        library_tools_api::listening_age(2024)
            .await
            .unwrap()
            .is_none()
    );

    assert_eq!(library_tools_api::genres_explored(2025).await.unwrap(), 3);
    let top = library_tools_api::year_top_genres(2025, 2).await.unwrap();
    assert_eq!(top.len(), 2);
    assert_eq!((top[0].genre.as_str(), top[0].plays), ("Rock", 3));
}

fn temp_dir(tag: &str) -> std::path::PathBuf {
    let d = std::env::temp_dir().join(format!("serene-test-{tag}-{}", st::now_ms()));
    std::fs::create_dir_all(&d).unwrap();
    d
}

#[tokio::test]
async fn import_listening_history_matches_and_does_not_double_count() {
    let _l = LOCK.lock().await;
    fresh();
    // The sample library already holds its own play events (private ones too).
    let before = play_events_now().await.len();
    assert_eq!(before, data::sample_play_events().len());
    let dir = temp_dir("hist");
    let file = dir.join("StreamingHistory0.json");
    std::fs::write(
        &file,
        r#"[
 {"endTime":"2023-05-01 12:30","artistName":"Nova Lights","trackName":"Neon Tides","msPlayed":200000},
 {"endTime":"2023-05-02 12:30","artistName":"Nova Lights","trackName":"Neon Tides","msPlayed":5000},
 {"endTime":"2023-05-03 12:30","artistName":"Nobody Real","trackName":"Not A Song At All","msPlayed":200000}
]"#,
    )
    .unwrap();
    let r = library_tools_api::import_listening_history(file.to_string_lossy().into())
        .await
        .unwrap();
    assert_eq!((r.added, r.skipped, r.unmatched), (1, 1, 1));
    // Again: the play is already there.
    let r = library_tools_api::import_listening_history(dir.to_string_lossy().into())
        .await
        .unwrap();
    assert_eq!((r.added, r.skipped, r.unmatched), (0, 2, 1));
    assert_eq!(play_events_now().await.len(), before + 1);
    assert!(
        library_tools_api::import_listening_history(
            dir.join("missing.json").to_string_lossy().into()
        )
        .await
        .is_err()
    );
    std::fs::write(&file, "not json").unwrap();
    assert!(
        library_tools_api::import_listening_history(file.to_string_lossy().into())
            .await
            .is_err()
    );
    let _ = std::fs::remove_dir_all(&dir);
}

async fn wait_for_lookups() -> crate::history_import_api::HistoryImportProgress {
    let mut p = crate::history_import_api::history_import_progress()
        .await
        .unwrap();
    for _ in 0..100 {
        if !p.running && p.songs_waiting == 0 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        p = crate::history_import_api::history_import_progress()
            .await
            .unwrap();
    }
    p
}

#[tokio::test]
async fn history_import_counts_at_once_then_finds_songs_file_by_file() {
    use crate::history_import_api as hi;
    let _l = LOCK.lock().await;
    fresh();
    let before = play_events_now().await.len();
    // A Spotify download: the files sit in a subfolder; two accounts logged
    // the same play 20 seconds apart.
    let dir = temp_dir("hist2");
    let inner = dir.join("Spotify Extended Streaming History");
    std::fs::create_dir_all(&inner).unwrap();
    std::fs::write(
        inner.join("Streaming_History_Audio_2020.json"),
        r#"[
 {"ts":"2020-05-01T12:30:00Z","master_metadata_track_name":"Neon Tides","master_metadata_album_artist_name":"Nova Lights","ms_played":200000},
 {"ts":"2020-05-02T12:30:00Z","master_metadata_track_name":"Neon Tides","master_metadata_album_artist_name":"Nova Lights","ms_played":5000},
 {"ts":"2020-05-03T12:30:00Z","master_metadata_track_name":"Not A Song At All","master_metadata_album_artist_name":"Nobody Real","ms_played":200000},
 {"ts":"2020-05-03T13:00:00Z","master_metadata_track_name":null,"episode_name":"A podcast","ms_played":900000}
]"#,
    )
    .unwrap();
    let other = dir.join("Streaming_History_Audio_2020_other_account.json");
    std::fs::write(
        &other,
        r#"[{"ts":"2020-05-01T12:30:20Z","master_metadata_track_name":"Neon Tides","master_metadata_album_artist_name":"Nova Lights","ms_played":210000}]"#,
    )
    .unwrap();
    let bad = dir.join("broken.json");
    std::fs::write(&bad, "not json").unwrap();

    let r = hi::start_history_import(vec![
        inner.to_string_lossy().into(),
        other.to_string_lossy().into(),
        bad.to_string_lossy().into(),
    ])
    .await
    .unwrap();
    assert_eq!(
        r,
        hi::HistoryImportStart {
            files_read: 2,
            files_failed: 1,
            plays_saved: 2,
            already_there: 0,
            too_short: 1,
            duplicates: 1,
            not_music: 1,
            // "Neon Tides" is already in the library; only the other is new.
            songs_to_link: 1,
        }
    );
    // Every play counts at once, found or not.
    assert_eq!(play_events_now().await.len(), before + 2);
    let p = wait_for_lookups().await;
    assert_eq!(p.songs_waiting, 0);
    let f2020 = p
        .files
        .iter()
        .find(|f| f.name == "Streaming_History_Audio_2020.json")
        .unwrap();
    // The 2020 file's "Neon Tides" was the same play as the other account's
    // (kept there, as the longer one), so this file holds the other song only.
    assert_eq!(
        (f2020.songs, f2020.songs_found, f2020.songs_not_found),
        (1, 0, 1)
    );
    let other_file = p
        .files
        .iter()
        .find(|f| f.name == "Streaming_History_Audio_2020_other_account.json")
        .unwrap();
    assert_eq!((other_file.plays, other_file.songs_found), (1, 1));
    assert_eq!(play_events_now().await.len(), before + 2);

    // Again (as after reinstalling an update): nothing counts twice.
    let r = hi::start_history_import(vec![dir.to_string_lossy().into()])
        .await
        .unwrap();
    assert_eq!((r.plays_saved, r.already_there, r.songs_to_link), (0, 2, 0));
    assert_eq!(play_events_now().await.len(), before + 2);
    // Earlier files keep their progress after a second import.
    let p = wait_for_lookups().await;
    assert!(
        p.files
            .iter()
            .any(|f| f.name == "Streaming_History_Audio_2020.json")
    );
    // Nothing readable at all is an error.
    assert!(
        hi::start_history_import(vec![bad.to_string_lossy().into()])
            .await
            .is_err()
    );
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn plays_left_waiting_by_1_0_1_move_into_the_history() {
    use crate::history_import_api as hi;
    let _l = LOCK.lock().await;
    fresh();
    let before = play_events_now().await.len();
    let lib = state::core().unwrap().services.library.clone();
    lib.add_pending_plays(&[st::PendingPlay {
        id: crate::library_tools_api::import_event_id(1_600_000_000_000, "Old Song", "Old Band"),
        started_at: 1_600_000_000_000,
        title: "Old Song".into(),
        artist: "Old Band".into(),
        ms_played: Some(200_000),
    }])
    .await
    .unwrap();
    hi::resume_history_import().await.unwrap();
    let p = wait_for_lookups().await;
    assert_eq!(play_events_now().await.len(), before + 1);
    assert_eq!(lib.pending_counts().await.unwrap().plays, 0);
    assert!(
        p.files
            .iter()
            .any(|f| f.name == "Earlier import" && f.plays == 1)
    );
}

#[tokio::test]
async fn import_m3u_file() {
    let _l = LOCK.lock().await;
    fresh();
    let dir = temp_dir("m3u");
    std::fs::write(
        dir.join("Road Trip.m3u"),
        "#EXTM3U\n#EXTINF:200,Nova Lights - Neon Tides\nsongs/missing.mp3\nhttp://example.com/x.mp3\n#EXTINF:1,Nobody - Nothing Here\nnone.mp3\n",
    )
    .unwrap();
    let p = library_tools_api::import_m3u(dir.join("Road Trip.m3u").to_string_lossy().into())
        .await
        .unwrap();
    assert_eq!(p.name, "Road Trip");
    assert_eq!(p.track_count, 1);
    assert!(
        library_tools_api::import_m3u(dir.join("nope.m3u").to_string_lossy().into())
            .await
            .is_err()
    );

    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn local_tracks_and_folder_tree() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let dev = &core.services.device_store;
    let lib = &core.services.library;
    assert!(
        library_tools_api::local_tracks(None)
            .await
            .unwrap()
            .is_empty()
    );
    let put = |path: &str, track: &str| {
        let dev = dev.clone();
        let (path, track) = (path.to_string(), track.to_string());
        async move {
            dev.upsert_local_file(&st::LocalFile {
                path,
                folder_path: "/music".into(),
                track_id: Some(st::SereneId::from(track.as_str())),
                size: 1,
                mtime: 1,
                tags: Default::default(),
            })
            .await
            .unwrap();
        }
    };
    put("/music/rock/a.mp3", data::TRACK_01).await;
    put("/music/rock/live/b.mp3", data::TRACK_02).await;
    put("/music/pop/c.mp3", data::TRACK_03).await;
    let _ = lib; // tracks come from the sample library

    let all = library_tools_api::local_tracks(None).await.unwrap();
    assert_eq!(
        all.iter().map(|t| t.path.as_str()).collect::<Vec<_>>(),
        vec![
            "/music/pop/c.mp3",
            "/music/rock/a.mp3",
            "/music/rock/live/b.mp3"
        ]
    );
    assert_eq!(all[1].folder_path, "/music/rock");
    let rock = library_tools_api::local_tracks(Some("/music/rock".into()))
        .await
        .unwrap();
    assert_eq!(rock.len(), 2); // subfolder included
    assert_eq!(
        library_tools_api::local_tracks(Some("/music/ro".into()))
            .await
            .unwrap()
            .len(),
        0
    );

    let tree = library_tools_api::local_folders_tree().await.unwrap();
    let get = |p: &str| {
        tree.iter()
            .find(|n| n.path == p)
            .map(|n| (n.name.clone(), n.track_count))
    };
    assert_eq!(get("/music"), Some(("music".into(), 3)));
    assert_eq!(get("/music/rock"), Some(("rock".into(), 2)));
    assert_eq!(get("/music/rock/live"), Some(("live".into(), 1)));
    assert_eq!(get("/music/pop"), Some(("pop".into(), 1)));
    assert_eq!(tree.len(), 4);
}

#[tokio::test]
async fn history_edit_pages_removes_and_groups_by_day() {
    use chrono::NaiveDate;
    let _l = LOCK.lock().await;
    let core = fresh();
    let lib = &core.services.library;
    let at = |d: u32, h: u32| {
        NaiveDate::from_ymd_opt(2030, 1, d)
            .unwrap()
            .and_hms_opt(h, 0, 0)
            .unwrap()
            .and_utc()
            .timestamp_millis()
    };
    let ev = |id: &str, track: &str, when: i64, private: bool, tz: i32, secs: u32| st::PlayEvent {
        id: st::SereneId::from(id),
        track_id: st::SereneId::from(track),
        device_id: st::DeviceId("dev".into()),
        started_at: when,
        seconds_played: secs,
        track_duration_ms: None,
        completed: true,
        skipped: false,
        private,
        context_type: None,
        context_id: None,
        plugin_id: None,
        tz_offset_min: tz,
    };
    // Far in the future, so the sample plays never mix in.
    for e in [
        ev("h1", data::TRACK_01, at(10, 12), false, 0, 100),
        ev("h2", data::TRACK_02, at(11, 12), false, 0, 50),
        ev("h3", data::TRACK_03, at(12, 12), false, 0, 20),
        ev("h4", data::TRACK_04, at(13, 12), true, 0, 999), // private
        // 23:30 UTC on the 14th is already the 15th at +60 minutes.
        ev(
            "h5",
            data::TRACK_05,
            at(14, 23) + 30 * 60_000,
            false,
            60,
            10,
        ),
    ] {
        lib.record_play(&e).await.unwrap();
    }
    // Three at the very same time, longer ago than one read goes back.
    let same = at(1, 0) - 90 * 86_400_000;
    for id in ["t1", "t2", "t3"] {
        lib.record_play(&ev(id, data::TRACK_06, same, false, 0, 5))
            .await
            .unwrap();
    }
    let tied = history_edit_api::recent_plays(2, Some(at(1, 0)))
        .await
        .unwrap();
    assert_eq!(tied.len(), 3, "the next page would skip the third");
    let after = history_edit_api::recent_plays(2, Some(same)).await.unwrap();
    assert!(after.iter().all(|p| !p.play_id.starts_with('t')));
    history_edit_api::delete_play("t1".into()).await.unwrap();
    history_edit_api::delete_play("t2".into()).await.unwrap();
    history_edit_api::delete_play("t3".into()).await.unwrap();

    let from = at(1, 0);
    let page1 = history_edit_api::recent_plays(2, Some(at(30, 0)))
        .await
        .unwrap();
    assert_eq!(
        page1.iter().map(|p| p.play_id.as_str()).collect::<Vec<_>>(),
        vec!["h5", "h3"]
    );
    assert!(!page1[0].title.is_empty());
    let page2 = history_edit_api::recent_plays(2, Some(page1[1].played_at_ms))
        .await
        .unwrap();
    assert_eq!(
        page2.iter().map(|p| p.play_id.as_str()).collect::<Vec<_>>(),
        vec!["h2", "h1"]
    );
    // Older than h1 there are only the sample library's own plays.
    let page3 = history_edit_api::recent_plays(2, Some(page2[1].played_at_ms))
        .await
        .unwrap();
    assert_eq!(page3.len(), 2);
    assert!(
        page3
            .iter()
            .all(|p| p.played_at_ms < page2[1].played_at_ms && !p.play_id.starts_with('h'))
    );

    let days = history_edit_api::plays_by_day(from, at(30, 0))
        .await
        .unwrap();
    assert_eq!(
        days,
        vec![
            history_edit_api::DayPlays {
                day: "2030-01-10".into(),
                plays: 1,
                seconds: 100
            },
            history_edit_api::DayPlays {
                day: "2030-01-11".into(),
                plays: 1,
                seconds: 50
            },
            history_edit_api::DayPlays {
                day: "2030-01-12".into(),
                plays: 1,
                seconds: 20
            },
            history_edit_api::DayPlays {
                day: "2030-01-15".into(),
                plays: 1,
                seconds: 10
            },
        ]
    );

    history_edit_api::delete_play("h3".into()).await.unwrap();
    history_edit_api::delete_play("h3".into()).await.unwrap(); // twice is fine
    let page = history_edit_api::recent_plays(3, Some(at(30, 0)))
        .await
        .unwrap();
    assert_eq!(
        page.iter().map(|p| p.play_id.as_str()).collect::<Vec<_>>(),
        vec!["h5", "h2", "h1"]
    );
    let days = history_edit_api::plays_by_day(from, at(30, 0))
        .await
        .unwrap();
    assert_eq!(days.len(), 3);
    assert!(days.iter().all(|d| d.day != "2030-01-12"));
}

fn queue_ids(q: &QueueState) -> Vec<String> {
    q.items.iter().map(|i| i.track_id.clone()).collect()
}

#[tokio::test]
async fn playing_a_playlist_leaves_out_its_skipped_songs() {
    let _l = LOCK.lock().await;
    fresh();
    library_tools_api::set_skipped_in_playlist("pl-1".into(), data::TRACK_02.into(), true)
        .await
        .unwrap();
    let ctx = PlayContext {
        context_type: ContextType::Playlist,
        context_id: Some("pl-1".into()),
        title: None,
    };
    let q = player::play_tracks(
        ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
        0,
        Some(ctx),
        false,
    )
    .await
    .unwrap();
    assert_eq!(queue_ids(&q), ids(&[data::TRACK_01, data::TRACK_03]));
    state::uninstall_for_tests();
}

#[tokio::test]
async fn several_play_next_songs_stay_in_the_order_added() {
    let _l = LOCK.lock().await;
    fresh();
    player::play_tracks(
        ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
        0,
        None,
        false,
    )
    .await
    .unwrap();
    player::play_next(ids(&[data::TRACK_05])).await.unwrap();
    player::play_next(ids(&[data::TRACK_06])).await.unwrap();
    let q = player::play_next(ids(&[data::TRACK_07, data::TRACK_08]))
        .await
        .unwrap();
    assert_eq!(
        queue_ids(&q),
        ids(&[
            data::TRACK_01,
            data::TRACK_05,
            data::TRACK_06,
            data::TRACK_07,
            data::TRACK_08,
            data::TRACK_02,
            data::TRACK_03
        ])
    );
    state::uninstall_for_tests();
}

#[tokio::test]
async fn repeat_count_replays_the_song_then_moves_on() {
    let _l = LOCK.lock().await;
    fresh();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    player::set_repeat_count(Some(2)).await.unwrap();
    for round in 0..3 {
        let left = player::repeats_left().await.unwrap();
        assert_eq!(left, [Some(2), Some(1), None][round]);
        player::report_player_state(PlayerStatus::Playing, 5_000, Some(222_000))
            .await
            .unwrap();
        player::report_player_state(PlayerStatus::Ended, 222_000, Some(222_000))
            .await
            .unwrap();
        let q = player::queue_state().await.unwrap();
        let want = if round < 2 { 0 } else { 1 };
        assert_eq!(q.index, want, "after ending round {round}");
    }
    state::uninstall_for_tests();
}

#[tokio::test]
async fn skipping_clears_the_repeat_count() {
    let _l = LOCK.lock().await;
    fresh();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    player::set_repeat_count(Some(3)).await.unwrap();
    player::skip_next().await.unwrap();
    assert_eq!(state::core().unwrap().player.lock().repeat_remaining, None);
    state::uninstall_for_tests();
}

#[test]
fn play_count_rule_decides_what_counts_as_a_skip() {
    use player::PlayCountRule as R;
    let v = |s: &str| serde_json::json!(s);
    assert_eq!(R::parse(None), R::Seconds(30));
    assert_eq!(R::parse(Some(&v("seconds:10"))), R::Seconds(10));
    assert_eq!(R::parse(Some(&v("percent:50"))), R::Percent(50));
    assert_eq!(R::parse(Some(&v("percent:0"))), R::Seconds(30));
    assert_eq!(R::parse(Some(&v("nonsense"))), R::Seconds(30));
    let l = state::Listen {
        track_id: st::SereneId::from("t"),
        started_at: 0,
        duration_ms: Some(200_000),
        plugin_id: None,
        context: None,
        listened_ms: 40_000,
        last_position_ms: 40_000,
        relay_told: false,
    };
    let dev = st::DeviceId("d".into());
    let with = |rule| player::play_event_with_rule(&l, false, false, dev.clone(), rule).unwrap();
    assert!(!with(R::Seconds(30)).skipped);
    assert!(with(R::Seconds(60)).skipped, "40 s is under 60 s");
    assert!(with(R::Percent(50)).skipped, "40 s is 20% of 200 s");
    assert!(!with(R::Percent(10)).skipped);
}

#[tokio::test]
async fn suggested_after_queue_does_not_touch_the_queue() {
    let _l = LOCK.lock().await;
    fresh();
    let q = player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    let suggested = player::suggested_after_queue(5).await.unwrap();
    assert!(suggested.len() <= 5);
    assert!(suggested.iter().all(|t| t.id != data::TRACK_01));
    assert_eq!(
        player::queue_state().await.unwrap().items.len(),
        q.items.len()
    );
    state::uninstall_for_tests();
}

// --- start-up delays -------------------------------------------------------

#[tokio::test]
async fn first_mix_rebuild_waits_for_its_start_delay() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let mut rx = core.changes.subscribe();
    let began = std::time::Instant::now();
    changes_api::schedule_mix_rebuild_after(&core, true, Duration::from_millis(400));
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert!(rx.try_recv().is_err(), "rebuilt before its delay");
    let change = tokio::time::timeout(Duration::from_secs(5), rx.recv())
        .await
        .expect("rebuild never finished")
        .unwrap();
    assert_eq!(change.kind, changes_api::LibraryChangeKind::Mixes);
    assert!(began.elapsed() >= Duration::from_millis(400));
}

#[tokio::test]
async fn plays_rebuild_the_mixes_once_in_a_while_and_a_wish_at_once() {
    let _l = LOCK.lock().await;
    let core = fresh();
    changes_api::schedule_mix_rebuild_after(&core, false, Duration::ZERO);
    let rebuilt = async |ms: u64| {
        for _ in 0..ms / 10 {
            if core.mix_rebuild.lock().last.is_some() {
                return true;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        false
    };
    assert!(rebuilt(5000).await);
    changes_api::play_saved(&core, data::TRACK_01);
    let due = core.mix_rebuild.lock().due.unwrap();
    assert!(due > tokio::time::Instant::now() + Duration::from_secs(9 * 60));
    // Something the person did does not wait for that.
    core.mix_rebuild.lock().last = None;
    changes_api::schedule_mix_rebuild_after(&core, false, Duration::from_millis(20));
    assert!(rebuilt(5000).await);
}

#[tokio::test]
async fn quick_changes_to_pins_all_stay() {
    use crate::home_extras_api::{PinKind, pin_to_home};
    let _l = LOCK.lock().await;
    let _core = fresh();
    let (a, b, c) = tokio::join!(
        pin_to_home(PinKind::Song, data::TRACK_01.into()),
        pin_to_home(PinKind::Song, data::TRACK_02.into()),
        pin_to_home(PinKind::Song, data::TRACK_03.into()),
    );
    a.and(b).and(c).unwrap();
    assert_eq!(crate::home_extras_api::home_pins().await.unwrap().len(), 3);
}

#[tokio::test]
async fn the_small_counts_match_the_lists() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let lib = &core.services.library;
    let lists = crate::downloads_api::lists_on_phone().await.unwrap();
    for p in lib.playlists().await.unwrap() {
        let l = lists.iter().find(|l| l.id == p.id.as_str()).unwrap();
        assert_eq!(
            l.total as usize,
            lib.playlist_items(&p.id).await.unwrap().len()
        );
        assert!(l.saved <= l.total);
    }
    let liked = lists.iter().find(|l| l.id.is_empty()).unwrap();
    assert_eq!(liked.total, lib.liked_count().await.unwrap());

    let songs = catalog_api::get_tracks(ids(&[data::TRACK_02, "nobody", data::TRACK_01]))
        .await
        .unwrap();
    assert_eq!(
        songs.iter().map(|t| t.id.as_str()).collect::<Vec<_>>(),
        [data::TRACK_02, data::TRACK_01]
    );

    let top = core
        .services
        .stats
        .top_tracks(st::StatsPeriod::AllTime, 1)
        .await
        .unwrap()
        .remove(0);
    let got = crate::stats_api::play_counts(vec![top.item.id.0.clone()])
        .await
        .unwrap();
    assert_eq!((got.len(), got[0].plays), (1, top.plays));
    let artist = top.item.artists[0].artist_id.to_string();
    assert!(crate::stats_api::artist_play_count(artist).await.unwrap() >= top.plays);
    assert_eq!(
        crate::stats_api::artist_play_count("x".into())
            .await
            .unwrap(),
        0
    );

    // Kept, but counted again once a song was heard.
    let song = top.item.id.to_string();
    let lib = &core.services.library;
    let mut heard = lib
        .play_events(st::TimeRange::all(), false)
        .await
        .unwrap()
        .into_iter()
        .find(|e| e.track_id == top.item.id && !e.skipped)
        .unwrap();
    heard.id = st::SereneId::from("heard-again");
    lib.record_play(&heard).await.unwrap();
    crate::changes_api::plays_imported(&core);
    let again = crate::stats_api::play_counts(vec![song]).await.unwrap();
    assert_eq!(again[0].plays, top.plays + 1);
    // The same numbers as the Stats screen has.
    let artists = core
        .services
        .stats
        .top_artists(st::StatsPeriod::AllTime, 100)
        .await
        .unwrap();
    assert!(!artists.is_empty());
    for a in artists {
        let n = crate::stats_api::artist_play_count(a.item.id.0).await;
        assert_eq!(n.unwrap(), a.plays);
    }
}

#[test]
fn start_delays_are_about_ten_and_eight_seconds() {
    let d = core_api::StartDelays::default();
    assert_eq!(d.mix_rebuild, Duration::from_secs(10));
    assert_eq!(d.first_sync, Duration::from_secs(8));
}

// --- on this day: SQL-light lookup matches the old full scan --------------

/// The old way: every event, filtered in memory.
async fn on_this_day_full_scan(
    lib: &dyn st::traits::LibraryStore,
    today: chrono::NaiveDate,
) -> std::collections::HashMap<String, (u32, i32)> {
    use chrono::{DateTime, Datelike};
    let mut by_track = std::collections::HashMap::new();
    for e in lib.play_events(st::TimeRange::all(), false).await.unwrap() {
        if e.private {
            continue;
        }
        let d = DateTime::from_timestamp_millis(e.started_at + i64::from(e.tz_offset_min) * 60_000)
            .unwrap_or_default()
            .naive_utc()
            .date();
        if d.month() == today.month() && d.day() == today.day() && d.year() < today.year() {
            let x: &mut (u32, i32) = by_track
                .entry(e.track_id.0.clone())
                .or_insert((0, d.year()));
            x.0 += 1;
            x.1 = x.1.max(d.year());
        }
    }
    by_track
}

#[tokio::test]
async fn on_this_day_narrow_lookup_matches_the_full_scan() {
    use chrono::NaiveDate;
    let _l = LOCK.lock().await;
    let core = fresh();
    let lib = &core.services.library;
    let tracks = [
        data::TRACK_01,
        data::TRACK_02,
        data::TRACK_03,
        data::TRACK_04,
    ];
    // Events around 15 June and 29 February, at the edges of the day and in
    // far-apart time zones, in many years, some private.
    let mut n = 0u32;
    let mut add = |lib_events: &mut Vec<st::PlayEvent>, track: &str, ms: i64, tz: i32, private| {
        n += 1;
        lib_events.push(st::PlayEvent {
            id: st::SereneId::from(format!("od{n}").as_str()),
            track_id: st::SereneId::from(track),
            device_id: st::DeviceId("dev".into()),
            started_at: ms,
            seconds_played: 100,
            track_duration_ms: Some(200_000),
            completed: true,
            skipped: false,
            private,
            context_type: None,
            context_id: None,
            plugin_id: None,
            tz_offset_min: tz,
        });
    };
    let utc = |y: i32, m: u32, d: u32, h: u32, mi: u32| {
        NaiveDate::from_ymd_opt(y, m, d)
            .unwrap()
            .and_hms_opt(h, mi, 0)
            .unwrap()
            .and_utc()
            .timestamp_millis()
    };
    let mut events = Vec::new();
    let mut i = 0usize;
    for year in [2019, 2020, 2022, 2024, 2025] {
        for (m, d) in [(6, 15), (6, 14), (6, 16), (2, 29), (2, 28), (3, 1)] {
            if NaiveDate::from_ymd_opt(year, m, d).is_none() {
                continue;
            }
            for (h, mi, tz) in [
                (0, 5, 0),
                (23, 50, 0),
                (23, 30, 840),
                (0, 30, -720),
                (12, 0, 60),
            ] {
                i += 1;
                add(
                    &mut events,
                    tracks[i % 4],
                    utc(year, m, d, h, mi),
                    tz,
                    i % 7 == 0,
                );
            }
        }
    }
    for e in &events {
        lib.record_play(e).await.unwrap();
    }
    for today in [
        NaiveDate::from_ymd_opt(2026, 6, 15).unwrap(),
        NaiveDate::from_ymd_opt(2026, 6, 14).unwrap(),
        NaiveDate::from_ymd_opt(2028, 2, 29).unwrap(),
        NaiveDate::from_ymd_opt(2026, 3, 1).unwrap(),
        NaiveDate::from_ymd_opt(2025, 6, 15).unwrap(),
        NaiveDate::from_ymd_opt(2026, 1, 1).unwrap(),
    ] {
        let want = on_this_day_full_scan(lib.as_ref(), today).await;
        let got = home_extras_api::plays_on_day_of_earlier_years(lib.as_ref(), today)
            .await
            .unwrap();
        assert_eq!(got, want, "for {today}");
    }
    // The fixture really exercises the lookup.
    let busy = home_extras_api::plays_on_day_of_earlier_years(
        lib.as_ref(),
        NaiveDate::from_ymd_opt(2026, 6, 15).unwrap(),
    )
    .await
    .unwrap();
    assert!(busy.values().map(|v| v.0).sum::<u32>() > 10);
}

/// A retry must not get the link the source cached before the stall: the
/// cached entries for that stream are dropped, other songs' are kept.
#[tokio::test]
async fn dropping_a_cached_stream_link_forces_a_fresh_one() {
    let _l = LOCK.lock().await;
    let s = serene_types::fakes::services();
    let stream = |origin| st::ResolvedStream {
        track_id: data::TRACK_01.into(),
        url: "https://old.example/a".into(),
        origin,
        plugin_id: data::PLUGIN_DEEZER.into(),
        source_ref: "vid1".into(),
        format: None,
        bitrate_kbps: None,
        sample_rate_hz: None,
        expires_at: None,
        headers: Default::default(),
        loudness_lufs: None,
        quality: st::StreamQuality::High,
    };
    let old = serde_json::json!({"url": "https://old.example/a"});
    for key in ["stream:vid1:normal", "stream:vid1:high", "stream:vid2:high"] {
        s.plugin_store
            .cache_set(data::PLUGIN_DEEZER, key, &old, 3600)
            .await
            .unwrap();
    }
    // A local file has no plugin link to drop.
    crate::player::drop_cached_stream(
        s.plugin_store.as_ref(),
        &stream(st::StreamOrigin::LocalFile),
    )
    .await;
    assert!(
        s.plugin_store
            .cache_get(data::PLUGIN_DEEZER, "stream:vid1:high")
            .await
            .unwrap()
            .is_some()
    );
    crate::player::drop_cached_stream(s.plugin_store.as_ref(), &stream(st::StreamOrigin::Remote))
        .await;
    for key in ["stream:vid1:normal", "stream:vid1:high"] {
        assert!(
            s.plugin_store
                .cache_get(data::PLUGIN_DEEZER, key)
                .await
                .unwrap()
                .is_none(),
            "{key}"
        );
    }
    assert!(
        s.plugin_store
            .cache_get(data::PLUGIN_DEEZER, "stream:vid2:high")
            .await
            .unwrap()
            .is_some()
    );
}

// --- changes pulled from other devices (sync) -------------------------------

#[test]
fn remote_tables_map_to_change_kinds() {
    let fx = changes_api::remote_effects(&["play_events"]);
    assert!(fx.plays && fx.rebuild_mixes && !fx.likes && !fx.profile);
    let fx = changes_api::remote_effects(&["likes", "playlists"]);
    assert!(fx.likes && fx.rebuild_mixes && !fx.plays);
    let fx = changes_api::remote_effects(&["tracks"]);
    assert!(fx.rebuild_mixes && !fx.plays && !fx.likes);
    // Sources only: still a `Synced`, but no mix rebuild.
    let fx = changes_api::remote_effects(&["repos", "plugins", "plugin_settings"]);
    assert_eq!(fx, changes_api::RemoteEffects::default());
}

#[tokio::test]
async fn burst_of_remote_changes_sends_one_synced_and_one_mixes() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let mut rx = core.changes.subscribe();
    let tables = |t: &[&str]| t.iter().map(|s| s.to_string()).collect::<Vec<_>>();
    let (debounce, mix) = (Duration::from_millis(200), Duration::from_millis(300));
    for t in [&["play_events"][..], &["likes"], &["playlists", "tracks"]] {
        changes_api::remote_changes(&core, &tables(t), debounce, mix);
    }
    let mut kinds = Vec::new();
    let end = tokio::time::Instant::now() + Duration::from_secs(8);
    while tokio::time::Instant::now() < end {
        match tokio::time::timeout(Duration::from_millis(1500), rx.recv()).await {
            Ok(Ok(c)) => {
                if c.kind == changes_api::LibraryChangeKind::Synced {
                    assert_eq!(
                        c.tables,
                        vec!["likes", "play_events", "playlists", "tracks"]
                    );
                }
                kinds.push(c.kind);
                if kinds.contains(&changes_api::LibraryChangeKind::Mixes) {
                    break;
                }
            }
            _ => break,
        }
    }
    use changes_api::LibraryChangeKind as K;
    let count = |k: K| kinds.iter().filter(|x| **x == k).count();
    assert_eq!(count(K::Synced), 1, "{kinds:?}");
    assert_eq!(count(K::Plays), 1, "{kinds:?}");
    assert_eq!(count(K::Likes), 1, "{kinds:?}");
    assert_eq!(count(K::Mixes), 1, "{kinds:?}");
    // Sources-only pull: Synced, and no rebuild.
    changes_api::remote_changes(&core, &tables(&["repos"]), debounce, mix);
    let c = tokio::time::timeout(Duration::from_secs(3), rx.recv())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(c.kind, K::Synced);
    assert_eq!(c.tables, vec!["repos"]);
    tokio::time::sleep(Duration::from_millis(800)).await;
    assert!(rx.try_recv().is_err(), "no mix rebuild for sources");
}

#[test]
fn identical_library_changes_have_different_seq() {
    use changes_api::{LibraryChange, LibraryChangeKind as K};
    let a = LibraryChange::new(K::Synced, None, vec!["likes".into()]);
    let b = LibraryChange::new(K::Synced, None, vec!["likes".into()]);
    assert_eq!((a.kind, &a.tables), (b.kind, &b.tables));
    assert_ne!(a.seq, b.seq);
    assert!(b.seq > a.seq);
}

// ---------------------------------------------------------------------------
// A network drop never skips a song
// ---------------------------------------------------------------------------

/// The fake matcher, except that `resolve` / `resolve_excluding` first follow
/// a script of results (`Some(error)` = fail, `None` = work), then `fallback`.
struct Scripted {
    inner: std::sync::Arc<dyn st::traits::Matcher>,
    script: std::sync::Mutex<std::collections::VecDeque<Option<st::SereneError>>>,
    fallback: std::sync::Mutex<Option<st::SereneError>>,
}

impl Scripted {
    fn next(&self) -> Option<st::SereneError> {
        let mut q = self.script.lock().unwrap();
        match q.pop_front() {
            Some(step) => step,
            None => self.fallback.lock().unwrap().clone(),
        }
    }
    fn set_fallback(&self, e: Option<st::SereneError>) {
        *self.fallback.lock().unwrap() = e;
    }
}

#[async_trait::async_trait]
impl st::traits::Matcher for Scripted {
    async fn candidates(&self, t: &st::Track) -> st::Result<Vec<st::StreamCandidate>> {
        self.inner.candidates(t).await
    }
    async fn resolve(&self, t: &st::Track, q: st::StreamQuality) -> st::Result<st::ResolvedStream> {
        match self.next() {
            Some(e) => Err(e),
            None => self.inner.resolve(t, q).await,
        }
    }
    async fn resolve_excluding(
        &self,
        t: &st::Track,
        q: st::StreamQuality,
        _exclude: &[(String, String)],
    ) -> st::Result<st::ResolvedStream> {
        self.resolve(t, q).await
    }
    async fn refresh_if_expiring(
        &self,
        s: &st::ResolvedStream,
        margin_ms: i64,
    ) -> st::Result<st::ResolvedStream> {
        self.inner.refresh_if_expiring(s, margin_ms).await
    }
    async fn pick(&self, c: &st::StreamCandidate) -> st::Result<()> {
        self.inner.pick(c).await
    }
    async fn clear_pick(&self, id: &st::SereneId) -> st::Result<()> {
        self.inner.clear_pick(id).await
    }
    fn score(&self, t: &st::Track, c: &st::ProviderTrack) -> f32 {
        self.inner.score(t, c)
    }
    async fn match_imported(&self, i: &st::ImportedTrack) -> st::Result<Option<(st::Track, f32)>> {
        self.inner.match_imported(i).await
    }
    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(st::ImportProgress) + Send + Sync>>,
    ) -> st::Result<st::ImportReport> {
        self.inner.import_playlist(url, progress).await
    }
}

/// A fresh fake core whose matcher follows a script; internet probe: reachable.
fn fresh_scripted(script: Vec<Option<st::SereneError>>) -> std::sync::Arc<Scripted> {
    let mut svc = serene_types::fakes::services();
    let sc = std::sync::Arc::new(Scripted {
        inner: svc.matcher.clone(),
        script: std::sync::Mutex::new(script.into()),
        fallback: std::sync::Mutex::new(None),
    });
    svc.matcher = sc.clone();
    state::install_for_tests(svc, config());
    player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    sc
}

/// Every `Error` message sent so far.
fn drain_errors(rx: &mut broadcast::Receiver<PlaybackUpdate>) -> Vec<String> {
    let mut out = Vec::new();
    loop {
        match rx.try_recv() {
            Ok(u) if u.kind == PlaybackUpdateKind::Error => out.extend(u.message),
            Ok(_) | Err(broadcast::error::TryRecvError::Lagged(_)) => {}
            Err(_) => return out,
        }
    }
}

async fn start_playing_at_4s() -> broadcast::Receiver<PlaybackUpdate> {
    let rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    for pos in [0, 4_000] {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    rx
}

async fn player_error() {
    player::report_player_state(PlayerStatus::Error, 4_000, Some(222_000))
        .await
        .unwrap();
}

#[tokio::test]
async fn online_but_timing_out_waits_and_resumes_the_same_song_and_position() {
    let _l = LOCK.lock().await;
    let sc = fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    drain_errors(&mut rx);
    // The phone says Wi-Fi, but every source times out / fails DNS / resets.
    let drops = [
        st::SereneError::plugin("ytm", st::PluginErrorCode::Timeout, "x"),
        st::SereneError::plugin(
            "ytm",
            st::PluginErrorCode::Script,
            "dns error: failed to lookup",
        ),
        st::SereneError::plugin(
            "ytm",
            st::PluginErrorCode::Script,
            "connection reset by peer",
        ),
        st::SereneError::Network("getting your sources".into()),
    ];
    for e in drops.iter().cycle().take(8) {
        sc.set_fallback(Some(e.clone()));
        player_error().await;
    }
    // Resolving again from the app (its backoff) keeps waiting too.
    player::resume_playback(true).await.unwrap();
    let errors = drain_errors(&mut rx);
    assert_eq!(errors.len(), 9, "{errors:?}");
    assert!(
        errors.iter().all(|m| m == player::WAITING_FOR_NETWORK),
        "{errors:?}"
    );
    assert_eq!(player::queue_state().await.unwrap().index, 0);
    // The source works again: the same song, at the same place.
    sc.set_fallback(None);
    player::resume_playback(true).await.unwrap();
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.as_ref().unwrap().id, data::TRACK_01);
    assert_eq!(now.position_ms, Some(4_000));
    assert!(drain_errors(&mut rx).is_empty());
}

#[tokio::test]
async fn no_source_with_no_internet_waits_even_when_the_phone_says_wifi() {
    let _l = LOCK.lock().await;
    let sc = fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    drain_errors(&mut rx);
    // Wi-Fi without internet: the player fails, and the matcher folds every
    // source's failure into "no source".
    player::PROBE_OVERRIDE.store(2, std::sync::atomic::Ordering::SeqCst);
    sc.set_fallback(Some(st::SereneError::NoStream("Song".into())));
    for _ in 0..6 {
        player_error().await;
    }
    player::resume_playback(true).await.unwrap();
    let errors = drain_errors(&mut rx);
    assert_eq!(errors.len(), 7, "{errors:?}");
    assert!(
        errors.iter().all(|m| m == player::WAITING_FOR_NETWORK),
        "{errors:?}"
    );
    assert_eq!(player::queue_state().await.unwrap().index, 0);
    // The internet is back: it plays the same song at the same position.
    player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    sc.set_fallback(None);
    player::resume_playback(true).await.unwrap();
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.as_ref().unwrap().id, data::TRACK_01);
    assert_eq!(now.position_ms, Some(4_000));
}

/// The 24 Dec 2026 log: a song without a good match, and the app's word for
/// the connection stuck on "none" while the internet worked.
#[tokio::test]
async fn a_song_without_a_match_is_skipped_when_the_app_wrongly_says_no_network() {
    let _l = LOCK.lock().await;
    let sc = fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    drain_errors(&mut rx);
    *state::core().unwrap().network.write() = st::NetworkKind::None;
    sc.script
        .lock()
        .unwrap()
        .push_back(Some(st::SereneError::NoStream("Song".into())));
    // What the app does while it waits, and when it starts.
    player::resume_playback(true).await.unwrap();
    let mut skipped = false;
    let now = loop {
        let u = rx.try_recv().expect("the next song starts");
        match u.kind {
            PlaybackUpdateKind::Error => {
                let m = u.message.unwrap();
                assert!(
                    m.starts_with("Couldn't play") && m.ends_with(", skipped"),
                    "{m}"
                );
                skipped = true;
            }
            PlaybackUpdateKind::NowPlaying => break u,
            _ => {}
        }
    };
    assert!(skipped, "the person is told why");
    assert_eq!(now.track.unwrap().id, data::TRACK_02);
    assert_eq!(now.position_ms, None, "not at the skipped song's place");
}

#[tokio::test]
async fn a_queue_of_songs_without_a_match_stays_put_while_the_internet_is_out() {
    let _l = LOCK.lock().await;
    let sc = fresh_scripted(vec![]);
    sc.set_fallback(Some(st::SereneError::NoStream("Song".into())));
    player::PROBE_OVERRIDE.store(2, std::sync::atomic::Ordering::SeqCst);
    let mut rx = player::subscribe().unwrap();
    // Whatever the app says about the network, right or wrong.
    for kind in [st::NetworkKind::None, st::NetworkKind::Mobile] {
        *state::core().unwrap().network.write() = kind;
        player::play_tracks(
            ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
            0,
            None,
            false,
        )
        .await
        .unwrap();
        for _ in 0..5 {
            player::resume_playback(true).await.unwrap();
        }
        assert_eq!(player::queue_state().await.unwrap().index, 0);
        assert_eq!(
            drain_errors(&mut rx),
            vec![player::WAITING_FOR_NETWORK.to_string(); 6]
        );
    }
    player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
}

#[tokio::test]
async fn a_definite_failure_four_times_skips_with_the_song_name() {
    let _l = LOCK.lock().await;
    fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    let title = state::services()
        .unwrap()
        .catalog
        .track(&data::TRACK_01.into())
        .await
        .unwrap()
        .unwrap()
        .title;
    drain_errors(&mut rx);
    // The internet is fine, but the player can't play what it is given.
    for _ in 0..3 {
        player_error().await;
    }
    assert_eq!(player::queue_state().await.unwrap().index, 0);
    assert!(drain_errors(&mut rx).is_empty());
    player_error().await;
    assert_eq!(
        drain_errors(&mut rx),
        vec![format!("Couldn't play {title}, skipped")]
    );
    assert_eq!(player::queue_state().await.unwrap().index, 1);
}

#[tokio::test]
async fn three_songs_in_a_row_that_nothing_plays_stop_the_music_and_say_why() {
    let _l = LOCK.lock().await;
    fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    let more = [
        data::TRACK_01,
        data::TRACK_02,
        data::TRACK_03,
        data::TRACK_04,
    ];
    player::play_tracks(ids(&more), 0, None, false)
        .await
        .unwrap();
    drain_errors(&mut rx);
    for _ in 0..12 {
        player_error().await;
    }
    let errors = drain_errors(&mut rx);
    assert_eq!(errors.len(), 3, "{errors:?}");
    assert_eq!(errors[2], player::SOURCES_REFUSE);
    // It stays on the third song instead of running through the queue.
    assert_eq!(player::queue_state().await.unwrap().index, 2);
}

#[tokio::test]
async fn network_failures_between_definite_ones_do_not_count() {
    let _l = LOCK.lock().await;
    let timeout = || {
        Some(st::SereneError::plugin(
            "ytm",
            st::PluginErrorCode::Timeout,
            "x",
        ))
    };
    let reset = || Some(st::SereneError::Network("connection reset".into()));
    // Resolve results for the player errors, in order: only the three
    // working ones are definite failures (the player failed on what it got).
    let sc = fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    drain_errors(&mut rx);
    // The player errors, each with the resolve result it meets. Drops (2nd,
    // 4th, 6th) neither count nor skip; the three others do count.
    for step in [None, timeout(), None, reset(), None, timeout()] {
        sc.set_fallback(step);
        player_error().await;
    }
    let errors = drain_errors(&mut rx);
    // Three drops waited; nothing was skipped; still the same song.
    let waits = errors
        .iter()
        .filter(|m| *m == player::WAITING_FOR_NETWORK)
        .count();
    assert_eq!((waits, errors.len()), (3, 3), "{errors:?}");
    assert_eq!(player::queue_state().await.unwrap().index, 0);
    // The fourth definite failure (not the seventh error of any kind) skips.
    sc.set_fallback(None);
    player_error().await;
    let errors = drain_errors(&mut rx);
    assert!(
        errors.iter().any(|m| m.ends_with(", skipped")),
        "{errors:?}"
    );
    assert_eq!(player::queue_state().await.unwrap().index, 1);
}

// ---------------------------------------------------------------------------
// Fast start: prepared streams, preview_stream, TrackChanging, record_listen
// ---------------------------------------------------------------------------

/// A matcher that counts what it is asked, can be slow, and can shorten the
/// life of the links it gives out.
struct CountingMatcher {
    inner: std::sync::Arc<dyn st::traits::Matcher>,
    resolved: parking_lot::Mutex<Vec<String>>,
    excluding: parking_lot::Mutex<Vec<String>>,
    delay_ms: u64,
    expires_in_ms: Option<i64>,
    /// Only one source exists: asking with exclusions finds nothing.
    single_source: std::sync::atomic::AtomicBool,
    /// The next this-many `resolve` calls fail with NoStream.
    fail_first: std::sync::atomic::AtomicUsize,
    /// Every `resolve` fails with this while set.
    fail_always: parking_lot::Mutex<Option<st::SereneError>>,
}

impl CountingMatcher {
    fn count(&self, track_id: &str) -> usize {
        self.resolved
            .lock()
            .iter()
            .filter(|t| t.as_str() == track_id)
            .count()
    }
}

#[async_trait::async_trait]
impl st::traits::Matcher for CountingMatcher {
    async fn candidates(&self, track: &st::Track) -> st::Result<Vec<st::StreamCandidate>> {
        self.inner.candidates(track).await
    }
    async fn resolve(
        &self,
        track: &st::Track,
        quality: st::StreamQuality,
    ) -> st::Result<st::ResolvedStream> {
        use std::sync::atomic::Ordering::SeqCst;
        self.resolved.lock().push(track.id.to_string());
        if self.delay_ms > 0 {
            tokio::time::sleep(Duration::from_millis(self.delay_ms)).await;
        }
        let left = self.fail_first.load(SeqCst);
        if left > 0 {
            self.fail_first.store(left - 1, SeqCst);
            return Err(st::SereneError::NoStream(track.title.clone()));
        }
        if let Some(e) = self.fail_always.lock().clone() {
            return Err(e);
        }
        let mut s = self.inner.resolve(track, quality).await?;
        if let Some(ms) = self.expires_in_ms {
            s.expires_at = Some(st::now_ms() + ms);
        }
        Ok(s)
    }
    async fn resolve_excluding(
        &self,
        track: &st::Track,
        quality: st::StreamQuality,
        exclude: &[(String, String)],
    ) -> st::Result<st::ResolvedStream> {
        self.excluding.lock().push(track.id.to_string());
        if self.single_source.load(std::sync::atomic::Ordering::SeqCst) && !exclude.is_empty() {
            return Err(st::SereneError::NoStream(track.title.clone()));
        }
        self.inner.resolve_excluding(track, quality, exclude).await
    }
    async fn refresh_if_expiring(
        &self,
        stream: &st::ResolvedStream,
        margin_ms: i64,
    ) -> st::Result<st::ResolvedStream> {
        self.inner.refresh_if_expiring(stream, margin_ms).await
    }
    async fn pick(&self, candidate: &st::StreamCandidate) -> st::Result<()> {
        self.inner.pick(candidate).await
    }
    async fn clear_pick(&self, track_id: &st::SereneId) -> st::Result<()> {
        self.inner.clear_pick(track_id).await
    }
    fn score(&self, track: &st::Track, candidate: &st::ProviderTrack) -> f32 {
        self.inner.score(track, candidate)
    }
    async fn match_imported(
        &self,
        item: &st::ImportedTrack,
    ) -> st::Result<Option<(st::Track, f32)>> {
        self.inner.match_imported(item).await
    }
    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(st::ImportProgress) + Send + Sync>>,
    ) -> st::Result<st::ImportReport> {
        self.inner.import_playlist(url, progress).await
    }
}

/// A fresh core whose matcher counts calls.
fn fresh_counting(
    delay_ms: u64,
    expires_in_ms: Option<i64>,
) -> (std::sync::Arc<state::Core>, std::sync::Arc<CountingMatcher>) {
    let mut svc = serene_types::fakes::services();
    let cm = std::sync::Arc::new(CountingMatcher {
        inner: svc.matcher.clone(),
        resolved: Default::default(),
        excluding: Default::default(),
        delay_ms,
        expires_in_ms,
        single_source: Default::default(),
        fail_first: Default::default(),
        fail_always: Default::default(),
    });
    svc.matcher = cm.clone();
    (state::install_for_tests(svc, config()), cm)
}

#[tokio::test]
async fn prepare_track_then_play_uses_the_prepared_stream() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(0, None);
    player::prepare_track(data::TRACK_01.into()).await.unwrap();
    assert_eq!(cm.count(data::TRACK_01), 1);
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.unwrap().id, data::TRACK_01);
    assert!(!now.stream.unwrap().url.is_empty());
    assert_eq!(cm.count(data::TRACK_01), 1, "the matcher was called again");
}

#[tokio::test]
async fn a_second_prepare_while_one_is_running_shares_it() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(200, None);
    let (a, b) = tokio::join!(
        player::prepare_track(data::TRACK_01.into()),
        player::prepare_track(data::TRACK_01.into())
    );
    a.unwrap();
    b.unwrap();
    assert_eq!(cm.count(data::TRACK_01), 1);
}

#[tokio::test]
async fn playing_while_a_prepare_is_running_waits_for_it() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(300, None);
    let prep = tokio::spawn(player::prepare_track(data::TRACK_01.into()));
    tokio::time::sleep(Duration::from_millis(50)).await;
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    prep.await.unwrap().unwrap();
    assert_eq!(cm.count(data::TRACK_01), 1);
}

#[tokio::test]
async fn an_expiring_prepared_stream_is_ignored() {
    let _l = LOCK.lock().await;
    // Links that last only 30 s are inside the 60 s margin.
    let (_core, cm) = fresh_counting(0, Some(30_000));
    player::prepare_track(data::TRACK_01.into()).await.unwrap();
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    assert_eq!(cm.count(data::TRACK_01), 2);
}

#[tokio::test]
async fn a_prepared_stream_of_another_quality_is_ignored() {
    let _l = LOCK.lock().await;
    let (core, cm) = fresh_counting(0, None);
    player::prepare_track(data::TRACK_01.into()).await.unwrap();
    // Off Wi-Fi the quality changes (Mobile uses the mobile quality).
    {
        let mut a = core.audio.write();
        a.mobile_quality = StreamQuality::Low;
    }
    *core.network.write() = st::NetworkKind::Mobile;
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    assert_eq!(cm.count(data::TRACK_01), 2);
}

#[tokio::test]
async fn preview_stream_touches_nothing() {
    let _l = LOCK.lock().await;
    let (_core, _cm) = fresh_counting(0, None);
    let mut rx = player::subscribe().unwrap();
    let events_before = play_events_now().await.len();
    let s = player::preview_stream(data::TRACK_02.into())
        .await
        .unwrap()
        .expect("a stream");
    assert_eq!(s.track_id, data::TRACK_02);
    assert!(!s.url.is_empty());
    assert!(player::queue_state().await.unwrap().items.is_empty());
    assert_eq!(play_events_now().await.len(), events_before);
    assert!(rx.try_recv().is_err(), "no playback event");
    assert!(
        player::preview_stream("no-such-song".into())
            .await
            .unwrap()
            .is_none()
    );
}

/// Every update waiting on `rx`, in order.
fn drain(rx: &mut broadcast::Receiver<PlaybackUpdate>) -> Vec<PlaybackUpdate> {
    let mut v = Vec::new();
    while let Ok(u) = rx.try_recv() {
        v.push(u);
    }
    v
}

#[tokio::test]
async fn next_previous_and_jump_announce_the_song_before_its_stream() {
    let _l = LOCK.lock().await;
    fresh();
    player::play_tracks(
        ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
        0,
        None,
        false,
    )
    .await
    .unwrap();
    let mut rx = player::subscribe().unwrap();
    for (what, expect) in [
        ("next", data::TRACK_02),
        ("previous", data::TRACK_01),
        ("jump", data::TRACK_03),
    ] {
        match what {
            "next" => player::skip_next().await.unwrap(),
            "previous" => player::skip_previous(0).await.unwrap(),
            _ => player::skip_to(2).await.unwrap(),
        };
        let got = drain(&mut rx);
        let changing = got
            .iter()
            .position(|u| u.kind == PlaybackUpdateKind::TrackChanging)
            .unwrap_or_else(|| panic!("{what}: no TrackChanging"));
        let now = got
            .iter()
            .position(|u| u.kind == PlaybackUpdateKind::NowPlaying)
            .unwrap_or_else(|| panic!("{what}: no NowPlaying"));
        assert!(changing < now, "{what}");
        let c = &got[changing];
        assert_eq!(c.track.as_ref().unwrap().id, expect, "{what}");
        assert_eq!(c.position_ms, Some(0));
        assert!(c.stream.is_none());
    }
    // Previous when it only restarts the song (3 s or more in): no change.
    let q = player::skip_previous(10_000).await.unwrap();
    assert_eq!(q.index, 2);
    assert!(
        drain(&mut rx)
            .iter()
            .all(|u| u.kind != PlaybackUpdateKind::TrackChanging)
    );
}

#[tokio::test]
async fn going_back_after_a_skip_reuses_the_old_stream() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(0, None);
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    assert_eq!(cm.count(data::TRACK_01), 1);
    // The preload already resolved song two: skipping needs no new resolve.
    player::skip_next().await.unwrap();
    assert_eq!(cm.count(data::TRACK_02), 1);
    player::skip_previous(0).await.unwrap();
    assert_eq!(cm.count(data::TRACK_01), 1, "going back resolved again");
}

#[tokio::test]
async fn the_retry_path_never_uses_the_prepared_cache() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(0, None);
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    // A prepared copy of the song exists now.
    player::prepare_track(data::TRACK_01.into()).await.unwrap();
    let resolved = cm.count(data::TRACK_01);
    player::report_player_state(PlayerStatus::Playing, 4_000, Some(222_000))
        .await
        .unwrap();
    player::report_player_state(PlayerStatus::Error, 4_000, Some(222_000))
        .await
        .unwrap();
    next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
    assert_eq!(cm.excluding.lock().len(), 1, "asked the matcher directly");
    assert_eq!(cm.count(data::TRACK_01), resolved);
}

// --- one source: a player error asks the source again before any skip ---------

fn one_source(cm: &CountingMatcher) {
    cm.single_source
        .store(true, std::sync::atomic::Ordering::SeqCst);
}

#[tokio::test]
async fn with_one_source_a_player_error_resolves_afresh_and_skips_only_after_the_limit() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(0, None);
    player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    let mut rx = start_playing_at_4s().await;
    one_source(&cm);
    drain_errors(&mut rx);
    let before = cm.count(data::TRACK_01);
    for n in 1..=3 {
        player_error().await;
        let r = next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
        assert_eq!(r.position_ms, Some(4_000));
        assert_eq!(
            cm.count(data::TRACK_01),
            before + n,
            "a fresh resolve each time"
        );
    }
    assert!(drain_errors(&mut rx).is_empty(), "no skip yet");
    assert_eq!(player::queue_state().await.unwrap().index, 0);
    // The fourth failure is over the limit.
    player_error().await;
    assert_eq!(drain_errors(&mut rx).len(), 1);
    assert_eq!(player::queue_state().await.unwrap().index, 1);
}

#[tokio::test]
async fn an_error_whose_fresh_resolve_also_fails_skips_and_a_network_failure_waits() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(0, None);
    player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
    let mut rx = start_playing_at_4s().await;
    one_source(&cm);
    drain_errors(&mut rx);
    // The fresh resolve fails with a network-class error: wait, stay put.
    *cm.fail_always.lock() = Some(st::SereneError::Network("getting your sources".into()));
    player_error().await;
    assert_eq!(
        drain_errors(&mut rx),
        vec![player::WAITING_FOR_NETWORK.to_string()]
    );
    assert_eq!(player::queue_state().await.unwrap().index, 0);
    // The fresh resolve fails definitively too: skipped.
    *cm.fail_always.lock() = Some(st::SereneError::NoStream("Song".into()));
    player_error().await;
    let errors = drain_errors(&mut rx);
    assert!(!errors.is_empty(), "{errors:?}");
    assert!(errors[0].starts_with("Couldn't play"), "{errors:?}");
    assert_eq!(player::queue_state().await.unwrap().index, 1);
}

#[tokio::test]
async fn a_failed_prepare_leaves_no_cache_entry_and_the_next_start_resolves_again() {
    let _l = LOCK.lock().await;
    let (core, cm) = fresh_counting(0, None);
    cm.fail_first.store(1, std::sync::atomic::Ordering::SeqCst);
    assert!(player::prepare_track(data::TRACK_01.into()).await.is_err());
    assert!(
        core.prepared
            .lock()
            .get_fresh(&data::TRACK_01.into(), core.stream_quality())
            .is_none(),
        "the failure stayed in the cache"
    );
    assert_eq!(cm.count(data::TRACK_01), 1);
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(cm.count(data::TRACK_01), 2, "the matcher was asked again");
}

#[tokio::test]
async fn a_start_that_waited_on_a_failed_preload_resolves_again_before_skipping() {
    let _l = LOCK.lock().await;
    let (_core, cm) = fresh_counting(200, None);
    cm.fail_first.store(1, std::sync::atomic::Ordering::SeqCst);
    let mut rx = player::subscribe().unwrap();
    let prep = tokio::spawn(player::prepare_track(data::TRACK_01.into()));
    tokio::time::sleep(Duration::from_millis(50)).await;
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    assert!(prep.await.unwrap().is_err(), "the preload failed");
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert_eq!(now.track.unwrap().id, data::TRACK_01);
    assert_eq!(cm.count(data::TRACK_01), 2, "one resolve for the start");
    assert!(drain_errors(&mut rx).is_empty(), "the song was not skipped");
}

/// One remembered `record_listen` call.
type ListenCall = (String, u64, Option<u64>, bool);

/// Downloads that remember `record_listen` calls.
struct ListenSpy {
    inner: std::sync::Arc<dyn st::traits::Downloads>,
    listens: parking_lot::Mutex<Vec<ListenCall>>,
    keeps: parking_lot::Mutex<Vec<Vec<String>>>,
    marks: parking_lot::Mutex<Vec<String>>,
    /// How many more links the source refuses.
    refuse: std::sync::atomic::AtomicUsize,
    refused: std::sync::atomic::AtomicBool,
}

#[async_trait::async_trait]
impl st::traits::Downloads for ListenSpy {
    async fn download_tracks(
        &self,
        track_ids: &[st::SereneId],
        allow_mobile: bool,
    ) -> st::Result<st::DownloadRequestOutcome> {
        self.inner.download_tracks(track_ids, allow_mobile).await
    }
    async fn download_album(
        &self,
        album_id: &st::SereneId,
        allow_mobile: bool,
    ) -> st::Result<st::DownloadRequestOutcome> {
        self.inner.download_album(album_id, allow_mobile).await
    }
    async fn download_playlist(
        &self,
        playlist_id: &st::SereneId,
        allow_mobile: bool,
    ) -> st::Result<st::DownloadRequestOutcome> {
        self.inner
            .download_playlist(playlist_id, allow_mobile)
            .await
    }
    async fn remove(&self, track_id: &st::SereneId) -> st::Result<()> {
        self.inner.remove(track_id).await
    }
    async fn cancel(&self, track_id: &st::SereneId) -> st::Result<()> {
        self.inner.cancel(track_id).await
    }
    async fn pause_all(&self) -> st::Result<()> {
        self.inner.pause_all().await
    }
    async fn resume_all(&self) -> st::Result<()> {
        self.inner.resume_all().await
    }
    async fn list(&self, status: Option<st::DownloadStatus>) -> st::Result<Vec<st::DownloadItem>> {
        self.inner.list(status).await
    }
    async fn rules(&self) -> st::Result<st::DownloadRules> {
        self.inner.rules().await
    }
    async fn set_rules(&self, rules: st::DownloadRules) -> st::Result<()> {
        self.inner.set_rules(rules).await
    }
    async fn set_conditions(&self, conditions: st::DeviceConditions) -> st::Result<()> {
        self.inner.set_conditions(conditions).await
    }
    async fn run_smart_pass(&self) -> st::Result<st::SmartPassReport> {
        self.inner.run_smart_pass().await
    }
    async fn process_queue(&self) -> st::Result<()> {
        self.inner.process_queue().await
    }
    async fn local_path(&self, track_id: &st::SereneId) -> st::Result<Option<String>> {
        self.inner.local_path(track_id).await
    }
    async fn mark_played(&self, track_id: &st::SereneId) -> st::Result<()> {
        self.inner.mark_played(track_id).await
    }
    async fn record_listen(
        &self,
        track_id: &st::SereneId,
        listened_ms: u64,
        duration_ms: Option<u64>,
        private: bool,
    ) -> st::Result<()> {
        self.listens
            .lock()
            .push((track_id.to_string(), listened_ms, duration_ms, private));
        Ok(())
    }
    async fn relay_url(&self, stream: &st::ResolvedStream) -> st::Result<String> {
        use std::sync::atomic::Ordering::SeqCst;
        let left = self.refuse.load(SeqCst);
        self.refuse.store(left.saturating_sub(1), SeqCst);
        self.refused.store(left > 0, SeqCst);
        Ok(stream.url.clone())
    }
    fn take_refused_link(&self, _track_id: &st::SereneId) -> bool {
        self.refused
            .swap(false, std::sync::atomic::Ordering::SeqCst)
    }
    fn relay_keep(&self, track_ids: &[st::SereneId]) {
        self.keeps
            .lock()
            .push(track_ids.iter().map(|t| t.to_string()).collect());
    }
    fn relay_mark_counted(&self, track_id: &st::SereneId) {
        self.marks.lock().push(track_id.to_string());
    }
    async fn storage(&self) -> st::Result<st::StorageUsage> {
        self.inner.storage().await
    }
    fn events(&self) -> st::EventStream<st::DownloadEvent> {
        self.inner.events()
    }
}

async fn spy_install() -> std::sync::Arc<ListenSpy> {
    let mut svc = serene_types::fakes::services();
    let spy = std::sync::Arc::new(ListenSpy {
        inner: svc.downloads.clone(),
        listens: Default::default(),
        keeps: Default::default(),
        marks: Default::default(),
        refuse: Default::default(),
        refused: Default::default(),
    });
    svc.downloads = spy.clone();
    state::install_for_tests(svc, config());
    spy
}

#[tokio::test]
async fn the_relay_is_told_once_when_30_seconds_have_been_heard() {
    let _l = LOCK.lock().await;
    let spy = spy_install().await;
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    for pos in (0..=25_000).step_by(5_000) {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    assert!(spy.marks.lock().is_empty(), "told too early");
    for pos in (30_000..=60_000).step_by(5_000) {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    assert_eq!(spy.marks.lock().clone(), vec![data::TRACK_01.to_string()]);
    // The listen ending does not tell it again.
    player::skip_next().await.unwrap();
    assert_eq!(spy.marks.lock().len(), 1);
}

#[tokio::test]
async fn the_relay_is_told_when_half_of_a_short_song_has_been_heard() {
    let _l = LOCK.lock().await;
    let spy = spy_install().await;
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    // A 40 s song.
    state::core()
        .unwrap()
        .player
        .lock()
        .listen
        .as_mut()
        .unwrap()
        .duration_ms = Some(40_000);
    for pos in [0, 5_000, 10_000, 15_000] {
        player::report_player_state(PlayerStatus::Playing, pos, Some(40_000))
            .await
            .unwrap();
    }
    assert!(spy.marks.lock().is_empty());
    player::report_player_state(PlayerStatus::Playing, 20_000, Some(40_000))
        .await
        .unwrap();
    assert_eq!(spy.marks.lock().clone(), vec![data::TRACK_01.to_string()]);
}

#[tokio::test]
async fn a_song_skipped_after_five_seconds_is_never_marked() {
    let _l = LOCK.lock().await;
    let spy = spy_install().await;
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    for pos in [0, 5_000] {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    player::skip_next().await.unwrap();
    assert!(spy.marks.lock().is_empty(), "{:?}", spy.marks.lock());
}

#[tokio::test]
async fn a_finished_listen_is_reported_to_downloads() {
    let _l = LOCK.lock().await;
    let mut svc = serene_types::fakes::services();
    let spy = std::sync::Arc::new(ListenSpy {
        inner: svc.downloads.clone(),
        listens: Default::default(),
        keeps: Default::default(),
        marks: Default::default(),
        refuse: Default::default(),
        refused: Default::default(),
    });
    svc.downloads = spy.clone();
    state::install_for_tests(svc, config());
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    for pos in (0..=40_000).step_by(5_000) {
        player::report_player_state(PlayerStatus::Playing, pos, Some(222_000))
            .await
            .unwrap();
    }
    player::skip_next().await.unwrap();
    let got = spy.listens.lock().clone();
    assert_eq!(got.len(), 1, "{got:?}");
    assert_eq!(got[0].0, data::TRACK_01);
    assert!(got[0].1 >= 30_000, "{got:?}");
    assert_eq!(got[0].2, Some(222_000));
    assert!(!got[0].3);
}

#[tokio::test]
async fn the_relay_is_told_the_current_and_next_song_on_every_change() {
    let _l = LOCK.lock().await;
    let mut svc = serene_types::fakes::services();
    let spy = std::sync::Arc::new(ListenSpy {
        inner: svc.downloads.clone(),
        listens: Default::default(),
        keeps: Default::default(),
        marks: Default::default(),
        refuse: Default::default(),
        refused: Default::default(),
    });
    svc.downloads = spy.clone();
    state::install_for_tests(svc, config());
    player::play_tracks(
        ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
        0,
        None,
        false,
    )
    .await
    .unwrap();
    assert_eq!(
        spy.keeps.lock().last().cloned().unwrap(),
        ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03])
    );
    player::skip_next().await.unwrap();
    assert_eq!(
        spy.keeps.lock().last().cloned().unwrap(),
        ids(&[data::TRACK_02, data::TRACK_03, data::TRACK_01])
    );
    player::skip_next().await.unwrap();
    // Last song: no next one; the two before it are kept.
    assert_eq!(
        spy.keeps.lock().last().cloned().unwrap(),
        ids(&[data::TRACK_03, data::TRACK_02, data::TRACK_01])
    );
}

// ---------------------------------------------------------------------------
// Start timing: the restored song is prepared once the plugins are ready
// ---------------------------------------------------------------------------

#[tokio::test]
async fn the_restored_current_song_is_prepared_when_plugins_are_ready() {
    let _l = LOCK.lock().await;
    let (core, cm) = fresh_counting(0, None);
    // What `restore_saved_queue` leaves behind: a queue and no stream.
    core.services.queue.set_queue(
        convert::ids(ids(&[data::TRACK_01, data::TRACK_02])),
        0,
        None,
        false,
    );
    assert!(core.player.lock().current_stream.is_none());
    let events_before = play_events_now().await.len();
    state::on_plugins_ready(&core).await;
    assert_eq!(
        cm.count(data::TRACK_01),
        1,
        "the current song was not prepared"
    );
    assert_eq!(
        cm.count(data::TRACK_02),
        0,
        "only the current song is prepared"
    );
    // Preparing touched nothing else: no stream is "playing", no history.
    assert!(core.player.lock().current_stream.is_none());
    assert_eq!(play_events_now().await.len(), events_before);
    // "Resume" then starts from the prepared stream: no second resolve.
    let mut rx = player::subscribe().unwrap();
    let song = player::resume_playback(false).await.unwrap().unwrap();
    assert_eq!(song.id, data::TRACK_01);
    let now = next_of(&mut rx, PlaybackUpdateKind::NowPlaying).await;
    assert!(!now.stream.unwrap().url.is_empty());
    assert_eq!(cm.count(data::TRACK_01), 1, "resume resolved again");
}

#[tokio::test]
async fn nothing_is_prepared_without_a_current_song_or_while_playing() {
    let _l = LOCK.lock().await;
    let (core, cm) = fresh_counting(0, None);
    // Empty queue: nothing to prepare.
    state::on_plugins_ready(&core).await;
    assert_eq!(cm.resolved.lock().len(), 0);
    // Something already plays: the start-up prepare stays out of the way.
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    let before = cm.resolved.lock().len();
    state::on_plugins_ready(&core).await;
    assert_eq!(cm.resolved.lock().len(), before);
}

// ---------------------------------------------------------------------------
// v1.0.0 fixes: relay window, prepare two ahead, phone copy retry, no-internet
// ---------------------------------------------------------------------------

#[tokio::test]
async fn the_relay_window_is_current_next_two_and_three_back() {
    let _l = LOCK.lock().await;
    let spy = spy_install().await;
    let all = [
        data::TRACK_01,
        data::TRACK_02,
        data::TRACK_03,
        data::TRACK_04,
        data::TRACK_05,
        data::TRACK_06,
    ];
    player::play_tracks(ids(&all), 0, None, false)
        .await
        .unwrap();
    for _ in 0..4 {
        player::skip_next().await.unwrap();
    }
    // Playing the fifth song: it, the sixth, and 4, 3, 2 back; the first is out.
    let got = spy.keeps.lock().last().cloned().unwrap();
    assert_eq!(
        got,
        ids(&[
            data::TRACK_05,
            data::TRACK_06,
            data::TRACK_04,
            data::TRACK_03,
            data::TRACK_02
        ])
    );
    assert!(!got.contains(&data::TRACK_01.to_string()));
}

#[tokio::test]
async fn the_next_two_songs_are_prepared() {
    let _l = LOCK.lock().await;
    let core = fresh();
    player::play_tracks(
        ids(&[
            data::TRACK_01,
            data::TRACK_02,
            data::TRACK_03,
            data::TRACK_04,
        ]),
        0,
        None,
        false,
    )
    .await
    .unwrap();
    let ready = |id: &str| {
        core.prepared
            .lock()
            .get_fresh(&id.into(), core.stream_quality())
            .is_some_and(|e| e.cell.get().is_some())
    };
    for _ in 0..40 {
        if ready(data::TRACK_02) && ready(data::TRACK_03) {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(ready(data::TRACK_02), "the next song");
    assert!(ready(data::TRACK_03), "the one after");
    assert!(!ready(data::TRACK_04), "only two ahead");
}

#[test]
fn phone_copy_sizes() {
    assert!(!player::phone_copy_size_ok(0, None));
    assert!(!player::phone_copy_size_ok(64 * 1024, None));
    assert!(player::phone_copy_size_ok(64 * 1024 + 1, None));
    assert!(player::phone_copy_size_ok(1_000_000, Some(1_005_000)));
    assert!(!player::phone_copy_size_ok(1_000_000, Some(1_100_000)));
    assert!(!player::phone_copy_size_ok(500_000, Some(1_000_000)));
}

#[test]
fn file_urls_and_hosts() {
    assert_eq!(
        player::file_url_path("file:///storage/a%20b.mp3").unwrap(),
        std::path::PathBuf::from("/storage/a b.mp3")
    );
    assert_eq!(
        player::file_url_path("file:///C:/Music/x.mp3").unwrap(),
        std::path::PathBuf::from("C:/Music/x.mp3")
    );
    assert!(player::file_url_path("https://x/y").is_none());
    assert_eq!(
        player::host_port("https://a.b/c?d").as_deref(),
        Some("a.b:443")
    );
    assert_eq!(
        player::host_port("http://a.b:8080/c").as_deref(),
        Some("a.b:8080")
    );
    assert_eq!(player::host_port("file:///x"), None);
}

/// Play song 1 and swap in a phone-copy stream for it, pointing at `file`.
async fn start_with_phone_copy(file: &std::path::Path) -> broadcast::Receiver<PlaybackUpdate> {
    let rx = start_playing_at_4s().await;
    let core = state::core().unwrap();
    let mut cur = core.player.lock().current_stream.clone().unwrap();
    cur.origin = st::StreamOrigin::Downloaded;
    cur.plugin_id = "local".into();
    cur.source_ref = "phone".into();
    cur.url = format!("file://{}", file.to_string_lossy().replace('\\', "/"));
    core.player.lock().current_stream = Some(cur);
    rx
}

#[tokio::test]
async fn a_failed_phone_copy_with_a_good_file_is_retried_once_then_goes_online() {
    let _l = LOCK.lock().await;
    fresh_scripted(vec![]);
    let dir = std::env::temp_dir().join(format!("serene-copy-ok-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("a.mp3");
    std::fs::write(&file, vec![1u8; 200 * 1024]).unwrap();
    let mut rx = start_with_phone_copy(&file).await;
    player_error().await;
    let first = next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
    let s = first.stream.unwrap();
    assert_eq!(s.source_ref, "phone", "the same file");
    assert_eq!(first.position_ms, Some(4_000));
    assert_eq!(
        state::core().unwrap().player.lock().stream_failures,
        1,
        "counted"
    );
    // The same copy fails again: now it goes to another source.
    player_error().await;
    let second = next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
    assert_ne!(second.stream.unwrap().source_ref, "phone");
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn a_failed_phone_copy_with_a_short_or_missing_file_goes_online_at_once() {
    let _l = LOCK.lock().await;
    fresh_scripted(vec![]);
    let dir = std::env::temp_dir().join(format!("serene-copy-short-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let short = dir.join("short.mp3");
    std::fs::write(&short, vec![1u8; 1000]).unwrap();
    for file in [short, dir.join("missing.mp3")] {
        let mut rx = start_with_phone_copy(&file).await;
        player_error().await;
        let got = next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
        assert_ne!(got.stream.unwrap().source_ref, "phone", "{file:?}");
    }
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test]
async fn network_none_alone_does_not_block_when_the_probe_gets_through() {
    let _l = LOCK.lock().await;
    fresh_scripted(vec![]);
    let mut rx = start_playing_at_4s().await;
    drain_errors(&mut rx);
    *state::core().unwrap().network.write() = st::NetworkKind::None;
    player_error().await;
    next_of(&mut rx, PlaybackUpdateKind::StreamRefreshed).await;
    assert!(drain_errors(&mut rx).is_empty());
    // When no probe gets through, it still waits.
    player::PROBE_OVERRIDE.store(2, std::sync::atomic::Ordering::SeqCst);
    *state::core().unwrap().network.write() = st::NetworkKind::Wifi;
    player_error().await;
    assert_eq!(
        drain_errors(&mut rx),
        vec![player::WAITING_FOR_NETWORK.to_string()]
    );
    player::PROBE_OVERRIDE.store(1, std::sync::atomic::Ordering::SeqCst);
}

#[tokio::test]
async fn sync_status_reports_round_running_and_last_synced_at() {
    let _l = LOCK.lock().await;
    fresh();
    // The fakes run no round: the new fields are present and calm.
    let status = sync_api::sync_status().await.unwrap();
    assert!(!status.round_running);
    assert_eq!(status.last_synced_at, None);
}

#[tokio::test]
async fn set_track_loudness_stores_only_when_empty_and_in_range() {
    let _l = LOCK.lock().await;
    fresh();
    let s = state::services().unwrap();
    let id = st::SereneId::from(data::TRACK_01);
    let mut t = s.library.track(&id).await.unwrap().unwrap();
    t.loudness_lufs = None;
    s.library.upsert_track(&t).await.unwrap();
    let now = || {
        let l = s.library.clone();
        let id = id.clone();
        async move { l.track(&id).await.unwrap().unwrap().loudness_lufs }
    };
    // Out of range or not a number: rejected, nothing stored.
    for bad in [3.0, -70.5, f64::NAN, f64::NEG_INFINITY] {
        assert!(
            !library_api::set_track_loudness(data::TRACK_01.into(), bad)
                .await
                .unwrap()
        );
    }
    assert_eq!(now().await, None);
    // Empty: stored.
    assert!(
        library_api::set_track_loudness(data::TRACK_01.into(), -13.5)
            .await
            .unwrap()
    );
    assert_eq!(now().await, Some(-13.5));
    // Already there: not overwritten.
    assert!(
        !library_api::set_track_loudness(data::TRACK_01.into(), -9.0)
            .await
            .unwrap()
    );
    assert_eq!(now().await, Some(-13.5));
    // Unknown song: handled cleanly.
    assert!(
        !library_api::set_track_loudness("no-such-track".into(), -9.0)
            .await
            .unwrap()
    );
}

#[tokio::test]
async fn set_track_loudness_updates_the_prepared_and_current_streams() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let s = state::services().unwrap();
    let id = st::SereneId::from(data::TRACK_01);
    let mut t = s.library.track(&id).await.unwrap().unwrap();
    t.loudness_lufs = None;
    s.library.upsert_track(&t).await.unwrap();
    let mut stream = s
        .matcher
        .resolve(&t, st::StreamQuality::Normal)
        .await
        .unwrap();
    stream.loudness_lufs = None;
    let quality = stream.quality;
    core.prepared
        .lock()
        .insert(id.clone(), state::Prepared::finished(stream.clone()));
    core.player.lock().current_stream = Some(stream);
    assert!(
        library_api::set_track_loudness(data::TRACK_01.into(), -13.5)
            .await
            .unwrap()
    );
    let entry = core.prepared.lock().get_fresh(&id, quality).unwrap();
    assert_eq!(entry.cell.get().unwrap().loudness_lufs, Some(-13.5));
    let now = core.player.lock().current_stream.clone().unwrap();
    assert_eq!(now.loudness_lufs, Some(-13.5));
}

/// Three search sources: "a" knows "Song A", "b" knows "Song B", MusicBrainz
/// knows "Song C"; nobody knows "Song D". Records every (song, source) asked.
struct SpreadMatcher {
    inner: std::sync::Arc<dyn st::traits::Matcher>,
    library: std::sync::Arc<dyn st::traits::LibraryStore>,
    asked: parking_lot::Mutex<Vec<(String, String)>>,
}

#[async_trait::async_trait]
impl st::traits::Matcher for SpreadMatcher {
    async fn candidates(&self, track: &st::Track) -> st::Result<Vec<st::StreamCandidate>> {
        self.inner.candidates(track).await
    }
    async fn resolve(
        &self,
        track: &st::Track,
        quality: st::StreamQuality,
    ) -> st::Result<st::ResolvedStream> {
        self.inner.resolve(track, quality).await
    }
    async fn resolve_excluding(
        &self,
        track: &st::Track,
        quality: st::StreamQuality,
        exclude: &[(String, String)],
    ) -> st::Result<st::ResolvedStream> {
        self.inner.resolve_excluding(track, quality, exclude).await
    }
    async fn refresh_if_expiring(
        &self,
        stream: &st::ResolvedStream,
        margin_ms: i64,
    ) -> st::Result<st::ResolvedStream> {
        self.inner.refresh_if_expiring(stream, margin_ms).await
    }
    async fn pick(&self, candidate: &st::StreamCandidate) -> st::Result<()> {
        self.inner.pick(candidate).await
    }
    async fn clear_pick(&self, track_id: &st::SereneId) -> st::Result<()> {
        self.inner.clear_pick(track_id).await
    }
    fn score(&self, track: &st::Track, candidate: &st::ProviderTrack) -> f32 {
        self.inner.score(track, candidate)
    }
    async fn match_imported(
        &self,
        _item: &st::ImportedTrack,
    ) -> st::Result<Option<(st::Track, f32)>> {
        panic!("songs should be spread over the sources")
    }
    async fn import_sources(&self) -> st::Result<Vec<st::PluginId>> {
        Ok(vec!["a".into(), "b".into(), "serene.musicbrainz".into()])
    }
    async fn match_imported_on(
        &self,
        item: &st::ImportedTrack,
        plugin: &st::PluginId,
    ) -> st::Result<Option<(st::Track, f32)>> {
        self.asked.lock().push((item.title.clone(), plugin.clone()));
        let id = match (item.title.as_str(), plugin.as_str()) {
            ("Song A", "a") => data::TRACK_02,
            ("Song B", "b") => data::TRACK_03,
            ("Song C", "serene.musicbrainz") => data::TRACK_04,
            _ => return Ok(None),
        };
        Ok(self.library.track(&id.into()).await?.map(|t| (t, 1.0)))
    }
    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(st::ImportProgress) + Send + Sync>>,
    ) -> st::Result<st::ImportReport> {
        self.inner.import_playlist(url, progress).await
    }
}

#[tokio::test]
async fn history_import_spreads_songs_over_the_sources_and_retries_misses_on_the_others() {
    use crate::history_import_api as hi;
    let _l = LOCK.lock().await;
    let mut svc = serene_types::fakes::services();
    let sm = std::sync::Arc::new(SpreadMatcher {
        inner: svc.matcher.clone(),
        library: svc.library.clone(),
        asked: Default::default(),
    });
    svc.matcher = sm.clone();
    let _core = state::install_for_tests(svc, config());
    let dir = temp_dir("spread");
    let file = dir.join("Streaming_History_Audio_2021.json");
    let row = |day: u32, t: &str| {
        format!(
            r#"{{"ts":"2021-03-{day:02}T10:00:00Z","master_metadata_track_name":"{t}","master_metadata_album_artist_name":"Someone Unknown","ms_played":200000}}"#
        )
    };
    let rows = [
        row(1, "Song A"),
        row(2, "Song B"),
        row(3, "Song C"),
        row(4, "Song D"),
    ];
    std::fs::write(&file, format!("[{}]", rows.join(","))).unwrap();
    let r = hi::start_history_import(vec![file.to_string_lossy().into()])
        .await
        .unwrap();
    assert_eq!(r.songs_to_link, 4);
    let p = wait_for_lookups().await;
    assert_eq!(p.songs_waiting, 0);
    let f = &p.files[0];
    assert_eq!((f.songs, f.songs_found, f.songs_not_found), (4, 3, 1));

    let asked = sm.asked.lock().clone();
    let sources_for = |t: &str| -> Vec<String> {
        asked
            .iter()
            .filter(|(s, _)| s == t)
            .map(|(_, p)| p.clone())
            .collect()
    };
    // The first round spreads the songs over the fast sources, both in use.
    let first_round: Vec<&String> = ["Song A", "Song B", "Song C", "Song D"]
        .iter()
        .map(|t| asked.iter().find(|(s, _)| s == t).map(|(_, p)| p).unwrap())
        .collect();
    assert!(first_round.iter().any(|p| *p == "a") && first_round.iter().any(|p| *p == "b"));
    assert!(first_round.iter().all(|p| *p != "serene.musicbrainz"));
    // A miss moves on to the other sources, MusicBrainz last, each once.
    let c = sources_for("Song C");
    assert_eq!(c.last().unwrap(), "serene.musicbrainz");
    assert_eq!(c.len(), 3);
    let mut d = sources_for("Song D");
    assert_eq!(d.last().unwrap(), "serene.musicbrainz");
    d.sort();
    assert_eq!(d, ["a", "b", "serene.musicbrainz"]);
}

#[tokio::test]
async fn a_tap_never_waits_behind_loading_the_song_from_last_time() {
    let _l = LOCK.lock().await;
    let (_core, _cm) = fresh_counting(2_000, None);
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    // App start: the song from last time loads (slow: 2 s to find online).
    let resume = tokio::spawn(player::resume_playback(false));
    tokio::time::sleep(Duration::from_millis(100)).await;
    // The person taps another song meanwhile.
    let tap = std::time::Instant::now();
    player::play_tracks(ids(&[data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    let waited = tap.elapsed();
    assert!(
        waited < Duration::from_millis(3_000),
        "the tap waited {waited:?} (it used to wait for the old song first)"
    );
    assert!(
        resume.await.unwrap().unwrap().is_none(),
        "the old song gave way"
    );
    let q = player::queue_state().await.unwrap();
    assert_eq!(q.items[q.index as usize].track_id, data::TRACK_02);
}

#[tokio::test]
async fn a_link_refused_ahead_of_time_is_replaced_before_the_song_plays() {
    use std::sync::atomic::Ordering::SeqCst;
    let _l = LOCK.lock().await;
    let mut svc = serene_types::fakes::services();
    let cm = std::sync::Arc::new(CountingMatcher {
        inner: svc.matcher.clone(),
        resolved: Default::default(),
        excluding: Default::default(),
        delay_ms: 0,
        expires_in_ms: None,
        single_source: Default::default(),
        fail_first: Default::default(),
        fail_always: Default::default(),
    });
    svc.matcher = cm.clone();
    let spy = std::sync::Arc::new(ListenSpy {
        inner: svc.downloads.clone(),
        listens: Default::default(),
        keeps: Default::default(),
        marks: Default::default(),
        refuse: Default::default(),
        refused: Default::default(),
    });
    svc.downloads = spy.clone();
    let core = state::install_for_tests(svc, config());
    let id = st::SereneId(data::TRACK_01.into());
    let track = core.services.catalog.track(&id).await.unwrap().unwrap();
    let ready = || {
        core.prepared
            .lock()
            .get_fresh(&id, core.stream_quality())
            .is_some()
    };

    // Refused once: another link is asked for and kept ready.
    spy.refuse.store(1, SeqCst);
    player::save_ahead(&core, &track).await;
    assert_eq!(cm.excluding.lock().len(), 1);
    assert!(ready());

    // Always refused: it gives up, and no refused link is left ready.
    core.prepared.lock().clear();
    spy.refuse.store(100, SeqCst);
    player::save_ahead(&core, &track).await;
    assert!(!ready());
}

// ----- 1.1.2: playing ------------------------------------------------------------

#[tokio::test]
async fn a_newer_tap_stops_the_song_being_loaded() {
    let _l = LOCK.lock().await;
    let (_core, _cm) = fresh_counting(2_000, None);
    let began = std::time::Instant::now();
    let tap = |id: &'static str| tokio::spawn(player::play_tracks(ids(&[id]), 0, None, false));
    let first = tap(data::TRACK_01);
    tokio::time::sleep(Duration::from_millis(50)).await;
    let second = tap(data::TRACK_02);
    tokio::time::sleep(Duration::from_millis(50)).await;
    player::play_tracks(ids(&[data::TRACK_03]), 0, None, false)
        .await
        .unwrap();
    assert!(
        began.elapsed() < Duration::from_millis(3_500),
        "only the last song is loaded, took {:?}",
        began.elapsed()
    );
    first.await.unwrap().unwrap();
    second.await.unwrap().unwrap();
    assert_eq!(
        queue_ids(&player::queue_state().await.unwrap()),
        ids(&[data::TRACK_03])
    );
}

#[tokio::test]
async fn a_tap_that_cannot_play_does_not_stop_the_song_being_loaded() {
    let _l = LOCK.lock().await;
    let (core, _cm) = fresh_counting(300, None);
    let playing = tokio::spawn(player::play_tracks(ids(&[data::TRACK_01]), 0, None, false));
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert!(player::play_tracks(vec![], 0, None, false).await.is_err());
    assert!(player::skip_to(99).await.is_err());
    playing.await.unwrap().unwrap();
    assert!(core.player.lock().current_stream.is_some());
}

/// The next song the player was told to hold: `None` = hold none.
async fn told_to_hold(rx: &mut broadcast::Receiver<PlaybackUpdate>) -> Option<String> {
    let u = next_of(rx, PlaybackUpdateKind::Preload).await;
    u.track.map(|t| t.id)
}

#[tokio::test]
async fn the_player_never_holds_a_song_that_must_not_come_next() {
    let _l = LOCK.lock().await;
    fresh();
    let mut rx = player::subscribe().unwrap();
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    let next = Some(data::TRACK_02.to_string());
    assert_eq!(told_to_hold(&mut rx).await, next);
    player::set_repeat_count(Some(2)).await.unwrap();
    assert_eq!(told_to_hold(&mut rx).await, None, "played again first");
    player::set_repeat_count(None).await.unwrap();
    assert_eq!(told_to_hold(&mut rx).await, next);
    player::set_sleep_timer_end_of_track().await.unwrap();
    assert_eq!(told_to_hold(&mut rx).await, None, "the music stops first");
    player::cancel_sleep_timer().await.unwrap();
    assert_eq!(told_to_hold(&mut rx).await, next);
    // Taken out of the queue.
    let q = player::queue_state().await.unwrap();
    player::remove_from_queue(q.items[1].uid.clone())
        .await
        .unwrap();
    assert_eq!(told_to_hold(&mut rx).await, None);
}

#[tokio::test]
async fn a_report_about_the_old_song_never_skips_the_new_one() {
    let _l = LOCK.lock().await;
    let (_core, _cm) = fresh_counting(300, None);
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    // The song ends while another call holds the player, and a tap comes first.
    let core = state::core().unwrap();
    let busy = core.player_lock.lock().await;
    let ended = tokio::spawn(player::report_player_state(
        PlayerStatus::Ended,
        222_000,
        Some(222_000),
    ));
    tokio::time::sleep(Duration::from_millis(50)).await;
    let tap = tokio::spawn(player::play_tracks(
        ids(&[data::TRACK_02, data::TRACK_03]),
        0,
        None,
        false,
    ));
    tokio::time::sleep(Duration::from_millis(50)).await;
    drop(busy);
    ended.await.unwrap().unwrap();
    tap.await.unwrap().unwrap();
    assert_eq!(player::queue_state().await.unwrap().index, 0);
}

#[tokio::test]
async fn play_after_the_end_of_the_queue_starts_the_song_again() {
    let _l = LOCK.lock().await;
    fresh();
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    player::report_player_state(PlayerStatus::Ended, 222_000, Some(222_000))
        .await
        .unwrap();
    assert_eq!(player::queue_state().await.unwrap().position_ms, 0);
}

#[tokio::test]
async fn a_refused_link_is_replaced_before_the_player_opens_it() {
    use std::sync::atomic::Ordering::SeqCst;
    let _l = LOCK.lock().await;
    let spy = spy_install().await;
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    let core = state::core().unwrap();
    let mut old = core.player.lock().current_stream.clone().unwrap();
    old.url = "https://example.com/refused".into();
    core.player.lock().current_stream = Some(old.clone());
    spy.refuse.store(1, SeqCst);
    let url = player::open_relay(&core, old.clone()).await.unwrap();
    assert_ne!(url, old.url);
    let now = core.player.lock().current_stream.clone().unwrap();
    assert_eq!(now.url, url, "the core knows what plays");
    // Refused every time: the player gets the first link and reports it.
    spy.refuse.store(100, SeqCst);
    assert_eq!(
        player::open_relay(&core, old.clone()).await.unwrap(),
        old.url
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_change_made_here_reaches_the_app_once_per_burst() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let mut rx = core.changes.subscribe();
    for _ in 0..20 {
        core.changed();
    }
    tokio::time::sleep(std::time::Duration::from_millis(900)).await;
    let mut n = 0;
    while let Ok(c) = rx.try_recv() {
        if c.kind == crate::changes_api::LibraryChangeKind::Library {
            n += 1;
        }
    }
    assert_eq!(n, 1);
}

#[tokio::test]
async fn an_artist_from_two_devices_becomes_one_after_a_sync() {
    use serene_types::traits::LibraryStore;
    let _g = LOCK.lock().await;
    let store = serene_library::SqliteStore::open_in_memory().unwrap();
    for (id, at) in [("phone", 1), ("pc", 2)] {
        let a = st::Artist {
            id: id.into(),
            name: "Nova Lights".into(),
            created_at: at,
            ..Default::default()
        };
        store.upsert_artist(&a).await.unwrap();
    }
    let core = state::install_for_tests(
        crate::wiring::build_on_store(store.clone(), &config()),
        config(),
    );
    let mut changes = core.changes.subscribe();
    let mut apart = None;
    crate::changes_api::join_artists(&core, &mut apart);
    assert_eq!(apart, Some(0));
    assert_eq!(
        store
            .find_artist_by_name("Nova Lights")
            .await
            .unwrap()
            .len(),
        1
    );
    // The screens are told.
    let told = tokio::time::timeout(Duration::from_secs(5), changes.recv()).await;
    assert!(told.unwrap().is_ok());
}
