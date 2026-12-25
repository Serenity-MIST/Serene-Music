//! The moments calls against the fakes (one core at a time: `LOCK`).

use super::{Pick, arrange, artist_key, spread};
use crate::models::{PlayContext, PlaybackUpdateKind, QueueOrigin, QueueState, Track};
use crate::moments_api::{self as api, MomentKind, SongSet, SteerKind};
use crate::state::{self, Core};
use crate::tests::{LOCK, config, fresh, ids};
use crate::{models, player};
use chrono::{Datelike, TimeZone, Timelike};
use serde_json::json;
use serene_types as st;
use serene_types::fakes::data::{self, sid};
use std::collections::HashSet;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
use std::time::Duration;

fn event(track: &str, at: i64, skipped: bool) -> st::PlayEvent {
    st::PlayEvent {
        id: st::SereneId::new(),
        track_id: sid(track),
        device_id: st::DeviceId("phone".into()),
        started_at: at,
        seconds_played: 200,
        track_duration_ms: Some(200_000),
        completed: !skipped,
        skipped,
        private: false,
        context_type: None,
        context_id: None,
        plugin_id: None,
        tz_offset_min: chrono::Local
            .timestamp_millis_opt(at)
            .unwrap()
            .offset()
            .local_minus_utc()
            / 60,
    }
}

async fn played(core: &Core, track: &str, at: i64) {
    let e = event(track, at, false);
    core.services.library.record_play(&e).await.unwrap();
    super::forget_pool(core);
}

fn local(y: i32, m: u32, d: u32, h: u32) -> i64 {
    chrono::Local
        .with_ymd_and_hms(y, m, d, h, 40, 0)
        .unwrap()
        .timestamp_millis()
}

async fn set_device(core: &Core, key: &str, v: serde_json::Value) {
    core.services
        .library
        .set_device_setting(key, &v)
        .await
        .unwrap();
}

fn got(set: &SongSet) -> Vec<String> {
    assert_eq!(set.tracks.len(), set.reasons.len());
    assert!(set.reasons.iter().all(|r| !r.is_empty()));
    let ids: Vec<String> = set.tracks.iter().map(|t| t.id.clone()).collect();
    assert_eq!(ids.iter().collect::<HashSet<_>>().len(), ids.len());
    ids
}

fn artist(t: &Track) -> &str {
    &t.artists[0].artist_id
}

const NOVA: &str = data::ARTIST_NOVA;

fn song(id: usize, who: &str, ms: u64, score: f64) -> Pick {
    Pick {
        track: st::Track {
            id: format!("t{id}").into(),
            artists: vec![st::ArtistCredit {
                artist_id: who.into(),
                name: who.into(),
                featured: false,
            }],
            duration_ms: (ms > 0).then_some(ms),
            ..Default::default()
        },
        reason: "r".into(),
        score,
    }
}

// ---------------------------------------------------------------------------
// Sets
// ---------------------------------------------------------------------------

#[test]
fn the_same_artist_never_follows_itself_when_avoidable() {
    let runs = |v: &[Pick]| {
        v.windows(2)
            .filter(|w| artist_key(&w[0].track) == artist_key(&w[1].track))
            .count()
    };
    // The best songs are all by one artist: exactly half can still be spread.
    let mut picks: Vec<Pick> = (0..5).map(|i| song(i, "a", 1, 9.0)).collect();
    picks.extend((5..10).map(|i| song(i, if i % 2 == 0 { "b" } else { "c" }, 1, 1.0)));
    assert_eq!(runs(&spread(picks.clone(), None)), 0);
    // After a song by "a", the set starts with someone else.
    picks.pop();
    let out = spread(picks.split_off(1), Some("a"));
    assert_eq!(runs(&out), 0);
    assert_ne!(artist_key(&out[0].track), "a");
    // One artist only: nothing to be done, and nothing is lost.
    let one: Vec<Pick> = (0..4).map(|i| song(i, "a", 1, 1.0)).collect();
    assert_eq!(arrange(one, 30, None).len(), 4);
    // One artist does not take over a set when there are others.
    let many: Vec<Pick> = (0..100)
        .map(|i| {
            song(
                i,
                if i < 60 {
                    "a"
                } else {
                    ["b", "c", "d", "e"][i % 4]
                },
                1,
                -(i as f64),
            )
        })
        .collect();
    let set = arrange(many, 20, None);
    let a = set.iter().filter(|p| artist_key(&p.track) == "a").count();
    assert_eq!((set.len(), a, runs(&set)), (20, 4, 0));
}

#[tokio::test]
async fn the_play_button_picks_for_now_with_true_reasons() {
    let _l = LOCK.lock().await;
    let core = fresh();
    // Eight plays at this hour on this weekday, weeks ago.
    let now = st::now_ms();
    for week in 5..13 {
        played(&core, data::TRACK_07, now - week * 7 * super::DAY_MS).await;
    }
    let set = api::just_play(false, 6).await.unwrap();
    let ids = got(&set);
    assert_eq!(ids.len(), 6);
    let at = ids.iter().position(|i| i == data::TRACK_07);
    let reason = &set.reasons[at.expect("the song of this hour is in the set")];
    let pool = super::pool(&core).await.unwrap();
    let part = super::Part::of_hour(chrono::Local::now().hour());
    let n = pool
        .get(&sid(data::TRACK_07))
        .unwrap()
        .count(|p| p.part() == part);
    assert!(n >= 8);
    assert_eq!(*reason, format!("Played {n} times {}", part.when()));
    let total: i64 = set.tracks.iter().filter_map(|t| t.duration_ms).sum();
    assert_eq!(set.total_ms, total);
    for w in set.tracks.windows(2) {
        assert_ne!(artist(&w[0]), artist(&w[1]));
    }
    assert_eq!(
        api::why_suggested(data::TRACK_07.into()).await.unwrap(),
        Some(reason.clone())
    );
    assert_eq!(api::why_suggested("nope".into()).await.unwrap(), None);
    // Not the same set every time.
    let mut seen = HashSet::new();
    for _ in 0..6 {
        seen.insert(got(&api::just_play(false, 6).await.unwrap()));
    }
    assert!(seen.len() > 1);
}

