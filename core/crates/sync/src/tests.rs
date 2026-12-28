//! Offline tests: wiremock for the HTTP side, a tiny local websocket server
//! for Realtime, fakes for the stores.

use crate::auth::StoredSession;
use crate::*;
use futures::{SinkExt, StreamExt};
use serde_json::{Value, json};
use serene_types::fakes::{FakeBundle, FakeSyncServer, data};
use std::sync::Arc;
use std::time::Duration;
use wiremock::matchers::{body_partial_json, method, path, path_regex, query_param};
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

fn stored_session(expires_at: i64) -> StoredSession {
    StoredSession {
        access_token: "user-token".into(),
        refresh_token: "refresh-1".into(),
        expires_at,
        user_id: "user-1".into(),
        email: None,
        is_anonymous: true,
    }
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
    e.write_session(Some(&stored_session(now_ms() + 3_600_000)))
        .await
        .unwrap();
    // These tests look at the queued uploads; the first upload of everything
    // has its own tests (tests_devices.rs).
    b.store
        .set_sync_state("full_push.v1.user-1", &json!(1))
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
        .and(query_param("scope", "local")) // never the other devices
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
    let mut stored = e.read_session().await.unwrap().unwrap();
    stored.expires_at = now_ms() + 10_000;
    e.write_session(Some(&stored)).await.unwrap();
    let s2 = e.session().await.unwrap().unwrap();
    assert!(s2.expires_at > now_ms() + 3_000_000);
    let now = e.read_session().await.unwrap().unwrap();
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
async fn signing_out_everywhere_tells_the_server_or_changes_nothing() {
    let server = MockServer::start().await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    // The server can't be told: still signed in.
    assert!(e.sign_out_everywhere().await.is_err());
    assert!(e.session().await.unwrap().is_some());
    for scope in ["global", "local"] {
        Mock::given(method("POST"))
            .and(path("/auth/v1/logout"))
            .and(query_param("scope", scope))
            .respond_with(ResponseTemplate::new(204))
            .expect(1)
            .mount(&server)
            .await;
    }
    e.sign_out_everywhere().await.unwrap();
    assert!(e.session().await.unwrap().is_none());
}

#[tokio::test]
async fn no_signal_is_not_a_sign_out_but_a_refusal_is() {
    let server = MockServer::start().await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let mut stored = e.read_session().await.unwrap().unwrap();
    stored.expires_at = now_ms() - 1;
    e.write_session(Some(&stored)).await.unwrap();
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .respond_with(ResponseTemplate::new(503))
        .up_to_n_times(1)
        .mount(&server)
        .await;
    assert!(e.session().await.unwrap().is_some());
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .respond_with(ResponseTemplate::new(400).set_body_json(json!({"msg": "gone"})))
        .mount(&server)
        .await;
    assert!(matches!(
        e.session().await.unwrap_err(),
        SereneError::Auth(_)
    ));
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
            .contains("order=track_id.asc"),
        "by key: a row that changes meanwhile keeps its place"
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
async fn a_weekly_snapshot_that_fails_waits_before_the_next_try() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/rest/v1/snapshots"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path_regex("^/storage/v1/object/snapshots/.*"))
        .respond_with(ResponseTemplate::new(500))
        .expect(1)
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    assert!(e.snapshot_if_due().await.is_err());
    // The connection comes back again and again: nothing is collected or sent.
    for _ in 0..3 {
        assert!(e.snapshot_if_due().await.unwrap().is_none());
    }
    // Hours later it may try again.
    b.store
        .set_sync_state(
            "weekly_snapshot_tried_at",
            &json!(now_ms() - 7 * 3600 * 1000),
        )
        .await
        .unwrap();
    server.reset().await;
    Mock::given(method("GET"))
        .and(path("/rest/v1/snapshots"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path_regex("^/(storage/v1/object|rest/v1)/snapshots"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
        .mount(&server)
        .await;
    assert!(e.snapshot_if_due().await.unwrap().is_some());
}

#[tokio::test]
async fn the_server_makes_the_weekly_snapshot_and_nothing_is_uploaded() {
    let server = MockServer::start().await;
    let made = json!({
        "id": "w1", "kind": "weekly", "storage_path": "server/w1", "size_bytes": 2048,
        "device_id": "dev-a", "schema_version": 1, "created_at": now_ms(),
        "updated_at": now_ms(), "updated_by": "dev-a", "deleted": false
    });
    Mock::given(method("GET"))
        .and(path("/rest/v1/snapshots"))
        .and(query_param("id", "eq.w1"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([made.clone()])))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path_regex("^/rest/v1/.*"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/rest/v1/rpc/serene_snapshot_if_due"))
        .respond_with(ResponseTemplate::new(200).set_body_json(&made))
        .expect(1)
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let info = e.snapshot_if_due().await.unwrap().unwrap();
    assert_eq!((info.id.as_str(), info.size_bytes), ("w1", 2048));
    let uploads = server.received_requests().await.unwrap();
    assert!(
        !uploads
            .iter()
            .any(|r| r.url.path().starts_with("/storage/"))
    );

    // Restoring reads it back table by table.
    let like = json!({
        "track_id": data::TRACK_02, "liked_at": 5, "updated_at": now_ms() + 1000,
        "updated_by": "other-device", "deleted": false
    });
    Mock::given(method("POST"))
        .and(path("/rest/v1/rpc/serene_snapshot_read"))
        .and(body_partial_json(
            json!({ "p_id": "w1", "p_table": "likes" }),
        ))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([like])))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/rest/v1/rpc/serene_snapshot_read"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!(null)))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
        .mount(&server)
        .await;
    let report = e.restore_snapshot("w1").await.unwrap();
    assert!(report.tables.contains(&("likes".to_string(), 1)));
}

#[tokio::test]
async fn no_weekly_snapshot_when_another_device_was_first() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/rest/v1/snapshots"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!([])))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/rest/v1/rpc/serene_snapshot_if_due"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!(null)))
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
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
    // Signed in before: the restored rows go up in a new upload of everything.
    c.store
        .set_device_setting(crate::SETTING_LAST_USER, &json!("user-1"))
        .await
        .unwrap();
    c.store
        .set_sync_state("full_push.v1.user-1", &json!(1))
        .await
        .unwrap();
    let mut events = ec.events();
    let report = ec.import_backup(file.to_str().unwrap()).await.unwrap();
    let flag = c.store.sync_state("full_push.v1.user-1").await.unwrap();
    assert!(flag.is_none_or(|v| v.is_null()));
    let told = async {
        while let Some(ev) = events.next().await {
            if matches!(ev, SyncEvent::RemoteChanges { .. }) {
                return true;
            }
        }
        false
    };
    let told = tokio::time::timeout(Duration::from_secs(2), told).await;
    assert_eq!(told, Ok(true), "the app is told");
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

// ---- create account (sign-up) ----

async fn signup_engine(server: &MockServer) -> Arc<SupabaseSync> {
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    e.configure(SupabaseConfig {
        url: server.uri(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    e
}

fn signup_mock(response: ResponseTemplate) -> Mock {
    Mock::given(method("POST"))
        .and(path("/auth/v1/signup"))
        .and(query_param("redirect_to", "serene://auth"))
        .respond_with(response)
}

#[tokio::test]
async fn create_account_with_a_session_signs_in() {
    let server = MockServer::start().await;
    let body = json!({"access_token": "tok", "refresh_token": "ref", "expires_in": 3600,
        "user": {"id": "u-9", "email": "me@x.com", "identities": [{"id": "1"}]}});
    signup_mock(ResponseTemplate::new(200).set_body_json(body))
        .expect(1)
        .mount(&server)
        .await;
    let e = signup_engine(&server).await;
    match e.create_account("me@x.com", "hunter22").await.unwrap() {
        SignUpResult::SignedIn(s) => {
            assert_eq!(s.user_id, "u-9");
            assert_eq!(s.email.as_deref(), Some("me@x.com"));
        }
        other => panic!("expected SignedIn, got {other:?}"),
    }
    let sent = &server.received_requests().await.unwrap()[0];
    assert_eq!(body_json(sent)["email"], "me@x.com");
    assert!(e.session().await.unwrap().is_some());
}

#[tokio::test]
async fn create_account_without_a_session_asks_to_confirm_email() {
    let server = MockServer::start().await;
    let body = json!({"id": "u-1", "email": "me@x.com", "identities": [{"id": "1"}]});
    signup_mock(ResponseTemplate::new(200).set_body_json(body))
        .mount(&server)
        .await;
    let e = signup_engine(&server).await;
    assert_eq!(
        e.create_account("me@x.com", "hunter22").await.unwrap(),
        SignUpResult::ConfirmEmailSent
    );
    assert!(e.session().await.unwrap().is_none());
    // The old call says the same thing as an error.
    let err = e.sign_up("me@x.com", "hunter22").await.unwrap_err();
    assert_eq!(
        err,
        SereneError::Auth("Check your email to confirm your account, then sign in.".into())
    );
}

#[tokio::test]
async fn create_account_for_an_existing_email_fails_politely() {
    let server = MockServer::start().await;
    let body = json!({"id": "u-1", "email": "me@x.com", "identities": []});
    signup_mock(ResponseTemplate::new(200).set_body_json(body))
        .mount(&server)
        .await;
    let e = signup_engine(&server).await;
    assert_eq!(
        e.create_account("me@x.com", "hunter22").await.unwrap(),
        SignUpResult::Failed("That email already has an account. Sign in instead.".into())
    );
}

#[tokio::test]
async fn create_account_maps_server_refusals() {
    let cases = [
        (
            422,
            json!({"error_code": "weak_password", "msg": "Password should be at least 8 characters."}),
            "Use a longer password: at least 8 characters.",
        ),
        (
            422,
            json!({"error_code": "user_already_exists", "msg": "User already registered"}),
            "That email already has an account. Sign in instead.",
        ),
        (
            400,
            json!({"error_code": "validation_failed", "msg": "Unable to validate email address: invalid format"}),
            "That email address doesn't look right.",
        ),
        (
            429,
            json!({"error_code": "over_email_send_rate_limit", "msg": "email rate limit exceeded"}),
            "Too many tries. Wait a minute and try again.",
        ),
        (
            422,
            json!({"error_code": "signup_disabled", "msg": "Signups not allowed for this instance"}),
            "New accounts are turned off for this server.",
        ),
    ];
    for (status, body, want) in cases {
        let server = MockServer::start().await;
        signup_mock(ResponseTemplate::new(status).set_body_json(body))
            .mount(&server)
            .await;
        let e = signup_engine(&server).await;
        assert_eq!(
            e.create_account("me@x.com", "pw").await.unwrap(),
            SignUpResult::Failed(want.into())
        );
    }
}

#[tokio::test]
async fn create_account_needs_sync_set_up() {
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    assert_eq!(
        e.create_account("a@b.c", "pw").await.unwrap_err(),
        SereneError::SyncNotConfigured
    );
}

#[tokio::test]
async fn resend_confirmation_posts_the_right_body_and_redirect() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/resend"))
        .and(query_param("redirect_to", "serene://auth"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
        .expect(1)
        .mount(&server)
        .await;
    let e = signup_engine(&server).await;
    e.resend_confirmation("me@x.com").await.unwrap();
    let sent = &server.received_requests().await.unwrap()[0];
    assert_eq!(
        body_json(sent),
        json!({"type": "signup", "email": "me@x.com"})
    );
    assert!(
        sent.url
            .query()
            .unwrap()
            .contains("redirect_to=serene%3A%2F%2Fauth")
    );
}

#[tokio::test]
async fn resend_confirmation_failure_is_friendly() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/resend"))
        .respond_with(
            ResponseTemplate::new(429)
                .set_body_json(json!({"error_code": "over_email_send_rate_limit"})),
        )
        .mount(&server)
        .await;
    let e = signup_engine(&server).await;
    assert_eq!(
        e.resend_confirmation("me@x.com").await.unwrap_err(),
        SereneError::Auth("Too many tries. Wait a minute and try again.".into())
    );
}

#[test]
fn confirmation_links_parse() {
    let ok = "serene://auth#access_token=a1&refresh_token=r1&expires_in=3600&token_type=bearer&type=signup";
    let (a, r, ei, _) = crate::auth::parse_link_tokens(ok).unwrap();
    assert_eq!((a.as_str(), r.as_str(), ei), ("a1", "r1", Some(3600)));
    let rec = "serene://auth#access_token=a2&refresh_token=r2&expires_in=3600&type=recovery";
    assert!(crate::auth::parse_link_tokens(rec).is_ok());
    let bad = "serene://auth#error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired";
    let err = crate::auth::parse_link_tokens(bad).unwrap_err();
    assert!(
        err.to_string()
            .to_lowercase()
            .contains("sign-in link is not valid")
    );
}

/// A renewal the server turned down for good is not asked for again, and a
/// new sign-in works at once.
#[tokio::test]
async fn a_sign_in_that_ended_is_not_tried_for_ever() {
    let server = MockServer::start().await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let mut stored = e.read_session().await.unwrap().unwrap();
    stored.expires_at = now_ms() - 1;
    e.write_session(Some(&stored)).await.unwrap();
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .respond_with(ResponseTemplate::new(400).set_body_json(json!({
            "error_code": "refresh_token_not_found",
            "msg": "Invalid Refresh Token: Refresh Token Not Found"
        })))
        .expect(1)
        .mount(&server)
        .await;
    for _ in 0..3 {
        let err = e.fresh_session().await.unwrap_err();
        assert!(err.to_string().contains("Sign in again"), "{err}");
    }
    let mut new = stored_session(now_ms() - 1);
    new.refresh_token = "refresh-2".into();
    new.expires_at = now_ms() + 3_600_000;
    e.write_session(Some(&new)).await.unwrap();
    assert!(e.fresh_session().await.unwrap().is_some());
}

/// A phone clock that is hours off must not renew the sign-in at every call.
#[test]
fn a_session_lasts_by_this_phones_clock() {
    let s = crate::auth::parse_auth_response(&json!({
        "access_token": "a", "refresh_token": "r", "expires_in": 3600,
        "expires_at": now_ms() / 1000 - 7200, "user": {"id": "u"}
    }))
    .unwrap();
    assert!(!s.needs_refresh());
}

/// The next account gets everything, and not the last one's name and picture.
#[tokio::test]
async fn another_account_starts_without_the_old_name_and_gets_everything() {
    use crate::{PROFILE_AVATAR_KEY, PROFILE_NAME_KEY};
    let server = MockServer::start().await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let dir = temp_avatar("switch");
    e.set_data_dir(dir.clone());
    std::fs::write(dir.join("avatar.png"), b"x").unwrap();
    for (k, v) in [
        (crate::SETTING_LAST_USER, "user-1"),
        (PROFILE_NAME_KEY, "Old Name"),
        (PROFILE_AVATAR_KEY, "avatar.png"),
    ] {
        b.store.set_device_setting(k, &json!(v)).await.unwrap();
    }
    b.store
        .set_sync_state("full_push.v1.user-2", &json!(1))
        .await
        .unwrap();
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({
            "access_token": "a", "refresh_token": "r", "expires_in": 3600,
            "user": {"id": "user-2", "email": "b@x.com"}
        })))
        .mount(&server)
        .await;
    e.sign_in("b@x.com", "pw").await.unwrap();
    let name = b.store.device_setting(PROFILE_NAME_KEY).await.unwrap();
    assert!(name.is_none_or(|v| v.is_null()));
    assert!(!dir.join("avatar.png").exists());
    let flag = b.store.sync_state("full_push.v1.user-2").await.unwrap();
    assert!(flag.is_none_or(|v| v.is_null()), "sent again");
    let _ = std::fs::remove_dir_all(&dir);
}

// ---- profile: display name and picture ----

fn temp_avatar(tag: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("serene-avatar-{tag}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

#[tokio::test]
async fn profile_name_put_and_avatar_upload_use_the_right_requests() {
    let server = MockServer::start().await;
    Mock::given(method("PUT"))
        .and(path("/auth/v1/user"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"id": "user-1"})))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/storage/v1/object/covers/user-1/avatar.jpg"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"Key": "x"})))
        .expect(1)
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    e.push_display_name(Some("Mist")).await.unwrap();
    e.upload_avatar(vec![1, 2, 3], "jpg").await.unwrap();
    let reqs = server.received_requests().await.unwrap();
    let put = &reqs[0];
    assert_eq!(body_json(put), json!({"data": {"display_name": "Mist"}}));
    assert_eq!(
        put.headers.get("authorization").unwrap(),
        "Bearer user-token"
    );
    let up = reqs
        .iter()
        .find(|r| r.url.path().starts_with("/storage/"))
        .unwrap();
    assert_eq!(up.headers.get("x-upsert").unwrap(), "true");
    assert_eq!(
        up.headers.get("authorization").unwrap(),
        "Bearer user-token"
    );
    assert_eq!(up.body, vec![1, 2, 3]);
    // The picture's place is recorded in the metadata too.
    let meta = reqs.iter().rfind(|r| r.method.as_str() == "PUT").unwrap();
    assert_eq!(
        body_json(meta),
        json!({"data": {"avatar": "covers/user-1/avatar.jpg", "avatar_ext": "jpg"}})
    );
}

#[tokio::test]
async fn sign_in_pulls_name_and_picture_into_an_empty_phone() {
    let server = MockServer::start().await;
    let user = json!({"id": "user-1", "email": "me@x.com",
        "user_metadata": {"display_name": "Mist", "avatar": "covers/user-1/avatar.jpg"}});
    Mock::given(method("POST"))
        .and(path("/auth/v1/token"))
        .respond_with(ResponseTemplate::new(200).set_body_json(
            json!({"access_token": "t", "refresh_token": "r", "expires_in": 3600, "user": user}),
        ))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/auth/v1/user"))
        .respond_with(ResponseTemplate::new(200).set_body_json(user))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path(
            "/storage/v1/object/authenticated/covers/user-1/avatar.jpg",
        ))
        .respond_with(ResponseTemplate::new(200).set_body_bytes(vec![9u8, 8, 7]))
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
    e.sign_in("me@x.com", "pw").await.unwrap();
    // The name is already here from the login answer.
    let name = b
        .store
        .device_setting(PROFILE_NAME_KEY)
        .await
        .unwrap()
        .unwrap();
    assert_eq!(name, json!("Mist"));
    let dir = temp_avatar("pull");
    assert!(e.sync_profile(&dir, true).await.unwrap());
    assert_eq!(
        std::fs::read(dir.join("avatar.jpg")).unwrap(),
        vec![9, 8, 7]
    );
}

#[tokio::test]
async fn a_failed_avatar_upload_stays_pending_and_retries() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/auth/v1/user"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"id": "user-1"})))
        .mount(&server)
        .await;
    Mock::given(method("PUT"))
        .and(path("/auth/v1/user"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"id": "user-1"})))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/storage/v1/object/covers/user-1/avatar.jpg"))
        .respond_with(ResponseTemplate::new(500).set_body_string("down"))
        .up_to_n_times(1)
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/storage/v1/object/covers/user-1/avatar.jpg"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"Key": "x"})))
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let dir = temp_avatar("retry");
    std::fs::write(dir.join("avatar.jpg"), [5u8, 5, 5]).unwrap();
    b.store
        .set_device_setting(PROFILE_AVATAR_DIRTY_KEY, &json!(true))
        .await
        .unwrap();
    assert!(e.sync_profile(&dir, false).await.is_err());
    let dirty = b
        .store
        .device_setting(PROFILE_AVATAR_DIRTY_KEY)
        .await
        .unwrap();
    assert_eq!(dirty, Some(json!(true)));
    e.sync_profile(&dir, false).await.unwrap();
    let dirty = b
        .store
        .device_setting(PROFILE_AVATAR_DIRTY_KEY)
        .await
        .unwrap();
    assert_eq!(dirty, Some(json!(false)));
}

