//! Contract checks: the models parse every real plugin manifest and repo.json
//! in `plugin-sdk/plugins/`, and SDK-shaped camelCase JSON.

use serde_json::json;
use serene_types::fakes::data;
use serene_types::*;
use std::path::PathBuf;

fn plugins_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../plugin-sdk/plugins")
}

#[test]
fn every_real_manifest_parses_and_round_trips() {
    let mut count = 0;
    for entry in std::fs::read_dir(plugins_dir()).expect("plugin-sdk/plugins exists") {
        let dir = entry.unwrap().path();
        let path = dir.join("manifest.json");
        if !path.is_file() {
            continue;
        }
        let text = std::fs::read_to_string(&path).unwrap();
        let m: PluginManifest = serde_json::from_str(&text)
            .unwrap_or_else(|e| panic!("{} does not parse: {e}", path.display()));
        assert_eq!(m.sdk, PLUGIN_SDK_VERSION, "{}", path.display());
        assert!(!m.provides.is_empty(), "{}", path.display());
        assert!(!m.domains.is_empty(), "{}", path.display());
        // Round trip: serialise and parse again gives the same manifest.
        let again: PluginManifest =
            serde_json::from_value(serde_json::to_value(&m).unwrap()).unwrap();
        assert_eq!(m, again, "{}", path.display());
        count += 1;
    }
    assert!(count >= 6, "expected the 6 real plugins, found {count}");
}

#[test]
fn real_repo_json_parses_and_matches_manifests() {
    let text = std::fs::read_to_string(plugins_dir().join("repo.json")).unwrap();
    let repo: RepoIndex = serde_json::from_str(&text).expect("repo.json parses");
    assert_eq!(repo.schema_version, 1);
    assert!(!repo.plugins.is_empty());
    for e in &repo.plugins {
        let m: PluginManifest = serde_json::from_str(
            &std::fs::read_to_string(plugins_dir().join(&e.path).join("manifest.json")).unwrap(),
        )
        .unwrap();
        assert_eq!(m.id, e.id);
        assert_eq!(m.version, e.version);
        assert_eq!(m.kinds, e.kinds);
        for f in &e.files {
            assert_eq!(f.sha256.len(), 64, "{} {}", e.id, f.path);
            assert!(f.size > 0);
        }
    }
    let again: RepoIndex = serde_json::from_value(serde_json::to_value(&repo).unwrap()).unwrap();
    assert_eq!(repo, again);
}

#[test]
fn sample_manifests_mirror_real_ones() {
    for m in data::sample_manifests() {
        let folder = m.id.strip_prefix("serene.").map(str::to_string);
        let Some(folder) = folder else { continue };
        let real: PluginManifest = serde_json::from_str(
            &std::fs::read_to_string(plugins_dir().join(&folder).join("manifest.json")).unwrap(),
        )
        .unwrap();
        assert_eq!(real.id, m.id);
        assert_eq!(real.kinds, m.kinds);
        assert_eq!(real.provides, m.provides);
        assert_eq!(real.domains, m.domains);
        assert_eq!(real.rate_limit, m.rate_limit);
    }
    let src = data::manifest_test_source();
    assert_eq!(src.kinds, vec![PluginKind::Source]);
    assert_eq!(
        src.provides,
        vec![
            PluginFunction::Search,
            PluginFunction::ResolveStream,
            PluginFunction::Related
        ]
    );
    let repo = data::sample_repo_index();
    let again: RepoIndex = serde_json::from_str(&serde_json::to_string(&repo).unwrap()).unwrap();
    assert_eq!(repo, again);
}

#[test]
fn provider_track_parses_sdk_camel_case() {
    let v = json!({
        "id": "123", "title": "Neon Tides",
        "artists": [{"id": "a1", "name": "Nova Lights", "mbid": "m-1"}],
        "album": {"id": "al1", "title": "Neon Tides", "upc": "0196922000011",
                  "artwork": [{"url": "https://example.com/a.jpg", "width": 1000, "height": 1000}]},
        "durationMs": 222000, "trackNumber": 1, "discNumber": 1, "explicit": false,
        "releaseDate": "2025-03-14", "genres": ["synthpop"],
        "credits": [{"name": "Ines Varga", "role": "producer"}],
        "bpm": 118, "artwork": [{"url": "https://example.com/t.jpg"}],
        "url": "https://example.com/t/123", "isrc": "QZNV12500001", "mbid": "rec-1",
        "unknownExtra": true
    });
    let t: ProviderTrack = serde_json::from_value(v).unwrap();
    assert_eq!(t.duration_ms, Some(222_000));
    assert_eq!(t.track_number, Some(1));
    assert_eq!(
        t.album.as_ref().unwrap().upc.as_deref(),
        Some("0196922000011")
    );
    assert_eq!(t.album.as_ref().unwrap().artwork[0].width, Some(1000));
    assert_eq!(t.credits[0].role, "producer");
    assert_eq!(t.isrc.as_deref(), Some("QZNV12500001"));
    let out = serde_json::to_value(&t).unwrap();
    assert!(out.get("durationMs").is_some());
    assert!(out.get("duration_ms").is_none());

    // Minimal track: only required fields.
    let t: ProviderTrack =
        serde_json::from_value(json!({"id": "x", "title": "T", "artists": []})).unwrap();
    assert!(t.genres.is_empty() && t.album.is_none());
}