#[tokio::test]
async fn hidden_snoozed_and_less_wanted_songs_give_way() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let lib = &core.services.library;
    lib.hide(st::EntityType::Track, &sid(data::TRACK_01))
        .await
        .unwrap();
    lib.hide(st::EntityType::Artist, &sid(data::ARTIST_SABLE))
        .await
        .unwrap();
    let until = std::collections::BTreeMap::from([(
        data::TRACK_06.to_string(),
        st::now_ms() + super::DAY_MS,
    )]);
    serene_mixes::snooze::write_snoozes(lib.as_ref(), until, 0)
        .await
        .unwrap();
    let set = api::moment_mix(MomentKind::Evening, 0).await.unwrap();
    let ids = got(&set);
    assert!(!ids.contains(&data::TRACK_01.to_string()));
    assert!(!ids.contains(&data::TRACK_06.to_string()));
    assert!(set.tracks.iter().all(|t| artist(t) != data::ARTIST_SABLE));
    // Asked for less, twice: last in line, so out of a short set. (Not in one as
    // long as 4: keeping songs of one artist apart may then need it.)
    for _ in 0..2 {
        api::suggest_less(data::TRACK_04.into()).await.unwrap();
    }
    for _ in 0..5 {
        let set = api::just_play(false, 3).await.unwrap();
        assert!(!got(&set).contains(&data::TRACK_04.to_string()));
    }
    assert!(api::suggest_less("no-such-song".into()).await.is_err());
}

#[tokio::test]
async fn with_no_history_it_plays_likes_and_with_nothing_it_says_so() {
    let _l = LOCK.lock().await;
    let core = state::install_for_tests(serene_types::fakes::empty_services(), config());
    let e = api::just_play(false, 10).await.unwrap_err().to_string();
    assert!(e.contains("Play or like a few songs first"), "{e}");
    assert!(api::trip_set(20).await.is_err());
    assert!(api::energy_set(0.5, 5).await.is_err());
    assert!(api::time_machine_months().await.unwrap().is_empty());
    let lib = &core.services.library;
    for a in data::sample_artists() {
        lib.upsert_artist(&a).await.unwrap();
    }
    for a in data::sample_albums() {
        lib.upsert_album(&a).await.unwrap();
    }
    for t in data::sample_tracks().iter().take(3) {
        lib.upsert_track(t).await.unwrap();
        lib.like_track(&t.id).await.unwrap();
    }
    super::forget_pool(&core);
    let set = api::just_play(true, 10).await.unwrap();
    assert_eq!(got(&set).len(), 3);
    assert!(set.reasons.iter().all(|r| r == "In your liked songs"));
    assert_eq!(set.subtitle, "From your liked songs and playlists");
}

#[tokio::test]
async fn the_time_machine_goes_to_one_month() {
    let _l = LOCK.lock().await;
    let core = fresh();
    for d in [3, 9, 20] {
        played(&core, data::TRACK_08, local(2023, 3, d, 20)).await;
    }
    played(&core, data::TRACK_02, local(2023, 3, 5, 9)).await;
    played(&core, data::TRACK_02, local(2022, 7, 5, 9)).await;
    let months = api::time_machine_months().await.unwrap();
    let old: Vec<(i32, u32, u32)> = months
        .iter()
        .filter(|m| m.year < 2024)
        .map(|m| (m.year, m.month, m.plays))
        .collect();
    assert_eq!(old, [(2023, 3, 4), (2022, 7, 1)]);
    assert!(
        months
            .windows(2)
            .all(|w| (w[0].year, w[0].month) > (w[1].year, w[1].month))
    );
    let set = api::time_machine(2023, 3, 0).await.unwrap();
    assert_eq!(set.title, "March 2023");
    assert_eq!(got(&set), [data::TRACK_08, data::TRACK_02]);
    assert_eq!(set.reasons[0], "Played 3 times in March 2023");
    assert_eq!(set.reasons[1], "Played once in March 2023");
    assert!(api::time_machine(2019, 1, 0).await.is_err());
    assert!(api::time_machine(2023, 13, 0).await.is_err());
}

#[tokio::test]
async fn forgotten_favourites_were_played_a_lot_and_not_lately() {
    let _l = LOCK.lock().await;
    let core = state::install_for_tests(serene_types::fakes::services(), config());
    // Every sample song has a play this month, so none is forgotten.
    assert!(api::forgotten_favourites(0).await.is_err());
    let mut t = data::sample_tracks()[8].clone();
    t.id = sid("old-love");
    core.services.library.upsert_track(&t).await.unwrap();
    for d in 1..=6 {
        played(&core, "old-love", local(2024, 5, d, 20)).await;
    }
    let set = api::forgotten_favourites(0).await.unwrap();
    assert_eq!(got(&set), ["old-love"]);
    assert_eq!(set.reasons, ["Played 6 times, last in May 2024"]);
}

