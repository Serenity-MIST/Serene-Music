//! A source whose stream call fails hard is left alone for a while, and trusted
//! again after the cool-down or one good stream. Against the fakes.

use serene_matcher::StreamMatcher;
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::*;
use serene_types::*;
use std::collections::BTreeMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicI64, Ordering};

const TEST_SOURCE: &str = data::PLUGIN_TEST_SOURCE;
const DEEZER: &str = data::PLUGIN_DEEZER;
const MIN: i64 = 60_000;

fn track(n: usize) -> Track {
    data::sample_tracks().remove(n)
}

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

/// A matcher with two sources and a clock the test moves.
async fn setup() -> (FakeBundle, StreamMatcher, Arc<AtomicI64>) {
    let b = FakeBundle::sample();
    add_deezer_source(&b).await;
    let now = Arc::new(AtomicI64::new(1_000_000));
    let clock = now.clone();
    let m = StreamMatcher::with_clock(
        b.store.clone(),
        b.store.clone(),
        b.sources.clone(),
        b.catalog.clone(),
        Arc::new(move || clock.load(Ordering::SeqCst)),
    );
    (b, m, now)
}

/// Make the first source's stream call fail on a song it played last time
/// (the remembered source is tried first, so the failure is seen).
async fn break_first_source(b: &FakeBundle, m: &StreamMatcher, t: &Track) {
    let s = m.resolve(t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE);
    b.runtime
        .fail_plugin(TEST_SOURCE, PluginErrorCode::RateLimited);
    let s = m.resolve(t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, DEEZER, "the next source takes over");
    b.runtime.heal_plugin(TEST_SOURCE);
}

#[tokio::test]
async fn a_failing_source_is_skipped_next_time_and_recovers_after_the_cool_down() {
    let (b, m, now) = setup().await;
    break_first_source(&b, &m, &track(0)).await;

    // The source is healthy again but cooling down: another song goes to
    // the second source even though the first ranks higher.
    let s = m.resolve(&track(1), StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, DEEZER, "cooling source skipped");
    assert_eq!(s.source_ref, "dz-t1");

    // After 10 minutes it gets a chance again, plays, and is trusted.
    now.fetch_add(11 * MIN, Ordering::SeqCst);
    let s = m.resolve(&track(2), StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE, "recovered after the cool-down");
}

#[tokio::test]
async fn a_good_stream_resets_the_cool_down_ladder() {
    let (b, m, now) = setup().await;
    break_first_source(&b, &m, &track(0)).await; // 10 min
    now.fetch_add(11 * MIN, Ordering::SeqCst);
    // Plays fine: the failure count is forgotten.
    let t = track(2);
    assert_eq!(
        m.resolve(&t, StreamQuality::High).await.unwrap().plugin_id,
        TEST_SOURCE
    );
    // Fails again: 10 minutes again, not 20.
    b.runtime
        .fail_plugin(TEST_SOURCE, PluginErrorCode::RateLimited);
    assert_eq!(
        m.resolve(&t, StreamQuality::High).await.unwrap().plugin_id,
        DEEZER
    );
    b.runtime.heal_plugin(TEST_SOURCE);
    now.fetch_add(11 * MIN, Ordering::SeqCst);
    assert_eq!(
        m.resolve(&track(3), StreamQuality::High)
            .await
            .unwrap()
            .plugin_id,
        TEST_SOURCE,
        "10 minutes, not doubled"
    );
}

#[tokio::test]
async fn a_cooling_source_is_still_the_last_resort() {
    let (b, m, _now) = setup().await;
    break_first_source(&b, &m, &track(0)).await;
    // The only other source goes down too: the cooling one is tried anyway.
    b.runtime.fail_plugin(DEEZER, PluginErrorCode::RateLimited);
    let s = m.resolve(&track(1), StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE);
}
