//! [`FakePluginRuntime`] (canned provider results, no JS) and
//! [`FakeSourceManager`] (repos, installs, settings, order and health, no network).

use super::data::{self, DEFAULT_PROVIDER_ORDER};
use super::util::{matches_words, normalise, semver_cmp};
use crate::traits::{PluginRuntime, PluginStore, Secrets, SourceManager};
use crate::*;
use async_trait::async_trait;
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};

// ---------------------------------------------------------------------------
// Canned provider data, built from the sample catalog
// ---------------------------------------------------------------------------

/// Id prefix each sample plugin uses for its own ids ("dz-t0", "mb-al1", "src-t3").
pub fn provider_prefix(plugin_id: &str) -> Option<&'static str> {
    match plugin_id {
        data::PLUGIN_DEEZER => Some("dz"),
        data::PLUGIN_MUSICBRAINZ => Some("mb"),
        data::PLUGIN_TEST_SOURCE => Some("src"),
        _ => None,
    }
}

fn parse_ref(id: &str, prefix: &str, kind: &str) -> Option<(usize, bool)> {
    let rest = id.strip_prefix(&format!("{prefix}-{kind}"))?;
    let (num, live) = match rest.strip_suffix("-live") {
        Some(n) => (n, true),
        None => (rest, false),
    };
    num.parse().ok().map(|n| (n, live))
}

fn artist_index(id: &SereneId) -> usize {
    [data::ARTIST_NOVA, data::ARTIST_QUIET, data::ARTIST_SABLE]
        .iter()
        .position(|a| *a == id.as_str())
        .unwrap_or(0)
}

fn album_index(id: &SereneId) -> usize {
    [data::ALBUM_NEON, data::ALBUM_SLOW, data::ALBUM_VELVET]
        .iter()
        .position(|a| *a == id.as_str())
        .unwrap_or(0)
}

fn artwork(url: &Option<String>) -> Vec<Artwork> {
    url.iter()
        .map(|u| Artwork {
            url: u.clone(),
            width: Some(1000),
            height: Some(1000),
        })
        .collect()
}

fn artist_ref(prefix: &str, a: &Artist, with_mbid: bool) -> ProviderArtistRef {
    ProviderArtistRef {
        id: Some(format!("{prefix}-ar{}", artist_index(&a.id))),
        name: a.name.clone(),
        mbid: if with_mbid { a.mbid.clone() } else { None },
    }
}

/// The canned `Track` a sample plugin returns for sample song `n` (0-based).
/// `live` gives the fake source's "(Live)" variant (+20 s, different title).
pub fn provider_track(plugin_id: &str, n: usize, live: bool) -> Option<ProviderTrack> {
    let prefix = provider_prefix(plugin_id)?;
    let t = data::sample_tracks().into_iter().nth(n)?;
    let artists = data::sample_artists();
    let album = data::sample_albums()
        .into_iter()
        .find(|a| Some(&a.id) == t.album_id.as_ref())?;
    let rich = prefix != "src";
    let mb = prefix == "mb";
    let refs: Vec<ProviderArtistRef> = t
        .artists
        .iter()
        .filter_map(|c| artists.iter().find(|a| a.id == c.artist_id))
        .map(|a| artist_ref(prefix, a, mb))
        .collect();
    Some(ProviderTrack {
        id: format!("{prefix}-t{n}{}", if live { "-live" } else { "" }),
        title: if live {
            format!("{} (Live)", t.title)
        } else {
            t.title.clone()
        },
        artists: refs,
        album: Some(ProviderAlbumRef {
            id: Some(format!("{prefix}-al{}", album_index(&album.id))),
            title: album.title.clone(),
            mbid: if mb { album.mbid.clone() } else { None },
            upc: if prefix == "dz" {
                album.upc.clone()
            } else {
                None
            },
            artwork: artwork(&album.artwork_url),
        }),
        duration_ms: t.duration_ms.map(|d| if live { d + 20_000 } else { d }),
        track_number: t.track_number,
        disc_number: t.disc_number,
        explicit: if rich { t.explicit } else { None },
        release_date: t.release_date.clone(),
        genres: if rich { t.genres.clone() } else { vec![] },
        credits: if mb { t.credits.clone() } else { vec![] },
        bpm: if prefix == "dz" { t.bpm } else { None },
        artwork: artwork(&t.artwork_url),
        url: Some(format!("https://example.com/{prefix}/track/{n}")),
        isrc: if rich { t.isrc.clone() } else { None },
        mbid: if mb { t.mbid.clone() } else { None },
        upc: None,
        kind: None,
        popularity: None,
    })
}

/// The canned `Album` for sample album `k` (0-based), with its tracks when `with_tracks`.
pub fn provider_album(plugin_id: &str, k: usize, with_tracks: bool) -> Option<ProviderAlbum> {
    let prefix = provider_prefix(plugin_id)?;
    let a = data::sample_albums().into_iter().nth(k)?;
    let artists = data::sample_artists();
    let mb = prefix == "mb";
    let tracks: Vec<ProviderTrack> = data::sample_tracks()
        .iter()
        .enumerate()
        .filter(|(_, t)| t.album_id.as_ref() == Some(&a.id))
        .filter_map(|(n, _)| provider_track(plugin_id, n, false))
        .collect();
    Some(ProviderAlbum {
        id: format!("{prefix}-al{k}"),
        title: a.title.clone(),
        artists: a
            .artists
            .iter()
            .filter_map(|c| artists.iter().find(|x| x.id == c.artist_id))
            .map(|x| artist_ref(prefix, x, mb))
            .collect(),
        album_type: a.album_type,
        release_date: a.release_date.clone(),
        track_count: Some(tracks.len() as u32),
        label: a.label.clone(),
        genres: a.genres.clone(),
        artwork: artwork(&a.artwork_url),
        tracks: if with_tracks { Some(tracks) } else { None },
        url: Some(format!("https://example.com/{prefix}/album/{k}")),
        isrc: None,
        mbid: if mb { a.mbid.clone() } else { None },
        upc: if prefix == "dz" { a.upc.clone() } else { None },
    })
}

