//! Integration tests against the fakes in `serene_types::fakes`.

use serene_matcher::{MIN_AUTO_SCORE, StreamMatcher};
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::*;
use serene_types::*;
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex};

const TEST_SOURCE: &str = data::PLUGIN_TEST_SOURCE;
const DEEZER: &str = data::PLUGIN_DEEZER;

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

fn track(n: usize) -> Track {
    data::sample_tracks().remove(n)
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

fn temp_file(name: &str) -> String {
    let dir = std::env::temp_dir().join(format!("serene-matcher-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let p = dir.join(name);
    std::fs::write(&p, b"audio").unwrap();
    p.to_string_lossy().to_string()
}

fn done_download(t: &Track, path: &str) -> DownloadItem {
    DownloadItem {
        track_id: t.id.clone(),
        origin: DownloadOrigin::Manual,
        allow_mobile: false,
        smart_reason: None,
        status: DownloadStatus::Done,
        plugin_id: Some(TEST_SOURCE.into()),
        source_ref: Some("src-t0".into()),
        file_path: Some(path.into()),
        format: Some(StreamFormat::M4a),
        bitrate_kbps: Some(256),
        bytes_total: Some(5),
        bytes_done: 5,
        attempts: 1,
        last_error: None,
        requested_at: 1,
        completed_at: Some(2),
        last_played_at: None,
    }
}

fn local_file(t: &Track, path: &str) -> LocalFile {
    LocalFile {
        path: path.into(),
        folder_path: "/".into(),
        track_id: Some(t.id.clone()),
        size: 5,
        mtime: 1,
        tags: LocalTags::default(),
    }
}

#[tokio::test]
async fn score_trait_method_behaves() {
    let (_, m) = setup();
    let t = track(0);
    let pt = |title: &str, dur: u64| ProviderTrack {
        id: "x".into(),
        title: title.into(),
        artists: vec![ProviderArtistRef {
            id: None,
            name: "Nova Lights".into(),
            mbid: None,
        }],
        duration_ms: Some(dur),
        ..Default::default()
    };
    let d = t.duration_ms.unwrap();
    let exact = m.score(&t, &pt("Neon Tides", d));
    assert!(exact > 0.95);
    assert!(m.score(&t, &pt("Neon Tides (Live)", d)) < MIN_AUTO_SCORE);
    assert!(m.score(&t, &pt("Neon Tides", d + 10_000)) < m.score(&t, &pt("Neon Tides", d + 1_000)));
    let mut a = t.clone();
    let mut c = pt("Something else - Remaster", d + 5_000);
    a.isrc = Some("QZNV12500001".into());
    c.isrc = Some("qznv-12500001".into());
    assert!(m.score(&a, &c) >= 0.95);
}

#[tokio::test]
async fn candidates_sorted_labelled_and_pick_marked() {
    let (b, m) = setup();
    let t = track(0);
    let c = m.candidates(&t).await.unwrap();
    assert!(c.len() >= 2, "{c:?}");
    assert_eq!(c[1].source_ref, "src-t0-live");
    assert!(c.windows(2).all(|w| w[0].score >= w[1].score));
    assert_eq!(c[0].source_ref, "src-t0");
    assert!(c[0].score > c[1].score);
    assert_eq!(
        c[0].label, "Test Source \u{b7} Official audio \u{b7} 3:42",
        "{}",
        c[0].label
    );
    assert!(c.iter().all(|x| !x.picked));

    m.pick(&c[1]).await.unwrap();
    let c2 = m.candidates(&t).await.unwrap();
    assert_eq!(c2.iter().filter(|x| x.picked).count(), 1);
    assert!(c2.iter().find(|x| x.picked).unwrap().source_ref == "src-t0-live");

    // A pick the search no longer returns is still listed, marked picked.
    b.store
        .set_stream_pick(
            &t.id,
            TEST_SOURCE,
            "src-gone",
            Some("Old upload (3:00) · Test Source"),
        )
        .await
        .unwrap();
    let c3 = m.candidates(&t).await.unwrap();
    let p = c3.iter().find(|x| x.picked).unwrap();
    assert_eq!(p.source_ref, "src-gone");
    assert_eq!(p.label, "Old upload (3:00) · Test Source");
}

#[tokio::test]
async fn resolves_best_remote_source() {
    let (_, m) = setup();
    let s = m.resolve(&track(0), StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Remote);
    assert_eq!(s.plugin_id, TEST_SOURCE);
    assert_eq!(s.source_ref, "src-t0");
    assert!(s.url.starts_with("https://"));
    assert!(s.expires_at.is_some());
    assert_eq!(s.format, Some(StreamFormat::M4a));
    assert_eq!(
        s.headers.get("Referer").map(String::as_str),
        Some("https://stream.example.com/")
    );
    assert_eq!(s.quality, StreamQuality::High);
}

#[tokio::test]
async fn download_beats_local_beats_remote() {
    let (b, m) = setup();
    let t = track(0);
    let dl = temp_file("dl.m4a");
    let lf = temp_file("local.mp3");
    b.store
        .upsert_local_file(&local_file(&t, &lf))
        .await
        .unwrap();
    b.store
        .upsert_download(&done_download(&t, &dl))
        .await
        .unwrap();

    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Downloaded);
    assert!(s.url.starts_with("file://"), "{}", s.url);
    assert!(s.expires_at.is_none());
    let touched = b.store.download(&t.id).await.unwrap().unwrap();
    assert!(touched.last_played_at.is_some());

    b.store.delete_download(&t.id).await.unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::LocalFile);
    assert_eq!(s.plugin_id, "local");
    assert!(s.url.starts_with("file://"));

    b.store.remove_local_file(&lf).await.unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Remote);
}

