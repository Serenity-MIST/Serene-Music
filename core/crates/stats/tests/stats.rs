//! Tests for `StatsService` against the in-memory fake store.

use chrono::NaiveDate;
use serene_stats::{StatsService, format_duration};
use serene_types::fakes::FakeLibraryStore;
use serene_types::fakes::data::*;
use serene_types::traits::{LibraryStore, Stats};
use serene_types::*;
use std::sync::Arc;

const PC_UNKNOWN: &str = "01938a00-0000-7000-8000-0000000de0ff";

fn utc(y: i32, m: u32, d: u32, h: u32, mi: u32) -> UnixMs {
    NaiveDate::from_ymd_opt(y, m, d)
        .unwrap()
        .and_hms_opt(h, mi, 0)
        .unwrap()
        .and_utc()
        .timestamp_millis()
}

#[allow(clippy::too_many_arguments)]
fn ev(
    n: u32,
    track: &str,
    device: &str,
    at: UnixMs,
    secs: u32,
    private: bool,
    off: i32,
) -> PlayEvent {
    PlayEvent {
        id: sid(&format!("01938a00-0000-7000-8002-{n:012}")),
        track_id: sid(track),
        device_id: DeviceId(device.into()),
        started_at: at,
        seconds_played: secs,
        track_duration_ms: None,
        completed: true,
        skipped: false,
        private,
        context_type: None,
        context_id: None,
        plugin_id: None,
        tz_offset_min: off,
    }
}

/// Library with the sample artists, albums and tracks, device "Phone" only,
/// and no play events.
async fn empty_store() -> Arc<FakeLibraryStore> {
    let s = Arc::new(FakeLibraryStore::new(DeviceId(DEVICE_PHONE.into())));
    for a in sample_artists() {
        s.upsert_artist(&a).await.unwrap();
    }
    for a in sample_albums() {
        s.upsert_album(&a).await.unwrap();
    }
    for t in sample_tracks() {
        s.upsert_track(&t).await.unwrap();
    }
    s.register_device("Phone", Platform::Android).await.unwrap();
    s
}

async fn store_with(events: &[PlayEvent]) -> Arc<FakeLibraryStore> {
    let s = empty_store().await;
    for e in events {
        s.record_play(e).await.unwrap();
    }
    s
}

fn service(s: &Arc<FakeLibraryStore>, now: UnixMs) -> StatsService {
    StatsService::new(s.clone()).with_clock(Arc::new(move || now))
}

/// The hand-built history. All times UTC, offset +120 (local = UTC + 2 h).
///
/// | n  | track | device | UTC start        | secs | local start          |
/// |----|-------|--------|------------------|------|----------------------|
/// | 0  | T06   | PC     | 2025-06-10 12:00 |   60 | Tue Jun 10 14:00     |
/// | 8  | T01   | Phone  | 2026-09-15 12:00 |  100 | Tue Sep 15 14:00     |
/// | 1  | T01   | Phone  | 2026-10-31 21:50 | 1200 | Sat Oct 31 23:50     |
/// | 2  | T01   | Phone  | 2026-11-01 22:30 |  180 | Mon Nov 2 00:30      |
/// | 3  | T06   | PC     | 2026-11-02 10:00 |  240 | Mon Nov 2 12:00      |
/// | 4  | T10   | Phone  | 2026-11-03 08:00 |  300 | Tue Nov 3 10:00      |
/// | 5  | T11   | Phone  | 2026-11-04 07:15 |  120 | Wed Nov 4 09:15      |
/// | 6  | T01   | PC     | 2026-11-04 09:00 |   60 | Wed Nov 4 11:00      |
/// | 7  | T10   | Phone  | 2026-11-04 10:00 | 3600 | private, never counted |
///
/// PC is not a registered device ("Unknown device"). "Now" is
/// 2026-11-04 12:00 UTC (Wednesday, 14:00 local).
fn history() -> Vec<PlayEvent> {
    let (ph, pc) = (DEVICE_PHONE, PC_UNKNOWN);
    vec![
        ev(0, TRACK_06, pc, utc(2025, 6, 10, 12, 0), 60, false, 120),
        ev(8, TRACK_01, ph, utc(2026, 9, 15, 12, 0), 100, false, 120),
        ev(1, TRACK_01, ph, utc(2026, 10, 31, 21, 50), 1200, false, 120),
        ev(2, TRACK_01, ph, utc(2026, 11, 1, 22, 30), 180, false, 120),
        ev(3, TRACK_06, pc, utc(2026, 11, 2, 10, 0), 240, false, 120),
        ev(4, TRACK_10, ph, utc(2026, 11, 3, 8, 0), 300, false, 120),
        ev(5, TRACK_11, ph, utc(2026, 11, 4, 7, 15), 120, false, 120),
        ev(6, TRACK_01, pc, utc(2026, 11, 4, 9, 0), 60, false, 120),
        ev(7, TRACK_10, ph, utc(2026, 11, 4, 10, 0), 3600, true, 120),
    ]
}

