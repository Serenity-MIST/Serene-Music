//! Global core state: the module services, the playback-event channel, the
//! player session (current listen, private session, sleep timer) and a small
//! tokio runtime for background work (event forwarding, sleep timer).
//!
//! Nothing here is exposed to Dart (all items are `pub(crate)`).

use crate::models as m;
use parking_lot::{Mutex, RwLock};
use serene_types as st;
use serene_types::traits::Services;
use std::sync::{Arc, OnceLock};
use tokio::sync::broadcast;

/// Error text when the app calls something before `init_core`.
pub(crate) const NOT_STARTED: &str = "The Serene core is not started yet: call init_core first.";

/// Device setting key for [`m::AudioSettings`].
pub(crate) const AUDIO_SETTINGS_KEY: &str = "audio.settings";

/// Everything the api holds once started.
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct Core {
    pub(crate) services: Services,
    pub(crate) config: st::CoreConfig,
    /// Playback updates to every `playback_events` subscriber.
    pub(crate) events: broadcast::Sender<m::PlaybackUpdate>,
    /// Serialises queue transitions (next/previous/play/...) so two quick
    /// taps can't interleave.
    pub(crate) player_lock: tokio::sync::Mutex<()>,
    /// Bumped by every play the person asks for (a tap, next, previous), so
    /// loading the song from last time gives way at once (see
    /// `resume_playback`).
    pub(crate) play_requests: std::sync::atomic::AtomicU64,
    pub(crate) play_request_notify: tokio::sync::Notify,
    /// How many songs are being found to play right now (see `song_load`).
    pub(crate) songs_loading: tokio::sync::watch::Sender<SongsLoading>,
    pub(crate) player: Mutex<PlayerSession>,
    pub(crate) audio: RwLock<m::AudioSettings>,
    /// Last network reported by the app (for streaming quality).
    pub(crate) network: RwLock<st::NetworkKind>,
    /// Library changes to every `library_changes` subscriber.
    pub(crate) changes: broadcast::Sender<crate::changes_api::LibraryChange>,
    /// Background mix rebuild bookkeeping.
    pub(crate) mix_rebuild: Mutex<MixRebuild>,
    /// Tables pulled from other devices, waiting for the debounce to fire.
    pub(crate) remote_pending: Mutex<crate::changes_api::RemotePending>,
    /// Changes made here that the app is not told of yet.
    pub(crate) local_pending: Arc<Mutex<crate::changes_api::LocalPending>>,
    /// Flips to true once the plugins are loaded (they load in the
    /// background after `init_core` returns). See [`wait_plugins_ready`].
    pub(crate) plugins_ready: tokio::sync::watch::Sender<bool>,
    /// The concrete catalog, for the streamed, time-boxed search. `None` in
    /// tests built on fakes (search then falls back to `Catalog::search`).
    pub(crate) search_engine: RwLock<Option<Arc<serene_catalog::CatalogService>>>,
    /// Streams resolved ahead of a tap, the next song and the song just left.
    pub(crate) prepared: Mutex<PreparedStreams>,
    /// Songs with their history, reasons and skip counts of the moments
    /// features (memory only).
    pub(crate) moments: Mutex<crate::moments::MomentsMemory>,
    /// One change at a time to the lists the moments features keep as
    /// settings (each is read, changed and written back).
    pub(crate) moments_write: tokio::sync::Mutex<()>,
    /// Held while the night work or the listening to saved songs runs.
    pub(crate) night_work: tokio::sync::Mutex<()>,
    pub(crate) listening: tokio::sync::Mutex<()>,
    /// See `stats_api`: how often each song and artist was played.
    pub(crate) counted_plays: tokio::sync::Mutex<Option<crate::stats_api::CountedPlays>>,
}

/// Is a mix rebuild running, and should it run again when done.
#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct MixRebuild {
    pub(crate) running: bool,
    /// When the next rebuild starts; None when none is wanted.
    pub(crate) due: Option<tokio::time::Instant>,
    pub(crate) full: bool,
    /// When the last one ended.
    pub(crate) last: Option<tokio::time::Instant>,
    /// Wakes a waiting rebuild when `due` came closer.
    pub(crate) sooner: std::sync::Arc<tokio::sync::Notify>,
}

