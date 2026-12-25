//! `PluginStore` on SQLite: repos, plugins, plugin settings (synced) and
//! plugin files, cache and source health (this device only).

use crate::db::{Ctx, SqlResultExt, SqliteStore, not_found};
use async_trait::async_trait;
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};
use serene_types::traits::PluginStore;
use serene_types::*;
use std::collections::BTreeMap;

const PLUGIN_COLS: &str = "manifest_json, repo_url, enabled, source_rank, installed_at, updated_at";

fn plugin_from_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<(String, InstalledPlugin2)> {
    Ok((
        r.get::<_, String>(0)?,
        InstalledPlugin2 {
            repo_url: r.get(1)?,
            enabled: r.get::<_, i64>(2)? != 0,
            source_rank: r.get(3)?,
            installed_at: r.get(4)?,
            updated_at: r.get(5)?,
        },
    ))
}

/// The non-manifest columns of a `plugins` row.
struct InstalledPlugin2 {
    repo_url: Option<String>,
    enabled: bool,
    source_rank: Option<i32>,
    installed_at: UnixMs,
    updated_at: UnixMs,
}

fn build_plugin(manifest_json: String, p: InstalledPlugin2) -> Result<InstalledPlugin> {
    let manifest: PluginManifest = serde_json::from_str(&manifest_json)
        .map_err(|e| SereneError::Storage(format!("bad manifest_json: {e}")))?;
    Ok(InstalledPlugin {
        manifest,
        repo_url: p.repo_url,
        enabled: p.enabled,
        source_rank: p.source_rank,
        installed_at: p.installed_at,
        updated_at: p.updated_at,
    })
}

fn live_plugin(conn: &Connection, id: &str) -> Result<Option<InstalledPlugin>> {
    let row = conn
        .query_row(
            &format!("SELECT {PLUGIN_COLS} FROM plugins WHERE id = ?1 AND deleted = 0"),
            [id],
            plugin_from_row,
        )
        .optional()
        .db()?;
    row.map(|(m, p)| build_plugin(m, p)).transpose()
}

fn plugin_exists(conn: &Connection, id: &str) -> Result<bool> {
    conn.query_row(
        "SELECT 1 FROM plugins WHERE id = ?1 AND deleted = 0",
        [id],
        |_| Ok(()),
    )
    .optional()
    .db()
    .map(|o| o.is_some())
}

fn record_plugin(ctx: &Ctx, id: &str) -> Result<()> {
    ctx.record_change("plugins", json!({ "id": id }), OutboxOp::Upsert)
}

fn require_plugin(ctx: &Ctx, id: &str) -> Result<()> {
    if plugin_exists(ctx.tx, id)? {
        Ok(())
    } else {
        Err(not_found(format!("plugin {id}")))
    }
}

fn utc_day(at: UnixMs) -> String {
    chrono::DateTime::from_timestamp_millis(at)
        .unwrap_or_default()
        .format("%Y-%m-%d")
        .to_string()
}

