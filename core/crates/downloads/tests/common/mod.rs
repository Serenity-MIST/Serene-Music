#![allow(dead_code)]
//! Shared test helpers: a matcher that points at wiremock, audio generators.

use async_trait::async_trait;
use serene_downloads::DownloadManager;
use serene_types::fakes::{FakeBundle, FakeLibraryStore, data};
use serene_types::traits::{DeviceStore, Downloads, LibraryStore, Matcher};
use serene_types::*;
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::Arc;
use wiremock::matchers::{method, path};
use wiremock::{Mock, MockServer, ResponseTemplate};

/// Everything else is delegated to the fake matcher; `resolve` points at the
/// wiremock server (`<base>/audio/<track_id>`).
pub struct TestMatcher {
    pub inner: Arc<dyn Matcher>,
    pub base: String,
    pub format: Option<StreamFormat>,
}

#[async_trait]
impl Matcher for TestMatcher {
    async fn candidates(&self, track: &Track) -> Result<Vec<StreamCandidate>> {
        self.inner.candidates(track).await
    }
    async fn resolve(&self, track: &Track, quality: StreamQuality) -> Result<ResolvedStream> {
        let mut headers = BTreeMap::new();
        headers.insert("X-Test".to_string(), "1".to_string());
        Ok(ResolvedStream {
            track_id: track.id.clone(),
            url: format!("{}/audio/{}", self.base, track.id),
            origin: StreamOrigin::Remote,
            // Songs whose id starts with "other-" come from a second source.
            plugin_id: if track.id.as_str().starts_with("other-") {
                "other.source".into()
            } else {
                "test.source".into()
            },
            source_ref: format!("ref-{}", track.id),
            format: self.format,
            bitrate_kbps: Some(128),
            sample_rate_hz: None,
            expires_at: None,
            headers,
            loudness_lufs: None,
            quality,
        })
    }
    async fn refresh_if_expiring(
        &self,
        stream: &ResolvedStream,
        margin_ms: i64,
    ) -> Result<ResolvedStream> {
        self.inner.refresh_if_expiring(stream, margin_ms).await
    }
    async fn pick(&self, candidate: &StreamCandidate) -> Result<()> {
        self.inner.pick(candidate).await
    }
    async fn clear_pick(&self, track_id: &SereneId) -> Result<()> {
        self.inner.clear_pick(track_id).await
    }
    fn score(&self, track: &Track, candidate: &ProviderTrack) -> f32 {
        self.inner.score(track, candidate)
    }
    async fn match_imported(&self, item: &ImportedTrack) -> Result<Option<(Track, f32)>> {
        self.inner.match_imported(item).await
    }
    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(ImportProgress) + Send + Sync>>,
    ) -> Result<ImportReport> {
        self.inner.import_playlist(url, progress).await
    }
}

pub struct Env {
    pub store: Arc<FakeLibraryStore>,
    pub sunday: String,
    pub late_night: String,
    pub server: MockServer,
    pub dir: tempfile::TempDir,
    pub mgr: Arc<DownloadManager>,
}

impl Env {
    /// `format = None` gives `.bin` files that no tag writer touches (for
    /// byte-exact checks); `Some(Mp3)` gives real tagging.
    pub async fn new(format: Option<StreamFormat>) -> Env {
        // Sample songs, albums and likes but no play history (the sample play
        // events would mix into the smart pass). Only the matcher comes from the
        // bundle; `resolve` is replaced below.
        let bundle = FakeBundle::sample();
        let store = Arc::new(FakeLibraryStore::new(DeviceId(data::DEVICE_PHONE.into())));
        for a in data::sample_artists() {
            store.upsert_artist(&a).await.unwrap();
        }
        for a in data::sample_albums() {
            store.upsert_album(&a).await.unwrap();
        }
        for t in data::sample_tracks() {
            store.upsert_track(&t).await.unwrap();
        }
        for t in data::LIKED_TRACKS {
            store.like_track(&SereneId::from(t)).await.unwrap();
        }
        let mut made = Vec::new();
        for (name, list) in [
            ("Sunday", &data::SUNDAY_TRACKS[..]),
            ("Late night", &data::LATE_NIGHT_TRACKS[..]),
        ] {
            let p = store.create_playlist(name, None).await.unwrap();
            store
                .add_to_playlist(&p.id, &ids(list), InsertAt::End)
                .await
                .unwrap();
            made.push(p.id.0);
        }
        let server = MockServer::start().await;
        let dir = tempfile::tempdir().unwrap();
        let matcher = Arc::new(TestMatcher {
            inner: bundle.matcher.clone(),
            base: server.uri(),
            format,
        });
        let mgr = DownloadManager::new(
            store.clone(),
            store.clone(),
            matcher,
            dir.path().to_path_buf(),
        );
        let env = Env {
            store,
            sunday: made[0].clone(),
            late_night: made[1].clone(),
            server,
            dir,
            mgr,
        };
        env.wifi().await;
        env
    }

    pub fn dev(&self) -> &dyn DeviceStore {
        self.store.as_ref()
    }
    pub fn lib(&self) -> &dyn LibraryStore {
        self.store.as_ref()
    }

