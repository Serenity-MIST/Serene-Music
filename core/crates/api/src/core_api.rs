//! Start-up, version and this device. Used by the splash screen and Settings > About.

use crate::models::{CoreConfig, Device, DeviceInfo};
use crate::{convert, player, state};
use serene_types as st;

/// How long start-up work waits so Home's first screen has the core to itself.
#[derive(Debug, Clone, Copy)]
pub(crate) struct StartDelays {
    /// First mix rebuild, counted from the plugins being ready.
    pub(crate) mix_rebuild: std::time::Duration,
    /// First sync round, counted from `init_core` returning.
    pub(crate) first_sync: std::time::Duration,
}

impl Default for StartDelays {
    fn default() -> Self {
        StartDelays {
            mix_rebuild: crate::changes_api::START_REBUILD_DELAY,
            first_sync: std::time::Duration::from_secs(8),
        }
    }
}

/// Load plugins, then (later) build mixes and start sync, all off the main path.
pub(crate) fn spawn_background(
    bg: std::sync::Arc<state::Core>,
    started: std::time::Instant,
    delays: StartDelays,
) {
    // Background sync when it's set up and signed in; failures only log.
    // Its first round waits so it doesn't compete with Home's first screen.
    let sync_core = bg.clone();
    state::runtime().spawn(async move {
        tokio::time::sleep(delays.first_sync).await;
        // Sync used to start after the plugins loaded; keep that order.
        state::wait_plugins_ready(&sync_core).await;
        let sync = sync_core.services.sync.clone();
        if matches!(sync.config().await, Ok(Some(_))) && matches!(sync.session().await, Ok(Some(_)))
        {
            tracing::info!(
                since_start_ms = started.elapsed().as_millis() as u64,
                "first sync started"
            );
            if let Err(e) = sync.start().await {
                tracing::warn!(error = %e, "sync did not start");
            }
        }
    });
    // Rows pulled from other devices refresh the app screens.
    crate::changes_api::watch_remote_changes(&bg);
    crate::changes_api::keep_artists_single(&bg);
    // Sources that came in by sync have rows but no files: restore them (see wiring).
    let restore = crate::wiring::start_restore_driver(&bg.services);
    state::runtime().spawn(async move {
        let plugins = std::time::Instant::now();
        match bg.services.sources.load_all().await {
            Ok(failed) => {
                for (id, reason) in failed {
                    tracing::warn!(plugin = %id, %reason, "plugin failed to load");
                }
            }
            Err(e) => tracing::warn!(error = %e, "loading plugins failed"),
        }
        if let Some(r) = &restore {
            r.trigger_if_missing().await;
        }
        bg.plugins_ready.send_replace(true);
        tracing::info!(
            ms = plugins.elapsed().as_millis() as u64,
            since_start_ms = started.elapsed().as_millis() as u64,
            "plugins ready"
        );
        // Build any missing or out-of-date mixes (Release Radar needs plugins),
        // a while after start-up.
        crate::changes_api::schedule_mix_rebuild_after(&bg, true, delays.mix_rebuild);
        crate::profile_api::sync_profile(&bg, false).await;
    });
}

/// Where the core writes `core-log.txt`: the app's external files folder,
/// e.g. `<getExternalStorageDirectory()>/logs`. Optional: when never called
/// (or empty) the folder is worked out from `data_dir`. Call before `init_core`.
/// Used by: app start-up (before `init_core`).
#[flutter_rust_bridge::frb(sync)]
pub fn set_log_dir(log_dir: String) {
    crate::logging::set_log_dir(&log_dir);
}

/// Start the core: open the library and register this device. Returns as soon
/// as the database is open; plugins, mixes and sync load in the background.
/// Restores the last queue ("continue where you left off"). Call once at app
/// start, after `RustLib.init()` and before anything else. Calling it again
/// keeps the running core (safe after a Dart hot restart).
/// Used by: app start-up (splash).
pub async fn init_core(config: CoreConfig) -> anyhow::Result<()> {
    let started = state::mark_boot_start();
    let config: st::CoreConfig = config.into();
    crate::logging::init(&config.data_dir);
    let (core, fresh) = state::start(config.clone()).await?;
    if !fresh {
        return Ok(());
    }
    let s = &core.services;
    // Not worth stopping for: without what follows no source and no sync loads.
    if let Err(e) = s
        .library
        .register_device(&config.device_name, config.platform)
        .await
    {
        tracing::warn!(error = %e, "this device was not registered");
    }
    if let Ok(Some(raw)) = s.library.device_setting(state::AUDIO_SETTINGS_KEY).await {
        if let Ok(audio) = crate::settings_api::audio_from_json(&raw) {
            *core.audio.write() = audio;
        }
    }
    // The saved queue is a quick database read; keep it here so the player
    // sees it from its first call.
    let queue_started = std::time::Instant::now();
    player::restore_saved_queue(&core).await;
    tracing::info!(
        ms = queue_started.elapsed().as_millis() as u64,
        "saved queue restored"
    );
    tracing::info!(ms = started.elapsed().as_millis() as u64, "core started");
    // Everything below runs in the background so the first frame never waits
    // on it. Calls that need plugins wait on `plugins_ready`.
    spawn_background(core.clone(), started, StartDelays::default());
    Ok(())
}

/// true once `init_core` has run. Used by: start-up checks.
#[flutter_rust_bridge::frb(sync)]
pub fn is_core_started() -> bool {
    state::is_started()
}

/// The one place the core's version lives (the workspace version in the frozen
/// `Cargo.toml` stays as it is). Bump it here at each release.
pub(crate) const CORE_VERSION: &str = "1.0.0";

/// The core's version, e.g. "1.0.0". Used by: Settings > About.
#[flutter_rust_bridge::frb(sync)]
pub fn core_version() -> String {
    CORE_VERSION.to_string()
}

/// This install: device id, name, platform and core version.
/// Used by: Settings > About, Stats (device split).
pub async fn device_info() -> anyhow::Result<DeviceInfo> {
    let core = state::core()?;
    Ok(DeviceInfo {
        device_id: core.services.library.device_id().0,
        device_name: core.config.device_name.clone(),
        platform: core.config.platform.into(),
        core_version: CORE_VERSION.to_string(),
    })
}

/// Every device that has used this library (synced). Used by: Settings > Devices.
pub async fn devices() -> anyhow::Result<Vec<Device>> {
    Ok(convert::vec(state::services()?.library.devices().await?))
}

#[cfg(test)]
mod version_tests {
    #[test]
    fn the_core_reports_1_0_0_from_one_place() {
        assert_eq!(super::CORE_VERSION, "1.0.0");
        assert_eq!(super::core_version(), "1.0.0");
    }
}
