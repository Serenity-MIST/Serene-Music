//! Album track lists: partial stored lists get filled, editions disagree,
//! long lists arrive whole, and a real single stays a single. Providers are
//! scripted over the fake runtime; no network.

use async_trait::async_trait;
use serene_catalog::CatalogService;
use serene_types::fakes::{FakeBundle, data};
use serene_types::traits::{Catalog, LibraryStore, PluginRuntime, SourceManager};
use serene_types::*;
use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, Mutex};

const DZ: &str = data::PLUGIN_DEEZER;
const IT: &str = data::PLUGIN_MUSICBRAINZ;

/// Runtime that answers `get_album` from a script and passes the rest on.
struct ScriptRt {
    inner: Arc<dyn PluginRuntime>,
    albums: Mutex<HashMap<(String, String), ProviderAlbum>>,
    /// What a plugin says about an artist, and how often it was asked.
    artists: Mutex<HashMap<(String, String), ProviderArtist>>,
    artist_calls: std::sync::atomic::AtomicUsize,
    /// What a plugin answers to an album search.
    found: Mutex<HashMap<String, Vec<ProviderAlbum>>>,
    /// How many times `get_album` was asked.
    album_calls: std::sync::atomic::AtomicUsize,
    /// How many album searches were asked.
    album_searches: std::sync::atomic::AtomicUsize,
    /// Calls running now and the most that ever ran at once.
    in_flight: std::sync::atomic::AtomicUsize,
    max_in_flight: std::sync::atomic::AtomicUsize,
    /// Milliseconds each scripted call takes.
    delay_ms: std::sync::atomic::AtomicU64,
    /// Plugins that take this many milliseconds more.
    slow: Mutex<HashMap<String, u64>>,
    /// Plugins whose calls time out.
    timing_out: Mutex<std::collections::HashSet<String>>,
}

impl ScriptRt {
    async fn busy(&self, p: &str) -> Result<()> {
        use std::sync::atomic::Ordering::SeqCst;
        let now = self.in_flight.fetch_add(1, SeqCst) + 1;
        self.max_in_flight.fetch_max(now, SeqCst);
        let more = self.slow.lock().unwrap().get(p).copied().unwrap_or(0);
        let ms = self.delay_ms.load(SeqCst) + more;
        if ms > 0 {
            tokio::time::sleep(std::time::Duration::from_millis(ms)).await;
        } else {
            tokio::task::yield_now().await;
        }
        self.in_flight.fetch_sub(1, SeqCst);
        if self.timing_out.lock().unwrap().contains(p) {
            return Err(SereneError::plugin(
                p,
                PluginErrorCode::Timeout,
                "timed out",
            ));
        }
        Ok(())
    }
}

#[async_trait]
impl PluginRuntime for ScriptRt {
    async fn load(&self, b: PluginBundle) -> Result<()> {
        self.inner.load(b).await
    }
    async fn unload(&self, p: &str) -> Result<()> {
        self.inner.unload(p).await
    }
    fn loaded(&self) -> Vec<PluginManifest> {
        self.inner.loaded()
    }
    async fn update_settings(&self, p: &str, s: BTreeMap<String, SettingValue>) -> Result<()> {
        self.inner.update_settings(p, s).await
    }
    async fn search(&self, p: &str, q: &ProviderSearchQuery) -> Result<ProviderSearchResults> {
        if q.types.contains(&ProviderSearchType::Album) {
            self.album_searches
                .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            self.busy(p).await?;
        }
        if let Some(a) = self.found.lock().unwrap().get(p).cloned() {
            return Ok(ProviderSearchResults {
                albums: a,
                ..Default::default()
            });
        }
        let asked = q.text.as_deref().unwrap_or_default().to_lowercase();
        let known: Vec<ProviderArtist> = self
            .artists
            .lock()
            .unwrap()
            .iter()
            .filter(|((plugin, _), a)| plugin == p && a.name.to_lowercase().contains(&asked))
            .map(|(_, a)| a.clone())
            .collect();
        if q.types == [ProviderSearchType::Artist] && !known.is_empty() {
            return Ok(ProviderSearchResults {
                artists: known,
                ..Default::default()
            });
        }
        self.inner.search(p, q).await
    }
    async fn get_track(&self, p: &str, id: &str) -> Result<Option<ProviderTrack>> {
        self.inner.get_track(p, id).await
    }
    async fn get_album(&self, p: &str, id: &str) -> Result<Option<ProviderAlbum>> {
        self.album_calls
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        self.busy(p).await?;
        let hit = self
            .albums
            .lock()
            .unwrap()
            .get(&(p.into(), id.into()))
            .cloned();
        match hit {
            Some(a) => Ok(Some(a)),
            None => self.inner.get_album(p, id).await,
        }
    }
    async fn get_artist(&self, p: &str, id: &str) -> Result<Option<ProviderArtist>> {
        let hit = self
            .artists
            .lock()
            .unwrap()
            .get(&(p.into(), id.into()))
            .cloned();
        if hit.is_some() {
            self.artist_calls
                .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            self.busy(p).await?;
            return Ok(hit);
        }
        self.inner.get_artist(p, id).await
    }
    async fn get_playlist(&self, p: &str, id: &str) -> Result<Option<ProviderPlaylist>> {
        self.inner.get_playlist(p, id).await
    }
    async fn related(&self, p: &str, q: &RelatedQuery) -> Result<RelatedResults> {
        self.inner.related(p, q).await
    }
    async fn resolve_stream(&self, p: &str, r: &StreamRequest) -> Result<Option<ProviderStream>> {
        self.inner.resolve_stream(p, r).await
    }
    async fn get_lyrics(&self, p: &str, q: &LyricsQuery) -> Result<Option<ProviderLyrics>> {
        self.inner.get_lyrics(p, q).await
    }
    async fn new_releases(&self, p: &str, q: &NewReleasesQuery) -> Result<Vec<ProviderAlbum>> {
        self.inner.new_releases(p, q).await
    }
    async fn import_playlist(&self, p: &str, url: &str) -> Result<ImportedPlaylist> {
        self.inner.import_playlist(p, url).await
    }
    fn recent_logs(&self, p: &str, limit: usize) -> Vec<PluginLogLine> {
        self.inner.recent_logs(p, limit)
    }
}

struct Scripted {
    inner: Arc<dyn SourceManager>,
    rt: Arc<ScriptRt>,
}

#[async_trait]
impl SourceManager for Scripted {
    async fn add_repo(&self, url: &str) -> Result<RepoInfo> {
        self.inner.add_repo(url).await
    }
    async fn remove_repo(&self, url: &str) -> Result<()> {
        self.inner.remove_repo(url).await
    }
    async fn list_repos(&self) -> Result<Vec<RepoInfo>> {
        self.inner.list_repos().await
    }
    async fn refresh_repos(&self) -> Result<Vec<AvailablePlugin>> {
        self.inner.refresh_repos().await
    }
    async fn available_plugins(&self) -> Result<Vec<AvailablePlugin>> {
        self.inner.available_plugins().await
    }
    async fn install(&self, repo_url: &str, plugin_id: &str) -> Result<InstalledPlugin> {
        self.inner.install(repo_url, plugin_id).await
    }
    async fn install_from_dir(&self, dir: &str) -> Result<InstalledPlugin> {
        self.inner.install_from_dir(dir).await
    }
    async fn update(&self, plugin_id: &str) -> Result<InstalledPlugin> {
        self.inner.update(plugin_id).await
    }
    async fn update_all(&self) -> Result<Vec<InstalledPlugin>> {
        self.inner.update_all().await
    }
    async fn uninstall(&self, plugin_id: &str) -> Result<()> {
        self.inner.uninstall(plugin_id).await
    }
    async fn set_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()> {
        self.inner.set_enabled(plugin_id, enabled).await
    }
    async fn installed(&self) -> Result<Vec<InstalledPlugin>> {
        self.inner.installed().await
    }
    async fn load_all(&self) -> Result<Vec<(PluginId, String)>> {
        self.inner.load_all().await
    }
    async fn settings(&self, plugin_id: &str) -> Result<BTreeMap<String, SettingValue>> {
        self.inner.settings(plugin_id).await
    }
    async fn set_setting(&self, plugin_id: &str, key: &str, value: SettingValue) -> Result<()> {
        self.inner.set_setting(plugin_id, key, value).await
    }
    async fn source_order(&self) -> Result<Vec<PluginId>> {
        self.inner.source_order().await
    }
    async fn set_source_order(&self, order: Vec<PluginId>) -> Result<()> {
        self.inner.set_source_order(order).await
    }
    async fn plugins_providing(&self, function: PluginFunction) -> Result<Vec<PluginId>> {
        self.inner.plugins_providing(function).await
    }
    async fn health(&self) -> Result<Vec<SourceHealth>> {
        self.inner.health().await
    }
    async fn record_call(&self, outcome: CallOutcome) -> Result<()> {
        self.inner.record_call(outcome).await
    }
    async fn search_all(
        &self,
        query: &ProviderSearchQuery,
        only: Option<Vec<PluginId>>,
    ) -> Result<Vec<(PluginId, Result<ProviderSearchResults>)>> {
        self.inner.search_all(query, only).await
    }
    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>> {
        self.inner.resolve_stream(plugin_id, request).await
    }
    fn runtime(&self) -> Arc<dyn PluginRuntime> {
        self.rt.clone()
    }
}

