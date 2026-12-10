//! Integration tests for `CatalogService` over the in-memory fakes.

use serde_json::json;
use serene_catalog::CatalogService;
use serene_types::fakes::{FakeBundle, data, plugins};
use serene_types::traits::{Catalog, LibraryStore, SyncStore};
use serene_types::*;
use std::sync::Arc;

const A: &str = "p.a";
const B: &str = "p.b";

fn setup() -> (CatalogService, FakeBundle) {
    let b = FakeBundle::empty();
    let c = CatalogService::new(b.store.clone(), b.sources.clone());
    (c, b)
}

fn sample_setup() -> (CatalogService, FakeBundle) {
    let b = FakeBundle::sample();
    let c = CatalogService::new(b.store.clone(), b.sources.clone());
    (c, b)
}

fn pt(id: &str, title: &str, artist: &str, dur: Option<u64>) -> ProviderTrack {
    ProviderTrack {
        id: id.into(),
        title: title.into(),
        artists: vec![ProviderArtistRef {
            id: Some(format!("ar-{artist}")),
            name: artist.into(),
            mbid: None,
        }],
        duration_ms: dur,
        ..Default::default()
    }
}

fn tref(plugin: &str, track: ProviderTrack) -> ProviderTrackRef {
    ProviderTrackRef {
        plugin_id: plugin.into(),
        track,
    }
}

fn art(url: &str, size: u32) -> Vec<Artwork> {
    vec![Artwork {
        url: url.into(),
        width: Some(size),
        height: Some(size),
    }]
}

async fn link_of(b: &FakeBundle, id: &SereneId, plugin: &str) -> ProviderLink {
    b.store
        .provider_links(EntityType::Track, id)
        .await
        .unwrap()
        .into_iter()
        .find(|l| l.plugin_id == plugin)
        .expect("link")
}

#[tokio::test]
async fn isrc_links_two_providers_to_one_id() {
    let (c, b) = setup();
    let mut t1 = pt("a1", "Song One", "Artist X", Some(200_000));
    t1.isrc = Some("GB-ABC-12-34567".into());
    let mut t2 = pt(
        "b1",
        "Song One (Remastered 2011)",
        "Artist X",
        Some(230_000),
    );
    t2.isrc = Some("gbabc1234567".into());
    let x = c.ingest_track(&tref(A, t1)).await.unwrap();
    let y = c.ingest_track(&tref(B, t2)).await.unwrap();
    assert_eq!(x.id, y.id);
    assert_eq!(y.isrc.as_deref(), Some("GBABC1234567"));
    let l = link_of(&b, &x.id, B).await;
    assert_eq!(l.match_method, MatchMethod::Isrc);
    assert_eq!(l.confidence, 1.0);
}

#[tokio::test]
async fn mbid_links_when_nothing_else_matches() {
    let (c, b) = setup();
    let mbid = "9d4f5a6b-3c4d-4e5f-a061-00000000c001";
    let mut t1 = pt("a1", "Song Two", "Artist Y", Some(100_000));
    t1.mbid = Some(mbid.into());
    let mut t2 = pt("b1", "Totally Different Title", "Other Name", Some(300_000));
    t2.mbid = Some(mbid.to_uppercase());
    let x = c.ingest_track(&tref(A, t1)).await.unwrap();
    let y = c.ingest_track(&tref(B, t2)).await.unwrap();
    assert_eq!(x.id, y.id);
    assert_eq!(link_of(&b, &x.id, B).await.match_method, MatchMethod::Mbid);
}

#[tokio::test]
async fn fuzzy_links_within_three_seconds_not_at_five() {
    let (c, b) = setup();
    let x = c
        .ingest_track(&tref(A, pt("a1", "Song Three", "Artist Z", Some(200_000))))
        .await
        .unwrap();
    let near = c
        .ingest_track(&tref(
            B,
            pt("b1", "Song Three (feat. Guest)", "artist z", Some(202_900)),
        ))
        .await
        .unwrap();
    assert_eq!(x.id, near.id);
    let l = link_of(&b, &x.id, B).await;
    assert_eq!(l.match_method, MatchMethod::Fuzzy);
    assert!(l.confidence > 0.75 && l.confidence < 1.0);
    let far = c
        .ingest_track(&tref(B, pt("b2", "Song Three", "Artist Z", Some(205_000))))
        .await
        .unwrap();
    assert_ne!(x.id, far.id);
}

