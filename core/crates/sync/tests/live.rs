//! Live test against the real Supabase project in `.env` at the repo root.
//! Anonymous sign-in only (one account, two simulated devices). Skipped unless
//! SERENE_LIVE_TESTS=1 (and also skipped when there is no `.env`). Run with
//! `SERENE_LIVE_TESTS=1 cargo test -p serene-sync --test live -- --nocapture`.

use serde_json::Value;
use serene_sync::{SESSION_FILE_REL, SupabaseSync};
use serene_types::fakes::{FakeBundle, FakeSyncServer, data};
use serene_types::traits::{LibraryStore, SyncEngine};
use serene_types::*;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

fn find_env() -> Option<PathBuf> {
    let mut dir = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    loop {
        let candidate = dir.join(".env");
        if candidate.is_file() {
            return Some(candidate);
        }
        if !dir.pop() {
            return None;
        }
    }
}

fn parse_env(text: &str) -> std::collections::HashMap<String, String> {
    text.lines()
        .filter_map(|l| {
            let l = l.trim();
            if l.is_empty() || l.starts_with('#') {
                return None;
            }
            let (k, v) = l.split_once('=')?;
            Some((
                k.trim().trim_start_matches("export ").to_string(),
                v.trim().trim_matches('"').trim_matches('\'').to_string(),
            ))
        })
        .collect()
}

fn device(id: &str) -> (FakeBundle, Arc<SupabaseSync>) {
    let b = FakeBundle::with_server(true, DeviceId(id.into()), FakeSyncServer::new());
    let e = SupabaseSync::new(
        b.store.clone(),
        b.store.clone(),
        b.store.clone(),
        b.sources.clone(),
        format!("live {id}"),
    );
    (b, e)
}