#[test]
fn picture_formats_are_told_from_the_first_bytes() {
    use crate::detect_image_ext as d;
    assert_eq!(d(&[0x89, 0x50, 0x4E, 0x47, 0x0D]), Some("png"));
    assert_eq!(d(&[0xFF, 0xD8, 0xFF, 0xE0]), Some("jpg"));
    assert_eq!(d(b"RIFF\x10\0\0\0WEBPVP8 "), Some("webp"));
    assert_eq!(d(b"RIFF\x10\0\0\0WAVEfmt "), None);
    assert_eq!(d(b"GIF89a"), None);
    assert_eq!(d(&[]), None);
}

#[tokio::test]
async fn a_png_is_uploaded_as_png_and_the_old_jpg_object_goes() {
    let server = MockServer::start().await;
    // The account currently holds a jpg.
    Mock::given(method("GET"))
        .and(path("/auth/v1/user"))
        .respond_with(
            ResponseTemplate::new(200).set_body_json(json!({"id": "user-1",
            "user_metadata": {"avatar": "covers/user-1/avatar.jpg", "avatar_ext": "jpg"}})),
        )
        .mount(&server)
        .await;
    Mock::given(method("PUT"))
        .and(path("/auth/v1/user"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"id": "user-1"})))
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/storage/v1/object/covers/user-1/avatar.png"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"Key": "x"})))
        .expect(1)
        .mount(&server)
        .await;
    Mock::given(method("DELETE"))
        .and(path("/storage/v1/object/covers/user-1/avatar.jpg"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
        .expect(1)
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let dir = temp_avatar("png");
    let png = [0x89u8, 0x50, 0x4E, 0x47, 1, 2, 3];
    std::fs::write(dir.join("avatar.png"), png).unwrap();
    b.store
        .set_device_setting(PROFILE_AVATAR_DIRTY_KEY, &json!(true))
        .await
        .unwrap();
    e.sync_profile(&dir, false).await.unwrap();
    let reqs = server.received_requests().await.unwrap();
    let up = reqs
        .iter()
        .find(|r| r.url.path() == "/storage/v1/object/covers/user-1/avatar.png")
        .expect("png uploaded");
    assert_eq!(up.headers.get("content-type").unwrap(), "image/png");
    assert_eq!(up.headers.get("x-upsert").unwrap(), "true");
    let meta = reqs.iter().rfind(|r| r.method.as_str() == "PUT").unwrap();
    assert_eq!(
        body_json(meta),
        json!({"data": {"avatar": "covers/user-1/avatar.png", "avatar_ext": "png"}})
    );
}

#[tokio::test]
async fn a_new_phone_downloads_the_extension_the_account_names() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/auth/v1/user"))
        .respond_with(
            ResponseTemplate::new(200).set_body_json(json!({"id": "user-1",
            "user_metadata": {"avatar_ext": "webp"}})),
        )
        .mount(&server)
        .await;
    let webp = b"RIFF\x10\0\0\0WEBPVP8 ".to_vec();
    Mock::given(method("GET"))
        .and(path(
            "/storage/v1/object/authenticated/covers/user-1/avatar.webp",
        ))
        .respond_with(ResponseTemplate::new(200).set_body_bytes(webp.clone()))
        .expect(1)
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    let dir = temp_avatar("webp");
    // An old picture of another type is replaced, not left beside it.
    std::fs::write(dir.join("avatar.jpg"), [1u8]).unwrap();
    assert!(e.sync_profile(&dir, true).await.unwrap());
    assert_eq!(std::fs::read(dir.join("avatar.webp")).unwrap(), webp);
    assert!(!dir.join("avatar.jpg").exists());
}

