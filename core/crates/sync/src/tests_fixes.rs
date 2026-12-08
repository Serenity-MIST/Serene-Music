//! First-sync fixes: plugin tables first, no double upload, resumable full
//! push, parallel covers, bad rows that must not freeze a table, dead queue
//! rows. Two phones, one account, an in-memory Supabase (wiremock).

use crate::tests_bench::{Shape, seed};
use crate::tests_devices::{FakeSupabase, Phone, phone};
use crate::*;
use futures::StreamExt;
use parking_lot::Mutex;
use serde_json::{Value, json};
use serene_types::traits::{LibraryStore, SyncStore};
use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};
use wiremock::{Mock, MockServer, Request, Respond, ResponseTemplate};

#[derive(Default, Clone)]
struct Probe {
    delay_ms: Arc<AtomicU64>,
    /// The next POST to this table answers 503 (once).
    fail_once: Arc<Mutex<Option<String>>>,
    /// POSTs to this table are refused with 400 while it is set.
    refuse: Arc<Mutex<Option<String>>>,
    /// Rows accepted per table by POST.
    posted: Arc<Mutex<BTreeMap<String, u32>>>,
    /// Paths of storage downloads.
    downloads: Arc<Mutex<Vec<String>>>,
}

struct Wrapped {
    inner: FakeSupabase,
    probe: Probe,
}

impl Respond for Wrapped {
    fn respond(&self, req: &Request) -> ResponseTemplate {
        let path = req.url.path().to_string();
        if req.method.as_str() == "POST" {
            if let Some(t) = path.strip_prefix("/rest/v1/") {
                if self.probe.refuse.lock().as_deref() == Some(t) {
                    return ResponseTemplate::new(400)
                        .set_body_json(json!({"message": "row refused"}));
                }
                let mut f = self.probe.fail_once.lock();
                if f.as_deref() == Some(t) {
                    *f = None;
                    return ResponseTemplate::new(503);
                }
            }
        }
        let t = self.inner.respond(req);
        if req.method.as_str() == "POST" {
            if let Some(table) = path.strip_prefix("/rest/v1/") {
                let n = serde_json::from_slice::<Vec<Value>>(&req.body)
                    .map(|v| v.len())
                    .unwrap_or(0);
                *self.probe.posted.lock().entry(table.into()).or_default() += n as u32;
            }
        }
        if path.starts_with("/storage/v1/object/authenticated/") {
            self.probe.downloads.lock().push(path);
        }
        let d = self.probe.delay_ms.load(Ordering::Relaxed);
        if d > 0 {
            t.set_delay(Duration::from_millis(d))
        } else {
            t
        }
    }
}

async fn world() -> (MockServer, FakeSupabase, Probe) {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    let probe = Probe::default();
    Mock::given(wiremock::matchers::any())
        .respond_with(Wrapped {
            inner: fake.clone(),
            probe: probe.clone(),
        })
        .mount(&server)
        .await;
    (server, fake, probe)
}

fn shape(prefix: u32, tracks: usize, playlists: usize, plays: usize, likes: usize) -> Shape {
    Shape {
        prefix,
        artists: 5,
        albums: 5,
        tracks,
        local: false,
        playlists,
        plays,
        likes,
    }
}

async fn signed_in(p: &Phone) {
    p.engine.sign_in("me@example.com", "pw").await.unwrap();
}

/// Phone A with a library, synced to the fake.
async fn phone_a(server: &MockServer, sh: &Shape) -> Phone {
    let a = phone(server, "dev-a").await;
    seed(&a, sh).await;
    signed_in(&a).await;
    a.engine.sync_now().await.unwrap();
    a
}

fn stamp_now(fake: &FakeSupabase) -> String {
    let mut s = fake.0.lock();
    s.clock += 1;
    chrono::DateTime::<chrono::Utc>::from_timestamp(1_700_000_000 + s.clock, 0)
        .unwrap()
        .to_rfc3339_opts(chrono::SecondsFormat::Micros, true)
}

