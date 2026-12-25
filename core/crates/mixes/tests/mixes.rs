//! Behaviour tests for `serene-mixes`, against the fakes in `serene_types::fakes`.

use async_trait::async_trait;
use chrono::NaiveDate;
use serene_mixes::MixService;
use serene_types::fakes::FakeBundle;
use serene_types::fakes::data::{self, sid};
use serene_types::traits::{Catalog, LibraryStore, Mixes};
use serene_types::*;
use std::collections::HashSet;
use std::sync::Arc;

const DAY: i64 = data::DAY_MS;

fn ms(y: i32, m: u32, d: u32, h: u32) -> i64 {
    NaiveDate::from_ymd_opt(y, m, d)
        .unwrap()
        .and_hms_opt(h, 0, 0)
        .unwrap()
        .and_utc()
        .timestamp_millis()
}

fn fixed(now: i64) -> Arc<dyn Fn() -> UnixMs + Send + Sync> {
    Arc::new(move || now)
}

/// Delegates to a real fake catalog; the three "extra data" calls can be made
/// to fail, or to return canned data.
struct TestCatalog {
    inner: Arc<dyn Catalog>,
    fail: bool,
    releases: Vec<Album>,
}

fn boom<T>() -> Result<T> {
    Err(SereneError::Network("no network".into()))
}

#[async_trait]
impl Catalog for TestCatalog {
    async fn search(&self, t: &str, k: &[SearchKind], l: u32) -> Result<SearchResults> {
        self.inner.search(t, k, l).await
    }
    async fn track(&self, id: &SereneId) -> Result<Option<Track>> {
        self.inner.track(id).await
    }
    async fn album(&self, id: &SereneId) -> Result<Option<AlbumDetail>> {
        self.inner.album(id).await
    }
    async fn artist(&self, id: &SereneId) -> Result<Option<ArtistDetail>> {
        self.inner.artist(id).await
    }
    async fn remote_playlist(&self, p: &str, r: &str) -> Result<RemotePlaylist> {
        self.inner.remote_playlist(p, r).await
    }
    async fn ingest_track(&self, i: &ProviderTrackRef) -> Result<Track> {
        self.inner.ingest_track(i).await
    }
    async fn ingest_album(&self, p: &str, a: &ProviderAlbum) -> Result<Album> {
        self.inner.ingest_album(p, a).await
    }
    async fn ingest_artist(&self, p: &str, a: &ProviderArtist) -> Result<Artist> {
        self.inner.ingest_artist(p, a).await
    }
    async fn enrich_track(&self, id: &SereneId) -> Result<Track> {
        self.inner.enrich_track(id).await
    }
    async fn set_override(
        &self,
        e: EntityType,
        id: &SereneId,
        f: &str,
        v: serde_json::Value,
    ) -> Result<()> {
        self.inner.set_override(e, id, f, v).await
    }
    async fn clear_override(&self, e: EntityType, id: &SereneId, f: &str) -> Result<()> {
        self.inner.clear_override(e, id, f).await
    }
    async fn overrides(&self, e: EntityType, id: &SereneId) -> Result<Vec<MetadataOverride>> {
        self.inner.overrides(e, id).await
    }
    async fn provider_priority(&self) -> Result<ProviderPriority> {
        self.inner.provider_priority().await
    }
    async fn set_provider_priority(&self, p: ProviderPriority) -> Result<()> {
        self.inner.set_provider_priority(p).await
    }
    async fn related_tracks(&self, id: &SereneId, l: u32) -> Result<Vec<Track>> {
        if self.fail {
            return boom();
        }
        self.inner.related_tracks(id, l).await
    }
    async fn similar_artists(&self, id: &SereneId, l: u32) -> Result<Vec<Artist>> {
        if self.fail {
            return boom();
        }
        self.inner.similar_artists(id, l).await
    }
    async fn new_releases(&self, _ids: &[SereneId], _since: &str) -> Result<Vec<Album>> {
        if self.fail {
            return boom();
        }
        Ok(self.releases.clone())
    }
}

fn service(b: &FakeBundle, fail: bool, releases: Vec<Album>, now: i64) -> MixService {
    let cat = Arc::new(TestCatalog {
        inner: b.catalog.clone(),
        fail,
        releases,
    });
    MixService::new(b.store.clone(), cat).with_clock(fixed(now))
}

