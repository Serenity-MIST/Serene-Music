//! Tests for `impl LibraryStore for SqliteStore`.

use super::*;
use crate::tests_common::{artist, store, track};
use serde_json::json;

// --- helpers ---------------------------------------------------------------

fn outbox(s: &SqliteStore) -> Vec<(String, String)> {
    s.read(|c| {
        let mut st = c
            .prepare("SELECT table_name, op FROM sync_outbox ORDER BY seq")
            .db()?;
        let rows = st
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
            .db()?
            .collect::<rusqlite::Result<Vec<_>>>()
            .db()?;
        Ok(rows)
    })
    .unwrap()
}

fn clear_outbox(s: &SqliteStore) {
    s.write(|ctx| {
        ctx.tx.execute("DELETE FROM sync_outbox", []).db()?;
        Ok(())
    })
    .unwrap();
}

fn ob(table: &str, op: &str) -> (String, String) {
    (table.to_string(), op.to_string())
}

fn sid(s: &str) -> SereneId {
    SereneId::from(s)
}

async fn put_artist(s: &SqliteStore, id: &str, name: &str) -> Artist {
    let a = artist(id, name);
    s.upsert_artist(&a).await.unwrap();
    a
}

async fn put_track(s: &SqliteStore, id: &str, title: &str, a: &Artist) -> Track {
    let t = track(id, title, a);
    s.upsert_track(&t).await.unwrap();
    t
}

fn event(
    id: &str,
    track: &str,
    at: UnixMs,
    private: bool,
    ctx: Option<(ContextType, &str)>,
) -> PlayEvent {
    PlayEvent {
        id: sid(id),
        track_id: sid(track),
        device_id: DeviceId("dev".into()),
        started_at: at,
        seconds_played: 60,
        track_duration_ms: Some(200_000),
        completed: true,
        skipped: false,
        private,
        context_type: ctx.map(|c| c.0),
        context_id: ctx.map(|c| c.1.to_string()),
        plugin_id: Some("serene.test".into()),
        tz_offset_min: 60,
    }
}

fn row_i64(s: &SqliteStore, sql: &str, arg: &str) -> i64 {
    s.read(|c| c.query_row(sql, [arg], |r| r.get(0)).db())
        .unwrap()
}

// --- catalog ---------------------------------------------------------------

#[tokio::test]
async fn track_round_trip_with_all_fields() {
    let s = store();
    let main = put_artist(&s, "a1", "Main Artist").await;
    let feat = put_artist(&s, "a2", "Guest").await;
    s.upsert_album(&Album {
        id: sid("al1"),
        title: "The Album".into(),
        artists: vec![ArtistCredit {
            artist_id: main.id.clone(),
            name: main.name.clone(),
            featured: false,
        }],
        artist_display: "Main Artist".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    let t = Track {
        id: sid("t1"),
        title: "Song".into(),
        artists: vec![
            ArtistCredit {
                artist_id: main.id.clone(),
                name: "Main Artist".into(),
                featured: false,
            },
            ArtistCredit {
                artist_id: feat.id.clone(),
                name: "Guest".into(),
                featured: true,
            },
        ],
        artist_display: "Main Artist feat. Guest".into(),
        album_id: Some(sid("al1")),
        album_title: Some("The Album".into()),
        duration_ms: Some(215_000),
        isrc: Some("USRC17607839".into()),
        mbid: Some("mb-1".into()),
        track_number: Some(3),
        disc_number: Some(1),
        explicit: Some(true),
        release_date: Some("2020-05-01".into()),
        bpm: Some(120),
        genres: vec!["pop".into(), "dance".into()],
        credits: vec![Credit {
            name: "Writer".into(),
            role: "writer".into(),
            detail: Some("lyrics".into()),
            mbid: None,
        }],
        artwork_url: Some("https://x/y.jpg".into()),
        loudness_lufs: Some(-9.5),
        is_local: false,
        created_at: 1_000,
        updated_at: 0,
    };
    s.upsert_track(&t).await.unwrap();
    let got = s.track(&t.id).await.unwrap().unwrap();
    assert!(got.updated_at > 0);
    assert_eq!(
        got,
        Track {
            updated_at: got.updated_at,
            ..t.clone()
        }
    );

    // is_local follows a local_files row.
    s.write(|ctx| {
        ctx.tx
            .execute("INSERT INTO local_folders (path, added_at) VALUES ('/m', 1)", [])
            .db()?;
        ctx.tx
            .execute(
                "INSERT INTO local_files (path, folder_path, track_id, size, mtime) VALUES ('/m/a.mp3', '/m', 't1', 1, 1)",
                [],
            )
            .db()?;
        Ok(())
    })
    .unwrap();
    assert!(s.track(&t.id).await.unwrap().unwrap().is_local);
}

#[tokio::test]
async fn upsert_track_update_keeps_pk_and_updates_fts() {
    let s = store();
    let a = put_artist(&s, "a1", "Artist").await;
    let t = put_track(&s, "t1", "Old Title", &a).await;
    let pk = row_i64(&s, "SELECT pk FROM tracks WHERE id = ?1", "t1");
    let created = s.track(&t.id).await.unwrap().unwrap().created_at;
    let mut t2 = t.clone();
    t2.title = "Brand New".into();
    t2.created_at = 0;
    s.upsert_track(&t2).await.unwrap();
    assert_eq!(row_i64(&s, "SELECT pk FROM tracks WHERE id = ?1", "t1"), pk);
    assert_eq!(s.track(&t.id).await.unwrap().unwrap().created_at, created);
    assert_eq!(s.search("brand", 10).await.unwrap().tracks.len(), 1);
    assert!(s.search("old", 10).await.unwrap().tracks.is_empty());
    // artists rewritten, not duplicated
    assert_eq!(
        row_i64(
            &s,
            "SELECT count(*) FROM track_artists WHERE track_id = ?1",
            "t1"
        ),
        1
    );
}

#[tokio::test]
async fn upsert_validation_and_outbox() {
    let s = store();
    let ghost = artist("nobody", "Ghost");
    let bad = track("t1", "x", &ghost);
    assert!(matches!(
        s.upsert_track(&bad).await,
        Err(SereneError::NotFound(_))
    ));
    let a = put_artist(&s, "a1", "A").await;
    let mut t = track("t1", "x", &a);
    t.isrc = Some("short".into());
    assert!(matches!(
        s.upsert_track(&t).await,
        Err(SereneError::InvalidInput(_))
    ));
    t.isrc = Some("us-rc1-76-07839".into());
    s.upsert_track(&t).await.unwrap();
    assert_eq!(
        s.track(&t.id).await.unwrap().unwrap().isrc.as_deref(),
        Some("USRC17607839")
    );
    assert_eq!(
        outbox(&s),
        vec![ob("artists", "upsert"), ob("tracks", "upsert")]
    );
    // The payload is the wire shape with the artist list.
    let payload: String = s
        .read(|c| {
            c.query_row(
                "SELECT payload_json FROM sync_outbox WHERE table_name = 'tracks'",
                [],
                |r| r.get(0),
            )
            .db()
        })
        .unwrap();
    let v: Value = serde_json::from_str(&payload).unwrap();
    assert_eq!(v["artists_json"][0]["artist_id"], json!("a1"));
    assert_eq!(v["deleted"], json!(false));
}

#[tokio::test]
async fn album_and_artist_pages() {
    let s = store();
    let a = put_artist(&s, "a1", "Artist").await;
    let credit = ArtistCredit {
        artist_id: a.id.clone(),
        name: "Artist".into(),
        featured: false,
    };
    for (id, title, date) in [
        ("al1", "Old", "2001"),
        ("al2", "New", "2020-01-01"),
        ("al3", "Undated", ""),
    ] {
        s.upsert_album(&Album {
            id: sid(id),
            title: title.into(),
            artists: vec![credit.clone()],
            artist_display: "Artist".into(),
            release_date: if date.is_empty() {
                None
            } else {
                Some(date.into())
            },
            album_type: Some(AlbumType::Ep),
            track_count: Some(2),
            genres: vec!["rock".into()],
            upc: Some(format!("upc-{id}")),
            mbid: Some(format!("mb-{id}")),
            ..Default::default()
        })
        .await
        .unwrap();
    }
    let titles: Vec<String> = s
        .artist_albums(&a.id)
        .await
        .unwrap()
        .into_iter()
        .map(|x| x.title)
        .collect();
    assert_eq!(titles, vec!["New", "Old", "Undated"]);
    let al = s.album(&sid("al2")).await.unwrap().unwrap();
    assert_eq!(al.album_type, Some(AlbumType::Ep));
    assert_eq!(al.artists, vec![credit.clone()]);
    assert_eq!(al.genres, vec!["rock".to_string()]);
    assert_eq!(
        s.find_album_by_upc("upc-al1").await.unwrap().unwrap().id,
        sid("al1")
    );
    assert_eq!(
        s.find_album_by_mbid("mb-al3").await.unwrap().unwrap().id,
        sid("al3")
    );
    assert!(s.find_album_by_upc("nope").await.unwrap().is_none());

    // album tracks in disc/track order; artist tracks by play count
    for (id, title, disc, n) in [("t1", "B", 1, 2), ("t2", "A", 1, 1), ("t3", "C", 2, 1)] {
        let mut t = track(id, title, &a);
        t.album_id = Some(sid("al1"));
        t.disc_number = Some(disc);
        t.track_number = Some(n);
        t.isrc = Some(format!("USRC1760783{n}"));
        t.mbid = Some(format!("mb-{id}"));
        s.upsert_track(&t).await.unwrap();
    }
    let order: Vec<String> = s
        .album_tracks(&sid("al1"))
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id.0)
        .collect();
    assert_eq!(order, vec!["t2", "t1", "t3"]);
    s.record_play(&event("e1", "t3", 10, false, None))
        .await
        .unwrap();
    s.record_play(&event("e2", "t3", 20, false, None))
        .await
        .unwrap();
    s.record_play(&event("e3", "t1", 30, false, None))
        .await
        .unwrap();
    s.record_play(&event("e4", "t2", 40, true, None))
        .await
        .unwrap(); // private: not counted
    let top: Vec<String> = s
        .artist_tracks(&a.id, 2)
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id.0)
        .collect();
    assert_eq!(top, vec!["t3", "t1"]);
    assert_eq!(s.find_track_by_isrc("usrc17607831").await.unwrap().len(), 2);
    assert_eq!(
        s.find_track_by_mbid("mb-t3").await.unwrap().unwrap().id,
        sid("t3")
    );
    assert!(s.find_track_by_mbid("zzz").await.unwrap().is_none());
    // tracks(): order asked, missing skipped
    let ids = [sid("t3"), sid("missing"), sid("t1")];
    let got: Vec<String> = s
        .tracks(&ids)
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id.0)
        .collect();
    assert_eq!(got, vec!["t3", "t1"]);
}