#[test]
fn a_trip_ends_within_a_minute_when_lengths_allow() {
    // 150 songs of 2:10 to 5:40 by 20 artists.
    let picks: Vec<Pick> = (0..150)
        .map(|i| {
            let ms = 130_000 + (i as u64 * 7919) % 210_000;
            song(i, &format!("a{}", i % 20), ms, (i * 31 % 97) as f64)
        })
        .collect();
    for minutes in [7, 12, 18, 25, 33, 47, 60, 95, 240] {
        let target = minutes * 60_000;
        let set = super::sets::fit_trip(picks.clone(), target);
        let total: i64 = set
            .iter()
            .map(|p| p.track.duration_ms.unwrap() as i64)
            .sum();
        assert!((total - target).abs() <= 60_000, "{minutes} min: {total}");
        let ids: HashSet<_> = set.iter().map(|p| &p.track.id).collect();
        assert_eq!(ids.len(), set.len());
    }
    // No known length: left out. Too little music: all of it.
    let few = vec![song(1, "a", 200_000, 1.0), song(2, "b", 0, 9.0)];
    let set = super::sets::fit_trip(few, 3_600_000);
    assert_eq!(set.len(), 1);
}

#[tokio::test]
async fn trip_and_energy_sets_from_the_library() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let set = api::trip_set(21).await.unwrap();
    got(&set);
    assert!(
        (set.total_ms - 21 * 60_000).abs() <= 60_000,
        "{}",
        set.total_ms
    );
    assert_eq!(set.subtitle, "The last song ends about when you arrive");
    // Longer than the library: everything, and it says so.
    let set = api::trip_set(300).await.unwrap();
    assert!(
        set.subtitle.starts_with("All that fits"),
        "{}",
        set.subtitle
    );
    assert!(api::trip_set(0).await.is_err());

    let mean = |s: &SongSet| {
        let v: Vec<f64> = s
            .tracks
            .iter()
            .filter_map(|t| t.bpm)
            .map(|b| b as f64)
            .collect();
        v.iter().sum::<f64>() / v.len() as f64
    };
    let calm = api::energy_set(0.1, 3).await.unwrap();
    let party = api::energy_set(0.9, 3).await.unwrap();
    assert!(mean(&calm) + 15.0 < mean(&party));
    assert_eq!(calm.title, "Calm");
    // A sound worked out from the file beats the tags.
    let heard = json!({ data::TRACK_09: { "bpm": 171.6, "e": 0.95 } });
    set_device(&core, super::SOUNDS_KEY, heard).await;
    core.moments.lock().sounds = None;
    let party = api::energy_set(0.95, 12).await.unwrap();
    let at = got(&party)
        .iter()
        .position(|i| i == data::TRACK_09)
        .unwrap();
    assert_eq!(party.reasons[at], "Sounds lively, 172 beats a minute");
}

// ---------------------------------------------------------------------------
// Changing direction
// ---------------------------------------------------------------------------

fn context(id: &str) -> Option<PlayContext> {
    Some(PlayContext {
        context_type: models::ContextType::Mix,
        context_id: Some(id.into()),
        title: Some("T".into()),
    })
}

async fn upcoming(core: &Core) -> Vec<st::Track> {
    let ids: Vec<_> = core
        .services
        .queue
        .upcoming(100)
        .into_iter()
        .map(|i| i.track_id)
        .collect();
    core.services.library.tracks(&ids).await.unwrap()
}

/// Song 1 plays, 2 to 5 (same artist) come, one song each way was queued by
/// the person.
async fn playing_nova() -> (Arc<Core>, QueueState) {
    let core = fresh();
    player::play_tracks(ids(&data::TRACKS[..5]), 0, context("x"), false)
        .await
        .unwrap();
    player::add_to_queue(ids(&[data::TRACK_08])).await.unwrap();
    let q = player::play_next(ids(&[data::TRACK_12])).await.unwrap();
    (core, q)
}

fn check_untouched(before: &QueueState, after: &QueueState) {
    assert_eq!(before.items[0].uid, after.items[0].uid, "current changed");
    assert_eq!(after.index, 0);
    assert_eq!(after.items[1].track_id, data::TRACK_12);
    assert_eq!(after.items[1].origin, QueueOrigin::PlayNext);
    assert_eq!(after.items[2].track_id, data::TRACK_08);
    assert_eq!(after.items[2].origin, QueueOrigin::User);
    let ids: HashSet<_> = after.items.iter().map(|i| &i.track_id).collect();
    assert_eq!(ids.len(), after.items.len(), "a song twice");
}

#[tokio::test]
async fn steering_replaces_only_what_the_person_did_not_queue() {
    let _l = LOCK.lock().await;
    let bpm = |v: &[st::Track]| -> Vec<u32> { v.iter().skip(2).filter_map(|t| t.bpm).collect() };
    for kind in [
        SteerKind::Calmer,
        SteerKind::Livelier,
        SteerKind::MoreLikeThis,
        SteerKind::SomethingElse,
        SteerKind::NotThisArtist,
    ] {
        let (core, before) = playing_nova().await;
        let mut rx = player::subscribe().unwrap();
        let said = api::steer(kind).await.unwrap();
        assert!(said.ends_with('.'), "{said}");
        let after = player::queue_state().await.unwrap();
        check_untouched(&before, &after);
        let next = upcoming(&core).await;
        assert!(next.len() > 2, "{kind:?}: nothing new");
        match kind {
            // Neon Tides has 118 beats a minute.
            SteerKind::Calmer => assert!(bpm(&next).iter().all(|b| *b < 118)),
            SteerKind::Livelier => assert!(bpm(&next).iter().all(|b| *b > 118)),
            SteerKind::SomethingElse => {
                assert!(next.iter().skip(2).all(|t| artist_key(t) != NOVA))
            }
            _ => {}
        }
        let mut kinds = Vec::new();
        while let Ok(u) = rx.try_recv() {
            kinds.push(u.kind);
        }
        assert!(kinds.contains(&PlaybackUpdateKind::QueueChanged));
        assert!(kinds.contains(&PlaybackUpdateKind::Preload));
        assert!(!kinds.contains(&PlaybackUpdateKind::NowPlaying));
        let id = after.items.last().unwrap().track_id.clone();
        assert!(api::why_suggested(id).await.unwrap().is_some());
    }
    fresh();
    let e = api::steer(SteerKind::Calmer).await.unwrap_err().to_string();
    assert!(e.contains("Play something first"), "{e}");
}