#[tokio::test]
async fn lrc_next_to_the_download_never_replaces_the_audio_url() {
    let (b, m) = setup();
    let t = track(0);
    let dir = std::env::temp_dir().join(format!("serene-matcher-lrc-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let id = t.id.0.replace(['/', ':'], "_");
    let m4a = dir.join(format!("{id}.m4a"));
    std::fs::write(&m4a, b"audio").unwrap();
    std::fs::write(dir.join(format!("{id}.lrc")), b"[00:01.00]words").unwrap();
    b.store
        .upsert_download(&done_download(&t, &m4a.to_string_lossy()))
        .await
        .unwrap();

    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Downloaded);
    assert!(s.url.starts_with("file://"), "{}", s.url);
    assert!(s.url.ends_with(".m4a"), "{}", s.url);
    assert!(!s.url.contains(".lrc"), "{}", s.url);
}

#[tokio::test]
async fn missing_download_file_is_skipped() {
    let (b, m) = setup();
    let t = track(0);
    b.store
        .upsert_download(&done_download(&t, "/definitely/not/here.m4a"))
        .await
        .unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Remote);
}

#[tokio::test]
async fn unfinished_download_is_ignored() {
    let (b, m) = setup();
    let t = track(0);
    let mut d = done_download(&t, &temp_file("part.m4a"));
    d.status = DownloadStatus::Downloading;
    b.store.upsert_download(&d).await.unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Remote);
}

#[tokio::test]
async fn saved_pick_is_used() {
    let (_, m) = setup();
    let t = track(0);
    let c = m.candidates(&t).await.unwrap();
    let live = c.iter().find(|x| x.source_ref == "src-t0-live").unwrap();
    m.pick(live).await.unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.source_ref, "src-t0-live");
}

#[tokio::test]
async fn failing_pick_falls_back_and_is_kept() {
    let (b, m) = setup();
    let t = track(0);
    b.store
        .set_stream_pick(&t.id, TEST_SOURCE, "src-t99", Some("Broken"))
        .await
        .unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.source_ref, "src-t0");
    let pick = b.store.stream_pick(&t.id).await.unwrap().unwrap();
    assert_eq!(pick.1, "src-t99");
}

#[tokio::test]
async fn clear_pick_goes_back_to_best() {
    let (_, m) = setup();
    let t = track(0);
    let c = m.candidates(&t).await.unwrap();
    m.pick(c.iter().find(|x| x.source_ref == "src-t0-live").unwrap())
        .await
        .unwrap();
    assert_eq!(
        m.resolve(&t, StreamQuality::High).await.unwrap().source_ref,
        "src-t0-live"
    );
    m.clear_pick(&t.id).await.unwrap();
    assert_eq!(
        m.resolve(&t, StreamQuality::High).await.unwrap().source_ref,
        "src-t0"
    );
}

#[tokio::test]
async fn first_source_fails_second_is_used() {
    let (b, m) = setup();
    add_deezer_source(&b).await;
    let t = track(0);
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE, "best source first when both work");

    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    let c = m.candidates(&t).await.unwrap();
    assert!(
        c.iter().all(|x| x.plugin_id == DEEZER),
        "failed search is skipped"
    );
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, DEEZER);
    assert_eq!(s.source_ref, "dz-t0");
}

