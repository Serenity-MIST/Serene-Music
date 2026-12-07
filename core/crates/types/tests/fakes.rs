//! Behaviour tests for every fake, driven through the trait objects.

use futures::StreamExt;
use serde_json::json;
use serene_types::fakes::{self, FakeBundle, data, data::sid};
use serene_types::traits::*;
use serene_types::*;
use std::sync::Arc;
use std::time::Duration;

fn ids(v: &[&str]) -> Vec<SereneId> {
    v.iter().map(|s| sid(s)).collect()
}

// ---------------------------------------------------------------------------
// Services bundle
// ---------------------------------------------------------------------------

#[tokio::test]
async fn services_bundle_is_seeded_and_cloneable() {
    let s = fakes::services();
    let s2 = s.clone();
    assert_eq!(s2.library.liked_count().await.unwrap(), 5);
    assert_eq!(s.library.playlists().await.unwrap().len(), 2);
    assert_eq!(s.runtime.loaded().len(), 5);
    assert_eq!(s.plugin_store.plugins().await.unwrap().len(), 5);
    assert_eq!(
        s.sync_store.outbox_len().await.unwrap(),
        0,
        "seed data is already synced"
    );
    assert_eq!(s.library.device_id().as_str(), data::DEVICE_PHONE);

    let e = fakes::empty_services();
    assert_eq!(e.library.liked_count().await.unwrap(), 0);
    assert!(
        e.library
            .track(&sid(data::TRACK_01))
            .await
            .unwrap()
            .is_none()
    );
    assert_eq!(
        e.runtime.loaded().len(),
        5,
        "plugins still loaded in the empty bundle"
    );
}

fn assert_send_sync<T: Send + Sync>() {}

#[test]
fn fakes_are_send_and_sync() {
    assert_send_sync::<fakes::FakeLibraryStore>();
    assert_send_sync::<fakes::FakePluginRuntime>();
    assert_send_sync::<fakes::FakeSourceManager>();
    assert_send_sync::<fakes::FakeCatalog>();
    assert_send_sync::<fakes::FakeMatcher>();
    assert_send_sync::<fakes::FakeQueueEngine>();
    assert_send_sync::<fakes::FakeDownloads>();
    assert_send_sync::<fakes::FakeLocalFiles>();
    assert_send_sync::<fakes::FakeStats>();
    assert_send_sync::<fakes::FakeMixes>();
    assert_send_sync::<fakes::FakeLyrics>();
    assert_send_sync::<fakes::FakeSyncEngine>();
    assert_send_sync::<fakes::FakeSecrets>();
    assert_send_sync::<Services>();
}

// ---------------------------------------------------------------------------
// LibraryStore
// ---------------------------------------------------------------------------

#[tokio::test]
async fn library_reads_sample_catalog() {
    let lib = fakes::services().library;
    let t = lib.track(&sid(data::TRACK_11)).await.unwrap().unwrap();
    assert_eq!(t.title, "Honey & Smoke");
    assert_eq!(t.artists.len(), 2);
    assert!(t.artists[1].featured);
    let album = lib.album_tracks(&sid(data::ALBUM_NEON)).await.unwrap();
    assert_eq!(
        album
            .iter()
            .map(|t| t.track_number.unwrap())
            .collect::<Vec<_>>(),
        vec![1, 2, 3, 4, 5]
    );
    let top = lib.artist_tracks(&sid(data::ARTIST_NOVA), 3).await.unwrap();
    assert_eq!(top[0].id.as_str(), data::TRACK_01, "most played first");
    assert_eq!(
        lib.find_track_by_isrc("QZNV12500001").await.unwrap().len(),
        1
    );
    assert_eq!(
        lib.find_artist_by_name("  nova LIGHTS ")
            .await
            .unwrap()
            .len(),
        1
    );
    let many = lib
        .tracks(&ids(&[data::TRACK_03, "missing", data::TRACK_01]))
        .await
        .unwrap();
    assert_eq!(
        many.iter().map(|t| t.id.as_str()).collect::<Vec<_>>(),
        vec![data::TRACK_03, data::TRACK_01]
    );
}

#[tokio::test]
async fn likes_write_outbox_and_tombstones() {
    let b = FakeBundle::sample();
    let lib: Arc<dyn LibraryStore> = b.store.clone();
    let sync: Arc<dyn SyncStore> = b.store.clone();
    lib.like_track(&sid(data::TRACK_02)).await.unwrap();
    assert!(lib.is_liked(&sid(data::TRACK_02)).await.unwrap());
    let liked = lib.liked_tracks(Page::default()).await.unwrap();
    assert_eq!(liked[0].track.id.as_str(), data::TRACK_02, "newest first");
    let out = sync.outbox(10).await.unwrap();
    assert_eq!(out.len(), 1);
    assert_eq!(out[0].table_name, "likes");
    assert_eq!(out[0].op, OutboxOp::Upsert);
    assert_eq!(out[0].payload["updated_by"], json!(data::DEVICE_PHONE));

    lib.unlike_track(&sid(data::TRACK_02)).await.unwrap();
    assert!(!lib.is_liked(&sid(data::TRACK_02)).await.unwrap());
    let out = sync.outbox(10).await.unwrap();
    assert_eq!(out[1].op, OutboxOp::Delete);
    assert_eq!(out[1].payload["deleted"], json!(true));
    assert!(
        b.store.raw_row("likes", data::TRACK_02).is_some(),
        "tombstone kept"
    );

    assert!(matches!(
        lib.like_track(&sid("nope")).await,
        Err(SereneError::NotFound(_))
    ));
}

#[tokio::test]
async fn playlists_use_fractional_positions() {
    let lib = fakes::services().library;
    let pl = lib.create_playlist("Gym", None).await.unwrap();
    assert!(lib.create_playlist("  ", None).await.is_err());
    let items = lib
        .add_to_playlist(
            &pl.id,
            &ids(&[data::TRACK_01, data::TRACK_02, data::TRACK_03]),
            InsertAt::End,
        )
        .await
        .unwrap();
    // Insert at the start and after the first.
    lib.add_to_playlist(&pl.id, &ids(&[data::TRACK_04]), InsertAt::Start)
        .await
        .unwrap();
    lib.add_to_playlist(
        &pl.id,
        &ids(&[data::TRACK_05]),
        InsertAt::After(items[0].id.clone()),
    )
    .await
    .unwrap();
    let got = lib.playlist_items(&pl.id).await.unwrap();
    let order: Vec<&str> = got.iter().map(|i| i.track.id.as_str()).collect();
    assert_eq!(
        order,
        vec![
            data::TRACK_04,
            data::TRACK_01,
            data::TRACK_05,
            data::TRACK_02,
            data::TRACK_03
        ]
    );
    assert!(got.windows(2).all(|w| w[0].position < w[1].position));
    // Move the last to the start.
    lib.move_playlist_item(&got[4].id, InsertAt::Start)
        .await
        .unwrap();
    let got = lib.playlist_items(&pl.id).await.unwrap();
    assert_eq!(got[0].track.id.as_str(), data::TRACK_03);
    // Same song twice is allowed.
    lib.add_to_playlist(&pl.id, &ids(&[data::TRACK_03]), InsertAt::End)
        .await
        .unwrap();
    let p = lib.playlist(&pl.id).await.unwrap().unwrap();
    assert_eq!(p.track_count, 6);
    assert!(p.total_duration_ms > 0);
    lib.remove_playlist_items(&[got[0].id.clone()])
        .await
        .unwrap();
    assert_eq!(lib.playlist(&pl.id).await.unwrap().unwrap().track_count, 5);
    lib.delete_playlist(&pl.id).await.unwrap();
    assert!(lib.playlist(&pl.id).await.unwrap().is_none());
}

#[tokio::test]
async fn folders_refuse_cycles_and_release_children_on_delete() {
    let lib = fakes::services().library;
    let a = lib.create_folder("A", None).await.unwrap();
    let b = lib.create_folder("B", Some(&a.id)).await.unwrap();
    assert!(matches!(
        lib.move_folder(&a.id, Some(&b.id), InsertAt::End).await,
        Err(SereneError::InvalidInput(_))
    ));
    lib.move_playlist(&sid(data::PLAYLIST_SUNDAY), Some(&b.id), InsertAt::End)
        .await
        .unwrap();
    lib.delete_folder(&b.id).await.unwrap();
    let p = lib
        .playlist(&sid(data::PLAYLIST_SUNDAY))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        p.folder_id,
        Some(a.id.clone()),
        "playlist moved up to the parent"
    );
    assert_eq!(lib.folders().await.unwrap().len(), 2, "Moods and A");
}

