//! Two phones and one account, against a small in-memory Supabase (wiremock):
//! real SQLite stores, real engine. Nothing here touches the internet.

use crate::engine::SupabaseSync;
use crate::*;
use chrono::{DateTime, Utc};
use parking_lot::Mutex;
use serde_json::{Value, json};
use serene_library::SqliteStore;
use serene_types::fakes::{FakeBundle, FakeSyncServer, data};
use serene_types::traits::{LibraryStore, SyncStore};
use std::collections::BTreeMap;
use std::path::Path;
use std::sync::Arc;
use wiremock::{Mock, MockServer, Request, Respond, ResponseTemplate};

const KEY: &str = "sb_publishable_testkey";
pub(crate) const USER: &str = "user-1";

#[derive(Default)]
pub(crate) struct Server {
    /// (table, key) -> row, as the server stores it.
    pub(crate) rows: BTreeMap<(String, String), Value>,
    /// Storage objects: "covers/<user>/<id>.jpg" -> bytes.
    pub(crate) objects: BTreeMap<String, Vec<u8>>,
    pub(crate) clock: i64,
}

#[derive(Clone, Default)]
pub(crate) struct FakeSupabase(pub(crate) Arc<Mutex<Server>>);

pub(crate) fn stamp(n: i64) -> String {
    DateTime::<Utc>::from_timestamp(1_700_000_000 + n, 0)
        .unwrap()
        .to_rfc3339_opts(chrono::SecondsFormat::Micros, true)
}