/// The canned `Artist` for sample artist `k` (0-based); `full` adds top
/// tracks, albums and similar artists.
pub fn provider_artist(plugin_id: &str, k: usize, full: bool) -> Option<ProviderArtist> {
    let prefix = provider_prefix(plugin_id)?;
    let artists = data::sample_artists();
    let a = artists.get(k)?.clone();
    let mb = prefix == "mb";
    let (top, albums, similar) = if full {
        let top: Vec<ProviderTrack> = data::sample_tracks()
            .iter()
            .enumerate()
            .filter(|(_, t)| t.artists.iter().any(|c| c.artist_id == a.id))
            .filter_map(|(n, _)| provider_track(plugin_id, n, false))
            .collect();
        let albums: Vec<ProviderAlbum> = data::sample_albums()
            .iter()
            .enumerate()
            .filter(|(_, al)| al.artists.iter().any(|c| c.artist_id == a.id))
            .filter_map(|(i, _)| provider_album(plugin_id, i, false))
            .collect();
        let similar: Vec<ProviderArtistRef> = artists
            .iter()
            .filter(|x| x.id != a.id)
            .map(|x| artist_ref(prefix, x, mb))
            .collect();
        (Some(top), Some(albums), Some(similar))
    } else {
        (None, None, None)
    };
    Some(ProviderArtist {
        id: format!("{prefix}-ar{k}"),
        name: a.name.clone(),
        mbid: if mb { a.mbid.clone() } else { None },
        artwork: artwork(&a.artwork_url),
        genres: a.genres.clone(),
        bio: a.bio.clone(),
        top_tracks: top,
        albums,
        similar,
        url: Some(format!("https://example.com/{prefix}/artist/{k}")),
    })
}

fn sample_remote_playlist(with_tracks: bool) -> ProviderPlaylist {
    let tracks: Vec<ProviderTrack> = [0usize, 5, 9, 11]
        .iter()
        .filter_map(|n| provider_track(data::PLUGIN_DEEZER, *n, false))
        .collect();
    ProviderPlaylist {
        id: "dz-pl1".into(),
        title: "Chill Picks".into(),
        description: Some("Soft synths and slow soul.".into()),
        owner: Some("Deezer Editors".into()),
        artwork: vec![Artwork {
            url: "https://example.com/art/chill-picks.jpg".into(),
            width: None,
            height: None,
        }],
        track_count: Some(tracks.len() as u32),
        tracks: if with_tracks { Some(tracks) } else { None },
        url: Some("https://example.com/dz/playlist/1".into()),
    }
}

/// The playlist the fake Spotify importer returns for any Spotify link:
/// four songs from the sample catalog (one with ISRC, others by name) and one
/// song that exists nowhere.
pub fn sample_imported_playlist(url: &str) -> ImportedPlaylist {
    let t = data::sample_tracks();
    let it = |pos: u32, title: &str, artists: &[&str], dur: Option<u64>, isrc: Option<String>| {
        ImportedTrack {
            position: pos,
            title: title.into(),
            artists: artists.iter().map(|a| a.to_string()).collect(),
            album: None,
            duration_ms: dur,
            raw_title: None,
            source_id: Some(format!("sp{pos}")),
            source_url: None,
            isrc,
            mbid: None,
            upc: None,
        }
    };
    ImportedPlaylist {
        title: "Road Trip Mix".into(),
        description: Some("Imported from Spotify".into()),
        owner: Some("someone".into()),
        artwork: vec![],
        source_url: url.into(),
        tracks: vec![
            it(
                1,
                "Neon Tides",
                &["Nova Lights"],
                t[0].duration_ms,
                t[0].isrc.clone(),
            ),
            it(2, "Lanterns", &["The Quiet Hours"], t[5].duration_ms, None),
            it(
                3,
                "Velvet Weather",
                &["Sable & June"],
                t[9].duration_ms,
                None,
            ),
            it(
                4,
                "Honey & Smoke",
                &["Sable & June", "Nova Lights"],
                t[10].duration_ms,
                None,
            ),
            it(
                5,
                "Song That Does Not Exist",
                &["Nobody Known"],
                Some(180_000),
                None,
            ),
        ],
        complete: true,
        warnings: vec![],
    }
}

// ---------------------------------------------------------------------------
// FakePluginRuntime
// ---------------------------------------------------------------------------

struct RtState {
    loaded: BTreeMap<PluginId, (PluginManifest, BTreeMap<String, SettingValue>)>,
    failing: HashMap<PluginId, PluginErrorCode>,
    logs: HashMap<PluginId, Vec<PluginLogLine>>,
    calls: HashMap<PluginId, usize>,
    /// Songs only a search with `uploads` finds: (plugin, song).
    uploads: Vec<(String, ProviderTrack)>,
}

/// A plugin runtime that runs no JS: each loaded plugin answers with canned
/// data derived from the sample catalog (see [`provider_track`]).
///
/// - Unloaded plugin → `SereneError::NotFound`.
/// - Function not in `provides` → `Plugin { code: Unsupported }`.
/// - `load` fails with `InvalidInput` for `sdk != 1` and with
///   `Plugin { code: Script }` if the code contains `__FAKE_SYNTAX_ERROR__`.
/// - `test.source` streams are `https://stream.example.com/...` URLs that
///   expire one hour after the call.
/// - [`FakePluginRuntime::fail_plugin`] makes every call of a plugin fail.
pub struct FakePluginRuntime {
    st: Mutex<RtState>,
}

impl Default for FakePluginRuntime {
    fn default() -> Self {
        Self::new()
    }
}

impl FakePluginRuntime {
    /// A runtime with nothing loaded.
    pub fn new() -> Self {
        FakePluginRuntime {
            st: Mutex::new(RtState {
                loaded: BTreeMap::new(),
                failing: HashMap::new(),
                logs: HashMap::new(),
                calls: HashMap::new(),
                uploads: Vec::new(),
            }),
        }
    }