// ---- the session file (never in the DB, never backed up) ----

async fn db_session(b: &FakeBundle) -> Option<Value> {
    b.store
        .device_setting(SETTING_SESSION)
        .await
        .unwrap()
        .filter(|v| !v.is_null())
}

fn session_file(dir: &tempfile::TempDir) -> std::path::PathBuf {
    dir.path().join(SESSION_FILE_REL)
}

#[tokio::test]
async fn sign_in_puts_the_session_in_the_file_not_the_db() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/signup"))
        .respond_with(
            ResponseTemplate::new(200).set_body_json(token_response("tok-1", "ref-1", 3600)),
        )
        .mount(&server)
        .await;
    Mock::given(method("POST"))
        .and(path("/auth/v1/logout"))
        .respond_with(ResponseTemplate::new(204))
        .mount(&server)
        .await;
    let b = bundle(false, "dev-a");
    let e = engine_for(&b);
    let dir = tempfile::tempdir().unwrap();
    e.set_data_dir(dir.path().to_path_buf());
    e.configure(SupabaseConfig {
        url: server.uri(),
        anon_key: KEY.into(),
    })
    .await
    .unwrap();
    assert!(e.session().await.unwrap().is_none());
    e.sign_in_anonymously().await.unwrap();

    let on_disk: StoredSession =
        serde_json::from_slice(&std::fs::read(session_file(&dir)).unwrap()).unwrap();
    assert_eq!(on_disk.access_token, "tok-1");
    assert!(db_session(&b).await.is_none());
    assert!(!session_file(&dir).with_extension("json.tmp").exists());
    assert_eq!(e.session().await.unwrap().unwrap().user_id, "user-1");

    // Sign-out deletes the file.
    e.sign_out().await.unwrap();
    assert!(!session_file(&dir).exists());
    assert!(e.session().await.unwrap().is_none());
    assert!(db_session(&b).await.is_none());
}

