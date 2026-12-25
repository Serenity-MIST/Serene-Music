use crate::health::{health_status, status_rank, stream_adjusted};
use crate::*;
use async_trait::async_trait;
use serene_types::traits::SourceManager;
use std::collections::HashSet;

#[async_trait]
impl SourceManager for Sources {
    async fn add_repo(&self, url: &str) -> Result<RepoInfo> {
        let url = url.trim();
        let index = self.fetch_repo(url).await?;
        let mut info = self.store.add_repo(url, Some(&index.name)).await?;
        info.last_fetched_at = self.fetched_at(url).or(info.last_fetched_at);
        Ok(info)
    }

    async fn remove_repo(&self, url: &str) -> Result<()> {
        self.store.remove_repo(url).await?;
        self.repos_lock().remove(url);
        Ok(())
    }

    async fn list_repos(&self) -> Result<Vec<RepoInfo>> {
        let mut repos = self.store.repos().await?;
        for r in &mut repos {
            r.last_fetched_at = self.fetched_at(&r.url);
        }
        Ok(repos)
    }

    async fn refresh_repos(&self) -> Result<Vec<AvailablePlugin>> {
        let repos: Vec<RepoInfo> = self
            .store
            .repos()
            .await?
            .into_iter()
            .filter(|r| r.enabled)
            .collect();
        let results =
            futures::future::join_all(repos.iter().map(|r| self.fetch_repo(&r.url))).await;
        for (r, res) in repos.iter().zip(results) {
            if let Err(e) = res {
                tracing::warn!("could not refresh {}: {e}", r.url);
            }
        }
        self.available_plugins().await
    }

    async fn available_plugins(&self) -> Result<Vec<AvailablePlugin>> {
        let installed: HashMap<String, String> = self
            .store
            .plugins()
            .await?
            .into_iter()
            .map(|p| (p.manifest.id, p.manifest.version))
            .collect();
        let mut out = Vec::new();
        for repo in self.store.repos().await?.into_iter().filter(|r| r.enabled) {
            let Some(index) = self.cached_index(&repo.url) else {
                continue;
            };
            for entry in index.plugins {
                let iv = installed.get(&entry.id).cloned();
                let update = iv
                    .as_deref()
                    .is_some_and(|v| validate::is_newer(&entry.version, v));
                out.push(AvailablePlugin {
                    repo_url: repo.url.clone(),
                    entry,
                    installed_version: iv,
                    update_available: update,
                });
            }
        }
        Ok(out)
    }

    async fn install(&self, repo_url: &str, plugin_id: &str) -> Result<InstalledPlugin> {
        let repo_url = repo_url.trim();
        let entry_of = |index: RepoIndex| {
            index
                .plugins
                .into_iter()
                .find(|e| e.id == plugin_id)
                .ok_or_else(|| SereneError::NotFound(format!("{plugin_id} is not in {repo_url}")))
        };
        let kept = self.cached_index(repo_url);
        let was_kept = kept.is_some();
        let entry = match kept {
            Some(i) => entry_of(i),
            None => entry_of(self.fetch_repo(repo_url).await?),
        };
        let failed = match &entry {
            Ok(e) => {
                let _g = self.op_lock.lock().await;
                match self.install_entry(repo_url, e).await {
                    Err(e) if was_kept => e,
                    done => return done,
                }
            }
            Err(e) if was_kept => e.clone(),
            Err(e) => return Err(e.clone()),
        };
        // The repo may have been updated since its list was read here: its
        // files then no longer match. Read the list again, once.
        let Ok(fresh) = self.fetch_repo(repo_url).await else {
            return Err(failed);
        };
        let fresh = entry_of(fresh)?;
        if entry.is_ok_and(|e| e == fresh) {
            return Err(failed);
        }
        let _g = self.op_lock.lock().await;
        self.install_entry(repo_url, &fresh).await
    }

    async fn install_from_dir(&self, dir: &str) -> Result<InstalledPlugin> {
        let _g = self.op_lock.lock().await;
        self.install_dir(dir).await
    }

    async fn update(&self, plugin_id: &str) -> Result<InstalledPlugin> {
        let current = self.installed_plugin(plugin_id).await?;
        let Some(repo) = current.repo_url.clone() else {
            return Ok(current);
        };
        let index = self.fresh_or_cached(&repo).await?;
        let _g = self.op_lock.lock().await;
        // Removed meanwhile: it must not come back.
        let current = self.installed_plugin(plugin_id).await?;
        self.update_with(&current, &repo, &index).await
    }