#[tokio::test]
async fn missing_length_needs_exact_title_and_has_low_confidence() {
    let (c, b) = setup();
    let x = c
        .ingest_track(&tref(A, pt("a1", "Song Four", "Artist W", None)))
        .await
        .unwrap();
    let same = c
        .ingest_track(&tref(B, pt("b1", "Song Four", "Artist W", Some(180_000))))
        .await
        .unwrap();
    assert_eq!(x.id, same.id);
    let l = link_of(&b, &x.id, B).await;
    assert!(l.confidence <= 0.75);
    let slight = c
        .ingest_track(&tref(B, pt("b2", "Song Fourr", "Artist W", Some(180_000))))
        .await
        .unwrap();
    assert_ne!(x.id, slight.id);
}

#[tokio::test]
async fn live_and_remix_versions_stay_separate() {
    let (c, _b) = setup();
    let studio = c
        .ingest_track(&tref(A, pt("a1", "Song Five", "Artist V", Some(200_000))))
        .await
        .unwrap();
    for (i, title) in [
        "Song Five (Live)",
        "Song Five - Club Remix",
        "Song Five (Acoustic)",
    ]
    .iter()
    .enumerate()
    {
        let other = c
            .ingest_track(&tref(
                B,
                pt(&format!("b{i}"), title, "Artist V", Some(200_000)),
            ))
            .await
            .unwrap();
        assert_ne!(studio.id, other.id, "{title}");
    }
}

#[tokio::test]
async fn ingest_is_idempotent() {
    let (c, b) = setup();
    let item = tref(A, pt("a1", "Song Six", "Artist U", Some(200_000)));
    let x = c.ingest_track(&item).await.unwrap();
    let y = c.ingest_track(&item).await.unwrap();
    assert_eq!(x.id, y.id);
    assert_eq!(x.artists[0].artist_id, y.artists[0].artist_id);
    let links = b
        .store
        .provider_links(EntityType::Track, &x.id)
        .await
        .unwrap();
    assert_eq!(links.len(), 1);
    let found = b
        .store
        .find_by_provider(EntityType::Track, A, "a1")
        .await
        .unwrap();
    assert_eq!(found, Some(x.id));
}

fn two_provider_tracks() -> (ProviderTrackRef, ProviderTrackRef) {
    let mut a = pt("a1", "Song Seven", "Artist T", Some(200_000));
    a.isrc = Some("GBABC7700001".into());
    a.artwork = art("art-a", 600);
    a.genres = vec!["pop".into()];
    let mut b = pt("b1", "Song Seven", "Artist T", Some(200_000));
    b.isrc = Some("GBABC7700001".into());
    b.artwork = art("art-b", 1200);
    b.credits = vec![Credit {
        name: "Writer W".into(),
        role: "writer".into(),
        detail: None,
        mbid: None,
    }];
    (tref(A, a), tref(B, b))
}

#[tokio::test]
async fn per_field_priority_and_reorder_on_next_read() {
    let (c, b) = setup();
    c.set_provider_priority(ProviderPriority {
        default_order: vec![A.into(), B.into()],
        per_field: [("credits".to_string(), vec![B.to_string()])].into(),
    })
    .await
    .unwrap();
    let (ta, tb) = two_provider_tracks();
    c.ingest_track(&ta).await.unwrap();
    let t = c.ingest_track(&tb).await.unwrap();
    // artwork from A (default order), credits from B (per-field), genres from A.
    assert_eq!(t.artwork_url.as_deref(), Some("art-a"));
    assert_eq!(t.credits.len(), 1);
    assert_eq!(t.genres, vec!["pop"]);

    // B first now: artwork comes from B on the next read.
    c.set_provider_priority(ProviderPriority {
        default_order: vec![B.into(), A.into()],
        per_field: Default::default(),
    })
    .await
    .unwrap();
    let again = c.track(&t.id).await.unwrap().unwrap();
    assert_eq!(again.artwork_url.as_deref(), Some("art-b"));
    assert_eq!(again.credits.len(), 1);
    assert_eq!(again.genres, vec!["pop"]);
    // The stored row was re-merged too.
    let row = b.store.track(&t.id).await.unwrap().unwrap();
    assert_eq!(row.artwork_url.as_deref(), Some("art-b"));
}

