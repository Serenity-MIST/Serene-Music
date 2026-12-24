//! Measurement only (ignored by default): how long does a first sign-in sync
//! take on a second phone that already holds a library of its own?
//!
//! Run: `cargo test -p serene-sync tests_bench -- --ignored --nocapture`

use crate::tests_devices::{FakeSupabase, Phone, cover_bytes, phone};
use crate::*;
use serde_json::Value;
use serene_types::traits::{LibraryStore, SyncStore};
use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};
use wiremock::{Mock, MockServer, Request, Respond, ResponseTemplate};

/// The shared fake, plus a delay that can be changed between phases.
struct Delayed {
    inner: FakeSupabase,
    delay_ms: Arc<AtomicU64>,
}

impl Respond for Delayed {
    fn respond(&self, req: &Request) -> ResponseTemplate {
        let t = self.inner.respond(req);
        let d = self.delay_ms.load(Ordering::Relaxed);
        if d > 0 {
            t.set_delay(Duration::from_millis(d))
        } else {
            t
        }
    }
}

fn sid(s: &str) -> SereneId {
    SereneId::from(s)
}

/// Same shape as real UUIDv7s: `01938a00-0000-7000-8<kind>-<n:012>`.
fn uid(kind: u32, n: usize) -> SereneId {
    sid(&format!("01938a00-0000-7000-8{kind:03x}-{n:012}"))
}

pub(crate) struct Shape {
    pub(crate) prefix: u32,
    pub(crate) artists: usize,
    pub(crate) albums: usize,
    pub(crate) tracks: usize,
    pub(crate) local: bool,
    pub(crate) playlists: usize,
    pub(crate) plays: usize,
    pub(crate) likes: usize,
}

