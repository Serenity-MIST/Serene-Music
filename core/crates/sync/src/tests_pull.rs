//! A large library coming in: many pages, saved as they arrive.

use crate::tests_devices::{FakeSupabase, Phone, USER, phone, stamp};
use crate::*;
use serde_json::{Value, json};
use serene_types::traits::{LibraryStore, SyncStore};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::time::Duration;
use wiremock::{Mock, MockServer, Request, Respond, ResponseTemplate};

const SONGS: usize = 2500;
const PLAYS: usize = 2300;

type Hook = Box<dyn Fn(&Request, &FakeSupabase) -> Option<ResponseTemplate> + Send + Sync>;

/// The shared fake; `hook` sees each request first and may answer it.
struct Hooked(FakeSupabase, Hook);

impl Respond for Hooked {
    fn respond(&self, req: &Request) -> ResponseTemplate {
        (self.1)(req, &self.0).unwrap_or_else(|| self.0.respond(req))
    }
}

fn put(fake: &FakeSupabase, table: &str, key: &str, mut row: Value) {
    let mut s = fake.0.lock();
    s.clock += 1;
    row["user_id"] = json!(USER);
    row["server_updated_at"] = json!(stamp(s.clock));
    if table != "play_events" {
        let o = row.as_object_mut().unwrap();
        o.entry("updated_at").or_insert(json!(100));
        o.entry("updated_by").or_insert(json!("dev-a"));
        o.entry("deleted").or_insert(json!(false));
    }
    s.rows.insert((table.into(), key.into()), row);
}

fn song(i: usize) -> Value {
    json!({"id": format!("t{i:05}"), "title": format!("Song {i}"), "artist_display": "A",
        "artists_json": [{"artist_id": "a1", "role": "main"}], "album_id": "al1", "created_at": 1})
}

/// A server that already holds an account with a large library.
async fn account(hook: Hook) -> (MockServer, FakeSupabase, Phone) {
    let fake = FakeSupabase::default();
    put(
        &fake,
        "artists",
        "a1",
        json!({"id": "a1", "name": "A", "created_at": 1}),
    );
    put(
        &fake,
        "albums",
        "al1",
        json!({"id": "al1", "title": "Al", "artist_display": "A", "artists_json": ["a1"], "created_at": 1}),
    );
    for i in 0..SONGS {
        let mut t = song(i);
        if i == 3 {
            // Merged into a song that comes two pages later.
            t["merged_into"] = json!("t02400");
        }
        put(&fake, "tracks", &format!("t{i:05}"), t);
    }
    put(
        &fake,
        "playlists",
        "p1",
        json!({"id": "p1", "name": "Mine", "position": "a", "created_at": 1}),
    );
    for i in 0..30 {
        let id = format!("i{i:03}");
        put(
            &fake,
            "playlist_items",
            &id,
            json!({"id": id, "playlist_id": "p1", "track_id": format!("t{:05}", i * 80 + 7),
                "position": format!("a{i:03}"), "added_at": 1}),
        );
    }
    for i in 0..PLAYS {
        let id = format!("e{i:05}");
        put(
            &fake,
            "play_events",
            &id,
            json!({"id": id, "track_id": format!("t{:05}", i % SONGS), "device_id": "dev-a",
                "started_at": i, "seconds_played": 30, "completed": true, "skipped": false,
                "private": false, "tz_offset_min": 0}),
        );
    }
    let server = MockServer::start().await;
    Mock::given(wiremock::matchers::any())
        .respond_with(Hooked(fake.clone(), hook))
        .mount(&server)
        .await;
    let p = phone(&server, "dev-b").await;
    p.engine.sign_in("me@example.com", "pw").await.unwrap();
    (server, fake, p)
}

async fn count(p: &Phone, table: &str) -> usize {
    p.store.export_all().await.unwrap().tables[table].len()
}

async fn asked(server: &MockServer, table: &str) -> usize {
    let all = server.received_requests().await.unwrap();
    all.iter()
        .filter(|r| r.method.as_str() == "GET" && r.url.path().ends_with(&format!("/{table}")))
        .count()
}

fn asks(r: &Request, table: &str, offset: usize) -> bool {
    r.method.as_str() == "GET"
        && r.url.path().ends_with(&format!("/{table}"))
        && r.url
            .query_pairs()
            .any(|(k, v)| k == "offset" && v == offset.to_string())
}