async fn wait_for<F, Fut>(label: &str, secs: u64, mut f: F) -> Duration
where
    F: FnMut() -> Fut,
    Fut: std::future::Future<Output = bool>,
{
    let t = Instant::now();
    while t.elapsed() < Duration::from_secs(secs) {
        if f().await {
            let d = t.elapsed();
            println!("  {label}: {} ms", d.as_millis());
            return d;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("timed out after {secs}s waiting for: {label}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn two_devices_one_account() {
    if std::env::var("SERENE_LIVE_TESTS").as_deref() != Ok("1") {
        eprintln!("skipped: set SERENE_LIVE_TESTS=1 to run the live Supabase test");
        return;
    }
    let Some(env_path) = find_env() else {
        println!("skipped: no .env");
        return;
    };
    let env = parse_env(&std::fs::read_to_string(env_path).unwrap());
    let (Some(url), Some(key)) = (env.get("SUPABASE_URL"), env.get("SUPABASE_ANON_KEY")) else {
        println!("skipped: no .env");
        return;
    };
    let cfg = SupabaseConfig {
        url: url.clone(),
        anon_key: key.clone(),
    };
    let tag = uuid::Uuid::now_v7().to_string();
    let (a, ea) = device(&format!("live-a-{tag}"));
    let (b, eb) = device(&format!("live-b-{tag}"));
    let (dir_a, dir_b, dir_c) = (
        tempfile::tempdir().unwrap(),
        tempfile::tempdir().unwrap(),
        tempfile::tempdir().unwrap(),
    );
    ea.set_data_dir(dir_a.path().to_path_buf());
    eb.set_data_dir(dir_b.path().to_path_buf());
    let copy_session = |to: &std::path::Path| {
        let dest = to.join(SESSION_FILE_REL);
        std::fs::create_dir_all(dest.parent().unwrap()).unwrap();
        std::fs::copy(dir_a.path().join(SESSION_FILE_REL), dest).unwrap();
    };

    // One anonymous sign-in on A; B gets a copy of A's session (same account).
    ea.configure(cfg.clone()).await.unwrap();
    let t = Instant::now();
    let session = ea.sign_in_anonymously().await.expect("anonymous sign-in");
    println!(
        "  anonymous sign-in: {} ms (anonymous={})",
        t.elapsed().as_millis(),
        session.is_anonymous
    );
    copy_session(dir_b.path());
    eb.configure(cfg).await.unwrap();
    assert_eq!(
        eb.session().await.unwrap().unwrap().user_id,
        session.user_id
    );

    ea.start().await.unwrap();
    eb.start().await.unwrap();
    // Let both catch up and join the live channel.
    wait_for("both devices idle", 30, || async {
        ea.status().phase == SyncPhase::UpToDate && eb.status().phase == SyncPhase::UpToDate
    })
    .await;
    tokio::time::sleep(Duration::from_secs(8)).await;
    println!("  A status: {:?}", ea.status());
    println!("  B status: {:?}", eb.status());

    // A likes a track; B sees it.
    let track = SereneId::from_string(data::TRACK_02);
    assert!(!a.store.is_liked(&track).await.unwrap() && !b.store.is_liked(&track).await.unwrap());
    a.store.like_track(&track).await.unwrap();
    ea.notify_local_change();
    println!("A likes -> B:");
    wait_for("like reached B", 20, || async {
        b.store.is_liked(&track).await.unwrap()
    })
    .await;

    // B unlikes; A sees it, and it stays unliked after a full sync on both.
    b.store.unlike_track(&track).await.unwrap();
    eb.notify_local_change();
    println!("B unlikes -> A:");
    wait_for("unlike reached A", 20, || async {
        !a.store.is_liked(&track).await.unwrap()
    })
    .await;
    let ra = ea.sync_now().await.unwrap();
    let rb = eb.sync_now().await.unwrap();
    println!("  sync_now A: {ra:?}\n  sync_now B: {rb:?}");
    assert!(!a.store.is_liked(&track).await.unwrap());
    assert!(!b.store.is_liked(&track).await.unwrap());

    // A plays a track; B gets the play event.
    let play_id = SereneId::new();
    a.store
        .record_play(&PlayEvent {
            id: play_id.clone(),
            track_id: track.clone(),
            device_id: a.store.device_id(),
            started_at: now_ms(),
            seconds_played: 42,
            track_duration_ms: Some(200_000),
            completed: false,
            skipped: false,
            private: false,
            context_type: None,
            context_id: None,
            plugin_id: None,
            tz_offset_min: 60,
        })
        .await
        .unwrap();
    ea.notify_local_change();
    println!("A plays -> B:");
    wait_for("play event reached B", 20, || async {
        b.store.raw_row("play_events", play_id.as_str()).is_some()
    })
    .await;

    // Snapshot, list, restore into a third empty store.
    let t = Instant::now();
    let snap = ea.snapshot_now().await.expect("snapshot");
    println!(
        "  snapshot_now: {} ms, {} bytes",
        t.elapsed().as_millis(),
        snap.size_bytes
    );
    let list = ea.snapshots().await.unwrap();
    assert!(
        list.iter().any(|s| s.id == snap.id && s.kind == "manual"),
        "{list:?}"
    );
    let c = FakeBundle::with_server(
        false,
        DeviceId(format!("live-c-{tag}")),
        FakeSyncServer::new(),
    );
    let ec = SupabaseSync::new(
        c.store.clone(),
        c.store.clone(),
        c.store.clone(),
        c.sources.clone(),
        "live c".into(),
    );
    ec.configure(SupabaseConfig {
        url: env["SUPABASE_URL"].clone(),
        anon_key: env["SUPABASE_ANON_KEY"].clone(),
    })
    .await
    .unwrap();
    ec.set_data_dir(dir_c.path().to_path_buf());
    copy_session(dir_c.path());
    let t = Instant::now();
    let report = ec
        .restore_snapshot(&snap.id)
        .await
        .expect("restore snapshot");
    println!(
        "  restore_snapshot: {} ms, tables: {:?}",
        t.elapsed().as_millis(),
        report.tables.len()
    );
    assert_eq!(c.store.row_count("tracks"), a.store.row_count("tracks"));
    assert!(c.store.raw_row("play_events", play_id.as_str()).is_some());
    let kinds: Vec<String> = ea
        .snapshots()
        .await
        .unwrap()
        .into_iter()
        .map(|s| s.kind)
        .collect();
    assert!(
        kinds.contains(&"before_restore".to_string())
            || ec
                .snapshots()
                .await
                .unwrap()
                .iter()
                .any(|s| s.kind == "before_restore")
    );

    // Backup file round trip.
    let dir = std::env::temp_dir().join(format!("serene-live-{tag}"));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("live-backup.json.gz");
    let info = ea.export_backup(file.to_str().unwrap()).await.unwrap();
    println!("  export_backup: {} bytes", info.size_bytes);
    let d = FakeBundle::with_server(
        false,
        DeviceId(format!("live-d-{tag}")),
        FakeSyncServer::new(),
    );
    let ed = SupabaseSync::new(
        d.store.clone(),
        d.store.clone(),
        d.store.clone(),
        d.sources.clone(),
        "live d".into(),
    );
    ed.import_backup(file.to_str().unwrap()).await.unwrap();
    assert_eq!(d.store.row_count("tracks"), a.store.row_count("tracks"));
    let _ = std::fs::remove_dir_all(&dir);

    // Never leave the live loops running; sign out (the token is revoked).
    ea.stop().await.unwrap();
    eb.stop().await.unwrap();
    ea.sign_out().await.unwrap();
    assert!(ea.session().await.unwrap().is_none());
    let _ = Value::Null;
    println!("done");
}
