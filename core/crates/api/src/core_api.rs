//! Start-up, version and this device. Used by the splash screen and Settings > About.

use crate::models::{CoreConfig, Device, DeviceInfo};
use crate::{convert, player, state};
use serene_types as st;

/// Start the core: open the library, load plugins, register this device and
/// restore the last queue ("continue where you left off"). Call once at app
/// start, after `RustLib.init()` and before anything else. Calling it again
/// keeps the running core (safe after a Dart hot restart).
/// Used by: app start-up (splash).
pub async fn init_core(config: CoreConfig) -> anyhow::Result<()> {
    let started = std::time::Instant::now();
    let config: st::CoreConfig = config.into();
    crate::logging::init(&config.data_dir);
    let (core, fresh) = state::start(config.clone()).await?;
    if !fresh {
        return Ok(());
    }
    let s = &core.services;
    s.library
        .register_device(&config.device_name, config.platform)
        .await?;
    if let Ok(Some(raw)) = s.library.device_setting(state::AUDIO_SETTINGS_KEY).await {
        if let Ok(audio) = crate::settings_api::audio_from_json(&raw) {
            *core.audio.write() = audio;
        }
    }
    match s.sources.load_all().await {
        Ok(failed) => {
            for (id, reason) in failed {
                tracing::warn!(plugin = %id, %reason, "plugin failed to load");
            }
        }
        Err(e) => tracing::warn!(error = %e, "loading plugins failed"),
    }
    player::restore_saved_queue(&core).await;
    tracing::info!(ms = started.elapsed().as_millis() as u64, "core started");
    // Build any missing or out-of-date mixes in the background.
    crate::changes_api::schedule_mix_rebuild(&core, true);
    // Background sync when it's set up and signed in; failures only log.
    let sync = s.sync.clone();
    state::runtime().spawn(async move {
        if matches!(sync.config().await, Ok(Some(_))) && matches!(sync.session().await, Ok(Some(_)))
        {
            if let Err(e) = sync.start().await {
                tracing::warn!(error = %e, "sync did not start");
            }
        }
    });
    Ok(())
}

/// true once `init_core` has run. Used by: start-up checks.
#[flutter_rust_bridge::frb(sync)]
pub fn is_core_started() -> bool {
    state::is_started()
}

/// The core's version, e.g. "0.1.0". Used by: Settings > About.
#[flutter_rust_bridge::frb(sync)]
pub fn core_version() -> String {
    st::CORE_VERSION.to_string()
}

/// This install: device id, name, platform and core version.
/// Used by: Settings > About, Stats (device split).
pub async fn device_info() -> anyhow::Result<DeviceInfo> {
    let core = state::core()?;
    Ok(DeviceInfo {
        device_id: core.services.library.device_id().0,
        device_name: core.config.device_name.clone(),
        platform: core.config.platform.into(),
        core_version: st::CORE_VERSION.to_string(),
    })
}

/// Every device that has used this library (synced). Used by: Settings > Devices.
pub async fn devices() -> anyhow::Result<Vec<Device>> {
    Ok(convert::vec(state::services()?.library.devices().await?))
}