/// One listen of the current song, finished into a `PlayEvent`.
#[derive(Debug, Clone)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct Listen {
    pub(crate) track_id: st::SereneId,
    pub(crate) started_at: st::UnixMs,
    pub(crate) duration_ms: Option<u64>,
    pub(crate) plugin_id: Option<String>,
    pub(crate) context: Option<st::PlayContext>,
    /// Milliseconds actually listened (position advances while playing; seeks don't count).
    pub(crate) listened_ms: u64,
    /// Last reported position.
    pub(crate) last_position_ms: u64,
    /// The relay was told this play counts (30 s heard or half the song).
    pub(crate) relay_told: bool,
}

/// Sleep timer state.
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct SleepState {
    /// Which timer this is (a finished ticker only clears its own timer).
    pub(crate) generation: u64,
    /// Stop at the end of the current song.
    pub(crate) end_of_track: bool,
    /// Ticker task for the minutes timer.
    pub(crate) task: Option<tokio::task::JoinHandle<()>>,
}

#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct PlayerSession {
    pub(crate) current_stream: Option<st::ResolvedStream>,
    pub(crate) listen: Option<Listen>,
    pub(crate) private_session: bool,
    pub(crate) sleep: Option<SleepState>,
    /// The play request being answered (set by [`Core::lock_for_tap`]).
    pub(crate) tap: Option<u64>,
    /// The next song the player was given and holds.
    pub(crate) preloaded: Option<st::SereneId>,
    /// The song waits for the connection to come back.
    pub(crate) waiting_for_network: bool,
    /// Position at the last saved playback state (to save every minute).
    pub(crate) last_saved_position_ms: u64,
    /// Streams of the current song the player could not open
    /// (`(plugin_id, source_ref)`); cleared for each new song.
    pub(crate) failed_streams: Vec<(String, String)>,
    /// Phone copies of the current song already retried once after a player
    /// error (`(plugin_id, source_ref)`); cleared for each new song.
    pub(crate) local_retried: Vec<(String, String)>,
    /// Failures reported for the current song.
    pub(crate) stream_failures: usize,
    /// Songs in a row skipped because no source could play them; back to 0
    /// once any song is heard.
    pub(crate) unplayable_in_a_row: usize,
    /// Last state the player reported: playing (true) or not.
    pub(crate) playing: bool,
    /// "Repeat this song N more times" (None = off).
    pub(crate) repeat_remaining: Option<u32>,
}

/// Most songs kept in the prepared-stream cache.
const PREPARED_MAX: usize = 32;
/// A prepared stream older than this is not used.
const PREPARED_MAX_AGE: std::time::Duration = std::time::Duration::from_secs(600);
/// A prepared stream that expires within this many ms is not used.
const PREPARED_EXPIRY_MARGIN_MS: i64 = 60_000;

/// One song's prepared stream: finished, or still being resolved.
#[derive(Clone)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct Prepared {
    /// Set once the stream is resolved. Failures are never stored.
    pub(crate) cell: Arc<tokio::sync::OnceCell<st::ResolvedStream>>,
    /// The streaming quality it was resolved for.
    pub(crate) quality: st::StreamQuality,
    pub(crate) made: std::time::Instant,
}

impl Prepared {
    pub(crate) fn new(quality: st::StreamQuality) -> Self {
        Prepared {
            cell: Arc::new(tokio::sync::OnceCell::new()),
            quality,
            made: std::time::Instant::now(),
        }
    }

    /// A finished entry holding `stream`.
    pub(crate) fn finished(stream: st::ResolvedStream) -> Self {
        let quality = stream.quality;
        Prepared {
            cell: Arc::new(tokio::sync::OnceCell::new_with(Some(stream))),
            quality,
            made: std::time::Instant::now(),
        }
    }

    /// Right quality and young enough (a stream still being resolved counts).
    pub(crate) fn fresh_for(&self, quality: st::StreamQuality) -> bool {
        self.quality == quality && self.made.elapsed() < PREPARED_MAX_AGE
    }

    /// A finished stream that is still safe to start: its link is not about
    /// to expire.
    pub(crate) fn usable_stream(&self) -> Option<st::ResolvedStream> {
        self.cell
            .get()
            .filter(|s| !s.expires_within(st::now_ms(), PREPARED_EXPIRY_MARGIN_MS))
            .cloned()
    }
}

/// Streams resolved ahead of the tap (song id to stream), newest last.
#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct PreparedStreams {
    map: std::collections::HashMap<st::SereneId, Prepared>,
    order: std::collections::VecDeque<st::SereneId>,
}

