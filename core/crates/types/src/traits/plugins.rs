use crate::*;
use async_trait::async_trait;
use std::collections::BTreeMap;

/// The QuickJS sandbox that runs plugins (crate `plugin-host`, build step A2).
///
/// Must enforce, for every call:
/// - no file/system access; network only through `host.fetch`, HTTPS only, to
///   hosts in `manifest.domains` (exact host, or one leading `*.` label that
///   does not match the bare domain), every redirect hop re-checked;
/// - the manifest's `rateLimit` shared across all calls of that plugin;
/// - the per-call time limit `manifest.effective_timeout_ms()`: a call that
///   runs over is abandoned and returns `PluginErrorCode::Timeout`, and the
///   runtime stays usable (one slow plugin never blocks the others);
/// - 429/503 retried up to twice honouring Retry-After (capped at 5 s);
/// - `host.settings`, `host.cache` (via [`PluginStore`] cache methods),
///   `host.log`, `host.util`, `host.env` exactly as `serene-plugin.d.ts`;
/// - results converted with serde into the `Provider*` types; anything that
///   doesn't fit returns `PluginErrorCode::BadResponse`.
///
/// Calling a function the plugin doesn't `provide` returns
/// `PluginErrorCode::Unsupported` without running JS. Calling an unloaded
/// plugin returns `SereneError::NotFound`. The runtime does not record health;
/// [`SourceManager`] does that around its calls.
#[async_trait]
pub trait PluginRuntime: Send + Sync {
    /// Load (or reload, replacing the old instance) a plugin from its bundle.
    /// Fails with `Plugin{code: Script}` if the module doesn't evaluate, and
    /// `InvalidInput` if `manifest.sdk` isn't supported.
    async fn load(&self, bundle: PluginBundle) -> Result<()>;
    /// Drop a loaded plugin. No-op if it isn't loaded.
    async fn unload(&self, plugin_id: &str) -> Result<()>;
    /// Manifests of every loaded plugin.
    fn loaded(&self) -> Vec<PluginManifest>;
    /// Replace `host.settings` for a loaded plugin (secrets already decrypted).
    async fn update_settings(
        &self,
        plugin_id: &str,
        settings: BTreeMap<String, SettingValue>,
    ) -> Result<()>;