#[tokio::test]
async fn default_priority_is_musicbrainz_first() {
    let (c, _b) = setup();
    let p = c.provider_priority().await.unwrap();
    assert_eq!(p.default_order[0], "serene.musicbrainz");
    assert_eq!(p.default_order[1], "serene.deezer");
    assert_eq!(p.default_order.last().unwrap(), "serene.ytmusic");
}

#[tokio::test]
async fn priority_uses_the_schema_setting_shape() {
    let (c, b) = setup();
    // The shape 0001_initial.sql seeds: an array plus a separate per-field object.
    b.store
        .set_setting(
            "catalog.provider_priority",
            &serde_json::json!(["serene.deezer", "serene.musicbrainz"]),
        )
        .await
        .unwrap();
    b.store
        .set_setting(
            "catalog.provider_priority_by_field",
            &serde_json::json!({"artwork": ["serene.itunes"]}),
        )
        .await
        .unwrap();
    let p = c.provider_priority().await.unwrap();
    assert_eq!(p.default_order, vec!["serene.deezer", "serene.musicbrainz"]);
    assert_eq!(p.per_field["artwork"], vec!["serene.itunes"]);

    // Saving writes the same two keys back in that shape.
    c.set_provider_priority(p.clone()).await.unwrap();
    let order = b.store.setting("catalog.provider_priority").await.unwrap();
    assert_eq!(
        order,
        Some(serde_json::json!(["serene.deezer", "serene.musicbrainz"]))
    );
    assert_eq!(c.provider_priority().await.unwrap(), p);
}