#[tokio::test]
async fn an_old_db_session_moves_to_the_file_and_leaves_the_db() {
    let b = bundle(false, "dev-a");
    let dir = tempfile::tempdir().unwrap();
    b.store
        .set_device_setting(
            SETTING_SESSION,
            &serde_json::to_value(stored_session(now_ms() + 3_600_000)).unwrap(),
        )
        .await
        .unwrap();
    let e = engine_for(&b);
    e.set_data_dir(dir.path().to_path_buf());
    let s = e.read_session().await.unwrap().unwrap();
    assert_eq!(s.refresh_token, "refresh-1");
    assert!(session_file(&dir).is_file());
    assert!(db_session(&b).await.is_none());
    // Still signed in on the next read, now from the file.
    assert_eq!(e.read_session().await.unwrap().unwrap(), s);

    // A leftover DB value is cleared whenever a session is saved.
    b.store
        .set_device_setting(SETTING_SESSION, &json!({"stale": true}))
        .await
        .unwrap();
    e.write_session(Some(&s)).await.unwrap();
    assert!(db_session(&b).await.is_none());
}

#[tokio::test]
async fn no_file_and_no_db_session_means_signed_out() {
    let b = bundle(false, "dev-a");
    let dir = tempfile::tempdir().unwrap();
    let e = engine_for(&b);
    e.set_data_dir(dir.path().to_path_buf());
    assert!(e.read_session().await.unwrap().is_none());
    assert!(e.session().await.unwrap().is_none());
    assert!(!session_file(&dir).exists());
    // A DB value of JSON null counts as absent.
    b.store
        .set_device_setting(SETTING_SESSION, &Value::Null)
        .await
        .unwrap();
    assert!(e.read_session().await.unwrap().is_none());
}

