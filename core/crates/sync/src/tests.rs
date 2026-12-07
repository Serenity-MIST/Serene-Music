//! Offline tests: wiremock for the HTTP side, a tiny local websocket server
//! for Realtime, fakes for the stores.

use crate::auth::StoredSession;
use crate::*;
use futures::{SinkExt, StreamExt};
use serde_json::{Value, json};
use serene_types::fakes::{FakeBundle, FakeSyncServer, data};
use std::sync::Arc;
use std::time::Duration;
use wiremock::matchers::{method, path, path_regex, query_param};
use wiremock::{Mock, MockServer, Request, ResponseTemplate};

use crate::engine::SupabaseSync;

const KEY: &str = "sb_publishable_testkey";

fn bundle(seeded: bool, dev: &str) -> FakeBundle {
    FakeBundle::with_server(seeded, DeviceId(dev.into()), FakeSyncServer::new())
}

fn engine_for(b: &FakeBundle) -> Arc<SupabaseSync> {
    SupabaseSync::new(
        b.store.clone(),
        b.store.clone(),
        b.store.clone(),
        b.sources.clone(),
        "Test phone".into(),
    )
}

fn session_json(expires_at: i64) -> Value {
    serde_json::to_value(StoredSession {
        access_token: "user-token".into(),
        refresh_token: "refresh-1".into(),
        expires_at,
        user_id: "user-1".into(),
        email: None,
        is_anonymous: true,
    })
    .unwrap()
}