fn setup() -> (CatalogService, FakeBundle, Arc<ScriptRt>) {
    let b = FakeBundle::empty();
    let rt = Arc::new(ScriptRt {
        inner: b.sources.runtime(),
        albums: Mutex::new(HashMap::new()),
        artists: Mutex::new(HashMap::new()),
        artist_calls: std::sync::atomic::AtomicUsize::new(0),
        found: Mutex::new(HashMap::new()),
        album_calls: std::sync::atomic::AtomicUsize::new(0),
        album_searches: std::sync::atomic::AtomicUsize::new(0),
        in_flight: std::sync::atomic::AtomicUsize::new(0),
        max_in_flight: std::sync::atomic::AtomicUsize::new(0),
        delay_ms: std::sync::atomic::AtomicU64::new(0),
        slow: Mutex::new(Default::default()),
        timing_out: Mutex::new(Default::default()),
    });
    let sources = Arc::new(Scripted {
        inner: b.sources.clone(),
        rt: rt.clone(),
    });
    (CatalogService::new(b.store.clone(), sources), b, rt)
}

fn artist() -> ProviderArtistRef {
    ProviderArtistRef {
        id: Some("ar-km".into()),
        name: "Kelvin Momo".into(),
        mbid: None,
    }
}

const NAMES: [&str; 12] = [
    "Izono",
    "Sukakude",
    "Emaphupeni",
    "Phumelela",
    "Amukelani",
    "Ukuthula",
    "Impilo",
    "Ubuhle",
    "Intando",
    "Ingoma",
    "Umoya",
    "Ukuphela",
];

fn cover() -> Vec<Artwork> {
    vec![Artwork {
        url: "https://img.example/amukelani.jpg".into(),
        width: Some(500),
        height: Some(500),
    }]
}

fn song(plugin: &str, n: usize) -> ProviderTrack {
    ProviderTrack {
        id: format!("{plugin}-t{n}"),
        title: NAMES[n].into(),
        artists: vec![artist()],
        duration_ms: Some(200_000 + n as u64 * 7_000),
        ..Default::default()
    }
}

fn album(plugin: &str, id: &str, songs: usize, count: Option<u32>, with: bool) -> ProviderAlbum {
    ProviderAlbum {
        id: id.into(),
        title: "Amukelani".into(),
        artists: vec![artist()],
        release_date: Some("2022-03-04".into()),
        track_count: count,
        artwork: cover(),
        tracks: with.then(|| (0..songs).map(|n| song(plugin, n)).collect()),
        ..Default::default()
    }
}

fn script(rt: &ScriptRt, plugin: &str, a: ProviderAlbum) {
    rt.albums
        .lock()
        .unwrap()
        .insert((plugin.into(), a.id.clone()), a);
}

#[tokio::test]
async fn partial_edition_and_full_edition_show_the_full_list() {
    let (c, b, rt) = setup();
    // One provider only knows a 4-song edition, the other the full 12.
    script(&rt, IT, album(IT, "it-1", 4, Some(4), true));
    script(&rt, DZ, album(DZ, "dz-1", 12, Some(12), true));
    let a = c
        .ingest_album(IT, &album(IT, "it-1", 4, Some(4), false))
        .await
        .unwrap();
    c.ingest_album(DZ, &album(DZ, "dz-1", 12, Some(12), false))
        .await
        .unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.album.track_count, Some(12));
    assert_eq!(d.tracks.len(), 12);
    let links = b
        .store
        .provider_links(EntityType::Album, &a.id)
        .await
        .unwrap();
    assert_eq!(links.len(), 2, "provider links stay merged");
}

#[tokio::test]
async fn a_long_paged_list_arrives_whole() {
    // The Deezer plugin pages album/{id}/tracks and hands back one list of 12.
    let (c, _b, rt) = setup();
    script(&rt, DZ, album(DZ, "dz-2", 12, Some(12), true));
    let a = c
        .ingest_album(DZ, &album(DZ, "dz-2", 12, Some(12), false))
        .await
        .unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 12);
}

#[tokio::test]
async fn album_stored_from_search_with_four_songs_gets_the_rest_when_opened() {
    let (c, b, rt) = setup();
    script(&rt, DZ, album(DZ, "dz-3", 12, Some(12), true));
    // Four songs seen in search, each with a thin album reference and no count.
    for n in 0..4 {
        let mut t = song(DZ, n);
        t.album = Some(ProviderAlbumRef {
            id: Some("dz-3".into()),
            title: "Amukelani".into(),
            mbid: None,
            upc: None,
            artwork: cover(),
        });
        c.ingest_track(&ProviderTrackRef {
            plugin_id: DZ.into(),
            track: t,
        })
        .await
        .unwrap();
    }
    let stored = b.store.search("Amukelani", 10).await.unwrap().albums;
    assert_eq!(stored.len(), 1);
    let id = stored[0].id.clone();
    assert_eq!(stored[0].track_count, None);
    assert_eq!(b.store.album_tracks(&id).await.unwrap().len(), 4);
    let d = c.album(&id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 12);
    assert_eq!(d.album.track_count, Some(12));
}

#[tokio::test]
async fn album_with_a_stored_total_above_its_songs_is_repaired_on_open() {
    let (c, b, rt) = setup();
    script(&rt, DZ, album(DZ, "dz-4", 12, Some(12), true));
    let a = c
        .ingest_album(DZ, &album(DZ, "dz-4", 4, Some(12), true))
        .await
        .unwrap();
    assert_eq!(b.store.album_tracks(&a.id).await.unwrap().len(), 4);
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 12);
}

#[tokio::test]
async fn a_real_single_stays_one_song_and_is_marked_complete() {
    let (c, b, rt) = setup();
    // The provider gives no count; the full fetch finds one song.
    script(&rt, DZ, album(DZ, "dz-5", 1, None, true));
    let a = c
        .ingest_album(DZ, &album(DZ, "dz-5", 1, None, false))
        .await
        .unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 1);
    assert_eq!(d.album.track_count, Some(1));
    // A new session does not fetch again.
    let c2 = CatalogService::new(
        b.store.clone(),
        Arc::new(Scripted {
            inner: b.sources.clone(),
            rt: rt.clone(),
        }),
    );
    let d2 = c2.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d2.tracks.len(), 1);
    assert_eq!(rt.albums.lock().unwrap().len(), 1);
}

fn n_songs(plugin: &str, count: usize) -> Vec<ProviderTrack> {
    (0..count)
        .map(|n| ProviderTrack {
            id: format!("{plugin}-s{n}"),
            title: format!("Song number {n}"),
            artists: vec![artist()],
            duration_ms: Some(200_000 + n as u64 * 7_000),
            ..Default::default()
        })
        .collect()
}

fn edition(
    plugin: &str,
    id: &str,
    title: &str,
    who: &ProviderArtistRef,
    songs: usize,
) -> ProviderAlbum {
    ProviderAlbum {
        id: id.into(),
        title: title.into(),
        artists: vec![who.clone()],
        track_count: Some(songs as u32),
        artwork: cover(),
        tracks: Some(n_songs(plugin, songs)),
        ..Default::default()
    }
}

const SRC: &str = data::PLUGIN_TEST_SOURCE;

/// Kelvin Momo "Amukelani": a source stored 4 songs and a count of 4, so the
/// album looked complete. Deezer has 26; opening the album finds them.
#[tokio::test]
async fn a_small_stored_count_from_a_source_is_checked_against_the_catalog() {
    let (c, b, rt) = setup();
    let km = artist();
    let short = edition(SRC, "yt-pl-1", "Amukelani", &km, 4);
    script(&rt, SRC, short.clone());
    let full = edition(DZ, "dz-26", "Amukelani", &km, 26);
    script(&rt, DZ, full.clone());
    rt.found.lock().unwrap().insert(
        DZ.into(),
        vec![
            // Another record that must not be picked.
            edition(DZ, "dz-other", "Amukelani (Live)", &km, 9),
            ProviderAlbum {
                tracks: None,
                ..full
            },
        ],
    );
    let a = c.ingest_album(SRC, &short).await.unwrap();
    assert_eq!(a.track_count, Some(4));
    assert_eq!(b.store.album_tracks(&a.id).await.unwrap().len(), 4);
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 26, "the fuller edition wins");
    assert_eq!(d.album.track_count, Some(26));
    // Deezer is now linked, so the check is not repeated.
    let links = b
        .store
        .provider_links(EntityType::Album, &a.id)
        .await
        .unwrap();
    assert!(links.iter().any(|l| l.plugin_id == DZ));
}

/// Babalwa M "Acquiesce": the source's short list (2 songs) never beats the
/// catalog's longer one, even when the short one answers first.
#[tokio::test]
async fn a_fuller_list_wins_over_a_short_one_for_acquiesce() {
    let (c, b, rt) = setup();
    let bm = ProviderArtistRef {
        id: Some("ar-bm".into()),
        name: "Babalwa M".into(),
        mbid: None,
    };
    let short = edition(SRC, "yt-pl-2", "Acquiesce", &bm, 2);
    script(&rt, SRC, short.clone());
    let full = edition(DZ, "dz-acq", "Acquiesce", &bm, 11);
    script(&rt, DZ, full.clone());
    rt.found.lock().unwrap().insert(DZ.into(), vec![full]);
    let a = c.ingest_album(SRC, &short).await.unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 11);
    assert_eq!(d.album.track_count, Some(11));
    // One album, not two.
    let found = b.store.search("Acquiesce", 10).await.unwrap().albums;
    assert_eq!(found.len(), 1);
}