fn now() -> UnixMs {
    utc(2026, 11, 4, 12, 0)
}

async fn hand_service() -> StatsService {
    service(&store_with(&history()).await, now())
}

fn track_ids<T>(v: &[TopEntry<T>], f: impl Fn(&T) -> String) -> Vec<String> {
    v.iter().map(|e| f(&e.item)).collect()
}

// ---------------------------------------------------------------------------
// 1. Hand-built history
// ---------------------------------------------------------------------------

#[tokio::test]
async fn hand_totals_all_time() {
    let s = hand_service().await;
    let t = s.totals(StatsPeriod::AllTime).await.unwrap();
    // 60+100+1200+180+240+300+120+60 = 2260 s (the private hour is left out).
    assert_eq!(t.plays, 8);
    assert_eq!(t.total.ms, 2_260_000);
    assert_eq!(t.total.exact_minutes, 37);
    assert_eq!(t.total.text, "37 min");
    // Phone: 100+1200+180+300+120 = 1900 s. PC: 60+240+60 = 360 s.
    assert_eq!(t.per_device.len(), 2);
    assert_eq!(t.per_device[0].device_id.0, DEVICE_PHONE);
    assert_eq!(t.per_device[0].device_name, "Phone");
    assert_eq!(t.per_device[0].time.ms, 1_900_000);
    assert_eq!(t.per_device[0].time.text, "31 min");
    assert_eq!(t.per_device[1].device_id.0, PC_UNKNOWN);
    assert_eq!(t.per_device[1].device_name, "Unknown device");
    assert_eq!(t.per_device[1].time.ms, 360_000);
    assert_eq!(t.per_device[1].time.text, "6 min");
}

#[tokio::test]
async fn hand_top_lists() {
    let s = hand_service().await;
    let all = StatsPeriod::AllTime;

    // T01: 4 plays, 1540 s. T06: 2 plays, 300 s. T10: 1 play, 300 s.
    // T11: 1 play, 120 s (T10 ahead of T11 on time).
    let tracks = s.top_tracks(all, 10).await.unwrap();
    assert_eq!(
        track_ids(&tracks, |t| t.id.0.clone()),
        vec![TRACK_01, TRACK_06, TRACK_10, TRACK_11]
    );
    assert_eq!(
        tracks.iter().map(|e| e.rank).collect::<Vec<_>>(),
        vec![1, 2, 3, 4]
    );
    assert_eq!(
        tracks.iter().map(|e| e.plays).collect::<Vec<_>>(),
        vec![4, 2, 1, 1]
    );
    assert_eq!(tracks[0].time.ms, 1_540_000);
    assert_eq!(tracks[0].time.text, "25 min");
    assert_eq!(s.top_tracks(all, 2).await.unwrap().len(), 2);
    assert!(s.top_tracks(all, 0).await.unwrap().is_empty());

    // Artists (main credits only; Nova is only "featured" on T11):
    // Nova 4 plays; Sable (T10 + T11) 2 plays 420 s; Quiet 2 plays 300 s.
    let artists = s.top_artists(all, 10).await.unwrap();
    assert_eq!(
        track_ids(&artists, |a| a.id.0.clone()),
        vec![ARTIST_NOVA, ARTIST_SABLE, ARTIST_QUIET]
    );
    assert_eq!(
        artists.iter().map(|e| e.plays).collect::<Vec<_>>(),
        vec![4, 2, 2]
    );
    assert_eq!(artists[1].time.ms, 420_000);

    // Albums: Neon 4; Velvet 2 (420 s); Slow 2 (300 s).
    let albums = s.top_albums(all, 10).await.unwrap();
    assert_eq!(
        track_ids(&albums, |a| a.id.0.clone()),
        vec![ALBUM_NEON, ALBUM_VELVET, ALBUM_SLOW]
    );

    // Genres: electronic and synthpop 4 plays each (tie: name order), then
    // r&b and soul 2 plays 420 s (tie: name order), then indie folk 2 / 300 s.
    let genres = s.top_genres(all, 10).await.unwrap();
    assert_eq!(
        track_ids(&genres, |g| g.name.clone()),
        vec!["electronic", "synthpop", "r&b", "soul", "indie folk"]
    );
    assert_eq!(genres[0].plays, 4);
}