impl Respond for FakeSupabase {
    fn respond(&self, req: &Request) -> ResponseTemplate {
        let path = req.url.path().to_string();
        let query: BTreeMap<String, String> = req
            .url
            .query_pairs()
            .map(|(k, v)| (k.into_owned(), v.into_owned()))
            .collect();
        let mut s = self.0.lock();
        let m = req.method.as_str();
        if path == "/auth/v1/token" {
            return ResponseTemplate::new(200).set_body_json(json!({
                "access_token": "tok", "refresh_token": "ref", "expires_in": 3600,
                "token_type": "bearer",
                "user": {"id": USER, "email": "me@example.com", "is_anonymous": false}
            }));
        }
        if let Some(rest) = path.strip_prefix("/rest/v1/") {
            let table = rest.to_string();
            if m == "POST" {
                let rows: Vec<Value> = serde_json::from_slice(&req.body).unwrap();
                let cols: Vec<String> = query["on_conflict"].split(',').map(String::from).collect();
                let ignore = req
                    .headers
                    .get("prefer")
                    .map(|v| v.to_str().unwrap_or("").contains("ignore-duplicates"))
                    .unwrap_or(false);
                for mut row in rows {
                    assert_eq!(row["user_id"], USER, "every row carries the user");
                    let key = cols
                        .iter()
                        .map(|c| row[c].to_string())
                        .collect::<Vec<_>>()
                        .join("|");
                    let k = (table.clone(), key);
                    s.clock += 1;
                    row["server_updated_at"] = json!(stamp(s.clock));
                    match s.rows.get(&k).cloned() {
                        Some(_) if ignore => {}
                        Some(old) => {
                            let newer = |r: &Value| {
                                (
                                    r.get("updated_at").and_then(Value::as_i64).unwrap_or(0),
                                    r.get("updated_by")
                                        .and_then(Value::as_str)
                                        .unwrap_or("")
                                        .to_string(),
                                )
                            };
                            if newer(&row) >= newer(&old) {
                                let mut merged = old;
                                for (c, v) in row.as_object().unwrap() {
                                    merged[c] = v.clone();
                                }
                                s.rows.insert(k, merged);
                            }
                        }
                        None => {
                            s.rows.insert(k, row);
                        }
                    }
                }
                return ResponseTemplate::new(201);
            }
            if m == "GET" {
                let after = query
                    .get("server_updated_at")
                    .and_then(|v| v.strip_prefix("gt."))
                    .and_then(|v| DateTime::parse_from_rfc3339(v).ok())
                    .map(|d| d.to_utc());
                let ts = |r: &Value| r["server_updated_at"].as_str().unwrap_or("").to_string();
                let first = (table.clone(), String::new());
                let mut out: Vec<&Value> =
                    s.rows
                        .range(first..)
                        .take_while(|((t, _), _)| *t == table)
                        .map(|(_, r)| r)
                        .filter(|r| {
                            after.is_none_or(|a| {
                                DateTime::parse_from_rfc3339(&ts(r)).unwrap().to_utc() > a
                            })
                        })
                        .filter(|r| {
                            query.iter().all(|(c, v)| match v.strip_prefix("eq.") {
                                Some(v) => r[c.as_str()].as_str() == Some(v),
                                None => match v.strip_prefix("in.(") {
                                    Some(v) => v.trim_end_matches(')').split(',').any(|v| {
                                        r[c.as_str()].as_str() == Some(v.trim_matches('"'))
                                    }),
                                    None => true,
                                },
                            })
                        })
                        .collect();
                // By key they are sorted already.
                match query.get("order").map(String::as_str) {
                    Some("server_updated_at.desc") => {
                        out.sort_by_key(|r| std::cmp::Reverse(ts(r)));
                    }
                    Some(o) if !o.starts_with("server_updated_at") => {}
                    _ => out.sort_by_key(|r| ts(r)),
                }
                let total = out.len();
                let off: usize = query
                    .get("offset")
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(0);
                let lim: usize = query
                    .get("limit")
                    .and_then(|v| v.parse().ok())
                    .unwrap_or(1000);
                let page: Vec<&Value> = out.into_iter().skip(off).take(lim).collect();
                let counted = req
                    .headers
                    .get("prefer")
                    .is_some_and(|v| v.to_str().unwrap_or("").contains("count=exact"));
                if counted {
                    let range = match page.len() {
                        0 => format!("*/{total}"),
                        n => format!("{off}-{}/{total}", off + n - 1),
                    };
                    return ResponseTemplate::new(200)
                        .insert_header("content-range", range.as_str())
                        .set_body_json(page);
                }
                return ResponseTemplate::new(200).set_body_json(page);
            }
        }
        if let Some(obj) = path.strip_prefix("/storage/v1/object/authenticated/") {
            return match s.objects.get(obj) {
                Some(b) => ResponseTemplate::new(200).set_body_bytes(b.clone()),
                None => ResponseTemplate::new(404).set_body_json(json!({"error": "not_found"})),
            };
        }
        if let Some(obj) = path.strip_prefix("/storage/v1/object/") {
            if m == "POST" {
                s.objects.insert(obj.to_string(), req.body.clone());
                return ResponseTemplate::new(200).set_body_json(json!({"Key": obj}));
            }
        }
        ResponseTemplate::new(404)
    }
}

pub(crate) struct Phone {
    pub(crate) store: Arc<SqliteStore>,
    pub(crate) engine: Arc<SupabaseSync>,
    pub(crate) dir: tempfile::TempDir,
}

pub(crate) async fn phone(server: &MockServer, device: &str) -> Phone {
    let store = Arc::new(SqliteStore::open_in_memory().unwrap());
    let fake = FakeBundle::with_server(false, DeviceId(device.into()), FakeSyncServer::new());
    let engine = SupabaseSync::new(
        store.clone(),
        store.clone(),
        store.clone(),
        fake.sources.clone(),
        device.into(),
    );
    engine
        .configure(SupabaseConfig {
            url: server.uri(),
            anon_key: KEY.into(),
        })
        .await
        .unwrap();
    let dir = tempfile::tempdir().unwrap();
    engine.set_data_dir(dir.path().to_path_buf());
    Phone { store, engine, dir }
}

async fn seed_catalog(s: &SqliteStore) {
    for a in data::sample_artists() {
        s.upsert_artist(&a).await.unwrap();
    }
    for a in data::sample_albums() {
        s.upsert_album(&a).await.unwrap();
    }
    for t in data::sample_tracks() {
        s.upsert_track(&t).await.unwrap();
    }
}