impl PreparedStreams {
    fn forget_order(&mut self, id: &st::SereneId) {
        self.order.retain(|o| o != id);
    }

    /// Store `entry` for `id`, dropping the oldest entries past the limit.
    pub(crate) fn insert(&mut self, id: st::SereneId, entry: Prepared) {
        self.forget_order(&id);
        self.order.push_back(id.clone());
        self.map.insert(id, entry);
        while self.order.len() > PREPARED_MAX {
            if let Some(old) = self.order.pop_front() {
                self.map.remove(&old);
            }
        }
    }

    /// The entry for `id` when it is still worth using for `quality`; an
    /// entry that is stale, of another quality or about to expire is dropped.
    pub(crate) fn get_fresh(
        &mut self,
        id: &st::SereneId,
        quality: st::StreamQuality,
    ) -> Option<Prepared> {
        let e = self.map.get(id)?;
        let ok = e.fresh_for(quality) && (e.cell.get().is_none() || e.usable_stream().is_some());
        if ok {
            return Some(e.clone());
        }
        self.remove(id);
        None
    }

    /// Like [`PreparedStreams::get_fresh`], and removes it from the cache.
    pub(crate) fn take_fresh(
        &mut self,
        id: &st::SereneId,
        quality: st::StreamQuality,
    ) -> Option<Prepared> {
        let e = self.get_fresh(id, quality)?;
        self.remove(id);
        Some(e)
    }

    pub(crate) fn remove(&mut self, id: &st::SereneId) {
        self.map.remove(id);
        self.forget_order(id);
    }

    /// Remove `id`'s entry only if it is still the one holding `cell` (a newer
    /// entry made since is left alone). Used to never keep a failed resolve.
    pub(crate) fn remove_if_same(
        &mut self,
        id: &st::SereneId,
        cell: &Arc<tokio::sync::OnceCell<st::ResolvedStream>>,
    ) {
        if self.map.get(id).is_some_and(|e| Arc::ptr_eq(&e.cell, cell)) {
            self.remove(id);
        }
    }

    /// A loudness was just stored for `id`: a finished entry carries it from
    /// now on (and keeps its age); one still being resolved is dropped, as it
    /// may have read the song before the value was stored.
    pub(crate) fn set_loudness(&mut self, id: &st::SereneId, lufs: f32) {
        let Some(e) = self.map.get(id) else {
            return;
        };
        match e.cell.get() {
            Some(s) => {
                let mut s = s.clone();
                s.loudness_lufs = Some(lufs);
                let made = e.made;
                let mut fresh = Prepared::finished(s);
                fresh.made = made;
                self.map.insert(id.clone(), fresh);
            }
            None => self.remove(id),
        }
    }

    pub(crate) fn clear(&mut self) {
        self.map.clear();
        self.order.clear();
    }
}
static CORE: RwLock<Option<Arc<Core>>> = RwLock::new(None);
static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

/// The started core, or a readable error.
pub(crate) fn core() -> anyhow::Result<Arc<Core>> {
    CORE.read()
        .clone()
        .ok_or_else(|| anyhow::anyhow!(NOT_STARTED))
}

pub(crate) fn is_started() -> bool {
    CORE.read().is_some()
}

/// Shortcut: the services of the started core.
pub(crate) fn services() -> anyhow::Result<Services> {
    Ok(core()?.services.clone())
}

/// The services, after waiting for the plugins to finish loading (they load in
/// the background after start-up). Use this in calls that need plugins.
pub(crate) async fn services_with_plugins() -> anyhow::Result<Services> {
    let core = core()?;
    wait_plugins_ready(&core).await;
    Ok(core.services.clone())
}

/// Worker threads of the background runtime: 4, or fewer on a smaller CPU.
fn worker_threads() -> usize {
    std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(2)
        .clamp(2, 4)
}

/// When `init_core` began (set once); boot log lines show the time since.
static BOOT_START: OnceLock<std::time::Instant> = OnceLock::new();

/// Remember that start-up began now (first call wins).
pub(crate) fn mark_boot_start() -> std::time::Instant {
    *BOOT_START.get_or_init(std::time::Instant::now)
}

/// Milliseconds since `init_core` began (0 if it never did, e.g. in tests).
pub(crate) fn since_start_ms() -> u64 {
    BOOT_START
        .get()
        .map(|t| t.elapsed().as_millis() as u64)
        .unwrap_or(0)
}