#[tokio::test]
async fn hand_streaks() {
    let s = hand_service().await;
    // Local days: 2025-06-10, 2026-09-15, 10-31, 11-02, 11-03, 11-04.
    // Longest run = Nov 2, 3, 4. Today (Nov 4) is played, so current = 3.
    let st = s.streaks().await.unwrap();
    assert_eq!(st.longest_days, 3);
    assert_eq!(st.longest_start.as_deref(), Some("2026-11-02"));
    assert_eq!(st.longest_end.as_deref(), Some("2026-11-04"));
    assert_eq!(st.current_days, 3);

    // Clock on Nov 5 14:00 local: nothing yet today, counts from yesterday.
    let s5 = service(&store_with(&history()).await, utc(2026, 11, 5, 12, 0));
    assert_eq!(s5.streaks().await.unwrap().current_days, 3);
    // Nov 6: yesterday is empty too, streak is broken.
    let s6 = service(&store_with(&history()).await, utc(2026, 11, 6, 12, 0));
    let st6 = s6.streaks().await.unwrap();
    assert_eq!(st6.current_days, 0);
    assert_eq!(st6.longest_days, 3);
}

#[tokio::test]
async fn hand_heatmap_splits_hours() {
    let s = hand_service().await;
    let h = s.heatmap(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(h.minutes.len(), 7);
    assert!(h.minutes.iter().all(|r| r.len() == 24));
    // e1: 20 min from Sat 23:50 -> 10 min Sat h23 + 10 min Sun h0.
    assert_eq!(h.minutes[5][23], 10);
    assert_eq!(h.minutes[6][0], 10);
    // e2 Mon 00:30 (180 s) -> 3. e3 Mon 12:00 (240 s) -> 4.
    assert_eq!(h.minutes[0][0], 3);
    assert_eq!(h.minutes[0][12], 4);
    // e4 Tue 10:00 (300 s) -> 5. e8 + e0 Tue 14:00 (100 + 60 s) -> 2.
    assert_eq!(h.minutes[1][10], 5);
    assert_eq!(h.minutes[1][14], 2);
    // e5 Wed 09:15 (120 s) -> 2. e6 Wed 11:00 (60 s) -> 1.
    assert_eq!(h.minutes[2][9], 2);
    assert_eq!(h.minutes[2][11], 1);
    assert_eq!(h.max_minutes, 10);
    let sum: u32 = h.minutes.iter().flatten().sum();
    assert_eq!(sum, 10 + 10 + 3 + 4 + 5 + 2 + 2 + 1);
}

#[tokio::test]
async fn hand_periods_relative_to_clock() {
    let s = hand_service().await;
    // Today (Nov 4 local): e5 + e6 = 180 s. The private play is not counted.
    let t = s.totals(StatsPeriod::Today).await.unwrap();
    assert_eq!((t.plays, t.total.ms), (2, 180_000));
    assert_eq!(t.total.text, "3 min");
    // This week (Mon Nov 2 ..): e2 (Mon 00:30 local, Sunday in UTC!), e3,
    // e4, e5, e6 = 180+240+300+120+60 = 900 s. e1 (Sat) is last week.
    let w = s.totals(StatsPeriod::ThisWeek).await.unwrap();
    assert_eq!((w.plays, w.total.ms), (5, 900_000));
    // This month = November: same five (e1 is local Oct 31 23:50).
    let m = s.totals(StatsPeriod::ThisMonth).await.unwrap();
    assert_eq!((m.plays, m.total.ms), (5, 900_000));
    // This year = 2026: everything except e0.
    let y = s.totals(StatsPeriod::ThisYear).await.unwrap();
    assert_eq!((y.plays, y.total.ms), (7, 2_200_000));
    // Heatmap for today only has e5 and e6.
    let h = s.heatmap(StatsPeriod::Today).await.unwrap();
    assert_eq!(h.minutes[2][9], 2);
    assert_eq!(h.minutes[2][11], 1);
    assert_eq!(h.max_minutes, 2);
    assert_eq!(h.minutes.iter().flatten().sum::<u32>(), 3);
}

#[tokio::test]
async fn hand_summary() {
    let s = hand_service().await;
    let sum = s.summary(StatsPeriod::Today).await.unwrap();
    assert_eq!(sum.period, StatsPeriod::Today);
    assert_eq!(sum.totals.plays, 2);
    // Today: T11 (Sable main, Neon-free) and T01.
    assert_eq!(
        track_ids(&sum.top_tracks, |t| t.id.0.clone()),
        vec![TRACK_11, TRACK_01]
    );
    assert_eq!(sum.streaks.current_days, 3);
    assert_eq!(sum.streaks.longest_days, 3);
    assert_eq!(sum.heatmap.max_minutes, 2);
    assert!(sum.top_tracks.len() <= 10);
}

#[tokio::test]
async fn hand_recap() {
    let s = hand_service().await;
    let r = s.recap(2026).await.unwrap();
    assert_eq!(r.year, 2026);
    // 2026: 2200 s over 7 plays.
    assert_eq!(r.totals.plays, 7);
    assert_eq!(r.totals.total.ms, 2_200_000);
    // Sep 100 s -> 1 min; Oct 1200 s -> 20 min; Nov 900 s -> 15 min.
    assert_eq!(
        r.minutes_per_month,
        vec![0, 0, 0, 0, 0, 0, 0, 0, 1, 20, 15, 0]
    );
    assert_eq!(r.top_month, Some(10));
    assert_eq!(r.longest_streak_days, 3);
    // Quiet Hours were first played in 2025; Nova Lights and Sable & June
    // were discovered in 2026.
    assert_eq!(r.new_artists_discovered, 2);
    assert_eq!(
        track_ids(&r.top_tracks, |t| t.id.0.clone()),
        vec![TRACK_01, TRACK_10, TRACK_06, TRACK_11]
    );

    let r25 = s.recap(2025).await.unwrap();
    assert_eq!(r25.totals.plays, 1);
    assert_eq!(r25.new_artists_discovered, 1);
    assert_eq!(r25.top_month, Some(6));
    assert_eq!(r25.minutes_per_month[5], 1);

    let r24 = s.recap(2024).await.unwrap();
    assert_eq!(r24.totals.plays, 0);
    assert_eq!(r24.top_month, None);
    assert_eq!(r24.minutes_per_month, vec![0; 12]);
    assert_eq!(r24.new_artists_discovered, 0);
    assert_eq!(r24.longest_streak_days, 0);
    assert!(r24.top_tracks.is_empty());
}

#[tokio::test]
async fn private_plays_are_in_store_but_not_counted() {
    let st = store_with(&history()).await;
    let all = st.play_events(TimeRange::all(), true).await.unwrap();
    assert_eq!(all.len(), 9);
    assert_eq!(all.iter().filter(|e| e.private).count(), 1);
    let s = service(&st, now());
    assert_eq!(s.totals(StatsPeriod::AllTime).await.unwrap().plays, 8);
}

#[tokio::test]
async fn recap_top_month_tie_goes_to_earlier_month() {
    let st = store_with(&[
        ev(
            1,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 3, 10, 12, 0),
            600,
            false,
            0,
        ),
        ev(
            2,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 7, 10, 12, 0),
            600,
            false,
            0,
        ),
    ])
    .await;
    let r = service(&st, now()).recap(2026).await.unwrap();
    assert_eq!(r.top_month, Some(3));
}

