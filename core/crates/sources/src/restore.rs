//! "Restore missing sources": sync carries the repo and plugin rows but not
//! the plugin files, so on a fresh phone the rows exist with nothing on disk.
//! This pass fetches the repo indexes and downloads the missing plugins again
//! (same hash checks as an install), keeping each row's enabled flag, order
//! and settings. A failure never deletes a row or leaves a half-written folder.

use crate::*;
use futures::StreamExt;
use std::sync::atomic::Ordering;

/// Plugins downloaded at the same time.
const PARALLEL: usize = 3;

/// Start of the error text when a source is still being fetched or the fetch
/// failed (offline, repo down). The error is `SereneError::Network`; the app
/// shows it calmly as "Getting your sources" instead of as a failure.
pub const GETTING_SOURCES: &str = "getting your sources";

/// What one `restore_missing` pass did.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct RestoreSummary {
    /// Repo rows there are.
    pub repos: usize,
    /// Repos whose index could not be fetched (a cached one may still have been used).
    pub repos_failed: usize,
    /// Installed rows whose files were already fine.
    pub already_ok: usize,
    /// Downloaded and loaded again.
    pub restored: Vec<PluginId>,
    /// Missing but not restorable (no repo: installed from a folder). Kept as they are.
    pub skipped: Vec<(PluginId, String)>,
    /// Could not be restored this time (row kept, retried next pass).
    pub failed: Vec<(PluginId, String)>,
    /// Another pass was already running, so this one did nothing.
    pub busy: bool,
}

impl RestoreSummary {
    /// True if a later pass could still achieve something.
    pub fn needs_retry(&self) -> bool {
        !self.failed.is_empty() || self.repos_failed > 0
    }
}

struct Guard<'a>(&'a std::sync::atomic::AtomicBool);
impl Drop for Guard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

impl Sources {
    /// Are the plugin's files on disk and matching its row (manifest id and
    /// version, entry file present)?
    async fn files_ok(&self, p: &InstalledPlugin) -> bool {
        // A row pulled from sync holds a placeholder manifest: not usable until
        // the real one is downloaded and saved.
        if is_placeholder(&p.manifest) {
            return false;
        }
        let dir = disk::plugin_dir(&self.data_dir, &p.manifest.id);
        let Ok(bytes) = tokio::fs::read(dir.join("manifest.json")).await else {
            return false;
        };
        let bytes = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(&bytes);
        let Ok(m) = serde_json::from_slice::<PluginManifest>(bytes) else {
            return false;
        };
        m.id == p.manifest.id
            && m.version == p.manifest.version
            && tokio::fs::metadata(dir.join(m.entry_file()))
                .await
                .is_ok_and(|md| md.is_file())
    }

    /// ENABLED installed plugin rows whose files are missing or invalid (disabled
    /// ones are fetched on demand only).
    async fn missing_plugins(&self) -> Result<(Vec<InstalledPlugin>, usize)> {
        let mut missing = Vec::new();
        let mut ok = 0;
        for p in self
            .store
            .plugins()
            .await?
            .into_iter()
            .filter(|p| p.enabled)
        {
            if self.files_ok(&p).await {
                ok += 1;
            } else {
                missing.push(p);
            }
        }
        Ok((missing, ok))
    }

    /// True if some installed plugin that came from a repo has no usable files
    /// (so a restore pass can help). Cheap: reads local files only.
    pub async fn needs_restore(&self) -> Result<bool> {
        Ok(self
            .missing_plugins()
            .await?
            .0
            .iter()
            .any(|p| p.repo_url.is_some()))
    }