#[tokio::test]
async fn library_view_search_and_recent() {
    let lib = fakes::services().library;
    let view = lib
        .library(LibrarySort::Recent, LibraryFilter::All)
        .await
        .unwrap();
    assert!(matches!(view.pinned[0], LibraryEntry::Liked { count: 5 }));
    assert!(
        matches!(&view.pinned[1], LibraryEntry::Playlist { playlist } if playlist.id.as_str() == data::PLAYLIST_LATE_NIGHT)
    );
    assert!(view.items.iter().any(|e| matches!(
        e,
        LibraryEntry::Folder {
            playlist_count: 2,
            ..
        }
    )));
    assert_eq!(
        view.items
            .iter()
            .filter(|e| matches!(e, LibraryEntry::Album { .. }))
            .count(),
        2
    );
    let albums = lib
        .library(LibrarySort::Alphabetical, LibraryFilter::Albums)
        .await
        .unwrap();
    let names: Vec<String> = albums
        .items
        .iter()
        .map(|e| match e {
            LibraryEntry::Album { album, .. } => album.title.clone(),
            _ => String::new(),
        })
        .collect();
    assert_eq!(names, vec!["Neon Tides", "Velvet Weather"]);

    let r = lib.search("NEON", 10).await.unwrap();
    assert_eq!(r.tracks[0].id.as_str(), data::TRACK_01);
    assert_eq!(r.albums.len(), 1);
    let r = lib.search("quiet", 10).await.unwrap();
    assert_eq!(r.artists.len(), 1);
    assert_eq!(r.tracks.len(), 4);
    assert!(lib.search("late night", 10).await.unwrap().playlists.len() == 1);

    let recent = lib.recently_played(5).await.unwrap();
    assert!(!recent.is_empty() && recent.len() <= 5);
    let keys: std::collections::HashSet<_> = recent
        .iter()
        .map(|r| (r.context_type, r.context_id.clone()))
        .collect();
    assert_eq!(keys.len(), recent.len(), "collapsed by context");
    assert!(
        recent
            .windows(2)
            .all(|w| w[0].last_played_at >= w[1].last_played_at)
    );
}

#[tokio::test]
async fn play_events_private_and_ranges() {
    let lib = fakes::services().library;
    let all = lib.play_events(TimeRange::all(), true).await.unwrap();
    let public = lib.play_events(TimeRange::all(), false).await.unwrap();
    assert_eq!(all.len(), 40);
    assert_eq!(public.len(), 36);
    assert!(
        all.windows(2).all(|w| w[0].started_at <= w[1].started_at),
        "oldest first"
    );
}

#[tokio::test]
async fn merge_moves_likes_and_follows_merged_into() {
    let lib = fakes::services().library;
    let dup = Track {
        id: SereneId::new(),
        title: "Neon Tides (dup)".into(),
        ..data::sample_tracks()[0].clone()
    };
    lib.upsert_track(&dup).await.unwrap();
    lib.like_track(&dup.id).await.unwrap();
    lib.merge_entities(EntityType::Track, &dup.id, &sid(data::TRACK_02))
        .await
        .unwrap();
    assert_eq!(
        lib.track(&dup.id).await.unwrap().unwrap().id.as_str(),
        data::TRACK_02
    );
    assert!(lib.is_liked(&sid(data::TRACK_02)).await.unwrap());
    assert!(!lib.is_liked(&dup.id).await.unwrap());
}

// ---------------------------------------------------------------------------
// SyncStore
// ---------------------------------------------------------------------------

#[tokio::test]
async fn apply_remote_is_last_write_wins() {
    let b = FakeBundle::sample();
    let sync: Arc<dyn SyncStore> = b.store.clone();
    let lib: Arc<dyn LibraryStore> = b.store.clone();
    let newer = json!({"key": "audio.crossfade_seconds", "value": 9, "updated_at": now_ms() + 10_000, "updated_by": "other", "deleted": false, "user_id": "u"});
    let older = json!({"key": "audio.crossfade_seconds", "value": 1, "updated_at": 1, "updated_by": "zzz", "deleted": false});
    assert_eq!(
        sync.apply_remote("settings", &[newer]).await.unwrap(),
        (1, 0)
    );
    assert_eq!(
        sync.apply_remote("settings", &[older]).await.unwrap(),
        (0, 1)
    );
    assert_eq!(
        lib.setting("audio.crossfade_seconds").await.unwrap(),
        Some(json!(9))
    );
    assert_eq!(
        sync.outbox_len().await.unwrap(),
        0,
        "apply_remote never writes the outbox"
    );
    // Tombstone from remote hides the row.
    let del = json!({"track_id": data::TRACK_01, "liked_at": 1, "updated_at": now_ms() + 20_000, "updated_by": "other", "deleted": true});
    sync.apply_remote("likes", &[del]).await.unwrap();
    assert!(!lib.is_liked(&sid(data::TRACK_01)).await.unwrap());
    // Play events: insert if missing.
    let ev = serde_json::to_value(&data::sample_play_events()[0]).unwrap();
    assert_eq!(
        sync.apply_remote("play_events", &[ev]).await.unwrap(),
        (0, 1)
    );
    assert!(sync.apply_remote("nope", &[]).await.is_err());
    assert!(sync.synced_tables().contains(&"playlist_items".to_string()));
}

#[tokio::test]
async fn export_then_import_restores_library() {
    let src: Arc<dyn SyncStore> = FakeBundle::sample().store;
    let backup = src.export_all().await.unwrap();
    assert_eq!(backup.version, 1);
    assert_eq!(
        backup.tables["play_events"].len(),
        36,
        "private plays stay off backups"
    );
    let dst = FakeBundle::empty();
    let report = SyncStore::import_all(&*dst.store, &backup).await.unwrap();
    assert!(report.tables.iter().any(|(t, n)| t == "tracks" && *n == 12));
    let lib: Arc<dyn LibraryStore> = dst.store.clone();
    assert_eq!(lib.liked_count().await.unwrap(), 5);
    assert_eq!(
        lib.playlist_items(&sid(data::PLAYLIST_LATE_NIGHT))
            .await
            .unwrap()
            .len(),
        5
    );
}

#[tokio::test]
async fn outbox_ack_and_fail() {
    let b = FakeBundle::sample();
    let lib: Arc<dyn LibraryStore> = b.store.clone();
    let sync: Arc<dyn SyncStore> = b.store.clone();
    lib.set_setting("a", &json!(1)).await.unwrap();
    lib.set_setting("b", &json!(2)).await.unwrap();
    let out = sync.outbox(10).await.unwrap();
    sync.fail_outbox(out[0].seq, "boom").await.unwrap();
    assert_eq!(sync.outbox(1).await.unwrap()[0].attempts, 1);
    sync.ack_outbox(&[out[0].seq]).await.unwrap();
    assert_eq!(sync.outbox_len().await.unwrap(), 1);
    sync.set_sync_state("k", &json!("v")).await.unwrap();
    assert_eq!(sync.sync_state("k").await.unwrap(), Some(json!("v")));
}

// ---------------------------------------------------------------------------
// PluginStore / DeviceStore
// ---------------------------------------------------------------------------