    /// `search(query)`. Missing groups come back as empty vectors.
    async fn search(
        &self,
        plugin_id: &str,
        query: &ProviderSearchQuery,
    ) -> Result<ProviderSearchResults>;
    /// `getTrack(id)`; `Ok(None)` when the plugin returns null.
    async fn get_track(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderTrack>>;
    async fn get_album(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderAlbum>>;
    async fn get_artist(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderArtist>>;
    async fn get_playlist(&self, plugin_id: &str, id: &str) -> Result<Option<ProviderPlaylist>>;
    async fn related(&self, plugin_id: &str, query: &RelatedQuery) -> Result<RelatedResults>;
    /// `resolveStream`; `Ok(None)` when the source can't play it.
    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>>;
    async fn get_lyrics(
        &self,
        plugin_id: &str,
        query: &LyricsQuery,
    ) -> Result<Option<ProviderLyrics>>;
    async fn new_releases(
        &self,
        plugin_id: &str,
        query: &NewReleasesQuery,
    ) -> Result<Vec<ProviderAlbum>>;
    async fn import_playlist(&self, plugin_id: &str, url: &str) -> Result<ImportedPlaylist>;

    /// The newest `limit` `host.log` lines of a plugin (kept in memory, newest last).
    fn recent_logs(&self, plugin_id: &str, limit: usize) -> Vec<PluginLogLine>;
}

/// Repos, installed plugins and source health (crate `sources`, build step A3).
///
/// Owns the plugin files on disk (`<data_dir>/plugins/<id>/...`) and the
/// `repos`/`plugins`/`plugin_settings`/`plugin_files`/`source_health` rows via
/// [`PluginStore`]. Loads plugins into the [`PluginRuntime`]. Secret settings
/// are encrypted with [`Secrets`] before they are stored and decrypted when a
/// plugin is loaded; if secrets are locked the plugin loads without them.
///
/// It is also the **only way other modules call plugins**: `plugins_providing`
/// gives enabled plugins in order, `search_all` asks them in parallel, and
/// callers report each call with `record_call` (health). Falling back to the
/// next plugin is the caller's job (e.g. the matcher tries ranked sources).
#[async_trait]
pub trait SourceManager: Send + Sync {
    // --- repos ---
    /// Fetch `repo.json` at `url` (HTTPS), validate it and save the repo.
    /// Returns the repo; fails with `InvalidInput` for a bad index.
    async fn add_repo(&self, url: &str) -> Result<RepoInfo>;
    /// Remove a repo. Installed plugins stay installed (they just stop updating).
    async fn remove_repo(&self, url: &str) -> Result<()>;
    async fn list_repos(&self) -> Result<Vec<RepoInfo>>;
    /// Re-fetch every enabled repo and list all plugins with update flags.
    async fn refresh_repos(&self) -> Result<Vec<AvailablePlugin>>;
    /// The last fetched list without network.
    async fn available_plugins(&self) -> Result<Vec<AvailablePlugin>>;

    // --- install / update ---
    /// Download every file of `plugin_id` from `repo_url`, check each SHA-256
    /// and size (`HashMismatch` on any difference, nothing installed), write
    /// them, save the plugin row and load it into the runtime.
    async fn install(&self, repo_url: &str, plugin_id: &str) -> Result<InstalledPlugin>;
    /// Install a plugin from a local folder (manifest.json + files), for
    /// development and tests. No hash check.
    async fn install_from_dir(&self, dir: &str) -> Result<InstalledPlugin>;
    /// Update one plugin if its repo lists a higher semver. Returns the new
    /// state, or the unchanged one if already current.
    async fn update(&self, plugin_id: &str) -> Result<InstalledPlugin>;
    /// Update every plugin that has an update. Returns the updated ones.
    async fn update_all(&self) -> Result<Vec<InstalledPlugin>>;
    /// Unload, delete files and tombstone the plugin row.
    async fn uninstall(&self, plugin_id: &str) -> Result<()>;
    async fn set_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()>;
    async fn installed(&self) -> Result<Vec<InstalledPlugin>>;
    /// Load every enabled installed plugin into the runtime (app start).
    /// Returns ids that failed to load, with the reason.
    async fn load_all(&self) -> Result<Vec<(PluginId, String)>>;

    // --- settings ---
    /// Current settings of a plugin; secret values are returned as `"••••"`
    /// placeholders, never in clear text.
    async fn settings(&self, plugin_id: &str) -> Result<BTreeMap<String, SettingValue>>;
    /// Set one setting (encrypting `secret` ones) and push the new settings to the runtime.
    async fn set_setting(&self, plugin_id: &str, key: &str, value: SettingValue) -> Result<()>;

    // --- order and health ---
    /// Enabled source plugins in fallback order: the user's `source_rank`
    /// first, then by health (Working before Slow before Down).
    async fn source_order(&self) -> Result<Vec<PluginId>>;
    /// Save the user's source order (lower index = tried first).
    async fn set_source_order(&self, order: Vec<PluginId>) -> Result<()>;
    /// Enabled plugins that provide `function`, in fallback order (sources by
    /// `source_order`, metadata providers by provider priority default order).
    async fn plugins_providing(&self, function: PluginFunction) -> Result<Vec<PluginId>>;
    /// Health over the last 7 days for every installed plugin.
    async fn health(&self) -> Result<Vec<SourceHealth>>;
    /// Record one call (used by the `call_*` helpers; public for tests).
    async fn record_call(&self, outcome: CallOutcome) -> Result<()>;

    // --- calling plugins (health recorded, errors per plugin) ---
    /// Run `search` on every enabled plugin that provides it (or only
    /// `only` when given), in parallel, each with its own time limit. Returns
    /// one result per plugin: failures don't fail the whole search.
    async fn search_all(
        &self,
        query: &ProviderSearchQuery,
        only: Option<Vec<PluginId>>,
    ) -> Result<Vec<(PluginId, Result<ProviderSearchResults>)>>;
    /// Resolve a stream on one plugin, recording health.
    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>>;
    /// Direct access to the runtime for single calls (get_album, related, ...).
    /// Callers should still report outcomes with [`SourceManager::record_call`].
    fn runtime(&self) -> std::sync::Arc<dyn PluginRuntime>;
}