fn ids(tracks: &[Track]) -> Vec<String> {
    tracks.iter().map(|t| t.id.to_string()).collect()
}

fn event(track: &str, at: i64, tz: i32, private: bool) -> PlayEvent {
    PlayEvent {
        id: SereneId::new(),
        track_id: sid(track),
        device_id: DeviceId(data::DEVICE_PHONE.into()),
        started_at: at,
        seconds_played: 200,
        track_duration_ms: Some(200_000),
        completed: true,
        skipped: false,
        private,
        context_type: None,
        context_id: None,
        plugin_id: None,
        tz_offset_min: tz,
    }
}

/// Empty library holding the sample songs, albums and artists, no plays.
async fn bare() -> FakeBundle {
    let b = FakeBundle::empty();
    for a in data::sample_artists() {
        b.store.upsert_artist(&a).await.unwrap();
    }
    for a in data::sample_albums() {
        b.store.upsert_album(&a).await.unwrap();
    }
    for t in data::sample_tracks() {
        b.store.upsert_track(&t).await.unwrap();
    }
    b
}

/// A song nobody else has: own artist, own genre.
async fn secret_track(b: &FakeBundle) -> SereneId {
    let mut t = data::sample_tracks()[0].clone();
    t.id = sid("01938a00-0000-7000-8000-00000000c999");
    t.title = "Secret Song".into();
    t.genres = vec!["secret-genre".into()];
    t.album_id = None;
    let mut artist = data::sample_artists()[0].clone();
    artist.id = sid("01938a00-0000-7000-8000-00000000a999");
    artist.name = "Secret Artist".into();
    artist.genres = vec!["secret-genre".into()];
    b.store.upsert_artist(&artist).await.unwrap();
    t.artists = vec![ArtistCredit {
        artist_id: artist.id.clone(),
        name: "Secret Artist".into(),
        featured: false,
    }];
    t.artist_display = "Secret Artist".into();
    b.store.upsert_track(&t).await.unwrap();
    t.id
}

fn sample_now() -> i64 {
    now_ms()
}

// ---------------------------------------------------------------- daily

#[tokio::test]
async fn daily_builds_from_sample_history_and_caches() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let svc = service(&b, false, vec![], now);
    let mixes = svc.daily_mixes(false).await.unwrap();
    assert!(!mixes.is_empty() && mixes.len() <= 6);
    let mut seen = HashSet::new();
    for (i, m) in mixes.iter().enumerate() {
        assert_eq!(m.id, format!("daily:{}", i + 1));
        assert_eq!(m.kind, MixKind::Daily);
        assert_eq!(m.title, format!("Daily Mix {}", i + 1));
        assert!(m.subtitle.is_some());
        assert!(!m.tracks.is_empty() && m.tracks.len() <= 50);
        assert!(m.artwork_urls.len() <= 4);
        for t in &m.tracks {
            assert!(seen.insert(t.id.clone()), "duplicate {}", t.id);
            assert!(!b.store.is_track_hidden(&t.id).await.unwrap());
        }
    }
    // Cached: same result without force, even later the same day.
    let again = service(&b, false, vec![], now + 1000)
        .daily_mixes(false)
        .await
        .unwrap();
    assert_eq!(mixes, again);
    // All cached in the store.
    assert_eq!(svc.all().await.unwrap().len(), mixes.len());
    // Force rebuilds (new generated_at) with the same picks.
    let forced = service(&b, false, vec![], now + 1000)
        .daily_mixes(true)
        .await
        .unwrap();
    assert!(forced.iter().all(|m| m.generated_at == now + 1000));
    assert_eq!(
        forced.iter().map(|m| ids(&m.tracks)).collect::<Vec<_>>(),
        mixes.iter().map(|m| ids(&m.tracks)).collect::<Vec<_>>()
    );
}

#[tokio::test]
async fn daily_rebuilds_on_a_new_local_day() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let first = service(&b, false, vec![], now)
        .daily_mixes(false)
        .await
        .unwrap();
    let next = service(&b, false, vec![], now + 2 * DAY)
        .daily_mixes(false)
        .await
        .unwrap();
    assert!(next.iter().all(|m| m.generated_at == now + 2 * DAY));
    assert_eq!(first.len(), next.len());
}