    async fn update_all(&self) -> Result<Vec<InstalledPlugin>> {
        let installed = self.store.plugins().await?;
        let repo_urls: HashSet<String> = installed
            .iter()
            .filter_map(|p| p.repo_url.clone())
            .collect();
        for url in &repo_urls {
            if let Err(e) = self.fetch_repo(url).await {
                tracing::warn!("could not refresh {url}: {e}");
            }
        }
        let _g = self.op_lock.lock().await;
        let mut out = Vec::new();
        let mut failed = None;
        // Read again: one removed meanwhile must not come back.
        for p in self.store.plugins().await? {
            let Some(repo) = p.repo_url.clone() else {
                continue;
            };
            let Some(index) = self.cached_index(&repo) else {
                continue;
            };
            match self.update_with(&p, &repo, &index).await {
                Ok(after) if after.manifest.version != p.manifest.version => out.push(after),
                Ok(_) => {}
                // One that fails doesn't stop the others; it stays listed.
                Err(e) => {
                    tracing::warn!(plugin = %p.manifest.id, error = %e, "plugin not updated");
                    failed = Some(e);
                }
            }
        }
        match failed {
            Some(e) if out.is_empty() => Err(e),
            _ => Ok(out),
        }
    }

    async fn uninstall(&self, plugin_id: &str) -> Result<()> {
        let _g = self.op_lock.lock().await;
        self.installed_plugin(plugin_id).await?;
        self.runtime.unload(plugin_id).await?;
        disk::remove_plugin_dir(&self.data_dir, plugin_id).await?;
        self.store.remove_plugin(plugin_id).await
    }

    async fn set_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()> {
        if enabled {
            // A synced-in source may have no files yet: fetch it first.
            self.ensure_ready(plugin_id).await?;
        }
        let _g = self.op_lock.lock().await;
        let p = self.installed_plugin(plugin_id).await?;
        self.store.set_plugin_enabled(plugin_id, enabled).await?;
        if enabled {
            if let Err(e) = self.load_from_disk(&p.manifest).await {
                let _ = self.store.set_plugin_enabled(plugin_id, p.enabled).await;
                return Err(e);
            }
        } else {
            self.runtime.unload(plugin_id).await?;
        }
        Ok(())
    }

    async fn installed(&self) -> Result<Vec<InstalledPlugin>> {
        self.store.plugins().await
    }

    async fn load_all(&self) -> Result<Vec<(PluginId, String)>> {
        disk::clean_stale(&self.data_dir).await;
        let mut failed = Vec::new();
        for p in self
            .store
            .plugins()
            .await?
            .into_iter()
            .filter(|p| p.enabled)
        {
            if let Err(e) = self.load_from_disk(&p.manifest).await {
                failed.push((p.manifest.id.clone(), e.to_string()));
            }
        }
        Ok(failed)
    }

    async fn settings(&self, plugin_id: &str) -> Result<BTreeMap<String, SettingValue>> {
        let p = self.installed_plugin(plugin_id).await?;
        let stored = self.store.plugin_settings(plugin_id).await?;
        let mut out = BTreeMap::new();
        for s in &p.manifest.settings {
            if let Some(d) = &s.default {
                out.insert(s.key.clone(), d.clone());
            }
        }
        for (k, (v, secret)) in stored {
            if !p.manifest.settings.iter().any(|s| s.key == k) {
                continue;
            }
            if secret {
                out.insert(k, SettingValue::Text(SECRET_PLACEHOLDER.into()));
            } else if let Ok(sv) = serde_json::from_value::<SettingValue>(v) {
                out.insert(k, sv);
            }
        }
        Ok(out)
    }