pub(crate) async fn seed(p: &Phone, sh: &Shape) {
    let s = &p.store;
    let k = sh.prefix;
    let mut artist_ids = Vec::new();
    for i in 0..sh.artists {
        let id = uid(k * 16 + 1, i);
        s.upsert_artist(&Artist {
            id: id.clone(),
            name: format!("Artist {k}-{i}"),
            sort_name: Some(format!("Artist {k}-{i}")),
            mbid: Some(format!(
                "6b1d2f8e-1a2b-4c3d-8e4f-{:012}",
                i + k as usize * 100000
            )),
            artwork_url: Some(format!("https://example.com/art/a-{k}-{i}.jpg")),
            genres: vec!["pop".into(), "indie".into()],
            bio: Some("A reasonably long biography line for this artist.".into()),
            created_at: 1_793_491_200_000,
            updated_at: 1_793_491_200_000,
        })
        .await
        .unwrap();
        artist_ids.push(id);
    }
    let mut album_ids = Vec::new();
    for i in 0..sh.albums {
        let aid = artist_ids[i % artist_ids.len()].clone();
        let id = uid(k * 16 + 2, i);
        s.upsert_album(&Album {
            id: id.clone(),
            title: format!("Album {k}-{i}"),
            artists: vec![ArtistCredit {
                artist_id: aid,
                name: format!("Artist {k}-{}", i % artist_ids.len()),
                featured: false,
            }],
            artist_display: format!("Artist {k}-{}", i % artist_ids.len()),
            album_type: Some(AlbumType::Album),
            release_date: Some("2024-05-01".into()),
            upc: None,
            mbid: None,
            label: Some("Label".into()),
            artwork_url: Some(format!("https://example.com/art/al-{k}-{i}.jpg")),
            track_count: Some(10),
            genres: vec!["pop".into()],
            created_at: 1_793_491_200_000,
            updated_at: 1_793_491_200_000,
        })
        .await
        .unwrap();
        album_ids.push(id);
    }
    let mut track_ids = Vec::new();
    for i in 0..sh.tracks {
        let ai = i % artist_ids.len();
        let al = i % album_ids.len();
        let id = uid(k * 16 + 3, i);
        s.upsert_track(&Track {
            id: id.clone(),
            title: format!("Song number {k}-{i}"),
            artists: vec![ArtistCredit {
                artist_id: artist_ids[ai].clone(),
                name: format!("Artist {k}-{ai}"),
                featured: false,
            }],
            artist_display: format!("Artist {k}-{ai}"),
            album_id: Some(album_ids[al].clone()),
            album_title: Some(format!("Album {k}-{al}")),
            duration_ms: Some(200_000 + (i as u64 % 90) * 1000),
            isrc: Some(format!("QZ{k:02}A{i:07}")),
            mbid: Some(format!(
                "9d4f5a6b-3c4d-4e5f-a061-{:012}",
                i + k as usize * 100000
            )),
            track_number: Some((i % 12) as u32 + 1),
            disc_number: Some(1),
            explicit: Some(false),
            release_date: Some("2024-05-01".into()),
            bpm: Some(100),
            genres: vec!["pop".into()],
            credits: vec![Credit {
                name: format!("Artist {k}-{ai}"),
                role: "performer".into(),
                detail: None,
                mbid: None,
            }],
            artwork_url: Some(format!("https://example.com/art/t-{k}-{i}.jpg")),
            loudness_lufs: Some(-9.0),
            is_local: sh.local,
            created_at: 1_793_491_200_000,
            updated_at: 1_793_491_200_000,
        })
        .await
        .unwrap();
        track_ids.push(id);
    }
    for i in 0..sh.playlists {
        let pl = s
            .create_playlist(&format!("Playlist {k}-{i}"), None)
            .await
            .unwrap();
        let n = 20 + (i * 7) % 41;
        let ids: Vec<SereneId> = (0..n)
            .map(|j| track_ids[(i * 37 + j * 11) % track_ids.len()].clone())
            .collect::<std::collections::BTreeSet<_>>()
            .into_iter()
            .collect();
        s.add_to_playlist(&pl.id, &ids, InsertAt::End)
            .await
            .unwrap();
        let file = local_cover_path(p.dir.path(), &pl.id.0);
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        let mut b = cover_bytes();
        b.extend(i.to_le_bytes());
        std::fs::write(&file, b).unwrap();
        s.update_playlist(
            &pl.id,
            &PlaylistPatch {
                cover_url: Some(Some(file.to_string_lossy().into_owned())),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    }
    for i in 0..sh.plays {
        let t = &track_ids[(i * 13) % track_ids.len()];
        s.record_play(&PlayEvent {
            id: uid(k * 16 + 4, i),
            track_id: t.clone(),
            device_id: DeviceId(format!("dev-{k}")),
            started_at: 1_793_491_200_000 + i as i64 * 240_000,
            seconds_played: 200,
            track_duration_ms: Some(210_000),
            completed: true,
            skipped: false,
            private: false,
            context_type: Some(ContextType::Playlist),
            context_id: Some("ctx".into()),
            plugin_id: Some("test.source".into()),
            tz_offset_min: 60,
        })
        .await
        .unwrap();
    }
    for i in 0..sh.likes {
        s.like_track(&track_ids[(i * 7) % track_ids.len()])
            .await
            .unwrap();
    }
    for id in album_ids.iter().take((sh.albums / 10).max(1)) {
        s.save_album(id).await.unwrap();
    }
    for id in artist_ids.iter().take((sh.artists / 10).max(1)) {
        s.follow_artist(id).await.unwrap();
    }
}

fn kind_of(r: &wiremock::Request) -> String {
    let p = r.url.path();
    let m = r.method.as_str();
    if p.starts_with("/auth/") {
        "auth".into()
    } else if let Some(t) = p.strip_prefix("/rest/v1/") {
        format!("rest {m} {t}")
    } else if p.starts_with("/storage/v1/object/authenticated/") {
        "storage download".into()
    } else if p.starts_with("/storage/") {
        "storage upload".into()
    } else {
        format!("other {m} {p}")
    }
}

async fn counts(server: &MockServer) -> BTreeMap<String, u32> {
    let mut m = BTreeMap::new();
    for r in server.received_requests().await.unwrap() {
        *m.entry(kind_of(&r)).or_insert(0) += 1;
    }
    m
}

fn diff(now: &BTreeMap<String, u32>, before: &BTreeMap<String, u32>) -> BTreeMap<String, u32> {
    now.iter()
        .filter_map(|(k, v)| {
            let d = v - before.get(k).copied().unwrap_or(0);
            (d > 0).then(|| (k.clone(), d))
        })
        .collect()
}

fn summarise(d: &BTreeMap<String, u32>) -> String {
    let mut gets = 0;
    let mut posts = 0;
    let (mut up, mut down, mut auth) = (0, 0, 0);
    for (k, v) in d {
        if k.starts_with("rest GET") {
            gets += v;
        } else if k.starts_with("rest POST") {
            posts += v;
        } else if k == "storage upload" {
            up += v;
        } else if k == "storage download" {
            down += v;
        } else if k == "auth" {
            auth += v;
        }
    }
    format!(
        "GET {gets}, POST {posts}, storage up {up}, storage down {down}, auth {auth} (total {})",
        gets + posts + up + down + auth
    )
}

async fn outbox_report(p: &Phone, label: &str) {
    let all = p.store.outbox(100_000).await.unwrap();
    let stuck = all.iter().filter(|e| e.attempts >= 10).count();
    let failed = all.iter().filter(|e| e.attempts > 0).count();
    let mut by_table: BTreeMap<String, u32> = BTreeMap::new();
    for e in &all {
        *by_table.entry(e.table_name.clone()).or_default() += 1;
    }
    eprintln!(
        "  outbox {label}: len {} (attempts>0: {failed}, attempts>=10: {stuck}) by table {:?}",
        all.len(),
        by_table
    );
    if let Some(e) = all.iter().find(|e| e.last_error.is_some()) {
        eprintln!("    e.g. {} last_error {:?}", e.table_name, e.last_error);
    }
}

async fn run(delay_ms: u64) {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    let delay = Arc::new(AtomicU64::new(0));
    Mock::given(wiremock::matchers::any())
        .respond_with(Delayed {
            inner: fake.clone(),
            delay_ms: delay.clone(),
        })
        .mount(&server)
        .await;

    eprintln!("\n================ delay {delay_ms} ms per request ================");

    // --- phone A: big library, signed in and fully synced (no delay: setup) ---
    let a = phone(&server, "dev-a").await;
    let t = Instant::now();
    seed(
        &a,
        &Shape {
            prefix: 1,
            artists: 250,
            albums: 300,
            tracks: 2000,
            local: false,
            playlists: 30,
            plays: 3000,
            likes: 200,
        },
    )
    .await;
    eprintln!(
        "A seeded in {:?}, outbox {}",
        t.elapsed(),
        a.store.outbox_len().await.unwrap()
    );
    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    let t = Instant::now();
    a.engine.sync_now().await.unwrap();
    eprintln!(
        "A first sync (no delay) {:?}, outbox after {}",
        t.elapsed(),
        a.store.outbox_len().await.unwrap()
    );
    {
        let s = fake.0.lock();
        let mut per: BTreeMap<&str, usize> = BTreeMap::new();
        for (t, _) in s.rows.keys() {
            *per.entry(t.as_str()).or_default() += 1;
        }
        eprintln!("server rows: {per:?}, storage objects {}", s.objects.len());
    }

    // --- phone B: fresh install with its own local library ---
    let b = phone(&server, "dev-b").await;
    seed(
        &b,
        &Shape {
            prefix: 2,
            artists: 30,
            albums: 40,
            tracks: 300,
            local: true,
            playlists: 3,
            plays: 200,
            likes: 20,
        },
    )
    .await;
    outbox_report(&b, "before sign-in").await;

    delay.store(delay_ms, Ordering::Relaxed);
    let base = counts(&server).await;
    let mut prev = base.clone();

    let t0 = Instant::now();
    let t = Instant::now();
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    let d_signin = t.elapsed();
    let c = counts(&server).await;
    let signin_req = diff(&c, &prev);
    prev = c;

    let (api, session) = b.engine.connect().await.unwrap();
    let uid_ = session.user_id.clone();
    let t = Instant::now();
    b.engine.ensure_full_push(&api, &uid_).await.unwrap();
    let d_full = t.elapsed();
    let c = counts(&server).await;
    let full_req = diff(&c, &prev);
    prev = c;
    outbox_report(&b, "after ensure_full_push").await;

    let t = Instant::now();
    let up = b
        .engine
        .upload_outbox(&api, &uid_, &Default::default())
        .await
        .unwrap();
    let d_up = t.elapsed();
    let c = counts(&server).await;
    let up_req = diff(&c, &prev);
    prev = c;
    outbox_report(&b, "after upload_outbox").await;

    let t = Instant::now();
    let pulled = b.engine.pull_all(&api, false).await.unwrap();
    let d_pull = t.elapsed();
    let c = counts(&server).await;
    let pull_req = diff(&c, &prev);
    prev = c;

    let t = Instant::now();
    b.engine.pull_covers(&api, &uid_).await;
    let d_cov = t.elapsed();
    let c = counts(&server).await;
    let cov_req = diff(&c, &prev);
    prev = c;
    let d_total = t0.elapsed();

    // local apply cost alone: the same server rows into a throwaway store
    let scratch = serene_library::SqliteStore::open_in_memory().unwrap();
    let mut apply_total = Duration::ZERO;
    let mut apply_rows_n = 0usize;
    let mut apply_by_table: Vec<(String, usize, Duration)> = Vec::new();
    {
        let rows: BTreeMap<String, Vec<Value>> = {
            let s = fake.0.lock();
            let mut m: BTreeMap<String, Vec<Value>> = BTreeMap::new();
            for ((t, _), r) in s.rows.iter() {
                let mut r = r.clone();
                if let Some(o) = r.as_object_mut() {
                    o.remove("user_id");
                    o.remove("server_updated_at");
                }
                m.entry(t.clone()).or_default().push(r);
            }
            m
        };
        for t in scratch.synced_tables() {
            if let Some(rs) = rows.get(&t) {
                let st = Instant::now();
                let r = scratch.apply_remote(&t, rs).await;
                let el = st.elapsed();
                if let Err(e) = r {
                    eprintln!("  scratch apply {t} FAILED: {e}");
                }
                apply_total += el;
                apply_rows_n += rs.len();
                apply_by_table.push((t, rs.len(), el));
            }
        }
    }

    // second round right away
    let t = Instant::now();
    let rep2 = b.engine.sync_now().await;
    let d_round2 = t.elapsed();
    let c = counts(&server).await;
    let r2_req = diff(&c, &prev);

    // third pull to see what a quiet round refetches
    let again = b.engine.pull_all(&api, false).await.unwrap();

    eprintln!("\n--- phone B first sync, delay {delay_ms} ms ---");
    eprintln!("{:<22}{:>10}   requests", "phase", "time");
    for (n, d, r) in [
        ("sign_in", d_signin, &signin_req),
        ("ensure_full_push", d_full, &full_req),
        ("upload_outbox", d_up, &up_req),
        ("pull_all (fetch+apply)", d_pull, &pull_req),
        ("pull_covers", d_cov, &cov_req),
    ] {
        eprintln!("{n:<22}{:>9.2}s   {}", d.as_secs_f64(), summarise(r));
    }
    eprintln!("{:<22}{:>9.2}s", "TOTAL first round", d_total.as_secs_f64());
    eprintln!(
        "{:<22}{:>9.2}s   {}  ok={}",
        "second sync_now",
        d_round2.as_secs_f64(),
        summarise(&r2_req),
        rep2.is_ok()
    );
    eprintln!(
        "local apply of ALL server rows into a scratch store (no network): {:?} for {apply_rows_n} rows",
        apply_total
    );
    for (t, n, d) in &apply_by_table {
        eprintln!(
            "    apply {t:<18}{n:>6} rows {:>9.1} ms",
            d.as_secs_f64() * 1000.0
        );
    }
    eprintln!(
        "upload_outbox result: uploaded {}, failed {}",
        up.uploaded, up.failed
    );
    eprintln!("request detail (first round, whole):");
    let total = diff(&prev, &base);
    for (k, v) in &total {
        eprintln!("    {k:<34}{v:>5}");
    }
    eprintln!("per-table pull (first round): fetched / applied / skipped / dropped");
    for (t, p) in &pulled {
        if p.fetched > 0 {
            let dropped = p.fetched as i64 - p.applied as i64 - p.skipped as i64;
            eprintln!(
                "    {t:<18}{:>6} /{:>6} /{:>6} /{:>5}",
                p.fetched, p.applied, p.skipped, dropped
            );
        }
    }
    // cursors
    eprintln!("cursors vs newest server row:");
    let mut stuck_cursor = false;
    for t in b.store.synced_tables() {
        let newest = {
            let s = fake.0.lock();
            s.rows
                .iter()
                .filter(|((tt, _), _)| *tt == t)
                .filter_map(|(_, r)| r["server_updated_at"].as_str().map(String::from))
                .max()
        };
        let cur = b
            .store
            .sync_state(&format!("{PULL_CURSOR_PREFIX}{t}"))
            .await
            .unwrap()
            .and_then(|v| v.as_str().map(String::from));
        if newest.is_some() && newest != cur {
            stuck_cursor = true;
            eprintln!("    STUCK {t}: cursor {cur:?} newest {newest:?}");
        }
    }
    if !stuck_cursor {
        eprintln!("    all cursors at the newest server row");
    }
    eprintln!("third pull (quiet) refetched per table (overlap window):");
    for (t, p) in &again {
        if p.fetched > 0 {
            eprintln!("    {t:<18}{:>6} fetched, {} applied", p.fetched, p.applied);
        }
    }
    outbox_report(&b, "final").await;
    let st = b.engine.status();
    eprintln!(
        "final SyncStatus: phase {:?}, pending {}, last_error {:?}",
        st.phase, st.pending_changes, st.last_error
    );
    // local counts
    eprintln!(
        "B now holds: {} playlists, outbox {}",
        b.store.playlists().await.unwrap().len(),
        b.store.outbox_len().await.unwrap()
    );
    eprintln!("A syncing back (for sanity): see next line");
    delay.store(0, Ordering::Relaxed);
    let r = a.engine.sync_now().await;
    eprintln!("A sync_now after B: ok={}", r.is_ok());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn bench_second_phone_first_sync_150ms() {
    run(150).await;
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn bench_second_phone_first_sync_0ms() {
    run(0).await;
}

/// One permanently bad row on the server (no `updated_at`): what does every
/// later round cost, and does the cursor ever move?
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn bench_one_bad_row_on_the_server_150ms() {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    let delay = Arc::new(AtomicU64::new(0));
    Mock::given(wiremock::matchers::any())
        .respond_with(Delayed {
            inner: fake.clone(),
            delay_ms: delay.clone(),
        })
        .mount(&server)
        .await;
    let a = phone(&server, "dev-a").await;
    seed(
        &a,
        &Shape {
            prefix: 1,
            artists: 250,
            albums: 300,
            tracks: 2000,
            local: false,
            playlists: 30,
            plays: 3000,
            likes: 200,
        },
    )
    .await;
    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    a.engine.sync_now().await.unwrap();
    {
        let mut s = fake.0.lock();
        s.clock += 1;
        let ts = chrono::DateTime::<chrono::Utc>::from_timestamp(1_700_000_000 + s.clock, 0)
            .unwrap()
            .to_rfc3339_opts(chrono::SecondsFormat::Micros, true);
        s.rows.insert(
            ("tracks".into(), "\"bad-1\"".into()),
            serde_json::json!({"id": "bad-1", "user_id": "user-1", "title": "bad", "server_updated_at": ts}),
        );
    }
    let b = phone(&server, "dev-b").await;
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    delay.store(150, Ordering::Relaxed);
    eprintln!("\n=== one bad tracks row on the server, 150 ms, phone B (no local library) ===");
    for n in 1..=3 {
        let t = Instant::now();
        let r = b.engine.sync_now().await;
        let el = t.elapsed();
        let cur = b
            .store
            .sync_state(&format!("{PULL_CURSOR_PREFIX}tracks"))
            .await
            .unwrap();
        let cur_ap = b
            .store
            .sync_state(&format!("{PULL_CURSOR_PREFIX}artists"))
            .await
            .unwrap();
        let st = b.engine.status();
        eprintln!(
            "round {n}: {:.2}s ok={} downloaded={:?} tracks cursor {:?} artists cursor {:?} phase {:?} err {:?}",
            el.as_secs_f64(),
            r.is_ok(),
            r.as_ref().map(|x| x.downloaded).ok(),
            cur,
            cur_ap,
            st.phase,
            st.last_error
        );
    }
}

/// A new device signs in to a large library: 3,756 songs and 34,000 plays,
/// the numbers in the 24 Dec 2026 logs. When do the playlists show, when are
/// they full, and when is everything in?
#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore]
async fn bench_new_device_large_library_200ms() {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    let delay = Arc::new(AtomicU64::new(0));
    Mock::given(wiremock::matchers::any())
        .respond_with(Delayed {
            inner: fake.clone(),
            delay_ms: delay.clone(),
        })
        .mount(&server)
        .await;
    let a = phone(&server, "dev-a").await;
    seed(
        &a,
        &Shape {
            prefix: 1,
            artists: 1800,
            albums: 2500,
            tracks: 3756,
            local: false,
            playlists: 150,
            plays: 34_000,
            likes: 1500,
        },
    )
    .await;
    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    a.engine.sync_now().await.unwrap();
    let want = a.store.playlists().await.unwrap().len();
    let full = |p: &Phone| {
        let s = p.store.clone();
        async move {
            let d = s.export_all().await.unwrap();
            let n = |t: &str| d.tables.get(t).map_or(0, Vec::len);
            (
                n("playlists"),
                n("playlist_items"),
                n("likes"),
                n("play_events"),
            )
        }
    };
    let all = full(&a).await;

    let b = phone(&server, "dev-b").await;
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    delay.store(200, Ordering::Relaxed);
    let began = Instant::now();
    let engine = b.engine.clone();
    let round = tokio::spawn(async move { engine.sync_now().await });
    let (mut names, mut songs) = (None, None);
    while !round.is_finished() {
        tokio::time::sleep(Duration::from_millis(100)).await;
        if names.is_none() && b.store.playlists().await.unwrap().len() == want {
            names = Some(began.elapsed());
        }
        if names.is_some() && songs.is_none() {
            let now = full(&b).await;
            if (now.1, now.2) == (all.1, all.2) {
                songs = Some(began.elapsed());
            }
        }
    }
    let r = round.await.unwrap();
    eprintln!(
        "NEW DEVICE: ok={} playlists show {names:.1?}, songs and likes {songs:.1?}, everything {:.1?}",
        r.is_ok(),
        began.elapsed()
    );
    assert_eq!(full(&b).await, all);
}