/// Runtime for background tasks that outlive one api call.
pub(crate) fn runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(worker_threads())
            .thread_name("serene-api")
            .enable_all()
            .build()
            .expect("could not start the Serene background runtime")
    })
}

pub(crate) fn default_audio_settings() -> m::AudioSettings {
    m::AudioSettings {
        wifi_quality: m::StreamQuality::High,
        mobile_quality: m::StreamQuality::Normal,
        download_quality: m::StreamQuality::High,
        data_saver: false,
        normalisation: true,
        mono: false,
        balance: 0.0,
    }
}

/// Build the services and store them. Returns false if already started (the
/// existing core is kept, so a Dart hot restart doesn't reset playback).
pub(crate) async fn start(config: st::CoreConfig) -> anyhow::Result<(Arc<Core>, bool)> {
    // One start at a time; the database opens outside the CORE lock.
    static STARTING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
    let _guard = STARTING.lock().await;
    if let Some(existing) = CORE.read().clone() {
        return Ok((existing, false));
    }
    let opened = std::time::Instant::now();
    let (services, engine) = crate::wiring::build_services_with_engine(&config).await?;
    tracing::info!(
        ms = opened.elapsed().as_millis() as u64,
        "database open (services built)"
    );
    let core = Arc::new(new_core(services, config));
    *core.search_engine.write() = Some(engine);
    *CORE.write() = Some(core.clone());
    spawn_on_plugins_ready(&core);
    Ok((core, true))
}

/// How long start-up work waits for the plugins before giving up.
const READY_TASK_WAIT: std::time::Duration = std::time::Duration::from_secs(120);

/// Once the plugins are loaded: warm the sources' network paths and prepare
/// the restored current song, both in the background (see
/// [`on_plugins_ready`]). The queue is restored before the plugins start
/// loading, so it is already there.
fn spawn_on_plugins_ready(core: &Arc<Core>) {
    let core = core.clone();
    runtime().spawn(async move {
        let mut rx = core.plugins_ready.subscribe();
        let ready = matches!(
            tokio::time::timeout(READY_TASK_WAIT, rx.wait_for(|r| *r)).await,
            Ok(Ok(_))
        );
        if ready {
            on_plugins_ready(&core).await;
        }
    });
}

/// Pins, snoozes and ratings are each one stored list: read, change and write
/// under this lock, so two quick changes both stay.
pub(crate) static LIST_EDIT: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// The start-up work that needs the plugins. Never fails anything.
pub(crate) async fn on_plugins_ready(core: &Arc<Core>) {
    // A history import left waiting (the app was closed) carries on.
    crate::history_import_api::spawn_linker(core);
    // So does a playlist import, however long it takes.
    let again = core.clone();
    runtime().spawn(async move { crate::playlist_import_api::resume_all(&again).await });
    tokio::join!(warm_sources(core), crate::player::prepare_restored(core));
}

/// Warm every enabled source's network path without calling its JS: resolve
/// the first host of its manifest `domains` and open a pooled TLS connection
/// on the client `host.fetch` uses (a `HEAD`, 5 s limit), so the first real
/// call reuses it. Fire and forget: only logs, never fails.
///
/// Only the real plugin host has a network to warm: with the fakes (tests)
/// there is no concrete source manager and this does nothing.
pub(crate) async fn warm_sources(core: &Core) {
    if crate::wiring::concrete_sources(&core.services.sources).is_none() {
        return;
    }
    let started = std::time::Instant::now();
    let manifests: Vec<st::PluginManifest> = core
        .services
        .runtime
        .loaded()
        .into_iter()
        .filter(|m| m.is_kind(st::PluginKind::Source))
        .collect();
    let reports =
        futures::future::join_all(manifests.iter().map(serene_plugin_host::warm_up)).await;
    let warmed = reports.iter().flatten().filter(|r| r.ok).count();
    tracing::info!(
        "start timing: sources warmed ms={} sources={} connected={warmed}",
        started.elapsed().as_millis(),
        manifests.len()
    );
}

/// [`warm_sources`] in the background: after a source is installed, updated
/// or switched on, so its first use finds the connection open.
pub(crate) fn warm_sources_in_background(core: &Arc<Core>) {
    let core = core.clone();
    runtime().spawn(async move { warm_sources(&core).await });
}