    async fn set_setting(&self, plugin_id: &str, key: &str, value: SettingValue) -> Result<()> {
        let p = self.installed_plugin(plugin_id).await?;
        let def = p
            .manifest
            .settings
            .iter()
            .find(|s| s.key == key)
            .ok_or_else(|| {
                SereneError::InvalidInput(format!("{plugin_id} has no setting {key}"))
            })?;
        let type_ok = match def.setting_type {
            SettingType::Boolean => matches!(value, SettingValue::Bool(_)),
            SettingType::Number => matches!(value, SettingValue::Number(_)),
            SettingType::String | SettingType::Secret => matches!(value, SettingValue::Text(_)),
            SettingType::Select => def
                .options
                .as_ref()
                .is_some_and(|o| o.iter().any(|o| o.value == value)),
        };
        if !type_ok {
            return Err(SereneError::InvalidInput(format!("bad value for {key}")));
        }
        if let (SettingType::Secret, SettingValue::Text(plain)) = (def.setting_type, &value) {
            // The app shows placeholders; saving one back must not overwrite the real secret.
            if plain == SECRET_PLACEHOLDER {
                return Ok(());
            }
            let blob = self.secrets.encrypt(plain)?;
            self.store
                .set_plugin_setting(plugin_id, key, &serde_json::to_value(blob)?, true)
                .await?;
        } else {
            self.store
                .set_plugin_setting(plugin_id, key, &serde_json::to_value(&value)?, false)
                .await?;
        }
        let settings = self.runtime_settings(&p.manifest).await?;
        match self.runtime.update_settings(plugin_id, settings).await {
            Ok(()) | Err(SereneError::NotFound(_)) => Ok(()),
            Err(e) => Err(e),
        }
    }

    async fn source_order(&self) -> Result<Vec<PluginId>> {
        let status: HashMap<String, HealthStatus> = self
            .health()
            .await?
            .into_iter()
            .map(|h| (h.plugin_id, h.status))
            .collect();
        let mut v: Vec<InstalledPlugin> = self
            .store
            .plugins()
            .await?
            .into_iter()
            .filter(|p| p.enabled && p.manifest.is_kind(PluginKind::Source))
            .collect();
        v.sort_by_key(|p| {
            (
                p.source_rank.is_none(),
                p.source_rank.unwrap_or(0),
                status_rank(
                    status
                        .get(&p.manifest.id)
                        .copied()
                        .unwrap_or(HealthStatus::Unknown),
                ),
                p.manifest.id.clone(),
            )
        });
        Ok(v.into_iter().map(|p| p.manifest.id).collect())
    }

    async fn set_source_order(&self, order: Vec<PluginId>) -> Result<()> {
        let installed = self.store.plugins().await?;
        for id in &order {
            let p = installed
                .iter()
                .find(|p| &p.manifest.id == id)
                .ok_or_else(|| SereneError::NotFound(format!("plugin {id}")))?;
            if !p.manifest.is_kind(PluginKind::Source) {
                return Err(SereneError::InvalidInput(format!("{id} is not a source")));
            }
        }
        for p in installed
            .iter()
            .filter(|p| p.manifest.is_kind(PluginKind::Source))
        {
            let rank = order
                .iter()
                .position(|id| id == &p.manifest.id)
                .map(|i| i as i32);
            self.store.set_source_rank(&p.manifest.id, rank).await?;
        }
        Ok(())
    }

    async fn plugins_providing(&self, function: PluginFunction) -> Result<Vec<PluginId>> {
        let loaded: HashSet<String> = self.runtime.loaded().into_iter().map(|m| m.id).collect();
        let installed = self.store.plugins().await?;
        // A plugin that still needs its key is not called at all.
        let mut needs_key: HashSet<String> = HashSet::new();
        for p in &installed {
            if p.enabled
                && p.manifest.provides(function)
                && self
                    .missing_required_setting(&p.manifest.id)
                    .await?
                    .is_some()
            {
                needs_key.insert(p.manifest.id.clone());
            }
        }
        let ok = |p: &InstalledPlugin| {
            p.enabled
                && p.manifest.provides(function)
                && loaded.contains(&p.manifest.id)
                && !needs_key.contains(&p.manifest.id)
        };
        let mut out: Vec<PluginId> = Vec::new();
        for id in self.source_order().await? {
            if installed.iter().any(|p| p.manifest.id == id && ok(p)) {
                out.push(id);
            }
        }
        let mut others: Vec<&InstalledPlugin> = installed
            .iter()
            .filter(|p| ok(p) && !p.manifest.is_kind(PluginKind::Source))
            .collect();
        others.sort_by_key(|p| {
            (
                DEFAULT_PROVIDER_ORDER
                    .iter()
                    .position(|d| *d == p.manifest.id)
                    .unwrap_or(usize::MAX),
                p.manifest.id.clone(),
            )
        });
        out.extend(others.into_iter().map(|p| p.manifest.id.clone()));
        if function == PluginFunction::GetLyrics {
            if let Some(i) = out.iter().position(|id| id == Self::lrclib_id()) {
                let id = out.remove(i);
                out.insert(0, id);
            }
        }
        Ok(out)
    }