#[tokio::test]
async fn not_this_artist_holds_everywhere_until_midnight() {
    let _l = LOCK.lock().await;
    let (core, _) = playing_nova().await;
    let said = api::steer(SteerKind::NotThisArtist).await.unwrap();
    assert_eq!(said, "No more Nova Lights today.");
    let none = |v: &[st::Track]| {
        v.iter()
            .all(|t| t.artists.iter().all(|a| a.artist_id.as_str() != NOVA))
    };
    assert!(none(&upcoming(&core).await));
    for set in [
        api::just_play(false, 0).await.unwrap(),
        api::trip_set(15).await.unwrap(),
        api::energy_set(0.6, 0).await.unwrap(),
    ] {
        assert!(set.tracks.iter().all(|t| artist(t) != NOVA));
    }
    let more = player::suggested_after_queue(20).await.unwrap();
    assert!(more.iter().all(|t| artist(t) != NOVA));
    // The queue runs out: what is added keeps to it too.
    let last = player::queue_state().await.unwrap().items.len() as u32 - 1;
    player::skip_to(last).await.unwrap();
    player::skip_next().await.unwrap();
    assert!(none(&upcoming(&core).await));
    let midnight = super::next_midnight(chrono::Local::now());
    let left = midnight - st::now_ms();
    assert!(left > 0 && left <= 25 * 3_600_000, "{left}");
    // The day is over: they are back.
    set_device(
        &core,
        super::NOT_TODAY_KEY,
        json!({ NOVA: st::now_ms() - 1 }),
    )
    .await;
    let set = api::just_play(false, 0).await.unwrap();
    assert!(set.tracks.iter().any(|t| artist(t) == NOVA));
}

#[tokio::test]
async fn only_new_means_never_played() {
    let _l = LOCK.lock().await;
    let (core, before) = playing_nova().await;
    // The whole sample library has been played, so nothing is new.
    let heard: HashSet<String> = core
        .services
        .library
        .play_events(st::TimeRange::all(), false)
        .await
        .unwrap()
        .into_iter()
        .map(|e| e.track_id.0)
        .collect();
    let unheard = data::TRACKS.iter().any(|t| !heard.contains(*t));
    if !unheard {
        assert!(api::steer(SteerKind::OnlyNew).await.is_err());
        let q = player::queue_state().await.unwrap();
        assert_eq!(q.items, before.items, "a failed change leaves the queue");
    }
    let mut t = data::sample_tracks()[2].clone();
    t.id = sid("brand-new");
    t.title = "Brand New".into();
    core.services.library.upsert_track(&t).await.unwrap();
    api::steer(SteerKind::OnlyNew).await.unwrap();
    let next = upcoming(&core).await;
    assert!(next.iter().any(|t| t.id.as_str() == "brand-new"));
    assert!(next.iter().skip(2).all(|t| !heard.contains(t.id.as_str())));
}

#[tokio::test]
async fn the_energy_slider_replaces_the_coming_songs() {
    let _l = LOCK.lock().await;
    let (core, before) = playing_nova().await;
    api::steer_energy(0.0).await.unwrap();
    check_untouched(&before, &player::queue_state().await.unwrap());
    let next = upcoming(&core).await;
    assert!(next.len() > 2 && next.iter().skip(2).all(|t| artist_key(t) != NOVA));
}

