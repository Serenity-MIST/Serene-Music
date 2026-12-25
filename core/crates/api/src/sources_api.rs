//! Plugin repos, installed plugins, plugin settings, source order, health and
//! logs. Used by Settings > Sources and the plugin pages.

use crate::models::{
    AvailablePlugin, InstalledPlugin, PluginLoadFailure, PluginLogLine, PluginSettingValue,
    RepoInfo, SettingValue, SourceHealth, SourceNeedsKey,
};
use crate::{convert, state};
use serene_types as st;

// --- repos --------------------------------------------------------------

/// Add a plugin repo by its `repo.json` URL (HTTPS). Used by: Sources "Add repo".
pub async fn add_repo(url: String) -> anyhow::Result<RepoInfo> {
    let core = state::core()?;
    let repo = core.services.sources.add_repo(url.trim()).await?;
    core.changed();
    Ok(repo.into())
}

/// Remove a repo (its plugins stay installed but stop updating). Used by: Sources.
pub async fn remove_repo(url: String) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services.sources.remove_repo(&url).await?;
    core.changed();
    Ok(())
}

/// Repos you've added. Used by: Sources.
pub async fn list_repos() -> anyhow::Result<Vec<RepoInfo>> {
    Ok(convert::vec(state::services()?.sources.list_repos().await?))
}

/// Fetch every repo again and list all plugins with update flags. Used by: Sources pull to refresh.
pub async fn refresh_repos() -> anyhow::Result<Vec<AvailablePlugin>> {
    Ok(convert::vec(
        state::services()?.sources.refresh_repos().await?,
    ))
}

/// Plugins the repos offer, from the last fetch (no network). Used by: Sources "Browse".
pub async fn available_plugins() -> anyhow::Result<Vec<AvailablePlugin>> {
    Ok(convert::vec(
        state::services()?.sources.available_plugins().await?,
    ))
}

// --- install / update -----------------------------------------------------

/// Install a plugin from a repo (files are hash-checked). Used by: Sources "Install".
pub async fn install_plugin(
    repo_url: String,
    plugin_id: String,
) -> anyhow::Result<InstalledPlugin> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let p = core.services.sources.install(&repo_url, &plugin_id).await?;
    core.changed();
    state::warm_sources_in_background(&core);
    Ok(p.into())
}

/// Install a plugin from a folder on this device (development only; no
/// hash check). Used by: developer settings.
pub async fn install_plugin_from_folder(path: String) -> anyhow::Result<InstalledPlugin> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let p = core.services.sources.install_from_dir(&path).await?;
    core.changed();
    state::warm_sources_in_background(&core);
    Ok(p.into())
}

/// Update one plugin if its repo has a newer version. Used by: plugin page "Update".
pub async fn update_plugin(plugin_id: String) -> anyhow::Result<InstalledPlugin> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let p = core.services.sources.update(&plugin_id).await?;
    core.changed();
    state::warm_sources_in_background(&core);
    Ok(p.into())
}

/// Update every plugin that has an update; returns the updated ones. Used by: Sources "Update all".
pub async fn update_all_plugins() -> anyhow::Result<Vec<InstalledPlugin>> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let updated = core.services.sources.update_all().await?;
    core.changed();
    state::warm_sources_in_background(&core);
    Ok(convert::vec(updated))
}

/// Uninstall a plugin. Used by: plugin page "Remove".
pub async fn uninstall_plugin(plugin_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    core.services.sources.uninstall(&plugin_id).await?;
    core.changed();
    Ok(())
}

/// Turn a plugin on or off. Used by: Sources list switch.
pub async fn set_plugin_enabled(plugin_id: String, enabled: bool) -> anyhow::Result<()> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    core.services
        .sources
        .set_enabled(&plugin_id, enabled)
        .await?;
    core.prepared.lock().clear();
    core.changed();
    if enabled {
        state::warm_sources_in_background(&core);
    }
    Ok(())
}

/// Installed plugins. Used by: Sources list.
pub async fn installed_plugins() -> anyhow::Result<Vec<InstalledPlugin>> {
    Ok(convert::vec(state::services()?.sources.installed().await?))
}