#[tokio::test]
async fn plugin_store_cache_health_settings() {
    let ps = fakes::services().plugin_store;
    ps.cache_set(data::PLUGIN_DEEZER, "k", &json!({"a": 1}), 60)
        .await
        .unwrap();
    ps.cache_set(data::PLUGIN_DEEZER, "gone", &json!(1), 0)
        .await
        .unwrap();
    assert_eq!(
        ps.cache_get(data::PLUGIN_DEEZER, "k").await.unwrap(),
        Some(json!({"a": 1}))
    );
    assert_eq!(
        ps.cache_get(data::PLUGIN_DEEZER, "gone").await.unwrap(),
        None
    );
    assert_eq!(ps.cache_purge_expired().await.unwrap(), 1);
    for ok in [true, true, false] {
        ps.record_health(&CallOutcome {
            plugin_id: data::PLUGIN_TEST_SOURCE.into(),
            function: PluginFunction::Search,
            ok,
            timed_out: false,
            duration_ms: 100,
            error: if ok { None } else { Some("x".into()) },
            at: now_ms(),
        })
        .await
        .unwrap();
    }
    let h = ps.health(7).await.unwrap();
    assert_eq!(h[0].calls, 3);
    assert_eq!(h[0].failures, 1);
    assert_eq!(h[0].avg_ms, 100);
    ps.set_plugin_setting(data::PLUGIN_TEST_SOURCE, "region", &json!("us"), false)
        .await
        .unwrap();
    assert_eq!(
        ps.plugin_settings(data::PLUGIN_TEST_SOURCE).await.unwrap()["region"],
        (json!("us"), false)
    );
    assert!(
        ps.set_plugin_setting("missing", "k", &json!(1), false)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn device_store_downloads_and_local_files() {
    let ds = fakes::services().device_store;
    let mut rules = ds.download_rules().await.unwrap();
    assert_eq!(rules, DownloadRules::default());
    rules.enabled = true;
    ds.set_download_rules(&rules).await.unwrap();
    assert!(ds.download_rules().await.unwrap().enabled);
    ds.add_mobile_usage("2026-12", 10).await.unwrap();
    ds.add_mobile_usage("2026-12", 5).await.unwrap();
    assert_eq!(ds.mobile_usage("2026-12").await.unwrap(), 15);
    let f = ds.add_local_folder("/music").await.unwrap();
    assert_eq!(f.file_count, 0);
    assert!(ds.remove_local_folder("/nope").await.is_err());
}

// ---------------------------------------------------------------------------
// PluginRuntime
// ---------------------------------------------------------------------------

#[tokio::test]
async fn runtime_honours_provides_and_loading() {
    let rt = fakes::services().runtime;
    let err = rt
        .resolve_stream(
            data::PLUGIN_DEEZER,
            &StreamRequest {
                id: "dz-t0".into(),
                quality: StreamQuality::High,
            },
        )
        .await;
    assert!(matches!(
        err,
        Err(SereneError::Plugin {
            code: PluginErrorCode::Unsupported,
            ..
        })
    ));
    let err = rt
        .search("not.loaded", &ProviderSearchQuery::default())
        .await;
    assert!(matches!(err, Err(SereneError::NotFound(_))));

    let s = rt
        .resolve_stream(
            data::PLUGIN_TEST_SOURCE,
            &StreamRequest {
                id: "src-t0".into(),
                quality: StreamQuality::High,
            },
        )
        .await
        .unwrap()
        .unwrap();
    assert!(s.url.starts_with("https://stream.example.com/"));
    let exp = s.expires_at.unwrap() - now_ms();
    assert!((3_590_000..=3_600_000).contains(&exp), "expires in ~1 h");
    assert!(
        rt.resolve_stream(
            data::PLUGIN_TEST_SOURCE,
            &StreamRequest {
                id: "unknown".into(),
                quality: StreamQuality::Low
            }
        )
        .await
        .unwrap()
        .is_none()
    );

    let q = ProviderSearchQuery {
        text: Some("neon".into()),
        types: vec![ProviderSearchType::Track],
        ..Default::default()
    };
    let r = rt.search(data::PLUGIN_DEEZER, &q).await.unwrap();
    assert_eq!(r.tracks.len(), 5, "all songs of the album Neon Tides match");
    assert_eq!(r.tracks[0].isrc.as_deref(), Some("QZNV12500001"));
    assert!(r.albums.is_empty(), "types honoured");
    let q = ProviderSearchQuery {
        title: Some("Neon Tides".into()),
        artist: Some("Nova".into()),
        types: vec![],
        limit: Some(1),
        ..Default::default()
    };
    assert_eq!(
        rt.search(data::PLUGIN_DEEZER, &q)
            .await
            .unwrap()
            .tracks
            .len(),
        1,
        "limit honoured"
    );
    let q = ProviderSearchQuery {
        text: Some("lanterns".into()),
        types: vec![ProviderSearchType::Track],
        ..Default::default()
    };
    let r = rt.search(data::PLUGIN_TEST_SOURCE, &q).await.unwrap();
    assert_eq!(r.tracks.len(), 2, "original + live version");
    assert!(
        r.tracks.iter().all(|t| t.isrc.is_none()),
        "the source has no ISRCs"
    );

    let l = rt
        .get_lyrics(
            data::PLUGIN_LRCLIB,
            &LyricsQuery {
                title: "Neon Tides".into(),
                artist: "Nova Lights".into(),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert!(l.unwrap().synced.is_some());
    assert!(!rt.recent_logs(data::PLUGIN_LRCLIB, 10).is_empty());

    rt.unload(data::PLUGIN_LRCLIB).await.unwrap();
    assert_eq!(rt.loaded().len(), 4);
    let mut bad = PluginBundle {
        manifest: data::manifest_lrclib(),
        code: "__FAKE_SYNTAX_ERROR__".into(),
        modules: Default::default(),
        settings: Default::default(),
    };
    assert!(matches!(
        rt.load(bad.clone()).await,
        Err(SereneError::Plugin {
            code: PluginErrorCode::Script,
            ..
        })
    ));
    bad.manifest.sdk = 2;
    assert!(matches!(
        rt.load(bad).await,
        Err(SereneError::InvalidInput(_))
    ));
}

#[tokio::test]
async fn runtime_canned_lookups() {
    let rt = fakes::services().runtime;
    let a = rt
        .get_album(data::PLUGIN_DEEZER, "dz-al2")
        .await
        .unwrap()
        .unwrap();
    assert_eq!(a.title, "Velvet Weather");
    assert_eq!(a.tracks.unwrap().len(), 3);
    let ar = rt
        .get_artist(data::PLUGIN_MUSICBRAINZ, "mb-ar0")
        .await
        .unwrap()
        .unwrap();
    assert!(ar.mbid.is_some());
    assert_eq!(ar.similar.unwrap().len(), 2);
    let rel = rt
        .related(
            data::PLUGIN_DEEZER,
            &RelatedQuery {
                seed_type: RelatedSeedType::Track,
                id: "dz-t0".into(),
                title: None,
                artist: None,
                limit: Some(5),
            },
        )
        .await
        .unwrap();
    assert_eq!(rel.tracks.len(), 5);
    assert!(rel.tracks.iter().all(|t| t.id != "dz-t0"));
    let nr = rt
        .new_releases(
            data::PLUGIN_DEEZER,
            &NewReleasesQuery {
                artists: vec![ProviderArtistRef {
                    id: None,
                    name: "Sable & June".into(),
                    mbid: None,
                }],
                since: "2026-01-01".into(),
                limit: None,
            },
        )
        .await
        .unwrap();
    assert_eq!(nr.len(), 1);
    let imp = rt
        .import_playlist(data::PLUGIN_SPOTIFY_IMPORT, data::SAMPLE_IMPORT_URL)
        .await
        .unwrap();
    assert_eq!(imp.tracks.len(), 5);
}

// ---------------------------------------------------------------------------
// SourceManager
// ---------------------------------------------------------------------------

#[tokio::test]
async fn sources_search_all_records_health_and_survives_failures() {
    let b = FakeBundle::sample();
    let sm: Arc<dyn SourceManager> = b.sources.clone();
    b.runtime
        .fail_plugin(data::PLUGIN_MUSICBRAINZ, PluginErrorCode::Timeout);
    let q = ProviderSearchQuery {
        text: Some("velvet".into()),
        types: vec![],
        ..Default::default()
    };
    let res = sm.search_all(&q, None).await.unwrap();
    let names: Vec<&str> = res.iter().map(|(p, _)| p.as_str()).collect();
    assert_eq!(names[0], data::PLUGIN_TEST_SOURCE, "sources first");
    assert!(names.contains(&data::PLUGIN_DEEZER));
    assert!(
        !names.contains(&data::PLUGIN_LRCLIB),
        "only plugins providing search"
    );
    let mb = res
        .iter()
        .find(|(p, _)| p == data::PLUGIN_MUSICBRAINZ)
        .unwrap();
    assert!(mb.1.is_err());
    let dz = res.iter().find(|(p, _)| p == data::PLUGIN_DEEZER).unwrap();
    assert!(!dz.1.as_ref().unwrap().tracks.is_empty());
    let health = sm.health().await.unwrap();
    let mbh = health
        .iter()
        .find(|h| h.plugin_id == data::PLUGIN_MUSICBRAINZ)
        .unwrap();
    assert_eq!((mbh.calls, mbh.failures, mbh.timeouts), (1, 1, 1));
    assert_eq!(health.len(), 5, "every installed plugin listed");

    let only = sm
        .search_all(&q, Some(vec![data::PLUGIN_DEEZER.into()]))
        .await
        .unwrap();
    assert_eq!(only.len(), 1);
    assert_eq!(
        sm.source_order().await.unwrap(),
        vec![data::PLUGIN_TEST_SOURCE.to_string()]
    );
    assert_eq!(
        sm.plugins_providing(PluginFunction::GetLyrics)
            .await
            .unwrap(),
        vec![data::PLUGIN_LRCLIB.to_string()]
    );
    assert_eq!(
        sm.plugins_providing(PluginFunction::NewReleases)
            .await
            .unwrap(),
        vec![
            data::PLUGIN_MUSICBRAINZ.to_string(),
            data::PLUGIN_DEEZER.to_string()
        ]
    );
}

#[tokio::test]
async fn sources_repos_install_update_and_disable() {
    let b = FakeBundle::empty();
    let sm: Arc<dyn SourceManager> = b.sources.clone();
    assert!(matches!(
        sm.add_repo("http://insecure").await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        sm.add_repo("https://unknown.example/repo.json").await,
        Err(SereneError::Network(_))
    ));
    sm.uninstall(data::PLUGIN_DEEZER).await.unwrap();
    assert!(
        !b.runtime
            .loaded()
            .iter()
            .any(|m| m.id == data::PLUGIN_DEEZER)
    );
    let avail = sm.refresh_repos().await.unwrap();
    assert!(
        avail
            .iter()
            .any(|a| a.entry.id == data::PLUGIN_DEEZER && a.installed_version.is_none())
    );
    let p = sm
        .install(data::SAMPLE_REPO_URL, data::PLUGIN_DEEZER)
        .await
        .unwrap();
    assert_eq!(p.manifest.version, "0.1.0");
    assert!(
        b.runtime
            .loaded()
            .iter()
            .any(|m| m.id == data::PLUGIN_DEEZER)
    );

    // Publish 0.2.0 and update.
    let mut idx = data::sample_repo_index();
    idx.plugins
        .iter_mut()
        .find(|e| e.id == data::PLUGIN_DEEZER)
        .unwrap()
        .version = "0.2.0".into();
    b.sources.publish_repo(data::SAMPLE_REPO_URL, idx);
    assert!(
        sm.refresh_repos()
            .await
            .unwrap()
            .iter()
            .any(|a| a.entry.id == data::PLUGIN_DEEZER && a.update_available)
    );
    assert_eq!(
        sm.update(data::PLUGIN_DEEZER)
            .await
            .unwrap()
            .manifest
            .version,
        "0.2.0"
    );
    assert!(sm.update_all().await.unwrap().is_empty());

    b.sources.set_tampered(data::PLUGIN_LRCLIB, true);
    assert!(matches!(
        sm.install(data::SAMPLE_REPO_URL, data::PLUGIN_LRCLIB).await,
        Err(SereneError::HashMismatch(_))
    ));

    sm.set_enabled(data::PLUGIN_DEEZER, false).await.unwrap();
    assert!(
        !sm.plugins_providing(PluginFunction::Search)
            .await
            .unwrap()
            .contains(&data::PLUGIN_DEEZER.to_string())
    );
    assert!(sm.load_all().await.unwrap().is_empty());
}

#[tokio::test]
async fn sources_install_from_real_plugin_dir() {
    let b = FakeBundle::empty();
    let dir = format!(
        "{}/../../../plugin-sdk/plugins/itunes",
        env!("CARGO_MANIFEST_DIR")
    );
    let p = b.services.sources.install_from_dir(&dir).await.unwrap();
    assert_eq!(p.manifest.id, "serene.itunes");
    assert!(p.repo_url.is_none());
    assert!(b.runtime.loaded().iter().any(|m| m.id == "serene.itunes"));
}

#[tokio::test]
async fn sources_settings_encrypt_secrets() {
    let b = FakeBundle::sample();
    let sm = b.services.sources.clone();
    let id = data::PLUGIN_TEST_SOURCE;
    assert_eq!(
        sm.settings(id).await.unwrap()["region"],
        SettingValue::Text("eu".into()),
        "manifest default"
    );
    sm.set_setting(id, "region", SettingValue::Text("us".into()))
        .await
        .unwrap();
    assert!(
        sm.set_setting(id, "region", SettingValue::Text("mars".into()))
            .await
            .is_err(),
        "not an option"
    );
    assert!(
        sm.set_setting(id, "nope", SettingValue::Bool(true))
            .await
            .is_err()
    );
    assert!(matches!(
        sm.set_setting(id, "apiKey", SettingValue::Text("k-123".into()))
            .await,
        Err(SereneError::Locked)
    ));
    b.services.secrets.set_up("correct horse").await.unwrap();
    sm.set_setting(id, "apiKey", SettingValue::Text("k-123".into()))
        .await
        .unwrap();
    assert_eq!(
        sm.settings(id).await.unwrap()["apiKey"],
        SettingValue::Text("••••".into())
    );
    let stored = b.services.plugin_store.plugin_settings(id).await.unwrap();
    assert!(stored["apiKey"].1, "stored as secret");
    assert!(!stored["apiKey"].0.to_string().contains("k-123"));
    let rt_settings = b.runtime.settings_of(id).unwrap();
    assert_eq!(
        rt_settings["apiKey"],
        SettingValue::Text("k-123".into()),
        "runtime gets the decrypted value"
    );
    assert_eq!(rt_settings["region"], SettingValue::Text("us".into()));
}

// ---------------------------------------------------------------------------
// Catalog
// ---------------------------------------------------------------------------

#[tokio::test]
async fn catalog_search_ingests_and_dedupes() {
    let s = fakes::services();
    let r = s.catalog.search("neon tides", &[], 20).await.unwrap();
    // Deezer, MusicBrainz and the source all return "Neon Tides"; one entry.
    let n = r
        .tracks
        .iter()
        .filter(|t| t.id.as_str() == data::TRACK_01)
        .count();
    assert_eq!(n, 1);
    assert!(
        r.tracks.iter().any(|t| t.title == "Neon Tides (Live)"),
        "the live version is its own song"
    );
    assert_eq!(
        r.albums
            .iter()
            .filter(|a| a.id.as_str() == data::ALBUM_NEON)
            .count(),
        1
    );
    let ids: std::collections::HashSet<_> = r.tracks.iter().map(|t| t.id.clone()).collect();
    assert_eq!(ids.len(), r.tracks.len());
    // Hidden songs drop out.
    s.library
        .hide(EntityType::Track, &sid(data::TRACK_01))
        .await
        .unwrap();
    let r = s
        .catalog
        .search("neon tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    assert!(!r.tracks.iter().any(|t| t.id.as_str() == data::TRACK_01));
    let r = s
        .catalog
        .search("chill", &[SearchKind::Playlist], 5)
        .await
        .unwrap();
    assert_eq!(r.playlists.len(), 1);
    let rp = s
        .catalog
        .remote_playlist(&r.playlists[0].plugin_id, &r.playlists[0].provider_ref)
        .await
        .unwrap();
    assert_eq!(rp.tracks.len(), 3, "4 songs minus the hidden one");
}

#[tokio::test]
async fn catalog_ingest_is_idempotent_and_overrides_win() {
    let s = fakes::empty_services();
    let pt = serene_types::fakes::plugins::provider_track(data::PLUGIN_DEEZER, 3, false).unwrap();
    let a = s
        .catalog
        .ingest_track(&ProviderTrackRef {
            plugin_id: data::PLUGIN_DEEZER.into(),
            track: pt.clone(),
        })
        .await
        .unwrap();
    let b = s
        .catalog
        .ingest_track(&ProviderTrackRef {
            plugin_id: data::PLUGIN_DEEZER.into(),
            track: pt,
        })
        .await
        .unwrap();
    assert_eq!(a.id, b.id);
    assert_eq!(a.title, "Midnight Arcade");
    assert!(a.album_id.is_some());
    // Same song from MusicBrainz links by ISRC.
    let mb =
        serene_types::fakes::plugins::provider_track(data::PLUGIN_MUSICBRAINZ, 3, false).unwrap();
    let c = s
        .catalog
        .ingest_track(&ProviderTrackRef {
            plugin_id: data::PLUGIN_MUSICBRAINZ.into(),
            track: mb,
        })
        .await
        .unwrap();
    assert_eq!(c.id, a.id);
    assert!(c.mbid.is_some(), "gap filled by the second provider");

    s.catalog
        .set_override(EntityType::Track, &a.id, "title", json!("My Title"))
        .await
        .unwrap();
    assert_eq!(
        s.catalog.track(&a.id).await.unwrap().unwrap().title,
        "My Title"
    );
    assert!(
        s.catalog
            .set_override(EntityType::Track, &a.id, "no_such_field", json!(1))
            .await
            .is_err()
    );
    s.catalog
        .clear_override(EntityType::Track, &a.id, "title")
        .await
        .unwrap();
    assert_eq!(
        s.catalog.track(&a.id).await.unwrap().unwrap().title,
        "Midnight Arcade"
    );
    let p = s.catalog.provider_priority().await.unwrap();
    assert_eq!(p.default_order[0], data::PLUGIN_MUSICBRAINZ);
}

#[tokio::test]
async fn catalog_pages_related_and_releases() {
    let s = fakes::services();
    let al = s
        .catalog
        .album(&sid(data::ALBUM_SLOW))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(al.tracks.len(), 4);
    let ar = s
        .catalog
        .artist(&sid(data::ARTIST_NOVA))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(ar.top_tracks[0].id.as_str(), data::TRACK_01);
    assert_eq!(ar.similar.len(), 2);
    let rel = s
        .catalog
        .related_tracks(&sid(data::TRACK_01), 5)
        .await
        .unwrap();
    assert_eq!(rel.len(), 5);
    assert!(!rel.iter().any(|t| t.id.as_str() == data::TRACK_01));
    let nr = s
        .catalog
        .new_releases(&ids(&[data::ARTIST_SABLE]), "2026-01-01")
        .await
        .unwrap();
    assert_eq!(nr.len(), 1);
    assert_eq!(nr[0].id.as_str(), data::ALBUM_VELVET);
    assert!(s.catalog.album(&sid("missing")).await.unwrap().is_none());
}

// ---------------------------------------------------------------------------
// Matcher
// ---------------------------------------------------------------------------

#[tokio::test]
async fn matcher_scores_and_resolves() {
    let s = fakes::services();
    let t = s
        .library
        .track(&sid(data::TRACK_01))
        .await
        .unwrap()
        .unwrap();
    let exact =
        serene_types::fakes::plugins::provider_track(data::PLUGIN_TEST_SOURCE, 0, false).unwrap();
    let live =
        serene_types::fakes::plugins::provider_track(data::PLUGIN_TEST_SOURCE, 0, true).unwrap();
    let other =
        serene_types::fakes::plugins::provider_track(data::PLUGIN_TEST_SOURCE, 5, false).unwrap();
    assert!((s.matcher.score(&t, &exact) - 1.0).abs() < 1e-6);
    let sl = s.matcher.score(&t, &live);
    assert!((0.5..0.9).contains(&sl), "live version scores lower: {sl}");
    assert!(s.matcher.score(&t, &other) < 0.5);
    let isrc = serene_types::fakes::plugins::provider_track(data::PLUGIN_DEEZER, 0, false).unwrap();
    assert_eq!(s.matcher.score(&t, &isrc), 1.0);

    let c = s.matcher.candidates(&t).await.unwrap();
    assert_eq!(c[0].source_ref, "src-t0");
    assert!(c.windows(2).all(|w| w[0].score >= w[1].score));
    assert!(c[0].label.contains("(3:42)"));

    let r = s.matcher.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(r.origin, StreamOrigin::Remote);
    assert_eq!(r.source_ref, "src-t0");
    assert!(r.url.starts_with("https://"));
    assert_eq!(
        s.matcher.refresh_if_expiring(&r, 60_000).await.unwrap(),
        r,
        "not expiring: unchanged"
    );
    let mut soon = r.clone();
    soon.expires_at = Some(now_ms() + 1000);
    let fresh = s.matcher.refresh_if_expiring(&soon, 60_000).await.unwrap();
    assert!(fresh.expires_at.unwrap() > now_ms() + 3_000_000);

    // The user's pick wins.
    let live_c = c
        .iter()
        .find(|x| x.source_ref == "src-t0-live")
        .unwrap()
        .clone();
    s.matcher.pick(&live_c).await.unwrap();
    assert_eq!(
        s.matcher
            .resolve(&t, StreamQuality::Low)
            .await
            .unwrap()
            .source_ref,
        "src-t0-live"
    );
    assert!(
        s.matcher
            .candidates(&t)
            .await
            .unwrap()
            .iter()
            .any(|x| x.picked && x.source_ref == "src-t0-live")
    );
    s.matcher.clear_pick(&t.id).await.unwrap();
    assert_eq!(
        s.matcher
            .resolve(&t, StreamQuality::Low)
            .await
            .unwrap()
            .source_ref,
        "src-t0"
    );

    // No source at all: NoStream.
    s.sources
        .set_enabled(data::PLUGIN_TEST_SOURCE, false)
        .await
        .unwrap();
    assert!(matches!(
        s.matcher.resolve(&t, StreamQuality::High).await,
        Err(SereneError::NoStream(_))
    ));
}

#[tokio::test]
async fn matcher_imports_a_playlist() {
    let s = fakes::services();
    let progress = Arc::new(std::sync::Mutex::new(Vec::new()));
    let p2 = progress.clone();
    let report = s
        .matcher
        .import_playlist(
            data::SAMPLE_IMPORT_URL,
            Some(Box::new(move |p: ImportProgress| {
                p2.lock().unwrap().push(p.done)
            })),
        )
        .await
        .unwrap();
    assert_eq!(report.total, 5);
    assert_eq!(report.matched, 4);
    assert_eq!(report.not_found.len(), 1);
    assert_eq!(report.not_found[0].title, "Song That Does Not Exist");
    assert_eq!(*progress.lock().unwrap(), vec![1, 2, 3, 4, 5]);
    let pl = s
        .library
        .playlist(report.playlist_id.as_ref().unwrap())
        .await
        .unwrap()
        .unwrap();
    assert_eq!(pl.name, "Road Trip Mix");
    assert_eq!(pl.track_count, 4);
    assert_eq!(
        pl.import_source_url.as_deref(),
        Some(data::SAMPLE_IMPORT_URL)
    );
    assert!(matches!(
        s.matcher
            .import_playlist("https://example.org/x", None)
            .await,
        Err(SereneError::InvalidInput(_))
    ));
}

// ---------------------------------------------------------------------------
// QueueEngine
// ---------------------------------------------------------------------------

fn queue_of(n: usize) -> (Arc<dyn QueueEngine>, Vec<SereneId>) {
    let q: Arc<dyn QueueEngine> = Arc::new(fakes::FakeQueueEngine::new());
    (q, data::TRACKS.iter().take(n).map(|t| sid(t)).collect())
}

#[test]
fn queue_shuffle_never_repeats_and_keeps_start_first() {
    let (q, tracks) = queue_of(12);
    let st = q.set_queue(tracks.clone(), 3, None, true);
    assert!(st.shuffle && st.shuffle_seed.is_some());
    assert_eq!(st.original_order.len(), 12);
    assert_eq!(
        q.current().unwrap().track_id,
        tracks[3],
        "start song plays first"
    );
    let mut played = vec![q.current().unwrap().track_id];
    while let Some(i) = q.next() {
        played.push(i.track_id);
    }
    assert_eq!(played.len(), 12);
    let set: std::collections::HashSet<_> = played.iter().collect();
    assert_eq!(set.len(), 12, "no repeats before every song played");
    assert!(q.next().is_none(), "repeat off ends");
    assert_eq!(
        q.current().unwrap().track_id,
        played[11],
        "last song stays current"
    );
}

#[test]
fn queue_shuffle_toggle_restores_order() {
    let (q, tracks) = queue_of(8);
    q.set_queue(tracks.clone(), 2, None, false);
    q.set_shuffle(true);
    assert_eq!(q.state().index, 0);
    assert_eq!(q.current().unwrap().track_id, tracks[2]);
    q.set_shuffle(false);
    let st = q.state();
    assert_eq!(
        st.items
            .iter()
            .map(|i| i.track_id.clone())
            .collect::<Vec<_>>(),
        tracks
    );
    assert_eq!(st.index, 2);
    assert!(st.original_order.is_empty() && st.shuffle_seed.is_none());
}

#[test]
fn queue_repeat_one_vs_skip() {
    let (q, tracks) = queue_of(3);
    q.set_queue(tracks.clone(), 0, None, false);
    q.set_repeat(RepeatMode::One);
    assert_eq!(
        q.next().unwrap().track_id,
        tracks[0],
        "automatic advance repeats"
    );
    assert_eq!(q.peek_next().unwrap().track_id, tracks[0]);
    assert_eq!(
        q.skip_next().unwrap().track_id,
        tracks[1],
        "user skip moves on"
    );
    q.set_repeat(RepeatMode::All);
    q.skip_to(2);
    assert_eq!(q.peek_next().unwrap().track_id, tracks[0]);
    assert_eq!(q.next().unwrap().track_id, tracks[0], "repeat all wraps");
    q.set_repeat(RepeatMode::Off);
    q.skip_to(2);
    assert!(q.peek_next().is_none());
}

#[test]
fn queue_previous_restarts_after_three_seconds() {
    let (q, tracks) = queue_of(5);
    q.set_queue(tracks.clone(), 2, None, false);
    q.set_position(5000);
    assert_eq!(
        q.previous(5000).unwrap().track_id,
        tracks[2],
        "restart current"
    );
    assert_eq!(q.state().position_ms, 0);
    assert_eq!(q.previous(3000).unwrap().track_id, tracks[1], "go back");
    assert_eq!(q.previous(0).unwrap().track_id, tracks[0]);
    assert_eq!(
        q.previous(0).unwrap().track_id,
        tracks[0],
        "stays at the start with repeat off"
    );
}

#[test]
fn queue_play_next_and_add_to_queue_order() {
    let (q, tracks) = queue_of(5);
    q.set_queue(
        tracks.clone(),
        0,
        Some(PlayContext {
            context_type: ContextType::Album,
            context_id: Some(data::ALBUM_NEON.into()),
            title: None,
        }),
        false,
    );
    let (x, y, z, w) = (
        sid(data::TRACK_06),
        sid(data::TRACK_07),
        sid(data::TRACK_08),
        sid(data::TRACK_09),
    );
    q.play_next(vec![x.clone()]);
    q.play_next(vec![y.clone()]);
    q.add_to_queue(vec![z.clone()]);
    q.play_next(vec![w.clone()]);
    let up: Vec<SereneId> = q.upcoming(5).into_iter().map(|i| i.track_id).collect();
    assert_eq!(up, vec![x.clone(), y, w, z, tracks[1].clone()]);
    assert!(
        q.upcoming(4)
            .iter()
            .all(|i| matches!(i.origin, QueueOrigin::User | QueueOrigin::PlayNext))
    );
    // User items stay right after the current song when shuffling.
    q.set_shuffle(true);
    let up: Vec<SereneId> = q.upcoming(4).into_iter().map(|i| i.track_id).collect();
    assert_eq!(up[0], x);
    assert_eq!(q.upcoming(100).len(), 8);
    // Radio goes to the very end.
    q.append_radio(vec![sid(data::TRACK_12)]);
    let st = q.state();
    assert_eq!(st.items.last().unwrap().origin, QueueOrigin::Radio);
}

#[test]
fn queue_edit_history_and_restore() {
    let (q, tracks) = queue_of(6);
    q.set_queue(tracks.clone(), 0, None, false);
    q.skip_next();
    q.skip_next();
    assert_eq!(
        q.history(10),
        vec![tracks[1].clone(), tracks[0].clone()],
        "most recent first"
    );
    let uid = q.state().items[4].uid.clone();
    q.move_item(&uid, 0);
    assert_eq!(
        q.current().unwrap().track_id,
        tracks[2],
        "current stays current after a move"
    );
    let cur_uid = q.current().unwrap().uid;
    q.remove(&cur_uid);
    assert_eq!(q.current().unwrap().track_id, tracks[3]);
    q.clear_upcoming();
    assert!(q.upcoming(10).is_empty());
    let saved = q.state();
    let q2 = fakes::FakeQueueEngine::new();
    q2.restore(saved.clone());
    assert_eq!(q2.state(), saved);
    // History caps at 100.
    q.set_repeat(RepeatMode::All);
    q.set_queue(tracks, 0, None, false);
    for _ in 0..150 {
        q.skip_next();
    }
    assert_eq!(q.state().history.len(), 100);
}

// ---------------------------------------------------------------------------
// Downloads / LocalFiles
// ---------------------------------------------------------------------------

#[tokio::test]
async fn downloads_queue_process_and_events() {
    let s = fakes::services();
    let mut events = s.downloads.events();
    let out = s
        .downloads
        .download_album(&sid(data::ALBUM_VELVET), false)
        .await
        .unwrap();
    assert_eq!(out.queued, 3);
    s.downloads.process_queue().await.unwrap();
    let done = s.downloads.list(Some(DownloadStatus::Done)).await.unwrap();
    assert_eq!(done.len(), 3);
    let p = s
        .downloads
        .local_path(&sid(data::TRACK_10))
        .await
        .unwrap()
        .unwrap();
    assert!(p.starts_with("file:///fake/downloads/"));
    let mut seen_done = 0;
    while let Ok(Some(e)) = tokio::time::timeout(Duration::from_millis(200), events.next()).await {
        if matches!(e, DownloadEvent::Done { .. }) {
            seen_done += 1;
        }
    }
    assert_eq!(seen_done, 3);
    // The matcher now plays the download.
    let t = s
        .library
        .track(&sid(data::TRACK_10))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(
        s.matcher
            .resolve(&t, StreamQuality::High)
            .await
            .unwrap()
            .origin,
        StreamOrigin::Downloaded
    );
    let again = s
        .downloads
        .download_tracks(&ids(&[data::TRACK_10]), false)
        .await
        .unwrap();
    assert_eq!(again.already_downloaded, 1);
    let st = s.downloads.storage().await.unwrap();
    assert_eq!(st.files, 3);
    assert!(st.manual_bytes > 0 && st.smart_bytes == 0);
    s.downloads.remove(&sid(data::TRACK_10)).await.unwrap();
    assert!(
        s.downloads
            .local_path(&sid(data::TRACK_10))
            .await
            .unwrap()
            .is_none()
    );
}

#[tokio::test]
async fn downloads_respect_mobile_rules_and_smart_pass() {
    let s = fakes::services();
    s.downloads
        .set_conditions(DeviceConditions {
            network: NetworkKind::Mobile,
            charging: false,
            free_bytes: None,
        })
        .await
        .unwrap();
    let out = s
        .downloads
        .download_tracks(&ids(&[data::TRACK_01]), false)
        .await
        .unwrap();
    assert!(out.needs_mobile_confirmation);
    assert_eq!(out.queued, 0);
    let out = s
        .downloads
        .download_tracks(&ids(&[data::TRACK_01]), true)
        .await
        .unwrap();
    assert_eq!(out.queued, 1);
    s.downloads.process_queue().await.unwrap();
    assert_eq!(
        s.downloads
            .list(Some(DownloadStatus::Done))
            .await
            .unwrap()
            .len(),
        1
    );
    assert!(s.downloads.storage().await.unwrap().mobile_bytes_this_month > 0);

    let mut rules = s.downloads.rules().await.unwrap();
    rules.enabled = true;
    rules.include_liked = true;
    s.downloads.set_rules(rules.clone()).await.unwrap();
    let blocked = s.downloads.run_smart_pass().await.unwrap();
    assert_eq!(blocked.blocked_reason.as_deref(), Some("waiting for Wi-Fi"));
    s.downloads
        .set_conditions(DeviceConditions {
            network: NetworkKind::Wifi,
            charging: true,
            free_bytes: None,
        })
        .await
        .unwrap();
    let rep = s.downloads.run_smart_pass().await.unwrap();
    assert!(rep.wanted >= 5 && rep.queued > 0, "{rep:?}");
    s.downloads.process_queue().await.unwrap();
    assert!(s.downloads.storage().await.unwrap().smart_bytes > 0);
    rules.recent_days = 3;
    assert!(s.downloads.set_rules(rules).await.is_err());
}

#[tokio::test]
async fn local_files_scan_virtual_folder() {
    let b = FakeBundle::sample();
    let lf = b.services.local_files.clone();
    lf.add_folder(data::SAMPLE_LOCAL_FOLDER).await.unwrap();
    let r = lf.scan(None).await.unwrap();
    assert_eq!((r.files_seen, r.added, r.errors.len()), (3, 2, 1));
    let again = lf.scan(Some(data::SAMPLE_LOCAL_FOLDER)).await.unwrap();
    assert_eq!(
        (again.added, again.updated),
        (0, 0),
        "unchanged files skipped"
    );
    let files = b.services.device_store.local_files(None).await.unwrap();
    let tid = files[0].track_id.clone().unwrap();
    let t = b.services.library.track(&tid).await.unwrap().unwrap();
    assert!(t.is_local);
    assert_eq!(
        b.services
            .library
            .provider_links(EntityType::Track, &tid)
            .await
            .unwrap()[0]
            .plugin_id,
        LOCAL_PLUGIN_ID
    );
    assert!(
        lf.local_path(&tid)
            .await
            .unwrap()
            .unwrap()
            .starts_with("file:///storage/")
    );
    assert_eq!(
        b.services
            .matcher
            .resolve(&t, StreamQuality::High)
            .await
            .unwrap()
            .origin,
        StreamOrigin::LocalFile
    );
    b.local_files.remove_virtual_file(&files[0].path);
    assert_eq!(lf.scan(None).await.unwrap().removed, 1);
    assert_eq!(lf.folders().await.unwrap()[0].file_count, 1);
    assert!(lf.scan(Some("/not/added")).await.is_err());
}

// ---------------------------------------------------------------------------
// Stats / Mixes
// ---------------------------------------------------------------------------

#[test]
fn format_duration_examples_from_the_doc() {
    let s = fakes::services().stats;
    assert_eq!(s.format_duration(45 * 60_000).text, "45 min");
    assert_eq!(s.format_duration((3 * 60 + 20) * 60_000).text, "3 h 20 min");
    assert_eq!(s.format_duration((2 * 24 + 4) * 3_600_000).text, "2 d 4 h");
    assert_eq!(
        s.format_duration((18 * 24 + 6) * 3_600_000).text,
        "18 d 6 h"
    );
    assert_eq!(s.format_duration(0).text, "0 min");
    assert_eq!(s.format_duration(59 * 60_000 + 59_999).text, "59 min");
    let d = s.format_duration(12_345_678);
    assert_eq!(d.exact_minutes, 205);
    assert_eq!(d.ms, 12_345_678);
}

#[tokio::test]
async fn stats_from_sample_history() {
    let s = fakes::services();
    let tot = s.stats.totals(StatsPeriod::AllTime).await.unwrap();
    assert_eq!(tot.plays, 36, "private plays never count");
    assert_eq!(tot.per_device.len(), 2);
    assert!(tot.per_device.iter().any(|d| d.device_name == "PC"));
    assert_eq!(
        tot.per_device.iter().map(|d| d.time.ms).sum::<u64>(),
        tot.total.ms
    );
    let top = s.stats.top_tracks(StatsPeriod::AllTime, 3).await.unwrap();
    assert_eq!(top[0].item.id.as_str(), data::TRACK_01);
    assert_eq!(top[0].plays, 6);
    assert_eq!(top[0].rank, 1);
    let artists = s.stats.top_artists(StatsPeriod::AllTime, 3).await.unwrap();
    assert_eq!(artists[0].item.id.as_str(), data::ARTIST_NOVA);
    assert_eq!(
        s.stats
            .top_genres(StatsPeriod::AllTime, 10)
            .await
            .unwrap()
            .len(),
        5
    );
    let custom = s
        .stats
        .totals(StatsPeriod::Custom { from: 0, to: 1 })
        .await
        .unwrap();
    assert_eq!(custom.plays, 0);
    let streaks = s.stats.streaks().await.unwrap();
    assert!(streaks.longest_days >= 1 && streaks.longest_start.is_some());
    let hm = s.stats.heatmap(StatsPeriod::AllTime).await.unwrap();
    assert_eq!((hm.minutes.len(), hm.minutes[0].len()), (7, 24));
    assert!(hm.max_minutes > 0);
    let sum = s.stats.summary(StatsPeriod::AllTime).await.unwrap();
    assert!(sum.top_tracks.len() <= 10);
    let year = chrono::Utc::now()
        .format("%Y")
        .to_string()
        .parse::<i32>()
        .unwrap();
    let recap = s.stats.recap(year).await.unwrap();
    assert_eq!(recap.minutes_per_month.len(), 12);
}

#[tokio::test]
async fn mixes_build_and_cache() {
    let s = fakes::services();
    let daily = s.mixes.daily_mixes(false).await.unwrap();
    assert_eq!(
        daily.len(),
        3,
        "one per genre: electronic, indie folk, soul"
    );
    assert_eq!(daily[0].id, "daily:1");
    assert!(
        daily
            .iter()
            .all(|m| m.tracks.len() <= 50 && !m.tracks.is_empty())
    );
    assert!(daily.iter().all(|m| m.artwork_urls.len() <= 4));
    let again = s.mixes.daily_mixes(false).await.unwrap();
    assert_eq!(
        again[0].generated_at, daily[0].generated_at,
        "cached for the day"
    );
    let rep = s.mixes.on_repeat().await.unwrap();
    assert_eq!(rep.tracks[0].id.as_str(), data::TRACK_01);
    let all = s.mixes.all().await.unwrap();
    assert!(all.iter().any(|m| m.id == "on-repeat"));
    let radio = s
        .mixes
        .radio(
            &RadioSeed::Track(sid(data::TRACK_01)),
            &ids(&[data::TRACK_02]),
            8,
        )
        .await
        .unwrap();
    assert!(!radio.is_empty() && radio.len() <= 8);
    assert!(
        !radio
            .iter()
            .any(|t| t.id.as_str() == data::TRACK_01 || t.id.as_str() == data::TRACK_02)
    );
    s.library
        .hide(EntityType::Artist, &sid(data::ARTIST_QUIET))
        .await
        .unwrap();
    let radio = s
        .mixes
        .radio(&RadioSeed::Artist(sid(data::ARTIST_NOVA)), &[], 20)
        .await
        .unwrap();
    assert!(
        !radio.iter().any(|t| t
            .artists
            .iter()
            .any(|a| a.artist_id.as_str() == data::ARTIST_QUIET)),
        "blocked artist never appears"
    );
    let year = chrono::Utc::now()
        .format("%Y")
        .to_string()
        .parse::<i32>()
        .unwrap();
    assert_eq!(
        s.mixes.top_songs(year).await.unwrap().id,
        format!("top-songs:{year}")
    );
    assert!(
        s.mixes
            .radio(&RadioSeed::Track(sid("missing")), &[], 5)
            .await
            .is_err()
    );
}

// ---------------------------------------------------------------------------
// Lyrics
// ---------------------------------------------------------------------------

#[test]
fn lrc_parsing() {
    let l = fakes::services().lyrics;
    let lines = l.parse_lrc(data::NEON_TIDES_LRC);
    assert_eq!(lines.len(), data::NEON_TIDES_LINES);
    assert!(lines.windows(2).all(|w| w[0].start_ms <= w[1].start_ms));
    assert_eq!(lines[0].start_ms, 12_000);
    assert_eq!(lines[1].start_ms, 17_500);
    assert_eq!(lines[2].start_ms, 23_250);
    assert_eq!(lines[3].text, "", "empty timed line kept");
    let refrain: Vec<u64> = lines
        .iter()
        .filter(|x| x.text == "Neon tides, carry me home")
        .map(|x| x.start_ms)
        .collect();
    assert_eq!(refrain, vec![30_000, 70_000], "two tags on one line");
    assert!(
        !lines.iter().any(|x| x.text.contains("Nova Lights")),
        "metadata skipped"
    );

    let shifted = l.parse_lrc("[offset:+500]\n[00:01.00]a\n[00:00.20]b\n[01:02]c\n[00:03.5]d");
    assert_eq!(
        shifted.iter().map(|x| x.start_ms).collect::<Vec<_>>(),
        vec![0, 500, 3_000, 61_500]
    );
    let neg = l.parse_lrc("[offset:-250]\n[00:01.00]a");
    assert_eq!(neg[0].start_ms, 1_250);

    assert_eq!(l.line_at(&lines, 0), None, "before the first line");
    assert_eq!(l.line_at(&lines, 12_000), Some(0));
    assert_eq!(l.line_at(&lines, 17_499), Some(0));
    assert_eq!(l.line_at(&lines, 31_000), Some(4));
    assert_eq!(l.line_at(&lines, 999_999), Some(lines.len() - 1));
    assert_eq!(l.line_at(&[], 5), None);
}

#[tokio::test]
async fn lyrics_from_providers() {
    let b = FakeBundle::sample();
    let lib = b.services.library.clone();
    let l = b.services.lyrics.clone();
    let t1 = lib.track(&sid(data::TRACK_01)).await.unwrap().unwrap();
    let ly = l.lyrics(&t1).await.unwrap().unwrap();
    assert!(ly.is_synced());
    assert_eq!(ly.plugin_id.as_deref(), Some(data::PLUGIN_LRCLIB));
    let calls = b.runtime.call_count(data::PLUGIN_LRCLIB);
    l.lyrics(&t1).await.unwrap();
    assert_eq!(b.runtime.call_count(data::PLUGIN_LRCLIB), calls, "cached");
    let t2 = lib.track(&sid(data::TRACK_02)).await.unwrap().unwrap();
    let ly = l.lyrics(&t2).await.unwrap().unwrap();
    assert!(!ly.is_synced() && ly.plain.is_some());
    let t5 = lib.track(&sid(data::TRACK_05)).await.unwrap().unwrap();
    assert!(l.lyrics(&t5).await.unwrap().unwrap().instrumental);
    let t8 = lib.track(&sid(data::TRACK_08)).await.unwrap().unwrap();
    assert!(l.lyrics(&t8).await.unwrap().is_none());
}

// ---------------------------------------------------------------------------
// SyncEngine
// ---------------------------------------------------------------------------

fn cfg() -> SupabaseConfig {
    SupabaseConfig {
        url: "https://abc.supabase.co".into(),
        anon_key: "anon".into(),
    }
}

#[tokio::test]
async fn sync_between_two_devices() {
    let phone = FakeBundle::sample();
    let pc = FakeBundle::with_server(
        false,
        DeviceId(data::DEVICE_PC.into()),
        phone.server.clone(),
    );
    let (ps, cs) = (&phone.services, &pc.services);

    assert!(matches!(
        ps.sync.sign_in("a@b.c", "pw").await,
        Err(SereneError::SyncNotConfigured)
    ));
    assert!(
        ps.sync
            .configure(SupabaseConfig {
                url: "http://x".into(),
                anon_key: "k".into()
            })
            .await
            .is_err()
    );
    ps.sync.configure(cfg()).await.unwrap();
    assert_eq!(ps.sync.status().phase, SyncPhase::SignedOut);
    let qr = ps.sync.config_qr_payload().await.unwrap();
    assert_eq!(cs.sync.apply_qr_payload(&qr).await.unwrap(), cfg());

    let mut events = ps.sync.events();
    let sess = ps
        .sync
        .sign_in("me@example.com", "secret-pw")
        .await
        .unwrap();
    assert!(!sess.is_anonymous);
    assert!(matches!(
        cs.sync.sign_in("me@example.com", "wrong").await,
        Err(SereneError::Auth(_))
    ));
    cs.sync
        .sign_in("me@example.com", "secret-pw")
        .await
        .unwrap();
    let got = tokio::time::timeout(Duration::from_millis(200), events.next())
        .await
        .unwrap()
        .unwrap();
    assert!(matches!(got, SyncEvent::SignedIn { .. }));

    // Phone has 12 tracks seeded (already synced, no outbox); make changes.
    ps.library.create_playlist("Shared", None).await.unwrap();
    ps.library
        .set_setting("theme", &json!("dark"))
        .await
        .unwrap();
    ps.sync.notify_local_change();
    let up = ps.sync.sync_now().await.unwrap();
    assert_eq!(up.uploaded, 2);
    assert_eq!(ps.sync_store.outbox_len().await.unwrap(), 0);

    let down = cs.sync.sync_now().await.unwrap();
    assert_eq!(down.downloaded, 2);
    assert_eq!(
        cs.library.setting("theme").await.unwrap(),
        Some(json!("dark"))
    );
    assert!(
        cs.library
            .playlists()
            .await
            .unwrap()
            .iter()
            .any(|p| p.name == "Shared")
    );

    // PC changes the setting; phone gets it; older value is not re-applied.
    cs.library
        .set_setting("theme", &json!("light"))
        .await
        .unwrap();
    cs.sync.sync_now().await.unwrap();
    ps.sync.start().await.unwrap();
    assert_eq!(
        ps.library.setting("theme").await.unwrap(),
        Some(json!("light"))
    );
    assert_eq!(ps.sync.status().phase, SyncPhase::UpToDate);

    phone.server.set_offline(true);
    assert!(matches!(
        ps.sync.sync_now().await,
        Err(SereneError::Network(_))
    ));
    assert_eq!(ps.sync.status().phase, SyncPhase::Offline);
    phone.server.set_offline(false);

    ps.sync.sign_out().await.unwrap();
    assert!(ps.sync.session().await.unwrap().is_none());
    assert!(matches!(
        ps.sync.sync_now().await,
        Err(SereneError::Auth(_))
    ));
}

#[tokio::test]
async fn sync_snapshots_backups_and_restore_everything() {
    let phone = FakeBundle::sample();
    let s = &phone.services;
    s.sync.configure(cfg()).await.unwrap();
    s.sync.sign_in_anonymously().await.unwrap();
    let snap = s.sync.snapshot_now().await.unwrap();
    assert_eq!(snap.kind, "manual");
    assert_eq!(snap.device_name.as_deref(), Some("Phone"));
    assert!(
        s.sync.snapshot_if_due().await.unwrap().is_none(),
        "not due within a week"
    );
    assert_eq!(s.sync.snapshots().await.unwrap().len(), 1);
    s.library.unlike_track(&sid(data::TRACK_01)).await.unwrap();
    // Snapshot rows are older than the unlike, so LWW keeps the unlike.
    s.sync.restore_snapshot(&snap.id).await.unwrap();
    assert!(!s.library.is_liked(&sid(data::TRACK_01)).await.unwrap());

    let path =
        std::env::temp_dir().join(format!("serene-fake-backup-{}.json", uuid::Uuid::new_v4()));
    let path = path.to_string_lossy().to_string();
    let info = s.sync.export_backup(&path).await.unwrap();
    assert!(info.size_bytes > 0);
    let fresh = FakeBundle::empty();
    let rep = fresh.services.sync.import_backup(&path).await.unwrap();
    assert!(rep.tables.iter().any(|(t, n)| t == "tracks" && *n == 12));
    let _ = std::fs::remove_file(&path);

    // New device restores everything from the server.
    s.sync.sync_now().await.unwrap();
    let pc = FakeBundle::with_server(
        false,
        DeviceId(data::DEVICE_PC.into()),
        phone.server.clone(),
    );
    pc.services.sync.configure(cfg()).await.unwrap();
    // Anonymous users can't be shared; use a real account on both.
    s.sync.sign_out().await.unwrap();
    s.sync.sign_in("x@y.z", "pw").await.unwrap();
    s.library
        .set_setting("restored", &json!(true))
        .await
        .unwrap();
    s.sync.sync_now().await.unwrap();
    pc.services.sync.sign_in("x@y.z", "pw").await.unwrap();
    let rep = pc.services.sync.restore_everything().await.unwrap();
    assert!(rep.tables.iter().any(|(t, _)| t == "settings"));
    assert_eq!(rep.plugins_reinstalled, 5);
    assert_eq!(
        pc.services.library.setting("restored").await.unwrap(),
        Some(json!(true))
    );
}

// ---------------------------------------------------------------------------
// Secrets
// ---------------------------------------------------------------------------

#[tokio::test]
async fn secrets_lock_semantics() {
    let s = fakes::services();
    let sec = s.secrets.clone();
    assert!(!sec.is_set_up().await.unwrap());
    assert!(matches!(sec.encrypt("x"), Err(SereneError::Locked)));
    assert!(matches!(
        sec.set_up("short").await,
        Err(SereneError::InvalidInput(_))
    ));
    sec.set_up("correct horse").await.unwrap();
    assert!(sec.is_unlocked());
    assert!(matches!(
        sec.set_up("another one").await,
        Err(SereneError::InvalidInput(_))
    ));
    let blob = sec.encrypt("api-key-1").unwrap();
    assert_eq!(blob.v, 0, "fake scheme");
    assert_eq!(sec.decrypt(&blob).unwrap(), "api-key-1");
    let mut tampered = blob.clone();
    tampered.ct = "AAAA".into();
    assert!(matches!(
        sec.decrypt(&tampered),
        Err(SereneError::Decrypt(_))
    ));

    sec.lock();
    assert!(matches!(sec.decrypt(&blob), Err(SereneError::Locked)));
    assert!(matches!(
        sec.unlock("wrong pass").await,
        Err(SereneError::Decrypt(_))
    ));
    sec.unlock("correct horse").await.unwrap();

    let old: KdfParams =
        serde_json::from_value(s.library.setting("secrets.kdf").await.unwrap().unwrap()).unwrap();
    assert!(matches!(
        sec.change_passphrase("bad", "new passphrase").await,
        Err(SereneError::Decrypt(_))
    ));
    let new = sec
        .change_passphrase("correct horse", "new passphrase")
        .await
        .unwrap();
    assert_ne!(new.salt, old.salt);
    assert!(
        matches!(sec.decrypt(&blob), Err(SereneError::Decrypt(_))),
        "old blob needs re-encrypting"
    );
    let re = sec.reencrypt(&blob, &old, "correct horse").unwrap();
    assert_eq!(sec.decrypt(&re).unwrap(), "api-key-1");
}