async fn wait_for(mut ok: impl FnMut() -> bool) -> bool {
    for _ in 0..200 {
        if ok() {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    false
}

#[tokio::test]
async fn two_quick_skips_in_the_play_button_set_change_direction() {
    let _l = LOCK.lock().await;
    let nova = &data::TRACKS[..5];
    let replaced = |core: &Core| {
        core.services
            .queue
            .upcoming(50)
            .iter()
            .any(|i| i.origin == st::QueueOrigin::Radio)
    };
    let core = fresh();
    player::play_tracks(ids(nova), 0, context("moment:just_play"), false)
        .await
        .unwrap();
    player::skip_next().await.unwrap();
    assert_eq!(core.moments.lock().quick_skips, 1);
    let q = player::skip_next().await.unwrap();
    assert_eq!(q.items[q.index as usize].track_id, data::TRACK_03);
    assert!(wait_for(|| replaced(&core)).await, "no new direction");
    let next = upcoming(&core).await;
    assert!(next.iter().all(|t| artist_key(t) != NOVA));
    assert_eq!(
        core.services.queue.current().unwrap().track_id.as_str(),
        data::TRACK_03
    );

    // Another set, or a song that was given a chance: nothing changes.
    for (ctx, listen) in [("moment:trip", 0), ("moment:just_play", 45_000)] {
        let core = fresh();
        player::play_tracks(ids(nova), 0, context(ctx), false)
            .await
            .unwrap();
        for _ in 0..2 {
            core.player.lock().listen.as_mut().unwrap().last_position_ms = listen;
            player::skip_next().await.unwrap();
        }
        tokio::time::sleep(Duration::from_millis(150)).await;
        assert!(!replaced(&core), "{ctx}");
    }
}

// ---------------------------------------------------------------------------
// Finding by memory
// ---------------------------------------------------------------------------

#[tokio::test]
async fn a_song_is_found_by_when_where_and_how_it_was_heard() {
    let _l = LOCK.lock().await;
    let core = fresh();
    // The Friday before today, at 21:40, in the car.
    let today = chrono::Local::now().date_naive();
    let friday = (1..=7)
        .map(|n| today - chrono::Duration::days(n))
        .find(|d| d.weekday() == chrono::Weekday::Fri)
        .unwrap();
    let at = local(friday.year(), friday.month(), friday.day(), 21);
    super::listen::set_in_car(&core, true, at - 600_000)
        .await
        .unwrap();
    super::listen::set_in_car(&core, false, at + 600_000)
        .await
        .unwrap();
    played(&core, data::TRACK_09, at).await;
    let hits = api::find_by_memory("that slow one in the car last friday night".into(), 0)
        .await
        .unwrap();
    assert_eq!(hits.len(), 1, "{hits:?}");
    assert_eq!(hits[0].track.id, data::TRACK_09);
    let month = friday.format("%b");
    let line = format!("Played Friday {} {month}", friday.day());
    assert!(hits[0].why.starts_with(&line), "{}", hits[0].why);
    assert!(
        hits[0].why.contains(" at 21:40 in the car"),
        "{}",
        hits[0].why
    );
    // The car alone, and it counts for driving sets.
    let hits = api::find_by_memory("in the car".into(), 0).await.unwrap();
    assert_eq!(hits.len(), 1);
    let set = api::just_play(true, 0).await.unwrap();
    let i = got(&set).iter().position(|i| i == data::TRACK_09).unwrap();
    assert_eq!(set.reasons[i], "Played once in the car");
    // Words only, and words nobody can find next to a real time.
    let hits = api::find_by_memory("winter orchard".into(), 0)
        .await
        .unwrap();
    assert_eq!(hits[0].track.id, data::TRACK_07);
    assert!(hits[0].why.starts_with("The title fits"), "{}", hits[0].why);
    let hits = api::find_by_memory("zzzqqq in the car".into(), 0)
        .await
        .unwrap();
    assert_eq!(hits[0].track.id, data::TRACK_09);
    assert!(
        api::find_by_memory("zzzqqq".into(), 0)
            .await
            .unwrap()
            .is_empty()
    );
    assert!(api::find_by_memory("  ".into(), 0).await.is_err());
}

#[tokio::test]
async fn a_song_is_found_by_a_lyric_line_already_read() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let lyrics = json!({ "synced": [
        { "start_ms": 1, "text": "Something else" },
        { "start_ms": 2, "text": "Every window hums a different song" },
    ]});
    core.services
        .plugin_store
        .cache_set(
            serene_lyrics::CACHE_PLUGIN_ID,
            data::TRACK_05,
            &lyrics,
            1000,
        )
        .await
        .unwrap();
    let hits = api::find_by_memory("window hums a different".into(), 5)
        .await
        .unwrap();
    assert_eq!(hits.len(), 1);
    assert_eq!(hits[0].track.id, data::TRACK_05);
    let say = "The lyrics say “Every window hums a different song”";
    assert!(hits[0].why.starts_with(say), "{}", hits[0].why);
}

#[tokio::test]
async fn drives_are_kept_closed_and_pruned() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let drives = || super::read_drives(&core);
    let day = super::DAY_MS;
    let now = 500 * day;
    let car = |on, at| super::listen::set_in_car(&core, on, at);
    car(true, 1).await.unwrap();
    car(true, 5).await.unwrap();
    car(false, 9).await.unwrap();
    car(false, 11).await.unwrap();
    assert_eq!(drives().await, [(1, Some(9))]);
    // Left open: ends by itself, and the old one is gone.
    car(true, now - day).await.unwrap();
    car(true, now).await.unwrap();
    let left = now - day + super::LONGEST_DRIVE_MS;
    assert_eq!(drives().await, [(now - day, Some(left)), (now, None)]);
    set_device(&core, super::CAR_KEY, json!("rubbish")).await;
    car(true, now).await.unwrap();
    assert_eq!(drives().await, [(now, None)]);
}

// ---------------------------------------------------------------------------
// Good part, scores
// ---------------------------------------------------------------------------

#[tokio::test]
async fn the_good_part_follows_its_order_and_never_goes_far_in() {
    let _l = LOCK.lock().await;
    let core = fresh();
    let start = |t: &str| api::good_part_start(t.to_string());
    // Neon Tides lasts 222 s, so 88.8 s is the furthest.
    let heard = json!({
        data::TRACK_01: { "e": 0.5, "i": 15_000 },
        data::TRACK_02: { "e": 0.5, "i": 200_000 },
    });
    set_device(&core, super::SOUNDS_KEY, heard).await;
    assert_eq!(start(data::TRACK_01).await.unwrap(), None, "off by default");
    set_device(&core, "good_part_start", json!(true)).await;
    assert_eq!(start(data::TRACK_01).await.unwrap(), Some(15_000));
    assert_eq!(start(data::TRACK_02).await.unwrap(), None, "too far in");
    assert_eq!(start(data::TRACK_03).await.unwrap(), None, "nothing known");
    // One jump is an accident, two to the same place are a habit.
    let seek = |from, to| api::note_seek(data::TRACK_01.into(), from, to);
    seek(3_000, 42_000).await.unwrap();
    seek(60_000, 43_000).await.unwrap(); // not from the first part
    assert_eq!(start(data::TRACK_01).await.unwrap(), Some(15_000));
    seek(5_000, 47_000).await.unwrap();
    assert_eq!(start(data::TRACK_01).await.unwrap(), Some(42_000));
    api::always_play_full(data::TRACK_01.into(), true)
        .await
        .unwrap();
    assert_eq!(start(data::TRACK_01).await.unwrap(), None);
    assert!(api::plays_full(data::TRACK_01.into()).await.unwrap());
    api::always_play_full(data::TRACK_01.into(), false)
        .await
        .unwrap();
    assert_eq!(start(data::TRACK_01).await.unwrap(), Some(42_000));
}

