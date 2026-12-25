//! Backup files, snapshots' shared helpers and "restore everything".

use crate::engine::SupabaseSync;
use crate::*;
use flate2::Compression;
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use std::io::{Read, Write};

pub(crate) fn gzip_json(data: &BackupData) -> Result<Vec<u8>> {
    let json = serde_json::to_vec(data)?;
    let mut enc = GzEncoder::new(Vec::new(), Compression::default());
    enc.write_all(&json)?;
    Ok(enc.finish()?)
}

pub(crate) fn gunzip_backup(bytes: &[u8]) -> Result<BackupData> {
    let mut json = Vec::new();
    GzDecoder::new(bytes)
        .read_to_end(&mut json)
        .map_err(|_| SereneError::InvalidInput("that file is not a Serene backup".into()))?;
    let data: BackupData = serde_json::from_slice(&json)
        .map_err(|_| SereneError::InvalidInput("that file is not a Serene backup".into()))?;
    if data.version != 1 {
        return Err(SereneError::InvalidInput(format!(
            "backup version {} is not supported",
            data.version
        )));
    }
    Ok(data)
}

impl SupabaseSync {
    fn progress(&self, label: &str, fraction: f32) {
        self.emit(SyncEvent::Progress {
            label: label.into(),
            fraction,
        });
    }

    pub(crate) async fn do_export_backup(&self, path: &str) -> Result<SnapshotInfo> {
        self.progress("Collecting your data", 0.1);
        let data = self.sync_store.export_all().await?;
        self.progress("Compressing", 0.5);
        let bytes = gzip_json(&data)?;
        self.progress("Writing the file", 0.8);
        tokio::fs::write(path, &bytes).await?;
        self.progress("Backup saved", 1.0);
        let p = std::path::Path::new(path);
        let name = p
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        let id = name
            .strip_suffix(".json.gz")
            .map(str::to_string)
            .or_else(|| p.file_stem().map(|s| s.to_string_lossy().to_string()))
            .unwrap_or_else(|| "backup".into());
        Ok(SnapshotInfo {
            id,
            created_at: data.created_at,
            size_bytes: bytes.len() as u64,
            kind: "export".into(),
            device_name: Some(self.device_name.clone()),
        })
    }

    pub(crate) async fn do_import_backup(&self, path: &str) -> Result<RestoreReport> {
        self.progress("Reading the file", 0.1);
        let bytes = tokio::fs::read(path).await?;
        let data = gunzip_backup(&bytes)?;
        self.progress("Restoring", 0.5);
        let report = self.sync_store.import_all(&data).await?;
        self.progress("Backup restored", 1.0);
        self.after_restore(&report).await?;
        Ok(report)
    }

    /// Restored rows are in no queue: they reach the account with a new
    /// upload of everything. The app is told like after a pull, so its
    /// sources, mixes and counts follow at once.
    pub(crate) async fn after_restore(&self, report: &RestoreReport) -> Result<()> {
        let last = self.library.device_setting(SETTING_LAST_USER).await?;
        if let Some(user) = last.as_ref().and_then(serde_json::Value::as_str) {
            self.send_everything_again(user).await?;
        }
        let changed: Vec<_> = report.tables.iter().filter(|(_, n)| *n > 0).collect();
        if !changed.is_empty() {
            self.emit(SyncEvent::RemoteChanges {
                tables: changed.iter().map(|(t, _)| t.clone()).collect(),
                rows: changed.iter().map(|(_, n)| *n).sum(),
            });
        }
        self.resume_pending
            .store(true, std::sync::atomic::Ordering::SeqCst);
        self.notify_local_change();
        Ok(())
    }

    pub(crate) async fn do_restore_everything(&self) -> Result<RestoreReport> {
        let (api, _session) = self.connect().await?;
        let pulled = {
            let _g = self.round_lock.lock().await;
            self.pull_all(&api, true).await?
        };
        let mut report = RestoreReport {
            tables: pulled
                .iter()
                .filter(|(_, p)| p.fetched > 0)
                .map(|(t, p)| (t.clone(), p.fetched))
                .collect(),
            ..Default::default()
        };

        // Repos first, then plugins.
        for repo in self.plugin_store.repos().await? {
            if let Err(e) = self.sources.add_repo(&repo.url).await {
                let m = e.to_string();
                if !m.contains("already") {
                    tracing::warn!(repo = %repo.url, error = %m, "could not add repo");
                }
            }
        }
        // Synced plugin rows arrive without their files, so "installed" here
        // means loaded in the runtime (files present on this device).
        let installed: Vec<String> = self
            .sources
            .runtime()
            .loaded()
            .into_iter()
            .map(|m| m.id)
            .collect();
        let total = self.plugin_store.plugins().await?;
        for (i, p) in total.iter().enumerate() {
            let id = p.manifest.id.clone();
            self.progress(
                &format!("Reinstalling {id}"),
                (i + 1) as f32 / total.len().max(1) as f32,
            );
            if installed.contains(&id) {
                continue;
            }
            let Some(repo) = p.repo_url.as_deref() else {
                // Installed from a folder (or bundled with the app): the files
                // are not synced, so there is nothing to fetch. Say so plainly.
                // Bundled plugins come back by themselves on the next app start.
                report.plugins_failed.push(format!(
                    "{id}: it was installed from a folder, so install it again \
                     (bundled plugins are added again when the app starts)"
                ));
                continue;
            };
            match self.sources.install(repo, &id).await {
                Ok(_) => report.plugins_reinstalled += 1,
                Err(e) => report.plugins_failed.push(format!("{id}: {e}")),
            }
        }
        report.finished_at = now_ms();
        Ok(report)
    }
}