fn sid(s: &str) -> SereneId {
    SereneId::from(s)
}

pub(crate) fn cover_bytes() -> Vec<u8> {
    let mut b = vec![0xFF, 0xD8, 0xFF, 0xE0];
    b.extend((0..2000u32).map(|i| (i % 251) as u8));
    b
}

fn cover_file(dir: &Path, id: &str) -> std::path::PathBuf {
    local_cover_path(dir, id)
}

struct Made {
    imported: SereneId,
    web: SereneId,
    folder: SereneId,
}

/// Everything a person makes, before ever signing in.
async fn make_everything(p: &Phone) -> Made {
    let s = &p.store;
    seed_catalog(s).await;
    let folder = s.create_folder("Moods", None).await.unwrap();
    let imported = s
        .create_playlist("From Spotify", Some(&folder.id))
        .await
        .unwrap();
    let items = [data::TRACK_01, data::TRACK_04, data::TRACK_10];
    let ids: Vec<SereneId> = items.iter().map(|t| sid(t)).collect();
    s.add_to_playlist(&imported.id, &ids, InsertAt::End)
        .await
        .unwrap();
    s.set_import_report(
        &imported.id,
        &ImportReport {
            source_url: "https://open.spotify.com/playlist/abc".into(),
            playlist_id: Some(imported.id.clone()),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    let file = cover_file(p.dir.path(), &imported.id.0);
    std::fs::create_dir_all(file.parent().unwrap()).unwrap();
    std::fs::write(&file, cover_bytes()).unwrap();
    s.update_playlist(
        &imported.id,
        &PlaylistPatch {
            cover_url: Some(Some(file.to_string_lossy().into_owned())),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    let web = s.create_playlist("Web cover", None).await.unwrap();
    s.add_to_playlist(&web.id, &[sid(data::TRACK_02)], InsertAt::End)
        .await
        .unwrap();
    s.update_playlist(
        &web.id,
        &PlaylistPatch {
            cover_url: Some(Some("https://example.com/c.jpg".into())),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    s.like_track(&sid(data::TRACK_06)).await.unwrap();
    s.save_album(&sid(data::ALBUM_SLOW)).await.unwrap();
    s.follow_artist(&sid(data::ARTIST_QUIET)).await.unwrap();
    s.pin(EntityType::Playlist, &imported.id.0).await.unwrap();
    s.hide(EntityType::Track, &sid(data::TRACK_12))
        .await
        .unwrap();
    s.set_setting("home.pins", &json!(["a", "b"]))
        .await
        .unwrap();
    s.set_setting("ui.dense", &json!(true)).await.unwrap();
    Made {
        imported: imported.id,
        web: web.id,
        folder: folder.id,
    }
}

async fn assert_has_everything(p: &Phone, m: &Made, label: &str) {
    let s = &p.store;
    let playlists = s.playlists().await.unwrap();
    assert_eq!(playlists.len(), 2, "{label}: playlists");
    let imp = s.playlist(&m.imported).await.unwrap().unwrap();
    assert_eq!(imp.name, "From Spotify", "{label}");
    assert_eq!(imp.folder_id.as_ref(), Some(&m.folder), "{label}");
    assert_eq!(
        imp.import_source_url.as_deref(),
        Some("https://open.spotify.com/playlist/abc"),
        "{label}"
    );
    let items = s.playlist_items(&m.imported).await.unwrap();
    let got: Vec<&str> = items.iter().map(|i| i.track.id.0.as_str()).collect();
    assert_eq!(
        got,
        [data::TRACK_01, data::TRACK_04, data::TRACK_10],
        "{label}: items"
    );
    let web = s.playlist(&m.web).await.unwrap().unwrap();
    assert_eq!(
        web.cover_url.as_deref(),
        Some("https://example.com/c.jpg"),
        "{label}"
    );
    // The cover is a file on THIS phone, with the same bytes.
    let file = cover_file(p.dir.path(), &m.imported.0);
    assert_eq!(
        imp.cover_url.as_deref(),
        Some(file.to_string_lossy().as_ref()),
        "{label}: cover path"
    );
    assert_eq!(
        std::fs::read(&file).unwrap(),
        cover_bytes(),
        "{label}: cover bytes"
    );
    assert!(
        s.is_liked(&sid(data::TRACK_06)).await.unwrap(),
        "{label}: like"
    );
    assert!(
        s.is_album_saved(&sid(data::ALBUM_SLOW)).await.unwrap(),
        "{label}: album"
    );
    assert!(
        s.is_following(&sid(data::ARTIST_QUIET)).await.unwrap(),
        "{label}: follow"
    );
    let pins = s.pins().await.unwrap();
    assert!(
        pins.iter()
            .any(|x| x.entity_type == EntityType::Playlist && x.entity_id == m.imported.0),
        "{label}: pin"
    );
    assert!(
        s.is_track_hidden(&sid(data::TRACK_12)).await.unwrap(),
        "{label}: hidden"
    );
    assert_eq!(
        s.setting("home.pins").await.unwrap(),
        Some(json!(["a", "b"])),
        "{label}"
    );
    assert_eq!(
        s.setting("ui.dense").await.unwrap(),
        Some(json!(true)),
        "{label}"
    );
    assert_eq!(s.folders().await.unwrap().len(), 1, "{label}: folders");
}

async fn started() -> (MockServer, FakeSupabase) {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    Mock::given(wiremock::matchers::any())
        .respond_with(fake.clone())
        .mount(&server)
        .await;
    (server, fake)
}

#[tokio::test]
async fn a_second_phone_gets_everything_the_first_made_before_signing_in() {
    let (server, fake) = started().await;
    let a = phone(&server, "dev-a").await;
    let made = make_everything(&a).await;
    assert!(a.store.outbox_len().await.unwrap() > 0);

    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    a.engine.sync_now().await.unwrap();
    assert_eq!(
        a.store.outbox_len().await.unwrap(),
        0,
        "A has nothing left to send"
    );
    {
        let s = fake.0.lock();
        let cover_key = format!("covers/{USER}/{}.jpg", made.imported.0);
        assert_eq!(s.objects.get(&cover_key), Some(&cover_bytes()));
        let playlists: Vec<&Value> = s
            .rows
            .iter()
            .filter(|((t, _), _)| t == "playlists")
            .map(|(_, r)| r)
            .collect();
        assert_eq!(playlists.len(), 2, "no duplicates on the server");
        let row = playlists
            .iter()
            .find(|r| r["id"] == made.imported.0.as_str())
            .unwrap();
        assert_eq!(row["cover_url"], format!("{USER}/{}.jpg", made.imported.0));
    }

    // Syncing again changes nothing and uploads nothing new.
    let before = fake.0.lock().rows.len();
    a.engine.sync_now().await.unwrap();
    assert_eq!(fake.0.lock().rows.len(), before);

    let b = phone(&server, "dev-b").await;
    assert!(b.store.playlists().await.unwrap().is_empty());
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    b.engine.sync_now().await.unwrap();
    assert_has_everything(&b, &made, "B").await;
    // A still has its own.
    assert_has_everything(&a, &made, "A").await;

    // B syncing back must not rewrite A's data or duplicate anything.
    b.engine.sync_now().await.unwrap();
    a.engine.sync_now().await.unwrap();
    assert_eq!(a.store.playlists().await.unwrap().len(), 2);
    assert_eq!(b.store.outbox_len().await.unwrap(), 0);

    // A later change on A reaches B.
    a.store
        .update_playlist(
            &made.imported,
            &PlaylistPatch {
                name: Some("Renamed".into()),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    a.engine.sync_now().await.unwrap();
    b.engine.sync_now().await.unwrap();
    assert_eq!(
        b.store
            .playlist(&made.imported)
            .await
            .unwrap()
            .unwrap()
            .name,
        "Renamed"
    );
    assert_eq!(
        std::fs::read(cover_file(b.dir.path(), &made.imported.0)).unwrap(),
        cover_bytes()
    );
}

#[tokio::test]
async fn rows_that_never_reached_the_queue_are_still_sent_at_first_sign_in() {
    let (server, fake) = started().await;
    let a = phone(&server, "dev-a").await;
    let made = make_everything(&a).await;
    // Lose the whole queue, as if an older version had dropped it.
    let all: Vec<i64> = a
        .store
        .outbox(10_000)
        .await
        .unwrap()
        .iter()
        .map(|e| e.seq)
        .collect();
    a.store.ack_outbox(&all).await.unwrap();
    assert_eq!(a.store.outbox_len().await.unwrap(), 0);

    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    a.engine.sync_now().await.unwrap();
    assert!(
        fake.0
            .lock()
            .rows
            .keys()
            .any(|(t, _)| t == "playlist_items")
    );

    let b = phone(&server, "dev-b").await;
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    b.engine.sync_now().await.unwrap();
    assert_has_everything(&b, &made, "B").await;
}

#[tokio::test]
async fn a_cover_that_fails_to_upload_stays_queued_and_goes_up_later() {
    let server = MockServer::start().await;
    let fake = FakeSupabase::default();
    // Storage is down at first.
    Mock::given(wiremock::matchers::method("POST"))
        .and(wiremock::matchers::path_regex("^/storage/.*"))
        .respond_with(ResponseTemplate::new(503))
        .up_to_n_times(1)
        .with_priority(1)
        .mount(&server)
        .await;
    Mock::given(wiremock::matchers::any())
        .respond_with(fake.clone())
        .with_priority(5)
        .mount(&server)
        .await;
    let a = phone(&server, "dev-a").await;
    let made = make_everything(&a).await;
    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    assert!(a.engine.sync_now().await.is_err(), "first try hits the 503");
    assert!(fake.0.lock().objects.is_empty());
    a.engine.sync_now().await.unwrap();
    assert_eq!(
        fake.0
            .lock()
            .objects
            .get(&format!("covers/{USER}/{}.jpg", made.imported.0)),
        Some(&cover_bytes())
    );
    let b = phone(&server, "dev-b").await;
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    b.engine.sync_now().await.unwrap();
    assert_has_everything(&b, &made, "B").await;
}

#[tokio::test]
async fn a_painted_cover_goes_across_unchanged_with_no_storage_request() {
    let (server, fake) = started().await;
    let a = phone(&server, "dev-a").await;
    seed_catalog(&a.store).await;
    let p = a.store.create_playlist("Painted", None).await.unwrap();
    a.store
        .update_playlist(
            &p.id,
            &PlaylistPatch {
                cover_url: Some(Some("cover://lantern".into())),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    a.engine.sign_in("me@example.com", "pw").await.unwrap();
    a.engine.sync_now().await.unwrap();
    let b = phone(&server, "dev-b").await;
    b.engine.sign_in("me@example.com", "pw").await.unwrap();
    b.engine.sync_now().await.unwrap();
    b.engine.sync_now().await.unwrap();
    let got = b.store.playlist(&p.id).await.unwrap().unwrap();
    assert_eq!(got.cover_url.as_deref(), Some("cover://lantern"));
    let row_cover = fake
        .0
        .lock()
        .rows
        .iter()
        .find(|((t, _), _)| t == "playlists")
        .map(|(_, r)| r["cover_url"].clone())
        .unwrap();
    assert_eq!(row_cover, "cover://lantern");
    assert!(fake.0.lock().objects.is_empty());
    let storage = server
        .received_requests()
        .await
        .unwrap()
        .iter()
        .filter(|r| r.url.path().starts_with("/storage/"))
        .count();
    assert_eq!(storage, 0, "no storage request at all");
}