/// An engine already configured for `url` with a long-lived session.
async fn signed_in(b: &FakeBundle, url: &str) -> Arc<SupabaseSync> {
    let e = engine_for(b);
    e.configure(SupabaseConfig {
        url: url.into(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    b.store
        .set_device_setting(SETTING_SESSION, &session_json(now_ms() + 3_600_000))
        .await
        .unwrap();
    e
}

async fn empty_pulls(server: &MockServer) {
    Mock::given(method("GET"))
        .and(path_regex("^/rest/v1/.*"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .mount(server)
        .await;
}

fn body_json(r: &Request) -> Value {
    serde_json::from_slice(&r.body).unwrap()
}

fn token_response(access: &str, refresh: &str, expires_in: i64) -> Value {
    json!({"access_token": access, "refresh_token": refresh, "expires_in": expires_in,
           "token_type": "bearer",
           "user": {"id": "user-1", "email": "", "is_anonymous": true}})
}

#[tokio::test]
async fn configure_validates_and_qr_round_trips() {
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    assert!(
        e.configure(SupabaseConfig {
            url: "http://example.com".into(),
            anon_key: KEY.into()
        })
        .await
        .is_err()
    );
    assert!(
        e.configure(SupabaseConfig {
            url: "not a url".into(),
            anon_key: KEY.into()
        })
        .await
        .is_err()
    );
    assert!(
        e.configure(SupabaseConfig {
            url: "https://x.supabase.co".into(),
            anon_key: " ".into()
        })
        .await
        .is_err()
    );
    assert_eq!(e.status().phase, SyncPhase::NotConfigured);
    e.configure(SupabaseConfig {
        url: "https://abc.supabase.co/".into(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    let cfg = e.config().await.unwrap().unwrap();
    assert_eq!(cfg.url, "https://abc.supabase.co");
    assert_eq!(e.status().phase, SyncPhase::SignedOut);

    let qr = e.config_qr_payload().await.unwrap();
    let v: Value = serde_json::from_str(&qr).unwrap();
    assert_eq!(v["url"], "https://abc.supabase.co");
    assert_eq!(v["anonKey"], KEY);

    let b2 = bundle(false, "dev-b");
    let e2 = engine_for(&b2);
    assert_eq!(e2.apply_qr_payload(&qr).await.unwrap(), cfg);
    assert!(e2.apply_qr_payload("{\"url\":1}").await.is_err());
    // Local http is allowed (offline tests).
    e2.configure(SupabaseConfig {
        url: "http://127.0.0.1:9999".into(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    e.clear_config().await.unwrap();
    assert!(e.config().await.unwrap().is_none());
    assert_eq!(e.status().phase, SyncPhase::NotConfigured);
}

#[tokio::test]
async fn anonymous_sign_in_refresh_and_sign_out() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/signup"))
        .respond_with(
            ResponseTemplate::new(200).set_body_json(token_response("tok-1", "ref-1", 3600)),
        )
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .and(query_param("grant_type", "refresh_token"))
        .respond_with(
            ResponseTemplate::new(200).set_body_json(token_response("tok-2", "ref-2", 3600)),
        )
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/logout"))
        .respond_with(ResponseTemplate::new(204))
        .expect(1)
        .mount(&server)
        .await;

    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    e.configure(SupabaseConfig {
        url: server.uri(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    let mut events = e.events();
    let s = e.sign_in_anonymously().await.unwrap();
    assert!(s.is_anonymous && s.email.is_none() && s.user_id == "user-1");
    assert!(matches!(
        events.next().await,
        Some(SyncEvent::Status { .. }) | Some(SyncEvent::SignedIn { .. })
    ));
    assert_eq!(e.status().signed_in_as.as_deref(), Some("anonymous"));
    // Far from expiry: no refresh call.
    assert!(e.session().await.unwrap().is_some());

    // 10 s from expiry: refreshed.
    let mut stored: StoredSession = serde_json::from_value(
        b.store
            .device_setting(SETTING_SESSION)
            .await
            .unwrap()
            .unwrap(),
    )
    .unwrap();
    stored.expires_at = now_ms() + 10_000;
    b.store
        .set_device_setting(SETTING_SESSION, &serde_json::to_value(&stored).unwrap())
        .await
        .unwrap();
    let s2 = e.session().await.unwrap().unwrap();
    assert!(s2.expires_at > now_ms() + 3_000_000);
    let now: StoredSession = serde_json::from_value(
        b.store
            .device_setting(SETTING_SESSION)
            .await
            .unwrap()
            .unwrap(),
    )
    .unwrap();
    assert_eq!(now.access_token, "tok-2");

    // The key only ever goes in `apikey`.
    for r in server.received_requests().await.unwrap() {
        let auth = r
            .headers
            .get("authorization")
            .map(|v| v.to_str().unwrap().to_string());
        assert_eq!(r.headers.get("apikey").unwrap().to_str().unwrap(), KEY);
        assert!(auth.is_none_or(|a| !a.contains(KEY)));
    }

    e.sign_out().await.unwrap();
    assert!(e.session().await.unwrap().is_none());
    assert_eq!(e.status().phase, SyncPhase::SignedOut);
}

#[tokio::test]
async fn sign_in_errors_are_clear() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .respond_with(ResponseTemplate::new(400).set_body_json(
            json!({"error": "invalid_grant", "error_description": "Invalid login credentials"}),
        ))
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    e.configure(SupabaseConfig {
        url: server.uri(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    let err = e.sign_in("a@b.c", "wrong").await.unwrap_err();
    assert_eq!(err, SereneError::Auth("Invalid login credentials".into()));
}

#[tokio::test]
async fn upload_groups_adds_user_id_and_acks() {
    let server = MockServer::start().await;
    empty_pulls(&server).await;
    Mock::given(method("POST"))
        .and(path_regex("^/rest/v1/.*"))
        .respond_with(ResponseTemplate::new(201))
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    b.store
        .like_track(&SereneId::from_string(data::TRACK_02))
        .await
        .unwrap();
    b.store
        .like_track(&SereneId::from_string(data::TRACK_03))
        .await
        .unwrap();
    b.store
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
    assert_eq!(b.store.outbox_len_now(), 3);

    let report = e.sync_now().await.unwrap();
    assert_eq!(report.uploaded, 3);
    assert_eq!(b.store.outbox_len_now(), 0);
    assert_eq!(e.status().pending_changes, 0);
    assert_eq!(e.status().phase, SyncPhase::UpToDate);

    let posts: Vec<Request> = server
        .received_requests()
        .await
        .unwrap()
        .into_iter()
        .filter(|r| r.method.as_str() == "POST")
        .collect();
    let likes: Vec<&Request> = posts
        .iter()
        .filter(|r| r.url.path() == "/rest/v1/likes")
        .collect();
    assert_eq!(likes.len(), 1, "the two likes go in one bulk request");
    let rows = body_json(likes[0]);
    assert_eq!(rows.as_array().unwrap().len(), 2);
    for row in rows.as_array().unwrap() {
        assert_eq!(row["user_id"], "user-1");
        assert!(row.get("server_updated_at").is_none());
    }
    assert_eq!(
        likes[0]
            .url
            .query_pairs()
            .find(|(k, _)| k == "on_conflict")
            .unwrap()
            .1,
        "user_id,track_id"
    );
    assert_eq!(
        likes[0].headers.get("prefer").unwrap().to_str().unwrap(),
        "resolution=merge-duplicates,return=minimal"
    );
    assert_eq!(
        likes[0]
            .headers
            .get("authorization")
            .unwrap()
            .to_str()
            .unwrap(),
        "Bearer user-token"
    );
    let plays = posts
        .iter()
        .find(|r| r.url.path() == "/rest/v1/play_events")
        .unwrap();
    assert_eq!(
        plays.headers.get("prefer").unwrap().to_str().unwrap(),
        "resolution=ignore-duplicates,return=minimal"
    );
}

#[tokio::test]
async fn rejected_rows_are_isolated() {
    let server = MockServer::start().await;
    empty_pulls(&server).await;
    let bad = data::TRACK_03.to_string();
    Mock::given(method("POST"))
        .and(path("/rest/v1/likes"))
        .respond_with(move |req: &Request| {
            let rows = body_json(req);
            let rows = rows.as_array().unwrap();
            if rows.len() > 1 || rows[0]["track_id"] == bad.as_str() {
                ResponseTemplate::new(400).set_body_json(json!({"message": "bad row"}))
            } else {
                ResponseTemplate::new(201)
            }
        })
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    b.store
        .like_track(&SereneId::from_string(data::TRACK_02))
        .await
        .unwrap();
    b.store
        .like_track(&SereneId::from_string(data::TRACK_03))
        .await
        .unwrap();
    let report = e.sync_now().await.unwrap();
    assert_eq!(report.uploaded, 1);
    let left = b.store.outbox(10).await.unwrap();
    assert_eq!(left.len(), 1);
    assert_eq!(left[0].row_key["track_id"], data::TRACK_03);
    assert_eq!(left[0].attempts, 1);
    assert!(left[0].last_error.as_deref().unwrap().contains("bad row"));
    assert_eq!(e.status().phase, SyncPhase::Error);

    // A poison row (10 attempts) is skipped and kept.
    for _ in 0..9 {
        b.store.fail_outbox(left[0].seq, "x").await.unwrap();
    }
    let before = server.received_requests().await.unwrap().len();
    e.sync_now().await.unwrap();
    let posts_after = server
        .received_requests()
        .await
        .unwrap()
        .iter()
        .skip(before)
        .filter(|r| r.method.as_str() == "POST")
        .count();
    assert_eq!(posts_after, 0);
    assert_eq!(b.store.outbox_len_now(), 1);
}

#[tokio::test]
async fn plaintext_secret_is_never_uploaded() {
    let server = MockServer::start().await;
    empty_pulls(&server).await;
    Mock::given(method("POST"))
        .and(path_regex("^/rest/v1/.*"))
        .respond_with(ResponseTemplate::new(201))
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    b.store
        .set_plugin_setting(data::PLUGIN_DEEZER, "api_key", &json!("hunter2"), true)
        .await
        .unwrap();
    b.store
        .set_plugin_setting(
            data::PLUGIN_DEEZER,
            "other_key",
            &json!({"v": 0, "nonce": "AAAA", "ct": "BBBB"}),
            true,
        )
        .await
        .unwrap();
    e.sync_now().await.unwrap();
    let left = b.store.outbox(10).await.unwrap();
    assert_eq!(left.len(), 1);
    assert_eq!(left[0].last_error.as_deref(), Some("secret not encrypted"));
    for r in server.received_requests().await.unwrap() {
        assert!(!String::from_utf8_lossy(&r.body).contains("hunter2"));
    }
    let uploaded_secret = server
        .received_requests()
        .await
        .unwrap()
        .iter()
        .any(|r| r.url.path() == "/rest/v1/plugin_settings");
    assert!(uploaded_secret, "the encrypted one goes up");
}

#[tokio::test]
async fn pull_uses_cursor_strips_columns_and_applies() {
    let server = MockServer::start().await;
    let row = json!({
        "user_id": "user-1", "track_id": data::TRACK_02, "liked_at": 5,
        "updated_at": now_ms() + 1000, "updated_by": "other-device", "deleted": false,
        "server_updated_at": "2026-12-07T10:00:00.123456+00:00"
    });
    Mock::given(method("GET"))
        .and(path("/rest/v1/likes"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([row])))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path_regex("^/rest/v1/.*"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let mut events = e.events();
    assert!(
        !b.store
            .is_liked(&SereneId::from_string(data::TRACK_02))
            .await
            .unwrap()
    );
    let r = e.sync_now().await.unwrap();
    assert_eq!(r.downloaded, 1);
    assert_eq!(r.tables, vec!["likes".to_string()]);
    assert!(
        b.store
            .is_liked(&SereneId::from_string(data::TRACK_02))
            .await
            .unwrap()
    );
    let stored = b.store.raw_row("likes", data::TRACK_02).unwrap();
    assert!(stored.get("user_id").is_none() && stored.get("server_updated_at").is_none());
    assert_eq!(
        b.store.sync_state("pull.likes").await.unwrap(),
        Some(json!("2026-12-07T10:00:00.123456+00:00"))
    );
    // A RemoteChanges event was sent.
    let mut saw = false;
    while let Ok(Some(ev)) = tokio::time::timeout(Duration::from_millis(100), events.next()).await {
        if matches!(ev, SyncEvent::RemoteChanges { rows: 1, .. }) {
            saw = true;
            break;
        }
    }
    assert!(saw);

    // Second round asks from cursor - 60 s, and the same row is skipped as not newer.
    let r2 = e.sync_now().await.unwrap();
    assert_eq!(r2.downloaded, 0);
    assert_eq!(r2.skipped_older, 1);
    let reqs = server.received_requests().await.unwrap();
    let last_likes = reqs
        .iter()
        .rev()
        .find(|r| r.url.path() == "/rest/v1/likes")
        .unwrap();
    let filter = last_likes
        .url
        .query_pairs()
        .find(|(k, _)| k == "server_updated_at")
        .unwrap()
        .1;
    assert_eq!(filter, "gt.2026-12-07T09:59:00.123456Z");
    let first_likes = reqs
        .iter()
        .find(|r| r.url.path() == "/rest/v1/likes")
        .unwrap();
    assert!(
        first_likes
            .url
            .query_pairs()
            .all(|(k, _)| k != "server_updated_at"),
        "no cursor: pull everything"
    );
    assert!(
        first_likes
            .url
            .query()
            .unwrap()
            .contains("order=server_updated_at.asc")
    );
}

#[tokio::test]
async fn snapshot_upload_and_list() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path_regex(
            "^/storage/v1/object/snapshots/user-1/.*\\.json\\.gz$",
        ))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"Key": "x"})))
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/rest/v1/snapshots"))
        .respond_with(ResponseTemplate::new(201))
        .expect(1)
        .mount(&server)
        .await;
    let recent = json!([{"id": "s1", "kind": "manual", "storage_path": "user-1/s1.json.gz",
        "size_bytes": 123, "device_id": "dev-a", "schema_version": 1,
        "created_at": now_ms() - 1000, "updated_at": 1, "updated_by": "dev-a", "deleted": false}]);
    Mock::given(method("GET"))
        .and(path("/rest/v1/snapshots"))
        .respond_with(ResponseTemplate::new(200).set_body_json(recent))
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let info = e.snapshot_now().await.unwrap();
    assert_eq!(info.kind, "manual");
    assert!(info.size_bytes > 100);

    let reqs = server.received_requests().await.unwrap();
    let up = reqs
        .iter()
        .find(|r| r.url.path().starts_with("/storage/"))
        .unwrap();
    assert_eq!(
        up.headers.get("x-upsert").unwrap().to_str().unwrap(),
        "true"
    );
    assert_eq!(
        up.headers.get("content-type").unwrap().to_str().unwrap(),
        "application/gzip"
    );
    let data = crate::backup::gunzip_backup(&up.body).unwrap();
    assert!(data.tables["tracks"].len() > 3);
    let row = body_json(
        reqs.iter()
            .find(|r| r.url.path() == "/rest/v1/snapshots")
            .unwrap(),
    );
    assert_eq!(row[0]["kind"], "manual");
    assert_eq!(row[0]["schema_version"], 1);
    assert_eq!(row[0]["user_id"], "user-1");
    assert!(
        row[0]["storage_path"]
            .as_str()
            .unwrap()
            .starts_with("user-1/")
    );

    let list = e.snapshots().await.unwrap();
    assert_eq!(list.len(), 1);
    assert_eq!(list[0].id, "s1");
    assert_eq!(list[0].size_bytes, 123);
    assert_eq!(list[0].device_name.as_deref(), Some("Test phone"));
    // The newest is only a second old: no weekly snapshot is due.
    assert!(e.snapshot_if_due().await.unwrap().is_none());
}

#[tokio::test]
async fn backup_export_import_round_trip() {
    let a = bundle(true, "dev-a");
    let ea = engine_for(&a);
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("my-backup.json.gz");
    let info = ea.export_backup(file.to_str().unwrap()).await.unwrap();
    assert_eq!(info.id, "my-backup");
    assert_eq!(info.kind, "export");
    assert!(info.size_bytes > 0);

    let c = bundle(false, "dev-c");
    let ec = engine_for(&c);
    assert_eq!(c.store.row_count("tracks"), 0);
    let report = ec.import_backup(file.to_str().unwrap()).await.unwrap();
    assert!(report.tables.iter().any(|(t, n)| t == "tracks" && *n > 0));
    assert_eq!(c.store.row_count("tracks"), a.store.row_count("tracks"));
    assert_eq!(c.store.row_count("likes"), a.store.row_count("likes"));

    std::fs::write(dir.path().join("junk"), b"not gzip").unwrap();
    assert!(
        ec.import_backup(dir.path().join("junk").to_str().unwrap())
            .await
            .is_err()
    );
}

#[tokio::test]
async fn offline_keeps_outbox_and_shows_offline() {
    let b = bundle(true, "dev-a");
    // Nothing listens on port 1.
    let e = signed_in(&b, "http://127.0.0.1:1").await;
    b.store
        .like_track(&SereneId::from_string(data::TRACK_02))
        .await
        .unwrap();
    let err = e.sync_now().await.unwrap_err();
    assert!(matches!(err, SereneError::Network(_)), "{err:?}");
    assert_eq!(e.status().phase, SyncPhase::Offline);
    assert!(e.status().last_error.is_some());
    assert_eq!(b.store.outbox_len_now(), 1);
}

#[tokio::test]
async fn restore_everything_reinstalls_missing_plugins() {
    let server = MockServer::start().await;
    empty_pulls(&server).await;
    // A device with the sample repo and plugin rows known, but nothing installed.
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let installed = b.sources.installed().await.unwrap();
    for p in &installed {
        b.sources.uninstall(&p.manifest.id).await.unwrap();
    }
    let report = e.restore_everything().await.unwrap();
    assert!(
        report.plugins_failed.is_empty(),
        "{:?}",
        report.plugins_failed
    );
    assert!(report.finished_at > 0);
}

// ---- realtime --------------------------------------------------------------

#[tokio::test]
async fn realtime_joins_and_applies_pushed_rows() {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let (info_tx, info_rx) = tokio::sync::oneshot::channel::<(String, Value)>();
    tokio::spawn(async move {
        let (sock, _) = listener.accept().await.unwrap();
        let uri = Arc::new(parking_lot::Mutex::new(String::new()));
        let uri2 = uri.clone();
        let mut ws = tokio_tungstenite::accept_hdr_async(
            sock,
            move |req: &tokio_tungstenite::tungstenite::handshake::server::Request, resp| {
                *uri2.lock() = req.uri().to_string();
                Ok(resp)
            },
        )
        .await
        .unwrap();
        let join = ws.next().await.unwrap().unwrap().into_text().unwrap();
        let join: Value = serde_json::from_str(join.as_str()).unwrap();
        let _ = info_tx.send((uri.lock().clone(), join));
        let reply = json!({"topic": "realtime:serene", "event": "phx_reply", "ref": "1",
            "payload": {"status": "ok", "response": {}}});
        ws.send(reply.to_string().into()).await.unwrap();
        let row = |table: &str, ty: &str, id: &str| {
            json!({"topic": "realtime:serene", "event": "postgres_changes",
            "payload": {"ids": [1], "data": {"schema": "public", "table": table, "type": ty,
              "record": {"user_id": "user-1", "track_id": id, "liked_at": 9, "updated_at": 4_000_000_000_000i64,
                         "updated_by": "other", "deleted": false, "server_updated_at": "2026-12-07T10:00:00+00:00"}}}})
        };
        ws.send(row("likes", "INSERT", data::TRACK_02).to_string().into())
            .await
            .unwrap();
        // Ignored: unknown table and a DELETE.
        ws.send(row("nope", "INSERT", data::TRACK_09).to_string().into())
            .await
            .unwrap();
        ws.send(row("likes", "DELETE", data::TRACK_05).to_string().into())
            .await
            .unwrap();
        while ws.next().await.is_some() {}
    });

    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &format!("http://127.0.0.1:{port}")).await;
    let e2 = e.clone();
    let task = tokio::spawn(async move { e2.realtime_session().await });
    let (uri, join) = tokio::time::timeout(Duration::from_secs(5), info_rx)
        .await
        .unwrap()
        .unwrap();
    assert!(uri.starts_with("/realtime/v1/websocket?apikey=sb_publishable_testkey"));
    assert!(uri.contains("vsn=1.0.0"));
    assert_eq!(join["topic"], "realtime:serene");
    assert_eq!(join["event"], "phx_join");
    assert_eq!(join["payload"]["access_token"], "user-token");
    assert_eq!(
        join["payload"]["config"]["postgres_changes"][0]["schema"],
        "public"
    );

    let id = SereneId::from_string(data::TRACK_02);
    let mut ok = false;
    for _ in 0..50 {
        if b.store.is_liked(&id).await.unwrap() {
            ok = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    assert!(ok, "pushed like applied");
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert!(
        !b.store
            .is_liked(&SereneId::from_string(data::TRACK_05))
            .await
            .unwrap()
    );
    assert!(
        b.store.raw_row("nope", data::TRACK_09).is_none()
            && !b
                .store
                .is_liked(&SereneId::from_string(data::TRACK_09))
                .await
                .unwrap()
    );
    assert!(
        b.store
            .raw_row("likes", data::TRACK_02)
            .unwrap()
            .get("user_id")
            .is_none()
    );
    assert!(e.status().last_error.is_none());
    task.abort();
}

// --- password reset and email sign-in -----------------------------------------

async fn configured(b: &FakeBundle, url: &str) -> Arc<SupabaseSync> {
    let e = engine_for(b);
    e.configure(SupabaseConfig {
        url: url.into(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    e
}

#[tokio::test]
async fn password_reset_and_sign_in_link_post_the_email() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/recover"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/otp"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
        .expect(1)
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = configured(&b, &server.uri()).await;
    e.send_password_reset("a@b.c").await.unwrap();
    e.send_sign_in_link("a@b.c").await.unwrap();
    let reqs = server.received_requests().await.unwrap();
    let otp = reqs
        .iter()
        .find(|r| r.url.path() == "/auth/v1/otp")
        .unwrap();
    assert_eq!(
        body_json(otp),
        json!({"email": "a@b.c", "create_user": true})
    );
    let rec = reqs
        .iter()
        .find(|r| r.url.path() == "/auth/v1/recover")
        .unwrap();
    assert_eq!(body_json(rec), json!({"email": "a@b.c"}));
    for r in [otp, rec] {
        assert_eq!(r.url.query(), Some("redirect_to=serene%3A%2F%2Fauth"));
    }
}

#[tokio::test]
async fn mail_requests_fail_clearly() {
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    assert_eq!(
        e.send_password_reset("a@b.c").await.unwrap_err(),
        SereneError::SyncNotConfigured
    );
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/otp"))
        .respond_with(ResponseTemplate::new(429).set_body_json(json!({"msg": "slow down"})))
        .mount(&server)
        .await;
    let e = configured(&b, &server.uri()).await;
    let err = e.send_sign_in_link("a@b.c").await.unwrap_err();
    assert!(matches!(err, SereneError::Network(m) if m.contains("too many")));
}

#[tokio::test]
async fn verify_code_stores_the_session() {
    let server = MockServer::start().await;
    let mut resp = token_response("tok-1", "ref-1", 3600);
    resp["user"] = json!({"id": "user-9", "email": "a@b.c"});
    Mock::given(method("POST"))
        .and(path("/auth/v1/verify"))
        .respond_with(ResponseTemplate::new(200).set_body_json(resp))
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = configured(&b, &server.uri()).await;
    let s = e.verify_sign_in_code("a@b.c", " 123456 ").await.unwrap();
    assert_eq!(s.user_id, "user-9");
    assert_eq!(s.email.as_deref(), Some("a@b.c"));
    assert!(!s.is_anonymous);
    assert_eq!(e.session().await.unwrap().unwrap().user_id, "user-9");
    let reqs = server.received_requests().await.unwrap();
    assert_eq!(
        body_json(&reqs[0]),
        json!({"type": "email", "email": "a@b.c", "token": "123456"})
    );
}

#[tokio::test]
async fn wrong_code_is_an_auth_error() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/verify"))
        .respond_with(ResponseTemplate::new(403).set_body_json(
            json!({"error_code": "otp_expired", "msg": "Token has expired or is invalid"}),
        ))
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = configured(&b, &server.uri()).await;
    let err = e.verify_sign_in_code("a@b.c", "000000").await.unwrap_err();
    assert!(matches!(err, SereneError::Auth(_)));
    assert!(e.session().await.unwrap().is_none());
}

#[tokio::test]
async fn deep_link_completes_sign_in() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/auth/v1/user"))
        .respond_with(
            ResponseTemplate::new(200).set_body_json(json!({"id": "user-7", "email": "x@y.z"})),
        )
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = configured(&b, &server.uri()).await;
    let s = e
        .complete_sign_in_link(
            "serene://auth#access_token=aa&refresh_token=rr&expires_in=3600&type=magiclink",
        )
        .await
        .unwrap();
    assert_eq!(s.user_id, "user-7");
    assert_eq!(s.email.as_deref(), Some("x@y.z"));
    let err = e
        .complete_sign_in_link("serene://auth#error=access_denied&error_code=otp_expired")
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::Auth(_)));
}

#[test]
fn engine_is_found_by_its_library() {
    let b = bundle(false, "dev-a");
    let lib: Arc<dyn LibraryStore> = b.store.clone();
    let e = engine_for(&b);
    let found = crate::engine_for_library(&lib).expect("registered");
    assert!(Arc::ptr_eq(&found, &e));
    let other = bundle(false, "dev-b");
    let other_lib: Arc<dyn LibraryStore> = other.store.clone();
    assert!(crate::engine_for_library(&other_lib).is_none());
}

#[tokio::test]
async fn sync_now_and_snapshots_fail_fast_when_not_ready() {
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    let t = std::time::Instant::now();
    assert_eq!(
        e.sync_now().await.unwrap_err(),
        SereneError::SyncNotConfigured
    );
    assert!(e.snapshots().await.unwrap().is_empty());
    // Configured but signed out.
    e.configure(SupabaseConfig {
        url: "http://127.0.0.1:9".into(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    assert!(matches!(
        e.sync_now().await.unwrap_err(),
        SereneError::Auth(_)
    ));
    assert!(e.snapshots().await.unwrap().is_empty());
    assert!(t.elapsed() < Duration::from_secs(2));
}
