use serene_lyrics::{CACHE_PLUGIN_ID, LRCLIB_ID, LyricsService};
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::{LyricsProvider, PluginStore, SourceManager};
use serene_types::{PluginErrorCode, Track};
use std::sync::Arc;

const OTHER: &str = "serene.deezer"; // sorts before LRCLIB in the fake's default order

fn track(title: &str) -> Track {
    data::sample_tracks()
        .into_iter()
        .find(|t| t.title == title)
        .unwrap()
}

fn service(b: &FakeBundle) -> LyricsService {
    LyricsService::new(b.sources.clone(), b.store.clone())
}

/// Make a second plugin provide getLyrics (the fake runtime answers by title).
async fn add_second_provider(b: &FakeBundle) {
    static N: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
    let n = N.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
    let dir = std::env::temp_dir().join(format!("serene-lyrics-test-{}-{n}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let manifest = format!(
        r#"{{"sdk":1,"id":"{OTHER}","name":"Other","version":"0.1.0","description":"d",
        "author":"t","kinds":["metadata"],"provides":["getLyrics"],"fields":["lyrics"],
        "domains":["example.com"],"rateLimit":{{"requests":5,"perSeconds":1}},"timeoutMs":20000}}"#
    );
    std::fs::write(dir.join("manifest.json"), manifest).unwrap();
    b.sources
        .install_from_dir(dir.to_str().unwrap())
        .await
        .unwrap();
    let _ = std::fs::remove_dir_all(&dir);
}

async fn calls_of(b: &FakeBundle, id: &str) -> (u32, u32) {
    let h = b.sources.health().await.unwrap();
    h.iter()
        .find(|h| h.plugin_id == id)
        .map(|h| (h.calls, h.failures))
        .unwrap_or((0, 0))
}

#[tokio::test]
async fn synced_lyrics_become_timed_lines() {
    let b = FakeBundle::sample();
    let l = service(&b)
        .lyrics(&track("Neon Tides"))
        .await
        .unwrap()
        .unwrap();
    assert!(l.is_synced());
    assert_eq!(l.synced.len(), data::NEON_TIDES_LINES);
    assert_eq!(l.synced[0].start_ms, 12_000);
    assert_eq!(l.track_id, track("Neon Tides").id);
    assert_eq!(l.plugin_id.as_deref(), Some(LRCLIB_ID));
    assert_eq!(l.language.as_deref(), Some("en"));
    assert!(l.plain.is_some());
    assert!(!l.instrumental);
    assert_eq!(calls_of(&b, LRCLIB_ID).await, (1, 0));
}

#[tokio::test]
async fn lrclib_is_asked_first_even_when_listed_later() {
    let b = FakeBundle::sample();
    add_second_provider(&b).await;
    let order = b
        .sources
        .plugins_providing(serene_types::PluginFunction::GetLyrics)
        .await
        .unwrap();
    assert_eq!(order, vec![OTHER.to_string(), LRCLIB_ID.to_string()]);
    let l = service(&b)
        .lyrics(&track("Neon Tides"))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(l.plugin_id.as_deref(), Some(LRCLIB_ID));
    assert_eq!(b.runtime.call_count(LRCLIB_ID), 1);
    assert_eq!(b.runtime.call_count(OTHER), 0); // stopped at first synced
}

#[tokio::test]
async fn falls_back_when_first_provider_fails_and_records_health() {
    let b = FakeBundle::sample();
    add_second_provider(&b).await;
    b.runtime.fail_plugin(LRCLIB_ID, PluginErrorCode::Timeout);
    let l = service(&b)
        .lyrics(&track("Neon Tides"))
        .await
        .unwrap()
        .unwrap();
    assert_eq!(l.plugin_id.as_deref(), Some(OTHER));
    assert!(l.is_synced());
    assert_eq!(calls_of(&b, LRCLIB_ID).await, (1, 1));
    assert_eq!(calls_of(&b, OTHER).await, (1, 0));
    let h = b.sources.health().await.unwrap();
    assert_eq!(
        h.iter()
            .find(|h| h.plugin_id == LRCLIB_ID)
            .unwrap()
            .timeouts,
        1
    );
}

#[tokio::test]
async fn plain_only_is_the_fallback_and_all_providers_are_tried() {
    let b = FakeBundle::sample();
    add_second_provider(&b).await;
    let l = service(&b)
        .lyrics(&track("Afterglow Avenue"))
        .await
        .unwrap()
        .unwrap();
    assert!(!l.is_synced());
    assert!(l.plain.unwrap().contains('\n'));
    assert_eq!(l.plugin_id.as_deref(), Some(LRCLIB_ID)); // first plain result kept
    assert_eq!(b.runtime.call_count(OTHER), 1); // still looked for synced
}

#[tokio::test]
async fn instrumental_is_returned() {
    let b = FakeBundle::sample();
    let l = service(&b)
        .lyrics(&track("Paper Satellites"))
        .await
        .unwrap()
        .unwrap();
    assert!(l.instrumental);
    assert!(l.synced.is_empty());
    assert!(l.plain.is_none());
}

