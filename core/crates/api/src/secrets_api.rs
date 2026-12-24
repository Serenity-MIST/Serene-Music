//! The passphrase that encrypts plugin API keys before they sync.
//! Used by Settings > Security and the unlock prompt.

use crate::state;
use serene_types as st;

/// Synced setting holding the key-derivation parameters (see `Secrets`).
const KDF_SETTING: &str = "secrets.kdf";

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
    core.changed();
    Ok(())
}

/// Unlock with the passphrase on this device ("could not decrypt" if wrong),
/// then reload plugins so they get their API keys. Used by: unlock prompt.
pub async fn unlock_secrets(passphrase: String) -> anyhow::Result<()> {
    let s = state::services()?;
    s.secrets.unlock(&passphrase).await?;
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
    state::services()?.secrets.lock();
    Ok(())
}

/// true if unlocked on this device. Used by: Settings > Security, plugin settings.
pub async fn secrets_unlocked() -> anyhow::Result<bool> {
    Ok(state::services()?.secrets.is_unlocked())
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
            let fresh = s.secrets.reencrypt(&blob, &old_params, &old_passphrase)?;
            s.plugin_store
                .set_plugin_setting(&pid, &key, &serde_json::to_value(&fresh)?, true)
                .await?;
        }
    }
    crate::ai::keys::reencrypt(s, &old_params, &old_passphrase).await?;
    core.changed();
    Ok(())
}