#[tokio::test]
async fn playback_scores_count_per_day_and_forget_old_days() {
    let _l = LOCK.lock().await;
    let core = fresh();
    assert!(api::playback_scores(0).await.unwrap().is_empty());
    set_device(
        &core,
        "moments.playback_days",
        json!({ "2020-01-01": { "n": 3, "ms": [1, 2, 3], "stops": 0 } }),
    )
    .await;
    for ms in [200, 400, 9_000, -5] {
        api::note_song_start(ms).await.unwrap();
    }
    // Two at once: neither is lost.
    let (a, b) = tokio::join!(
        api::note_music_stop("stall".into()),
        api::note_song_start(300)
    );
    a.unwrap();
    b.unwrap();
    let s = api::playback_scores(0).await.unwrap();
    assert_eq!(s.len(), 1, "the day in 2020 is forgotten");
    assert_eq!(s[0].day, chrono::Local::now().date_naive().to_string());
    assert_eq!((s[0].starts, s[0].stops), (4, 1));
    assert_eq!(s[0].typical_start_ms, 400);
    assert_eq!(s[0].score, 30); // one stop in four songs: all 70 gone
}

// ---------------------------------------------------------------------------
// Night work
// ---------------------------------------------------------------------------

/// The fake matcher with songs that fail in chosen ways.
struct Broken {
    inner: Arc<dyn st::traits::Matcher>,
    /// Never playable.
    dead: Vec<&'static str>,
    /// Playable on the second try.
    stale: Vec<&'static str>,
    /// Every lookup fails like a lost connection.
    offline: std::sync::atomic::AtomicBool,
    tries: AtomicUsize,
    asked: parking_lot::Mutex<Vec<String>>,
}