    pub async fn set_net(&self, network: NetworkKind, charging: bool) {
        self.mgr
            .set_conditions(DeviceConditions {
                network,
                charging,
                free_bytes: None,
            })
            .await
            .unwrap();
    }
    pub async fn wifi(&self) {
        self.set_net(NetworkKind::Wifi, true).await;
    }

    pub async fn rules(&self, f: impl FnOnce(&mut DownloadRules)) {
        let mut r = self.mgr.rules().await.unwrap();
        f(&mut r);
        self.mgr.set_rules(r).await.unwrap();
    }

    /// Serve `body` at `/audio/<id>` (any request).
    pub async fn serve(&self, id: &str, body: Vec<u8>) {
        Mock::given(method("GET"))
            .and(path(format!("/audio/{id}")))
            .respond_with(ResponseTemplate::new(200).set_body_bytes(body))
            .mount(&self.server)
            .await;
    }

    pub async fn serve_all(&self, ids: &[&str], body: Vec<u8>) {
        for id in ids {
            self.serve(id, body.clone()).await;
        }
    }

    pub async fn audio_requests(&self) -> usize {
        self.server
            .received_requests()
            .await
            .unwrap_or_default()
            .iter()
            .filter(|r| r.url.path().starts_with("/audio/"))
            .count()
    }

    pub fn file_of(&self, id: &str, ext: &str) -> PathBuf {
        self.dir.path().join(format!("{id}.{ext}"))
    }

    pub async fn status(&self, id: &str) -> Option<DownloadStatus> {
        self.dev()
            .download(&SereneId::from(id))
            .await
            .unwrap()
            .map(|d| d.status)
    }

    pub async fn play(&self, ctx: ContextType, ctx_id: &str, track: &str, ago_ms: i64) {
        self.lib()
            .record_play(&PlayEvent {
                id: SereneId::new(),
                track_id: SereneId::from(track),
                device_id: self.lib().device_id(),
                started_at: now_ms() - ago_ms,
                seconds_played: 120,
                track_duration_ms: Some(200_000),
                completed: true,
                skipped: false,
                private: false,
                context_type: Some(ctx),
                context_id: Some(ctx_id.to_string()),
                plugin_id: None,
                tz_offset_min: 0,
            })
            .await
            .unwrap();
    }
}

/// Bytes of a minimal valid MP3 (MPEG-1 Layer III, 128 kbps, 44.1 kHz, silence).
/// Each frame is 417 bytes.
pub fn mp3_bytes(frames: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(frames * 417);
    for _ in 0..frames {
        out.extend_from_slice(&[0xFF, 0xFB, 0x90, 0x00]);
        out.extend(std::iter::repeat_n(0u8, 413));
    }
    out
}

/// About `size` bytes of valid MP3.
pub fn mp3_of_size(size: usize) -> Vec<u8> {
    mp3_bytes(size / 417)
}

/// Non-audio bytes with a recognisable pattern.
pub fn pattern(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8).collect()
}

pub const T01: &str = data::TRACK_01;
pub const T02: &str = data::TRACK_02;
pub const T03: &str = data::TRACK_03;
pub const T04: &str = data::TRACK_04;
pub const T06: &str = data::TRACK_06;
pub const T10: &str = data::TRACK_10;
pub const T11: &str = data::TRACK_11;

pub fn ids(list: &[&str]) -> Vec<SereneId> {
    list.iter().map(|s| SereneId::from(*s)).collect()
}

/// Add `n` songs named `<prefix>-<i>` (copies of the first sample song) to the library.
pub async fn add_tracks(env: &Env, prefix: &str, n: usize) -> Vec<String> {
    let base = data::sample_tracks().remove(0);
    let mut out = Vec::new();
    for i in 0..n {
        let id = format!("{prefix}-{i}");
        let mut t = base.clone();
        t.id = SereneId::from(id.as_str());
        t.title = format!("Song {id}");
        t.isrc = None;
        env.store.upsert_track(&t).await.unwrap();
        out.push(id);
    }
    out
}

/// A 16-bit stereo 48 kHz WAV of a 1 kHz sine at `dbfs`, `secs` long.
pub fn sine_wav(dbfs: f64, secs: u32) -> Vec<u8> {
    let rate = 48_000u32;
    let amp = 10f64.powf(dbfs / 20.0) * f64::from(i16::MAX);
    let mut data = Vec::new();
    for n in 0..rate * secs {
        let t = f64::from(n) / f64::from(rate);
        let v = (amp * (2.0 * std::f64::consts::PI * 1000.0 * t).sin()) as i16;
        data.extend(v.to_le_bytes());
        data.extend(v.to_le_bytes());
    }
    let mut out = Vec::new();
    out.extend(b"RIFF");
    out.extend((36 + data.len() as u32).to_le_bytes());
    out.extend(b"WAVEfmt ");
    out.extend(16u32.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(2u16.to_le_bytes());
    out.extend(rate.to_le_bytes());
    out.extend((rate * 4).to_le_bytes());
    out.extend(4u16.to_le_bytes());
    out.extend(16u16.to_le_bytes());
    out.extend(b"data");
    out.extend((data.len() as u32).to_le_bytes());
    out.extend(data);
    out
}