#[tokio::test]
async fn daily_works_without_catalog_data() {
    let b = FakeBundle::sample();
    let svc = service(&b, true, vec![], sample_now());
    let mixes = svc.daily_mixes(true).await.unwrap();
    assert!(!mixes.is_empty());
    // Familiar songs only: 12 sample songs, 3 styles.
    let total: usize = mixes.iter().map(|m| m.tracks.len()).sum();
    assert!(total <= 12);
}

#[tokio::test]
async fn daily_from_likes_when_no_history_and_empty_without() {
    let b = bare().await;
    let svc = service(&b, true, vec![], sample_now());
    assert!(svc.daily_mixes(true).await.unwrap().is_empty());
    for id in data::LIKED_TRACKS {
        b.store.like_track(&sid(id)).await.unwrap();
    }
    let mixes = svc.daily_mixes(true).await.unwrap();
    assert!(!mixes.is_empty());
    let n: usize = mixes.iter().map(|m| m.tracks.len()).sum();
    assert_eq!(n, data::LIKED_TRACKS.len());
}

#[tokio::test]
async fn daily_retires_stale_slots() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let svc = service(&b, true, vec![], now);
    let before = svc.daily_mixes(true).await.unwrap();
    assert!(before.len() >= 3);
    b.store
        .hide(EntityType::Artist, &sid(data::ARTIST_QUIET))
        .await
        .unwrap();
    b.store
        .hide(EntityType::Artist, &sid(data::ARTIST_SABLE))
        .await
        .unwrap();
    let after = svc.daily_mixes(true).await.unwrap();
    assert!(after.len() < before.len());
    let cached = svc.all().await.unwrap();
    assert_eq!(cached.len(), after.len());
    assert_eq!(svc.daily_mixes(false).await.unwrap().len(), after.len());
}

// -------------------------------------------------------------- private

#[tokio::test]
async fn private_only_track_never_appears() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let secret = secret_track(&b).await;
    for i in 0..6 {
        b.store
            .record_play(&event(
                secret.as_str(),
                now - i * 3_600_000 - 60_000,
                0,
                true,
            ))
            .await
            .unwrap();
    }
    let svc = service(&b, false, vec![], now);
    let year = chrono::DateTime::from_timestamp_millis(now)
        .unwrap()
        .date_naive();
    use chrono::Datelike;
    let mut all_tracks: Vec<Track> = Vec::new();
    for m in svc.daily_mixes(true).await.unwrap() {
        all_tracks.extend(m.tracks);
    }
    all_tracks.extend(svc.on_repeat().await.unwrap().tracks);
    all_tracks.extend(svc.top_songs(year.year()).await.unwrap().tracks);
    for seed in [
        RadioSeed::Track(sid(data::TRACK_01)),
        RadioSeed::Artist(sid(data::ARTIST_NOVA)),
        RadioSeed::Album(sid(data::ALBUM_SLOW)),
        RadioSeed::Playlist(sid(data::PLAYLIST_SUNDAY)),
    ] {
        all_tracks.extend(svc.radio(&seed, &[], 50).await.unwrap());
    }
    assert!(!all_tracks.is_empty());
    assert!(all_tracks.iter().all(|t| t.id != secret));
}

#[tokio::test]
async fn private_plays_do_not_change_group_ranking() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let svc = service(&b, true, vec![], now);
    let before: Vec<Vec<String>> = svc
        .daily_mixes(true)
        .await
        .unwrap()
        .iter()
        .map(|m| ids(&m.tracks))
        .collect();
    // A mountain of private plays for the smallest style.
    for i in 0..80 {
        b.store
            .record_play(&event(data::TRACK_08, now - i * 600_000 - 1000, 0, true))
            .await
            .unwrap();
    }
    let after: Vec<Vec<String>> = svc
        .daily_mixes(true)
        .await
        .unwrap()
        .iter()
        .map(|m| ids(&m.tracks))
        .collect();
    assert_eq!(before, after);
    let on_repeat = svc.on_repeat().await.unwrap();
    // TRACK_08 has only 2 public plays: private ones must not push it to the top.
    assert_ne!(
        on_repeat.tracks.first().map(|t| t.id.as_str()),
        Some(data::TRACK_08)
    );
}