    /// A runtime with every sample manifest ([`data::sample_manifests`]) loaded.
    pub fn with_sample_plugins() -> Self {
        let rt = Self::new();
        {
            let mut st = rt.lock();
            for m in data::sample_manifests() {
                st.loaded.insert(m.id.clone(), (m, BTreeMap::new()));
            }
        }
        rt
    }

    fn lock(&self) -> MutexGuard<'_, RtState> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Make every call to `plugin_id` fail with `code` (simulates an outage).
    pub fn fail_plugin(&self, plugin_id: &str, code: PluginErrorCode) {
        self.lock().failing.insert(plugin_id.into(), code);
    }

    /// A song that only a search through ordinary uploads finds.
    pub fn add_upload(&self, plugin_id: &str, track: ProviderTrack) {
        self.lock().uploads.push((plugin_id.into(), track));
    }

    fn uploads_of(&self, plugin_id: &str) -> Vec<ProviderTrack> {
        let st = self.lock();
        let own = st.uploads.iter().filter(|(p, _)| p == plugin_id);
        own.map(|(_, t)| t.clone()).collect()
    }

    /// Undo [`FakePluginRuntime::fail_plugin`].
    pub fn heal_plugin(&self, plugin_id: &str) {
        self.lock().failing.remove(plugin_id);
    }

    /// How many calls reached `plugin_id` (after the provides check).
    pub fn call_count(&self, plugin_id: &str) -> usize {
        self.lock().calls.get(plugin_id).copied().unwrap_or(0)
    }

    /// Current `host.settings` of a loaded plugin.
    pub fn settings_of(&self, plugin_id: &str) -> Option<BTreeMap<String, SettingValue>> {
        self.lock().loaded.get(plugin_id).map(|(_, s)| s.clone())
    }

    fn log(st: &mut RtState, plugin_id: &str, level: &str, message: String) {
        let logs = st.logs.entry(plugin_id.into()).or_default();
        logs.push(PluginLogLine {
            plugin_id: plugin_id.into(),
            at: now_ms(),
            level: level.into(),
            message,
            data: None,
        });
        if logs.len() > 200 {
            logs.remove(0);
        }
    }

    fn check(&self, plugin_id: &str, f: PluginFunction) -> Result<()> {
        let mut st = self.lock();
        let (m, _) = st
            .loaded
            .get(plugin_id)
            .ok_or_else(|| SereneError::NotFound(format!("plugin {plugin_id} is not loaded")))?;
        if !m.provides(f) {
            return Err(SereneError::plugin(
                plugin_id,
                PluginErrorCode::Unsupported,
                format!("{plugin_id} does not provide {}", f.js_name()),
            ));
        }
        *st.calls.entry(plugin_id.into()).or_insert(0) += 1;
        Self::log(&mut st, plugin_id, "debug", format!("call {}", f.js_name()));
        if let Some(code) = st.failing.get(plugin_id).copied() {
            Self::log(
                &mut st,
                plugin_id,
                "error",
                format!("{} failed ({code:?})", f.js_name()),
            );
            return Err(SereneError::plugin(plugin_id, code, "simulated failure"));
        }
        Ok(())
    }
}

#[async_trait]
impl PluginRuntime for FakePluginRuntime {
    async fn load(&self, bundle: PluginBundle) -> Result<()> {
        if bundle.manifest.sdk != PLUGIN_SDK_VERSION {
            return Err(SereneError::InvalidInput(format!(
                "plugin sdk {} is not supported",
                bundle.manifest.sdk
            )));
        }
        if bundle.code.contains("__FAKE_SYNTAX_ERROR__") {
            return Err(SereneError::plugin(
                &bundle.manifest.id,
                PluginErrorCode::Script,
                "SyntaxError: unexpected token",
            ));
        }
        let mut st = self.lock();
        let id = bundle.manifest.id.clone();
        Self::log(
            &mut st,
            &id,
            "info",
            format!("loaded {} {}", id, bundle.manifest.version),
        );
        st.loaded.insert(id, (bundle.manifest, bundle.settings));
        Ok(())
    }

    async fn unload(&self, plugin_id: &str) -> Result<()> {
        self.lock().loaded.remove(plugin_id);
        Ok(())
    }

    fn loaded(&self) -> Vec<PluginManifest> {
        self.lock()
            .loaded
            .values()
            .map(|(m, _)| m.clone())
            .collect()
    }

    async fn update_settings(
        &self,
        plugin_id: &str,
        settings: BTreeMap<String, SettingValue>,
    ) -> Result<()> {
        let mut st = self.lock();
        let entry = st
            .loaded
            .get_mut(plugin_id)
            .ok_or_else(|| SereneError::NotFound(format!("plugin {plugin_id} is not loaded")))?;
        entry.1 = settings;
        Ok(())
    }