    /// Make a synced-in setup work: fetch every repo's index, and download
    /// again each installed plugin whose files are missing or invalid.
    /// Plugins without a repo are skipped (reported, never deleted). Rows are
    /// never removed; failures are reported and retried by the next pass.
    pub async fn restore_missing(&self) -> Result<RestoreSummary> {
        if self.restoring.swap(true, Ordering::SeqCst) {
            return Ok(RestoreSummary {
                busy: true,
                ..Default::default()
            });
        }
        let _guard = Guard(&self.restoring);
        let mut sum = RestoreSummary::default();

        let repos = self.store.repos().await?;
        sum.repos = repos.len();
        let (missing, ok) = self.missing_plugins().await?;
        sum.already_ok = ok;

        // Repos to look at: enabled ones, plus any repo a missing plugin came from.
        let mut urls: Vec<String> = repos
            .iter()
            .filter(|r| r.enabled)
            .map(|r| r.url.clone())
            .collect();
        for p in &missing {
            if let Some(u) = &p.repo_url {
                if !urls.contains(u) {
                    urls.push(u.clone());
                }
            }
        }
        let fetched: Vec<(String, Result<RepoIndex>)> = futures::stream::iter(urls)
            .map(|u| async move {
                let r = self.fresh_or_cached(&u).await;
                (u, r)
            })
            .buffer_unordered(PARALLEL)
            .collect()
            .await;
        let mut indexes: HashMap<String, RepoIndex> = HashMap::new();
        let mut repo_errors: HashMap<String, String> = HashMap::new();
        for (url, res) in fetched {
            match res {
                Ok(i) => {
                    indexes.insert(url, i);
                }
                Err(e) => {
                    tracing::warn!("sources restore: repo {url}: {e}");
                    repo_errors.insert(url, e.to_string());
                }
            }
        }
        sum.repos_failed = repo_errors.len();

        let mut jobs = Vec::new();
        for p in missing {
            let id = p.manifest.id.clone();
            let Some(repo) = p.repo_url.clone() else {
                sum.skipped
                    .push((id, "no repo to download it from".to_string()));
                continue;
            };
            let Some(index) = indexes.get(&repo) else {
                let why = repo_errors
                    .get(&repo)
                    .cloned()
                    .unwrap_or_else(|| "repo not available".into());
                sum.failed.push((id, why));
                continue;
            };
            match index.plugins.iter().find(|e| e.id == id) {
                Some(entry) => jobs.push((repo, entry.clone())),
                None => sum
                    .failed
                    .push((id.clone(), format!("{id} is not listed in {repo} any more"))),
            }
        }

        let results: Vec<(PluginId, Result<()>)> = futures::stream::iter(jobs)
            .map(|(repo, entry)| async move {
                let id = entry.id.clone();
                (id, self.restore_one(&repo, &entry).await)
            })
            .buffer_unordered(PARALLEL)
            .collect()
            .await;
        for (id, res) in results {
            match res {
                Ok(()) => sum.restored.push(id),
                Err(e) => {
                    tracing::warn!("sources restore: {id}: {e}");
                    sum.failed.push((id, e.to_string()));
                }
            }
        }
        sum.restored.sort();
        sum.skipped.sort();
        sum.failed.sort();
        Ok(sum)
    }

    /// Download one plugin (several at once), then write it in under `op_lock`.
    /// Holds the plugin's own lock, so a restore pass and an on-demand fetch
    /// of the same id share one download: the second waits, then finds it done.
    pub(crate) async fn restore_one(&self, repo: &str, entry: &RepoEntry) -> Result<()> {
        let lock = self
            .fetch_locks
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .entry(entry.id.clone())
            .or_default()
            .clone();
        let _one = lock.lock().await;
        let row = self.store.plugin(&entry.id).await?;
        match &row {
            // Uninstalled meanwhile: do not bring it back.
            None => return Ok(()),
            Some(p) if self.files_ok(p).await => return Ok(()),
            Some(_) => {}
        }
        let files = self.download_entry(repo, entry).await?;
        let _g = self.op_lock.lock().await;
        if let Some(p) = self.store.plugin(&entry.id).await? {
            if self.files_ok(&p).await {
                return Ok(());
            }
        } else {
            return Ok(());
        }
        self.finish_install(
            files,
            entry.files.clone(),
            Some(repo.to_string()),
            Some((&entry.id, &entry.version)),
        )
        .await
        .map(|_| ())
    }

    /// If `plugin_id` is installed from a repo but its files are not on disk,
    /// fetch it now (loading it if enabled). Used before a search, resolve or
    /// switching it on. On failure the row stays and the error is a
    /// `SereneError::Network` starting with [`GETTING_SOURCES`].
    pub(crate) async fn ensure_ready(&self, plugin_id: &str) -> Result<()> {
        let Some(p) = self.store.plugin(plugin_id).await? else {
            return Ok(());
        };
        if self.files_ok(&p).await {
            return Ok(());
        }
        let Some(repo) = p.repo_url.clone() else {
            return Ok(());
        };
        let getting =
            |e: SereneError| SereneError::Network(format!("{GETTING_SOURCES}: {plugin_id} ({e})"));
        // Fresh when it can be: an old list no longer matches the files.
        let index = self.fresh_or_cached(&repo).await.map_err(getting)?;
        let entry = index
            .plugins
            .iter()
            .find(|e| e.id == plugin_id)
            .ok_or_else(|| getting(SereneError::NotFound(format!("not listed in {repo}"))))?;
        self.restore_one(&repo, entry).await.map_err(getting)
    }

    /// Enabled plugins installed from a repo whose files are not on disk yet
    /// (still to be fetched). The app shows these as "Getting your sources".
    pub async fn pending_restore(&self) -> Result<Vec<PluginId>> {
        let mut v: Vec<PluginId> = self
            .missing_plugins()
            .await?
            .0
            .into_iter()
            .filter(|p| p.repo_url.is_some())
            .map(|p| p.manifest.id)
            .collect();
        v.sort();
        Ok(v)
    }
}

/// The server keeps no manifests, so a plugin row pulled from sync holds a
/// placeholder (id and version only: no kinds, no functions) until the
/// restore pass downloads the plugin and saves the real manifest.
pub(crate) fn is_placeholder(m: &PluginManifest) -> bool {
    m.kinds.is_empty() && m.provides.is_empty()
}