#[tokio::test]
async fn search_returns_one_merged_entry_with_cover_and_credits() {
    let (c, _b) = setup();
    let r = c
        .search("Neon Tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    let hits: Vec<&Track> = r
        .tracks
        .iter()
        .filter(|t| t.title == "Neon Tides")
        .collect();
    assert_eq!(
        hits.len(),
        1,
        "titles: {:?}",
        r.tracks.iter().map(|t| &t.title).collect::<Vec<_>>()
    );
    let t = hits[0];
    assert!(t.artwork_url.is_some());
    assert!(!t.credits.is_empty(), "credits from MusicBrainz");
    assert!(t.isrc.is_some());
    // The live version of the fake source is its own entry.
    assert!(r.tracks.iter().any(|x| x.title == "Neon Tides (Live)"));
    // Searching again finds the same ids.
    let r2 = c
        .search("Neon Tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    assert_eq!(
        r.tracks.iter().map(|t| &t.id).collect::<Vec<_>>(),
        r2.tracks.iter().map(|t| &t.id).collect::<Vec<_>>()
    );
}

#[tokio::test]
async fn search_honours_kinds_and_limit() {
    let (c, _b) = setup();
    let r = c
        .search("Nova Lights", &[SearchKind::Artist], 1)
        .await
        .unwrap();
    assert!(r.tracks.is_empty() && r.albums.is_empty() && r.playlists.is_empty());
    assert_eq!(r.artists.len(), 1);
    let r = c
        .search("chill picks", &[SearchKind::Playlist], 5)
        .await
        .unwrap();
    assert_eq!(r.playlists.len(), 1);
    assert_eq!(r.playlists[0].plugin_id, data::PLUGIN_DEEZER);
}

#[tokio::test]
async fn failing_plugin_is_skipped() {
    let (c, b) = setup();
    b.runtime
        .fail_plugin(data::PLUGIN_DEEZER, PluginErrorCode::Timeout);
    let r = c
        .search("Neon Tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    assert!(r.tracks.iter().any(|t| t.title == "Neon Tides"));
}

#[tokio::test]
async fn hidden_track_and_blocked_artist_are_filtered() {
    let (c, b) = setup();
    let r = c
        .search("Neon Tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    let t = r
        .tracks
        .iter()
        .find(|t| t.title == "Neon Tides")
        .unwrap()
        .clone();
    b.store.hide(EntityType::Track, &t.id).await.unwrap();
    let r = c
        .search("Neon Tides", &[SearchKind::Track], 20)
        .await
        .unwrap();
    assert!(r.tracks.iter().all(|x| x.id != t.id));
    b.store.unhide(EntityType::Track, &t.id).await.unwrap();

    let all = c.search("Nova Lights", &[], 20).await.unwrap();
    let artist = all
        .artists
        .iter()
        .find(|a| a.name == "Nova Lights")
        .unwrap()
        .clone();
    assert!(!all.tracks.is_empty());
    b.store.hide(EntityType::Artist, &artist.id).await.unwrap();
    let r = c.search("Nova Lights", &[], 20).await.unwrap();
    assert!(r.artists.iter().all(|a| a.id != artist.id));
    assert!(
        r.tracks
            .iter()
            .all(|t| t.artists.iter().all(|x| x.artist_id != artist.id))
    );
    assert!(
        r.albums
            .iter()
            .all(|a| a.artists.iter().all(|x| x.artist_id != artist.id))
    );
}

#[tokio::test]
async fn search_works_offline_from_the_store() {
    let (c, b) = sample_setup();
    for p in [
        data::PLUGIN_DEEZER,
        data::PLUGIN_MUSICBRAINZ,
        data::PLUGIN_TEST_SOURCE,
    ] {
        b.runtime.fail_plugin(p, PluginErrorCode::Network);
    }
    let r = c
        .search("Velvet Weather", &[SearchKind::Track], 10)
        .await
        .unwrap();
    assert!(r.tracks.iter().any(|t| t.id.as_str() == data::TRACK_10));
}

#[tokio::test]
async fn override_wins_and_clear_brings_provider_value_back() {
    let (c, b) = setup();
    let mut a = pt("a1", "Song Eight", "Artist S", Some(200_000));
    a.release_date = Some("2020-05-01".into());
    let t = c.ingest_track(&tref(A, a)).await.unwrap();

    c.set_override(EntityType::Track, &t.id, "title", json!("My Title"))
        .await
        .unwrap();
    assert_eq!(c.track(&t.id).await.unwrap().unwrap().title, "My Title");
    // The stored row holds the override too (search sees it).
    assert_eq!(
        b.store.track(&t.id).await.unwrap().unwrap().title,
        "My Title"
    );
    // A later ingest of the same item does not undo it.
    let again = c
        .ingest_track(&tref(A, pt("a1", "Song Eight", "Artist S", Some(200_000))))
        .await
        .unwrap();
    assert_eq!(again.title, "My Title");
    assert_eq!(
        c.overrides(EntityType::Track, &t.id).await.unwrap().len(),
        1
    );

    c.clear_override(EntityType::Track, &t.id, "title")
        .await
        .unwrap();
    assert_eq!(c.track(&t.id).await.unwrap().unwrap().title, "Song Eight");
    assert_eq!(
        b.store.track(&t.id).await.unwrap().unwrap().title,
        "Song Eight"
    );
    assert!(
        c.overrides(EntityType::Track, &t.id)
            .await
            .unwrap()
            .is_empty()
    );
}

#[tokio::test]
async fn override_on_album_and_artist() {
    let (c, _b) = setup();
    let t = c
        .ingest_track(&tref(A, {
            let mut x = pt("a1", "Song Nine", "Artist R", Some(200_000));
            x.album = Some(ProviderAlbumRef {
                id: Some("al1".into()),
                title: "Album Nine".into(),
                ..Default::default()
            });
            x
        }))
        .await
        .unwrap();
    let album_id = t.album_id.clone().unwrap();
    c.set_override(EntityType::Album, &album_id, "label", json!("My Label"))
        .await
        .unwrap();
    c.set_override(
        EntityType::Artist,
        &t.artists[0].artist_id,
        "bio",
        json!("hello"),
    )
    .await
    .unwrap();
    let detail = c.album(&album_id).await.unwrap().unwrap();
    assert_eq!(detail.album.label.as_deref(), Some("My Label"));
    let artist = c.artist(&t.artists[0].artist_id).await.unwrap().unwrap();
    assert_eq!(artist.artist.bio.as_deref(), Some("hello"));
}

#[tokio::test]
async fn bad_overrides_are_rejected() {
    let (c, _b) = setup();
    let t = c
        .ingest_track(&tref(A, pt("a1", "Song Ten", "Artist Q", Some(200_000))))
        .await
        .unwrap();
    for (field, value) in [
        ("nope", json!("x")),
        ("id", json!("x")),
        ("created_at", json!(1)),
        ("title", json!(5)),
        ("title", json!("")),
        ("bpm", json!("fast")),
        ("genres", json!("pop")),
        ("release_date", json!("last week")),
    ] {
        let err = c
            .set_override(EntityType::Track, &t.id, field, value.clone())
            .await
            .unwrap_err();
        assert!(
            matches!(err, SereneError::InvalidInput(_)),
            "{field}={value}: {err:?}"
        );
    }
    assert!(
        c.overrides(EntityType::Track, &t.id)
            .await
            .unwrap()
            .is_empty()
    );
    let missing = SereneId::new();
    let err = c
        .set_override(EntityType::Track, &missing, "title", json!("x"))
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::NotFound(_)));
    let err = c
        .clear_override(EntityType::Track, &missing, "title")
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::NotFound(_)));
}