/// Amukelani: Deezer link, count 26, only 8 songs held. The linked edition
/// does not answer, so the other catalog search finds the full list.
#[tokio::test]
async fn songs_fewer_than_the_stored_count_fetch_the_full_list() {
    let (c, b, rt) = setup();
    let km = artist();
    let held = edition(DZ, "dz-old", "Amukelani", &km, 8);
    let a = c
        .ingest_album(
            DZ,
            &ProviderAlbum {
                track_count: Some(26),
                ..held
            },
        )
        .await
        .unwrap();
    assert_eq!(b.store.album_tracks(&a.id).await.unwrap().len(), 8);
    let full = edition(DZ, "dz-26", "Amukelani", &km, 26);
    script(&rt, DZ, full.clone());
    rt.found.lock().unwrap().insert(
        DZ.into(),
        vec![ProviderAlbum {
            tracks: None,
            ..full
        }],
    );
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 26);
    assert_eq!(d.album.track_count, Some(26));
}

/// The page asks ten times at once: one fetch, not ten.
#[tokio::test]
async fn concurrent_album_calls_start_one_fetch() {
    let (c, _b, rt) = setup();
    let km = artist();
    script(&rt, DZ, edition(DZ, "dz-c", "Amukelani", &km, 12));
    let a = c
        .ingest_album(
            DZ,
            &ProviderAlbum {
                tracks: Some(n_songs(DZ, 4)),
                ..edition(DZ, "dz-c", "Amukelani", &km, 12)
            },
        )
        .await
        .unwrap();
    let before = rt.album_calls.load(std::sync::atomic::Ordering::SeqCst);
    let c = Arc::new(c);
    let calls = (0..10).map(|_| {
        let c = c.clone();
        let id = a.id.clone();
        async move { c.album(&id).await.unwrap().unwrap() }
    });
    let all = futures::future::join_all(calls).await;
    assert!(all.iter().all(|d| d.tracks.len() == 12));
    let asked = rt.album_calls.load(std::sync::atomic::Ordering::SeqCst) - before;
    assert_eq!(asked, 1, "one shared fetch");
}

fn numbered(plugin: &str, n: u32, title: &str) -> ProviderTrack {
    ProviderTrack {
        id: format!("{plugin}-n{n}"),
        title: title.into(),
        artists: vec![artist()],
        duration_ms: Some(180_000 + n as u64 * 3_000),
        track_number: Some(n),
        disc_number: Some(1),
        ..Default::default()
    }
}

/// Acquiesce: the count follows the songs, the order is the album's (the
/// Outro stays track 6), and unnumbered songs come last.
#[tokio::test]
async fn album_order_and_count_follow_the_chosen_edition() {
    let (c, _b, rt) = setup();
    let names = [
        "Mamelani",
        "Smakade",
        "Abangani Bamanga",
        "uMoya Wami",
        "Ntwana Yam'",
        "Outro (Camangwini)",
        "Sbanxa",
        "Amaphutha",
        "Muzi Ka Baba",
    ];
    let mut tracks: Vec<ProviderTrack> = names
        .iter()
        .enumerate()
        .map(|(i, t)| numbered(DZ, i as u32 + 1, t))
        .collect();
    tracks.push(ProviderTrack {
        id: "dz-x".into(),
        title: "Aaa Bonus".into(),
        artists: vec![artist()],
        duration_ms: Some(100_000),
        ..Default::default()
    });
    let full = ProviderAlbum {
        id: "dz-acq9".into(),
        title: "Acquiesce".into(),
        artists: vec![artist()],
        track_count: Some(7),
        artwork: cover(),
        tracks: Some(tracks),
        ..Default::default()
    };
    script(&rt, DZ, full.clone());
    let a = c
        .ingest_album(
            DZ,
            &ProviderAlbum {
                tracks: None,
                ..full
            },
        )
        .await
        .unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    let titles: Vec<&str> = d.tracks.iter().map(|t| t.title.as_str()).collect();
    assert_eq!(&titles[..9], &names[..]);
    assert_eq!(titles[5], "Outro (Camangwini)");
    assert_eq!(d.tracks[5].track_number, Some(6));
    assert_eq!(titles[9], "Aaa Bonus");
    assert_eq!(d.album.track_count, Some(d.tracks.len() as u32));
}

fn row(plugin: &str, n: u32, title: &str, who: Vec<ProviderArtistRef>, ms: u64) -> ProviderTrack {
    ProviderTrack {
        id: format!("{plugin}-r{n}"),
        title: title.into(),
        artists: who,
        duration_ms: Some(ms),
        track_number: Some(n),
        ..Default::default()
    }
}

fn credit(name: &str) -> ProviderArtistRef {
    ProviderArtistRef {
        id: None,
        name: name.into(),
        mbid: None,
    }
}

/// Kelvin Momo "Amukelani": Deezer lists 26, a source's edition names two of
/// them again (another credit, a typo and a plural). They fold to 26.
#[tokio::test]
async fn near_doubles_from_two_editions_fold_to_one_song() {
    let (c, b, rt) = setup();
    let km = artist();
    let mut dz: Vec<ProviderTrack> = (1..=24)
        .map(|n| {
            row(
                DZ,
                // Keep 11..=14 free for the four rows under test.
                if n <= 10 { n } else { n + 4 },
                &format!("Filler song {n}"),
                vec![km.clone()],
                200_000 + n as u64 * 7_000,
            )
        })
        .collect();
    dz.push(row(
        DZ,
        12,
        "Soweto Grooves",
        vec![km.clone(), credit("Sipho Magudulela"), credit("Jay Sax")],
        547_000,
    ));
    dz.push(row(DZ, 14, "East & South", vec![km.clone()], 428_000));
    let deezer = ProviderAlbum {
        id: "dz-am".into(),
        title: "Amukelani".into(),
        artists: vec![km.clone()],
        track_count: Some(26),
        artwork: cover(),
        tracks: Some(dz),
        ..Default::default()
    };
    let source = ProviderAlbum {
        id: "yt-am".into(),
        title: "Amukelani".into(),
        artists: vec![km.clone()],
        track_count: Some(2),
        artwork: cover(),
        tracks: Some(vec![
            row(SRC, 11, "Sowet Groove", vec![km.clone()], 547_000),
            row(
                SRC,
                13,
                "East & South",
                vec![credit("Kelvin Momo & Mick Man")],
                428_000,
            ),
        ]),
        ..Default::default()
    };
    script(&rt, DZ, deezer.clone());
    script(&rt, SRC, source.clone());
    let a = c.ingest_album(DZ, &deezer).await.unwrap();
    c.ingest_album(SRC, &source).await.unwrap();
    let before = b.store.album_tracks(&a.id).await.unwrap();
    let names: Vec<String> = before
        .iter()
        .filter(|t| !t.title.starts_with("Filler"))
        .map(|t| format!("{} / {}", t.title, t.artist_display))
        .collect();
    let all = b.store.search("Sowet", 20).await.unwrap().tracks;
    let found: Vec<String> = all
        .iter()
        .map(|t| format!("{} @ {:?}", t.title, t.album_id))
        .collect();
    assert_eq!(before.len(), 28, "{names:?} {found:?} album {:?}", a.id);
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 26);
    assert_eq!(d.album.track_count, Some(26));
    let soweto: Vec<_> = d
        .tracks
        .iter()
        .filter(|t| t.title.starts_with("Sowet"))
        .collect();
    assert_eq!(soweto.len(), 1);
    assert_eq!(soweto[0].title, "Soweto Grooves");
    assert!(soweto[0].artist_display.contains("Jay Sax"));
    assert_eq!(
        soweto[0].track_number,
        Some(12),
        "the catalog edition's number"
    );
    let east: Vec<_> = d
        .tracks
        .iter()
        .filter(|t| t.title == "East & South")
        .collect();
    assert_eq!(east.len(), 1);
    assert!(east[0].artist_display.contains("Mick Man"));
    // Playing still resolves: the survivor holds both sources' links.
    let links = b
        .store
        .provider_links(EntityType::Track, &soweto[0].id)
        .await
        .unwrap();
    assert!(links.iter().any(|l| l.plugin_id == DZ));
    assert!(links.iter().any(|l| l.plugin_id == SRC));
}

/// One edition that lists both with their own numbers has two real songs;
/// a remix and a different title with the same length stay apart too.
#[tokio::test]
async fn one_edition_listing_both_keeps_both() {
    let (c, _b, rt) = setup();
    let km = artist();
    let source = ProviderAlbum {
        id: "yt-two".into(),
        title: "Amukelani".into(),
        artists: vec![km.clone()],
        track_count: Some(4),
        artwork: cover(),
        tracks: Some(vec![
            row(SRC, 11, "Sowet Groove", vec![km.clone()], 547_000),
            row(SRC, 12, "Soweto Grooves", vec![km.clone()], 547_000),
            row(SRC, 13, "Amukelani", vec![km.clone()], 547_000),
            row(SRC, 14, "Sowet Groove (Remix)", vec![km.clone()], 547_000),
        ]),
        ..Default::default()
    };
    script(&rt, SRC, source.clone());
    let a = c.ingest_album(SRC, &source).await.unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 4);
}

// --- Acquiesce: the catalog edition decides the list, count and order -------

/// The real album: title, length in ms.
const ACQ: [(&str, u64); 10] = [
    ("Intro (iCilongo)", 312_000),
    ("Muzi Ka Baba", 477_000),
    ("Sbanxa", 467_000),
    ("Abangani Bamanga", 462_000),
    ("Ntwana Yam'", 390_000),
    ("uMoya Wami", 425_000),
    ("Amaphutha", 333_000),
    ("Smakade", 394_000),
    ("Mamelani", 280_000),
    ("Outro (Camangwini)", 316_000),
];