/// The rule files and the manifest must keep excluding the session folder.
#[test]
fn android_backup_rules_exclude_the_session_folder() {
    let root =
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../app/android/app/src/main");
    let read = |rel: &str| {
        std::fs::read_to_string(root.join(rel))
            .unwrap_or_else(|e| panic!("cannot read {rel}: {e}"))
            .replace(char::is_whitespace, "")
    };
    let folder = std::path::Path::new(SESSION_FILE_REL)
        .parent()
        .unwrap()
        .to_str()
        .unwrap();
    let rule = format!("<excludedomain=\"file\"path=\"{folder}/\"/>");

    let old = read("res/xml/backup_rules.xml");
    assert!(old.contains("<full-backup-content>"), "{old}");
    assert!(old.contains(&rule), "backup_rules.xml must contain {rule}");

    let new = read("res/xml/data_extraction_rules.xml");
    for section in ["cloud-backup", "device-transfer"] {
        let open = format!("<{section}>");
        let close = format!("</{section}>");
        let start = new
            .find(&open)
            .unwrap_or_else(|| panic!("no <{section}> in data_extraction_rules.xml"));
        let end = new[start..].find(&close).expect("section is closed") + start;
        assert!(
            new[start..end].contains(&rule),
            "{section} must contain {rule}"
        );
    }

    let manifest = read("AndroidManifest.xml");
    assert!(manifest.contains("android:fullBackupContent=\"@xml/backup_rules\""));
    assert!(manifest.contains("android:dataExtractionRules=\"@xml/data_extraction_rules\""));
}