#[tokio::test]
async fn album_page_fetches_tracks_from_providers() {
    let (c, b) = setup();
    let pa = plugins::provider_album(data::PLUGIN_DEEZER, 0, false).unwrap();
    assert!(pa.tracks.is_none());
    let album = c.ingest_album(data::PLUGIN_DEEZER, &pa).await.unwrap();
    assert!(b.store.album_tracks(&album.id).await.unwrap().is_empty());
    let detail = c.album(&album.id).await.unwrap().unwrap();
    assert_eq!(detail.tracks.len(), 5);
    assert!(
        detail
            .tracks
            .iter()
            .all(|t| t.album_id.as_ref() == Some(&album.id))
    );
    assert_eq!(detail.tracks[0].title, "Neon Tides");
    // The second open does not call the plugin again.
    let calls = b.runtime.call_count(data::PLUGIN_DEEZER);
    c.album(&album.id).await.unwrap().unwrap();
    assert_eq!(b.runtime.call_count(data::PLUGIN_DEEZER), calls);
    assert!(c.album(&SereneId::new()).await.unwrap().is_none());
}

#[tokio::test]
async fn artist_page_has_albums_top_tracks_and_similar() {
    let (c, _b) = setup();
    let pa = plugins::provider_artist(data::PLUGIN_DEEZER, 0, false).unwrap();
    let artist = c.ingest_artist(data::PLUGIN_DEEZER, &pa).await.unwrap();
    let page = c.artist(&artist.id).await.unwrap().unwrap();
    assert!(!page.albums.is_empty());
    assert!(!page.top_tracks.is_empty());
    assert!(!page.similar.is_empty());
    assert!(page.similar.iter().all(|a| a.id != artist.id));
}

#[tokio::test]
async fn remote_playlist_ingests_tracks() {
    let (c, _b) = setup();
    let p = c
        .remote_playlist(data::PLUGIN_DEEZER, "dz-pl1")
        .await
        .unwrap();
    assert_eq!(p.tracks.len(), 4);
    assert!(matches!(
        c.remote_playlist(data::PLUGIN_DEEZER, "nope")
            .await
            .unwrap_err(),
        SereneError::NotFound(_)
    ));
}