fn bm() -> ProviderArtistRef {
    credit("Babalwa M")
}

fn acq_source() -> ProviderAlbum {
    // What the phone showed: no Intro, Smakade and Amaphutha swapped,
    // Abangani unnumbered, and a stored count equal to the songs held.
    let order = [
        ("Muzi Ka Baba", Some(1)),
        ("Sbanxa", Some(2)),
        ("Ntwana Yam'", Some(3)),
        ("uMoya Wami", Some(4)),
        ("Smakade", Some(5)),
        ("Amaphutha", Some(6)),
        ("Mamelani", Some(7)),
        ("Outro (Camangwini)", Some(8)),
        ("Abangani Bamanga", None),
    ];
    let tracks = order
        .iter()
        .map(|(title, no)| {
            let ms = ACQ.iter().find(|(t, _)| t == title).unwrap().1;
            ProviderTrack {
                id: format!("src-{title}"),
                title: (*title).into(),
                artists: vec![bm()],
                duration_ms: Some(ms + 400),
                track_number: *no,
                ..Default::default()
            }
        })
        .collect();
    ProviderAlbum {
        id: "yt-acq".into(),
        title: "Acquiesce".into(),
        artists: vec![bm()],
        track_count: Some(9),
        artwork: cover(),
        tracks: Some(tracks),
        ..Default::default()
    }
}

fn acq_deezer() -> ProviderAlbum {
    let tracks = ACQ
        .iter()
        .enumerate()
        .map(|(i, (title, ms))| {
            // iTunes-style rows: feat. suffixes and joined credits on some.
            let (title, who) = match *title {
                "Sbanxa" => (
                    "Sbanxa (feat. Nkosazana Daughter, Boohle)".to_string(),
                    credit("Babalwa M & Stixx"),
                ),
                "Outro (Camangwini)" => (
                    "Outro (Camangwini) [feat. Boohle & Sia Mzizi]".to_string(),
                    bm(),
                ),
                "Smakade" => ("Smakade".to_string(), credit("Babalwa M & Stixx")),
                t => (t.to_string(), bm()),
            };
            ProviderTrack {
                id: format!("dz-acq-{}", i + 1),
                title,
                artists: vec![who],
                duration_ms: Some(*ms),
                track_number: Some(i as u32 + 1),
                disc_number: Some(1),
                ..Default::default()
            }
        })
        .collect();
    ProviderAlbum {
        id: "dz-846608002".into(),
        title: "Acquiesce".into(),
        artists: vec![bm()],
        track_count: Some(10),
        artwork: cover(),
        tracks: Some(tracks),
        ..Default::default()
    }
}

fn assert_real_acquiesce(d: &AlbumDetail) {
    let got: Vec<(String, Option<u32>)> = d
        .tracks
        .iter()
        .map(|t| (t.title.clone(), t.track_number))
        .collect();
    let want: Vec<(String, Option<u32>)> = ACQ
        .iter()
        .enumerate()
        .map(|(i, (t, _))| ((*t).to_string(), Some(i as u32 + 1)))
        .collect();
    assert_eq!(got, want);
    assert_eq!(d.album.track_count, Some(10));
}

/// Source edition (9 songs, count 9, swapped, no Intro) plus the catalog's
/// real 10 with feat. titles and joined credits: 10 songs in the real order.
#[tokio::test]
async fn the_catalog_edition_decides_the_list_count_and_order() {
    let (c, b, rt) = setup();
    let source = acq_source();
    let deezer = acq_deezer();
    script(&rt, SRC, source.clone());
    script(&rt, DZ, deezer.clone());
    rt.found.lock().unwrap().insert(
        DZ.into(),
        vec![ProviderAlbum {
            tracks: None,
            ..deezer
        }],
    );
    let a = c.ingest_album(SRC, &source).await.unwrap();
    assert_eq!(a.track_count, Some(9));
    assert_eq!(b.store.album_tracks(&a.id).await.unwrap().len(), 9);
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_real_acquiesce(&d);
    // The merged songs hold both sources, so playing still resolves.
    let smakade = d.tracks.iter().find(|t| t.title == "Smakade").unwrap();
    let links = b
        .store
        .provider_links(EntityType::Track, &smakade.id)
        .await
        .unwrap();
    assert!(links.iter().any(|l| l.plugin_id == DZ));
    assert!(links.iter().any(|l| l.plugin_id == SRC));
    // Opening it again changes nothing.
    let again = c.album(&a.id).await.unwrap().unwrap();
    assert_real_acquiesce(&again);
}

/// The catalog edition is already linked and declares 10, but the stored
/// count was raised to the 9 songs held: that must not stop the fetch.
#[tokio::test]
async fn a_count_raised_to_the_songs_held_does_not_hide_the_catalog_list() {
    let (c, b, rt) = setup();
    let source = acq_source();
    let deezer = acq_deezer();
    let deezer_id = deezer.id.clone();
    script(&rt, SRC, source.clone());
    script(&rt, DZ, deezer.clone());
    let a = c.ingest_album(SRC, &source).await.unwrap();
    assert_eq!(a.track_count, Some(9));
    b.store
        .link_provider(&ProviderLink {
            entity_type: EntityType::Album,
            plugin_id: DZ.into(),
            provider_ref: deezer.id.clone(),
            entity_id: a.id.clone(),
            match_method: MatchMethod::Fuzzy,
            confidence: 0.9,
        })
        .await
        .unwrap();
    b.store
        .put_provider_data(
            EntityType::Album,
            DZ,
            &deezer_id,
            &serde_json::to_value(ProviderAlbum {
                tracks: None,
                ..deezer
            })
            .unwrap(),
        )
        .await
        .unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_real_acquiesce(&d);
}

/// No catalog edition anywhere: the source's own order and count stay.
#[tokio::test]
async fn an_album_with_no_catalog_edition_keeps_its_source_order() {
    let (c, _b, rt) = setup();
    let who = credit("Quiet Source Band");
    let songs: Vec<ProviderTrack> = [("Bravo", 1), ("Alpha", 2), ("Charlie", 3)]
        .iter()
        .map(|(t, n)| ProviderTrack {
            id: format!("src-q-{t}"),
            title: (*t).into(),
            artists: vec![who.clone()],
            duration_ms: Some(150_000 + *n as u64 * 9_000),
            track_number: Some(*n),
            ..Default::default()
        })
        .collect();
    let source = ProviderAlbum {
        id: "yt-quiet".into(),
        title: "Zzq Hush".into(),
        artists: vec![who],
        track_count: Some(3),
        artwork: cover(),
        tracks: Some(songs),
        ..Default::default()
    };
    script(&rt, SRC, source.clone());
    let a = c.ingest_album(SRC, &source).await.unwrap();
    let d = c.album(&a.id).await.unwrap().unwrap();
    let got: Vec<(&str, Option<u32>)> = d
        .tracks
        .iter()
        .map(|t| (t.title.as_str(), t.track_number))
        .collect();
    assert_eq!(
        got,
        vec![("Bravo", Some(1)), ("Alpha", Some(2)), ("Charlie", Some(3))]
    );
    assert_eq!(d.album.track_count, Some(3));
}

// --- one rule for every album page ------------------------------------------

use std::sync::atomic::Ordering::SeqCst;

fn counts(rt: &ScriptRt) -> (usize, usize) {
    (rt.album_calls.load(SeqCst), rt.album_searches.load(SeqCst))
}

/// A song as the editions name it: (title, length in ms).
fn rows_of(
    plugin: &str,
    tag: &str,
    who: &ProviderArtistRef,
    songs: &[(&str, u64)],
) -> Vec<ProviderTrack> {
    songs
        .iter()
        .enumerate()
        .map(|(i, (title, ms))| ProviderTrack {
            id: format!("{plugin}-{tag}-{i}"),
            title: (*title).into(),
            artists: vec![who.clone()],
            duration_ms: Some(*ms),
            ..Default::default()
        })
        .collect()
}

fn numbered_rows(
    plugin: &str,
    tag: &str,
    who: &ProviderArtistRef,
    songs: &[(&str, u64)],
) -> Vec<ProviderTrack> {
    let mut v = rows_of(plugin, tag, who, songs);
    for (i, t) in v.iter_mut().enumerate() {
        t.track_number = Some(i as u32 + 1);
        t.disc_number = Some(1);
    }
    v
}