    async fn search(
        &self,
        plugin_id: &str,
        query: &ProviderSearchQuery,
    ) -> Result<ProviderSearchResults> {
        self.check(plugin_id, PluginFunction::Search)?;
        let Some(prefix) = provider_prefix(plugin_id) else {
            return Ok(ProviderSearchResults::default());
        };
        let text = query.text.clone().unwrap_or_else(|| {
            [query.title.clone(), query.artist.clone()]
                .into_iter()
                .flatten()
                .collect::<Vec<_>>()
                .join(" ")
        });
        let want = |t: ProviderSearchType| query.types.is_empty() || query.types.contains(&t);
        let (offset, limit) = (
            query.offset.unwrap_or(0) as usize,
            query.limit.unwrap_or(20) as usize,
        );
        let mut out = ProviderSearchResults::default();
        let tracks = data::sample_tracks();
        if query.uploads == Some(true) {
            out.tracks.extend(self.uploads_of(plugin_id));
        }
        if want(ProviderSearchType::Track) {
            for (n, t) in tracks.iter().enumerate() {
                let hay = format!(
                    "{} {} {}",
                    t.title,
                    t.artist_display,
                    t.album_title.clone().unwrap_or_default()
                );
                let isrc_hit = prefix != "src" && query.isrc.is_some() && query.isrc == t.isrc;
                if isrc_hit || matches_words(&hay, &text) {
                    out.tracks.extend(provider_track(plugin_id, n, false));
                    if prefix == "src" {
                        out.tracks.extend(provider_track(plugin_id, n, true));
                    }
                }
            }
        }
        if prefix != "src" {
            if want(ProviderSearchType::Album) {
                for (k, a) in data::sample_albums().iter().enumerate() {
                    if matches_words(&format!("{} {}", a.title, a.artist_display), &text) {
                        out.albums.extend(provider_album(plugin_id, k, false));
                    }
                }
            }
            if want(ProviderSearchType::Artist) {
                for (k, a) in data::sample_artists().iter().enumerate() {
                    let n = normalise(&a.name);
                    if matches_words(&a.name, &text)
                        || (!n.is_empty() && normalise(&text).contains(&n))
                    {
                        out.artists.extend(provider_artist(plugin_id, k, false));
                    }
                }
            }
            if want(ProviderSearchType::Playlist)
                && prefix == "dz"
                && matches_words("Chill Picks Deezer Editors soft synths slow soul", &text)
            {
                out.playlists.push(sample_remote_playlist(false));
            }
        }
        fn page<T>(v: &mut Vec<T>, offset: usize, limit: usize) {
            let kept: Vec<T> = v.drain(..).skip(offset).take(limit).collect();
            *v = kept;
        }
        page(&mut out.tracks, offset, limit);
        page(&mut out.albums, offset, limit);
        page(&mut out.artists, offset, limit);
        page(&mut out.playlists, offset, limit);
        Ok(out)
    }