// ---- live notes ------------------------------------------------------------

#[tokio::test]
async fn a_live_note_reaches_the_other_device_and_is_never_stored() {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        let (sock, _) = listener.accept().await.unwrap();
        let mut ws = tokio_tungstenite::accept_async(sock).await.unwrap();
        ws.next().await.unwrap().unwrap();
        let row = |from: &str, key: &str| {
            json!({"topic": "realtime:serene", "event": "postgres_changes",
            "payload": {"data": {"schema": "public", "table": "settings", "type": "UPDATE",
              "record": {"user_id": "user-1", "key": key, "value_json": {"kind": "pause"},
                         "updated_at": 4_000_000_000_000i64, "updated_by": from, "deleted": false}}}})
        };
        for (from, key) in [
            ("dev-a", "remote.command.dev-b.dev-a"), // its own, comes back
            ("dev-b", "remote.command.dev-a.dev-b"),
            ("dev-b", "theme"),
        ] {
            ws.send(row(from, key).to_string().into()).await.unwrap();
        }
        while ws.next().await.is_some() {}
    });
    let b = bundle(true, "dev-a");
    let me = b.store.device_id().0;
    assert_eq!(me, "dev-a");
    let e = signed_in(&b, &format!("http://127.0.0.1:{port}")).await;
    let mut notes = e.live_notes();
    let e2 = e.clone();
    let task = tokio::spawn(async move { e2.realtime_session().await });
    let n = tokio::time::timeout(Duration::from_secs(5), notes.next())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(n.name, "command.dev-a.dev-b");
    assert_eq!(n.from.0, "dev-b");
    assert_eq!(n.value["kind"], "pause");
    for _ in 0..50 {
        if b.store.setting("theme").await.unwrap().is_some() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    let kept = b.store.settings().await.unwrap();
    assert!(kept.contains_key("theme"), "real settings still arrive");
    assert!(!kept.keys().any(|k| k.starts_with("remote.")), "{kept:?}");
    task.abort();
}

