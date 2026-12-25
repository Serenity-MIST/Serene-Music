//! The passphrase that encrypts plugin API keys before they sync.
//! Used by Settings > Security and the unlock prompt.

use crate::ai::keys;
use crate::state;
use serene_types as st;
use serene_types::traits::Services;

/// Synced setting holding the key-derivation parameters (see `Secrets`).
const KDF_SETTING: &str = "secrets.kdf";
/// Device setting (never syncs): the key made from the passphrase, encrypted
/// with this phone's own key, so the passphrase is typed once and holds until
/// "Lock now". Never the passphrase itself.
pub(crate) const KEPT: &str = "secrets.kept";

/// Keep this phone unlocked over restarts. Without the phone's own key (secure
/// storage not ready) it stays unlocked for this run only.
async fn keep(s: &Services) {
    let Some(key) = s.secrets.kept_key() else {
        return;
    };
    crate::logging::add_secret(&key);
    let kept = async {
        let sealed = serde_json::to_value(keys::seal(&key)?)?;
        anyhow::Ok(s.library.set_device_setting(KEPT, &sealed).await?)
    };
    if kept.await.is_err() {
        tracing::warn!("unlocked for this run only: the phone's secure storage isn't ready");
        // Whatever is there was made by an older passphrase.
        let _ = drop_kept(s).await;
    }
}

async fn drop_kept(s: &Services) -> anyhow::Result<()> {
    if s.library
        .device_setting(KEPT)
        .await?
        .is_some_and(|v| !v.is_null())
    {
        s.library
            .set_device_setting(KEPT, &serde_json::Value::Null)
            .await?;
    }
    Ok(())
}

/// Lock this phone and forget what it kept.
pub(crate) async fn forget(s: &Services) -> anyhow::Result<()> {
    s.secrets.lock();
    drop_kept(s).await
}

/// Unlock with what this phone kept. A key that no longer fits (the passphrase
/// was changed on another device) is dropped: locked, and asked for again.
pub(crate) async fn recall(s: &Services) -> anyhow::Result<()> {
    if s.secrets.is_unlocked() {
        return Ok(());
    }
    let Some(sealed) = s
        .library
        .device_setting(KEPT)
        .await?
        .filter(|v| !v.is_null())
    else {
        return Ok(());
    };
    let key = serde_json::from_value(sealed)
        .ok()
        .and_then(|k| keys::open(&k));
    if let Some(key) = &key {
        crate::logging::add_secret(key);
        if s.secrets.unlock_with_kept_key(key).await? {
            reload_plugins_with_keys(s).await;
            return Ok(());
        }
    }
    tracing::info!("the passphrase is needed again on this device");
    drop_kept(s).await
}

/// Unlocked, with the passphrase as it is now?
pub(crate) async fn unlocked(s: &Services) -> anyhow::Result<bool> {
    let was = s.secrets.is_unlocked();
    let now = s.secrets.check_unlocked().await?;
    if was && !now {
        tracing::info!("the passphrase was changed on another device");
        drop_kept(s).await?;
    }
    Ok(now)
}

/// Plugins that have a saved key started without it: start them again.
async fn reload_plugins_with_keys(s: &Services) {
    let any = async {
        for p in s.plugin_store.plugins().await? {
            let settings = s.plugin_store.plugin_settings(&p.manifest.id).await?;
            if settings.values().any(|(_, secret)| *secret) {
                return anyhow::Ok(true);
            }
        }
        Ok(false)
    };
    if any.await.unwrap_or(true) {
        if let Err(e) = s.sources.load_all().await {
            tracing::warn!(error = %e, "reloading plugins after unlock failed");
        }
    }
}

/// true if a passphrase has been set up (on any of your devices).
/// Used by: Settings > Security, plugin settings (secret fields).
pub async fn secrets_set_up() -> anyhow::Result<bool> {
    Ok(state::services()?.secrets.is_set_up().await?)
}

/// First-time set-up of the passphrase (8+ characters); unlocks straight away.
/// Used by: Settings > Security "Set passphrase".
pub async fn set_up_secrets(passphrase: String) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services.secrets.set_up(&passphrase).await?;
    keep(&core.services).await;
    core.sync_soon();
    Ok(())
}

/// Unlock with the passphrase on this device ("could not decrypt" if wrong)
/// until [`lock_secrets`], also over restarts,
/// then reload plugins so they get their API keys. Used by: unlock prompt.
pub async fn unlock_secrets(passphrase: String) -> anyhow::Result<()> {
    let s = state::services()?;
    s.secrets.unlock(&passphrase).await?;
    keep(&s).await;
    if let Err(e) = s.sources.load_all().await {
        tracing::warn!(error = %e, "reloading plugins after unlock failed");
    }
    // This phone keeps its own copy of the account's AI keys from now on.
    if let Err(e) = crate::ai::keys::keep_copies(&s).await {
        tracing::warn!(error = %e, "keeping the AI keys on this phone failed");
    }
    Ok(())
}

/// Forget the key on this device (plugins keep running with what they have
/// until reloaded). Used by: Settings > Security "Lock".
pub async fn lock_secrets() -> anyhow::Result<()> {
    forget(&state::services()?).await
}

/// true if unlocked on this device. Used by: Settings > Security, plugin settings.
pub async fn secrets_unlocked() -> anyhow::Result<bool> {
    unlocked(&state::services()?).await
}

/// Change the passphrase and re-encrypt every stored API key with it.
/// Used by: Settings > Security "Change passphrase".
pub async fn change_passphrase(
    old_passphrase: String,
    new_passphrase: String,
) -> anyhow::Result<()> {
    let core = state::core()?;
    let s = &core.services;
    let old_params: st::KdfParams = match s.library.setting(KDF_SETTING).await? {
        Some(v) => serde_json::from_value(v)
            .map_err(|e| anyhow::anyhow!("storage error: bad {KDF_SETTING} setting: {e}"))?,
        None => anyhow::bail!("invalid input: no passphrase has been set up yet"),
    };
    s.secrets
        .change_passphrase(&old_passphrase, &new_passphrase)
        .await?;
    keep(s).await;
    for plugin in s.plugin_store.plugins().await? {
        let pid = plugin.manifest.id;
        for (key, (value, is_secret)) in s.plugin_store.plugin_settings(&pid).await? {
            if !is_secret {
                continue;
            }
            let Ok(blob) = serde_json::from_value::<st::EncryptedBlob>(value) else {
                tracing::warn!(plugin = %pid, %key, "secret setting is not an encrypted blob; left as is");
                continue;
            };
            // One the old passphrase never opened must not stop the others.
            let fresh = match s.secrets.reencrypt(&blob, &old_params, &old_passphrase) {
                Ok(b) => b,
                Err(e) => {
                    tracing::warn!(plugin = %pid, %key, error = %e, "a saved key stays under its old passphrase");
                    continue;
                }
            };
            s.plugin_store
                .set_plugin_setting(&pid, &key, &serde_json::to_value(&fresh)?, true)
                .await?;
        }
    }
    crate::ai::keys::reencrypt(s, &old_params, &old_passphrase).await?;
    core.sync_soon();
    Ok(())
}