// --------------------------------------------------------------- hidden

#[tokio::test]
async fn hidden_and_blocked_never_appear() {
    let now = sample_now();
    let b = FakeBundle::sample();
    b.store
        .hide(EntityType::Track, &sid(data::TRACK_01))
        .await
        .unwrap();
    b.store
        .hide(EntityType::Artist, &sid(data::ARTIST_SABLE))
        .await
        .unwrap();
    let banned: HashSet<&str> = [
        data::TRACK_01,
        data::TRACK_10,
        data::TRACK_11,
        data::TRACK_12,
    ]
    .into_iter()
    .collect();
    let svc = service(&b, false, vec![], now);
    use chrono::Datelike;
    let year = chrono::DateTime::from_timestamp_millis(now).unwrap().year();
    let mut got: Vec<Track> = Vec::new();
    for m in svc.refresh_all().await.unwrap() {
        got.extend(m.tracks);
    }
    got.extend(svc.top_songs(year).await.unwrap().tracks);
    for seed in [
        RadioSeed::Track(sid(data::TRACK_02)),
        RadioSeed::Artist(sid(data::ARTIST_NOVA)),
        RadioSeed::Album(sid(data::ALBUM_NEON)),
        RadioSeed::Album(sid(data::ALBUM_VELVET)),
    ] {
        got.extend(svc.radio(&seed, &[], 50).await.unwrap());
    }
    assert!(!got.is_empty());
    for t in got {
        assert!(
            !banned.contains(t.id.as_str()),
            "hidden song {} came back",
            t.title
        );
    }
}

// ------------------------------------------------- on repeat / top songs

#[tokio::test]
async fn on_repeat_thresholds_and_window() {
    let now = ms(2026, 12, 20, 12);
    let b = bare().await;
    let plays = [
        (data::TRACK_01, 1),
        (data::TRACK_01, 2),
        (data::TRACK_01, 3),
        (data::TRACK_02, 4), // once only
        (data::TRACK_03, 29),
        (data::TRACK_03, 31), // outside the window: counts once
        (data::TRACK_04, 30),
        (data::TRACK_04, 5), // exactly 30 days ago is inside
        (data::TRACK_05, 10),
        (data::TRACK_05, 9),
    ];
    for (t, days) in plays {
        b.store
            .record_play(&event(t, now - days * DAY, 0, false))
            .await
            .unwrap();
    }
    // TRACK_06: many plays, but all private.
    for d in 1..5 {
        b.store
            .record_play(&event(data::TRACK_06, now - d * DAY, 0, true))
            .await
            .unwrap();
    }
    let m = service(&b, false, vec![], now).on_repeat().await.unwrap();
    assert_eq!(m.id, "on-repeat");
    assert_eq!(m.kind, MixKind::OnRepeat);
    // Most played first; ties by most recent play.
    assert_eq!(
        ids(&m.tracks),
        vec![
            data::TRACK_01.to_string(),
            data::TRACK_04.to_string(),
            data::TRACK_05.to_string()
        ]
    );
}

#[tokio::test]
async fn top_songs_year_boundary_uses_event_offset() {
    let b = bare().await;
    // 23:30 UTC on New Year's Eve at UTC+2 is already 2027.
    b.store
        .record_play(&event(
            data::TRACK_01,
            ms(2026, 12, 31, 23) + 1_800_000,
            120,
            false,
        ))
        .await
        .unwrap();
    // 00:30 UTC on 1 Jan at UTC-1 is still 2026.
    b.store
        .record_play(&event(
            data::TRACK_02,
            ms(2027, 1, 1, 0) + 1_800_000,
            -60,
            false,
        ))
        .await
        .unwrap();
    b.store
        .record_play(&event(data::TRACK_03, ms(2026, 6, 1, 12), 0, false))
        .await
        .unwrap();
    b.store
        .record_play(&event(data::TRACK_03, ms(2026, 6, 2, 12), 0, false))
        .await
        .unwrap();
    let svc = service(&b, false, vec![], ms(2027, 2, 1, 0));
    let y26 = svc.top_songs(2026).await.unwrap();
    assert_eq!(y26.id, "top-songs:2026");
    assert_eq!(y26.title, "Your Top Songs 2026");
    assert_eq!(
        ids(&y26.tracks),
        vec![data::TRACK_03.to_string(), data::TRACK_02.to_string()]
    );
    let y27 = svc.top_songs(2027).await.unwrap();
    assert_eq!(ids(&y27.tracks), vec![data::TRACK_01.to_string()]);
}