#[tokio::test]
async fn sent_live_notes_carry_the_user_and_always_get_newer() {
    let server = MockServer::start().await;
    Mock::given(method("POST"))
        .and(path("/rest/v1/settings"))
        .respond_with(ResponseTemplate::new(201))
        .mount(&server)
        .await;
    let b = bundle(true, "dev-a");
    let e = signed_in(&b, &server.uri()).await;
    for _ in 0..3 {
        e.send_live("state.dev-a", json!({"playing": true}))
            .await
            .unwrap();
    }
    let rows: Vec<Value> = server
        .received_requests()
        .await
        .unwrap()
        .iter()
        .filter(|r| r.url.path() == "/rest/v1/settings")
        .map(|r| serde_json::from_slice::<Vec<Value>>(&r.body).unwrap()[0].clone())
        .collect();
    assert_eq!(rows.len(), 3);
    assert_eq!(rows[0]["key"], "remote.state.dev-a");
    assert_eq!(rows[0]["user_id"], "user-1");
    assert_eq!(rows[0]["updated_by"], "dev-a");
    let at: Vec<i64> = rows
        .iter()
        .map(|r| r["updated_at"].as_i64().unwrap())
        .collect();
    assert!(at[0] < at[1] && at[1] < at[2], "{at:?}");
    // Pulled rows of this kind are left out.
    assert!(crate::live::is_live("settings", &rows[0]));
    assert!(!crate::live::is_live("settings", &json!({"key": "theme"})));
    assert!(!crate::live::is_live("likes", &rows[0]));
}