fn songs_ms(titles: &[&'static str]) -> Vec<(&'static str, u64)> {
    titles
        .iter()
        .enumerate()
        .map(|(i, t)| (*t, 170_000 + i as u64 * 9_000))
        .collect()
}

fn titles_of(d: &AlbumDetail) -> Vec<String> {
    d.tracks.iter().map(|t| t.title.clone()).collect()
}

/// An album seen in a search result or on an artist page is only listed:
/// no edition is fetched and no catalog is asked.
#[tokio::test]
async fn listing_albums_fetches_nothing() {
    let (c, b, rt) = setup();
    let source = acq_source();
    script(&rt, SRC, source.clone());
    script(&rt, DZ, acq_deezer());
    rt.found.lock().unwrap().insert(
        DZ.into(),
        vec![ProviderAlbum {
            tracks: None,
            ..acq_deezer()
        }],
    );
    let a = c.ingest_album(SRC, &source).await.unwrap();
    // The way a search result or an artist page shows it.
    let _ = c
        .search("Acquiesce", &[SearchKind::Album, SearchKind::Track], 10)
        .await
        .unwrap();
    let _ = c.artist(&a.artists[0].artist_id).await;
    let listed = c.album_local(&a.id).await.unwrap().unwrap();
    assert_eq!(listed.tracks.len(), 9);
    assert_eq!(counts(&rt), (0, 0), "no provider asked");
    // A cover for the song playing asks the linked providers at most.
    let _ = c.album_for_artwork(&a.id).await.unwrap();
    assert_eq!(rt.album_searches.load(SeqCst), 0, "never the catalogs");
    assert_eq!(b.store.album_tracks(&a.id).await.unwrap().len(), 9);
    // Opening it does fetch, and takes the catalog order.
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert!(rt.album_searches.load(SeqCst) > 0);
    assert_real_acquiesce(&d);
}

/// A single that holds its one song is not looked up in the catalogs.
#[tokio::test]
async fn a_single_with_its_song_does_not_fetch() {
    let (c, _b, rt) = setup();
    let who = credit("Solo Singer Q");
    let one = ProviderAlbum {
        id: "yt-single".into(),
        title: "Lonely Qx".into(),
        artists: vec![who.clone()],
        track_count: Some(1),
        artwork: cover(),
        tracks: Some(rows_of(SRC, "one", &who, &[("Lonely Qx", 200_000)])),
        ..Default::default()
    };
    let a = c.ingest_album(SRC, &one).await.unwrap();
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 1);
    assert_eq!(d.album.track_count, Some(1));
    assert_eq!(counts(&rt), (0, 0));
}

/// Ten albums opened at once never run more than two fetches at a time.
#[tokio::test]
async fn ten_opens_run_at_most_two_fetches_at_once() {
    let (c, _b, rt) = setup();
    rt.delay_ms.store(25, SeqCst);
    let words = [
        "Amber", "Birch", "Cobalt", "Dune", "Ember", "Fjord", "Garnet", "Harbour", "Indigo",
        "Juniper",
    ];
    let mut ids = Vec::new();
    for (i, w) in words.iter().enumerate() {
        let who = credit(&format!("Capband {w}"));
        let titles = [format!("{w} one"), format!("{w} two"), format!("{w} three")];
        let songs: Vec<(&str, u64)> = titles
            .iter()
            .enumerate()
            .map(|(k, t)| (t.as_str(), 180_000 + k as u64 * 11_000 + i as u64 * 500))
            .collect();
        let al = ProviderAlbum {
            id: format!("yt-cap-{i}"),
            title: format!("Cap {w}"),
            artists: vec![who.clone()],
            track_count: Some(3),
            artwork: cover(),
            tracks: Some(rows_of(SRC, w, &who, &songs)),
            ..Default::default()
        };
        script(&rt, SRC, al.clone());
        ids.push(c.ingest_album(SRC, &al).await.unwrap().id);
    }
    let c = Arc::new(c);
    let opens = ids.iter().map(|id| {
        let c = c.clone();
        let id = id.clone();
        async move { Catalog::album(&*c, &id).await.unwrap().unwrap() }
    });
    let all = futures::future::join_all(opens).await;
    assert!(all.iter().all(|d| d.tracks.len() == 3));
    assert!(rt.album_calls.load(SeqCst) >= 10, "every album was opened");
    assert!(
        rt.max_in_flight.load(SeqCst) <= 2,
        "most at once: {}",
        rt.max_in_flight.load(SeqCst)
    );
}

/// Drake "Scorpion" shape: the songs came from a search listing with no track
/// numbers, in another order, and no cover. Opening the album gives the
/// edition's order, its count and its cover.
#[tokio::test]
async fn songs_seen_in_search_take_the_edition_order_and_cover() {
    const REAL: [&str; 25] = [
        "Survival",
        "Nonstop",
        "Elevate",
        "Emotionless",
        "God's Plan",
        "I'm Upset",
        "8 Out Of 10",
        "Mob Ties",
        "Can't Take A Joke",
        "Sandra's Rose",
        "Talk Up",
        "Is There More",
        "Peak",
        "Summer Games",
        "Jaded",
        "Nice For What",
        "Finesse",
        "Ratchet Happy Birthday",
        "That's How You Feel",
        "Blue Tint",
        "In My Feelings",
        "Don't Matter To Me",
        "After Dark",
        "Final Fantasy",
        "March 14",
    ];
    let (c, _b, rt) = setup();
    let who = credit("Gen Drakeish");
    let songs = songs_ms(&REAL);
    let full = ProviderAlbum {
        id: "dz-sc".into(),
        title: "Scorpionic".into(),
        artists: vec![who.clone()],
        track_count: Some(25),
        artwork: cover(),
        tracks: Some(numbered_rows(DZ, "sc", &who, &songs)),
        ..Default::default()
    };
    script(&rt, DZ, full.clone());
    let mut seen = rows_of(DZ, "sc", &who, &songs);
    seen.reverse();
    let listing = ProviderAlbum {
        artwork: vec![],
        tracks: Some(seen),
        ..full.clone()
    };
    let a = c.ingest_album(DZ, &listing).await.unwrap();
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), REAL.map(String::from).to_vec());
    assert_eq!(d.album.track_count, Some(25));
    assert!(d.album.artwork_url.is_some(), "the edition's cover is kept");
}

/// Kendrick "Mr. Morale" shape: two songs missing, wrong order, and pairs
/// that differ only by a version tag stay apart.
#[tokio::test]
async fn interlude_pairs_stay_apart_and_the_order_follows_the_edition() {
    const REAL: [&str; 19] = [
        "United In Grief",
        "N95",
        "Worldwide Steppers",
        "Die Hard",
        "Father Time",
        "Rich (Interlude)",
        "Rich Spirit",
        "We Cry Together",
        "Purple Hearts",
        "Count Me Out",
        "Crown",
        "Silent Hill",
        "Savior (Interlude)",
        "Savior",
        "Auntie Diaries",
        "Mr. Morale",
        "Mother I Sober",
        "Mirror",
        "The Heart Part 5",
    ];
    let (c, _b, rt) = setup();
    let who = credit("Gen Kendrickish");
    let mut songs = songs_ms(&REAL);
    // The pairs are close in length, to tempt a merge.
    songs[13].1 = songs[12].1 + 700;
    songs[6].1 = songs[5].1 + 900;
    let full = ProviderAlbum {
        id: "dz-mm".into(),
        title: "Morale Steps".into(),
        artists: vec![who.clone()],
        track_count: Some(19),
        artwork: cover(),
        tracks: Some(numbered_rows(DZ, "mm", &who, &songs)),
        ..Default::default()
    };
    script(&rt, DZ, full.clone());
    // 17 held, from 10 onward first, no numbers.
    let mut held: Vec<ProviderTrack> = rows_of(DZ, "mm", &who, &songs);
    held.truncate(17);
    held.rotate_left(3);
    let listing = ProviderAlbum {
        tracks: Some(held),
        ..full.clone()
    };
    let a = c.ingest_album(DZ, &listing).await.unwrap();
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), REAL.map(String::from).to_vec());
    assert_eq!(d.album.track_count, Some(19));
}

/// The edition times out: the rows held are shown, the header says the same
/// number, and the declared count stays stored so a later open asks again.
#[tokio::test]
async fn a_timed_out_edition_shows_the_rows_held_with_a_matching_header() {
    let (c, b, rt) = setup();
    let who = credit("Gen Konkaish");
    let titles: Vec<&'static str> = vec![
        "Alpha Run",
        "Bravo Sky",
        "Cedar Hill",
        "Delta Moon",
        "Echo Lane",
        "Fable Rock",
        "Gale Tune",
        "Haze Port",
        "Ivory Cove",
        "Jolt Reed",
    ];
    let songs = songs_ms(&titles);
    let source = ProviderAlbum {
        id: "yt-konka".into(),
        title: "Konkaish Mix".into(),
        artists: vec![who.clone()],
        track_count: Some(25),
        artwork: cover(),
        tracks: Some(rows_of(SRC, "kk", &who, &songs)),
        ..Default::default()
    };
    script(&rt, SRC, source.clone());
    rt.timing_out.lock().unwrap().insert(DZ.into());
    rt.timing_out.lock().unwrap().insert(IT.into());
    rt.timing_out.lock().unwrap().insert("serene.itunes".into());
    let a = c.ingest_album(SRC, &source).await.unwrap();
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 10);
    assert_eq!(d.album.track_count, Some(10), "header equals rows");
    let stored = b.store.album(&a.id).await.unwrap().unwrap();
    assert_eq!(
        stored.track_count,
        Some(25),
        "still short, so asked again later"
    );
}

// --- the property test -------------------------------------------------------

/// A small seeded generator (xorshift), so a failure repeats.
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
    fn chance(&mut self, percent: u64) -> bool {
        self.next() % 100 < percent
    }
    fn shuffle<T>(&mut self, v: &mut [T]) {
        for i in (1..v.len()).rev() {
            let j = self.below(i + 1);
            v.swap(i, j);
        }
    }
}

const WORDS: [&str; 48] = [
    "Amber",
    "Birch",
    "Cobalt",
    "Dune",
    "Ember",
    "Fjord",
    "Garnet",
    "Harbour",
    "Indigo",
    "Juniper",
    "Kestrel",
    "Lantern",
    "Meadow",
    "Nimbus",
    "Obsidian",
    "Pewter",
    "Quartz",
    "Rowan",
    "Saffron",
    "Tundra",
    "Umber",
    "Velvet",
    "Willow",
    "Xenon",
    "Yonder",
    "Zephyr",
    "Anchor",
    "Bramble",
    "Cinder",
    "Driftwood",
    "Echoes",
    "Foxglove",
    "Glacier",
    "Hollow",
    "Ivory",
    "Jasmine",
    "Kindle",
    "Lagoon",
    "Marble",
    "Nectar",
    "Orchid",
    "Paprika",
    "Quiver",
    "Raven",
    "Sorrel",
    "Thistle",
    "Utopia",
    "Vesper",
];