    async fn get_track(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderTrack>> {
        self.check(plugin_id, PluginFunction::GetTrack)?;
        let Some(prefix) = provider_prefix(plugin_id) else {
            return Ok(None);
        };
        Ok(parse_ref(id, prefix, "t").and_then(|(n, live)| provider_track(plugin_id, n, live)))
    }

    async fn get_album(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderAlbum>> {
        self.check(plugin_id, PluginFunction::GetAlbum)?;
        let Some(prefix) = provider_prefix(plugin_id) else {
            return Ok(None);
        };
        Ok(parse_ref(id, prefix, "al").and_then(|(k, _)| provider_album(plugin_id, k, true)))
    }

    async fn get_artist(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderArtist>> {
        self.check(plugin_id, PluginFunction::GetArtist)?;
        let Some(prefix) = provider_prefix(plugin_id) else {
            return Ok(None);
        };
        Ok(parse_ref(id, prefix, "ar").and_then(|(k, _)| provider_artist(plugin_id, k, true)))
    }

    async fn get_playlist(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderPlaylist>> {
        self.check(plugin_id, PluginFunction::GetPlaylist)?;
        Ok(if id == "dz-pl1" {
            Some(sample_remote_playlist(true))
        } else {
            None
        })
    }

    async fn related(&self, plugin_id: &str, query: &RelatedQuery) -> Result<RelatedResults> {
        self.check(plugin_id, PluginFunction::Related)?;
        let Some(prefix) = provider_prefix(plugin_id) else {
            return Ok(RelatedResults::default());
        };
        let tracks = data::sample_tracks();
        let artists = data::sample_artists();
        let limit = query.limit.unwrap_or(10) as usize;
        let (seed_track, seed_artist) = match query.seed_type {
            RelatedSeedType::Track => {
                let n = parse_ref(&query.id, prefix, "t").map(|x| x.0).or_else(|| {
                    let title = query.title.as_deref().map(normalise)?;
                    tracks.iter().position(|t| normalise(&t.title) == title)
                });
                (
                    n,
                    n.and_then(|n| tracks.get(n))
                        .map(|t| artist_index(&t.artists[0].artist_id)),
                )
            }
            RelatedSeedType::Artist => (
                None,
                parse_ref(&query.id, prefix, "ar").map(|x| x.0).or_else(|| {
                    let name = query
                        .artist
                        .as_deref()
                        .or(query.title.as_deref())
                        .map(normalise)?;
                    artists.iter().position(|a| normalise(&a.name) == name)
                }),
            ),
            RelatedSeedType::Album => {
                let k = parse_ref(&query.id, prefix, "al").map(|x| x.0);
                (
                    None,
                    k.and_then(|k| {
                        data::sample_albums()
                            .get(k)
                            .map(|a| artist_index(&a.artists[0].artist_id))
                    }),
                )
            }
        };
        let Some(seed_artist) = seed_artist else {
            return Ok(RelatedResults::default());
        };
        let start = seed_track.unwrap_or(seed_artist * 4);
        let out_tracks: Vec<ProviderTrack> = (1..tracks.len())
            .map(|d| (start + d) % tracks.len())
            .filter(|n| Some(*n) != seed_track)
            .take(limit)
            .filter_map(|n| provider_track(plugin_id, n, false))
            .collect();
        let out_artists: Vec<ProviderArtistRef> = if prefix == "src" {
            vec![]
        } else {
            artists
                .iter()
                .enumerate()
                .filter(|(k, _)| *k != seed_artist)
                .map(|(_, a)| artist_ref(prefix, a, false))
                .collect()
        };
        Ok(RelatedResults {
            tracks: out_tracks,
            artists: out_artists,
        })
    }

    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>> {
        self.check(plugin_id, PluginFunction::ResolveStream)?;
        let Some(prefix) = provider_prefix(plugin_id) else {
            return Ok(None);
        };
        let upload = self
            .uploads_of(plugin_id)
            .iter()
            .any(|t| t.id == request.id);
        if !upload
            && parse_ref(&request.id, prefix, "t").is_none_or(|(n, _)| n >= data::TRACKS.len())
        {
            return Ok(None);
        }
        let (format, bitrate, rate) = match request.quality {
            StreamQuality::Low => (StreamFormat::M4a, 96, 44_100),
            StreamQuality::Normal => (StreamFormat::M4a, 160, 44_100),
            StreamQuality::High => (StreamFormat::M4a, 256, 44_100),
            StreamQuality::Lossless => (StreamFormat::Flac, 1411, 44_100),
        };
        let q = serde_json::to_value(request.quality)
            .ok()
            .and_then(|v| v.as_str().map(str::to_string))
            .unwrap_or_default();
        let ext = if format == StreamFormat::Flac {
            "flac"
        } else {
            "m4a"
        };
        Ok(Some(ProviderStream {
            url: format!(
                "https://stream.example.com/audio/{}.{ext}?q={q}&sig={:x}",
                request.id,
                now_ms()
            ),
            format,
            bitrate_kbps: Some(bitrate),
            sample_rate_hz: Some(rate),
            expires_at: Some(now_ms() + 3_600_000),
            headers: BTreeMap::from([(
                "Referer".to_string(),
                "https://stream.example.com/".to_string(),
            )]),
            loudness_lufs: Some(-9.0),
        }))
    }

    async fn get_lyrics(
        &self,
        plugin_id: &str,
        query: &LyricsQuery,
    ) -> Result<Option<ProviderLyrics>> {
        self.check(plugin_id, PluginFunction::GetLyrics)?;
        let lrc_plain: String = data::NEON_TIDES_LRC
            .lines()
            .filter_map(|l| l.rsplit(']').next())
            .filter(|l| !l.is_empty() && !l.contains(':'))
            .collect::<Vec<_>>()
            .join("\n");
        Ok(match normalise(&query.title).as_str() {
            "neon tides" => Some(ProviderLyrics {
                synced: Some(data::NEON_TIDES_LRC.into()),
                plain: Some(lrc_plain),
                instrumental: Some(false),
                language: Some("en".into()),
            }),
            "afterglow avenue" => Some(ProviderLyrics {
                synced: None,
                plain: Some(data::AFTERGLOW_PLAIN.into()),
                instrumental: Some(false),
                language: Some("en".into()),
            }),
            "paper satellites" => Some(ProviderLyrics {
                synced: None,
                plain: None,
                instrumental: Some(true),
                language: None,
            }),
            _ => None,
        })
    }

    async fn new_releases(
        &self,
        plugin_id: &str,
        query: &NewReleasesQuery,
    ) -> Result<Vec<ProviderAlbum>> {
        self.check(plugin_id, PluginFunction::NewReleases)?;
        let names: HashSet<String> = query.artists.iter().map(|a| normalise(&a.name)).collect();
        let mut v: Vec<ProviderAlbum> = data::sample_albums()
            .iter()
            .enumerate()
            .filter(|(_, a)| a.release_date.as_deref().unwrap_or("") >= query.since.as_str())
            .filter(|(_, a)| {
                names.is_empty()
                    || a.artists
                        .iter()
                        .any(|c| names.contains(&normalise(&c.name)))
            })
            .filter_map(|(k, _)| provider_album(plugin_id, k, false))
            .collect();
        v.sort_by(|a, b| b.release_date.cmp(&a.release_date));
        v.truncate(query.limit.unwrap_or(50) as usize);
        Ok(v)
    }

    async fn import_playlist(&self, plugin_id: &str, url: &str) -> Result<ImportedPlaylist> {
        self.check(plugin_id, PluginFunction::ImportPlaylist)?;
        if !(url.contains("open.spotify.com/") || url.starts_with("spotify:")) {
            return Err(SereneError::plugin(
                plugin_id,
                PluginErrorCode::NotFound,
                "not a Spotify playlist link",
            ));
        }
        Ok(sample_imported_playlist(url))
    }

    fn recent_logs(&self, plugin_id: &str, limit: usize) -> Vec<PluginLogLine> {
        let st = self.lock();
        let logs = st.logs.get(plugin_id).cloned().unwrap_or_default();
        let skip = logs.len().saturating_sub(limit);
        logs.into_iter().skip(skip).collect()
    }
}

// ---------------------------------------------------------------------------
// FakeSourceManager
// ---------------------------------------------------------------------------

/// Health status from summed numbers: under 3 calls Unknown; success under
/// 50 % Down; under 90 % or average over 3 s Slow; otherwise Working.
pub fn health_status(h: &SourceHealth) -> HealthStatus {
    if h.calls < 3 {
        HealthStatus::Unknown
    } else if h.success_rate < 0.5 {
        HealthStatus::Down
    } else if h.success_rate < 0.9 || h.avg_ms > 3000 {
        HealthStatus::Slow
    } else {
        HealthStatus::Working
    }
}

fn status_rank(s: HealthStatus) -> u8 {
    match s {
        HealthStatus::Working => 0,
        HealthStatus::Unknown => 1,
        HealthStatus::Slow => 2,
        HealthStatus::Down => 3,
    }
}

/// Placeholder returned for secret settings.
pub const SECRET_PLACEHOLDER: &str = "••••";

struct SmState {
    /// "Remote" repo.json files by URL.
    repo_indexes: BTreeMap<String, RepoIndex>,
    /// "Downloadable" manifests by plugin id.
    manifests: BTreeMap<PluginId, PluginManifest>,
    available: Vec<AvailablePlugin>,
    tampered: HashSet<PluginId>,
}

/// Repos, installs, settings, source order and health on top of a
/// [`PluginStore`], a [`PluginRuntime`] and [`Secrets`]. No network: repo
/// indexes come from an in-memory map ([`FakeSourceManager::publish_repo`]),
/// seeded with [`data::sample_repo_index`] at [`data::SAMPLE_REPO_URL`].
/// Hashes are not checked, except that [`FakeSourceManager::set_tampered`]
/// makes an install fail with `HashMismatch`.
pub struct FakeSourceManager {
    store: Arc<dyn PluginStore>,
    runtime: Arc<dyn PluginRuntime>,
    secrets: Arc<dyn Secrets>,
    st: Mutex<SmState>,
}

impl FakeSourceManager {
    /// A manager knowing the sample repo and sample manifests.
    pub fn new(
        store: Arc<dyn PluginStore>,
        runtime: Arc<dyn PluginRuntime>,
        secrets: Arc<dyn Secrets>,
    ) -> Self {
        FakeSourceManager {
            store,
            runtime,
            secrets,
            st: Mutex::new(SmState {
                repo_indexes: BTreeMap::from([(
                    data::SAMPLE_REPO_URL.to_string(),
                    data::sample_repo_index(),
                )]),
                manifests: data::sample_manifests()
                    .into_iter()
                    .map(|m| (m.id.clone(), m))
                    .collect(),
                available: Vec::new(),
                tampered: HashSet::new(),
            }),
        }
    }

    fn lock(&self) -> MutexGuard<'_, SmState> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Serve `index` at `url` (what `add_repo`/`refresh_repos` "fetch").
    pub fn publish_repo(&self, url: &str, index: RepoIndex) {
        self.lock().repo_indexes.insert(url.into(), index);
    }

    /// Make `manifest` the downloadable manifest for its plugin id.
    pub fn publish_manifest(&self, manifest: PluginManifest) {
        self.lock().manifests.insert(manifest.id.clone(), manifest);
    }

    /// Make the next installs of `plugin_id` fail the hash check.
    pub fn set_tampered(&self, plugin_id: &str, tampered: bool) {
        let mut st = self.lock();
        if tampered {
            st.tampered.insert(plugin_id.into());
        } else {
            st.tampered.remove(plugin_id);
        }
    }

    async fn installed_plugin(&self, plugin_id: &str) -> Result<InstalledPlugin> {
        self.store
            .plugin(plugin_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("plugin {plugin_id}")))
    }

    /// Current setting values with secrets decrypted (skipped when locked) and
    /// manifest defaults filled in.
    async fn runtime_settings(
        &self,
        manifest: &PluginManifest,
    ) -> Result<BTreeMap<String, SettingValue>> {
        let stored = self.store.plugin_settings(&manifest.id).await?;
        let mut out = BTreeMap::new();
        for s in &manifest.settings {
            if let Some(d) = &s.default {
                out.insert(s.key.clone(), d.clone());
            }
        }
        for (k, (v, secret)) in stored {
            if secret {
                let Ok(blob) = serde_json::from_value::<EncryptedBlob>(v) else {
                    continue;
                };
                if let Ok(plain) = self.secrets.decrypt(&blob) {
                    out.insert(k, SettingValue::Text(plain));
                }
            } else if let Ok(sv) = serde_json::from_value::<SettingValue>(v) {
                out.insert(k, sv);
            }
        }
        Ok(out)
    }

    async fn bundle(&self, manifest: PluginManifest) -> Result<PluginBundle> {
        let settings = self.runtime_settings(&manifest).await?;
        Ok(PluginBundle {
            code: format!(
                "// fake bundle for {}\nexport function search() {{}}\n",
                manifest.id
            ),
            manifest,
            modules: BTreeMap::new(),
            settings,
        })
    }

    async fn timed<T>(
        &self,
        plugin_id: &str,
        function: PluginFunction,
        fut: impl std::future::Future<Output = Result<T>>,
    ) -> Result<T> {
        let started = std::time::Instant::now();
        let res = fut.await;
        let err = res.as_ref().err();
        let outcome = CallOutcome {
            plugin_id: plugin_id.into(),
            function,
            ok: res.is_ok(),
            timed_out: matches!(
                err,
                Some(SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                })
            ),
            duration_ms: started.elapsed().as_millis() as u32,
            error: err.map(|e| e.to_string()),
            at: now_ms(),
        };
        self.store.record_health(&outcome).await?;
        res
    }
}

#[async_trait]
impl SourceManager for FakeSourceManager {
    async fn add_repo(&self, url: &str) -> Result<RepoInfo> {
        if !url.starts_with("https://") {
            return Err(SereneError::InvalidInput(
                "repo links must start with https://".into(),
            ));
        }
        let index = self.lock().repo_indexes.get(url).cloned();
        let index = index.ok_or_else(|| SereneError::Network(format!("could not fetch {url}")))?;
        if index.schema_version != 1 || index.name.trim().is_empty() {
            return Err(SereneError::InvalidInput(format!(
                "{url} is not a valid repo.json"
            )));
        }
        self.store.add_repo(url, Some(&index.name)).await
    }

    async fn remove_repo(&self, url: &str) -> Result<()> {
        self.store.remove_repo(url).await
    }

    async fn list_repos(&self) -> Result<Vec<RepoInfo>> {
        self.store.repos().await
    }

    async fn refresh_repos(&self) -> Result<Vec<AvailablePlugin>> {
        let installed: HashMap<String, InstalledPlugin> = self
            .store
            .plugins()
            .await?
            .into_iter()
            .map(|p| (p.manifest.id.clone(), p))
            .collect();
        let mut out = Vec::new();
        for repo in self.store.repos().await?.into_iter().filter(|r| r.enabled) {
            let index = self.lock().repo_indexes.get(&repo.url).cloned();
            let Some(index) = index else { continue };
            for entry in index.plugins {
                let iv = installed.get(&entry.id).map(|p| p.manifest.version.clone());
                let update = iv
                    .as_deref()
                    .is_some_and(|v| semver_cmp(&entry.version, v).is_gt());
                out.push(AvailablePlugin {
                    repo_url: repo.url.clone(),
                    entry,
                    installed_version: iv,
                    update_available: update,
                });
            }
        }
        self.lock().available = out.clone();
        Ok(out)
    }

    async fn available_plugins(&self) -> Result<Vec<AvailablePlugin>> {
        Ok(self.lock().available.clone())
    }

    async fn install(&self, repo_url: &str, plugin_id: &str) -> Result<InstalledPlugin> {
        let (index, manifest, tampered) = {
            let st = self.lock();
            (
                st.repo_indexes.get(repo_url).cloned(),
                st.manifests.get(plugin_id).cloned(),
                st.tampered.contains(plugin_id),
            )
        };
        let index =
            index.ok_or_else(|| SereneError::Network(format!("could not fetch {repo_url}")))?;
        let entry = index
            .plugins
            .iter()
            .find(|e| e.id == plugin_id)
            .cloned()
            .ok_or_else(|| SereneError::NotFound(format!("{plugin_id} is not in {repo_url}")))?;
        if tampered {
            return Err(SereneError::HashMismatch(format!("{plugin_id}/plugin.js")));
        }
        let mut manifest =
            manifest.ok_or_else(|| SereneError::NotFound(format!("no files for {plugin_id}")))?;
        manifest.version = entry.version.clone();
        let previous = self.store.plugin(plugin_id).await?;
        let now = now_ms();
        let plugin = InstalledPlugin {
            manifest: manifest.clone(),
            repo_url: Some(repo_url.into()),
            enabled: previous.as_ref().is_none_or(|p| p.enabled),
            source_rank: previous.as_ref().and_then(|p| p.source_rank),
            installed_at: previous.as_ref().map(|p| p.installed_at).unwrap_or(now),
            updated_at: now,
        };
        self.store.save_plugin(&plugin, &entry.files).await?;
        if plugin.enabled {
            let bundle = self.bundle(manifest).await?;
            self.runtime.load(bundle).await?;
        }
        Ok(plugin)
    }

    async fn install_from_dir(&self, dir: &str) -> Result<InstalledPlugin> {
        let base = std::path::Path::new(dir);
        let text = tokio::fs::read_to_string(base.join("manifest.json")).await?;
        let manifest: PluginManifest = serde_json::from_str(&text)?;
        let code = tokio::fs::read_to_string(base.join(manifest.entry_file()))
            .await
            .unwrap_or_default();
        let fake_hash = |s: &str| format!("{:016x}", super::util::fnv1a(s.as_bytes())).repeat(4);
        let files = vec![
            RepoFile {
                path: "manifest.json".into(),
                sha256: fake_hash(&text),
                size: text.len() as u64,
            },
            RepoFile {
                path: manifest.entry_file().into(),
                sha256: fake_hash(&code),
                size: code.len() as u64,
            },
        ];
        let now = now_ms();
        let plugin = InstalledPlugin {
            manifest: manifest.clone(),
            repo_url: None,
            enabled: true,
            source_rank: None,
            installed_at: now,
            updated_at: now,
        };
        self.store.save_plugin(&plugin, &files).await?;
        self.lock()
            .manifests
            .insert(manifest.id.clone(), manifest.clone());
        let mut bundle = self.bundle(manifest).await?;
        bundle.code = code;
        self.runtime.load(bundle).await?;
        Ok(plugin)
    }

    async fn update(&self, plugin_id: &str) -> Result<InstalledPlugin> {
        let current = self.installed_plugin(plugin_id).await?;
        let Some(repo) = current.repo_url.clone() else {
            return Ok(current);
        };
        let index = self.lock().repo_indexes.get(&repo).cloned();
        let newer = index
            .and_then(|i| i.plugins.into_iter().find(|e| e.id == plugin_id))
            .is_some_and(|e| semver_cmp(&e.version, &current.manifest.version).is_gt());
        if newer {
            self.install(&repo, plugin_id).await
        } else {
            Ok(current)
        }
    }

    async fn update_all(&self) -> Result<Vec<InstalledPlugin>> {
        let mut out = Vec::new();
        for p in self.store.plugins().await? {
            let before = p.manifest.version.clone();
            let after = self.update(&p.manifest.id).await?;
            if after.manifest.version != before {
                out.push(after);
            }
        }
        Ok(out)
    }

    async fn uninstall(&self, plugin_id: &str) -> Result<()> {
        self.runtime.unload(plugin_id).await?;
        self.store.remove_plugin(plugin_id).await
    }

    async fn set_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()> {
        let p = self.installed_plugin(plugin_id).await?;
        self.store.set_plugin_enabled(plugin_id, enabled).await?;
        if enabled {
            let b = self.bundle(p.manifest).await?;
            self.runtime.load(b).await?;
        } else {
            self.runtime.unload(plugin_id).await?;
        }
        Ok(())
    }

    async fn installed(&self) -> Result<Vec<InstalledPlugin>> {
        self.store.plugins().await
    }

    async fn load_all(&self) -> Result<Vec<(PluginId, String)>> {
        let mut failed = Vec::new();
        for p in self
            .store
            .plugins()
            .await?
            .into_iter()
            .filter(|p| p.enabled)
        {
            let id = p.manifest.id.clone();
            let res = match self.bundle(p.manifest).await {
                Ok(b) => self.runtime.load(b).await,
                Err(e) => Err(e),
            };
            if let Err(e) = res {
                failed.push((id, e.to_string()));
            }
        }
        Ok(failed)
    }

    async fn settings(&self, plugin_id: &str) -> Result<BTreeMap<String, SettingValue>> {
        let p = self.installed_plugin(plugin_id).await?;
        let stored = self.store.plugin_settings(plugin_id).await?;
        let mut out = BTreeMap::new();
        for s in &p.manifest.settings {
            if let Some(d) = &s.default {
                out.insert(s.key.clone(), d.clone());
            }
        }
        for (k, (v, secret)) in stored {
            if secret {
                out.insert(k, SettingValue::Text(SECRET_PLACEHOLDER.into()));
            } else if let Ok(sv) = serde_json::from_value::<SettingValue>(v) {
                out.insert(k, sv);
            }
        }
        Ok(out)
    }

    async fn set_setting(&self, plugin_id: &str, key: &str, value: SettingValue) -> Result<()> {
        let p = self.installed_plugin(plugin_id).await?;
        let def = p
            .manifest
            .settings
            .iter()
            .find(|s| s.key == key)
            .ok_or_else(|| {
                SereneError::InvalidInput(format!("{plugin_id} has no setting {key}"))
            })?;
        let type_ok = match def.setting_type {
            SettingType::Boolean => matches!(value, SettingValue::Bool(_)),
            SettingType::Number => matches!(value, SettingValue::Number(_)),
            SettingType::String | SettingType::Secret => matches!(value, SettingValue::Text(_)),
            SettingType::Select => def
                .options
                .as_ref()
                .is_some_and(|o| o.iter().any(|o| o.value == value)),
        };
        if !type_ok {
            return Err(SereneError::InvalidInput(format!("bad value for {key}")));
        }
        if def.setting_type == SettingType::Secret {
            let SettingValue::Text(plain) = &value else {
                unreachable!()
            };
            let blob = self.secrets.encrypt(plain)?;
            self.store
                .set_plugin_setting(plugin_id, key, &serde_json::to_value(blob)?, true)
                .await?;
        } else {
            self.store
                .set_plugin_setting(plugin_id, key, &serde_json::to_value(&value)?, false)
                .await?;
        }
        let settings = self.runtime_settings(&p.manifest).await?;
        match self.runtime.update_settings(plugin_id, settings).await {
            Ok(()) | Err(SereneError::NotFound(_)) => Ok(()),
            Err(e) => Err(e),
        }
    }

    async fn source_order(&self) -> Result<Vec<PluginId>> {
        let health: HashMap<String, HealthStatus> = self
            .health()
            .await?
            .into_iter()
            .map(|h| (h.plugin_id.clone(), h.status))
            .collect();
        let mut v: Vec<InstalledPlugin> = self
            .store
            .plugins()
            .await?
            .into_iter()
            .filter(|p| p.enabled && p.manifest.is_kind(PluginKind::Source))
            .collect();
        v.sort_by_key(|p| {
            (
                p.source_rank.is_none(),
                p.source_rank.unwrap_or(0),
                status_rank(
                    health
                        .get(&p.manifest.id)
                        .copied()
                        .unwrap_or(HealthStatus::Unknown),
                ),
                p.manifest.id.clone(),
            )
        });
        Ok(v.into_iter().map(|p| p.manifest.id).collect())
    }

    async fn set_source_order(&self, order: Vec<PluginId>) -> Result<()> {
        let installed = self.store.plugins().await?;
        for id in &order {
            if !installed.iter().any(|p| &p.manifest.id == id) {
                return Err(SereneError::NotFound(format!("plugin {id}")));
            }
        }
        for p in installed
            .iter()
            .filter(|p| p.manifest.is_kind(PluginKind::Source))
        {
            let rank = order
                .iter()
                .position(|id| id == &p.manifest.id)
                .map(|i| i as i32);
            self.store.set_source_rank(&p.manifest.id, rank).await?;
        }
        Ok(())
    }

    async fn plugins_providing(&self, function: PluginFunction) -> Result<Vec<PluginId>> {
        let loaded: HashSet<String> = self.runtime.loaded().into_iter().map(|m| m.id).collect();
        let installed = self.store.plugins().await?;
        let ok = |p: &InstalledPlugin| {
            p.enabled && p.manifest.provides(function) && loaded.contains(&p.manifest.id)
        };
        let mut out: Vec<PluginId> = Vec::new();
        for id in self.source_order().await? {
            if installed.iter().any(|p| p.manifest.id == id && ok(p)) {
                out.push(id);
            }
        }
        let mut others: Vec<&InstalledPlugin> = installed
            .iter()
            .filter(|p| ok(p) && !p.manifest.is_kind(PluginKind::Source))
            .collect();
        others.sort_by_key(|p| {
            (
                DEFAULT_PROVIDER_ORDER
                    .iter()
                    .position(|d| *d == p.manifest.id)
                    .unwrap_or(usize::MAX),
                p.manifest.id.clone(),
            )
        });
        out.extend(others.into_iter().map(|p| p.manifest.id.clone()));
        Ok(out)
    }

    async fn health(&self) -> Result<Vec<SourceHealth>> {
        let mut by_id: BTreeMap<String, SourceHealth> = self
            .store
            .health(7)
            .await?
            .into_iter()
            .map(|h| (h.plugin_id.clone(), h))
            .collect();
        for p in self.store.plugins().await? {
            by_id.entry(p.manifest.id.clone()).or_insert(SourceHealth {
                plugin_id: p.manifest.id,
                status: HealthStatus::Unknown,
                calls: 0,
                failures: 0,
                timeouts: 0,
                success_rate: 0.0,
                avg_ms: 0,
                last_error: None,
                last_ok_at: None,
            });
        }
        Ok(by_id
            .into_values()
            .map(|mut h| {
                h.status = health_status(&h);
                h
            })
            .collect())
    }

    async fn record_call(&self, outcome: CallOutcome) -> Result<()> {
        self.store.record_health(&outcome).await
    }

    async fn search_all(
        &self,
        query: &ProviderSearchQuery,
        only: Option<Vec<PluginId>>,
    ) -> Result<Vec<(PluginId, Result<ProviderSearchResults>)>> {
        let mut ids = self.plugins_providing(PluginFunction::Search).await?;
        if let Some(only) = only {
            ids.retain(|id| only.contains(id));
        }
        let futs = ids.into_iter().map(|id| async move {
            let res = self
                .timed(&id, PluginFunction::Search, self.runtime.search(&id, query))
                .await;
            (id, res)
        });
        Ok(futures::future::join_all(futs).await)
    }

    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>> {
        self.timed(
            plugin_id,
            PluginFunction::ResolveStream,
            self.runtime.resolve_stream(plugin_id, request),
        )
        .await
    }

    fn runtime(&self) -> Arc<dyn PluginRuntime> {
        self.runtime.clone()
    }
}

/// Parse a JSON value as [`SettingValue`] (helper for tests).
pub fn setting_value(v: Value) -> Option<SettingValue> {
    serde_json::from_value(v).ok()
}