#[tokio::test]
async fn top_songs_caps_at_100() {
    let b = bare().await;
    let base = data::sample_tracks()[0].clone();
    for i in 0..120 {
        let mut t = base.clone();
        t.id = sid(&format!("01938a00-0000-7000-8000-0000000f{i:04}"));
        t.title = format!("Song {i:03}");
        b.store.upsert_track(&t).await.unwrap();
        b.store
            .record_play(&event(t.id.as_str(), ms(2026, 5, 1, 12) + i, 0, false))
            .await
            .unwrap();
    }
    let m = service(&b, false, vec![], ms(2026, 12, 1, 0))
        .top_songs(2026)
        .await
        .unwrap();
    assert_eq!(m.tracks.len(), 100);
}

// -------------------------------------------------------- release radar

fn velvet_with_date(date: &str, id: &str) -> Album {
    let mut a = data::sample_albums()[2].clone();
    a.id = sid(id);
    a.release_date = Some(date.into());
    a
}

#[tokio::test]
async fn release_radar_for_followed_artists() {
    let now = ms(2026, 12, 5, 12);
    let b = bare().await;
    for a in data::FOLLOWED_ARTISTS {
        b.store.follow_artist(&sid(a)).await.unwrap();
    }
    b.store
        .hide(EntityType::Track, &sid(data::TRACK_12))
        .await
        .unwrap();
    let neon = {
        let mut a = data::sample_albums()[0].clone();
        a.release_date = Some("2026-12-01".into());
        a
    };
    let too_old = velvet_with_date("2026-10-01", "01938a00-0000-7000-8000-00000000b777");
    let velvet = velvet_with_date("2026-11-27", data::ALBUM_VELVET);
    let svc = service(&b, false, vec![velvet.clone(), too_old, neon.clone()], now);
    let m = svc.release_radar().await.unwrap();
    assert_eq!(m.id, "release-radar");
    assert_eq!(m.kind, MixKind::ReleaseRadar);
    // Newest first; the old one is out.
    assert_eq!(
        m.albums
            .iter()
            .map(|a| a.id.to_string())
            .collect::<Vec<_>>(),
        vec![data::ALBUM_NEON.to_string(), data::ALBUM_VELVET.to_string()]
    );
    let got = ids(&m.tracks);
    assert!(got.contains(&data::TRACK_10.to_string()));
    assert!(got.contains(&data::TRACK_01.to_string()));
    assert!(!got.contains(&data::TRACK_12.to_string()), "hidden song");
    let mut dedup = got.clone();
    dedup.dedup();
    assert_eq!(dedup.len(), got.len());
    // Cached.
    assert!(
        svc.all()
            .await
            .unwrap()
            .iter()
            .any(|m| m.id == "release-radar")
    );
}

#[tokio::test]
async fn release_radar_empty_when_catalog_fails() {
    let b = FakeBundle::sample();
    let svc = service(&b, true, vec![], sample_now());
    let m = svc.release_radar().await.unwrap();
    assert!(m.tracks.is_empty() && m.albums.is_empty());
    // Everything else still builds.
    assert!(!svc.daily_mixes(true).await.unwrap().is_empty());
    assert!(!svc.refresh_all().await.unwrap().is_empty());
}

// ---------------------------------------------------------------- radio

#[tokio::test]
async fn radio_excludes_and_limits() {
    let b = FakeBundle::sample();
    let svc = service(&b, false, vec![], sample_now());
    let seed = RadioSeed::Track(sid(data::TRACK_01));
    let exclude = [sid(data::TRACK_02)];
    let out = svc.radio(&seed, &exclude, 8).await.unwrap();
    assert!(!out.is_empty() && out.len() <= 8);
    let got = ids(&out);
    assert!(!got.contains(&data::TRACK_01.to_string()));
    assert!(!got.contains(&data::TRACK_02.to_string()));
    let unique: HashSet<_> = got.iter().collect();
    assert_eq!(unique.len(), got.len());
    assert_eq!(svc.radio(&seed, &[], 3).await.unwrap().len(), 3);
    assert!(svc.radio(&seed, &[], 0).await.unwrap().is_empty());
    // Deterministic.
    assert_eq!(ids(&svc.radio(&seed, &exclude, 8).await.unwrap()), got);
}