pub(crate) fn new_core(services: Services, config: st::CoreConfig) -> Core {
    let (events, _) = broadcast::channel(256);
    let (changes, _) = broadcast::channel(64);
    Core {
        services,
        config,
        events,
        player_lock: tokio::sync::Mutex::new(()),
        play_requests: std::sync::atomic::AtomicU64::new(0),
        songs_loading: tokio::sync::watch::Sender::default(),
        play_request_notify: tokio::sync::Notify::new(),
        player: Mutex::new(PlayerSession::default()),
        audio: RwLock::new(default_audio_settings()),
        network: RwLock::new(st::NetworkKind::Wifi),
        changes,
        mix_rebuild: Mutex::new(MixRebuild::default()),
        remote_pending: Mutex::new(Default::default()),
        local_pending: Arc::default(),
        plugins_ready: tokio::sync::watch::channel(false).0,
        search_engine: RwLock::new(None),
        prepared: Mutex::new(PreparedStreams::default()),
        moments: Mutex::new(Default::default()),
        moments_write: tokio::sync::Mutex::new(()),
        night_work: tokio::sync::Mutex::new(()),
        counted_plays: tokio::sync::Mutex::new(None),
        listening: tokio::sync::Mutex::new(()),
    }
}

/// How long a call waits for the plugins before trying anyway.
const PLUGINS_WAIT: std::time::Duration = std::time::Duration::from_secs(30);

/// Wait until the plugins have loaded (a few seconds after start-up).
/// Calls that need plugins (search, pages, resolving a song) call this first
/// so they wait instead of failing. Returns at once when already loaded.
pub(crate) async fn wait_plugins_ready(core: &Core) {
    let mut rx = core.plugins_ready.subscribe();
    if *rx.borrow() {
        return;
    }
    let started = std::time::Instant::now();
    let _ = tokio::time::timeout(PLUGINS_WAIT, rx.wait_for(|ready| *ready)).await;
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        "call waited for plugins"
    );
}

/// Tests: replace the core with one built from `services`.
#[cfg(test)]
pub(crate) fn install_for_tests(services: Services, config: st::CoreConfig) -> Arc<Core> {
    let core = Arc::new(new_core(services, config));
    core.plugins_ready.send_replace(true);
    *CORE.write() = Some(core.clone());
    core
}

/// Tests: back to "not started".
#[cfg(test)]
pub(crate) fn uninstall_for_tests() {
    *CORE.write() = None;
}

impl Core {
    /// Send a playback update to every subscriber (none listening is fine).
    pub(crate) fn emit(&self, update: m::PlaybackUpdate) {
        let _ = self.events.send(update);
    }

    /// The library was changed here: the app re-reads it and sync sends it.
    pub(crate) fn changed(&self) {
        self.sync_soon();
        crate::changes_api::library_changed(self);
    }

    /// Only tell sync that new outbox rows exist: nothing a list shows changed
    /// (the place in a song, a saved play, a setting).
    pub(crate) fn sync_soon(&self) {
        self.services.sync.notify_local_change();
    }

    /// Streaming quality for the current network and audio settings.
    pub(crate) fn stream_quality(&self) -> st::StreamQuality {
        let audio = self.audio.read();
        match *self.network.read() {
            // Data saver only matters on mobile data; Wi-Fi keeps its own choice.
            st::NetworkKind::Mobile if audio.data_saver => st::StreamQuality::Low,
            st::NetworkKind::Mobile => audio.mobile_quality.into(),
            _ => audio.wifi_quality.into(),
        }
    }
}

/// A blank playback update of `kind`; set the fields you need.
pub(crate) fn update(kind: m::PlaybackUpdateKind) -> m::PlaybackUpdate {
    m::PlaybackUpdate {
        kind,
        queue: None,
        track: None,
        stream: None,
        position_ms: None,
        autoplay: false,
        sleep_remaining_ms: None,
        sleep_fading: false,
        sleep_end_of_track: false,
        message: None,
    }
}

/// A song just found still needs the signal for its first seconds.
const SONG_CALM: std::time::Duration = if cfg!(test) {
    std::time::Duration::from_millis(3)
} else {
    std::time::Duration::from_secs(3)
};

#[flutter_rust_bridge::frb(ignore)]
/// The songs being found to play now, and when the last one was done.
#[derive(Default)]
pub(crate) struct SongsLoading {
    now: usize,
    last: Option<std::time::Instant>,
}

/// A song being found to play (see [`Core::song_load`]).
pub(crate) struct SongLoad<'a>(&'a tokio::sync::watch::Sender<SongsLoading>);