// ---------------------------------------------------------------------------
// 2. Sample data
// ---------------------------------------------------------------------------

#[tokio::test]
async fn sample_data_totals_match_non_private_events() {
    let st = Arc::new(FakeLibraryStore::with_sample_data());
    let s = StatsService::new(st.clone());
    let all = st.play_events(TimeRange::all(), true).await.unwrap();
    let public: Vec<&PlayEvent> = all.iter().filter(|e| !e.private && !e.skipped).collect();
    assert_eq!(
        all.iter().filter(|e| e.private).count(),
        PRIVATE_PLAY_EVENT_COUNT
    );

    let t = s.totals(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(t.plays as usize, public.len());
    let expected_ms: u64 = public.iter().map(|e| e.seconds_played as u64 * 1000).sum();
    assert_eq!(t.total.ms, expected_ms);
    assert_eq!(t.total.exact_minutes, expected_ms / 60_000);
    let split: u64 = t.per_device.iter().map(|d| d.time.ms).sum();
    assert_eq!(split, expected_ms);
    let names: Vec<&str> = t
        .per_device
        .iter()
        .map(|d| d.device_name.as_str())
        .collect();
    assert!(names.contains(&"Phone") && names.contains(&"PC"));
    assert!(t.per_device[0].time.ms >= t.per_device[1].time.ms);

    // Top tracks agree with an independent count.
    let tops = s.top_tracks(StatsPeriod::AllTime, 100).await.unwrap();
    assert_eq!(
        tops.iter().map(|e| e.plays).sum::<u32>() as usize,
        public.len()
    );
    let mut counts = std::collections::HashMap::new();
    for e in &public {
        *counts.entry(e.track_id.0.clone()).or_insert(0u32) += 1;
    }
    for e in &tops {
        assert_eq!(counts[&e.item.id.0], e.plays);
    }
    // The three private events of the heaviest track cannot push it down:
    // PLAY_WEIGHTS[0] = 7 plays of TRACK_01 before any are made private.
    assert!(PLAY_WEIGHTS[0] >= tops[0].plays as usize);

    // Everything for one screen works and respects the limit.
    let sum = s.summary(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(sum.totals, t);
    assert!(sum.top_tracks.len() <= 10 && sum.top_artists.len() <= 3);
    assert_eq!(sum.heatmap.minutes.len(), 7);
}

// ---------------------------------------------------------------------------
// 3. format_duration
// ---------------------------------------------------------------------------

#[test]
fn format_duration_table() {
    const MIN: u64 = 60_000;
    const H: u64 = 60 * MIN;
    const D: u64 = 24 * H;
    let cases: [(u64, &str, u64); 11] = [
        (0, "0 min", 0),
        (59_000, "0 min", 0),
        (45 * MIN, "45 min", 45),
        (60 * MIN, "1 h", 60),
        (3 * H + 20 * MIN, "3 h 20 min", 200),
        (23 * H + 59 * MIN, "23 h 59 min", 1439),
        (24 * H, "1 d", 1440),
        (2 * D + 4 * H, "2 d 4 h", 2 * 1440 + 4 * 60),
        (18 * D + 6 * H, "18 d 6 h", 18 * 1440 + 360),
        (10 * D, "10 d", 10 * 1440),
        (D + 30 * MIN, "1 d", 1440 + 30),
    ];
    for (ms, text, minutes) in cases {
        let d = format_duration(ms);
        assert_eq!(d.text, text, "{ms}");
        assert_eq!(d.ms, ms);
        assert_eq!(d.exact_minutes, minutes, "{ms}");
    }
    let st = StatsService::new(Arc::new(FakeLibraryStore::new(DeviceId("x".into()))));
    assert_eq!(st.format_duration(3 * H + 20 * MIN).text, "3 h 20 min");
}

// ---------------------------------------------------------------------------
// 4. Period edges
// ---------------------------------------------------------------------------

#[tokio::test]
async fn year_boundary_in_positive_and_negative_offsets() {
    let st = store_with(&[
        // Local 2026-01-01 01:00 (UTC is still 2025-12-31): 2026.
        ev(
            1,
            TRACK_01,
            DEVICE_PHONE,
            utc(2025, 12, 31, 23, 0),
            60,
            false,
            120,
        ),
        // Local 2025-12-31 22:00 (UTC is already 2026-01-01): 2025.
        ev(
            2,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 1, 1, 3, 0),
            120,
            false,
            -300,
        ),
        // Local 2026-12-31 20:00 (UTC is 2027-01-01): 2026.
        ev(
            3,
            TRACK_01,
            DEVICE_PHONE,
            utc(2027, 1, 1, 1, 0),
            30,
            false,
            -300,
        ),
        // Local 2027-01-01 01:30 (UTC is 2026-12-31): 2027.
        ev(
            4,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 12, 31, 23, 30),
            600,
            false,
            120,
        ),
    ])
    .await;
    let s = service(&st, now());
    let y = |year| StatsPeriod::Year { year };
    let t26 = s.totals(y(2026)).await.unwrap();
    assert_eq!((t26.plays, t26.total.ms), (2, 90_000));
    let t25 = s.totals(y(2025)).await.unwrap();
    assert_eq!((t25.plays, t25.total.ms), (1, 120_000));
    let t27 = s.totals(y(2027)).await.unwrap();
    assert_eq!((t27.plays, t27.total.ms), (1, 600_000));
    // The clock is in 2026, so ThisYear is the same as Year 2026.
    let ty = s.totals(StatsPeriod::ThisYear).await.unwrap();
    assert_eq!(ty, t26);
    // Absurd year: nothing, no panic.
    assert_eq!(s.totals(y(i32::MAX)).await.unwrap().plays, 0);
}