    async fn health(&self) -> Result<Vec<SourceHealth>> {
        // Two days: old failures (and fixed bugs) stop weighing on a source quickly.
        const HEALTH_DAYS: u32 = 2;
        let mut by_id: BTreeMap<String, SourceHealth> = self
            .store
            .health(HEALTH_DAYS)
            .await?
            .into_iter()
            .map(|h| (h.plugin_id.clone(), h))
            .collect();
        let mut out = Vec::new();
        for p in self.store.plugins().await? {
            let mut h = by_id.remove(&p.manifest.id).unwrap_or(SourceHealth {
                plugin_id: p.manifest.id,
                status: HealthStatus::Unknown,
                calls: 0,
                failures: 0,
                timeouts: 0,
                success_rate: 0.0,
                avg_ms: 0,
                last_error: None,
                last_ok_at: None,
            });
            h.status = stream_adjusted(
                health_status(&h),
                &self.recent_streams(&h.plugin_id, now_ms()),
            );
            out.push(h);
        }
        out.sort_by(|a, b| a.plugin_id.cmp(&b.plugin_id));
        Ok(out)
    }

    async fn record_call(&self, outcome: CallOutcome) -> Result<()> {
        self.record_outcome(&outcome).await
    }

    async fn search_all(
        &self,
        query: &ProviderSearchQuery,
        only: Option<Vec<PluginId>>,
    ) -> Result<Vec<(PluginId, Result<ProviderSearchResults>)>> {
        // Sources synced in from another phone may not be downloaded yet: fetch
        // the ones this search needs now; a failed fetch is reported for that
        // source only (a calm "getting your sources" error), not for the whole search.
        let wanted: Vec<PluginId> = self
            .store
            .plugins()
            .await?
            .into_iter()
            .filter(|p| {
                p.enabled
                    && (p.manifest.provides(PluginFunction::Search)
                        || restore::is_placeholder(&p.manifest))
            })
            .map(|p| p.manifest.id)
            .filter(|id| only.as_ref().is_none_or(|o| o.contains(id)))
            .collect();
        let fetched =
            futures::future::join_all(wanted.iter().map(|id| self.ensure_ready(id))).await;
        let mut pending: Vec<(PluginId, Result<ProviderSearchResults>)> = wanted
            .iter()
            .zip(fetched)
            .filter_map(|(id, r)| r.err().map(|e| (id.clone(), Err(e))))
            .collect();
        let mut ids = self.plugins_providing(PluginFunction::Search).await?;
        if let Some(only) = only {
            ids.retain(|id| only.contains(id));
        }
        let futs = ids.into_iter().map(|id| async move {
            let res = self
                .timed(&id, PluginFunction::Search, self.runtime.search(&id, query))
                .await;
            (id, res)
        });
        pending.extend(futures::future::join_all(futs).await);
        Ok(pending)
    }

    async fn resolve_stream(
        &self,
        plugin_id: &str,
        request: &StreamRequest,
    ) -> Result<Option<ProviderStream>> {
        self.ensure_ready(plugin_id).await?;
        self.timed(
            plugin_id,
            PluginFunction::ResolveStream,
            self.runtime.resolve_stream(plugin_id, request),
        )
        .await
    }

    fn runtime(&self) -> Arc<dyn PluginRuntime> {
        self.runtime.clone()
    }
}

impl Sources {
    /// Install the repo's version if it is higher than `current`'s. Caller holds `op_lock`.
    async fn update_with(
        &self,
        current: &InstalledPlugin,
        repo: &str,
        index: &RepoIndex,
    ) -> Result<InstalledPlugin> {
        match index.plugins.iter().find(|e| {
            e.id == current.manifest.id && validate::is_newer(&e.version, &current.manifest.version)
        }) {
            Some(entry) => self.install_entry(repo, entry).await,
            None => Ok(current.clone()),
        }
    }
}