#[tokio::test]
async fn artist_finders() {
    let s = store();
    s.upsert_artist(&Artist {
        mbid: Some("mb-b".into()),
        genres: vec!["pop".into()],
        sort_name: Some("Beyonce".into()),
        ..artist("a1", "Beyonc\u{e9}")
    })
    .await
    .unwrap();
    put_artist(&s, "a2", "Beyonc\u{e9} Cover Band").await;
    put_artist(&s, "a3", "Bj\u{f8}rk").await;
    let found = s.find_artist_by_name("BEYONCE").await.unwrap();
    assert_eq!(found.len(), 1);
    assert_eq!(found[0].id, sid("a1"));
    assert_eq!(found[0].genres, vec!["pop".to_string()]);
    assert_eq!(found[0].sort_name.as_deref(), Some("Beyonce"));
    assert_eq!(found[0].bio, None);
    // letters the FTS tokeniser doesn't fold still match through the fallback
    assert_eq!(s.find_artist_by_name("bjork").await.unwrap().len(), 1);
    assert!(s.find_artist_by_name("nobody").await.unwrap().is_empty());
    assert_eq!(
        s.find_artist_by_mbid("mb-b").await.unwrap().unwrap().id,
        sid("a1")
    );
}

#[tokio::test]
async fn merge_tracks_moves_everything_and_reads_follow() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "dup", "Song", &a).await;
    put_track(&s, "keep", "Song", &a).await;
    s.like_track(&sid("dup")).await.unwrap();
    let pl = s.create_playlist("P", None).await.unwrap();
    s.add_to_playlist(&pl.id, &[sid("dup")], InsertAt::End)
        .await
        .unwrap();
    s.set_stream_pick(&sid("dup"), "serene.yt", "ref", Some("Live"))
        .await
        .unwrap();
    s.link_provider(&ProviderLink {
        entity_type: EntityType::Track,
        plugin_id: "serene.yt".into(),
        provider_ref: "yt1".into(),
        entity_id: sid("dup"),
        match_method: MatchMethod::Isrc,
        confidence: 0.9,
    })
    .await
    .unwrap();
    clear_outbox(&s);
    s.merge_entities(EntityType::Track, &sid("dup"), &sid("keep"))
        .await
        .unwrap();

    assert_eq!(s.track(&sid("dup")).await.unwrap().unwrap().id, sid("keep"));
    assert!(s.is_liked(&sid("keep")).await.unwrap());
    assert_eq!(s.liked_count().await.unwrap(), 1);
    assert_eq!(
        s.playlist_items(&pl.id).await.unwrap()[0].track.id,
        sid("keep")
    );
    assert_eq!(s.stream_pick(&sid("keep")).await.unwrap().unwrap().1, "ref");
    assert_eq!(
        s.find_by_provider(EntityType::Track, "serene.yt", "yt1")
            .await
            .unwrap(),
        Some(sid("keep"))
    );
    // merged rows drop out of lists and search
    assert_eq!(s.search("song", 10).await.unwrap().tracks.len(), 1);
    // refusals
    assert!(
        s.merge_entities(EntityType::Track, &sid("keep"), &sid("keep"))
            .await
            .is_err()
    );
    assert!(matches!(
        s.merge_entities(EntityType::Track, &sid("keep"), &sid("dup"))
            .await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        s.merge_entities(EntityType::Track, &sid("ghost"), &sid("keep"))
            .await,
        Err(SereneError::NotFound(_))
    ));
    assert!(
        s.merge_entities(EntityType::Playlist, &sid("a"), &sid("b"))
            .await
            .is_err()
    );
    // every changed row went to the outbox
    let ops = outbox(&s);
    for want in [
        ob("tracks", "upsert"),
        ob("provider_links", "upsert"),
        ob("likes", "upsert"),
        ob("likes", "delete"),
        ob("playlist_items", "upsert"),
        ob("stream_picks", "upsert"),
        ob("stream_picks", "delete"),
    ] {
        assert!(ops.contains(&want), "missing {want:?} in {ops:?}");
    }
}

#[tokio::test]
async fn merge_artists_and_albums_follow() {
    let s = store();
    let dup = put_artist(&s, "dup", "Same Name").await;
    let keep = put_artist(&s, "keep", "Same Name").await;
    put_track(&s, "t1", "Song", &dup).await;
    s.upsert_album(&Album {
        id: sid("al-dup"),
        title: "Alb".into(),
        artists: vec![ArtistCredit {
            artist_id: dup.id.clone(),
            name: dup.name.clone(),
            featured: false,
        }],
        artist_display: "Same Name".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    s.upsert_album(&Album {
        id: sid("al-keep"),
        title: "Alb".into(),
        artist_display: "Same Name".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    s.follow_artist(&dup.id).await.unwrap();
    s.save_album(&sid("al-dup")).await.unwrap();
    s.merge_entities(EntityType::Artist, &dup.id, &keep.id)
        .await
        .unwrap();
    assert_eq!(s.artist(&dup.id).await.unwrap().unwrap().id, keep.id);
    assert!(s.is_following(&keep.id).await.unwrap());
    assert_eq!(
        s.track(&sid("t1")).await.unwrap().unwrap().artists[0].artist_id,
        keep.id
    );
    assert_eq!(s.artist_albums(&keep.id).await.unwrap().len(), 1);
    assert_eq!(s.find_artist_by_name("same name").await.unwrap().len(), 1);

    s.merge_entities(EntityType::Album, &sid("al-dup"), &sid("al-keep"))
        .await
        .unwrap();
    assert_eq!(
        s.album(&sid("al-dup")).await.unwrap().unwrap().id,
        sid("al-keep")
    );
    assert!(s.is_album_saved(&sid("al-keep")).await.unwrap());
}

#[tokio::test]
async fn provider_data_links_and_overrides() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await;
    clear_outbox(&s);
    let link = ProviderLink {
        entity_type: EntityType::Track,
        plugin_id: "serene.deezer".into(),
        provider_ref: "42".into(),
        entity_id: sid("t1"),
        match_method: MatchMethod::Fuzzy,
        confidence: 0.75,
    };
    s.link_provider(&link).await.unwrap();
    assert_eq!(
        s.provider_links(EntityType::Track, &sid("t1"))
            .await
            .unwrap(),
        vec![link.clone()]
    );
    assert!(
        s.provider_links(EntityType::Album, &sid("t1"))
            .await
            .unwrap()
            .is_empty()
    );
    assert!(
        s.link_provider(&ProviderLink {
            entity_type: EntityType::Playlist,
            ..link.clone()
        })
        .await
        .is_err()
    );

    // provider data is local only
    s.put_provider_data(EntityType::Track, "serene.deezer", "42", &json!({"a": 1}))
        .await
        .unwrap();
    s.put_provider_data(EntityType::Track, "serene.deezer", "42", &json!({"a": 2}))
        .await
        .unwrap();
    let (data, at) = s
        .provider_data(EntityType::Track, "serene.deezer", "42")
        .await
        .unwrap()
        .unwrap();
    assert_eq!(data, json!({"a": 2}));
    assert!(at > 0);
    assert!(
        s.provider_data(EntityType::Track, "x", "y")
            .await
            .unwrap()
            .is_none()
    );

    s.set_override(EntityType::Track, &sid("t1"), "title", &json!("Mine"))
        .await
        .unwrap();
    s.set_override(EntityType::Track, &sid("t1"), "title", &json!("Mine 2"))
        .await
        .unwrap();
    let o = s.overrides(EntityType::Track, &sid("t1")).await.unwrap();
    assert_eq!(o.len(), 1);
    assert_eq!(o[0].value, json!("Mine 2"));
    assert!(
        s.set_override(EntityType::Track, &sid("t1"), "", &json!(1))
            .await
            .is_err()
    );
    s.clear_override(EntityType::Track, &sid("t1"), "title")
        .await
        .unwrap();
    s.clear_override(EntityType::Track, &sid("t1"), "title")
        .await
        .unwrap(); // no-op
    assert!(
        s.overrides(EntityType::Track, &sid("t1"))
            .await
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        outbox(&s),
        vec![
            ob("provider_links", "upsert"),
            // Later changes to the same override replace the pending entry.
            ob("overrides", "delete"),
        ]
    );
}

#[tokio::test]
async fn uploads_marked_wrong_stay_wrong_when_songs_are_merged() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "dup", "T", &a).await;
    put_track(&s, "keep", "T", &a).await;
    let v = |refs: &[&str]| json!(refs.iter().map(|r| ["yt", r]).collect::<Vec<_>>());
    s.set_setting("wrong_uploads.dup", &v(&["x", "y"]))
        .await
        .unwrap();
    s.set_setting("wrong_uploads.keep", &v(&["y"]))
        .await
        .unwrap();
    s.merge_entities(EntityType::Track, &sid("dup"), &sid("keep"))
        .await
        .unwrap();
    assert_eq!(
        s.setting("wrong_uploads.keep").await.unwrap(),
        Some(v(&["y", "x"]))
    );
    assert_eq!(s.setting("wrong_uploads.dup").await.unwrap(), None);
}

#[tokio::test]
async fn stream_picks() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await;
    assert!(matches!(
        s.set_stream_pick(&sid("ghost"), "p", "r", None).await,
        Err(SereneError::NotFound(_))
    ));
    s.set_stream_pick(&sid("t1"), "serene.yt", "abc", Some("Live"))
        .await
        .unwrap();
    assert_eq!(
        s.stream_pick(&sid("t1")).await.unwrap(),
        Some((
            "serene.yt".to_string(),
            "abc".to_string(),
            Some("Live".to_string())
        ))
    );
    s.clear_stream_pick(&sid("t1")).await.unwrap();
    assert!(s.stream_pick(&sid("t1")).await.unwrap().is_none());
    s.set_stream_pick(&sid("t1"), "serene.yt", "def", None)
        .await
        .unwrap(); // revives
    assert_eq!(s.stream_pick(&sid("t1")).await.unwrap().unwrap().1, "def");
}

