//! Settings: audio settings (typed), and any other setting as JSON text.
//! Synced settings follow you to every device; device settings stay on this one.

use crate::convert::{json_text, parse_json};
use crate::models::{AudioSettings, PlayOrder, SettingEntry, StreamQuality};
use crate::state::{self, AUDIO_SETTINGS_KEY};
use serde::{Deserialize, Serialize};
use serene_types as st;

/// How [`AudioSettings`] is stored (device setting `audio.settings`).
#[derive(Serialize, Deserialize)]
struct StoredAudio {
    wifi_quality: st::StreamQuality,
    mobile_quality: st::StreamQuality,
    download_quality: st::StreamQuality,
    data_saver: bool,
    normalisation: bool,
    mono: bool,
    balance: f32,
}

pub(crate) fn audio_from_json(v: &serde_json::Value) -> anyhow::Result<AudioSettings> {
    let s: StoredAudio = serde_json::from_value(v.clone())?;
    Ok(AudioSettings {
        wifi_quality: s.wifi_quality.into(),
        mobile_quality: s.mobile_quality.into(),
        download_quality: s.download_quality.into(),
        data_saver: s.data_saver,
        normalisation: s.normalisation,
        mono: s.mono,
        balance: s.balance,
    })
}

fn audio_to_json(a: &AudioSettings) -> serde_json::Value {
    let q = |x: StreamQuality| -> st::StreamQuality { x.into() };
    serde_json::to_value(StoredAudio {
        wifi_quality: q(a.wifi_quality),
        mobile_quality: q(a.mobile_quality),
        download_quality: q(a.download_quality),
        data_saver: a.data_saver,
        normalisation: a.normalisation,
        mono: a.mono,
        balance: a.balance,
    })
    .unwrap_or(serde_json::Value::Null)
}

/// Audio settings for this device: streaming quality on Wi-Fi and mobile
/// data, download quality, data saver, normalisation, mono and balance.
/// Used by: Settings > Audio, the player service (apply on start).
pub async fn audio_settings() -> anyhow::Result<AudioSettings> {
    let core = state::core()?;
    let mut audio = core.audio.read().clone();
    // Download quality lives in the download rules; show the real value.
    if let Ok(rules) = core.services.downloads.rules().await {
        audio.download_quality = rules.quality.into();
    }
    Ok(audio)
}

/// Save audio settings (download quality also goes into the download rules).
/// The next song streams at the new quality; the player applies
/// normalisation/mono/balance itself. Used by: Settings > Audio.
pub async fn set_audio_settings(settings: AudioSettings) -> anyhow::Result<()> {
    let core = state::core()?;
    if !(-1.0..=1.0).contains(&settings.balance) {
        anyhow::bail!("invalid input: balance must be between -1.0 and 1.0");
    }
    let s = &core.services;
    s.library
        .set_device_setting(AUDIO_SETTINGS_KEY, &audio_to_json(&settings))
        .await?;
    let mut rules = s.downloads.rules().await?;
    let wanted: st::StreamQuality = settings.download_quality.into();
    if rules.quality != wanted {
        rules.quality = wanted;
        s.downloads.set_rules(rules).await?;
    }
    *core.audio.write() = settings;
    Ok(())
}

/// One synced setting as JSON text, or None if never set.
/// Used by: any settings screen (e.g. "home.layout").
pub async fn get_setting(key: String) -> anyhow::Result<Option<String>> {
    Ok(state::services()?
        .library
        .setting(&key)
        .await?
        .as_ref()
        .map(json_text))
}

/// Save one synced setting; `value_json` is JSON text, e.g. `"true"` or
/// `"\"dark\""`. Used by: any settings screen.
pub async fn set_setting(key: String, value_json: String) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services
        .library
        .set_setting(&key, &parse_json(&value_json)?)
        .await?;
    core.sync_soon();
    Ok(())
}

/// Every synced setting. Used by: Settings (load all at once), debug screen.
pub async fn all_settings() -> anyhow::Result<Vec<SettingEntry>> {
    let all = state::services()?.library.settings().await?;
    Ok(all
        .into_iter()
        .map(|(key, v)| SettingEntry {
            key,
            value_json: json_text(&v),
        })
        .collect())
}

/// One device-only setting (never synced) as JSON text, or None.
/// Used by: device-specific settings (e.g. "ui.theme_override").
pub async fn get_device_setting(key: String) -> anyhow::Result<Option<String>> {
    Ok(state::services()?
        .library
        .device_setting(&key)
        .await?
        .as_ref()
        .map(json_text))
}

/// Save one device-only setting; `value_json` is JSON text. Used by: device-specific settings.
pub async fn set_device_setting(key: String, value_json: String) -> anyhow::Result<()> {
    let value = parse_json(&value_json)?;
    if key == AUDIO_SETTINGS_KEY {
        // Keep the in-memory copy in step.
        let audio = audio_from_json(&value).map_err(|e| anyhow::anyhow!("invalid input: {e}"))?;
        return set_audio_settings(audio).await;
    }
    let core = state::core()?;
    core.services
        .library
        .set_device_setting(&key, &value)
        .await?;
    if key == PLAY_ORDER_KEY {
        core.prepared.lock().clear();
    }
    Ok(())
}

/// Device setting key for the play order.
pub(crate) const PLAY_ORDER_KEY: &str = "playback.play_order";

/// Where songs play from when they exist both on the phone and online. A
/// device-only setting; phone first when never set.
/// Used by: Settings > Play order.
pub async fn play_order() -> anyhow::Result<PlayOrder> {
    let v = state::services()?
        .library
        .device_setting(PLAY_ORDER_KEY)
        .await?;
    Ok(match v.as_ref().and_then(|v| v.as_str()) {
        Some("online_first") => PlayOrder::OnlineFirst,
        _ => PlayOrder::PhoneFirst,
    })
}

/// Save the play order for this device. Streams prepared under the old order
/// are dropped. Used by: Settings > Play order.
pub async fn set_play_order(order: PlayOrder) -> anyhow::Result<()> {
    let core = state::core()?;
    let text = match order {
        PlayOrder::PhoneFirst => "phone_first",
        PlayOrder::OnlineFirst => "online_first",
    };
    core.services
        .library
        .set_device_setting(PLAY_ORDER_KEY, &serde_json::json!(text))
        .await?;
    core.prepared.lock().clear();
    Ok(())
}