#[tokio::test]
async fn radio_unknown_seed_is_not_found() {
    let b = FakeBundle::sample();
    let svc = service(&b, false, vec![], sample_now());
    let nope = sid("01938a00-0000-7000-8000-0000000000ff");
    for seed in [
        RadioSeed::Track(nope.clone()),
        RadioSeed::Artist(nope.clone()),
        RadioSeed::Album(nope.clone()),
        RadioSeed::Playlist(nope.clone()),
    ] {
        let e = svc.radio(&seed, &[], 10).await.unwrap_err();
        assert!(matches!(e, SereneError::NotFound(_)), "{e:?}");
    }
}

#[tokio::test]
async fn radio_works_on_history_alone_and_varies_artists() {
    let b = FakeBundle::sample();
    let svc = service(&b, true, vec![], sample_now());
    let out = svc
        .radio(&RadioSeed::Track(sid(data::TRACK_01)), &[], 6)
        .await
        .unwrap();
    assert_eq!(out.len(), 6);
    let nova = out
        .iter()
        .filter(|t| t.artists.first().map(|a| a.artist_id.as_str()) == Some(data::ARTIST_NOVA))
        .count();
    assert!(nova <= 3, "one artist took {nova} of 6");
    // Other seed kinds work too.
    for seed in [
        RadioSeed::Artist(sid(data::ARTIST_QUIET)),
        RadioSeed::Album(sid(data::ALBUM_NEON)),
        RadioSeed::Playlist(sid(data::PLAYLIST_LATE_NIGHT)),
    ] {
        assert!(!svc.radio(&seed, &[], 5).await.unwrap().is_empty());
    }
}

// ----------------------------------------------------------- refresh_all

#[tokio::test]
async fn refresh_all_and_all_are_ordered() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let svc = service(&b, false, vec![], now);
    assert!(svc.all().await.unwrap().is_empty());
    let mixes = svc.refresh_all().await.unwrap();
    let rank = |m: &Mix| match m.kind {
        MixKind::Daily => 0,
        MixKind::TopSongs => 1,
        MixKind::OnRepeat => 2,
        MixKind::ReleaseRadar => 3,
        MixKind::Radio => 4,
    };
    assert!(mixes.windows(2).all(|w| rank(&w[0]) <= rank(&w[1])));
    let dailies: Vec<&str> = mixes
        .iter()
        .filter(|m| m.kind == MixKind::Daily)
        .map(|m| m.id.as_str())
        .collect();
    assert!(!dailies.is_empty());
    assert_eq!(dailies[0], "daily:1");
    assert!(mixes.iter().any(|m| m.id.starts_with("top-songs:")));
    assert!(mixes.iter().any(|m| m.id == "on-repeat"));
    assert_eq!(svc.all().await.unwrap(), mixes);
}

#[tokio::test]
async fn merged_track_ids_count_together() {
    let now = ms(2026, 12, 20, 12);
    let b = bare().await;
    // TRACK_02 once, TRACK_01 once: neither is "on repeat" alone.
    for (t, days) in [(data::TRACK_01, 1), (data::TRACK_02, 2)] {
        b.store
            .record_play(&event(t, now - days * DAY, 0, false))
            .await
            .unwrap();
    }
    let before = service(&b, false, vec![], now).on_repeat().await.unwrap();
    assert!(before.tracks.is_empty());
    // Merge TRACK_02 into TRACK_01: two plays of one song now.
    b.store
        .merge_entities(
            EntityType::Track,
            &sid(data::TRACK_02),
            &sid(data::TRACK_01),
        )
        .await
        .unwrap();
    let after = service(&b, false, vec![], now).on_repeat().await.unwrap();
    assert_eq!(ids(&after.tracks), vec![data::TRACK_01.to_string()]);
}

// ------------------------------------------------------------- snooze

async fn snooze(b: &FakeBundle, id: &str, until: i64) {
    let mut map = serene_mixes::snooze::read_snoozes(b.store.as_ref())
        .await
        .unwrap();
    map.insert(id.to_string(), until);
    serene_mixes::snooze::write_snoozes(b.store.as_ref(), map, 0)
        .await
        .unwrap();
}