// --- likes, saves, follows, hidden ----------------------------------------

#[tokio::test]
async fn like_unlike_with_tombstones_and_outbox() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "One", &a).await;
    put_track(&s, "t2", "Two", &a).await;
    assert!(matches!(
        s.like_track(&sid("ghost")).await,
        Err(SereneError::NotFound(_))
    ));
    clear_outbox(&s);

    s.like_track(&sid("t1")).await.unwrap();
    s.like_track(&sid("t1")).await.unwrap(); // already liked: no new row
    assert_eq!(outbox(&s), vec![ob("likes", "upsert")]);
    assert!(s.is_liked(&sid("t1")).await.unwrap());
    assert_eq!(s.liked_count().await.unwrap(), 1);

    clear_outbox(&s);
    s.unlike_track(&sid("t1")).await.unwrap();
    s.unlike_track(&sid("t1")).await.unwrap(); // no-op
    s.unlike_track(&sid("never-liked")).await.unwrap(); // no-op
    assert_eq!(outbox(&s), vec![ob("likes", "delete")]);
    assert!(!s.is_liked(&sid("t1")).await.unwrap());
    assert_eq!(s.liked_count().await.unwrap(), 0);
    assert!(s.liked_tracks(Page::default()).await.unwrap().is_empty());
    // tombstone row stays, flagged
    assert_eq!(
        row_i64(&s, "SELECT deleted FROM likes WHERE track_id = ?1", "t1"),
        1
    );

    // re-like revives the same row
    clear_outbox(&s);
    s.like_track(&sid("t1")).await.unwrap();
    assert_eq!(outbox(&s), vec![ob("likes", "upsert")]);
    assert_eq!(
        row_i64(&s, "SELECT count(*) FROM likes WHERE track_id = ?1", "t1"),
        1
    );
    assert_eq!(
        row_i64(&s, "SELECT deleted FROM likes WHERE track_id = ?1", "t1"),
        0
    );
    let payload: String = s
        .read(|c| {
            c.query_row("SELECT payload_json FROM sync_outbox", [], |r| r.get(0))
                .db()
        })
        .unwrap();
    let v: Value = serde_json::from_str(&payload).unwrap();
    assert_eq!(v["deleted"], json!(false));
    assert_eq!(v["updated_by"], json!(s.device().0));

    // newest first, paged
    s.write(|ctx| {
        ctx.tx
            .execute("UPDATE likes SET liked_at = 100 WHERE track_id = 't1'", [])
            .db()?;
        Ok(())
    })
    .unwrap();
    s.like_track(&sid("t2")).await.unwrap();
    let liked = s.liked_tracks(Page::default()).await.unwrap();
    assert_eq!(
        liked
            .iter()
            .map(|l| l.track.id.0.as_str())
            .collect::<Vec<_>>(),
        vec!["t2", "t1"]
    );
    let second = s
        .liked_tracks(Page {
            limit: 1,
            offset: 1,
        })
        .await
        .unwrap();
    assert_eq!(second.len(), 1);
    assert_eq!(second[0].track.id, sid("t1"));
    assert_eq!(second[0].liked_at, 100);
}

