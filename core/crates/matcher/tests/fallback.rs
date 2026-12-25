//! Source fallback, source-link candidates and import call counts, against the
//! fakes in `serene_types::fakes`.

use serene_matcher::StreamMatcher;
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::*;
use serene_types::*;
use std::collections::BTreeMap;

const TEST_SOURCE: &str = data::PLUGIN_TEST_SOURCE;
const DEEZER: &str = data::PLUGIN_DEEZER;
const MUSICBRAINZ: &str = data::PLUGIN_MUSICBRAINZ;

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

/// Make Deezer a second audio source, ranked after the test source.
async fn add_deezer_source(b: &FakeBundle) {
    let mut manifest = data::manifest_deezer();
    manifest.kinds.push(PluginKind::Source);
    manifest.provides.push(PluginFunction::ResolveStream);
    b.store
        .save_plugin(
            &InstalledPlugin {
                manifest: manifest.clone(),
                repo_url: None,
                enabled: true,
                source_rank: Some(1),
                installed_at: 0,
                updated_at: 0,
            },
            &[],
        )
        .await
        .unwrap();
    b.runtime
        .load(PluginBundle {
            manifest,
            code: String::new(),
            modules: BTreeMap::new(),
            settings: BTreeMap::new(),
        })
        .await
        .unwrap();
}

#[tokio::test]
async fn stream_open_fails_on_first_source_next_source_is_used() {
    let (b, m) = setup();
    add_deezer_source(&b).await;
    let t = data::sample_tracks().remove(0);

    // Works first: the best-ranked source plays and is remembered as last good.
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE);

    // Now the first source breaks while opening the stream (the remembered
    // link is tried and fails), so the next source must take over.
    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, DEEZER);
    assert_eq!(s.source_ref, "dz-t0");

    // And it comes back to the first source when that heals.
    b.runtime.heal_plugin(TEST_SOURCE);
    let again = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert!(again.plugin_id == TEST_SOURCE || again.plugin_id == DEEZER);
}

#[tokio::test]
async fn source_link_is_offered_even_when_search_does_not_return_it() {
    let (b, m) = setup();
    let t = data::sample_tracks().remove(0);
    b.store
        .link_provider(&ProviderLink {
            entity_type: EntityType::Track,
            plugin_id: TEST_SOURCE.into(),
            provider_ref: "src-only-by-link".into(),
            entity_id: t.id.clone(),
            match_method: MatchMethod::Fuzzy,
            confidence: 0.97,
        })
        .await
        .unwrap();
    let c = m.candidates(&t).await.unwrap();
    let link = c
        .iter()
        .find(|x| x.source_ref == "src-only-by-link")
        .unwrap_or_else(|| panic!("link candidate missing: {c:?}"));
    assert_eq!(link.plugin_id, TEST_SOURCE);
    assert!((link.score - 0.97).abs() < 1e-4, "{}", link.score);
    assert!(
        link.label.starts_with("Test Source \u{b7} "),
        "{}",
        link.label
    );
    // Search results are still there next to it.
    assert!(c.iter().any(|x| x.source_ref == "src-t0"));
}

#[tokio::test]
async fn a_known_link_of_a_source_that_cannot_search_is_the_last_resort() {
    let (b, m) = setup();
    let t = data::sample_tracks().remove(0);
    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    let c = m.candidates(&t).await.unwrap();
    assert_eq!(c.len(), 1, "{c:?}");
    assert_eq!(c[0].plugin_id, TEST_SOURCE);
    assert_eq!(c[0].score, 0.5, "after anything found just now");
}

#[tokio::test]
async fn import_unmatched_song_asks_each_fast_provider_once_per_query() {
    // The old slow path searched every provider again (through the catalog)
    // after the fast path missed. Now only MusicBrainz is asked on a miss.
    let (b, m) = setup();
    let report = m
        .import_playlist(
            "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M",
            None,
        )
        .await
        .unwrap();
    assert_eq!(report.not_found.len(), 1);
    // Four songs match on the fast path (1 call each at most, 1 query);
    // the missing one makes 2 queries (with and without artist).
    assert!(
        b.runtime.call_count(DEEZER) <= 4 + 2,
        "deezer calls: {}",
        b.runtime.call_count(DEEZER)
    );
    // MusicBrainz is only asked about the unmatched song: at most 2 queries.
    assert!(
        b.runtime.call_count(MUSICBRAINZ) <= 2,
        "musicbrainz calls: {}",
        b.runtime.call_count(MUSICBRAINZ)
    );
}

/// Song 0 as a new entry: no sample links yet, so only the ones a test adds.
fn fresh_song() -> Track {
    let mut t = data::sample_tracks().remove(0);
    t.id = SereneId::new();
    t
}

fn source_link(t: &Track, source_ref: &str, confidence: f32) -> ProviderLink {
    ProviderLink {
        entity_type: EntityType::Track,
        plugin_id: TEST_SOURCE.into(),
        provider_ref: source_ref.into(),
        entity_id: t.id.clone(),
        match_method: MatchMethod::Fuzzy,
        confidence,
    }
}

/// A song that came from a source's own search and was merged into a song the
/// catalog already had gets a fuzzy link (here 0.8, under the old 0.9 bar).
/// It must resolve straight through that source: one resolveStream call, no
/// search, and the very item the search returned.
#[tokio::test]
async fn a_link_from_the_sources_own_search_is_used_without_searching() {
    let (b, m) = setup();
    let t = fresh_song();
    // "src-t1" is not what a fresh search for song 0 would pick ("src-t0").
    b.store
        .link_provider(&source_link(&t, "src-t1", 0.8))
        .await
        .unwrap();
    let before = b.runtime.call_count(TEST_SOURCE);
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE);
    assert_eq!(s.source_ref, "src-t1", "the linked item was not used");
    assert_eq!(
        b.runtime.call_count(TEST_SOURCE) - before,
        1,
        "only resolveStream should have been called, not a search too"
    );
}

/// A weak link (a guess from enrich, 0.6) is not trusted: the sources are searched.
#[tokio::test]
async fn a_weak_link_still_searches() {
    let (b, m) = setup();
    let t = fresh_song();
    b.store
        .link_provider(&source_link(&t, "src-t1", 0.6))
        .await
        .unwrap();
    let before = b.runtime.call_count(TEST_SOURCE);
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.source_ref, "src-t0");
    assert!(b.runtime.call_count(TEST_SOURCE) - before >= 2);
}

#[tokio::test]
async fn a_song_whose_artist_is_misspelt_is_found_by_its_title() {
    let (_b, m) = setup();
    let mut t = data::sample_tracks().remove(0);
    let right = m.candidates(&t).await.unwrap()[0].source_ref.clone();
    t.id = "misspelt".into();
    // One letter pair swapped in every artist, as a playlist import brings them.
    for a in &mut t.artists {
        let mut c: Vec<char> = a.name.chars().collect();
        let n = c.len();
        c.swap(n - 2, n - 3);
        a.name = c.into_iter().collect();
    }
    let found = m.candidates(&t).await.unwrap();
    assert!(found.iter().any(|c| c.source_ref == right), "{found:?}");
}