#[tokio::test]
async fn enrich_adds_credits_and_isrc_from_metadata_providers() {
    let (c, _b) = setup();
    let src = plugins::provider_track(data::PLUGIN_TEST_SOURCE, 0, false).unwrap();
    let t = c
        .ingest_track(&tref(data::PLUGIN_TEST_SOURCE, src))
        .await
        .unwrap();
    assert!(t.credits.is_empty() && t.isrc.is_none());
    let e = c.enrich_track(&t.id).await.unwrap();
    assert_eq!(e.id, t.id);
    assert!(!e.credits.is_empty());
    assert!(e.isrc.is_some());
    assert!(!e.genres.is_empty());
    assert!(matches!(
        c.enrich_track(&SereneId::new()).await.unwrap_err(),
        SereneError::NotFound(_)
    ));
}

#[tokio::test]
async fn related_similar_and_new_releases() {
    let (c, _b) = sample_setup();
    let id = SereneId::from(data::TRACK_01);
    let related = c.related_tracks(&id, 5).await.unwrap();
    assert!(!related.is_empty() && related.len() <= 5);
    assert!(related.iter().all(|t| t.id != id));
    let similar = c
        .similar_artists(&SereneId::from(data::ARTIST_NOVA), 5)
        .await
        .unwrap();
    assert!(!similar.is_empty());
    let nr = c
        .new_releases(&[SereneId::from(data::ARTIST_NOVA)], "2000-01-01")
        .await
        .unwrap();
    assert!(!nr.is_empty());
    assert!(
        nr.windows(2)
            .all(|w| w[0].release_date >= w[1].release_date)
    );
    let none = c
        .new_releases(&[SereneId::from(data::ARTIST_NOVA)], "2999-01-01")
        .await
        .unwrap();
    assert!(none.is_empty());
}

#[tokio::test]
async fn unchanged_reads_do_not_rewrite_rows() {
    let (c, b) = setup();
    let t = c
        .ingest_track(&tref(A, pt("a1", "Song Eleven", "Artist P", Some(200_000))))
        .await
        .unwrap();
    let before = b.store.outbox_len().await.unwrap();
    for _ in 0..3 {
        c.track(&t.id).await.unwrap().unwrap();
    }
    c.set_provider_priority(ProviderPriority::default())
        .await
        .unwrap();
    let before_prio = b.store.outbox_len().await.unwrap();
    c.track(&t.id).await.unwrap().unwrap();
    assert_eq!(
        before,
        before_prio - 2,
        "only the two priority settings were written"
    );
    assert_eq!(b.store.outbox_len().await.unwrap(), before_prio);
    let _: Arc<dyn LibraryStore> = b.store.clone();
}

#[tokio::test]
async fn artist_without_photo_gets_one_when_page_opens() {
    let (c, _b) = setup();
    let pa = plugins::provider_artist(data::PLUGIN_DEEZER, 0, false).unwrap();
    // Ingested the way a track credit is: name only, no photo.
    let bare = ProviderArtist {
        artwork: vec![],
        ..pa.clone()
    };
    let artist = c.ingest_artist(data::PLUGIN_DEEZER, &bare).await.unwrap();
    assert!(artist.artwork_url.is_none());
    let page = c.artist(&artist.id).await.unwrap().unwrap();
    if !pa.artwork.is_empty() {
        assert!(page.artist.artwork_url.is_some(), "photo not filled");
    }
}

#[tokio::test]
async fn video_frame_never_replaces_cover_art() {
    let (c, _b) = setup();
    let mut yt = pt("y1", "Frame Song", "Artist Q", Some(200_000));
    yt.isrc = Some("GBXYZ1200001".into());
    yt.artwork = art("https://i.ytimg.com/vi/abc/maxresdefault.jpg", 1280);
    let mut dz = pt("d1", "Frame Song", "Artist Q", Some(200_000));
    dz.isrc = Some("GBXYZ1200001".into());
    dz.artwork = art("https://cdn-images.dzcdn.net/cover.jpg", 250);
    c.ingest_track(&tref("serene.ytmusic", yt)).await.unwrap();
    let t = c.ingest_track(&tref("serene.deezer", dz)).await.unwrap();
    assert_eq!(
        t.artwork_url.as_deref(),
        Some("https://cdn-images.dzcdn.net/cover.jpg")
    );
}