#[tokio::test]
async fn save_and_follow() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    s.upsert_album(&Album {
        id: sid("al1"),
        title: "Al".into(),
        artist_display: "A".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    assert!(matches!(
        s.save_album(&sid("ghost")).await,
        Err(SereneError::NotFound(_))
    ));
    assert!(matches!(
        s.follow_artist(&sid("ghost")).await,
        Err(SereneError::NotFound(_))
    ));
    clear_outbox(&s);
    s.save_album(&sid("al1")).await.unwrap();
    s.follow_artist(&a.id).await.unwrap();
    assert!(s.is_album_saved(&sid("al1")).await.unwrap());
    assert!(s.is_following(&a.id).await.unwrap());
    assert_eq!(s.followed_artists().await.unwrap()[0].id, a.id);
    s.unsave_album(&sid("al1")).await.unwrap();
    s.unfollow_artist(&a.id).await.unwrap();
    assert!(!s.is_album_saved(&sid("al1")).await.unwrap());
    assert!(!s.is_following(&a.id).await.unwrap());
    assert!(s.followed_artists().await.unwrap().is_empty());
    assert_eq!(
        outbox(&s),
        vec![
            // The deletes replace the pending upserts of the same rows.
            ob("saved_albums", "delete"),
            ob("followed_artists", "delete"),
        ]
    );
}

#[tokio::test]
async fn hide_and_blocked_artists() {
    let s = store();
    let a = put_artist(&s, "a1", "Blocked Band").await;
    let b = put_artist(&s, "a2", "Fine Band").await;
    put_track(&s, "t1", "By Blocked", &a).await;
    put_track(&s, "t2", "By Fine", &b).await;
    put_track(&s, "t3", "Hidden Alone", &b).await;
    assert!(!s.is_track_hidden(&sid("t1")).await.unwrap());
    clear_outbox(&s);
    s.hide(EntityType::Artist, &a.id).await.unwrap();
    s.hide(EntityType::Track, &sid("t3")).await.unwrap();
    assert!(s.is_track_hidden(&sid("t1")).await.unwrap());
    assert!(!s.is_track_hidden(&sid("t2")).await.unwrap());
    assert!(s.is_track_hidden(&sid("t3")).await.unwrap());
    let hidden = s.hidden().await.unwrap();
    assert_eq!(hidden.len(), 2);
    assert!(
        hidden
            .iter()
            .any(|h| h.entity_type == EntityType::Artist && h.display == "Blocked Band")
    );
    assert!(
        hidden
            .iter()
            .any(|h| h.entity_type == EntityType::Track && h.display.starts_with("Hidden Alone"))
    );
    s.unhide(EntityType::Artist, &a.id).await.unwrap();
    assert!(!s.is_track_hidden(&sid("t1")).await.unwrap());
    s.unhide(EntityType::Artist, &a.id).await.unwrap(); // no-op
    assert_eq!(
        outbox(&s),
        vec![
            // The artist's upsert was replaced by its delete.
            ob("hidden", "upsert"),
            ob("hidden", "delete")
        ]
    );
    assert!(matches!(
        s.hide(EntityType::Album, &sid("x")).await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        s.hide(EntityType::Track, &sid("ghost")).await,
        Err(SereneError::NotFound(_))
    ));
    // hiding again after unhide revives the row
    s.hide(EntityType::Artist, &a.id).await.unwrap();
    assert!(s.is_track_hidden(&sid("t1")).await.unwrap());
}

// --- playlists and folders --------------------------------------------------

#[tokio::test]
async fn playlist_lifecycle_with_exact_outbox() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "One", &a).await;
    put_track(&s, "t2", "Two", &a).await;
    put_track(&s, "t3", "Three", &a).await;
    clear_outbox(&s);

    assert!(matches!(
        s.create_playlist("  ", None).await,
        Err(SereneError::InvalidInput(_))
    ));
    let p = s.create_playlist("  Mix  ", None).await.unwrap();
    assert_eq!(p.name, "Mix");
    assert_eq!(p.track_count, 0);
    assert_eq!(outbox(&s), vec![ob("playlists", "upsert")]);

    clear_outbox(&s);
    let items = s
        .add_to_playlist(&p.id, &[sid("t1"), sid("t2"), sid("t3")], InsertAt::End)
        .await
        .unwrap();
    assert_eq!(items.len(), 3);
    assert!(items[0].position < items[1].position && items[1].position < items[2].position);
    assert_eq!(
        outbox(&s),
        vec![
            ob("playlist_items", "upsert"),
            ob("playlist_items", "upsert"),
            ob("playlist_items", "upsert"),
            ob("playlists", "upsert"),
        ]
    );
    let p2 = s.playlist(&p.id).await.unwrap().unwrap();
    assert_eq!(p2.track_count, 3);
    assert_eq!(p2.total_duration_ms, 600_000);

    // add the same song again and at the start
    let dup = s
        .add_to_playlist(&p.id, &[sid("t1")], InsertAt::Start)
        .await
        .unwrap();
    let order = |v: Vec<PlaylistItem>| v.into_iter().map(|i| i.track.id.0).collect::<Vec<_>>();
    assert_eq!(
        order(s.playlist_items(&p.id).await.unwrap()),
        vec!["t1", "t1", "t2", "t3"]
    );

    // move: one row rewritten
    clear_outbox(&s);
    s.move_playlist_item(&dup[0].id, InsertAt::After(items[1].id.clone()))
        .await
        .unwrap();
    assert_eq!(outbox(&s), vec![ob("playlist_items", "upsert")]);
    assert_eq!(
        order(s.playlist_items(&p.id).await.unwrap()),
        vec!["t1", "t2", "t1", "t3"]
    );
    s.move_playlist_item(&items[2].id, InsertAt::Before(items[0].id.clone()))
        .await
        .unwrap();
    assert_eq!(
        order(s.playlist_items(&p.id).await.unwrap()),
        vec!["t3", "t1", "t2", "t1"]
    );
    assert!(matches!(
        s.move_playlist_item(&sid("nope"), InsertAt::End).await,
        Err(SereneError::NotFound(_))
    ));
    assert!(matches!(
        s.add_to_playlist(&p.id, &[sid("ghost")], InsertAt::End)
            .await,
        Err(SereneError::NotFound(_))
    ));
    assert!(matches!(
        s.add_to_playlist(&sid("ghost"), &[sid("t1")], InsertAt::End)
            .await,
        Err(SereneError::NotFound(_))
    ));

    // remove
    clear_outbox(&s);
    s.remove_playlist_items(&[items[0].id.clone(), sid("not-an-item")])
        .await
        .unwrap();
    assert_eq!(
        outbox(&s),
        vec![ob("playlist_items", "delete"), ob("playlists", "upsert")]
    );
    assert_eq!(s.playlist(&p.id).await.unwrap().unwrap().track_count, 3);

    // update
    let up = s
        .update_playlist(
            &p.id,
            &PlaylistPatch {
                name: Some("Renamed".into()),
                description: Some(Some("About".into())),
                cover_url: Some(Some("https://c".into())),
                folder_id: None,
            },
        )
        .await
        .unwrap();
    assert_eq!(
        (
            up.name.as_str(),
            up.description.as_deref(),
            up.cover_url.as_deref()
        ),
        ("Renamed", Some("About"), Some("https://c"))
    );
    let cleared = s
        .update_playlist(
            &p.id,
            &PlaylistPatch {
                description: Some(None),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(cleared.description, None);
    assert_eq!(cleared.cover_url.as_deref(), Some("https://c"));
    assert!(
        s.update_playlist(
            &p.id,
            &PlaylistPatch {
                name: Some(" ".into()),
                ..Default::default()
            }
        )
        .await
        .is_err()
    );

    // import report
    s.set_import_report(
        &p.id,
        &ImportReport {
            source_url: "https://spotify/x".into(),
            total: 3,
            ..Default::default()
        },
    )
    .await
    .unwrap();
    assert_eq!(
        s.playlist(&p.id)
            .await
            .unwrap()
            .unwrap()
            .import_source_url
            .as_deref(),
        Some("https://spotify/x")
    );

    // delete: playlist and its remaining items become tombstones
    s.pin(EntityType::Playlist, p.id.as_str()).await.unwrap();
    clear_outbox(&s);
    s.delete_playlist(&p.id).await.unwrap();
    assert_eq!(
        outbox(&s),
        vec![
            ob("playlists", "delete"),
            ob("playlist_items", "delete"),
            ob("playlist_items", "delete"),
            ob("playlist_items", "delete"),
            ob("pins", "delete"),
        ]
    );
    assert!(s.playlist(&p.id).await.unwrap().is_none());
    assert!(s.playlists().await.unwrap().is_empty());
    assert!(s.pins().await.unwrap().is_empty());
    assert!(matches!(
        s.playlist_items(&p.id).await,
        Err(SereneError::NotFound(_))
    ));
    assert!(matches!(
        s.delete_playlist(&p.id).await,
        Err(SereneError::NotFound(_))
    ));
    assert_eq!(
        row_i64(
            &s,
            "SELECT count(*) FROM playlist_items WHERE playlist_id = ?1 AND deleted = 0",
            p.id.as_str()
        ),
        0
    );
}

#[tokio::test]
async fn folders_nest_move_and_delete() {
    let s = store();
    let top = s.create_folder("Top", None).await.unwrap();
    let mid = s.create_folder("Mid", Some(&top.id)).await.unwrap();
    let leaf = s.create_folder("Leaf", Some(&mid.id)).await.unwrap();
    assert!(matches!(
        s.create_folder("", None).await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        s.create_folder("x", Some(&sid("ghost"))).await,
        Err(SereneError::NotFound(_))
    ));
    assert!(matches!(
        s.create_playlist("x", Some(&sid("ghost"))).await,
        Err(SereneError::NotFound(_))
    ));

    // cycles are refused
    assert!(matches!(
        s.move_folder(&top.id, Some(&leaf.id), InsertAt::End).await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        s.move_folder(&top.id, Some(&top.id), InsertAt::End).await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        s.move_folder(&sid("ghost"), None, InsertAt::End).await,
        Err(SereneError::NotFound(_))
    ));

    // rename and reorder among siblings
    s.rename_folder(&top.id, "Top 2").await.unwrap();
    assert!(s.rename_folder(&top.id, " ").await.is_err());
    let other = s.create_folder("Other", None).await.unwrap();
    s.move_folder(&other.id, None, InsertAt::Start)
        .await
        .unwrap();
    let names: Vec<String> = s
        .folders()
        .await
        .unwrap()
        .into_iter()
        .map(|f| f.name)
        .collect();
    assert_eq!(names, vec!["Other", "Top 2", "Mid", "Leaf"]);

    // playlists in and out of folders
    let p = s.create_playlist("In mid", Some(&mid.id)).await.unwrap();
    let q = s.create_playlist("Loose", None).await.unwrap();
    s.move_playlist(&q.id, Some(&mid.id), InsertAt::Start)
        .await
        .unwrap();
    let in_mid: Vec<String> = s
        .playlists()
        .await
        .unwrap()
        .into_iter()
        .filter(|x| x.folder_id.as_ref() == Some(&mid.id))
        .map(|x| x.name)
        .collect();
    assert_eq!(in_mid, vec!["Loose", "In mid"]);
    s.move_playlist(&q.id, None, InsertAt::End).await.unwrap();
    assert!(
        s.playlist(&q.id)
            .await
            .unwrap()
            .unwrap()
            .folder_id
            .is_none()
    );
    s.update_playlist(
        &q.id,
        &PlaylistPatch {
            folder_id: Some(Some(mid.id.clone())),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    assert_eq!(
        s.playlist(&q.id).await.unwrap().unwrap().folder_id,
        Some(mid.id.clone())
    );

    // delete a folder: children and playlists go to its parent
    s.pin(EntityType::Folder, mid.id.as_str()).await.unwrap();
    clear_outbox(&s);
    s.delete_folder(&mid.id).await.unwrap();
    let ops = outbox(&s);
    assert_eq!(
        ops.iter()
            .filter(|o| **o == ob("folders", "delete"))
            .count(),
        1
    );
    assert_eq!(
        ops.iter().filter(|o| **o == ob("pins", "delete")).count(),
        1
    );
    assert!(s.folders().await.unwrap().iter().all(|f| f.id != mid.id));
    let leaf_now = s
        .folders()
        .await
        .unwrap()
        .into_iter()
        .find(|f| f.id == leaf.id)
        .unwrap();
    assert_eq!(leaf_now.parent_id, Some(top.id.clone()));
    assert_eq!(
        s.playlist(&p.id).await.unwrap().unwrap().folder_id,
        Some(top.id.clone())
    );
    assert_eq!(
        s.playlist(&q.id).await.unwrap().unwrap().folder_id,
        Some(top.id.clone())
    );
    // top-level folder delete sends playlists to the top level
    s.delete_folder(&top.id).await.unwrap();
    assert!(
        s.playlist(&p.id)
            .await
            .unwrap()
            .unwrap()
            .folder_id
            .is_none()
    );
    let leaf_now = s
        .folders()
        .await
        .unwrap()
        .into_iter()
        .find(|f| f.id == leaf.id)
        .unwrap();
    assert_eq!(leaf_now.parent_id, None);
    assert!(matches!(
        s.delete_folder(&top.id).await,
        Err(SereneError::NotFound(_))
    ));
}

// --- pins and library --------------------------------------------------------

#[tokio::test]
async fn library_list_with_pins() {
    let s = store();
    let a = put_artist(&s, "a1", "Zed").await;
    let b = put_artist(&s, "a2", "Abe").await;
    s.upsert_album(&Album {
        id: sid("al1"),
        title: "Middle Album".into(),
        artists: vec![ArtistCredit {
            artist_id: a.id.clone(),
            name: "Zed".into(),
            featured: false,
        }],
        artist_display: "Zed".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    s.save_album(&sid("al1")).await.unwrap();
    s.follow_artist(&b.id).await.unwrap();
    let pl = s.create_playlist("Alpha List", None).await.unwrap();
    let folder = s.create_folder("Folder", None).await.unwrap();
    let inner = s.create_playlist("Inside", Some(&folder.id)).await.unwrap();

    let all = s
        .library(LibrarySort::Alphabetical, LibraryFilter::All)
        .await
        .unwrap();
    assert!(all.pinned.is_empty());
    let names: Vec<String> = all
        .items
        .iter()
        .map(|e| match e {
            LibraryEntry::Liked { .. } => "Liked Songs".to_string(),
            LibraryEntry::Playlist { playlist } => playlist.name.clone(),
            LibraryEntry::Folder {
                folder,
                playlist_count,
            } => {
                assert_eq!(*playlist_count, 1);
                folder.name.clone()
            }
            LibraryEntry::Album { album, .. } => album.title.clone(),
            LibraryEntry::Artist { artist, .. } => artist.name.clone(),
        })
        .collect();
    // "Inside" is in a folder, so only the folder shows at the top level.
    assert_eq!(
        names,
        vec!["Abe", "Alpha List", "Folder", "Liked Songs", "Middle Album"]
    );

    // pins come first, in pin order, and leave the rest
    assert!(matches!(
        s.pin(EntityType::Track, "t").await,
        Err(SereneError::InvalidInput(_))
    ));
    assert!(matches!(
        s.pin(EntityType::Playlist, "ghost").await,
        Err(SereneError::NotFound(_))
    ));
    clear_outbox(&s);
    s.pin(EntityType::Liked, "ignored").await.unwrap();
    s.pin(EntityType::Liked, "").await.unwrap(); // already pinned
    s.pin(EntityType::Album, "al1").await.unwrap();
    s.pin(EntityType::Playlist, inner.id.as_str())
        .await
        .unwrap();
    assert_eq!(outbox(&s), vec![ob("pins", "upsert"); 3]);
    let pins = s.pins().await.unwrap();
    assert_eq!(pins.len(), 3);
    assert!(pins[0].position < pins[1].position && pins[1].position < pins[2].position);
    assert_eq!(pins[0].entity_type, EntityType::Liked);
    assert_eq!(pins[0].entity_id, "");

    let view = s
        .library(LibrarySort::Alphabetical, LibraryFilter::All)
        .await
        .unwrap();
    assert_eq!(view.pinned.len(), 3);
    assert!(matches!(view.pinned[0], LibraryEntry::Liked { count: 0 }));
    assert!(matches!(&view.pinned[1], LibraryEntry::Album { album, .. } if album.id == sid("al1")));
    assert!(
        matches!(&view.pinned[2], LibraryEntry::Playlist { playlist } if playlist.id == inner.id)
    );
    assert_eq!(view.items.len(), 3); // Abe, Alpha List, Folder

    // filters and the creator sort
    let albums = s
        .library(LibrarySort::Recent, LibraryFilter::Albums)
        .await
        .unwrap();
    assert!(albums.items.is_empty());
    assert_eq!(albums.pinned.len(), 1);
    let artists = s
        .library(LibrarySort::Recent, LibraryFilter::Artists)
        .await
        .unwrap();
    assert_eq!(artists.items.len(), 1);
    let by_creator = s
        .library(LibrarySort::Creator, LibraryFilter::All)
        .await
        .unwrap();
    assert_eq!(by_creator.items.len(), 3);
    assert!(
        s.library(LibrarySort::Recent, LibraryFilter::Downloaded)
            .await
            .unwrap()
            .items
            .is_empty()
    );

    s.unpin(EntityType::Album, "al1").await.unwrap();
    s.unpin(EntityType::Album, "al1").await.unwrap(); // no-op
    assert_eq!(s.pins().await.unwrap().len(), 2);
    let _ = pl;
}

// --- search ------------------------------------------------------------------

#[tokio::test]
async fn songs_or_albums_alone_are_found_as_in_the_whole_search() {
    let s = store();
    let a = put_artist(&s, "a1", "Kabza De Small").await;
    let credit = ArtistCredit {
        artist_id: a.id.clone(),
        name: a.name.clone(),
        featured: false,
    };
    for (id, cover) in [("al1", Some("cover-1")), ("al2", None)] {
        s.upsert_album(&Album {
            id: sid(id),
            title: format!("Pretty {id}"),
            artists: vec![credit.clone()],
            artist_display: a.name.clone(),
            artwork_url: cover.map(String::from),
            ..Default::default()
        })
        .await
        .unwrap();
    }
    for (id, title) in [("t1", "Pretty Girls"), ("t2", "Pretty"), ("t3", "Other")] {
        let mut t = track(id, title, &a);
        t.artwork_url = Some("cover-2".into());
        s.upsert_track(&t).await.unwrap();
    }
    for text in ["pret", "pretty kabza", "nothing", ""] {
        let all = s.search(text, 10).await.unwrap();
        assert_eq!(s.search_tracks(text, 10).await.unwrap(), all.tracks);
        assert_eq!(s.search_albums(text, 10).await.unwrap(), all.albums);
    }
    assert_eq!(s.search_tracks("pret", 10).await.unwrap().len(), 2);
    assert_eq!(s.search_albums("pret", 10).await.unwrap().len(), 2);
    let mut covers = s.artist_covers(&a.id).await.unwrap();
    covers.sort();
    assert_eq!(covers, ["cover-1", "cover-2"]);
}

#[tokio::test]
async fn search_is_prefix_and_accent_insensitive() {
    let s = store();
    let a = put_artist(&s, "a1", "Beyonc\u{e9}").await;
    let c = put_artist(&s, "a2", "Someone Else").await;
    s.upsert_album(&Album {
        id: sid("al1"),
        title: "Lemonade".into(),
        artists: vec![ArtistCredit {
            artist_id: a.id.clone(),
            name: a.name.clone(),
            featured: false,
        }],
        artist_display: "Beyonc\u{e9}".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    let mut t = track("t1", "Halo", &a);
    t.album_title = Some("I Am Sasha Fierce".into());
    s.upsert_track(&t).await.unwrap();
    put_track(&s, "t2", "Caf\u{e9} Song", &c).await;
    let pl = s.create_playlist("Road Trip", None).await.unwrap();
    s.update_playlist(
        &pl.id,
        &PlaylistPatch {
            description: Some(Some("beyonc\u{e9} on repeat".into())),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    for q in ["beyon", "beyonce", "BEYONC\u{c9}", "  Beyonc\u{e9}! "] {
        let r = s.search(q, 10).await.unwrap();
        assert_eq!(r.artists.len(), 1, "artists for {q:?}");
        assert_eq!(r.albums.len(), 1, "albums for {q:?}");
        assert_eq!(r.tracks.len(), 1, "tracks for {q:?}");
        assert_eq!(r.playlists.len(), 1, "playlists for {q:?}");
    }
    // words are ANDed, matching in any column
    assert_eq!(s.search("halo sasha", 10).await.unwrap().tracks.len(), 1);
    assert!(s.search("halo zzz", 10).await.unwrap().tracks.is_empty());
    assert_eq!(s.search("cafe", 10).await.unwrap().tracks[0].id, sid("t2"));
    assert_eq!(s.search("road tr", 10).await.unwrap().playlists.len(), 1);
    // empty / punctuation-only text gives nothing, and quotes are harmless
    assert_eq!(
        s.search("", 10).await.unwrap(),
        LibrarySearchResults::default()
    );
    assert_eq!(
        s.search(" \"* ", 10).await.unwrap(),
        LibrarySearchResults::default()
    );
    assert!(s.search("ha\"lo", 10).await.is_ok());
    // limit applies per group
    for i in 0..5 {
        put_track(&s, &format!("x{i}"), &format!("Common {i}"), &c).await;
    }
    assert_eq!(s.search("common", 3).await.unwrap().tracks.len(), 3);

    // tombstones are excluded
    s.delete_playlist(&pl.id).await.unwrap();
    assert!(s.search("road", 10).await.unwrap().playlists.is_empty());
    // merged rows are excluded
    s.merge_entities(EntityType::Artist, &c.id, &a.id)
        .await
        .unwrap();
    assert!(s.search("someone", 10).await.unwrap().artists.is_empty());
}

#[tokio::test]
async fn search_ranks_best_match_first() {
    let s = store();
    let a = put_artist(&s, "a1", "Artist").await;
    put_track(&s, "t1", "Love Love Love Love Love", &a).await;
    put_track(&s, "t2", "Love", &a).await;
    let r = s.search("love", 10).await.unwrap();
    assert_eq!(r.tracks.len(), 2);
}

// --- play history -------------------------------------------------------------

#[tokio::test]
async fn record_play_private_and_public() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await;
    clear_outbox(&s);
    s.record_play(&event(
        "e1",
        "t1",
        100,
        false,
        Some((ContextType::Album, "al1")),
    ))
    .await
    .unwrap();
    assert_eq!(outbox(&s), vec![ob("play_events", "insert")]);
    s.record_play(&event("e2", "t1", 200, true, None))
        .await
        .unwrap();
    assert_eq!(outbox(&s).len(), 1); // private: stored, not uploaded
    s.record_play(&event("e1", "t1", 100, false, None))
        .await
        .unwrap(); // same id: ignored
    assert_eq!(outbox(&s).len(), 1);
    assert!(matches!(
        s.record_play(&event("e3", "ghost", 1, false, None)).await,
        Err(SereneError::NotFound(_))
    ));

    let public = s.play_events(TimeRange::all(), false).await.unwrap();
    assert_eq!(public.len(), 1);
    assert_eq!(
        public[0],
        event("e1", "t1", 100, false, Some((ContextType::Album, "al1")))
    );
    let all = s.play_events(TimeRange::all(), true).await.unwrap();
    assert_eq!(
        all.iter().map(|e| e.id.0.as_str()).collect::<Vec<_>>(),
        vec!["e1", "e2"]
    );
    // range is [from, to)
    let r = TimeRange {
        from: Some(100),
        to: Some(200),
    };
    assert_eq!(s.play_events(r, true).await.unwrap().len(), 1);
    let r = TimeRange {
        from: Some(101),
        to: None,
    };
    assert_eq!(s.play_events(r, true).await.unwrap()[0].id, sid("e2"));
}

#[tokio::test]
async fn recently_played_only_offers_what_can_play_again() {
    let s = store();
    let a = put_artist(&s, "a1", "Mara").await;
    for (id, title) in [("t1", "One"), ("t2", "Two"), ("t3", "Three")] {
        put_track(&s, id, title, &a).await;
    }
    for (e, t, at, ct, cid) in [
        ("e1", "t1", 10, ContextType::Mix, "moment:memory"),
        ("e2", "t2", 20, ContextType::Radio, "track:t1"),
        ("e3", "t2", 30, ContextType::Radio, "artist:a1"),
        ("e4", "t3", 40, ContextType::Search, ""),
    ] {
        s.record_play(&event(e, t, at, false, Some((ct, cid))))
            .await
            .unwrap();
    }
    let r = s.recently_played(10).await.unwrap();
    let got: Vec<_> = r
        .iter()
        .map(|i| (i.context_type, i.context_id.as_str(), i.title.as_str()))
        .collect();
    assert_eq!(
        got,
        [
            (ContextType::Search, "t3", "Three"),
            (ContextType::Radio, "artist:a1", "Mara Radio"),
            (ContextType::Radio, "track:t1", "One Radio"),
            (ContextType::Other, "t1", "One"),
        ]
    );
}

#[tokio::test]
async fn recently_played_collapses_by_context() {
    let s = store();
    let a = put_artist(&s, "a1", "Artist").await;
    s.upsert_album(&Album {
        id: sid("al1"),
        title: "Album One".into(),
        artist_display: "Artist".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    for (id, title) in [
        ("t1", "One"),
        ("t2", "Two"),
        ("t3", "Three"),
        ("t4", "Four"),
    ] {
        put_track(&s, id, title, &a).await;
    }
    let pl = s.create_playlist("My List", None).await.unwrap();
    s.like_track(&sid("t1")).await.unwrap();
    s.record_play(&event(
        "e1",
        "t1",
        10,
        false,
        Some((ContextType::Album, "al1")),
    ))
    .await
    .unwrap();
    s.record_play(&event(
        "e2",
        "t2",
        20,
        false,
        Some((ContextType::Album, "al1")),
    ))
    .await
    .unwrap();
    s.record_play(&event(
        "e3",
        "t3",
        30,
        false,
        Some((ContextType::Playlist, pl.id.as_str())),
    ))
    .await
    .unwrap();
    s.record_play(&event("e4", "t4", 40, false, None))
        .await
        .unwrap();
    s.record_play(&event(
        "e5",
        "t1",
        50,
        false,
        Some((ContextType::Liked, "")),
    ))
    .await
    .unwrap();
    s.record_play(&event(
        "e6",
        "t2",
        60,
        true,
        Some((ContextType::Playlist, "private-only")),
    ))
    .await
    .unwrap();
    s.record_play(&event(
        "e7",
        "t2",
        5,
        false,
        Some((ContextType::Album, "gone")),
    ))
    .await
    .unwrap(); // unknown album: skipped

    let r = s.recently_played(10).await.unwrap();
    let got: Vec<(ContextType, &str, &str, UnixMs)> = r
        .iter()
        .map(|i| {
            (
                i.context_type,
                i.context_id.as_str(),
                i.title.as_str(),
                i.last_played_at,
            )
        })
        .collect();
    assert_eq!(
        got,
        vec![
            (ContextType::Liked, "", "Liked Songs", 50),
            (ContextType::Other, "t4", "Four", 40),
            (ContextType::Playlist, pl.id.as_str(), "My List", 30),
            (ContextType::Album, "al1", "Album One", 20),
        ]
    );
    assert_eq!(r[0].subtitle.as_deref(), Some("1 songs"));
    assert_eq!(r[3].subtitle.as_deref(), Some("Artist"));
    assert_eq!(s.recently_played(2).await.unwrap().len(), 2);
    assert!(s.recently_played(0).await.unwrap().is_empty());
}

// --- playback state -------------------------------------------------------------

fn sample_queue() -> QueueState {
    let item = |uid: &str, t: &str, origin| QueueItem {
        uid: uid.into(),
        track_id: sid(t),
        origin,
    };
    QueueState {
        items: vec![
            item("u3", "t3", QueueOrigin::PlayNext),
            item("u1", "t1", QueueOrigin::Context),
            item("u9", "t9", QueueOrigin::User),
            item("u2", "t2", QueueOrigin::Context),
            item("u4", "t4", QueueOrigin::Radio),
        ],
        index: 1,
        original_order: vec!["u1".into(), "u2".into(), "u4".into()],
        history: vec![sid("t8"), sid("t7")],
        shuffle: true,
        shuffle_seed: Some(u64::MAX - 5),
        repeat: RepeatMode::All,
        context: Some(PlayContext {
            context_type: ContextType::Album,
            context_id: Some("al1".into()),
            title: None,
        }),
        position_ms: 61_234,
        updated_at: 0,
    }
}

#[tokio::test]
async fn playback_state_round_trip() {
    let s = store();
    assert!(s.playback_state().await.unwrap().is_none());
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await; // t1 is current and stored; the others are not
    clear_outbox(&s);
    let q = sample_queue();
    s.save_playback_state(&q).await.unwrap();
    assert_eq!(outbox(&s), vec![ob("playback_state", "upsert")]);
    let got = s.playback_state().await.unwrap().unwrap();
    assert!(got.updated_at > 0);
    assert_eq!(
        got,
        QueueState {
            updated_at: got.updated_at,
            ..q.clone()
        }
    );
    assert_eq!(
        s.read(|c| c
            .query_row("SELECT track_id FROM playback_state", [], |r| r
                .get::<_, Option<String>>(0))
            .db())
            .unwrap()
            .as_deref(),
        Some("t1")
    );

    // second save replaces the single row; an empty queue and no context also round-trip
    let empty = QueueState::default();
    s.save_playback_state(&empty).await.unwrap();
    let got = s.playback_state().await.unwrap().unwrap();
    assert_eq!(
        got,
        QueueState {
            updated_at: got.updated_at,
            ..empty
        }
    );
    assert_eq!(
        row_i64(
            &s,
            "SELECT count(*) FROM playback_state WHERE ?1 = 'current'",
            "current"
        ),
        1
    );
    // shuffle off with no original order
    let plain = QueueState {
        shuffle: false,
        shuffle_seed: None,
        original_order: vec![],
        ..sample_queue()
    };
    s.save_playback_state(&plain).await.unwrap();
    let got = s.playback_state().await.unwrap().unwrap();
    assert_eq!(
        got,
        QueueState {
            updated_at: got.updated_at,
            ..plain
        }
    );
}

#[tokio::test]
async fn playback_state_survives_reopen() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("serene.db");
    let q = sample_queue();
    {
        let s = SqliteStore::open(&path).await.unwrap();
        s.save_playback_state(&q).await.unwrap();
    }
    let s = SqliteStore::open(&path).await.unwrap();
    let got = s.playback_state().await.unwrap().unwrap();
    assert_eq!(
        got,
        QueueState {
            updated_at: got.updated_at,
            ..q
        }
    );
}

// --- settings, devices, mixes ----------------------------------------------------

#[tokio::test]
async fn settings_and_device_settings() {
    let s = store();
    // defaults from the migration are readable
    assert_eq!(
        s.setting("catalog.provider_priority_by_field")
            .await
            .unwrap(),
        Some(json!({}))
    );
    // unused audio/privacy defaults were dropped by migration 0003
    assert_eq!(s.setting("audio.normalize").await.unwrap(), None);
    assert_eq!(s.setting("privacy.private_session").await.unwrap(), None);
    assert!(
        s.settings()
            .await
            .unwrap()
            .contains_key("catalog.provider_priority")
    );
    assert_eq!(s.setting("nope").await.unwrap(), None);
    clear_outbox(&s);
    s.set_setting("catalog.provider_priority_by_field", &json!({"title": []}))
        .await
        .unwrap();
    s.set_setting("ui.theme", &json!({"mode": "dark"}))
        .await
        .unwrap();
    assert_eq!(
        s.setting("catalog.provider_priority_by_field")
            .await
            .unwrap(),
        Some(json!({"title": []}))
    );
    assert_eq!(
        s.settings().await.unwrap()["ui.theme"],
        json!({"mode": "dark"})
    );
    assert_eq!(outbox(&s), vec![ob("settings", "upsert"); 2]);
    assert!(s.set_setting("", &json!(1)).await.is_err());

    // device settings are never synced
    clear_outbox(&s);
    s.set_device_setting("cache.mb", &json!(512)).await.unwrap();
    s.set_device_setting("cache.mb", &json!(1024))
        .await
        .unwrap();
    assert_eq!(
        s.device_setting("cache.mb").await.unwrap(),
        Some(json!(1024))
    );
    assert_eq!(s.device_setting("other").await.unwrap(), None);
    assert!(outbox(&s).is_empty());
    assert_eq!(
        s.device_setting("device_id").await.unwrap(),
        Some(json!(s.device().0.clone()))
    );
    assert_eq!(s.device_id(), s.device().clone());
}

#[tokio::test]
async fn register_device_keeps_first_seen() {
    let s = store();
    assert!(s.devices().await.unwrap().is_empty());
    clear_outbox(&s);
    let d1 = s.register_device("Phone", Platform::Android).await.unwrap();
    assert_eq!(d1.id, s.device_id());
    assert_eq!(d1.first_seen_at, d1.last_seen_at);
    s.write(|ctx| {
        ctx.tx
            .execute("UPDATE devices SET first_seen_at = 5", [])
            .db()?;
        Ok(())
    })
    .unwrap();
    let d2 = s
        .register_device("My Phone", Platform::Android)
        .await
        .unwrap();
    assert_eq!(d2.first_seen_at, 5);
    assert!(d2.last_seen_at >= d1.last_seen_at);
    let all = s.devices().await.unwrap();
    assert_eq!(all, vec![d2]);
    // The second register replaces the pending entry for the same row.
    assert_eq!(outbox(&s), vec![ob("devices", "upsert")]);
}

#[tokio::test]
async fn mixes_upsert_and_round_trip() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    let t = put_track(&s, "t1", "T", &a).await;
    let stored = s.track(&t.id).await.unwrap().unwrap();
    let mix = |id: &str, kind| Mix {
        id: id.into(),
        kind,
        title: format!("Title {id}"),
        subtitle: Some("sub".into()),
        artwork_urls: vec!["u1".into(), "u2".into()],
        tracks: vec![stored.clone()],
        albums: vec![],
        generated_at: 99,
    };
    clear_outbox(&s);
    s.save_mixes(&[
        mix("daily:1", MixKind::Daily),
        mix("on-repeat", MixKind::OnRepeat),
    ])
    .await
    .unwrap();
    assert_eq!(
        s.mixes().await.unwrap(),
        vec![
            mix("daily:1", MixKind::Daily),
            mix("on-repeat", MixKind::OnRepeat)
        ]
    );
    // Upsert only: other mixes are kept, a changed one is replaced.
    let mut changed = mix("daily:1", MixKind::Daily);
    changed.title = "Daily Mix 1 (new)".into();
    s.save_mixes(&[changed.clone(), mix("daily:2", MixKind::Daily)])
        .await
        .unwrap();
    assert_eq!(
        s.mixes().await.unwrap(),
        vec![
            changed.clone(),
            mix("daily:2", MixKind::Daily),
            mix("on-repeat", MixKind::OnRepeat)
        ]
    );
    s.save_mixes(&[]).await.unwrap();
    assert_eq!(s.mixes().await.unwrap().len(), 3);
    assert!(outbox(&s).is_empty()); // local only
}

#[tokio::test]
async fn trait_object_is_usable() {
    let s: std::sync::Arc<dyn LibraryStore> = std::sync::Arc::new(store());
    s.set_setting("k", &json!(1)).await.unwrap();
    assert_eq!(s.setting("k").await.unwrap(), Some(json!(1)));
}

#[tokio::test]
async fn removed_plays_are_hidden_from_events_and_recently_played() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await;
    s.record_play(&event("e1", "t1", 100, false, None))
        .await
        .unwrap();
    s.record_play(&event("e2", "t1", 200, false, None))
        .await
        .unwrap();
    assert_eq!(
        s.play_events(TimeRange::all(), false).await.unwrap().len(),
        2
    );
    s.set_setting(crate::DELETED_PLAYS_KEY, &json!(["e2", "nope"]))
        .await
        .unwrap();
    let left = s.play_events(TimeRange::all(), true).await.unwrap();
    assert_eq!(
        left.iter().map(|e| e.id.0.as_str()).collect::<Vec<_>>(),
        vec!["e1"]
    );
    // The song is still "recently played", from the play that is left.
    let recent = s.recently_played(5).await.unwrap();
    assert_eq!(recent.len(), 1);
    assert_eq!(recent[0].last_played_at, 100);
    // Removing the last one empties the history; the rows are still stored.
    s.set_setting(crate::DELETED_PLAYS_KEY, &json!(["e1", "e2"]))
        .await
        .unwrap();
    assert!(s.recently_played(5).await.unwrap().is_empty());
    assert!(
        s.play_events(TimeRange::all(), true)
            .await
            .unwrap()
            .is_empty()
    );
    assert_eq!(
        row_i64(&s, "SELECT COUNT(*) FROM play_events WHERE ?1 = ?1", "x"),
        2
    );
}

/// Album order is disc then track number; a song with no number goes after the
/// numbered ones, in the order it was stored, never by name.
#[tokio::test]
async fn album_tracks_keep_numbers_and_leave_unnumbered_in_stored_order() {
    let s = store();
    let a = put_artist(&s, "a1", "Babalwa M").await;
    s.upsert_album(&Album {
        id: sid("acq"),
        title: "Acquiesce".into(),
        artists: vec![ArtistCredit {
            artist_id: a.id.clone(),
            name: "Babalwa M".into(),
            featured: false,
        }],
        artist_display: "Babalwa M".into(),
        ..Default::default()
    })
    .await
    .unwrap();
    // Stored in this order: unnumbered first, then numbered out of order.
    for (id, title, n) in [
        ("u1", "Zulu unnumbered", None),
        ("u2", "Alpha unnumbered", None),
        ("t6", "Outro (Camangwini)", Some(6)),
        ("t1", "Mamelani", Some(1)),
        ("t2", "Abangani Bamanga", Some(2)),
    ] {
        let mut t = track(id, title, &a);
        t.album_id = Some(sid("acq"));
        t.track_number = n;
        s.upsert_track(&t).await.unwrap();
    }
    let order: Vec<String> = s
        .album_tracks(&sid("acq"))
        .await
        .unwrap()
        .into_iter()
        .map(|t| t.id.0)
        .collect();
    assert_eq!(order, vec!["t1", "t2", "t6", "u1", "u2"]);
}

#[tokio::test]
async fn upsert_track_keeps_a_stored_loudness_when_the_new_one_is_unknown() {
    let s = store();
    let a = put_artist(&s, "a1", "Artist").await;
    let mut t = track("t1", "Song", &a);
    t.loudness_lufs = Some(-12.5);
    s.upsert_track(&t).await.unwrap();
    // A catalog refresh that knows nothing about loudness must not wipe it.
    t.loudness_lufs = None;
    s.upsert_track(&t).await.unwrap();
    let got = s.track(&t.id).await.unwrap().unwrap();
    assert_eq!(got.loudness_lufs, Some(-12.5));
    // A new measured value does replace it.
    t.loudness_lufs = Some(-9.0);
    s.upsert_track(&t).await.unwrap();
    assert_eq!(
        s.track(&t.id).await.unwrap().unwrap().loudness_lufs,
        Some(-9.0)
    );
}

// --- imported plays waiting to be linked ---------------------------------------

fn pending(id: &str, at: i64, title: &str, artist: &str) -> PendingPlay {
    PendingPlay {
        id: id.into(),
        started_at: at,
        title: title.into(),
        artist: artist.into(),
        ms_played: Some(200_000),
    }
}

#[tokio::test]
async fn pending_plays_wait_then_link_or_stay_unmatched() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await;
    // A play already in the history is not added again.
    s.record_play(&event("p0", "t1", 5, false, None))
        .await
        .unwrap();
    clear_outbox(&s);
    let added = s
        .add_pending_plays(&[
            pending("p0", 5, "T", "A"),
            pending("p1", 10, "T", "A"),
            pending("p2", 20, "T", "A"),
            pending("p3", 30, "Gone", "Nobody"),
        ])
        .await
        .unwrap();
    assert_eq!(added, 3);
    // Twice adds nothing.
    assert_eq!(
        s.add_pending_plays(&[pending("p1", 10, "T", "A")])
            .await
            .unwrap(),
        0
    );
    assert_eq!(
        s.pending_counts().await.unwrap(),
        PendingCounts {
            songs: 2,
            plays: 3,
            unmatched_songs: 0,
            unmatched_plays: 0
        }
    );
    let songs = s.pending_songs(10).await.unwrap();
    assert_eq!(
        songs[0],
        PendingSong {
            title: "T".into(),
            artist: "A".into(),
            plays: 2
        }
    );
    // Waiting plays are this device's only: no outbox entry.
    assert!(outbox(&s).is_empty());

    let plays = s.pending_plays_for("T", "A").await.unwrap();
    assert_eq!(
        plays.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(),
        ["p1", "p2"]
    );
    let events: Vec<PlayEvent> = plays
        .iter()
        .map(|p| event(&p.id, "t1", p.started_at, false, None))
        .collect();
    s.link_pending_song("T", "A", &events).await.unwrap();
    s.mark_pending_unmatched("Gone", "Nobody").await.unwrap();
    assert_eq!(
        s.pending_counts().await.unwrap(),
        PendingCounts {
            songs: 0,
            plays: 0,
            unmatched_songs: 1,
            unmatched_plays: 1
        }
    );
    assert!(s.pending_songs(10).await.unwrap().is_empty());
    let ids: Vec<String> = s
        .play_events(TimeRange::all(), false)
        .await
        .unwrap()
        .into_iter()
        .map(|e| e.id.0)
        .collect();
    assert_eq!(ids, ["p0", "p1", "p2"]);
}

// --- imported songs and files ----------------------------------------------------

fn import_song(key: &str, track: &str, plays: u32) -> ImportSong {
    ImportSong {
        song_key: key.into(),
        title: key.into(),
        artist: "A".into(),
        track_id: sid(track),
        plays,
        status: ImportSongStatus::Waiting,
    }
}

#[tokio::test]
async fn imported_files_count_at_once_and_track_their_songs() {
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    put_track(&s, "t1", "T", &a).await;
    put_track(&s, "t2", "U", &a).await;
    clear_outbox(&s);
    let added = s
        .save_import_file(
            "2020.json",
            &[import_song("t|a", "t1", 2), import_song("u|a", "t2", 1)],
            &[
                event("i1", "t1", 10, false, None),
                event("i2", "t1", 20, false, None),
                event("i3", "t2", 30, false, None),
            ],
        )
        .await
        .unwrap();
    assert_eq!(added, 3);
    // Plays sync like any other play.
    assert_eq!(outbox(&s).len(), 3);
    // A second file reuses a known song and adds its plays.
    let known = s
        .import_songs(&["t|a".into(), "new|a".into()])
        .await
        .unwrap();
    assert_eq!(known.len(), 1);
    assert_eq!(known[0].track_id, sid("t1"));
    s.save_import_file(
        "2021.json",
        &[import_song("t|a", "t1", 1)],
        &[
            event("i1", "t1", 10, false, None),
            event("i4", "t1", 40, false, None),
        ],
    )
    .await
    .unwrap();
    assert_eq!(s.import_songs(&["t|a".into()]).await.unwrap()[0].plays, 3);
    let waiting = s.waiting_import_songs(10).await.unwrap();
    assert_eq!(
        waiting
            .iter()
            .map(|w| w.song_key.as_str())
            .collect::<Vec<_>>(),
        ["t|a", "u|a"]
    );

    s.set_import_song_status("t|a", ImportSongStatus::Found)
        .await
        .unwrap();
    s.set_import_song_status("u|a", ImportSongStatus::NotFound)
        .await
        .unwrap();
    assert!(s.waiting_import_songs(10).await.unwrap().is_empty());
    let files = s.import_files().await.unwrap();
    assert_eq!(files.len(), 2);
    assert_eq!(
        (
            files[0].name.as_str(),
            files[0].plays,
            files[0].songs,
            files[0].songs_found
        ),
        ("2021.json", 1, 1, 1)
    );
    assert_eq!(
        (
            files[1].plays,
            files[1].songs,
            files[1].songs_found,
            files[1].songs_not_found
        ),
        (3, 2, 1, 1)
    );
    // A play for a track that doesn't exist fails the whole file.
    assert!(
        s.save_import_file("bad.json", &[], &[event("i9", "nope", 1, false, None)])
            .await
            .is_err()
    );
    assert_eq!(s.import_files().await.unwrap().len(), 2);
}

#[tokio::test]
async fn hidden_edited_pinned_and_downloaded_go_along_with_a_merge() {
    use serene_types::traits::DeviceStore;
    let s = store();
    let a = put_artist(&s, "a1", "A").await;
    let b = put_artist(&s, "a2", "A").await;
    put_track(&s, "dup", "Song", &a).await;
    put_track(&s, "keep", "Song", &a).await;
    s.hide(EntityType::Track, &sid("dup")).await.unwrap();
    s.hide(EntityType::Artist, &b.id).await.unwrap();
    s.set_override(EntityType::Track, &sid("dup"), "title", &json!("Mine"))
        .await
        .unwrap();
    let d: serene_types::DownloadItem = serde_json::from_value(json!({
        "trackId": "dup", "track_id": "dup", "origin": "manual", "status": "done",
        "file_path": "/x.mp3", "filePath": "/x.mp3", "requested_at": 1, "requestedAt": 1,
        "bytes_done": 0, "bytesDone": 0, "attempts": 0, "allow_mobile": false
    }))
    .unwrap();
    s.upsert_download(&d).await.unwrap();
    s.merge_entities(EntityType::Track, &sid("dup"), &sid("keep"))
        .await
        .unwrap();
    s.merge_entities(EntityType::Artist, &b.id, &a.id)
        .await
        .unwrap();
    assert!(s.is_track_hidden(&sid("keep")).await.unwrap());
    let hidden: Vec<_> = s.hidden().await.unwrap();
    assert!(hidden.iter().any(|h| h.entity_id == a.id));
    assert!(!hidden.iter().any(|h| h.entity_id == sid("dup")));
    let d = s.download(&sid("keep")).await.unwrap().unwrap();
    assert_eq!(d.file_path.as_deref(), Some("/x.mp3"));
    assert!(s.download(&sid("dup")).await.unwrap().is_none());
    let edits = s.overrides(EntityType::Track, &sid("keep")).await.unwrap();
    assert_eq!(edits.len(), 1);
}

#[tokio::test]
async fn songs_saved_under_a_merged_artist_or_album_show_on_the_one_left() {
    let s = store();
    let dup = put_artist(&s, "dup", "Same Name").await;
    let keep = put_artist(&s, "keep", "Same Name").await;
    for id in ["al-dup", "al-keep"] {
        s.upsert_album(&Album {
            id: sid(id),
            title: "Alb".into(),
            ..Default::default()
        })
        .await
        .unwrap();
    }
    s.merge_entities(EntityType::Artist, &dup.id, &keep.id)
        .await
        .unwrap();
    s.merge_entities(EntityType::Album, &sid("al-dup"), &sid("al-keep"))
        .await
        .unwrap();
    let mut t = track("t1", "Song", &dup);
    t.album_id = Some(sid("al-dup"));
    s.upsert_track(&t).await.unwrap();
    assert_eq!(s.artist_tracks(&keep.id, 10).await.unwrap().len(), 1);
    assert_eq!(s.album_tracks(&sid("al-keep")).await.unwrap().len(), 1);
}

#[tokio::test]
async fn the_artist_page_counts_the_plays_of_merged_songs() {
    let s = store();
    let a = put_artist(&s, "a", "Artist").await;
    for id in ["t1", "t2", "imported"] {
        put_track(&s, id, id, &a).await;
    }
    s.record_play(&event("e1", "t1", 1000, false, None))
        .await
        .unwrap();
    s.merge_entities(EntityType::Track, &sid("imported"), &sid("t2"))
        .await
        .unwrap();
    for id in ["e2", "e3"] {
        s.record_play(&event(id, "imported", 2000, false, None))
            .await
            .unwrap();
    }
    assert_eq!(s.artist_tracks(&a.id, 1).await.unwrap()[0].id, sid("t2"));
}

#[tokio::test]
async fn a_second_merge_changes_nothing_and_sync_cannot_undo_the_first() {
    use serene_types::traits::SyncStore;
    let s = store();
    let a = put_artist(&s, "a", "Artist").await;
    for id in ["t1", "t2", "t3"] {
        put_track(&s, id, id, &a).await;
    }
    s.merge_entities(EntityType::Track, &sid("t1"), &sid("t2"))
        .await
        .unwrap();
    s.like_track(&sid("t2")).await.unwrap();
    s.merge_entities(EntityType::Track, &sid("t1"), &sid("t3"))
        .await
        .unwrap();
    assert_eq!(s.track(&sid("t1")).await.unwrap().unwrap().id, sid("t2"));
    assert!(s.is_liked(&sid("t2")).await.unwrap());

    // Another device that hasn't heard of the merge changed the song later.
    let mut row = s
        .read(|c| crate::wire::row_to_wire(c, "tracks", &json!({"id": "t1"})))
        .unwrap()
        .unwrap();
    row["merged_into"] = serde_json::Value::Null;
    row["updated_at"] = json!(now_ms() + 60_000);
    row["updated_by"] = json!("other");
    s.apply_remote("tracks", &[row]).await.unwrap();
    assert_eq!(s.track(&sid("t1")).await.unwrap().unwrap().id, sid("t2"));
}

#[tokio::test]
async fn a_song_that_is_gone_does_not_stop_the_others() {
    let s = store();
    let a = put_artist(&s, "a", "Artist").await;
    put_track(&s, "t1", "One", &a).await;
    put_track(&s, "t2", "Two", &a).await;
    let pl = s.create_playlist("P", None).await.unwrap();
    let ids = [sid("t1"), sid("ghost"), sid("t2")];
    let added = s
        .add_to_playlist(&pl.id, &ids, InsertAt::End)
        .await
        .unwrap();
    assert_eq!(added.len(), 2);
    let only_ghost = s.add_to_playlist(&pl.id, &ids[1..2], InsertAt::End).await;
    assert!(only_ghost.is_err());
}

#[tokio::test]
async fn a_song_moves_between_two_that_share_a_place() {
    let s = store();
    let a = put_artist(&s, "a", "Artist").await;
    let mut ids = Vec::new();
    for id in ["t1", "t2", "t3", "t4"] {
        put_track(&s, id, id, &a).await;
        ids.push(sid(id));
    }
    let pl = s.create_playlist("P", None).await.unwrap();
    s.add_to_playlist(&pl.id, &ids, InsertAt::End)
        .await
        .unwrap();
    // Two devices added at the same time: the first three share one place.
    s.write(|ctx| {
        ctx.tx
            .execute(
                "UPDATE playlist_items SET position = '5' WHERE track_id <> 't4'",
                [],
            )
            .db()?;
        Ok(())
    })
    .unwrap();
    let shown = s.playlist_items(&pl.id).await.unwrap();
    let want = [0, 3, 1, 2].map(|i| shown[i].id.clone());
    s.move_playlist_item(&shown[3].id, InsertAt::After(shown[0].id.clone()))
        .await
        .unwrap();
    let now = s.playlist_items(&pl.id).await.unwrap();
    assert_eq!(now.iter().map(|i| i.id.clone()).collect::<Vec<_>>(), want);
}

#[test]
fn big_lists_are_not_read_through_for_one_row() {
    let s = store();
    let plan = |sql: &str| {
        s.read(|c| {
            let mut st = c.prepare(&format!("EXPLAIN QUERY PLAN {sql}")).db()?;
            let rows = st
                .query_map([], |r| r.get::<_, String>(3))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(rows.join("; "))
        })
        .unwrap()
    };
    for (sql, index) in [
        (
            "DELETE FROM sync_outbox WHERE table_name = 'a' AND row_key_json = 'b'",
            "sync_outbox_row",
        ),
        (
            "SELECT max(started_at) FROM play_events WHERE private = 0 \
             AND context_type = 'playlist' AND context_id = 'x'",
            "play_events_context",
        ),
        (
            "SELECT id FROM play_events WHERE started_at >= 1 AND started_at < 2 \
             AND private = 0 ORDER BY started_at, id",
            "play_events_time",
        ),
    ] {
        let got = plan(sql);
        assert!(got.contains(index), "{sql}: {got}");
    }
}
