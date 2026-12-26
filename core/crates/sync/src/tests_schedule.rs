//! When sync rounds run: a change starts one after a short wait, one runs
//! every so often, a hung round times out, and the status tells the truth.
//! A small proxy lets the engine's live (websocket) connection and its HTTP
//! calls share one address; HTTP goes to an in-memory Supabase (wiremock).

use crate::engine::{Schedule, SupabaseSync};
use crate::tests_devices::{FakeSupabase, Phone, phone};
use crate::*;
use futures::{SinkExt, StreamExt};
use serde_json::json;
use serene_types::fakes::data;
use serene_types::traits::{LibraryStore, SyncStore};
use std::sync::Arc;
use std::sync::atomic::Ordering::SeqCst;
use std::time::{Duration, Instant};
use wiremock::{Mock, MockServer, Request, Respond, ResponseTemplate};

/// Delays every answer while the number is above 0 (ms).
struct Slow {
    inner: FakeSupabase,
    delay_ms: Arc<std::sync::atomic::AtomicU64>,
}

impl Respond for Slow {
    fn respond(&self, req: &Request) -> ResponseTemplate {
        let t = self.inner.respond(req);
        match self.delay_ms.load(SeqCst) {
            0 => t,
            d => t.set_delay(Duration::from_millis(d)),
        }
    }
}

struct World {
    phone: Phone,
    fake: FakeSupabase,
    delay_ms: Arc<std::sync::atomic::AtomicU64>,
    _server: MockServer,
}

impl World {
    fn engine(&self) -> &Arc<SupabaseSync> {
        &self.phone.engine
    }
}

fn quick(debounce_ms: u64, period_ms: u64, timeout_ms: u64) -> Schedule {
    Schedule {
        debounce: Duration::from_millis(debounce_ms),
        period: Duration::from_millis(period_ms),
        round_timeout: Duration::from_millis(timeout_ms),
    }
}

/// A phone with the sample songs, signed in, talking to the fake through the
/// proxy (`live` = the proxy also answers websocket joins).
async fn world(live: bool) -> World {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    let delay_ms = Arc::new(std::sync::atomic::AtomicU64::new(0));
    Mock::given(wiremock::matchers::any())
        .respond_with(Slow {
            inner: fake.clone(),
            delay_ms: delay_ms.clone(),
        })
        .mount(&server)
        .await;
    let p = phone(&server, "dev-a").await;
    for a in data::sample_artists() {
        p.store.upsert_artist(&a).await.unwrap();
    }
    for a in data::sample_albums() {
        p.store.upsert_album(&a).await.unwrap();
    }
    for t in data::sample_tracks() {
        p.store.upsert_track(&t).await.unwrap();
    }
    let url = if live {
        proxy(server.address().to_string()).await
    } else {
        server.uri()
    };
    p.engine
        .configure(SupabaseConfig {
            url,
            anon_key: "sb_publishable_testkey".into(),
        })
        .await
        .unwrap();
    p.engine.sign_in("me@example.com", "pw").await.unwrap();
    World {
        phone: p,
        fake,
        delay_ms,
        _server: server,
    }
}

/// `http://127.0.0.1:port`: websocket requests are answered here (join ok,
/// then silence), everything else goes on to `backend`.
async fn proxy(backend: String) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        loop {
            let Ok((mut sock, _)) = listener.accept().await else {
                return;
            };
            let backend = backend.clone();
            tokio::spawn(async move {
                let mut buf = [0u8; 2048];
                let mut is_ws = false;
                for _ in 0..200 {
                    let n = sock.peek(&mut buf).await.unwrap_or(0);
                    let head = String::from_utf8_lossy(&buf[..n]).to_lowercase();
                    if head.contains("\r\n\r\n") {
                        is_ws = head.contains("upgrade: websocket");
                        break;
                    }
                    tokio::time::sleep(Duration::from_millis(5)).await;
                }
                if !is_ws {
                    if let Ok(mut up) = tokio::net::TcpStream::connect(&backend).await {
                        let _ = tokio::io::copy_bidirectional(&mut sock, &mut up).await;
                    }
                    return;
                }
                let Ok(mut ws) = tokio_tungstenite::accept_async(sock).await else {
                    return;
                };
                let _ = ws.next().await;
                let reply = json!({"topic": "realtime:serene", "event": "phx_reply", "ref": "1",
                    "payload": {"status": "ok", "response": {}}});
                let _ = ws.send(reply.to_string().into()).await;
                while ws.next().await.is_some() {}
            });
        }
    });
    format!("http://127.0.0.1:{port}")
}