#[tokio::test]
async fn this_week_monday_boundary_uses_each_events_offset() {
    // Clock: Monday 2026-11-02 03:00 UTC.
    let st = store_with(&[
        // Sun Nov 1 23:59 UTC, offset 0: last week.
        ev(
            1,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 1, 23, 59),
            60,
            false,
            0,
        ),
        // Mon Nov 2 00:00 UTC, offset 0: this week.
        ev(
            2,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 2, 0, 0),
            60,
            false,
            0,
        ),
        // Sun Nov 1 22:30 UTC, offset +120 = Mon 00:30 local: this week.
        ev(
            3,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 1, 22, 30),
            60,
            false,
            120,
        ),
        // Sun Nov 8 23:59 UTC, offset 0: still this week.
        ev(
            4,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 8, 23, 59),
            60,
            false,
            0,
        ),
        // Mon Nov 9 00:00 UTC, offset 0: next week.
        ev(
            5,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 9, 0, 0),
            60,
            false,
            0,
        ),
    ])
    .await;
    let s = service(&st, utc(2026, 11, 2, 3, 0));
    let t = s.totals(StatsPeriod::ThisWeek).await.unwrap();
    assert_eq!(t.plays, 3);
    assert_eq!(t.total.ms, 180_000);
}

#[tokio::test]
async fn custom_range_is_half_open() {
    let st = store_with(&history()).await;
    let s = service(&st, now());
    let e3 = utc(2026, 11, 2, 10, 0);
    let e5 = utc(2026, 11, 4, 7, 15);
    // [e3, e5): e3 (start included), e4; e5 excluded.
    let t = s
        .totals(StatsPeriod::Custom { from: e3, to: e5 })
        .await
        .unwrap();
    assert_eq!((t.plays, t.total.ms), (2, 540_000));
    let one = s
        .totals(StatsPeriod::Custom {
            from: e3,
            to: e3 + 1,
        })
        .await
        .unwrap();
    assert_eq!(one.plays, 1);
    let none = s
        .totals(StatsPeriod::Custom { from: e3, to: e3 })
        .await
        .unwrap();
    assert_eq!(none.plays, 0);
    assert_eq!(none.total.text, "0 min");
    // Inverted range: empty, no panic.
    let inv = s
        .totals(StatsPeriod::Custom { from: e5, to: e3 })
        .await
        .unwrap();
    assert_eq!(inv.plays, 0);
}