fn key_of(title: &str) -> (String, Vec<String>) {
    let k = serene_catalog::normalise::title_key(title, false);
    (k.base, k.version)
}

/// Every album page, whatever it is opened from: with a catalog edition the
/// rows follow its order (its songs first, source-only songs after) and the
/// header equals the rows; with none the header equals the rows and the order
/// holds across two opens.
#[tokio::test]
async fn property_every_album_follows_one_rule() {
    let mut rng = Rng(0x5eed_1234_abcd_9876);
    for case in 0..200usize {
        let (c, b, rt) = setup();
        let mut w: Vec<&str> = WORDS.to_vec();
        rng.shuffle(&mut w);
        let with_edition = case % 4 != 3;
        // Every third album is stored the way a search listing stores songs.
        let from_listing = case % 3 == 1;
        let unnumbered = case % 5 < 2;
        let n = 4 + rng.below(9);
        let artist_name = format!("Gen Artist {}", w[47]);
        let who = credit(&artist_name);
        // The edition's songs in album order, with version siblings.
        let mut ed: Vec<(String, u64)> = Vec::new();
        let mut ms = 150_000u64;
        for base in w.iter().take(n) {
            ms += 7_000 + rng.below(40_000) as u64;
            ed.push(((*base).to_string(), ms));
            if rng.chance(15) {
                let tag = if rng.chance(50) { "Interlude" } else { "Remix" };
                // Close in length, to tempt a merge.
                ed.push((format!("{base} ({tag})"), ms + 600 + rng.below(900) as u64));
            }
        }
        let extras: Vec<(String, u64)> = (0..rng.below(3))
            .map(|k| (format!("{} Bonus", w[n + k]), 400_000 + k as u64 * 20_000))
            .collect();
        // What the source holds: some edition songs, all extras, shuffled,
        // with feat. titles, wrong numbers or none.
        let mut held: Vec<(String, u64, bool)> = Vec::new();
        for (t, m) in &ed {
            let keep = !with_edition || rng.chance(75) || held.len() < 2;
            if keep {
                let feat = !t.contains('(') && rng.chance(25);
                let title = if feat && with_edition {
                    format!("{t} (feat. Guest Star)")
                } else {
                    t.clone()
                };
                held.push((title, *m + rng.below(900) as u64, true));
            }
        }
        if with_edition {
            for (t, m) in &extras {
                held.push((t.clone(), *m, false));
            }
        }
        rng.shuffle(&mut held);
        let numbered = rng.chance(50);
        let src_tracks: Vec<ProviderTrack> = held
            .iter()
            .enumerate()
            .map(|(i, (t, m, _))| ProviderTrack {
                id: format!("src-{case}-{i}"),
                title: t.clone(),
                artists: vec![who.clone()],
                duration_ms: Some(*m),
                track_number: numbered.then_some(i as u32 + 1),
                ..Default::default()
            })
            .collect();
        let rows_held = src_tracks.len() as u32;
        let stored_count = match rng.below(3) {
            0 => Some(rows_held),
            1 if with_edition => Some(ed.len() as u32),
            _ => None,
        };
        let album_title = format!("Gen Album {} {case}", w[46]);
        let source = ProviderAlbum {
            id: format!("yt-{case}"),
            title: album_title.clone(),
            artists: vec![who.clone()],
            track_count: stored_count,
            artwork: cover(),
            tracks: Some(src_tracks.clone()),
            ..Default::default()
        };
        script(&rt, SRC, source.clone());
        if with_edition {
            // The catalogs: Deezer always has the album; a second and a third
            // sometimes do, and sometimes list it differently (one song
            // fewer at the end, or at the start).
            let list_for = |plugin: &str, tag: &str, songs: &[(String, u64)], joined: bool| {
                let tracks: Vec<ProviderTrack> = songs
                    .iter()
                    .enumerate()
                    .map(|(i, (t, m))| ProviderTrack {
                        id: format!("{tag}-{case}-{i}"),
                        title: t.clone(),
                        // Some rows credit a joined artist, as iTunes does.
                        artists: vec![if joined && i % 5 == 2 {
                            credit(&format!("{artist_name} & Guest Star"))
                        } else {
                            who.clone()
                        }],
                        duration_ms: Some(*m),
                        // Some providers list the songs without numbers.
                        track_number: (!unnumbered).then_some(i as u32 + 1),
                        disc_number: (!unnumbered).then_some(1),
                        ..Default::default()
                    })
                    .collect();
                let _ = plugin;
                ProviderAlbum {
                    id: format!("{tag}-{case}"),
                    title: album_title.clone(),
                    artists: vec![who.clone()],
                    track_count: Some(songs.len() as u32),
                    artwork: cover(),
                    tracks: Some(tracks),
                    ..Default::default()
                }
            };
            let short_end = ed[..ed.len() - 1].to_vec();
            let short_start = ed[1..].to_vec();
            let put = |plugin: &str, tag: &str, songs: &[(String, u64)], joined: bool| {
                let al = list_for(plugin, tag, songs, joined);
                script(&rt, plugin, al.clone());
                rt.found
                    .lock()
                    .unwrap()
                    .insert(plugin.into(), vec![ProviderAlbum { tracks: None, ..al }]);
            };
            put(DZ, "dz", &ed, rng.chance(20));
            if rng.chance(60) {
                let differs = rng.chance(40);
                put(IT, "mb", if differs { &short_end } else { &ed }, false);
            }
            if rng.chance(50) {
                let differs = rng.chance(40);
                put(
                    "serene.itunes",
                    "it",
                    if differs { &short_start } else { &ed },
                    true,
                );
            }
        }
        let (aid, held_ids): (SereneId, Vec<SereneId>) = if from_listing {
            // Songs stored one by one, each naming its album, as a search
            // listing does.
            let mut ids = Vec::new();
            let mut album_id = None;
            for t in &src_tracks {
                let mut t = t.clone();
                t.album = Some(ProviderAlbumRef {
                    id: Some(source.id.clone()),
                    title: album_title.clone(),
                    mbid: None,
                    upc: None,
                    artwork: cover(),
                });
                let tr = c
                    .ingest_track(&ProviderTrackRef {
                        plugin_id: SRC.into(),
                        track: t,
                    })
                    .await
                    .unwrap();
                album_id = album_id.or(tr.album_id.clone());
                ids.push(tr.id);
            }
            (album_id.expect("songs name their album"), ids)
        } else {
            let a = c.ingest_album(SRC, &source).await.unwrap();
            let ids = b
                .store
                .album_tracks(&a.id)
                .await
                .unwrap()
                .into_iter()
                .map(|t| t.id)
                .collect();
            (a.id, ids)
        };
        let d = Catalog::album(&c, &aid).await.unwrap().unwrap();
        let got: Vec<(String, Vec<String>)> = d.tracks.iter().map(|t| key_of(&t.title)).collect();
        let at = format!(
            "case {case} (n={n}, held={rows_held}, numbered={numbered}, listing={from_listing})"
        );
        assert_eq!(
            d.album.track_count,
            Some(d.tracks.len() as u32),
            "header equals rows: {at}"
        );
        // A held song may be folded into its other edition's row (one song
        // listed twice), but it never goes missing from the album.
        let got_keys: std::collections::HashSet<_> = got.iter().cloned().collect();
        for (h, _, _) in &held {
            assert!(
                got_keys.contains(&key_of(h)),
                "a held song vanished from its album: {h}: {at}"
            );
        }
        let _ = &held_ids;
        if with_edition {
            let want: Vec<(String, Vec<String>)> = ed.iter().map(|(t, _)| key_of(t)).collect();
            assert!(
                got.len() >= want.len(),
                "no edition song lost or merged: {at}: {got:?}"
            );
            assert_eq!(&got[..want.len()], &want[..], "edition order: {at}");
            let mut rest: Vec<_> = got[want.len()..].to_vec();
            let mut extra_keys: Vec<_> = extras.iter().map(|(t, _)| key_of(t)).collect();
            rest.sort();
            extra_keys.sort();
            assert_eq!(rest, extra_keys, "only the source-only songs follow: {at}");
        } else {
            let again = Catalog::album(&c, &aid).await.unwrap().unwrap();
            assert_eq!(
                titles_of(&d),
                titles_of(&again),
                "stable across opens: {at}"
            );
            assert_eq!(got.len(), held.len(), "no song lost or merged: {at}");
        }
    }
}

// --- two of three catalogs must agree ---------------------------------------

const ITU: &str = "serene.itunes";

fn dur(title: &str) -> u64 {
    150_000 + title.bytes().map(|b| b as u64 * 37).sum::<u64>() % 90_000
}

fn catalog_album(tag: &str, who: &ProviderArtistRef, title: &str, songs: &[&str]) -> ProviderAlbum {
    ProviderAlbum {
        id: format!("{tag}-conf"),
        title: title.into(),
        artists: vec![who.clone()],
        track_count: Some(songs.len() as u32),
        artwork: cover(),
        tracks: Some(
            songs
                .iter()
                .enumerate()
                .map(|(i, t)| ProviderTrack {
                    id: format!("{tag}-conf-{i}"),
                    title: (*t).into(),
                    artists: vec![who.clone()],
                    duration_ms: Some(dur(t)),
                    track_number: Some(i as u32 + 1),
                    disc_number: Some(1),
                    ..Default::default()
                })
                .collect(),
        ),
        ..Default::default()
    }
}

