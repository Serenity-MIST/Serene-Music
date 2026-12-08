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
    /// Flips to true once the plugins are loaded (they load in the
    /// background after `init_core` returns). See [`wait_plugins_ready`].
    pub(crate) plugins_ready: tokio::sync::watch::Sender<bool>,
    /// The concrete catalog, for the streamed, time-boxed search. `None` in
    /// tests built on fakes (search then falls back to `Catalog::search`).
    pub(crate) search_engine: RwLock<Option<Arc<serene_catalog::CatalogService>>>,
}

/// Is a mix rebuild running, and should it run again when done.
#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct MixRebuild {
    pub(crate) running: bool,
    pub(crate) again: bool,
    pub(crate) full: bool,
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
    /// Position at the last saved playback state (to save every ~15 s).
    pub(crate) last_saved_position_ms: u64,
    /// Streams of the current song the player could not open
    /// (`(plugin_id, source_ref)`); cleared for each new song.
    pub(crate) failed_streams: Vec<(String, String)>,
    /// Failures reported for the current song.
    pub(crate) stream_failures: usize,
    /// Last state the player reported: playing (true) or not.
    pub(crate) playing: bool,
    /// "Repeat this song N more times" (None = off).
    pub(crate) repeat_remaining: Option<u32>,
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
    Ok((core, true))
}

pub(crate) fn new_core(services: Services, config: st::CoreConfig) -> Core {
    let (events, _) = broadcast::channel(256);
    let (changes, _) = broadcast::channel(64);
    Core {
        services,
        config,
        events,
        player_lock: tokio::sync::Mutex::new(()),
        player: Mutex::new(PlayerSession::default()),
        audio: RwLock::new(default_audio_settings()),
        network: RwLock::new(st::NetworkKind::Wifi),
        changes,
        mix_rebuild: Mutex::new(MixRebuild::default()),
        remote_pending: Mutex::new(Default::default()),
        plugins_ready: tokio::sync::watch::channel(false).0,
        search_engine: RwLock::new(None),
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

    /// Tell sync that new outbox rows exist.
    pub(crate) fn changed(&self) {
        self.services.sync.notify_local_change();
    }

    /// Streaming quality for the current network and audio settings.
    pub(crate) fn stream_quality(&self) -> st::StreamQuality {
        let audio = self.audio.read();
        if audio.data_saver {
            return st::StreamQuality::Low;
        }
        match *self.network.read() {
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
}