// ---------------------------------------------------------------------------
// 5. Merges and odd data
// ---------------------------------------------------------------------------

#[tokio::test]
async fn merged_track_ids_count_together() {
    let st = store_with(&[
        ev(
            1,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 1, 10, 0),
            100,
            false,
            0,
        ),
        ev(
            2,
            TRACK_02,
            DEVICE_PHONE,
            utc(2026, 11, 2, 10, 0),
            200,
            false,
            0,
        ),
        ev(
            3,
            TRACK_02,
            DEVICE_PHONE,
            utc(2026, 11, 3, 10, 0),
            300,
            false,
            0,
        ),
        ev(
            4,
            TRACK_06,
            DEVICE_PHONE,
            utc(2026, 11, 3, 11, 0),
            50,
            false,
            0,
        ),
    ])
    .await;
    // TRACK_01 alone has 1 play, TRACK_02 has 2; merged they are 3 plays.
    st.merge_entities(EntityType::Track, &sid(TRACK_02), &sid(TRACK_01))
        .await
        .unwrap();
    let s = service(&st, now());
    let tops = s.top_tracks(StatsPeriod::AllTime, 10).await.unwrap();
    assert_eq!(tops.len(), 2);
    assert_eq!(tops[0].item.id.0, TRACK_01);
    assert_eq!(tops[0].plays, 3);
    assert_eq!(tops[0].time.ms, 600_000);
    assert_eq!(tops[1].item.id.0, TRACK_06);
    // Albums and artists follow the surviving track.
    let artists = s.top_artists(StatsPeriod::AllTime, 10).await.unwrap();
    assert_eq!(
        (artists[0].item.id.0.as_str(), artists[0].plays),
        (ARTIST_NOVA, 3)
    );
}