/// Load every enabled plugin again (e.g. after unlocking secrets); returns
/// the ones that failed and why. Used by: Sources "Reload".
pub async fn reload_plugins() -> anyhow::Result<Vec<PluginLoadFailure>> {
    let core = state::core()?;
    let failed = core.services.sources.load_all().await?;
    state::warm_sources_in_background(&core);
    Ok(failed
        .into_iter()
        .map(|(plugin_id, reason)| PluginLoadFailure { plugin_id, reason })
        .collect())
}

// --- settings ---------------------------------------------------------------

/// A plugin's current settings (secret ones come back as "••••"; the
/// declared settings are in `InstalledPlugin.settings`). Used by: plugin settings page.
pub async fn plugin_settings(plugin_id: String) -> anyhow::Result<Vec<PluginSettingValue>> {
    let values = state::services()?.sources.settings(&plugin_id).await?;
    Ok(values
        .into_iter()
        .map(|(key, value)| PluginSettingValue {
            key,
            value: value.into(),
        })
        .collect())
}

/// Change one plugin setting (secret ones are encrypted with your
/// passphrase first; fails with "secrets are locked" until unlocked).
/// Used by: plugin settings page.
pub async fn set_plugin_setting(
    plugin_id: String,
    key: String,
    value: SettingValue,
) -> anyhow::Result<()> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let value: st::SettingValue = value.try_into()?;
    core.services
        .sources
        .set_setting(&plugin_id, &key, value)
        .await?;
    core.changed();
    Ok(())
}

// --- order, health, logs ----------------------------------------------------

/// Enabled sources in the order they're tried. Used by: Sources "Order".
pub async fn source_order() -> anyhow::Result<Vec<String>> {
    Ok(state::services_with_plugins()
        .await?
        .sources
        .source_order()
        .await?)
}

/// Save the order sources are tried in (first = tried first). Used by: Sources "Order" (drag).
pub async fn set_source_order(plugin_ids: Vec<String>) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services.sources.set_source_order(plugin_ids).await?;
    // Links got ready in the old order.
    core.prepared.lock().clear();
    core.changed();
    Ok(())
}

/// Health of every installed plugin over the last 2 days. Stream attempts
/// weigh most: a source whose recent streams all fail is "Down" however good
/// its searches are; "not implemented" answers never count. Used by: Sources list (health dots).
pub async fn source_health() -> anyhow::Result<Vec<SourceHealth>> {
    Ok(convert::vec(state::services()?.sources.health().await?))
}

/// Enabled or not, plugins that need a required setting (like the Last.fm
/// "apiKey") filled in. They are not called until it is; show "Needs a key"
/// and name the field. Empty when none. Used by: Sources list, plugin page.
pub async fn sources_needing_key() -> anyhow::Result<Vec<SourceNeedsKey>> {
    let s = state::services()?;
    let mut out = Vec::new();
    if let Some(c) = crate::wiring::concrete_sources(&s.sources) {
        for p in s.sources.installed().await? {
            if let Ok(Some(m)) = c.missing_required_setting(&p.manifest.id).await {
                out.push(SourceNeedsKey {
                    plugin_id: p.manifest.id,
                    key: m.key,
                    label: m.label,
                });
            }
        }
    }
    Ok(out)
}

/// The newest `limit` log lines of a plugin (0 = 200), oldest first.
/// Used by: plugin page "Logs".
pub async fn plugin_logs(plugin_id: String, limit: u32) -> anyhow::Result<Vec<PluginLogLine>> {
    let limit = if limit == 0 { 200 } else { limit as usize };
    Ok(convert::vec(
        state::services()?.runtime.recent_logs(&plugin_id, limit),
    ))
}

/// Enabled sources that are installed (they came in by sync) but whose files
/// are not on this phone yet. They are being downloaded; show them as
/// "Getting your sources", not as errors. Empty when nothing is pending.
/// Refresh when sync reports RemoteChanges for plugins and after a source call
/// fails with a message starting "network error: getting your sources".
/// Used by: Sources list, Search, Home.
pub async fn pending_sources() -> anyhow::Result<Vec<String>> {
    let s = state::services()?;
    match crate::wiring::concrete_sources(&s.sources) {
        Some(c) => Ok(c.pending_restore().await?),
        None => Ok(Vec::new()),
    }
}