#[tokio::test]
async fn nothing_works_is_no_stream() {
    let (b, m) = setup();
    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    let err = m.resolve(&track(0), StreamQuality::High).await.unwrap_err();
    assert!(matches!(err, SereneError::NoStream(_)), "{err:?}");
}

#[tokio::test]
async fn low_scores_are_never_auto_picked() {
    let (_, m) = setup();
    // Searches find "The Long Way Home" for the word "Long", but the title is too different.
    let mut t = track(7);
    t.title = "Long".into();
    // Not the stored song, so its saved source links don't apply.
    t.id = "01938a00-0000-7000-8000-00000000fff7".into();
    let c = m.candidates(&t).await.unwrap();
    assert!(
        !c.is_empty() && c.iter().all(|x| x.score < MIN_AUTO_SCORE),
        "{c:?}"
    );
    let err = m.resolve(&t, StreamQuality::High).await.unwrap_err();
    assert!(matches!(err, SereneError::NoStream(_)));
}

#[tokio::test]
async fn refresh_re_resolves_when_expiring_and_keeps_fresh_links() {
    let (_, m) = setup();
    let t = track(0);
    let fresh = m.resolve(&t, StreamQuality::High).await.unwrap();
    let same = m.refresh_if_expiring(&fresh, 60_000).await.unwrap();
    assert_eq!(same, fresh);

    let mut old = fresh.clone();
    old.url = "https://old.example.com/expiring".into();
    old.expires_at = Some(now_ms() + 30_000);
    let new = m.refresh_if_expiring(&old, 60_000).await.unwrap();
    assert_ne!(new.url, old.url);
    assert_eq!(new.source_ref, old.source_ref);
    assert_eq!(new.plugin_id, old.plugin_id);
    assert!(new.expires_at.unwrap() > now_ms() + 600_000);

    // Already expired also counts.
    old.expires_at = Some(now_ms() - 1_000);
    assert_ne!(
        m.refresh_if_expiring(&old, 60_000).await.unwrap().url,
        old.url
    );
}

#[tokio::test]
async fn refresh_falls_back_to_full_resolve() {
    let (_, m) = setup();
    let t = track(0);
    let mut old = m.resolve(&t, StreamQuality::High).await.unwrap();
    old.source_ref = "src-t99".into(); // same-source refresh fails
    old.expires_at = Some(now_ms() + 1_000);
    let new = m.refresh_if_expiring(&old, 60_000).await.unwrap();
    assert_eq!(new.source_ref, "src-t0");
}

#[tokio::test]
async fn local_streams_never_expire() {
    let (b, m) = setup();
    let t = track(0);
    b.store
        .upsert_local_file(&local_file(&t, &temp_file("keep.mp3")))
        .await
        .unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(m.refresh_if_expiring(&s, i64::MAX / 2).await.unwrap(), s);
}

#[tokio::test]
async fn match_imported_by_isrc_and_by_name() {
    let (_, m) = setup();
    let t = track(0);
    let by_isrc = ImportedTrack {
        title: "Totally different".into(),
        artists: vec!["Someone".into()],
        isrc: t.isrc.clone(),
        duration_ms: t.duration_ms,
        ..Default::default()
    };
    // The same ISRC wins even when the other app spells the song differently.
    let (found, _) = m.match_imported(&by_isrc).await.unwrap().unwrap();
    assert_eq!(found.id, t.id);
    let item = ImportedTrack {
        title: "Neon Tides (feat. Somebody)".into(),
        artists: vec!["Nova Lights".into()],
        isrc: t.isrc.clone(),
        duration_ms: t.duration_ms,
        ..Default::default()
    };
    let (found, conf) = m.match_imported(&item).await.unwrap().unwrap();
    assert_eq!(found.id, t.id);
    assert!(conf >= 0.95);

    let by_name = ImportedTrack {
        title: "Lanterns".into(),
        artists: vec!["The Quiet Hours".into()],
        ..Default::default()
    };
    let (found, conf) = m.match_imported(&by_name).await.unwrap().unwrap();
    assert_eq!(found.title, "Lanterns");
    assert!(conf >= MIN_AUTO_SCORE);

    let nothing = ImportedTrack {
        title: "Song That Does Not Exist".into(),
        artists: vec!["Nobody Known".into()],
        ..Default::default()
    };
    assert!(m.match_imported(&nothing).await.unwrap().is_none());
}

