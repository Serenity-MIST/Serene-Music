//! Plugin files under `<data_dir>/plugins/<id>/`, written atomically.

use serene_types::{Result, SereneError};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static COUNTER: AtomicU64 = AtomicU64::new(0);

fn unique() -> String {
    let n = COUNTER.fetch_add(1, Ordering::Relaxed);
    let t = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{}-{t}-{n}", std::process::id())
}

pub fn plugins_root(data_dir: &Path) -> PathBuf {
    data_dir.join("plugins")
}

pub fn plugin_dir(data_dir: &Path, id: &str) -> PathBuf {
    plugins_root(data_dir).join(id)
}

/// A finished write that can still be rolled back.
pub struct Swap {
    final_dir: PathBuf,
    backup: Option<PathBuf>,
}

impl Swap {
    /// Keep the new files; delete the previous version.
    pub async fn commit(self) {
        if let Some(b) = self.backup {
            let _ = tokio::fs::remove_dir_all(b).await;
        }
    }

    /// Put the previous files back (or remove the new folder if there were none).
    pub async fn rollback(self) {
        let _ = tokio::fs::remove_dir_all(&self.final_dir).await;
        if let Some(b) = self.backup {
            let _ = tokio::fs::rename(b, &self.final_dir).await;
        }
    }
}

/// Write `files` (relative path, bytes) into a temp folder, then swap it in
/// place of `<data_dir>/plugins/<id>`. On failure nothing is left behind.
pub async fn write_plugin_dir(
    data_dir: &Path,
    id: &str,
    files: &[(String, Vec<u8>)],
) -> Result<Swap> {
    let root = plugins_root(data_dir);
    tokio::fs::create_dir_all(&root).await?;
    let tmp = root.join(format!(".tmp-{}", unique()));
    let res = write_all(&tmp, files).await;
    if let Err(e) = res {
        let _ = tokio::fs::remove_dir_all(&tmp).await;
        return Err(e);
    }
    let final_dir = root.join(id);
    let mut backup = None;
    if tokio::fs::try_exists(&final_dir).await.unwrap_or(false) {
        let b = root.join(format!(".old-{}", unique()));
        if let Err(e) = tokio::fs::rename(&final_dir, &b).await {
            let _ = tokio::fs::remove_dir_all(&tmp).await;
            return Err(e.into());
        }
        backup = Some(b);
    }
    if let Err(e) = tokio::fs::rename(&tmp, &final_dir).await {
        let _ = tokio::fs::remove_dir_all(&tmp).await;
        if let Some(b) = &backup {
            let _ = tokio::fs::rename(b, &final_dir).await;
        }
        return Err(e.into());
    }
    Ok(Swap { final_dir, backup })
}

async fn write_all(dir: &Path, files: &[(String, Vec<u8>)]) -> Result<()> {
    tokio::fs::create_dir_all(dir).await?;
    for (rel, bytes) in files {
        if !crate::validate::is_safe_rel_path(rel) {
            return Err(SereneError::InvalidInput(format!("bad file path {rel:?}")));
        }
        let path = dir.join(rel);
        if let Some(parent) = path.parent() {
            tokio::fs::create_dir_all(parent).await?;
        }
        tokio::fs::write(&path, bytes).await?;
    }
    Ok(())
}

/// Delete a plugin's folder (missing is fine).
pub async fn remove_plugin_dir(data_dir: &Path, id: &str) -> Result<()> {
    match tokio::fs::remove_dir_all(plugin_dir(data_dir, id)).await {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e.into()),
    }
}

/// Best-effort removal of leftover `.tmp-*` / `.old-*` folders from a crash.
pub async fn clean_stale(data_dir: &Path) {
    let Ok(mut rd) = tokio::fs::read_dir(plugins_root(data_dir)).await else {
        return;
    };
    while let Ok(Some(e)) = rd.next_entry().await {
        let name = e.file_name().to_string_lossy().to_string();
        if name.starts_with(".tmp-") || name.starts_with(".old-") {
            let _ = tokio::fs::remove_dir_all(e.path()).await;
        }
    }
}

/// Every regular file under `dir` as (relative `/` path, bytes). Symlinks are
/// skipped. `only_js` keeps `.js` files only. Files over `max` bytes fail.
pub async fn read_tree(
    dir: &Path,
    only_js: bool,
    max: u64,
    max_files: usize,
) -> Result<Vec<(String, Vec<u8>)>> {
    let mut out = Vec::new();
    let mut stack = vec![(dir.to_path_buf(), String::new())];
    while let Some((path, prefix)) = stack.pop() {
        let mut rd = tokio::fs::read_dir(&path).await?;
        while let Some(e) = rd.next_entry().await? {
            let ft = e.file_type().await?;
            let name = e.file_name().to_string_lossy().to_string();
            let rel = if prefix.is_empty() {
                name.clone()
            } else {
                format!("{prefix}/{name}")
            };
            if ft.is_symlink() {
                continue;
            }
            if ft.is_dir() {
                stack.push((e.path(), rel));
            } else if ft.is_file() {
                if only_js && !rel.ends_with(".js") {
                    continue;
                }
                let meta = e.metadata().await?;
                if meta.len() > max {
                    return Err(SereneError::InvalidInput(format!("{rel} is too large")));
                }
                if out.len() >= max_files {
                    return Err(SereneError::InvalidInput("too many files".into()));
                }
                out.push((rel, tokio::fs::read(e.path()).await?));
            }
        }
    }
    out.sort_by(|a, b| a.0.cmp(&b.0));
    Ok(out)
}

/// Split `.js` files into (entry code, other modules).
pub fn split_js(
    files: Vec<(String, Vec<u8>)>,
    entry: &str,
) -> Result<(String, BTreeMap<String, String>)> {
    let mut code = None;
    let mut modules = BTreeMap::new();
    for (rel, bytes) in files {
        if !rel.ends_with(".js") {
            continue;
        }
        let text = String::from_utf8(bytes)
            .map_err(|_| SereneError::InvalidInput(format!("{rel} is not valid UTF-8")))?;
        if rel == entry {
            code = Some(text);
        } else {
            modules.insert(rel, text);
        }
    }
    let code =
        code.ok_or_else(|| SereneError::InvalidInput(format!("entry file {entry} is missing")))?;
    Ok((code, modules))
}
