//! Two artists with the same name are two people.

use serene_catalog::CatalogService;
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::{Catalog, LibraryStore};
use serene_types::*;

const DZ: &str = data::PLUGIN_DEEZER;
const YT: &str = "serene.youtube-audio";

fn song(id: &str, title: &str, artist_id: Option<&str>) -> ProviderTrack {
    ProviderTrack {
        id: id.into(),
        title: title.into(),
        artists: vec![ProviderArtistRef {
            id: artist_id.map(Into::into),
            name: "Nova".into(),
            mbid: None,
        }],
        duration_ms: Some(200_000),
        ..Default::default()
    }
}

fn setup() -> (CatalogService, FakeBundle) {
    let b = FakeBundle::empty();
    (CatalogService::new(b.store.clone(), b.sources.clone()), b)
}

async fn add(c: &CatalogService, plugin: &str, track: ProviderTrack) -> Track {
    c.ingest_track(&ProviderTrackRef {
        plugin_id: plugin.into(),
        track,
    })
    .await
    .unwrap()
}

#[tokio::test]
async fn two_ids_of_one_catalogue_are_two_people() {
    let (c, _b) = setup();
    let one = add(&c, DZ, song("t1", "First Light", Some("ar-1"))).await;
    let two = add(&c, DZ, song("t2", "Harbour", Some("ar-2"))).await;
    let again = add(&c, DZ, song("t3", "Low Tide", Some("ar-1"))).await;
    assert_ne!(one.artists[0].artist_id, two.artists[0].artist_id);
    assert_eq!(one.artists[0].artist_id, again.artists[0].artist_id);
    // Only a name: the one with the most songs here.
    let named = add(&c, YT, song("y1", "Another One", None)).await;
    assert_eq!(named.artists[0].artist_id, one.artists[0].artist_id);
}

#[tokio::test]
async fn channels_of_a_video_site_stay_one_artist() {
    let (c, _b) = setup();
    let one = add(&c, YT, song("y1", "First Light", Some("ch-1"))).await;
    let two = add(&c, YT, song("y2", "Harbour", Some("ch-2"))).await;
    assert_eq!(one.artists[0].artist_id, two.artists[0].artist_id);
}

#[tokio::test]
async fn a_second_id_with_the_same_album_is_the_same_person() {
    let (c, _b) = setup();
    let album = |id: &str, who: &str| ProviderAlbum {
        id: id.into(),
        title: "Pisces".into(),
        artists: vec![ProviderArtistRef {
            id: Some(who.into()),
            name: "Nova".into(),
            mbid: None,
        }],
        ..Default::default()
    };
    let al = c.ingest_album(DZ, &album("al-1", "ar-1")).await.unwrap();
    let artist = c
        .ingest_artist(
            DZ,
            &ProviderArtist {
                id: "ar-9".into(),
                name: "Nova".into(),
                albums: Some(vec![album("al-9", "ar-9")]),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(artist.id, al.artists[0].artist_id);
}

/// Joined by an older version: the next time the song is read it moves.
#[tokio::test]
async fn people_joined_before_come_apart() {
    let (c, b) = setup();
    let one = add(&c, DZ, song("t1", "First Light", Some("ar-1"))).await;
    let mixed = add(&c, DZ, song("t2", "Harbour", None)).await;
    let first = one.artists[0].artist_id.clone();
    assert_eq!(mixed.artists[0].artist_id, first);
    b.store
        .link_provider(&ProviderLink {
            entity_type: EntityType::Artist,
            plugin_id: DZ.into(),
            provider_ref: "ar-2".into(),
            entity_id: first.clone(),
            match_method: MatchMethod::Fuzzy,
            confidence: 0.85,
        })
        .await
        .unwrap();
    let now = add(&c, DZ, song("t2", "Harbour", Some("ar-2"))).await;
    assert_eq!(now.id, mixed.id);
    assert_ne!(now.artists[0].artist_id, first);
    let stored = b.store.track(&mixed.id).await.unwrap().unwrap();
    assert_eq!(stored.artists[0].artist_id, now.artists[0].artist_id);
    // The first one keeps their own songs.
    let still = add(&c, DZ, song("t1", "First Light", Some("ar-1"))).await;
    assert_eq!(still.artists[0].artist_id, first);
}