#[tokio::test]
async fn none_when_nobody_has_them_and_miss_is_cached() {
    let b = FakeBundle::sample();
    let s = service(&b);
    let t = track("Lanterns");
    assert!(s.lyrics(&t).await.unwrap().is_none());
    assert!(s.lyrics(&t).await.unwrap().is_none());
    assert_eq!(b.runtime.call_count(LRCLIB_ID), 1);
    let cached = b
        .store
        .cache_get(CACHE_PLUGIN_ID, t.id.as_str())
        .await
        .unwrap();
    assert!(cached.is_some());
}

#[tokio::test]
async fn failures_are_not_cached_as_missing() {
    let b = FakeBundle::sample();
    let s = service(&b);
    let t = track("Neon Tides");
    b.runtime.fail_plugin(LRCLIB_ID, PluginErrorCode::Network);
    assert!(s.lyrics(&t).await.unwrap().is_none());
    b.runtime.heal_plugin(LRCLIB_ID);
    assert!(s.lyrics(&t).await.unwrap().is_some());
}

#[tokio::test]
async fn cache_hit_avoids_second_plugin_call() {
    let b = FakeBundle::sample();
    let s = service(&b);
    let t = track("Neon Tides");
    let first = s.lyrics(&t).await.unwrap().unwrap();
    let second = s.lyrics(&t).await.unwrap().unwrap();
    assert_eq!(first, second);
    assert_eq!(b.runtime.call_count(LRCLIB_ID), 1);
}

#[tokio::test]
async fn persistent_cache_serves_a_new_service() {
    let b = FakeBundle::sample();
    let t = track("Neon Tides");
    let first = service(&b).lyrics(&t).await.unwrap().unwrap();
    let fresh = LyricsService::new(b.sources.clone(), b.store.clone());
    let again = fresh.lyrics(&t).await.unwrap().unwrap();
    assert_eq!(first, again);
    assert_eq!(b.runtime.call_count(LRCLIB_ID), 1);
}

#[tokio::test]
async fn trait_object_parse_and_line_at() {
    let b = FakeBundle::sample();
    let s: Arc<dyn LyricsProvider> = Arc::new(service(&b));
    let lines = s.parse_lrc("[00:02.00]b\n[00:01.00]a");
    assert_eq!(lines[0].text, "a");
    assert_eq!(s.line_at(&lines, 1500), Some(0));
    assert_eq!(s.line_at(&lines, 500), None);
}

fn live_track(duration_ms: Option<u64>) -> Track {
    let mut t = track("Neon Tides");
    t.duration_ms = duration_ms;
    t
}

#[tokio::test]
async fn short_version_synced_lyrics_rejected_for_long_live_track() {
    // The fake answers with lyrics ending at 1:16; the track runs 11:06.
    let b = FakeBundle::sample();
    let l = service(&b)
        .lyrics(&live_track(Some(666_000)))
        .await
        .unwrap()
        .unwrap();
    assert!(!l.is_synced());
    assert!(l.plain.is_some());
}

#[tokio::test]
async fn synced_lyrics_ending_beyond_the_track_are_rejected() {
    let b = FakeBundle::sample();
    let l = service(&b)
        .lyrics(&live_track(Some(40_000)))
        .await
        .unwrap()
        .unwrap();
    assert!(!l.is_synced());
}

#[tokio::test]
async fn synced_lyrics_that_fit_are_kept_and_unknown_duration_unchanged() {
    let b = FakeBundle::sample();
    let l = service(&b)
        .lyrics(&live_track(Some(80_000)))
        .await
        .unwrap()
        .unwrap();
    assert!(l.is_synced());
    let b2 = FakeBundle::sample();
    let l = service(&b2)
        .lyrics(&live_track(None))
        .await
        .unwrap()
        .unwrap();
    assert!(l.is_synced());
}

#[tokio::test]
async fn cached_mismatched_synced_lyrics_are_not_served() {
    let b = FakeBundle::sample();
    let t = live_track(Some(666_000));
    // A mismatched synced result stored by an older build.
    let stale = serene_types::Lyrics {
        track_id: t.id.clone(),
        synced: vec![
            serene_types::LrcLine {
                start_ms: 1_000,
                text: "a".into(),
            },
            serene_types::LrcLine {
                start_ms: 120_000,
                text: "b".into(),
            },
        ],
        plain: Some("a\nb".into()),
        instrumental: false,
        language: None,
        plugin_id: Some(LRCLIB_ID.into()),
    };
    b.store
        .cache_set(
            CACHE_PLUGIN_ID,
            t.id.as_str(),
            &serde_json::to_value(&stale).unwrap(),
            3600,
        )
        .await
        .unwrap();
    let l = service(&b).lyrics(&t).await.unwrap().unwrap();
    assert!(!l.is_synced());
    assert_eq!(b.runtime.call_count(LRCLIB_ID), 1); // refetched, not served
}