#[async_trait]
impl PluginStore for SqliteStore {
    async fn add_repo(&self, url: &str, name: Option<&str>) -> Result<RepoInfo> {
        if url.trim().is_empty() {
            return Err(SereneError::InvalidInput("empty repo url".into()));
        }
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO repos (url, name, enabled, added_at, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, 1, ?3, ?3, ?4, 0) \
                     ON CONFLICT(url) DO UPDATE SET \
                       name = COALESCE(excluded.name, repos.name), enabled = 1, deleted = 0, \
                       updated_at = excluded.updated_at, updated_by = excluded.updated_by",
                    params![url, name, ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change("repos", json!({ "url": url }), OutboxOp::Upsert)?;
            repo_by_url(ctx.tx, url)?.ok_or_else(|| not_found(format!("repo {url}")))
        })
    }

    async fn remove_repo(&self, url: &str) -> Result<()> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute(
                    "UPDATE repos SET deleted = 1, updated_at = ?2, updated_by = ?3 \
                     WHERE url = ?1 AND deleted = 0",
                    params![url, ctx.now, ctx.device],
                )
                .db()?;
            if n == 0 {
                return Err(not_found(format!("repo {url}")));
            }
            ctx.record_change("repos", json!({ "url": url }), OutboxOp::Delete)
        })
    }

    async fn repos(&self) -> Result<Vec<RepoInfo>> {
        self.read(|c| {
            let mut stmt = c
                .prepare(
                    "SELECT url, name, enabled, added_at FROM repos WHERE deleted = 0 \
                     ORDER BY added_at, url",
                )
                .db()?;
            let rows = stmt
                .query_map([], repo_from_row)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(rows)
        })
    }

    async fn save_plugin(&self, plugin: &InstalledPlugin, files: &[RepoFile]) -> Result<()> {
        let id = plugin.manifest.id.as_str();
        if id.is_empty() {
            return Err(SereneError::InvalidInput("empty plugin id".into()));
        }
        let manifest_json = serde_json::to_string(&plugin.manifest)
            .map_err(|e| SereneError::InvalidInput(format!("manifest: {e}")))?;
        let kinds_json = serde_json::to_string(&plugin.manifest.kinds)
            .map_err(|e| SereneError::InvalidInput(format!("kinds: {e}")))?;
        self.write(|ctx| {
            // The repo row must exist (it may be a tombstone) for the foreign key.
            let repo_url = match &plugin.repo_url {
                Some(u) => {
                    let known = ctx
                        .tx
                        .query_row("SELECT 1 FROM repos WHERE url = ?1", [u], |_| Ok(()))
                        .optional()
                        .db()?
                        .is_some();
                    if !known {
                        tracing::warn!(plugin = id, repo = %u, "plugin repo unknown, storing without repo");
                    }
                    known.then_some(u.as_str())
                }
                None => None,
            };
            // The server holds only the link fields, so if nothing but the
            // manifest changed (a restore filling in the real manifest after a
            // pull) save it quietly: no new stamp, nothing to upload.
            let same_link: bool = ctx
                .tx
                .query_row(
                    "SELECT repo_url IS ?2 AND version = ?3 AND enabled = ?4 \
                       AND source_rank IS ?5 AND installed_at = ?6 AND deleted = 0 \
                     FROM plugins WHERE id = ?1",
                    params![
                        id,
                        repo_url,
                        plugin.manifest.version,
                        plugin.enabled,
                        plugin.source_rank,
                        plugin.installed_at
                    ],
                    |r| r.get(0),
                )
                .optional()
                .db()?
                .unwrap_or(false);
            if same_link {
                ctx.tx
                    .execute(
                        "UPDATE plugins SET kinds_json = ?2, manifest_json = ?3 WHERE id = ?1",
                        params![id, kinds_json, manifest_json],
                    )
                    .db()?;
            } else {
                ctx.tx
                .execute(
                    "INSERT INTO plugins (id, repo_url, version, kinds_json, manifest_json, enabled, \
                       source_rank, installed_at, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 0) \
                     ON CONFLICT(id) DO UPDATE SET repo_url = excluded.repo_url, \
                       version = excluded.version, kinds_json = excluded.kinds_json, \
                       manifest_json = excluded.manifest_json, enabled = excluded.enabled, \
                       source_rank = excluded.source_rank, installed_at = excluded.installed_at, \
                       updated_at = excluded.updated_at, updated_by = excluded.updated_by, deleted = 0",
                    params![
                        id,
                        repo_url,
                        plugin.manifest.version,
                        kinds_json,
                        manifest_json,
                        plugin.enabled,
                        plugin.source_rank,
                        plugin.installed_at,
                        ctx.now,
                        ctx.device
                    ],
                )
                .db()?;
                record_plugin(ctx, id)?;
            }
            ctx.tx
                .execute("DELETE FROM plugin_files WHERE plugin_id = ?1", [id])
                .db()?;
            let mut ins = ctx
                .tx
                .prepare(
                    "INSERT INTO plugin_files (plugin_id, path, sha256, size) VALUES (?1, ?2, ?3, ?4) \
                     ON CONFLICT(plugin_id, path) DO UPDATE SET sha256 = excluded.sha256, size = excluded.size",
                )
                .db()?;
            for f in files {
                ins.execute(params![id, f.path, f.sha256, f.size as i64]).db()?;
            }
            Ok(())
        })
    }

    async fn remove_plugin(&self, plugin_id: &str) -> Result<()> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute(
                    "UPDATE plugins SET deleted = 1, updated_at = ?2, updated_by = ?3 \
                     WHERE id = ?1 AND deleted = 0",
                    params![plugin_id, ctx.now, ctx.device],
                )
                .db()?;
            if n == 0 {
                return Err(not_found(format!("plugin {plugin_id}")));
            }
            ctx.record_change("plugins", json!({ "id": plugin_id }), OutboxOp::Delete)?;
            let keys: Vec<String> = {
                let mut stmt = ctx
                    .tx
                    .prepare("SELECT key FROM plugin_settings WHERE plugin_id = ?1 AND deleted = 0 ORDER BY key")
                    .db()?;
                stmt.query_map([plugin_id], |r| r.get(0))
                    .db()?
                    .collect::<rusqlite::Result<_>>()
                    .db()?
            };
            for key in keys {
                ctx.tx
                    .execute(
                        "UPDATE plugin_settings SET deleted = 1, updated_at = ?3, updated_by = ?4 \
                         WHERE plugin_id = ?1 AND key = ?2",
                        params![plugin_id, key, ctx.now, ctx.device],
                    )
                    .db()?;
                ctx.record_change(
                    "plugin_settings",
                    json!({ "plugin_id": plugin_id, "key": key }),
                    OutboxOp::Delete,
                )?;
            }
            ctx.tx
                .execute("DELETE FROM plugin_files WHERE plugin_id = ?1", [plugin_id])
                .db()?;
            ctx.tx
                .execute("DELETE FROM plugin_cache WHERE plugin_id = ?1", [plugin_id])
                .db()?;
            Ok(())
        })
    }

    async fn plugin(&self, plugin_id: &str) -> Result<Option<InstalledPlugin>> {
        self.read(|c| live_plugin(c, plugin_id))
    }

    async fn plugins(&self) -> Result<Vec<InstalledPlugin>> {
        self.read(|c| {
            let mut stmt = c
                .prepare(&format!(
                    "SELECT {PLUGIN_COLS} FROM plugins WHERE deleted = 0 ORDER BY installed_at, id"
                ))
                .db()?;
            let rows = stmt
                .query_map([], plugin_from_row)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            rows.into_iter().map(|(m, p)| build_plugin(m, p)).collect()
        })
    }

    async fn plugin_files(&self, plugin_id: &str) -> Result<Vec<RepoFile>> {
        self.read(|c| {
            let mut stmt = c
                .prepare("SELECT path, sha256, size FROM plugin_files WHERE plugin_id = ?1 ORDER BY path")
                .db()?;
            let rows = stmt
                .query_map([plugin_id], |r| {
                    Ok(RepoFile {
                        path: r.get(0)?,
                        sha256: r.get(1)?,
                        size: r.get::<_, i64>(2)? as u64,
                    })
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(rows)
        })
    }

    async fn set_plugin_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()> {
        self.write(|ctx| {
            require_plugin(ctx, plugin_id)?;
            ctx.tx
                .execute(
                    "UPDATE plugins SET enabled = ?2, updated_at = ?3, updated_by = ?4 WHERE id = ?1",
                    params![plugin_id, enabled, ctx.now, ctx.device],
                )
                .db()?;
            record_plugin(ctx, plugin_id)
        })
    }

    async fn set_source_rank(&self, plugin_id: &str, rank: Option<i32>) -> Result<()> {
        self.write(|ctx| {
            require_plugin(ctx, plugin_id)?;
            ctx.tx
                .execute(
                    "UPDATE plugins SET source_rank = ?2, updated_at = ?3, updated_by = ?4 WHERE id = ?1",
                    params![plugin_id, rank, ctx.now, ctx.device],
                )
                .db()?;
            record_plugin(ctx, plugin_id)
        })
    }

    async fn plugin_settings(&self, plugin_id: &str) -> Result<BTreeMap<String, (Value, bool)>> {
        self.read(|c| {
            let mut stmt = c
                .prepare(
                    "SELECT key, value_json, is_secret FROM plugin_settings \
                     WHERE plugin_id = ?1 AND deleted = 0",
                )
                .db()?;
            let rows = stmt
                .query_map([plugin_id], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, i64>(2)? != 0,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            let mut out = BTreeMap::new();
            for (k, v, secret) in rows {
                let v = serde_json::from_str(&v).unwrap_or(Value::String(v));
                out.insert(k, (v, secret));
            }
            Ok(out)
        })
    }

    async fn set_plugin_setting(
        &self,
        plugin_id: &str,
        key: &str,
        value: &Value,
        is_secret: bool,
    ) -> Result<()> {
        self.write(|ctx| {
            require_plugin(ctx, plugin_id)?;
            ctx.tx
                .execute(
                    "INSERT INTO plugin_settings (plugin_id, key, value_json, is_secret, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, 0) \
                     ON CONFLICT(plugin_id, key) DO UPDATE SET value_json = excluded.value_json, \
                       is_secret = excluded.is_secret, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![plugin_id, key, value.to_string(), is_secret, ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change(
                "plugin_settings",
                json!({ "plugin_id": plugin_id, "key": key }),
                OutboxOp::Upsert,
            )
        })
    }

    async fn cache_get(&self, plugin_id: &str, key: &str) -> Result<Option<Value>> {
        let now = now_ms();
        // Not behind the writes: every source asks its cache all the time.
        self.read_only(|c| {
            let v: Option<String> = c
                .query_row(
                    "SELECT value_json FROM plugin_cache WHERE plugin_id = ?1 AND key = ?2 AND expires_at > ?3",
                    params![plugin_id, key, now],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            Ok(v.and_then(|s| serde_json::from_str(&s).ok()))
        })
    }

    async fn cache_set(
        &self,
        plugin_id: &str,
        key: &str,
        value: &Value,
        ttl_seconds: u32,
    ) -> Result<()> {
        let expires = now_ms() + i64::from(ttl_seconds) * 1000;
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO plugin_cache (plugin_id, key, value_json, expires_at) VALUES (?1, ?2, ?3, ?4) \
                     ON CONFLICT(plugin_id, key) DO UPDATE SET value_json = excluded.value_json, \
                       expires_at = excluded.expires_at",
                    params![plugin_id, key, value.to_string(), expires],
                )
                .db()?;
            Ok(())
        })
    }

    async fn cache_delete(&self, plugin_id: &str, key: &str) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "DELETE FROM plugin_cache WHERE plugin_id = ?1 AND key = ?2",
                    params![plugin_id, key],
                )
                .db()?;
            Ok(())
        })
    }

    async fn cache_purge_expired(&self) -> Result<u32> {
        let now = now_ms();
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute("DELETE FROM plugin_cache WHERE expires_at <= ?1", [now])
                .db()?;
            Ok(n as u32)
        })
    }

    async fn record_health(&self, o: &CallOutcome) -> Result<()> {
        let day = utc_day(o.at);
        let error = if o.ok {
            None
        } else {
            Some(o.error.clone().unwrap_or_else(|| "failed".into()))
        };
        let ok_at = o.ok.then_some(o.at);
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO source_health (plugin_id, day, calls, failures, timeouts, total_ms, last_error, last_ok_at) \
                     VALUES (?1, ?2, 1, ?3, ?4, ?5, ?6, ?7) \
                     ON CONFLICT(plugin_id, day) DO UPDATE SET \
                       calls = calls + 1, failures = failures + excluded.failures, \
                       timeouts = timeouts + excluded.timeouts, total_ms = total_ms + excluded.total_ms, \
                       last_error = COALESCE(excluded.last_error, last_error), \
                       last_ok_at = CASE WHEN excluded.last_ok_at IS NULL THEN last_ok_at \
                                         ELSE max(COALESCE(last_ok_at, 0), excluded.last_ok_at) END",
                    params![
                        o.plugin_id,
                        day,
                        i64::from(!o.ok),
                        i64::from(o.timed_out),
                        i64::from(o.duration_ms),
                        error,
                        ok_at
                    ],
                )
                .db()?;
            Ok(())
        })
    }

    async fn health(&self, days: u32) -> Result<Vec<SourceHealth>> {
        let from = (chrono::Utc::now().date_naive()
            - chrono::Duration::days(i64::from(days.max(1)) - 1))
        .format("%Y-%m-%d")
        .to_string();
        self.read(|c| {
            let mut stmt = c
                .prepare(
                    "SELECT plugin_id, calls, failures, timeouts, total_ms, last_error, last_ok_at \
                     FROM source_health WHERE day >= ?1 ORDER BY plugin_id, day",
                )
                .db()?;
            type Row = (String, i64, i64, i64, i64, Option<String>, Option<i64>);
            let rows: Vec<Row> = stmt
                .query_map([from], |r| {
                    Ok((
                        r.get(0)?,
                        r.get(1)?,
                        r.get(2)?,
                        r.get(3)?,
                        r.get(4)?,
                        r.get(5)?,
                        r.get(6)?,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<_>>()
                .db()?;
            let mut sums: BTreeMap<String, SourceHealth> = BTreeMap::new();
            let mut total_ms: BTreeMap<String, i64> = BTreeMap::new();
            for (plugin, calls, failures, timeouts, ms, err, ok_at) in rows {
                let h = sums.entry(plugin.clone()).or_insert_with(|| SourceHealth {
                    plugin_id: plugin.clone(),
                    status: HealthStatus::Unknown,
                    calls: 0,
                    failures: 0,
                    timeouts: 0,
                    success_rate: 0.0,
                    avg_ms: 0,
                    last_error: None,
                    last_ok_at: None,
                });
                h.calls += calls as u32;
                h.failures += failures as u32;
                h.timeouts += timeouts as u32;
                *total_ms.entry(plugin).or_insert(0) += ms;
                if err.is_some() {
                    h.last_error = err;
                }
                h.last_ok_at = h.last_ok_at.max(ok_at);
            }
            Ok(sums
                .into_values()
                .map(|mut h| {
                    if h.calls > 0 {
                        h.success_rate = (h.calls - h.failures) as f32 / h.calls as f32;
                        h.avg_ms = (total_ms[&h.plugin_id] / i64::from(h.calls)) as u32;
                    }
                    h
                })
                .collect())
        })
    }
}

fn repo_from_row(r: &rusqlite::Row<'_>) -> rusqlite::Result<RepoInfo> {
    Ok(RepoInfo {
        url: r.get(0)?,
        name: r.get(1)?,
        enabled: r.get::<_, i64>(2)? != 0,
        added_at: r.get(3)?,
        // The synced `repos` table has no fetch-time column.
        last_fetched_at: None,
    })
}

fn repo_by_url(conn: &Connection, url: &str) -> Result<Option<RepoInfo>> {
    conn.query_row(
        "SELECT url, name, enabled, added_at FROM repos WHERE url = ?1 AND deleted = 0",
        [url],
        repo_from_row,
    )
    .optional()
    .db()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests_common::store;

    fn manifest(id: &str) -> PluginManifest {
        serde_json::from_value(json!({
            "sdk": 1, "id": id, "name": id, "version": "1.0.0",
            "kinds": ["source"], "provides": ["search"],
            "rateLimit": {"requests": 5, "perSeconds": 1.0},
            "domains": ["example.com"]
        }))
        .expect("manifest")
    }

    fn plugin(id: &str, repo: Option<&str>) -> InstalledPlugin {
        InstalledPlugin {
            manifest: manifest(id),
            repo_url: repo.map(str::to_string),
            enabled: true,
            source_rank: None,
            installed_at: 1000,
            updated_at: 1000,
        }
    }

    fn file(path: &str) -> RepoFile {
        RepoFile {
            path: path.into(),
            sha256: "a".repeat(64),
            size: 10,
        }
    }

    fn outbox_ops(s: &SqliteStore) -> Vec<(String, String)> {
        s.read(|c| {
            let mut st = c
                .prepare("SELECT table_name, op FROM sync_outbox ORDER BY seq")
                .db()?;
            let v = st
                .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(v)
        })
        .unwrap()
    }

    #[tokio::test]
    async fn repos_add_list_remove_revive() {
        let s = store();
        assert!(s.add_repo(" ", None).await.is_err());
        let r = s.add_repo("https://a/repo.json", Some("A")).await.unwrap();
        assert_eq!(r.name.as_deref(), Some("A"));
        assert!(r.enabled);
        // Re-adding without a name keeps the name.
        let again = s.add_repo("https://a/repo.json", None).await.unwrap();
        assert_eq!(again.name.as_deref(), Some("A"));
        assert_eq!(again.added_at, r.added_at);
        assert_eq!(s.repos().await.unwrap().len(), 1);
        s.remove_repo("https://a/repo.json").await.unwrap();
        assert!(s.repos().await.unwrap().is_empty());
        assert!(matches!(
            s.remove_repo("https://a/repo.json").await,
            Err(SereneError::NotFound(_))
        ));
        s.add_repo("https://a/repo.json", None).await.unwrap();
        assert_eq!(s.repos().await.unwrap().len(), 1);
        let ops = outbox_ops(&s);
        assert_eq!(
            ops.iter().map(|(_, o)| o.as_str()).collect::<Vec<_>>(),
            ["upsert"] // same row: each change replaced the pending entry
        );
        assert!(ops.iter().all(|(t, _)| t == "repos"));
    }

    #[tokio::test]
    async fn plugin_save_read_files_replace() {
        let s = store();
        s.add_repo("https://a/repo.json", None).await.unwrap();
        let p = plugin("demo", Some("https://a/repo.json"));
        s.save_plugin(&p, &[file("plugin.js"), file("lib.js")])
            .await
            .unwrap();
        let got = s.plugin("demo").await.unwrap().unwrap();
        assert_eq!(got.manifest, p.manifest);
        assert_eq!(got.repo_url.as_deref(), Some("https://a/repo.json"));
        assert!(got.updated_at >= 1000);
        assert_eq!(s.plugins().await.unwrap().len(), 1);
        assert_eq!(s.plugin_files("demo").await.unwrap().len(), 2);
        s.save_plugin(&p, &[file("plugin.js")]).await.unwrap();
        assert_eq!(
            s.plugin_files("demo").await.unwrap(),
            vec![file("plugin.js")]
        );
        assert!(s.plugin("nope").await.unwrap().is_none());
        // Unknown repo is dropped rather than failing the foreign key.
        s.save_plugin(&plugin("other", Some("https://zzz")), &[])
            .await
            .unwrap();
        assert_eq!(s.plugin("other").await.unwrap().unwrap().repo_url, None);
    }

    #[tokio::test]
    async fn plugin_enabled_rank_settings_and_remove() {
        let s = store();
        s.save_plugin(&plugin("demo", None), &[file("plugin.js")])
            .await
            .unwrap();
        assert!(matches!(
            s.set_plugin_enabled("nope", false).await,
            Err(SereneError::NotFound(_))
        ));
        s.set_plugin_enabled("demo", false).await.unwrap();
        s.set_source_rank("demo", Some(3)).await.unwrap();
        let got = s.plugin("demo").await.unwrap().unwrap();
        assert!(!got.enabled);
        assert_eq!(got.source_rank, Some(3));
        s.set_source_rank("demo", None).await.unwrap();
        assert_eq!(s.plugin("demo").await.unwrap().unwrap().source_rank, None);

        assert!(
            s.set_plugin_setting("nope", "k", &json!(1), false)
                .await
                .is_err()
        );
        s.set_plugin_setting("demo", "region", &json!("GB"), false)
            .await
            .unwrap();
        s.set_plugin_setting("demo", "token", &json!({"ct": "abc"}), true)
            .await
            .unwrap();
        s.set_plugin_setting("demo", "region", &json!("US"), false)
            .await
            .unwrap();
        let st = s.plugin_settings("demo").await.unwrap();
        assert_eq!(st.len(), 2);
        assert_eq!(st["region"], (json!("US"), false));
        assert_eq!(st["token"], (json!({"ct": "abc"}), true));

        s.cache_set("demo", "k", &json!(1), 60).await.unwrap();
        s.remove_plugin("demo").await.unwrap();
        assert!(s.plugin("demo").await.unwrap().is_none());
        assert!(s.plugins().await.unwrap().is_empty());
        assert!(s.plugin_settings("demo").await.unwrap().is_empty());
        assert!(s.plugin_files("demo").await.unwrap().is_empty());
        assert!(s.cache_get("demo", "k").await.unwrap().is_none());
        assert!(matches!(
            s.remove_plugin("demo").await,
            Err(SereneError::NotFound(_))
        ));
        // Tombstones are in the outbox as deletes.
        let ops = outbox_ops(&s);
        let deletes: Vec<_> = ops.iter().filter(|(_, o)| o == "delete").collect();
        assert_eq!(deletes.len(), 3);
        // Re-adding revives.
        s.save_plugin(&plugin("demo", None), &[]).await.unwrap();
        assert!(s.plugin("demo").await.unwrap().is_some());
        assert!(s.plugin_settings("demo").await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn synced_writes_stamp_and_outbox_payload() {
        let s = store();
        s.save_plugin(&plugin("demo", None), &[]).await.unwrap();
        s.set_plugin_setting("demo", "k", &json!(true), false)
            .await
            .unwrap();
        let (payload, key): (String, String) = s
            .read(|c| {
                c.query_row(
                    "SELECT payload_json, row_key_json FROM sync_outbox WHERE table_name = 'plugin_settings'",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .db()
            })
            .unwrap();
        let p: Value = serde_json::from_str(&payload).unwrap();
        assert_eq!(p["value_json"], json!(true));
        assert_eq!(p["is_secret"], json!(false));
        assert_eq!(p["updated_by"], json!(s.device().0));
        assert_eq!(
            serde_json::from_str::<Value>(&key).unwrap(),
            json!({"plugin_id": "demo", "key": "k"})
        );
    }

    #[tokio::test]
    async fn cache_ttl_expiry_and_purge() {
        let s = store();
        s.cache_set("p", "live", &json!({"a": 1}), 60)
            .await
            .unwrap();
        s.cache_set("p", "dead", &json!(2), 60).await.unwrap();
        assert_eq!(
            s.cache_get("p", "live").await.unwrap(),
            Some(json!({"a": 1}))
        );
        assert_eq!(s.cache_get("p", "missing").await.unwrap(), None);
        s.write(|ctx| {
            ctx.tx
                .execute(
                    "UPDATE plugin_cache SET expires_at = 1 WHERE key = 'dead'",
                    [],
                )
                .db()?;
            Ok(())
        })
        .unwrap();
        assert_eq!(s.cache_get("p", "dead").await.unwrap(), None);
        assert_eq!(s.cache_purge_expired().await.unwrap(), 1);
        assert_eq!(s.cache_purge_expired().await.unwrap(), 0);
        s.cache_delete("p", "live").await.unwrap();
        assert_eq!(s.cache_get("p", "live").await.unwrap(), None);
        assert!(outbox_ops(&s).is_empty());
    }

    fn outcome(plugin: &str, ok: bool, timed_out: bool, ms: u32, at: UnixMs) -> CallOutcome {
        CallOutcome {
            plugin_id: plugin.into(),
            function: PluginFunction::Search,
            ok,
            timed_out,
            duration_ms: ms,
            error: (!ok).then(|| "boom".to_string()),
            at,
        }
    }

    #[tokio::test]
    async fn health_sums_by_day_window() {
        let s = store();
        let now = now_ms();
        let old = now - 10 * 86_400_000;
        s.record_health(&outcome("a", true, false, 100, now))
            .await
            .unwrap();
        s.record_health(&outcome("a", false, true, 300, now))
            .await
            .unwrap();
        s.record_health(&outcome("a", true, false, 50, old))
            .await
            .unwrap();
        s.record_health(&outcome("b", true, false, 10, now))
            .await
            .unwrap();
        let h1 = s.health(1).await.unwrap();
        assert_eq!(h1.len(), 2);
        let a = &h1[0];
        assert_eq!(a.plugin_id, "a");
        assert_eq!((a.calls, a.failures, a.timeouts), (2, 1, 1));
        assert_eq!(a.avg_ms, 200);
        assert!((a.success_rate - 0.5).abs() < 1e-6);
        assert_eq!(a.last_error.as_deref(), Some("boom"));
        assert_eq!(a.last_ok_at, Some(now));
        let h30 = s.health(30).await.unwrap();
        assert_eq!(h30[0].calls, 3);
        assert_eq!(h30[1].plugin_id, "b");
    }
}