#[tokio::test]
async fn import_creates_playlist_and_reports_unmatched() {
    let (b, m) = setup();
    let calls = Arc::new(Mutex::new(Vec::<ImportProgress>::new()));
    let sink = calls.clone();
    let report = m
        .import_playlist(
            "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M",
            Some(Box::new(move |p| sink.lock().unwrap().push(p))),
        )
        .await
        .unwrap();
    assert_eq!(report.total, 5);
    assert_eq!(report.matched, 4, "{report:?}");
    assert_eq!(report.not_found.len(), 1);
    assert_eq!(report.not_found[0].title, "Song That Does Not Exist");
    assert_eq!(report.not_found[0].position, 5);
    assert_eq!(report.title, "Road Trip Mix");

    let p = calls.lock().unwrap().clone();
    assert_eq!(p.len(), 5, "progress once per song");
    assert_eq!(
        p.iter().map(|x| x.done).collect::<Vec<_>>(),
        vec![1, 2, 3, 4, 5]
    );
    assert!(p.iter().all(|x| x.total == 5));

    let id = report.playlist_id.clone().unwrap();
    let pl = b.store.playlist(&id).await.unwrap().unwrap();
    assert_eq!(pl.name, "Road Trip Mix");
    assert!(pl.import_source_url.is_some());
    let items = b.store.playlist_items(&id).await.unwrap();
    assert_eq!(items.len(), 4);
    let first = &items[0].track.id;
    assert_eq!(first.as_str(), data::TRACK_01);
}

#[tokio::test]
async fn import_with_unknown_link_is_invalid_input() {
    let (_, m) = setup();
    let err = m
        .import_playlist("https://example.org/not-a-playlist", None)
        .await
        .unwrap_err();
    assert!(matches!(err, SereneError::InvalidInput(_)), "{err:?}");
    let err = m.import_playlist("  ", None).await.unwrap_err();
    assert!(matches!(err, SereneError::InvalidInput(_)));
}

#[tokio::test]
async fn import_matches_spotify_uri_pattern() {
    let (_, m) = setup();
    let report = m
        .import_playlist("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M", None)
        .await
        .unwrap();
    assert_eq!(report.total, 5);
}

const MUSICBRAINZ: &str = data::PLUGIN_MUSICBRAINZ;

#[tokio::test]
async fn import_match_skips_musicbrainz_when_another_provider_has_it() {
    let (b, m) = setup();
    let before = b.runtime.call_count(MUSICBRAINZ);
    let item = ImportedTrack {
        title: "Lanterns".into(),
        artists: vec!["The Quiet Hours".into()],
        ..Default::default()
    };
    let (found, conf) = m.match_imported(&item).await.unwrap().unwrap();
    assert_eq!(found.title, "Lanterns");
    assert!(conf >= MIN_AUTO_SCORE);
    assert!(
        b.runtime.call_count(DEEZER) > 0,
        "fast path searched deezer"
    );
    assert_eq!(
        b.runtime.call_count(MUSICBRAINZ),
        before,
        "musicbrainz must not be called when another provider matched"
    );
}

#[tokio::test]
async fn import_match_falls_back_to_musicbrainz() {
    let (b, m) = setup();
    // Every other search provider is down, so only MusicBrainz can answer.
    b.runtime.fail_plugin(DEEZER, PluginErrorCode::Network);
    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    let before = b.runtime.call_count(MUSICBRAINZ);
    let item = ImportedTrack {
        title: "Lanterns".into(),
        artists: vec!["The Quiet Hours".into()],
        ..Default::default()
    };
    let (found, conf) = m.match_imported(&item).await.unwrap().unwrap();
    assert_eq!(found.title, "Lanterns");
    assert!(conf >= MIN_AUTO_SCORE);
    assert!(
        b.runtime.call_count(MUSICBRAINZ) > before,
        "fallback reached musicbrainz"
    );
}

#[tokio::test]
async fn import_keeps_playlist_order_with_concurrency() {
    let (b, m) = setup();
    let calls = Arc::new(Mutex::new(Vec::<ImportProgress>::new()));
    let sink = calls.clone();
    let url = "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M";
    let report = m
        .import_playlist(url, Some(Box::new(move |p| sink.lock().unwrap().push(p))))
        .await
        .unwrap();
    // Expected order: each song matched on its own, in playlist order.
    let playlist = serene_types::fakes::plugins::sample_imported_playlist(url);
    let mut expected = Vec::new();
    for it in &playlist.tracks {
        if let Some((t, _)) = m.match_imported(it).await.unwrap() {
            expected.push(t.id);
        }
    }
    let id = report.playlist_id.clone().unwrap();
    let got: Vec<SereneId> = b
        .store
        .playlist_items(&id)
        .await
        .unwrap()
        .into_iter()
        .map(|i| i.track.id)
        .collect();
    assert_eq!(got, expected);
    assert_eq!(got.len(), 4);
    let p = calls.lock().unwrap().clone();
    assert_eq!(
        p.iter().map(|x| x.done).collect::<Vec<_>>(),
        vec![1, 2, 3, 4, 5]
    );
    assert_eq!(
        p.last().unwrap().current_title.as_deref(),
        Some("Song That Does Not Exist")
    );
}

