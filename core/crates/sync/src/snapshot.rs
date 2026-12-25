//! Snapshots in the private `snapshots` Storage bucket.

use crate::auth::status_error;
use crate::backup::{gunzip_backup, gzip_json};
use crate::engine::SupabaseSync;
use crate::rest::Api;
use crate::*;
use reqwest::Method;
use serde_json::{Value, json};

const WEEK_MS: i64 = 7 * 24 * 3600 * 1000;
const KEEP_WEEKLY: usize = 8;

fn row_str(r: &Value, k: &str) -> String {
    r.get(k).and_then(Value::as_str).unwrap_or("").to_string()
}

impl SupabaseSync {
    fn to_info(&self, r: &Value, names: &[Device]) -> SnapshotInfo {
        let dev = row_str(r, "device_id");
        SnapshotInfo {
            id: row_str(r, "id"),
            created_at: r.get("created_at").and_then(Value::as_i64).unwrap_or(0),
            size_bytes: r.get("size_bytes").and_then(Value::as_u64).unwrap_or(0),
            kind: row_str(r, "kind"),
            device_name: names
                .iter()
                .find(|d| d.id.0 == dev)
                .map(|d| d.name.clone())
                .or_else(|| (dev == self.library.device_id().0).then(|| self.device_name.clone())),
        }
    }

    /// Live snapshot rows, newest first.
    async fn snapshot_rows(&self, api: &Api) -> Result<Vec<Value>> {
        api.get_rows(
            "snapshots",
            &[
                ("select", "*".into()),
                ("deleted", "eq.false".into()),
                ("order", "created_at.desc".into()),
            ],
        )
        .await
    }

    pub(crate) async fn list_snapshots(&self) -> Result<Vec<SnapshotInfo>> {
        // Not set up or signed out: nothing to list, and no network wait.
        if self.ensure_ready().await.is_err() {
            return Ok(Vec::new());
        }
        let (api, _) = self.connect().await?;
        let rows = self.snapshot_rows(&api).await?;
        let names = self.library.devices().await.unwrap_or_default();
        Ok(rows.iter().map(|r| self.to_info(r, &names)).collect())
    }

    /// Upload a snapshot of everything and record it.
    pub(crate) async fn take_snapshot(&self, kind: &str) -> Result<SnapshotInfo> {
        let (api, session) = self.connect().await?;
        self.emit(SyncEvent::Progress {
            label: "Collecting your data".into(),
            fraction: 0.1,
        });
        let data = self.sync_store.export_all().await?;
        let bytes = gzip_json(&data)?;
        let id = SereneId::new().0;
        let path = format!("{}/{}.json.gz", session.user_id, id);
        self.emit(SyncEvent::Progress {
            label: "Uploading the snapshot".into(),
            fraction: 0.4,
        });
        let size = bytes.len() as u64;
        let rb = api
            .request(
                Method::POST,
                &format!("/storage/v1/object/snapshots/{path}"),
            )
            .header("x-upsert", "true")
            .header("content-type", "application/gzip")
            .body(bytes);
        let (status, text) = Api::send(rb).await?;
        if !status.is_success() {
            return Err(status_error(status, &text));
        }
        let now = now_ms();
        let device = self.library.device_id().0;
        let row = json!({
            "user_id": session.user_id, "id": id, "kind": kind, "storage_path": path,
            "size_bytes": size, "device_id": device, "schema_version": 1,
            "created_at": now, "updated_at": now, "updated_by": device, "deleted": false
        });
        if let Some(msg) = api.post_rows("snapshots", &[row], false).await? {
            return Err(SereneError::Other(format!(
                "could not record the snapshot: {msg}"
            )));
        }
        self.emit(SyncEvent::Progress {
            label: "Snapshot saved".into(),
            fraction: 1.0,
        });
        Ok(SnapshotInfo {
            id,
            created_at: now,
            size_bytes: size,
            kind: kind.into(),
            device_name: Some(self.device_name.clone()),
        })
    }

    pub(crate) async fn do_snapshot_if_due(&self) -> Result<Option<SnapshotInfo>> {
        let (api, _) = self.connect().await?;
        let rows = self.snapshot_rows(&api).await?;
        let newest = rows
            .first()
            .and_then(|r| r.get("created_at").and_then(Value::as_i64));
        if newest.is_some_and(|t| now_ms() - t < WEEK_MS) {
            return Ok(None);
        }
        let info = self.take_snapshot("weekly").await?;
        if let Err(e) = self.prune_weekly(&api).await {
            tracing::warn!(error = %e, "could not prune old snapshots");
        }
        Ok(Some(info))
    }

    /// Keep the newest 8 weekly snapshots: delete the file, tombstone the row.
    async fn prune_weekly(&self, api: &Api) -> Result<()> {
        let rows = self.snapshot_rows(api).await?;
        let device = self.library.device_id().0;
        let weekly = rows.iter().filter(|r| row_str(r, "kind") == "weekly");
        for r in weekly.skip(KEEP_WEEKLY) {
            let path = row_str(r, "storage_path");
            let rb = api.request(
                Method::DELETE,
                &format!("/storage/v1/object/snapshots/{path}"),
            );
            let (status, text) = Api::send(rb).await?;
            if !status.is_success() && status.as_u16() != 404 {
                return Err(status_error(status, &text));
            }
            let mut tomb = r.clone();
            if let Some(o) = tomb.as_object_mut() {
                o.remove("server_updated_at");
                o.insert("deleted".into(), json!(true));
                o.insert("updated_at".into(), json!(now_ms()));
                o.insert("updated_by".into(), json!(device));
            }
            api.post_rows("snapshots", &[tomb], false).await?;
        }
        Ok(())
    }

    pub(crate) async fn do_restore_snapshot(&self, id: &str) -> Result<RestoreReport> {
        let (api, _) = self.connect().await?;
        let rows = api
            .get_rows(
                "snapshots",
                &[
                    ("select", "*".into()),
                    ("id", format!("eq.{id}")),
                    ("deleted", "eq.false".into()),
                ],
            )
            .await?;
        let row = rows
            .first()
            .ok_or_else(|| SereneError::NotFound(format!("snapshot {id}")))?;
        let path = row_str(row, "storage_path");
        // Safety net first.
        self.take_snapshot("before_restore").await?;
        self.emit(SyncEvent::Progress {
            label: "Downloading the snapshot".into(),
            fraction: 0.3,
        });
        let rb = api.request(
            Method::GET,
            &format!("/storage/v1/object/authenticated/snapshots/{path}"),
        );
        let resp = rb.send().await.map_err(crate::auth::net_error)?;
        let status = resp.status();
        if !status.is_success() {
            let text = resp.text().await.unwrap_or_default();
            return Err(status_error(status, &text));
        }
        let bytes = resp.bytes().await.map_err(crate::auth::net_error)?;
        let data = gunzip_backup(&bytes)?;
        self.emit(SyncEvent::Progress {
            label: "Restoring".into(),
            fraction: 0.7,
        });
        let report = self.sync_store.import_all(&data).await?;
        self.emit(SyncEvent::Progress {
            label: "Snapshot restored".into(),
            fraction: 1.0,
        });
        self.after_restore(&report).await?;
        Ok(report)
    }
}