#[test]
fn other_sdk_shapes_parse() {
    let a: ProviderAlbum = serde_json::from_value(json!({
        "id": "al", "title": "Velvet Weather", "artists": [{"name": "Sable & June"}],
        "type": "ep", "trackCount": 3, "releaseDate": "2026-11-27",
        "tracks": [{"id": "t", "title": "Velvet Weather", "artists": []}]
    }))
    .unwrap();
    assert_eq!(a.album_type, Some(AlbumType::Ep));
    assert_eq!(a.track_count, Some(3));
    assert_eq!(a.tracks.unwrap().len(), 1);

    let s: ProviderStream = serde_json::from_value(json!({
        "url": "https://stream.example.com/a.m4a", "format": "m4a", "bitrateKbps": 256,
        "sampleRateHz": 44100, "expiresAt": 1793491200000i64, "headers": {"Referer": "https://x"},
        "loudnessLufs": -9.0
    }))
    .unwrap();
    assert_eq!(s.format, StreamFormat::M4a);
    assert_eq!(s.bitrate_kbps, Some(256));
    assert_eq!(s.expires_at, Some(1_793_491_200_000));

    let q: ProviderSearchQuery = serde_json::from_value(
        json!({"text": "neon", "types": ["track", "album"], "durationMs": 1000}),
    )
    .unwrap();
    assert_eq!(
        q.types,
        vec![ProviderSearchType::Track, ProviderSearchType::Album]
    );
    assert_eq!(q.duration_ms, Some(1000));

    let r: ProviderSearchResults = serde_json::from_value(json!({"tracks": []})).unwrap();
    assert!(r.albums.is_empty() && r.artists.is_empty() && r.playlists.is_empty());

    let rq: RelatedQuery =
        serde_json::from_value(json!({"type": "artist", "id": "a1", "limit": 5})).unwrap();
    assert_eq!(rq.seed_type, RelatedSeedType::Artist);

    let req = serde_json::to_value(StreamRequest {
        id: "x".into(),
        quality: StreamQuality::Lossless,
    })
    .unwrap();
    assert_eq!(req, json!({"id": "x", "quality": "lossless"}));

    let l: ProviderLyrics =
        serde_json::from_value(json!({"synced": "[00:01.00]hi", "instrumental": false})).unwrap();
    assert!(l.plain.is_none());

    let ip: ImportedPlaylist = serde_json::from_value(json!({
        "title": "P", "sourceUrl": "https://open.spotify.com/playlist/x", "complete": false,
        "warnings": ["Read the first 100 of 340 songs"],
        "tracks": [{"position": 1, "title": "T", "artists": ["A"], "durationMs": 1000, "rawTitle": "A - T", "sourceId": "s"}]
    }))
    .unwrap();
    assert_eq!(ip.tracks[0].raw_title.as_deref(), Some("A - T"));
    assert_eq!(ip.warnings.len(), 1);

    let nr: NewReleasesQuery = serde_json::from_value(json!({"since": "2026-11-01"})).unwrap();
    assert!(nr.artists.is_empty());

    let sv: Vec<SettingValue> = serde_json::from_value(json!([true, 3.5, "eu"])).unwrap();
    assert_eq!(
        sv,
        vec![
            SettingValue::Bool(true),
            SettingValue::Number(3.5),
            SettingValue::Text("eu".into())
        ]
    );
}

#[test]
fn sample_data_is_consistent() {
    let tracks = data::sample_tracks();
    assert_eq!(tracks.len(), 12);
    for (i, t) in tracks.iter().enumerate() {
        assert_eq!(t.id.as_str(), data::TRACKS[i]);
        let isrc = t.isrc.as_deref().unwrap();
        assert_eq!(isrc.len(), 12);
        assert_eq!(isrc, isrc.to_uppercase());
        assert!(
            t.artwork_url
                .as_deref()
                .unwrap()
                .starts_with("https://example.com/")
        );
        assert!(!t.genres.is_empty());
    }
    let events = data::sample_play_events();
    assert_eq!(events.len(), data::PLAY_EVENT_COUNT);
    assert_eq!(
        events.iter().filter(|e| e.private).count(),
        data::PRIVATE_PLAY_EVENT_COUNT
    );
    let now = now_ms();
    assert!(
        events
            .iter()
            .all(|e| e.started_at <= now && e.started_at > now - 31 * data::DAY_MS)
    );
    assert_eq!(
        events
            .iter()
            .map(|e| e.device_id.clone())
            .collect::<std::collections::HashSet<_>>()
            .len(),
        2
    );
    assert_eq!(
        data::PLAY_WEIGHTS.iter().sum::<usize>(),
        data::PLAY_EVENT_COUNT
    );
}