fn rounds(e: &SupabaseSync) -> u32 {
    e.rounds_done.load(SeqCst)
}

async fn until(what: &str, secs: u64, mut ok: impl FnMut() -> bool) {
    let end = Instant::now() + Duration::from_secs(secs);
    while !ok() {
        assert!(Instant::now() < end, "timed out waiting for: {what}");
        tokio::time::sleep(Duration::from_millis(25)).await;
    }
}

/// Let the start-up round and the catch-up after the live join finish.
async fn settle(e: &SupabaseSync) {
    until("first rounds", 10, || rounds(e) >= 2).await;
    // Quiet for a while: no round is still on its way.
    let mut seen = rounds(e);
    let mut since = Instant::now();
    while since.elapsed() < Duration::from_millis(1_200) {
        tokio::time::sleep(Duration::from_millis(50)).await;
        if rounds(e) != seen {
            seen = rounds(e);
            since = Instant::now();
        }
    }
}

async fn play(p: &Phone) {
    p.store
        .record_play(&PlayEvent {
            id: SereneId::new(),
            track_id: SereneId::from_string(data::TRACK_02),
            device_id: DeviceId("dev-a".into()),
            started_at: now_ms(),
            seconds_played: 30,
            track_duration_ms: Some(200_000),
            completed: false,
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

fn server_has_plays(fake: &FakeSupabase) -> bool {
    fake.0.lock().rows.keys().any(|(t, _)| t == "play_events")
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_play_is_uploaded_after_the_debounce_without_a_full_round() {
    let w = world(true).await;
    let e = w.engine().clone();
    e.set_schedule(quick(700, 3_600_000, 30_000));
    e.start().await.unwrap();
    settle(&e).await;
    let before = rounds(&e);
    assert!(!server_has_plays(&w.fake));

    play(&w.phone).await;
    e.notify_local_change();
    tokio::time::sleep(Duration::from_millis(250)).await;
    assert!(!server_has_plays(&w.fake), "nothing inside the debounce");

    until("the play on the server", 8, || server_has_plays(&w.fake)).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(w.phone.store.outbox_len().await.unwrap(), 0);
    assert_eq!(rounds(&e), before, "nothing is downloaded for it");
    e.stop().await.unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_burst_of_changes_shares_one_upload() {
    let w = world(true).await;
    let e = w.engine().clone();
    e.set_schedule(quick(800, 3_600_000, 30_000));
    e.start().await.unwrap();
    settle(&e).await;
    for _ in 0..5 {
        play(&w.phone).await;
        e.notify_local_change();
        tokio::time::sleep(Duration::from_millis(60)).await;
    }
    until("the plays on the server", 8, || server_has_plays(&w.fake)).await;
    tokio::time::sleep(Duration::from_millis(1_500)).await;
    let sent = w._server.received_requests().await.unwrap();
    let plays = |r: &&Request| r.method.as_str() == "POST" && r.url.path().contains("play_events");
    assert_eq!(sent.iter().filter(plays).count(), 1);
    e.stop().await.unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_round_runs_every_period_without_the_live_connection() {
    let w = world(false).await;
    let e = w.engine().clone();
    e.set_schedule(quick(60_000, 500, 30_000));
    e.start().await.unwrap();
    // Rounds keep coming on their own: at least three in a few seconds.
    until("periodic rounds", 15, || rounds(&e) >= 3).await;
    e.stop().await.unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn rounds_that_move_nothing_come_less_often_while_live() {
    let w = world(true).await;
    let e = w.engine().clone();
    e.set_schedule(quick(60_000, 500, 30_000));
    e.start().await.unwrap();
    until("the live connection", 10, || e.listening.load(SeqCst)).await;
    tokio::time::sleep(Duration::from_millis(1_500)).await;
    let before = rounds(&e);
    tokio::time::sleep(Duration::from_millis(6_000)).await;
    // Twelve periods: about two rounds, not twelve, and never none.
    let ran = rounds(&e) - before;
    assert!((1..=4).contains(&ran), "{ran} rounds");
    e.stop().await.unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn starting_again_while_running_catches_up_at_once() {
    let w = world(true).await;
    let e = w.engine().clone();
    e.set_schedule(quick(60_000, 3_600_000, 30_000));
    e.start().await.unwrap();
    settle(&e).await;
    let before = rounds(&e);
    // The app resumes: start() again.
    e.start().await.unwrap();
    until("a round on resume", 5, || rounds(&e) > before).await;
    e.stop().await.unwrap();
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_stuck_round_times_out_and_the_next_one_runs() {
    let w = world(false).await;
    let e = w.engine().clone();
    e.set_schedule(quick(1_000, 3_600_000, 600));
    w.delay_ms.store(20_000, SeqCst);
    let t = Instant::now();
    let err = e.sync_now().await.unwrap_err();
    assert!(
        matches!(err, SereneError::Network(_)) && err.to_string().contains("timed out"),
        "{err:?}"
    );
    assert!(t.elapsed() < Duration::from_secs(5));
    assert!(!e.is_round_running(), "the running mark is cleared");
    assert_eq!(e.status().last_synced_at, None);

    // The lock is free again: a normal round goes through.
    w.delay_ms.store(0, SeqCst);
    e.set_schedule(quick(1_000, 3_600_000, 30_000));
    e.sync_now().await.unwrap();
    assert!(!e.is_round_running());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn status_shows_when_the_round_ran_and_while_it_runs() {
    let w = world(false).await;
    let e = w.engine().clone();
    assert_eq!(e.status().last_synced_at, None);
    assert!(!e.is_round_running());

    w.delay_ms.store(60, SeqCst);
    let e2 = e.clone();
    let before = now_ms();
    let round = tokio::spawn(async move { e2.sync_now().await });
    until("round running", 5, || e.is_round_running()).await;
    round.await.unwrap().unwrap();
    assert!(!e.is_round_running());
    let at = e.status().last_synced_at.expect("set after a round");
    assert!(at >= before && at <= now_ms());
}

/// The emulator of 24 Dec 2026: its first download took for ever, and a
/// "pause" from the phone was never heard.
#[tokio::test]
async fn a_device_that_is_still_syncing_hears_the_others() {
    let w = world(true).await;
    let e = w.engine().clone();
    let mut notes = e.live_notes();
    let send = |key: &str, at: i64| {
        let row = json!({"key": key, "value_json": {"kind": "pause"}, "updated_at": at,
            "updated_by": "phone", "user_id": "user-1", "deleted": false,
            "server_updated_at": "2026-12-24T19:00:00+00:00"});
        w.fake
            .0
            .lock()
            .rows
            .insert(("settings".into(), key.into()), row);
    };
    send("remote.command.dev-a.phone", now_ms());
    send("remote.command.dev-a.old", now_ms() - 20_000);
    // Done before Serene was closed.
    send("remote.command.dev-a.pc", now_ms());
    let done = json!({"remote.command.dev-a.pc": now_ms() + 1});
    let lib = w.phone.store.clone();
    lib.set_device_setting("remote.taken", &done).await.unwrap();
    // Every request takes long: the round is nowhere near its end.
    w.delay_ms.store(700, SeqCst);
    e.start().await.unwrap();
    let n = tokio::time::timeout(Duration::from_secs(6), notes.next())
        .await
        .expect("not heard")
        .unwrap();
    assert_eq!(n.name, "command.dev-a.phone");
    assert_eq!(rounds(&e), 0, "still in its first round");
    let more = tokio::time::timeout(Duration::from_millis(900), notes.next()).await;
    assert!(more.is_err(), "an old command must not act: {more:?}");
    e.stop().await.unwrap();
}
