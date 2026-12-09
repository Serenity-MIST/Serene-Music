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
        self.inner.search(p, q).await
    }
    async fn get_track(&self, p: &str, id: &str) -> Result<Option<ProviderTrack>> {
        self.inner.get_track(p, id).await
    }
    async fn get_album(&self, p: &str, id: &str) -> Result<Option<ProviderAlbum>> {
        let hit = self.albums.lock().unwrap().get(&(p.into(), id.into())).cloned();
        match hit {
            Some(a) => Ok(Some(a)),
            None => self.inner.get_album(p, id).await,
        }
    }
    async fn get_artist(&self, p: &str, id: &str) -> Result<Option<ProviderArtist>> {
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
    "Izono", "Sukakude", "Emaphupeni", "Phumelela", "Amukelani", "Ukuthula", "Impilo",
    "Ubuhle", "Intando", "Ingoma", "Umoya", "Ukuphela",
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
    rt.albums.lock().unwrap().insert((plugin.into(), a.id.clone()), a);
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
    let links = b.store.provider_links(EntityType::Album, &a.id).await.unwrap();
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