fn offer(rt: &ScriptRt, plugin: &str, a: ProviderAlbum) {
    script(rt, plugin, a.clone());
    rt.found
        .lock()
        .unwrap()
        .insert(plugin.into(), vec![ProviderAlbum { tracks: None, ..a }]);
}

const CONF: [&str; 5] = [
    "Aurora Walk",
    "Brass Tide",
    "Cedar Moon",
    "Dusk Harbour",
    "Ember Gate",
];

/// A source album holding three of the five songs, scrambled.
async fn conf_source(
    c: &CatalogService,
    rt: &ScriptRt,
    who: &ProviderArtistRef,
    title: &str,
) -> Album {
    let held = [CONF[4], CONF[0], CONF[2]];
    let source = ProviderAlbum {
        id: "yt-conf".into(),
        title: title.into(),
        artists: vec![who.clone()],
        track_count: Some(3),
        artwork: cover(),
        tracks: Some(
            held.iter()
                .enumerate()
                .map(|(i, t)| ProviderTrack {
                    id: format!("src-conf-{i}"),
                    title: (*t).into(),
                    artists: vec![who.clone()],
                    duration_ms: Some(dur(t)),
                    ..Default::default()
                })
                .collect(),
        ),
        ..Default::default()
    };
    script(rt, SRC, source.clone());
    c.ingest_album(SRC, &source).await.unwrap()
}

async fn choice(b: &FakeBundle, id: &SereneId) -> serde_json::Value {
    b.store
        .device_setting(&format!("album.edition.{id}"))
        .await
        .unwrap()
        .expect("the choice is kept")
}

async fn linked_plugins(b: &FakeBundle, id: &SereneId) -> Vec<String> {
    b.store
        .provider_links(EntityType::Album, id)
        .await
        .unwrap()
        .into_iter()
        .map(|l| l.plugin_id)
        .collect()
}

#[tokio::test]
async fn two_catalogs_agree_and_the_third_differs() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band One");
    let title = "Agreement One";
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    offer(&rt, IT, catalog_album("mb", &who, title, &CONF));
    // iTunes lists the middle songs in another order.
    let other = [CONF[0], CONF[2], CONF[1], CONF[3], CONF[4]];
    offer(&rt, ITU, catalog_album("it", &who, title, &other));
    let a = conf_source(&c, &rt, &who, title).await;
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    assert_eq!(choice(&b, &a.id).await["confirmed"], "yes");
    assert!(!linked_plugins(&b, &a.id).await.contains(&ITU.to_string()));
}

/// Deezer's own album answer lists the songs in album order with no track
/// numbers: the list position is the order, and the songs are numbered 1..N
/// over the wrong numbers a source gave.
#[tokio::test]
async fn an_edition_without_numbers_orders_by_its_list() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Six");
    let title = "Agreement Six";
    let mut dz = catalog_album("dz", &who, title, &CONF);
    for t in dz.tracks.iter_mut().flatten() {
        t.track_number = None;
        t.disc_number = None;
    }
    offer(&rt, DZ, dz);
    // The source numbers its three songs the wrong way round.
    let held = [CONF[4], CONF[0], CONF[2]];
    let source = ProviderAlbum {
        id: "yt-nonum".into(),
        title: title.into(),
        artists: vec![who.clone()],
        track_count: Some(3),
        artwork: cover(),
        tracks: Some(
            held.iter()
                .enumerate()
                .map(|(i, t)| ProviderTrack {
                    id: format!("src-nonum-{i}"),
                    title: (*t).into(),
                    artists: vec![who.clone()],
                    duration_ms: Some(dur(t)),
                    track_number: Some(i as u32 + 1),
                    ..Default::default()
                })
                .collect(),
        ),
        ..Default::default()
    };
    script(&rt, SRC, source.clone());
    let a = c.ingest_album(SRC, &source).await.unwrap();
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    let nums: Vec<Option<u32>> = d.tracks.iter().map(|t| t.track_number).collect();
    assert_eq!(nums, (1..=5).map(Some).collect::<Vec<_>>());
    // Stored, so a later open (a new session) reads the same order.
    let stored: Vec<Option<u32>> = {
        let mut v = b.store.album_tracks(&a.id).await.unwrap();
        v.sort_by_key(|t| t.track_number);
        v.iter().map(|t| t.track_number).collect()
    };
    assert_eq!(stored, nums);
}

#[tokio::test]
async fn a_lone_catalog_is_used_as_single() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Two");
    let title = "Agreement Two";
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    let a = conf_source(&c, &rt, &who, title).await;
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    assert_eq!(choice(&b, &a.id).await["confirmed"], "single");
}

#[tokio::test]
async fn a_three_way_split_takes_the_edition_matching_most_held_songs() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Three");
    let title = "Agreement Three";
    // Held: Ember Gate, Aurora Walk, Cedar Moon.
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    let no_last = [CONF[0], CONF[1], CONF[2], CONF[3]];
    offer(&rt, IT, catalog_album("mb", &who, title, &no_last));
    let rev_no_first = [CONF[4], CONF[3], CONF[2], CONF[1]];
    offer(&rt, ITU, catalog_album("it", &who, title, &rev_no_first));
    let a = conf_source(&c, &rt, &who, title).await;
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    let ch = choice(&b, &a.id).await;
    assert_eq!(ch["confirmed"], "split");
    assert_eq!(ch["plugin"], DZ);
}

#[tokio::test]
async fn a_catalog_that_times_out_is_absent_not_a_disagreement() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Four");
    let title = "Agreement Four";
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    offer(&rt, IT, catalog_album("mb", &who, title, &CONF));
    offer(&rt, ITU, catalog_album("it", &who, title, &CONF[..3]));
    rt.timing_out.lock().unwrap().insert(ITU.into());
    let a = conf_source(&c, &rt, &who, title).await;
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    assert_eq!(choice(&b, &a.id).await["confirmed"], "yes");
}

/// An album with no provider link at all (as a synced or downloaded one can
/// be) and numbered songs is searched in the catalogs on open.
#[tokio::test]
async fn an_album_with_no_link_and_numbered_songs_is_searched_and_ordered() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Five");
    let title = "Agreement Five";
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    // Songs stored on their own, then put on an album row that has no link.
    let held = [CONF[2], CONF[0], CONF[4]];
    let mut stored = Vec::new();
    for t in held {
        let tr = c
            .ingest_track(&ProviderTrackRef {
                plugin_id: SRC.into(),
                track: ProviderTrack {
                    id: format!("src-bare-{t}"),
                    title: t.into(),
                    artists: vec![who.clone()],
                    duration_ms: Some(dur(t)),
                    ..Default::default()
                },
            })
            .await
            .unwrap();
        stored.push(tr);
    }
    let now = now_ms();
    let a = Album {
        id: SereneId::new(),
        title: title.into(),
        artist_display: "Conf Band Five".into(),
        artists: stored[0].artists.clone(),
        created_at: now,
        updated_at: now,
        ..Default::default()
    };
    b.store.upsert_album(&a).await.unwrap();
    for (i, mut tr) in stored.into_iter().enumerate() {
        tr.album_id = Some(a.id.clone());
        tr.track_number = Some(i as u32 + 1);
        b.store.upsert_track(&tr).await.unwrap();
    }
    assert!(linked_plugins(&b, &a.id).await.is_empty());
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert!(
        rt.album_searches.load(SeqCst) > 0,
        "the catalogs were searched"
    );
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    assert!(linked_plugins(&b, &a.id).await.contains(&DZ.to_string()));
}

/// Mr. Morale state: the edition's songs are stored on another row of the same
/// release (another edition id); opening the album brings them all onto it.
#[tokio::test]
async fn songs_stored_on_a_second_row_of_the_release_come_onto_the_album() {
    let (c, b, rt) = setup();
    let who = credit("Gen Doubler");
    let title = "Twice Steps";
    // The other row holds four songs, from another Deezer id.
    let other = ProviderAlbum {
        id: "dz-y".into(),
        ..catalog_album("dzy", &who, title, &CONF[..4])
    };
    let row_b = c.ingest_album(DZ, &other).await.unwrap();
    assert_eq!(b.store.album_tracks(&row_b.id).await.unwrap().len(), 4);
    // The album that gets opened: no songs, linked to the edition's own id.
    let now = now_ms();
    let row_a = Album {
        id: SereneId::new(),
        title: title.into(),
        artist_display: "Gen Doubler".into(),
        artists: row_b.artists.clone(),
        track_count: Some(5),
        created_at: now,
        updated_at: now,
        ..Default::default()
    };
    b.store.upsert_album(&row_a).await.unwrap();
    let x = catalog_album("dzx", &who, title, &CONF);
    b.store
        .link_provider(&ProviderLink {
            entity_type: EntityType::Album,
            plugin_id: DZ.into(),
            provider_ref: x.id.clone(),
            entity_id: row_a.id.clone(),
            match_method: MatchMethod::Fuzzy,
            confidence: 0.9,
        })
        .await
        .unwrap();
    b.store
        .put_provider_data(
            EntityType::Album,
            DZ,
            &x.id,
            &serde_json::to_value(ProviderAlbum {
                tracks: None,
                ..x.clone()
            })
            .unwrap(),
        )
        .await
        .unwrap();
    script(&rt, DZ, x);
    let d = Catalog::album(&c, &row_a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    assert_eq!(d.album.track_count, Some(5));
}

// --- songs on several releases, covers, one log line per open ---------------

/// A song first stored on a single is listed by an album's edition: the album
/// page shows all of the edition's songs, and the single keeps its song with
/// its own number.
#[tokio::test]
async fn a_song_stored_on_a_single_still_shows_on_the_album() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Seven");
    let title = "Agreement Seven";
    // The single: one song that the album also lists.
    let single = ProviderAlbum {
        id: "dz-single".into(),
        title: "Lone Single Seven".into(),
        artists: vec![who.clone()],
        track_count: Some(1),
        artwork: cover(),
        tracks: Some(vec![ProviderTrack {
            id: "dz-single-0".into(),
            title: CONF[3].into(),
            artists: vec![who.clone()],
            duration_ms: Some(dur(CONF[3])),
            track_number: Some(1),
            disc_number: Some(1),
            ..Default::default()
        }]),
        ..Default::default()
    };
    let single_row = c.ingest_album(DZ, &single).await.unwrap();
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    let a = conf_source(&c, &rt, &who, title).await;
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&d), CONF.map(String::from).to_vec());
    assert_eq!(d.album.track_count, Some(5));
    // The single keeps its song, with its own number.
    let kept = b.store.album_tracks(&single_row.id).await.unwrap();
    assert_eq!(kept.len(), 1);
    assert_eq!(kept[0].title, CONF[3]);
    assert_eq!(kept[0].track_number, Some(1));
    // A later open (and a new session reading the stored choice) agrees.
    let again = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(titles_of(&again), CONF.map(String::from).to_vec());
}

