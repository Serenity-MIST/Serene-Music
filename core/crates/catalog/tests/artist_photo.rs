//! An artist's picture is never one of their own album covers.

use serene_catalog::CatalogService;
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::{Catalog, LibraryStore};
use serene_types::*;

const DZ: &str = data::PLUGIN_DEEZER;

fn pic(url: &str) -> Vec<Artwork> {
    vec![Artwork {
        url: url.into(),
        width: Some(500),
        height: Some(500),
    }]
}

#[tokio::test]
async fn an_album_cover_is_not_kept_as_the_artist_photo() {
    let b = FakeBundle::empty();
    let c = CatalogService::new(b.store.clone(), b.sources.clone());
    let who = ProviderArtistRef {
        id: Some("ar-bm".into()),
        name: "Babalwa M".into(),
        mbid: None,
    };
    c.ingest_album(
        DZ,
        &ProviderAlbum {
            id: "al-1".into(),
            title: "Pisces".into(),
            artists: vec![who],
            artwork: pic("https://img.example/pisces.jpg"),
            ..Default::default()
        },
    )
    .await
    .unwrap();
    // A source hands over the album cover as the artist picture.
    let artist = c
        .ingest_artist(
            DZ,
            &ProviderArtist {
                id: "ar-bm".into(),
                name: "Babalwa M".into(),
                artwork: pic("https://img.example/pisces.jpg"),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(artist.artwork_url, None);
    // A real photo is kept.
    let artist = c
        .ingest_artist(
            DZ,
            &ProviderArtist {
                id: "ar-bm".into(),
                name: "Babalwa M".into(),
                artwork: pic("https://img.example/babalwa.jpg"),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(
        artist.artwork_url.as_deref(),
        Some("https://img.example/babalwa.jpg")
    );
}

#[tokio::test]
async fn a_credit_created_artist_has_no_picture() {
    let b = FakeBundle::empty();
    let c = CatalogService::new(b.store.clone(), b.sources.clone());
    let al = c
        .ingest_album(
            DZ,
            &ProviderAlbum {
                id: "al-2".into(),
                title: "Pisces".into(),
                artists: vec![ProviderArtistRef {
                    id: Some("ar-cr".into()),
                    name: "Credit Only".into(),
                    mbid: None,
                }],
                artwork: pic("https://img.example/pisces.jpg"),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    let id = al.artists[0].artist_id.clone();
    let a = b.store.artist(&id).await.unwrap().unwrap();
    assert_eq!(a.artwork_url, None);
}

#[tokio::test]
async fn a_video_thumbnail_is_never_an_artist_picture() {
    let b = FakeBundle::empty();
    let c = CatalogService::new(b.store.clone(), b.sources.clone());
    let thumb = "https://i.ytimg.com/vi/abc123/hqdefault.jpg";
    // A YouTube-style source lists an "artist" whose image is a video frame.
    let artist = c
        .ingest_artist(
            DZ,
            &ProviderArtist {
                id: "yt-1".into(),
                name: "Some Channel".into(),
                artwork: pic(thumb),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(artist.artwork_url, None);
    // Looked up again with a real picture, the real one wins.
    let artist = c
        .ingest_artist(
            DZ,
            &ProviderArtist {
                id: "dz-1".into(),
                name: "Some Channel".into(),
                artwork: pic("https://img.example/real.jpg"),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    assert_eq!(
        artist.artwork_url.as_deref(),
        Some("https://img.example/real.jpg")
    );
}