#[tokio::test]
async fn reversing_source_order_changes_the_source_that_plays() {
    let (b, m) = setup();
    add_deezer_source(&b).await;
    let t = track(0);
    let first = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(first.plugin_id, TEST_SOURCE);
    // Both have a good match; the user drags Deezer to the top.
    b.sources
        .set_source_order(vec![DEEZER.into(), TEST_SOURCE.into()])
        .await
        .unwrap();
    let c = m.candidates(&t).await.unwrap();
    assert!(c.iter().filter(|x| x.score >= 0.75).count() >= 2, "{c:?}");
    assert_eq!(c[0].plugin_id, DEEZER, "{c:?}");
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(
        s.plugin_id, DEEZER,
        "the remembered source must not win over the new order"
    );
    // And back again.
    b.sources
        .set_source_order(vec![TEST_SOURCE.into(), DEEZER.into()])
        .await
        .unwrap();
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.plugin_id, TEST_SOURCE);
}

#[tokio::test]
async fn labels_say_what_kind_of_version_it_is() {
    let (_, m) = setup();
    let c = m.candidates(&track(0)).await.unwrap();
    // Test Source returns songs with an album: official audio plus the length.
    assert_eq!(
        c[0].label, "Test Source \u{b7} Official audio \u{b7} 3:42",
        "{}",
        c[0].label
    );
    let live = c.iter().find(|x| x.source_ref == "src-t0-live").unwrap();
    assert!(
        live.label.starts_with("Test Source \u{b7} "),
        "{}",
        live.label
    );
    assert!(
        live.label.contains("Live") || live.label.contains("Official"),
        "{}",
        live.label
    );
}

async fn set_play_order(b: &FakeBundle, v: &str) {
    b.store
        .set_device_setting("playback.play_order", &serde_json::json!(v))
        .await
        .unwrap();
}

#[tokio::test]
async fn play_order_phone_first_prefers_the_download() {
    let (b, m) = setup();
    let t = track(0);
    b.store
        .upsert_download(&done_download(&t, &temp_file("po1.m4a")))
        .await
        .unwrap();
    // Missing setting is phone first.
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Downloaded);
    set_play_order(&b, "phone_first").await;
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Downloaded);
}

#[tokio::test]
async fn play_order_online_first_prefers_the_source() {
    let (b, m) = setup();
    let t = track(0);
    b.store
        .upsert_download(&done_download(&t, &temp_file("po2.m4a")))
        .await
        .unwrap();
    set_play_order(&b, "online_first").await;
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Remote);
}

#[tokio::test]
async fn play_order_online_first_falls_back_to_the_download() {
    let (b, m) = setup();
    let t = track(0);
    b.store
        .upsert_download(&done_download(&t, &temp_file("po3.m4a")))
        .await
        .unwrap();
    set_play_order(&b, "online_first").await;
    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    let s = m.resolve(&t, StreamQuality::High).await.unwrap();
    assert_eq!(s.origin, StreamOrigin::Downloaded);
    // No phone copy either: the error comes back.
    b.store.delete_download(&t.id).await.unwrap();
    let err = m.resolve(&t, StreamQuality::High).await.unwrap_err();
    assert!(matches!(err, SereneError::NoStream(_)), "{err:?}");
}

#[tokio::test]
async fn a_long_import_tells_no_answer_from_no_match() {
    let (b, m) = setup();
    let left = std::sync::atomic::AtomicU32::new(0);
    let nothing = ImportedTrack {
        title: "Song That Does Not Exist".into(),
        artists: vec!["Nobody Known".into()],
        ..Default::default()
    };
    assert!(m.match_for_import(&nothing, &left).await.unwrap().is_none());
    // One source down, another answers: still an answer.
    b.runtime.fail_plugin(DEEZER, PluginErrorCode::Network);
    assert!(m.match_for_import(&nothing, &left).await.unwrap().is_none());
    // Nobody answers: not "no match".
    b.runtime.fail_plugin(TEST_SOURCE, PluginErrorCode::Network);
    assert!(m.match_for_import(&nothing, &left).await.is_err());
}