fn with_cover(mut a: ProviderAlbum, url: &str) -> ProviderAlbum {
    a.artwork = vec![Artwork {
        url: url.into(),
        width: Some(1000),
        height: Some(1000),
    }];
    a
}

/// The confirmed edition's cover is the album's, over a source's.
#[tokio::test]
async fn the_confirmed_editions_cover_is_the_albums_cover() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Eight");
    let title = "Agreement Eight";
    offer(
        &rt,
        DZ,
        with_cover(
            catalog_album("dz", &who, title, &CONF),
            "https://img.example/edition.jpg",
        ),
    );
    let a = conf_source(&c, &rt, &who, title).await;
    assert_eq!(
        a.artwork_url.as_deref(),
        Some("https://img.example/amukelani.jpg")
    );
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(
        d.album.artwork_url.as_deref(),
        Some("https://img.example/edition.jpg")
    );
    let stored = b.store.album(&a.id).await.unwrap().unwrap();
    assert_eq!(
        stored.artwork_url.as_deref(),
        Some("https://img.example/edition.jpg")
    );
}

/// A blank cover address counts as no cover: the edition's fills it, also
/// when the catalogs split.
#[tokio::test]
async fn a_blank_cover_is_filled_from_the_edition_even_when_split() {
    let (c, b, rt) = setup();
    let who = credit("Conf Band Nine");
    let title = "Agreement Nine";
    let url = "https://img.example/nine.jpg";
    offer(
        &rt,
        DZ,
        with_cover(catalog_album("dz", &who, title, &CONF), url),
    );
    let no_last = [CONF[0], CONF[1], CONF[2], CONF[3]];
    offer(&rt, IT, catalog_album("mb", &who, title, &no_last));
    let a = conf_source(&c, &rt, &who, title).await;
    let mut row = b.store.album(&a.id).await.unwrap().unwrap();
    row.artwork_url = Some("   ".into());
    b.store.upsert_album(&row).await.unwrap();
    let d = Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(choice(&b, &a.id).await["confirmed"], "split");
    assert_eq!(d.album.artwork_url.as_deref(), Some(url));
}

/// Every open logs exactly one "album edition: open" line: the first (a
/// fetch), a repeat (nothing needed), three at once, and an unknown album.
#[tokio::test]
async fn every_open_logs_exactly_one_line() {
    let (c, _b, rt) = setup();
    let who = credit("Conf Band Ten");
    let title = "Agreement Ten";
    offer(&rt, DZ, catalog_album("dz", &who, title, &CONF));
    let a = conf_source(&c, &rt, &who, title).await;
    assert_eq!(c.open_log_lines(), 0);
    Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(c.open_log_lines(), 1, "first open");
    Catalog::album(&c, &a.id).await.unwrap().unwrap();
    assert_eq!(c.open_log_lines(), 2, "a repeat open");
    let c = Arc::new(c);
    let three = (0..3).map(|_| {
        let c = c.clone();
        let id = a.id.clone();
        async move { Catalog::album(&*c, &id).await.unwrap().unwrap() }
    });
    futures::future::join_all(three).await;
    assert_eq!(c.open_log_lines(), 5, "three at once");
    let none = Catalog::album(&*c, &SereneId::new()).await.unwrap();
    assert!(none.is_none());
    assert_eq!(c.open_log_lines(), 6, "an unknown album");
    // Cover fills and local reads are not opens.
    c.album_for_artwork(&a.id).await.unwrap();
    c.album_local(&a.id).await.unwrap();
    assert_eq!(c.open_log_lines(), 6);
}

/// Deezer and iTunes give the same list: the page does not wait for the slow
/// third catalog, and the catalogs are asked at the same time.
#[tokio::test]
async fn two_catalogs_that_agree_are_enough() {
    let (c, _b, rt) = setup();
    let km = artist();
    let short = edition(SRC, "yt-pl-1", "Amukelani", &km, 4);
    script(&rt, SRC, short.clone());
    for (p, id) in [(DZ, "dz-9"), ("serene.itunes", "it-9"), (IT, "mb-9")] {
        let full = edition(p, id, "Amukelani", &km, 9);
        script(&rt, p, full.clone());
        rt.found.lock().unwrap().insert(p.into(), vec![full]);
    }
    rt.slow.lock().unwrap().insert(IT.into(), 5_000);
    let a = c.ingest_album(SRC, &short).await.unwrap();
    let began = std::time::Instant::now();
    let d = c.album(&a.id).await.unwrap().unwrap();
    assert_eq!(d.tracks.len(), 9);
    assert!(
        began.elapsed() < std::time::Duration::from_secs(2),
        "{:?}",
        began.elapsed()
    );
}

/// Deezer's page of an artist, with `songs` (by number) from the most played down.
fn famous(rt: &ScriptRt, name: &str, songs: &[usize]) {
    let who = ProviderArtistRef {
        name: name.into(),
        ..artist()
    };
    let top = songs.iter().map(|n| ProviderTrack {
        artists: vec![who.clone()],
        ..song(DZ, *n)
    });
    let a = ProviderArtist {
        id: "ar-km".into(),
        name: name.into(),
        top_tracks: Some(top.collect()),
        ..Default::default()
    };
    rt.artists
        .lock()
        .unwrap()
        .insert((DZ.into(), a.id.clone()), a);
}

fn titles(tracks: &[Track]) -> Vec<&str> {
    tracks.iter().map(|t| t.title.as_str()).collect()
}

#[tokio::test]
async fn an_artists_songs_are_in_the_order_the_world_plays_them() {
    let (c, _b, rt) = setup();
    // Songs 0 to 3 are known already, from a source that does not count plays.
    let mut own = Vec::new();
    for n in 0..4 {
        let mut t = song(IT, n);
        t.artists[0].id = Some("it-km".into());
        own.push(
            c.ingest_track(&ProviderTrackRef {
                plugin_id: IT.into(),
                track: t.clone(),
            })
            .await
            .unwrap(),
        );
    }
    famous(&rt, "Kelvin Momo", &[5, 2, 0]);
    let id = own[0].artists[0].artist_id.clone();
    let page = c.artist(&id).await.unwrap().unwrap();
    assert_eq!(
        titles(&page.top_tracks)[..3],
        [NAMES[5], NAMES[2], NAMES[0]]
    );
    assert_eq!(page.top_tracks.len(), 5, "the others follow, none twice");
    assert_eq!(
        page.top_tracks[1].id, own[2].id,
        "the song you have is kept"
    );
    // The order is remembered.
    let calls = rt.artist_calls.load(std::sync::atomic::Ordering::SeqCst);
    let again = c.artist(&id).await.unwrap().unwrap();
    assert_eq!(titles(&again.top_tracks), titles(&page.top_tracks));
    assert_eq!(
        rt.artist_calls.load(std::sync::atomic::Ordering::SeqCst),
        calls
    );
}

#[tokio::test]
async fn an_artist_page_still_opens_when_nobody_knows_what_is_popular() {
    let (c, _b, rt) = setup();
    let mut t = song(IT, 0);
    t.artists[0].id = Some("it-km".into());
    let own = c
        .ingest_track(&ProviderTrackRef {
            plugin_id: IT.into(),
            track: t.clone(),
        })
        .await
        .unwrap();
    let id = own.artists[0].artist_id.clone();
    // Deezer only has someone with a longer name.
    famous(&rt, "Kelvin Momo Tribute", &[5, 2]);
    let page = c.artist(&id).await.unwrap().unwrap();
    assert_eq!(titles(&page.top_tracks), [NAMES[0]]);
    // Deezer does not answer.
    famous(&rt, "Kelvin Momo", &[5, 2]);
    rt.timing_out.lock().unwrap().insert(DZ.into());
    let page = c.artist(&id).await.unwrap().unwrap();
    assert_eq!(titles(&page.top_tracks), [NAMES[0]]);
    // It answers again: not held against it.
    rt.timing_out.lock().unwrap().clear();
    let page = c.artist(&id).await.unwrap().unwrap();
    assert_eq!(titles(&page.top_tracks), [NAMES[5], NAMES[2], NAMES[0]]);
}
