//! The wider search: songs that only somebody else's upload has.

use serene_matcher::{MIN_AUTO_SCORE, StreamMatcher};
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::*;
use serene_types::*;

const SOURCE: &str = data::PLUGIN_TEST_SOURCE;

fn setup() -> (FakeBundle, StreamMatcher) {
    let b = FakeBundle::sample();
    let m = StreamMatcher::new(
        b.store.clone(),
        b.store.clone(),
        b.sources.clone(),
        b.catalog.clone(),
    );
    (b, m)
}

async fn ukufa(b: &FakeBundle) -> Track {
    b.catalog
        .ingest_track(&ProviderTrackRef {
            plugin_id: data::PLUGIN_DEEZER.into(),
            track: ProviderTrack {
                id: "dz-ukufa".into(),
                ..upload("dz-ukufa", "Ukufa", "uMgqashiyo Ndlovu", 290)
            },
        })
        .await
        .unwrap()
}

fn upload(id: &str, title: &str, by: &str, secs: u64) -> ProviderTrack {
    ProviderTrack {
        id: id.into(),
        title: title.into(),
        artists: vec![ProviderArtistRef {
            id: None,
            name: by.into(),
            mbid: None,
        }],
        duration_ms: Some(secs * 1000),
        ..Default::default()
    }
}

#[tokio::test]
async fn an_upload_by_somebody_else_plays_when_it_names_artist_and_song() {
    let (b, m) = setup();
    let t = ukufa(&b).await;
    let none = m.resolve(&t, StreamQuality::Normal).await;
    assert!(matches!(none, Err(SereneError::NoStream(_))), "{none:?}");
    for u in [
        upload("cover", "uMgqashiyo Ndlovu Ukufa cover", "Fan", 290),
        upload("mix", "Maskandi mix uMgqashiyo Ndlovu Ukufa", "DJ", 3600),
        upload(
            "good",
            "Umgqashiyo Ndlovu Ukufa official video",
            "Zulu Hits",
            296,
        ),
    ] {
        b.runtime.add_upload(SOURCE, u);
    }
    let s = m.resolve(&t, StreamQuality::Normal).await.unwrap();
    assert_eq!(
        (s.plugin_id.as_str(), s.source_ref.as_str()),
        (SOURCE, "good")
    );
    let list = m.candidates(&t).await.unwrap();
    assert_eq!(list.len(), 1, "{list:?}");
}

#[tokio::test]
async fn an_unsure_upload_is_offered_but_never_plays_by_itself() {
    let (b, m) = setup();
    let t = ukufa(&b).await;
    b.runtime
        .add_upload(SOURCE, upload("maybe", "Ukufa", "Somebody", 290));
    let r = m.resolve(&t, StreamQuality::Normal).await;
    assert!(matches!(r, Err(SereneError::NoStream(_))), "{r:?}");
    let list = m.candidates(&t).await.unwrap();
    assert_eq!(list.len(), 1);
    assert!(list[0].score < MIN_AUTO_SCORE);
    // Chosen by the person, it plays.
    m.pick(&list[0]).await.unwrap();
    let s = m.resolve(&t, StreamQuality::Normal).await.unwrap();
    assert_eq!(s.source_ref, "maybe");
}

#[tokio::test]
async fn a_song_the_normal_search_finds_is_not_searched_wider() {
    let (b, m) = setup();
    let t = data::sample_tracks().remove(0);
    let name = format!("{} {}", t.artist_display, t.title);
    b.runtime
        .add_upload(SOURCE, upload("extra", &name, "x", 222));
    let list = m.candidates(&t).await.unwrap();
    assert!(list.iter().all(|c| c.source_ref != "extra"), "{list:?}");
}

#[tokio::test]
async fn an_upload_marked_wrong_is_never_used_for_that_song_again() {
    let (b, m) = setup();
    let t = data::sample_tracks().remove(0);
    let first = m.resolve(&t, StreamQuality::Normal).await.unwrap();
    m.pick(&m.candidates(&t).await.unwrap()[0]).await.unwrap();
    let wrong = [(first.plugin_id.clone(), first.source_ref.clone())];
    serene_matcher::set_wrong_uploads(&*b.store, &t.id, &wrong)
        .await
        .unwrap();
    // Not as a choice, not as the saved pick or a link, not from a search.
    let list = m.candidates(&t).await.unwrap();
    assert!(!list.is_empty());
    assert!(list.iter().all(|c| c.source_ref != first.source_ref));
    if let Ok(s) = m.resolve(&t, StreamQuality::Normal).await {
        assert_ne!(s.source_ref, first.source_ref);
    }
    // Another song may still use it, and it comes back when forgiven.
    serene_matcher::set_wrong_uploads(&*b.store, &t.id, &[])
        .await
        .unwrap();
    let again = m.resolve(&t, StreamQuality::Normal).await.unwrap();
    assert_eq!(again.source_ref, first.source_ref);
}

#[tokio::test]
async fn the_next_best_upload_of_the_same_source_takes_over() {
    let (b, m) = setup();
    let t = ukufa(&b).await;
    for (id, secs) in [("one", 290), ("two", 296)] {
        let u = upload(id, "uMgqashiyo Ndlovu - Ukufa", "x", secs);
        b.runtime.add_upload(SOURCE, u);
    }
    let first = m.resolve(&t, StreamQuality::Normal).await.unwrap();
    assert_eq!(first.source_ref, "one");
    serene_matcher::set_wrong_uploads(&*b.store, &t.id, &[(SOURCE.into(), "one".into())])
        .await
        .unwrap();
    let next = m.resolve(&t, StreamQuality::Normal).await.unwrap();
    assert_eq!(next.source_ref, "two");
}