#[tokio::test]
async fn a_song_never_keeps_the_playlists_picture_as_its_cover() {
    let (c, b) = setup();
    let p = c
        .remote_playlist(data::PLUGIN_DEEZER, "dz-pl1")
        .await
        .unwrap();
    let Some(playlist_art) = p.artwork_url.clone() else {
        return; // the fake playlist has no picture: nothing to test
    };
    // A song that wrongly took the playlist's picture (an old row).
    let mut t = p.tracks[0].clone();
    t.artwork_url = Some(playlist_art.clone());
    b.store.upsert_track(&t).await.unwrap();
    let again = c
        .remote_playlist(data::PLUGIN_DEEZER, "dz-pl1")
        .await
        .unwrap();
    assert!(
        again
            .tracks
            .iter()
            .all(|x| x.artwork_url.as_deref() != Some(playlist_art.as_str())),
        "{:?}",
        again
            .tracks
            .iter()
            .map(|x| &x.artwork_url)
            .collect::<Vec<_>>()
    );
    let stored = b.store.track(&t.id).await.unwrap().unwrap();
    assert_ne!(stored.artwork_url.as_deref(), Some(playlist_art.as_str()));
}

#[tokio::test]
async fn search_album_without_a_cover_borrows_one_from_its_songs() {
    let (c, b) = setup();
    let mut album = Album {
        id: SereneId::from("al-nocover"),
        title: "Quiet Harbour Sessions".into(),
        artist_display: "Harbour Band".into(),
        ..Default::default()
    };
    album.created_at = 1;
    album.updated_at = 1;
    b.store.upsert_album(&album).await.unwrap();
    let mut t = Track {
        id: SereneId::from("tr-withcover"),
        title: "Harbour Song".into(),
        artist_display: "Harbour Band".into(),
        album_id: Some(album.id.clone()),
        album_title: Some(album.title.clone()),
        artwork_url: Some("https://img.example/harbour.jpg".into()),
        ..Default::default()
    };
    t.created_at = 1;
    t.updated_at = 1;
    b.store.upsert_track(&t).await.unwrap();
    let r = c
        .search("Quiet Harbour Sessions", &[SearchKind::Album], 10)
        .await
        .unwrap();
    let a = r
        .albums
        .iter()
        .find(|a| a.id == album.id)
        .expect("album found");
    assert_eq!(
        a.artwork_url.as_deref(),
        Some("https://img.example/harbour.jpg")
    );
}

#[tokio::test]
async fn feat_credits_are_split_out_of_the_title_once() {
    let (c, b) = setup();
    let t = c
        .ingest_track(&tref(
            A,
            pt(
                "f1",
                "Night Drive (feat. Lena Moon & Kai)",
                "Solo Act",
                Some(200_000),
            ),
        ))
        .await
        .unwrap();
    assert_eq!(t.title, "Night Drive");
    let names: Vec<&str> = t.artists.iter().map(|a| a.name.as_str()).collect();
    assert_eq!(names, ["Solo Act", "Lena Moon", "Kai"]);
    assert!(t.artists[1].featured && t.artists[2].featured && !t.artists[0].featured);
    assert_eq!(t.artist_display, "Solo Act, Lena Moon & Kai");
    // The same song again (and a re-merge) changes nothing.
    let again = c
        .ingest_track(&tref(
            A,
            pt(
                "f1",
                "Night Drive (feat. Lena Moon & Kai)",
                "Solo Act",
                Some(200_000),
            ),
        ))
        .await
        .unwrap();
    assert_eq!(again.id, t.id);
    assert_eq!(again.title, "Night Drive");
    assert_eq!(again.artists.len(), 3);
    let stored = b.store.track(&t.id).await.unwrap().unwrap();
    assert_eq!(stored.artists.len(), 3);
}