#[tokio::test]
async fn a_large_library_comes_in_page_by_page_and_only_once() {
    let (server, _fake, p) = account(Box::new(|_, _| None)).await;
    let mut events = p.engine.events.subscribe();
    p.engine.sync_now().await.unwrap();
    assert_eq!(count(&p, "tracks").await, SONGS);
    assert_eq!(count(&p, "play_events").await, PLAYS);
    assert_eq!(
        p.store.playlist_items(&"p1".into()).await.unwrap().len(),
        30
    );
    assert_eq!(p.engine.parked_total().await, 0, "the merged song went in");

    let (mut order, mut last) = (Vec::new(), 0.0);
    while let Ok(e) = events.try_recv() {
        match e {
            SyncEvent::RemoteChanges { tables, .. } => order.extend(tables),
            SyncEvent::Progress { fraction, .. } => {
                assert!(fraction >= last && fraction <= 1.0);
                last = fraction;
            }
            _ => {}
        }
    }
    assert_eq!(last, 1.0);
    assert_eq!(order.first().map(String::as_str), Some("playlists"));
    assert_eq!(order.last().map(String::as_str), Some("play_events"));

    // The next round asks only for what changed.
    let before = asked(&server, "tracks").await;
    p.engine.sync_now().await.unwrap();
    assert!(asked(&server, "tracks").await <= before + 5);
    assert!(!p.engine.filling.load(SeqCst));
}

#[tokio::test]
async fn a_download_that_breaks_off_carries_on_where_it_stopped() {
    let broken = Arc::new(AtomicBool::new(true));
    let b = broken.clone();
    let (server, _fake, p) = account(Box::new(move |r, _| {
        (b.load(SeqCst) && asks(r, "play_events", 1000)).then(|| ResponseTemplate::new(503))
    }))
    .await;
    assert!(p.engine.sync_now().await.is_err());
    assert_eq!(count(&p, "tracks").await, SONGS, "what came in was kept");
    assert_eq!(count(&p, "play_events").await, 1000);

    broken.store(false, SeqCst);
    let before = server.received_requests().await.unwrap().len();
    p.engine.sync_now().await.unwrap();
    assert_eq!(count(&p, "play_events").await, PLAYS);
    let all = server.received_requests().await.unwrap();
    let again = all
        .iter()
        .skip(before)
        .filter(|r| asks(r, "play_events", 0))
        .count();
    assert_eq!(again, 0, "the first page is not fetched again");
}

#[tokio::test]
async fn a_row_that_changes_during_the_download_hides_no_other_row() {
    let once = Arc::new(AtomicBool::new(true));
    let (_server, _fake, p) = account(Box::new(move |r, fake| {
        if asks(r, "tracks", 1000) && once.swap(false, SeqCst) {
            let mut t = song(5);
            t["title"] = json!("Changed");
            t["updated_at"] = json!(200);
            put(fake, "tracks", "t00005", t);
        }
        None
    }))
    .await;
    p.engine.sync_now().await.unwrap();
    assert_eq!(count(&p, "tracks").await, SONGS);
    p.engine.sync_now().await.unwrap();
    let t = p.store.track(&"t00005".into()).await.unwrap().unwrap();
    assert_eq!(t.title, "Changed");
}

#[tokio::test]
async fn an_opened_playlist_is_fetched_first() {
    let (server, _fake, p) = account(Box::new(|_, _| None)).await;
    p.engine.hurry_playlist("p1").await.unwrap();
    assert_eq!(asked(&server, "tracks").await, 0, "nothing to hurry for");

    let api = p.engine.connect().await.unwrap().0;
    p.engine
        .pull_tables(&api, vec!["playlists".into()], false)
        .await
        .unwrap();
    p.engine.filling.store(true, SeqCst);
    p.engine.hurry_playlist("p1").await.unwrap();
    let items = p.store.playlist_items(&"p1".into()).await.unwrap();
    assert_eq!(items.len(), 30);
    assert_eq!(items[0].track.title, "Song 7");
    assert_eq!(count(&p, "tracks").await, 30, "only its own songs");
    let n = asked(&server, "tracks").await;
    p.engine.hurry_playlist("p1").await.unwrap();
    assert_eq!(asked(&server, "tracks").await, n, "once is enough");

    p.engine.sync_now().await.unwrap();
    assert_eq!(count(&p, "tracks").await, SONGS);
}

#[tokio::test]
async fn a_long_download_that_keeps_coming_in_is_not_given_up_on() {
    let (_server, _fake, p) = account(Box::new(|r, f| {
        let wait = if r.method.as_str() == "GET" { 300 } else { 0 };
        Some(f.respond(r).set_delay(Duration::from_millis(wait)))
    }))
    .await;
    p.engine.set_schedule(Schedule {
        round_timeout: Duration::from_millis(1500),
        ..Default::default()
    });
    let began = std::time::Instant::now();
    p.engine.sync_now().await.unwrap();
    assert!(
        began.elapsed() > Duration::from_millis(1500),
        "too quick to tell"
    );
    assert_eq!(count(&p, "play_events").await, PLAYS);
}