impl Drop for SongLoad<'_> {
    fn drop(&mut self) {
        self.0.send_modify(|s| {
            s.now -= 1;
            s.last = Some(std::time::Instant::now());
        });
    }
}

impl Core {
    /// The person asked for a song: anything loading the song from last
    /// time stops and lets this through.
    pub(crate) fn note_play_request(&self) -> u64 {
        let n = self
            .play_requests
            .fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        self.play_request_notify.notify_waiters();
        n + 1
    }

    /// Notes a tap and waits for its turn. A tap that came later while this one
    /// waited makes this one give way as soon as it starts loading.
    pub(crate) async fn lock_for_tap(&self) -> tokio::sync::MutexGuard<'_, ()> {
        let tap = self.note_play_request();
        let guard = self.player_lock.lock().await;
        self.player.lock().tap = Some(tap);
        guard
    }

    /// While the answer is kept, imports leave the sources and the signal to
    /// the song being loaded.
    pub(crate) fn song_load(&self) -> SongLoad<'_> {
        self.songs_loading.send_modify(|s| s.now += 1);
        SongLoad(&self.songs_loading)
    }

    /// Resolves once a song starts loading (at once when one is).
    pub(crate) async fn a_song_loads(&self) {
        let _ = self.songs_loading.subscribe().wait_for(|s| s.now > 0).await;
    }

    /// Resolves once no song has been loading for [`SONG_CALM`].
    pub(crate) async fn songs_have_loaded(&self) {
        loop {
            let last = match self
                .songs_loading
                .subscribe()
                .wait_for(|s| s.now == 0)
                .await
            {
                Ok(s) => s.last,
                Err(_) => return,
            };
            let left = last.map_or(std::time::Duration::ZERO, |t| {
                SONG_CALM.saturating_sub(t.elapsed())
            });
            if left.is_zero() {
                return;
            }
            tokio::time::sleep(left).await;
        }
    }

    /// Resolves once a play request newer than `seen` arrives.
    pub(crate) async fn newer_play_request(&self, seen: u64) {
        loop {
            let wake = self.play_request_notify.notified();
            if self.play_requests.load(std::sync::atomic::Ordering::SeqCst) != seen {
                return;
            }
            wake.await;
        }
    }
}

#[cfg(test)]
mod ready_tests {
    use super::*;

    #[tokio::test]
    async fn calls_wait_for_the_plugin_load_then_go() {
        let cfg = st::CoreConfig {
            data_dir: "/d".into(),
            download_dir: "/d/dl".into(),
            cache_dir: "/d/c".into(),
            platform: st::Platform::Android,
            device_name: "Phone".into(),
            country: "GB".into(),
            locale: "en-GB".into(),
        };
        let core = Arc::new(new_core(serene_types::fakes::services(), cfg));
        // Not loaded yet: a call waits.
        let waiting = {
            let c = core.clone();
            tokio::spawn(async move { wait_plugins_ready(&c).await })
        };
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        assert!(!waiting.is_finished());
        // The load finishes: the call goes through, and later calls don't wait.
        core.plugins_ready.send_replace(true);
        tokio::time::timeout(std::time::Duration::from_secs(2), waiting)
            .await
            .expect("woke up")
            .unwrap();
        tokio::time::timeout(
            std::time::Duration::from_millis(50),
            wait_plugins_ready(&core),
        )
        .await
        .expect("no wait once ready");
    }

    #[tokio::test]
    async fn data_saver_only_lowers_quality_on_mobile_data() {
        let cfg = st::CoreConfig {
            data_dir: "/d".into(),
            download_dir: "/d/dl".into(),
            cache_dir: "/d/c".into(),
            platform: st::Platform::Android,
            device_name: "Phone".into(),
            country: "GB".into(),
            locale: "en-GB".into(),
        };
        let core = new_core(serene_types::fakes::services(), cfg);
        {
            let mut a = core.audio.write();
            a.data_saver = true;
            a.wifi_quality = m::StreamQuality::High;
            a.mobile_quality = m::StreamQuality::High;
        }
        *core.network.write() = st::NetworkKind::Wifi;
        assert_eq!(core.stream_quality(), st::StreamQuality::High);
        *core.network.write() = st::NetworkKind::Mobile;
        assert_eq!(core.stream_quality(), st::StreamQuality::Low);
        core.audio.write().data_saver = false;
        assert_eq!(core.stream_quality(), st::StreamQuality::High);
    }
}