#[tokio::test]
async fn feat_split_can_be_turned_off_with_the_device_setting() {
    let (c, b) = setup();
    b.store
        .set_device_setting("split_feat_artists", &json!(false))
        .await
        .unwrap();
    let t = c
        .ingest_track(&tref(
            A,
            pt("f2", "Night Drive ft. Lena Moon", "Solo Act", Some(200_000)),
        ))
        .await
        .unwrap();
    assert_eq!(t.title, "Night Drive ft. Lena Moon");
    assert_eq!(t.artists.len(), 1);
}

fn credit_ref(name: &str) -> ProviderArtistRef {
    ProviderArtistRef {
        id: None,
        name: name.into(),
        mbid: None,
    }
}

fn palbum(id: &str, title: &str, artists: &[&str], count: Option<u32>) -> ProviderAlbum {
    ProviderAlbum {
        id: id.into(),
        title: title.into(),
        artists: artists.iter().map(|a| credit_ref(a)).collect(),
        track_count: count,
        ..Default::default()
    }
}

async fn live_album_rows(b: &FakeBundle) -> usize {
    b.store.search("amukelani", 50).await.unwrap().albums.len()
}

#[tokio::test]
async fn one_album_from_two_sources_is_one_row_whatever_the_credit() {
    let (c, b) = setup();
    let first = c
        .ingest_album(A, &palbum("a-1", "Amukelani", &["Kelvin Momo"], Some(10)))
        .await
        .unwrap();
    // a joined credit in one entry, then the featured artist first
    let joined = c
        .ingest_album(
            B,
            &palbum("b-1", "Amukelani", &["Kelvin Momo & Babalwa M"], Some(10)),
        )
        .await
        .unwrap();
    let flipped = c
        .ingest_album(
            "p.c",
            &palbum("c-1", "Amukelani", &["Babalwa M", "Kelvin Momo"], None),
        )
        .await
        .unwrap();
    assert_eq!(first.id, joined.id);
    assert_eq!(first.id, flipped.id);
    assert_eq!(live_album_rows(&b).await, 1);
    let links = b
        .store
        .provider_links(EntityType::Album, &first.id)
        .await
        .unwrap();
    assert_eq!(links.len(), 3);
}

#[tokio::test]
async fn a_song_naming_its_album_joins_the_album_by_any_of_its_artists() {
    let (c, b) = setup();
    let album = c
        .ingest_album(A, &palbum("a-1", "Amukelani", &["Kelvin Momo"], Some(10)))
        .await
        .unwrap();
    // The song is credited to the guest first; the album is Kelvin Momo's.
    let mut t = pt("b-t1", "Song One", "Babalwa M", Some(200_000));
    t.artists.push(credit_ref("Kelvin Momo"));
    t.album = Some(ProviderAlbumRef {
        id: None,
        title: "Amukelani".into(),
        mbid: None,
        upc: None,
        artwork: vec![],
    });
    let stored = c.ingest_track(&tref(B, t)).await.unwrap();
    assert_eq!(stored.album_id, Some(album.id));
    assert_eq!(live_album_rows(&b).await, 1);
}

#[tokio::test]
async fn a_deluxe_edition_joins_only_with_the_same_song_count() {
    let (c, b) = setup();
    let std = c
        .ingest_album(A, &palbum("a-1", "Amukelani", &["Kelvin Momo"], Some(10)))
        .await
        .unwrap();
    let deluxe = c
        .ingest_album(
            B,
            &palbum("b-1", "Amukelani (Deluxe)", &["Kelvin Momo"], Some(14)),
        )
        .await
        .unwrap();
    assert_ne!(std.id, deluxe.id);
    let relabelled = c
        .ingest_album(
            "p.c",
            &palbum(
                "c-1",
                "Amukelani (Deluxe Edition)",
                &["Kelvin Momo"],
                Some(10),
            ),
        )
        .await
        .unwrap();
    assert_eq!(relabelled.id, std.id);
    assert_eq!(live_album_rows(&b).await, 2);
}