#[async_trait::async_trait]
impl st::traits::Matcher for Broken {
    async fn candidates(&self, t: &st::Track) -> st::Result<Vec<st::StreamCandidate>> {
        self.inner.candidates(t).await
    }
    async fn resolve(&self, t: &st::Track, q: st::StreamQuality) -> st::Result<st::ResolvedStream> {
        self.tries.fetch_add(1, SeqCst);
        let again = self.asked.lock().iter().any(|x| x == t.id.as_str());
        self.asked.lock().push(t.id.to_string());
        if self.offline.load(SeqCst) {
            return Err(st::SereneError::Network("timed out".into()));
        }
        if self.dead.contains(&t.id.as_str()) || (!again && self.stale.contains(&t.id.as_str())) {
            return Err(st::SereneError::NoStream(t.title.clone()));
        }
        self.inner.resolve(t, q).await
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

fn fresh_broken(dead: &[&'static str], stale: &[&'static str]) -> (Arc<Core>, Arc<Broken>) {
    let mut svc = serene_types::fakes::services();
    let m = Arc::new(Broken {
        inner: svc.matcher.clone(),
        dead: dead.to_vec(),
        stale: stale.to_vec(),
        offline: Default::default(),
        tries: Default::default(),
        asked: Default::default(),
    });
    svc.matcher = m.clone();
    player::PROBE_OVERRIDE.store(1, SeqCst);
    (state::install_for_tests(svc, config()), m)
}

/// Rules without the fake's own wishes, room for `mb`.
async fn rules(core: &Core, enabled: bool, mb: u32) {
    let r = st::DownloadRules {
        enabled,
        storage_limit_mb: mb,
        ..Default::default()
    };
    core.services.downloads.set_rules(r).await.unwrap();
}

async fn downloaded(core: &Core) -> Vec<st::DownloadItem> {
    core.services
        .downloads
        .list(Some(st::DownloadStatus::Done))
        .await
        .unwrap()
}

#[tokio::test]
async fn the_night_saves_likely_songs_inside_the_limit() {
    let _l = LOCK.lock().await;
    let (core, _) = fresh_broken(&[], &[]);
    rules(&core, true, 4096).await;
    let before = downloaded(&core).await.len();
    let r = api::run_nightly().await.unwrap();
    assert!(r.saved > 0, "{r:?}");
    assert_eq!(downloaded(&core).await.len(), before + r.saved as usize);
    assert_eq!(api::last_nightly().await.unwrap(), Some(r));
    // Room for hardly anything: the limit holds and nothing is thrown out.
    let (core, _) = fresh_broken(&[], &[]);
    let before = downloaded(&core).await;
    let used: u64 = before.iter().filter_map(|d| d.bytes_total).sum();
    rules(&core, true, (used / 1024 / 1024) as u32 + 9).await;
    let r = api::run_nightly().await.unwrap();
    assert!(r.saved <= 1, "{r:?}");
    let after = downloaded(&core).await;
    assert!(
        before
            .iter()
            .all(|d| after.iter().any(|a| a.track_id == d.track_id))
    );
}

#[tokio::test]
async fn the_night_saves_what_the_other_device_played() {
    let _l = LOCK.lock().await;
    for (on, private, saved) in [
        (true, false, true),
        (false, false, false),
        (true, true, false),
    ] {
        let (core, _) = fresh_broken(&[], &[]);
        rules(&core, true, 4096).await;
        set_device(&core, "nightly_other_devices", json!(on)).await;
        // A song nobody here plays, likes or keeps in a playlist.
        let s = &core.services;
        let mut t = data::sample_tracks().swap_remove(0);
        t.id = st::SereneId::new();
        t.title = "Only On The Tablet".into();
        t.isrc = None;
        let id = t.id.clone();
        s.library.upsert_track(&t).await.unwrap();
        s.library
            .record_play(&st::PlayEvent {
                id: st::SereneId::new(),
                track_id: id.clone(),
                device_id: st::DeviceId("the-tablet".into()),
                started_at: st::now_ms() - 3 * 86_400_000,
                seconds_played: 200,
                track_duration_ms: Some(200_000),
                completed: true,
                skipped: false,
                private,
                context_type: None,
                context_id: None,
                plugin_id: None,
                tz_offset_min: 0,
            })
            .await
            .unwrap();
        let elsewhere = crate::moments::nightly::tests_elsewhere(&core).await;
        assert_eq!(elsewhere.contains(&id), !private);
        api::run_nightly().await.unwrap();
        let row = s.device_store.download(&id).await.unwrap();
        if saved {
            // Asked for (the made-up song has no source in the fakes).
            assert_eq!(row.unwrap().smart_reason.as_deref(), Some("cache"));
        } else if private {
            assert!(row.is_none());
        }
    }
}

#[tokio::test]
async fn the_night_repairs_what_it_can_and_names_what_it_cannot() {
    let _l = LOCK.lock().await;
    let (core, m) = fresh_broken(&[data::TRACK_10], &[data::TRACK_06]);
    // Smart downloads off: nothing is saved, songs are still looked at.
    rules(&core, false, 4096).await;
    // Two songs the person chose a version for: one is gone at its source.
    let lib = &core.services.library;
    let chosen = data::sample_tracks().swap_remove(3);
    let real = m.inner.resolve(&chosen, st::StreamQuality::High).await;
    let real = real.unwrap();
    lib.set_stream_pick(&sid(data::TRACK_04), data::PLUGIN_TEST_SOURCE, "gone", None)
        .await
        .unwrap();
    lib.set_stream_pick(&sid(data::TRACK_11), "switched.off", "x", None)
        .await
        .unwrap();
    let r = api::run_nightly().await.unwrap();
    assert_eq!(r.saved, 0);
    assert!(r.checked >= 5, "{r:?}");
    assert_eq!(r.still_broken, ["Velvet Weather - Sable & June"]);
    assert!(r.repaired >= 1, "{r:?}");
    let pick = |t: &'static str| {
        let lib = lib.clone();
        async move { lib.stream_pick(&sid(t)).await.unwrap() }
    };
    if real.origin == st::StreamOrigin::Remote {
        assert_eq!(pick(data::TRACK_04).await, None, "the dead choice went");
    }
    assert!(
        pick(data::TRACK_11).await.is_some(),
        "no proof, so it stays"
    );
}

#[tokio::test]
async fn a_night_without_connection_touches_nothing() {
    let _l = LOCK.lock().await;
    let (core, m) = fresh_broken(&[], &[]);
    rules(&core, false, 4096).await;
    let id = sid(data::TRACK_04);
    let lib = core.services.library.clone();
    lib.set_stream_pick(&id, data::PLUGIN_TEST_SOURCE, "gone", None)
        .await
        .unwrap();
    m.offline.store(true, SeqCst);
    let r = api::run_nightly().await.unwrap();
    assert_eq!((r.checked, r.repaired), (0, 0));
    assert!(r.still_broken.is_empty());
    assert!(lib.stream_pick(&id).await.unwrap().is_some());
    assert!(m.tries.load(SeqCst) <= 3, "it goes on asking");
    // Mobile data, no network, not charging, switched off: nothing at all.
    m.offline.store(false, SeqCst);
    let tries = m.tries.load(SeqCst);
    let set = |network, charging| {
        *core.network.write() = network;
        core.services
            .downloads
            .set_conditions(st::DeviceConditions {
                network,
                charging,
                free_bytes: None,
            })
    };
    rules(&core, true, 4096).await;
    for n in [st::NetworkKind::Mobile, st::NetworkKind::None] {
        set(n, true).await.unwrap();
        let r = api::run_nightly().await.unwrap();
        assert_eq!((r.saved, r.checked), (0, 0), "{n:?}");
    }
    let mut only = core.services.downloads.rules().await.unwrap();
    only.only_while_charging = true;
    core.services.downloads.set_rules(only).await.unwrap();
    set(st::NetworkKind::Wifi, false).await.unwrap();
    assert_eq!(api::run_nightly().await.unwrap().checked, 0);
    set(st::NetworkKind::Wifi, true).await.unwrap();
    set_device(&core, "nightly_enabled", json!(false)).await;
    assert_eq!(api::run_nightly().await.unwrap().checked, 0);
    assert_eq!(m.tries.load(SeqCst), tries);
}

#[tokio::test]
async fn checking_goes_on_where_it_stopped() {
    let _l = LOCK.lock().await;
    let (core, m) = fresh_broken(&[], &[]);
    rules(&core, false, 4096).await;
    set_device(&core, "moments.nightly_checked", json!(data::TRACK_06)).await;
    api::run_nightly().await.unwrap();
    let asked = m.asked.lock().clone();
    assert!(asked[0].as_str() > data::TRACK_06, "{asked:?}");
    assert!(
        asked.iter().any(|t| t.as_str() < data::TRACK_06),
        "{asked:?}"
    );
}

#[tokio::test]
async fn saved_songs_are_listened_to_once() {
    let _l = LOCK.lock().await;
    let core = fresh();
    for d in downloaded(&core).await {
        core.services
            .device_store
            .delete_download(&d.track_id)
            .await
            .unwrap();
    }
    let dir = std::env::temp_dir().join(format!("serene-moments-{}", st::SereneId::new()));
    std::fs::create_dir_all(&dir).unwrap();
    let rate = 8_000u32;
    let n = rate * 20;
    let mut wav = Vec::new();
    wav.extend(b"RIFF");
    wav.extend((36 + n * 2).to_le_bytes());
    wav.extend(b"WAVEfmt ");
    wav.extend(16u32.to_le_bytes());
    wav.extend([1u16, 1].map(u16::to_le_bytes).concat());
    wav.extend([rate, rate * 2].map(u32::to_le_bytes).concat());
    wav.extend([2u16, 16].map(u16::to_le_bytes).concat());
    wav.extend(b"data");
    wav.extend((n * 2).to_le_bytes());
    for i in 0..n {
        let click = i % (rate / 2) < 200;
        let v = if click && i % 8 < 4 { 20_000i16 } else { 0 };
        wav.extend(v.to_le_bytes());
    }
    std::fs::write(dir.join("a.wav"), wav).unwrap();
    std::fs::write(dir.join("b.webm"), b"opus").unwrap();
    for (t, f) in [(data::TRACK_01, "a.wav"), (data::TRACK_02, "b.webm")] {
        let mut row = serene_downloads::kept_for_a_while(&sid(t));
        row.status = st::DownloadStatus::Done;
        row.file_path = Some(dir.join(f).to_string_lossy().into_owned());
        core.services
            .device_store
            .upsert_download(&row)
            .await
            .unwrap();
    }
    // One already listened to by an older version, before loudness was kept.
    let mut song = core
        .services
        .library
        .track(&sid(data::TRACK_01))
        .await
        .unwrap()
        .unwrap();
    song.loudness_lufs = None;
    core.services.library.upsert_track(&song).await.unwrap();
    assert_eq!(api::song_sound(data::TRACK_01.into()).await.unwrap(), None);
    super::save_sounds(
        &core,
        [(data::TRACK_01.to_string(), Default::default())].into(),
    )
    .await
    .unwrap();
    assert_eq!(api::analyse_saved_songs(5).await.unwrap(), 1);
    let song = core
        .services
        .library
        .track(&sid(data::TRACK_01))
        .await
        .unwrap()
        .unwrap();
    assert!(song.loudness_lufs.is_some_and(|l| l < 0.0), "{song:?}");
    // Read back from storage, not from memory.
    core.moments.lock().sounds = None;
    let s = api::song_sound(data::TRACK_01.into())
        .await
        .unwrap()
        .unwrap();
    assert!((s.bpm.unwrap() - 120.0).abs() <= 2.0, "{s:?}");
    assert_eq!(api::song_sound(data::TRACK_02.into()).await.unwrap(), None);
    let all = super::stored_sounds(&core).await;
    assert!(all[data::TRACK_02].failed.is_some(), "not tried again");
    assert_eq!(api::analyse_saved_songs(5).await.unwrap(), 0);
    std::fs::remove_dir_all(&dir).ok();
}

// ---------------------------------------------------------------------------
// An unsure match chosen by the AI
// ---------------------------------------------------------------------------

#[tokio::test]
async fn a_song_no_source_could_play_starts_once_a_match_is_chosen() {
    let _l = LOCK.lock().await;
    let (core, m) = fresh_broken(&[], &[data::TRACK_01]);
    let playing = |core: &Core| {
        let p = core.player.lock();
        p.current_stream.as_ref().map(|s| s.track_id.to_string())
    };
    // The only song: it stays the current one after failing.
    player::MATCH_HELP_OVERRIDE.store(1, SeqCst);
    let play = player::play_tracks(ids(&[data::TRACK_01]), 0, None, false);
    assert!(play.await.is_err(), "the failure is reported at once");
    assert!(wait_for(|| playing(&core).as_deref() == Some(data::TRACK_01)).await);
    assert_eq!(m.tries.load(SeqCst), 2);

    // With a next song the skip goes on, and the first one is not started.
    let (core, _) = fresh_broken(&[], &[data::TRACK_01]);
    player::MATCH_HELP_OVERRIDE.store(1, SeqCst);
    player::play_tracks(ids(&[data::TRACK_01, data::TRACK_02]), 0, None, false)
        .await
        .unwrap();
    tokio::time::sleep(Duration::from_millis(100)).await;
    assert_eq!(playing(&core).as_deref(), Some(data::TRACK_02));

    // The connection's fault: the AI is not asked.
    let (_core, m) = fresh_broken(&[], &[]);
    m.offline.store(true, SeqCst);
    player::MATCH_HELP_OVERRIDE.store(1, SeqCst);
    player::play_tracks(ids(&[data::TRACK_01]), 0, None, false)
        .await
        .unwrap();
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(player::MATCH_HELP_OVERRIDE.swap(0, SeqCst), 1);
}