fn server_row(fake: &FakeSupabase, table: &str) -> Value {
    fake.0
        .lock()
        .rows
        .iter()
        .find(|((t, _), _)| t == table)
        .map(|(_, r)| r.clone())
        .unwrap()
}

fn put_row(fake: &FakeSupabase, table: &str, key_json: &str, mut row: Value) {
    row["server_updated_at"] = json!(stamp_now(fake));
    row["user_id"] = json!("user-1");
    fake.0
        .lock()
        .rows
        .insert((table.into(), key_json.into()), row);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn plugin_tables_arrive_before_the_rest() {
    let (server, _fake, _probe) = world().await;
    let a = phone(&server, "dev-a").await;
    seed(&a, &shape(1, 30, 2, 20, 3)).await;
    a.store
        .add_repo("https://example.com/repo.json", None)
        .await
        .unwrap();
    signed_in(&a).await;
    a.engine.sync_now().await.unwrap();

    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    let seen: Arc<Mutex<Vec<Vec<String>>>> = Arc::default();
    let sink = seen.clone();
    let mut events = b.engine.events();
    let task = tokio::spawn(async move {
        while let Some(ev) = events.next().await {
            if let SyncEvent::RemoteChanges { tables, .. } = ev {
                sink.lock().push(tables);
            }
        }
    });
    b.engine.sync_now().await.unwrap();
    tokio::time::sleep(Duration::from_millis(100)).await;
    task.abort();
    let seen = seen.lock().clone();
    assert!(seen.len() >= 2, "{seen:?}");
    let first = &seen[0];
    assert!(first.contains(&"repos".to_string()), "{seen:?}");
    assert!(
        first
            .iter()
            .all(|t| ["repos", "plugins", "plugin_settings"].contains(&t.as_str())),
        "the first event carries only plugin tables: {seen:?}"
    );
    assert!(
        seen[1..].iter().any(|t| t.contains(&"tracks".to_string())),
        "{seen:?}"
    );
    assert!(
        !seen[1..].iter().any(|t| t.contains(&"repos".to_string())),
        "plugin tables are not pulled twice: {seen:?}"
    );
    assert_eq!(b.store.repos().await.unwrap().len(), 1);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_full_push_removes_its_queue_entries_so_rows_go_up_once() {
    let (server, fake, probe) = world().await;
    let b = phone(&server, "dev-b").await;
    seed(&b, &shape(2, 40, 2, 30, 4)).await;
    assert!(b.store.outbox_len().await.unwrap() > 0);
    signed_in(&b).await;
    b.engine.sync_now().await.unwrap();
    assert_eq!(b.store.outbox_len().await.unwrap(), 0);
    let posted = probe.posted.lock().clone();
    assert_eq!(posted["tracks"], 40, "{posted:?}");
    assert_eq!(posted["play_events"], 30, "{posted:?}");
    assert_eq!(posted["likes"], 4, "{posted:?}");
    let on_server = fake
        .0
        .lock()
        .rows
        .keys()
        .filter(|(t, _)| t == "tracks")
        .count();
    assert_eq!(on_server, 40);
    // A change made afterwards still goes up.
    b.store
        .like_track(&SereneId::from("01938a00-0000-7000-8023-000000000039"))
        .await
        .unwrap();
    b.engine.sync_now().await.unwrap();
    assert_eq!(probe.posted.lock()["likes"], 5);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_full_push_that_fails_midway_continues_with_the_next_table() {
    let (server, fake, probe) = world().await;
    let b = phone(&server, "dev-b").await;
    seed(&b, &shape(2, 40, 2, 30, 4)).await;
    signed_in(&b).await;
    *probe.fail_once.lock() = Some("likes".into());
    assert!(b.engine.sync_now().await.is_err(), "the 503 stops the push");
    assert_eq!(probe.posted.lock().get("tracks"), Some(&40));
    assert!(probe.posted.lock().get("likes").is_none());
    // A change to an already finished table, made between the two tries.
    let extra = b
        .store
        .track(&SereneId::from("01938a00-0000-7000-8023-000000000001"))
        .await
        .unwrap()
        .unwrap();
    let mut extra = extra;
    extra.title = "Changed between tries".into();
    extra.updated_at += 1000;
    b.store.upsert_track(&extra).await.unwrap();

    b.engine.sync_now().await.unwrap();
    let posted = probe.posted.lock().clone();
    assert_eq!(
        posted["tracks"], 41,
        "tracks were not sent again, only the new change: {posted:?}"
    );
    assert_eq!(posted["likes"], 4, "{posted:?}");
    assert_eq!(b.store.outbox_len().await.unwrap(), 0);
    let title = fake
        .0
        .lock()
        .rows
        .iter()
        .find(|((t, k), _)| t == "tracks" && k.contains("000000000001"))
        .map(|(_, r)| r["title"].clone())
        .unwrap();
    assert_eq!(title, json!("Changed between tries"));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn covers_move_in_parallel_and_arrive_intact() {
    let (server, fake, probe) = world().await;
    let a = phone_a(&server, &shape(1, 30, 12, 10, 2)).await;
    assert_eq!(fake.0.lock().objects.len(), 12);
    probe.delay_ms.store(150, Ordering::Relaxed);
    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    let t = Instant::now();
    b.engine.sync_now().await.unwrap();
    let took = t.elapsed();
    probe.delay_ms.store(0, Ordering::Relaxed);
    for p in a.store.playlists().await.unwrap() {
        let mine = std::fs::read(local_cover_path(a.dir.path(), &p.id.0)).unwrap();
        let theirs = std::fs::read(local_cover_path(b.dir.path(), &p.id.0)).unwrap();
        assert_eq!(mine, theirs, "cover of {}", p.name);
    }
    assert_eq!(probe.downloads.lock().len(), 12);
    // 12 serial downloads would take 1.8 s on their own.
    assert!(
        took < Duration::from_millis(3500),
        "first sync took {took:?}"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_cover_missing_on_the_server_is_not_asked_for_again_until_the_playlist_changes() {
    let (server, fake, probe) = world().await;
    let a = phone_a(&server, &shape(1, 20, 3, 5, 1)).await;
    let gone = a.store.playlists().await.unwrap().remove(0);
    let object = format!("covers/{USER_ID}/{}.jpg", gone.id.0);
    assert!(fake.0.lock().objects.remove(&object).is_some());
    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    let asked = |p: &Probe| {
        p.downloads
            .lock()
            .iter()
            .filter(|d| d.ends_with(&format!("{}.jpg", gone.id.0)))
            .count()
    };
    b.engine.sync_now().await.unwrap();
    assert_eq!(asked(&probe), 1);
    b.engine.sync_now().await.unwrap();
    b.engine.sync_now().await.unwrap();
    assert_eq!(asked(&probe), 1, "no second request while nothing changed");
    // The playlist changes on A: B asks again.
    a.store
        .update_playlist(
            &gone.id,
            &PlaylistPatch {
                name: Some("Renamed".into()),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    a.engine.sync_now().await.unwrap();
    b.engine.sync_now().await.unwrap();
    assert_eq!(asked(&probe), 2);
}

const USER_ID: &str = "user-1";

async fn cursor(p: &Phone, table: &str) -> Option<String> {
    p.store
        .sync_state(&format!("{PULL_CURSOR_PREFIX}{table}"))
        .await
        .unwrap()
        .and_then(|v| v.as_str().map(String::from))
}

async fn parked(p: &Phone, table: &str) -> usize {
    p.store
        .sync_state(&format!("pull.retry.{table}"))
        .await
        .unwrap()
        .and_then(|v| v.as_array().map(Vec::len))
        .unwrap_or(0)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_bad_row_is_parked_the_cursor_moves_and_the_row_is_applied_once_fixed() {
    let (server, fake, probe) = world().await;
    let _a = phone_a(&server, &shape(1, 60, 1, 10, 2)).await;
    // A track row the phone cannot save: no `updated_at`.
    let mut bad = server_row(&fake, "tracks");
    bad["id"] = json!("bad-1");
    let good_updated = bad["updated_at"].clone();
    bad.as_object_mut().unwrap().remove("updated_at");
    put_row(&fake, "tracks", "\"bad-1\"", bad.clone());

    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    let report = b.engine.sync_now().await.unwrap();
    assert!(report.downloaded >= 60);
    assert!(
        b.store
            .track(&SereneId::from("bad-1"))
            .await
            .unwrap()
            .is_none()
    );
    assert!(cursor(&b, "tracks").await.is_some(), "the cursor moved");
    assert_eq!(parked(&b, "tracks").await, 1);
    let st = b.engine.status();
    assert_eq!(st.phase, SyncPhase::UpToDate);
    assert!(
        st.last_error
            .as_deref()
            .unwrap()
            .contains("could not be saved"),
        "{st:?}"
    );
    let tracks_after_first = {
        let n = b
            .store
            .track(&SereneId::from("01938a00-0000-7000-8013-000000000000"))
            .await
            .unwrap();
        n.is_some()
    };
    assert!(tracks_after_first, "the good rows went in");

    // A quiet round does not fetch the whole table again.
    let before = probe.posted.lock().len();
    let _ = before;
    let api_rows = {
        let (api, _) = b.engine.connect().await.unwrap();
        b.engine.pull_all(&api, false).await.unwrap()
    };
    let fetched = api_rows
        .iter()
        .find(|(t, _)| t == "tracks")
        .unwrap()
        .1
        .fetched;
    assert!(fetched < 60, "only the overlap window, got {fetched}");

    // The server's copy is corrected: it arrives, the parked copy goes away.
    let mut fixed = bad;
    fixed["updated_at"] = good_updated;
    put_row(&fake, "tracks", "\"bad-1\"", fixed);
    b.engine.sync_now().await.unwrap();
    assert!(
        b.store
            .track(&SereneId::from("bad-1"))
            .await
            .unwrap()
            .is_some()
    );
    assert_eq!(parked(&b, "tracks").await, 0);
    assert_eq!(b.engine.status().last_error, None);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_parked_row_is_retried_when_what_it_needs_arrives() {
    let (server, fake, _probe) = world().await;
    let _a = phone_a(&server, &shape(1, 20, 1, 5, 2)).await;
    // A like for a song the server does not have yet.
    let mut like = server_row(&fake, "likes");
    like["track_id"] = json!("ghost-track");
    put_row(&fake, "likes", "\"ghost-track\"", like);
    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    b.engine.sync_now().await.unwrap();
    assert_eq!(parked(&b, "likes").await, 1, "the like waits");
    assert!(cursor(&b, "likes").await.is_some());
    // The song turns up on the server.
    let mut song = server_row(&fake, "tracks");
    song["id"] = json!("ghost-track");
    put_row(&fake, "tracks", "\"ghost-track\"", song);
    b.engine.sync_now().await.unwrap();
    assert_eq!(parked(&b, "likes").await, 0);
    assert!(
        b.store
            .is_liked(&SereneId::from("ghost-track"))
            .await
            .unwrap()
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn a_table_where_every_row_fails_does_not_stop_the_others() {
    let (server, fake, _probe) = world().await;
    // A has no likes of its own; the server gets two unusable ones.
    let _a = phone_a(&server, &shape(1, 20, 3, 5, 0)).await;
    for i in 0..2 {
        let mut like = json!({"track_id": format!("nope-{i}"), "deleted": false});
        like["updated_by"] = json!("dev-a");
        put_row(&fake, "likes", &format!("\"nope-{i}\""), like);
    }
    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    let report = b.engine.sync_now().await.expect("the round carries on");
    assert!(report.downloaded > 0);
    assert_eq!(parked(&b, "likes").await, 2);
    assert_eq!(
        b.store.playlists().await.unwrap().len(),
        3,
        "later tables arrived"
    );
    assert_eq!(b.engine.status().phase, SyncPhase::UpToDate);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn dead_queue_rows_do_not_hide_newer_ones() {
    let (server, fake, _probe) = world().await;
    let b = phone(&server, "dev-b").await;
    seed(&b, &shape(2, 530, 0, 0, 0)).await;
    signed_in(&b).await;
    // Pretend the first push is done so only the queue matters.
    b.store
        .set_sync_state("full_push.v1.user-1", &json!(1))
        .await
        .unwrap();
    let ids: Vec<SereneId> = (0..521)
        .map(|i| SereneId::from(format!("01938a00-0000-7000-8023-{i:012}").as_str()))
        .collect();
    for id in &ids[..520] {
        b.store.like_track(id).await.unwrap();
    }
    let dead: Vec<i64> = b
        .store
        .outbox(100_000)
        .await
        .unwrap()
        .iter()
        .filter(|e| e.table_name == "likes")
        .map(|e| e.seq)
        .collect();
    assert_eq!(dead.len(), 520);
    for seq in &dead {
        for _ in 0..10 {
            b.store.fail_outbox(*seq, "refused").await.unwrap();
        }
    }
    b.store.like_track(&ids[520]).await.unwrap();
    b.engine.sync_now().await.unwrap();
    let likes: Vec<String> = fake
        .0
        .lock()
        .rows
        .keys()
        .filter(|(t, _)| t == "likes")
        .map(|(_, k)| k.clone())
        .collect();
    assert_eq!(likes.len(), 1, "{likes:?}");
    assert!(likes[0].contains("000000000520"));
    assert_eq!(
        b.store.outbox_len().await.unwrap(),
        0,
        "dead rows are not pending"
    );
}

// --- sources: the server keeps links only -----------------------------------

fn installed(manifest: PluginManifest, repo: &str) -> InstalledPlugin {
    InstalledPlugin {
        manifest,
        repo_url: Some(repo.into()),
        enabled: true,
        source_rank: None,
        installed_at: 5,
        updated_at: 5,
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn an_uploaded_plugin_row_holds_links_and_no_manifest() {
    use serene_types::fakes::data;
    use serene_types::traits::PluginStore;
    let (server, fake, _probe) = world().await;
    let a = phone(&server, "dev-a").await;
    let repo = "https://example.com/repo.json";
    a.store.add_repo(repo, Some("R")).await.unwrap();
    let manifest = data::manifest_test_source();
    let id = manifest.id.clone();
    a.store
        .save_plugin(&installed(manifest.clone(), repo), &[])
        .await
        .unwrap();
    signed_in(&a).await;
    a.engine.sync_now().await.unwrap();

    let row = {
        let s = fake.0.lock();
        let (_, row) = s
            .rows
            .iter()
            .find(|((t, _), _)| t == "plugins")
            .expect("plugins row uploaded");
        row.clone()
    };
    assert_eq!(row["id"], json!(id));
    assert_eq!(row["repo_url"], json!(repo));
    assert_eq!(row["version"], json!(manifest.version));
    assert_eq!(row["enabled"], json!(true));
    // The server columns are NOT NULL, so they hold empty values.
    assert_eq!(row["manifest_json"], json!({}));
    assert_eq!(row["kinds_json"], json!([]));
    let text = row.to_string();
    assert!(
        !text.contains(&manifest.name),
        "manifest text uploaded: {text}"
    );
    assert!(!text.contains("domains"), "manifest text uploaded: {text}");

    // A new manifest with the same links is saved quietly: nothing to upload.
    let mut changed = manifest.clone();
    changed.description = Some("a new description".into());
    a.store
        .save_plugin(&installed(changed, repo), &[])
        .await
        .unwrap();
    assert_eq!(a.store.outbox_len().await.unwrap(), 0);
    assert_eq!(
        a.store
            .plugin(&id)
            .await
            .unwrap()
            .unwrap()
            .manifest
            .description,
        Some("a new description".into())
    );

    // A second phone gets the row without a manifest: it applies, as a placeholder.
    let b = phone(&server, "dev-b").await;
    signed_in(&b).await;
    b.engine.sync_now().await.unwrap();
    let on_b = b.store.plugin(&id).await.unwrap().expect("row pulled");
    assert_eq!(on_b.repo_url.as_deref(), Some(repo));
    assert_eq!(on_b.manifest.version, manifest.version);
    assert!(on_b.enabled);
    assert!(on_b.manifest.kinds.is_empty() && on_b.manifest.provides.is_empty());
    assert_eq!(
        b.store.outbox_len().await.unwrap(),
        0,
        "pull is not a change"
    );
}

// --- changes that failed for good --------------------------------------------

async fn kill_like(p: &Phone, id: &SereneId) -> i64 {
    p.store.like_track(id).await.unwrap();
    let seq = p
        .store
        .outbox(100)
        .await
        .unwrap()
        .iter()
        .find(|e| e.table_name == "likes")
        .unwrap()
        .seq;
    for _ in 0..10 {
        p.store.fail_outbox(seq, "refused").await.unwrap();
    }
    seq
}

fn with_retry(p: &Phone) {
    let store = p.store.clone();
    p.engine.set_failed_retry(Arc::new(move || {
        let store = store.clone();
        Box::pin(async move { store.revive_failed_outbox().await.unwrap_or_default() })
    }));
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn failed_changes_are_counted_reset_and_retried_every_round() {
    let (server, fake, probe) = world().await;
    let b = phone(&server, "dev-b").await;
    seed(&b, &shape(2, 30, 0, 0, 0)).await;
    signed_in(&b).await;
    b.engine.sync_now().await.unwrap();
    let id = SereneId::from("01938a00-0000-7000-8023-000000000001");
    kill_like(&b, &id).await;
    assert_eq!(b.store.failed_outbox_len().await.unwrap(), 1);
    assert_eq!(
        b.store.outbox_len().await.unwrap(),
        0,
        "hidden from the queue"
    );

    // Reset puts it back in the queue with a fresh count; the error text stays.
    assert_eq!(b.store.reset_failed_outbox().await.unwrap(), 1);
    assert_eq!(b.store.failed_outbox_len().await.unwrap(), 0);
    let e = b.store.outbox(10).await.unwrap();
    assert_eq!(e.len(), 1);
    assert_eq!(e[0].attempts, 0);
    assert_eq!(e[0].last_error.as_deref(), Some("refused"));
    kill_dead_again(&b, e[0].seq).await;
    assert_eq!(b.store.failed_outbox_len().await.unwrap(), 1);

    // The server refuses it: each round tries once more, quietly, and it stays.
    with_retry(&b);
    *probe.refuse.lock() = Some("likes".into());
    for _ in 0..2 {
        b.engine.sync_now().await.unwrap();
        assert_eq!(b.store.failed_outbox_len().await.unwrap(), 1);
        assert_eq!(b.store.outbox_len().await.unwrap(), 0);
        let st = b.engine.status();
        assert_ne!(st.phase, SyncPhase::Error, "{st:?}");
        assert_eq!(st.last_error, None);
    }
    assert!(!fake.0.lock().rows.keys().any(|(t, _)| t == "likes"));

    // The server accepts it again: the next round sends it and it is gone.
    *probe.refuse.lock() = None;
    b.engine.sync_now().await.unwrap();
    assert_eq!(b.store.failed_outbox_len().await.unwrap(), 0);
    assert_eq!(b.store.outbox_len().await.unwrap(), 0);
    assert!(fake.0.lock().rows.keys().any(|(t, _)| t == "likes"));
}

async fn kill_dead_again(p: &Phone, seq: i64) {
    for _ in 0..10 {
        p.store.fail_outbox(seq, "refused").await.unwrap();
    }
}