#[tokio::test]
async fn odd_data_never_panics() {
    let missing = "01938a00-0000-7000-8000-00000000cfff";
    let st = store_with(&[
        // A track that no longer exists: counted in totals, skipped in tops.
        ev(
            1,
            missing,
            DEVICE_PHONE,
            utc(2026, 11, 4, 10, 0),
            100,
            false,
            0,
        ),
        // Zero seconds, extreme offsets.
        ev(
            2,
            TRACK_01,
            PC_UNKNOWN,
            utc(2026, 11, 4, 10, 0),
            0,
            false,
            840,
        ),
        ev(
            3,
            TRACK_01,
            PC_UNKNOWN,
            utc(2026, 11, 4, 10, 0),
            0,
            false,
            -720,
        ),
        // A very long play still splits across hours without trouble.
        ev(
            4,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 4, 0, 30),
            7200,
            false,
            0,
        ),
    ])
    .await;
    let s = service(&st, now());
    let t = s.totals(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(t.plays, 4);
    assert_eq!(t.total.ms, 7_300_000);
    let tops = s.top_tracks(StatsPeriod::AllTime, 10).await.unwrap();
    assert_eq!(tops.len(), 1);
    assert_eq!(tops[0].plays, 3);
    let h = s.heatmap(StatsPeriod::AllTime).await.unwrap();
    // 00:30 + 2 h -> h0 30 min, h1 60 min, h2 30 min (Wednesday); the
    // 100 s play at 10:00 adds 1 min to h10.
    assert_eq!(h.minutes[2][0], 30);
    assert_eq!(h.minutes[2][1], 60);
    assert_eq!(h.minutes[2][2], 30);
    assert_eq!(h.minutes[2][10], 1);
    assert!(s.streaks().await.is_ok());
    assert!(s.recap(2026).await.is_ok());
}

#[tokio::test]
async fn genres_merge_case_insensitively_with_first_spelling() {
    let st = empty_store().await;
    let mut a = sample_tracks()[0].clone();
    a.genres = vec!["Synthpop".into(), "synthpop".into(), " ".into()];
    st.upsert_track(&a).await.unwrap();
    let mut b = sample_tracks()[1].clone();
    b.genres = vec!["SYNTHPOP".into()];
    st.upsert_track(&b).await.unwrap();
    for (n, tr) in [(1, TRACK_01), (2, TRACK_02)] {
        st.record_play(&ev(
            n,
            tr,
            DEVICE_PHONE,
            utc(2026, 11, 1, 10, 0) + n as i64,
            60,
            false,
            0,
        ))
        .await
        .unwrap();
    }
    let g = service(&st, now())
        .top_genres(StatsPeriod::AllTime, 10)
        .await
        .unwrap();
    assert_eq!(g.len(), 1);
    // First seen (oldest play) is the "Synthpop" spelling; a track listing
    // the same genre twice counts once per play.
    assert_eq!(g[0].item.name, "Synthpop");
    assert_eq!(g[0].plays, 2);
}

/// Plays with no context (a song played from Search) still give the album and
/// the artist: both come from the played song, not from the play context.
#[tokio::test]
async fn plays_without_a_context_still_give_albums_and_artists() {
    let st = store_with(&[
        ev(
            1,
            TRACK_01,
            DEVICE_PHONE,
            utc(2026, 11, 4, 10, 0),
            100,
            false,
            120,
        ),
        ev(
            2,
            TRACK_06,
            DEVICE_PHONE,
            utc(2026, 11, 4, 11, 0),
            100,
            false,
            120,
        ),
    ])
    .await;
    let s = service(&st, utc(2026, 12, 1, 12, 0));
    let albums = s.top_albums(StatsPeriod::AllTime, 10).await.unwrap();
    assert!(!albums.is_empty(), "no albums from the played songs");
    let artists = s.top_artists(StatsPeriod::AllTime, 10).await.unwrap();
    assert!(!artists.is_empty(), "no artists from the played songs");
}