#[tokio::test]
async fn snoozed_songs_leave_every_mix_until_they_end() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let svc = service(&b, false, vec![], now);
    // Pick songs that really show up today.
    let mut before: Vec<Track> = Vec::new();
    for m in svc.refresh_all().await.unwrap() {
        before.extend(m.tracks);
    }
    let seed = RadioSeed::Track(sid(data::TRACK_01));
    let radio_before = svc.radio(&seed, &[], 50).await.unwrap();
    before.extend(radio_before.clone());
    assert!(!before.is_empty());
    let victims: HashSet<String> = before.iter().map(|t| t.id.to_string()).collect();
    for v in &victims {
        snooze(&b, v, now + DAY).await;
    }

    let mut after: Vec<Track> = Vec::new();
    for m in svc.all().await.unwrap() {
        after.extend(m.tracks); // cached mixes are filtered too
    }
    for m in svc.refresh_all().await.unwrap() {
        after.extend(m.tracks);
    }
    after.extend(svc.on_repeat().await.unwrap().tracks);
    after.extend(svc.radio(&seed, &[], 50).await.unwrap());
    for t in &after {
        assert!(
            !victims.contains(t.id.as_str()),
            "snoozed {} came back",
            t.title
        );
    }

    // Once the snooze has ended they are allowed again.
    let later = service(&b, false, vec![], now + 2 * DAY);
    let radio_later = later.radio(&seed, &[], 50).await.unwrap();
    assert!(
        radio_later.iter().any(|t| victims.contains(t.id.as_str())),
        "expired snoozes still block"
    );
}

#[tokio::test]
async fn a_song_hidden_today_leaves_the_mixes_already_made() {
    use serene_types::EntityType;
    use serene_types::traits::LibraryStore;
    let b = FakeBundle::sample();
    let svc = service(&b, false, vec![], sample_now());
    let gone = svc.refresh_all().await.unwrap()[0].tracks[0].id.clone();
    b.store.hide(EntityType::Track, &gone).await.unwrap();
    for m in svc.all().await.unwrap() {
        assert!(m.tracks.iter().all(|t| t.id != gone), "still in {}", m.id);
    }
}

// -------------------------------------------------------------- skipped

fn skip_event(track: &str, at: i64) -> PlayEvent {
    let mut e = event(track, at, 0, false);
    e.seconds_played = 5;
    e.completed = false;
    e.skipped = true;
    e
}

#[tokio::test]
async fn skipped_plays_do_not_feed_mixes_but_counted_plays_do() {
    let now = ms(2026, 12, 20, 12);
    let b = bare().await;
    // TRACK_01: counted plays. TRACK_06: many plays, every one a skip.
    for d in 1..4 {
        b.store
            .record_play(&event(data::TRACK_01, now - d * DAY, 0, false))
            .await
            .unwrap();
    }
    for d in 1..6 {
        b.store
            .record_play(&skip_event(data::TRACK_06, now - d * DAY))
            .await
            .unwrap();
    }
    let svc = service(&b, false, vec![], now);
    let m = svc.on_repeat().await.unwrap();
    assert_eq!(ids(&m.tracks), vec![data::TRACK_01.to_string()]);
    let top = svc.top_songs(2026).await.unwrap();
    assert_eq!(ids(&top.tracks), vec![data::TRACK_01.to_string()]);
}

#[tokio::test]
async fn skip_only_track_never_drives_a_mix() {
    let now = sample_now();
    let b = FakeBundle::sample();
    let secret = secret_track(&b).await;
    for i in 0..6 {
        b.store
            .record_play(&skip_event(secret.as_str(), now - i * 3_600_000 - 60_000))
            .await
            .unwrap();
    }
    let svc = service(&b, false, vec![], now);
    let mut all_tracks: Vec<Track> = Vec::new();
    for m in svc.daily_mixes(true).await.unwrap() {
        all_tracks.extend(m.tracks);
    }
    all_tracks.extend(svc.on_repeat().await.unwrap().tracks);
    assert!(!all_tracks.is_empty());
    assert!(all_tracks.iter().all(|t| t.id != secret));
}