/// An artist whose stored "picture" is really the cover of an album they were
/// played on gets no picture; a real photo is kept.
#[tokio::test]
async fn an_artist_picture_that_is_an_album_cover_is_dropped() {
    let st = store_with(&[ev(
        1,
        TRACK_01,
        DEVICE_PHONE,
        utc(2026, 11, 4, 10, 0),
        100,
        false,
        120,
    )])
    .await;
    let t = st.track(&sid(TRACK_01)).await.unwrap().unwrap();
    let album = st
        .album(t.album_id.as_ref().expect("sample song has an album"))
        .await
        .unwrap()
        .unwrap();
    let nova = st.artist(&t.artists[0].artist_id).await.unwrap().unwrap();
    let s = service(&st, utc(2026, 12, 1, 12, 0));

    let mut with_cover = nova.clone();
    with_cover.artwork_url = Some("https://img.example/cover-of-the-album.jpg".into());
    let mut al = album.clone();
    al.artwork_url = with_cover.artwork_url.clone();
    st.upsert_album(&al).await.unwrap();
    st.upsert_artist(&with_cover).await.unwrap();
    let top = s.top_artists(StatsPeriod::AllTime, 10).await.unwrap();
    assert_eq!(top[0].item.artwork_url, None);

    let mut photo = nova;
    photo.artwork_url = Some("https://img.example/a-real-photo.jpg".into());
    st.upsert_artist(&photo).await.unwrap();
    let top = s.top_artists(StatsPeriod::AllTime, 10).await.unwrap();
    assert_eq!(
        top[0].item.artwork_url.as_deref(),
        Some("https://img.example/a-real-photo.jpg")
    );
}

/// A played song with an album name but no album link still gives its album.
#[tokio::test]
async fn a_song_with_an_album_name_but_no_link_still_counts_for_the_album() {
    let st = store_with(&[ev(
        1,
        TRACK_01,
        DEVICE_PHONE,
        utc(2026, 11, 4, 10, 0),
        100,
        false,
        120,
    )])
    .await;
    let mut t = st.track(&sid(TRACK_01)).await.unwrap().unwrap();
    let album = st
        .album(t.album_id.as_ref().unwrap())
        .await
        .unwrap()
        .unwrap();
    t.album_title = Some(album.title.clone());
    t.album_id = None;
    st.upsert_track(&t).await.unwrap();
    let s = service(&st, utc(2026, 12, 1, 12, 0));
    let albums = s.top_albums(StatsPeriod::AllTime, 10).await.unwrap();
    assert_eq!(albums.len(), 1);
    assert_eq!(albums[0].item.id, album.id);
}

#[tokio::test]
async fn skipped_plays_stay_out_of_totals_tops_and_summaries() {
    let mut events = history();
    // A 5 s listen of T10, saved as a skip by the "when a play counts" rule.
    let mut skip = ev(
        20,
        TRACK_10,
        DEVICE_PHONE,
        utc(2026, 11, 4, 11, 0),
        5,
        false,
        120,
    );
    skip.completed = false;
    skip.skipped = true;
    events.push(skip);
    let st = store_with(&events).await;
    let s = service(&st, now());

    let totals = s.totals(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(totals.plays, 8, "the skip is not a play");
    let tracks = s.top_tracks(StatsPeriod::AllTime, 20).await.unwrap();
    let t10 = tracks.iter().find(|t| t.item.id.0 == TRACK_10).unwrap();
    assert_eq!(t10.plays, 1, "only the counted play of T10");
    let sum = s.summary(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(sum.totals.plays, 8);
    assert_eq!(
        s.recap(2026)
            .await
            .unwrap()
            .top_tracks
            .iter()
            .find(|t| t.item.id.0 == TRACK_10)
            .unwrap()
            .plays,
        1
    );

    // A track played only as a skip does not appear anywhere.
    let mut only = ev(
        21,
        TRACK_06,
        DEVICE_PHONE,
        utc(2026, 11, 4, 11, 5),
        3,
        false,
        120,
    );
    only.completed = false;
    only.skipped = true;
    let st2 = store_with(&[only]).await;
    let s2 = service(&st2, now());
    assert_eq!(s2.totals(StatsPeriod::AllTime).await.unwrap().plays, 0);
    assert!(
        s2.top_tracks(StatsPeriod::AllTime, 20)
            .await
            .unwrap()
            .is_empty()
    );
    assert!(
        s2.top_artists(StatsPeriod::AllTime, 20)
            .await
            .unwrap()
            .is_empty()
    );
    assert!(s2.streaks().await.unwrap().current_days == 0);
}
