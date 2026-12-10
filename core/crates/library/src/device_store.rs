//! `DeviceStore` on SQLite: downloads, download rules, mobile data usage and
//! local folders/files. None of it is synced, so nothing here touches the outbox.

use crate::db::{SqlResultExt, SqliteStore, not_found};
use async_trait::async_trait;
use rusqlite::{Connection, OptionalExtension, Row, params};
use serde::{Serialize, de::DeserializeOwned};
use serene_types::traits::DeviceStore;
use serene_types::*;

/// An enum as its serde string (`"snake_case"`/`"lowercase"` variants).
fn enum_str<T: Serialize>(v: &T) -> Result<String> {
    match serde_json::to_value(v) {
        Ok(serde_json::Value::String(s)) => Ok(s),
        other => Err(SereneError::Storage(format!(
            "enum not a string: {other:?}"
        ))),
    }
}

fn enum_from<T: DeserializeOwned>(s: &str) -> Result<T> {
    serde_json::from_value(serde_json::Value::String(s.to_string()))
        .map_err(|e| SereneError::Storage(format!("bad stored value {s:?}: {e}")))
}

fn network_str(n: NetworkPolicy) -> &'static str {
    match n {
        NetworkPolicy::WifiOnly => "wifi",
        NetworkPolicy::Any => "any",
    }
}

fn network_from(s: &str) -> NetworkPolicy {
    if s == "any" {
        NetworkPolicy::Any
    } else {
        NetworkPolicy::WifiOnly
    }
}

const DL_COLS: &str = "track_id, origin, smart_reason, status, plugin_id, source_ref, file_path, \
    format, bitrate_kbps, bytes_total, bytes_done, attempts, last_error, requested_at, \
    completed_at, last_played_at, allow_mobile";

struct DlRaw {
    track_id: String,
    origin: String,
    smart_reason: Option<String>,
    status: String,
    plugin_id: Option<String>,
    source_ref: Option<String>,
    file_path: Option<String>,
    format: Option<String>,
    bitrate_kbps: Option<i64>,
    bytes_total: Option<i64>,
    bytes_done: i64,
    attempts: i64,
    last_error: Option<String>,
    requested_at: i64,
    completed_at: Option<i64>,
    last_played_at: Option<i64>,
    allow_mobile: bool,
}

fn dl_raw(r: &Row<'_>) -> rusqlite::Result<DlRaw> {
    Ok(DlRaw {
        track_id: r.get(0)?,
        origin: r.get(1)?,
        smart_reason: r.get(2)?,
        status: r.get(3)?,
        plugin_id: r.get(4)?,
        source_ref: r.get(5)?,
        file_path: r.get(6)?,
        format: r.get(7)?,
        bitrate_kbps: r.get(8)?,
        bytes_total: r.get(9)?,
        bytes_done: r.get(10)?,
        attempts: r.get(11)?,
        last_error: r.get(12)?,
        requested_at: r.get(13)?,
        completed_at: r.get(14)?,
        last_played_at: r.get(15)?,
        allow_mobile: r.get::<_, i64>(16)? != 0,
    })
}

fn dl_item(r: DlRaw) -> Result<DownloadItem> {
    Ok(DownloadItem {
        track_id: SereneId::from(r.track_id.as_str()),
        origin: enum_from(&r.origin)?,
        allow_mobile: r.allow_mobile,
        smart_reason: r.smart_reason,
        status: enum_from(&r.status)?,
        plugin_id: r.plugin_id,
        source_ref: r.source_ref,
        file_path: r.file_path,
        format: r.format.as_deref().map(enum_from).transpose()?,
        bitrate_kbps: r.bitrate_kbps.map(|v| v as u32),
        bytes_total: r.bytes_total.map(|v| v as u64),
        bytes_done: r.bytes_done as u64,
        attempts: r.attempts as u32,
        last_error: r.last_error,
        requested_at: r.requested_at,
        completed_at: r.completed_at,
        last_played_at: r.last_played_at,
    })
}

fn folder_by_path(conn: &Connection, path: &str) -> Result<Option<LocalFolder>> {
    conn.query_row(
        "SELECT f.path, f.added_at, f.last_scan_at, \
           (SELECT count(*) FROM local_files l WHERE l.folder_path = f.path) \
         FROM local_folders f WHERE f.path = ?1",
        [path],
        folder_from_row,
    )
    .optional()
    .db()
}

fn folder_from_row(r: &Row<'_>) -> rusqlite::Result<LocalFolder> {
    Ok(LocalFolder {
        path: r.get(0)?,
        added_at: r.get(1)?,
        last_scan_at: r.get(2)?,
        file_count: r.get::<_, i64>(3)? as u32,
    })
}

fn local_file_from_row(r: &Row<'_>) -> rusqlite::Result<(LocalFile, Option<String>)> {
    Ok((
        LocalFile {
            path: r.get(0)?,
            folder_path: r.get(1)?,
            track_id: r
                .get::<_, Option<String>>(2)?
                .map(|s| SereneId::from(s.as_str())),
            size: r.get::<_, i64>(3)? as u64,
            mtime: r.get(4)?,
            tags: LocalTags::default(),
        },
        r.get(5)?,
    ))
}

fn finish_file((mut f, tags): (LocalFile, Option<String>)) -> Result<LocalFile> {
    if let Some(t) = tags {
        f.tags = serde_json::from_str(&t)
            .map_err(|e| SereneError::Storage(format!("bad tags_json: {e}")))?;
    }
    Ok(f)
}

const LF_COLS: &str = "path, folder_path, track_id, size, mtime, tags_json";

#[async_trait]
impl DeviceStore for SqliteStore {
    async fn download(&self, track_id: &SereneId) -> Result<Option<DownloadItem>> {
        self.read(|c| {
            let raw = c
                .query_row(
                    &format!("SELECT {DL_COLS} FROM downloads WHERE track_id = ?1"),
                    [track_id.as_str()],
                    dl_raw,
                )
                .optional()
                .db()?;
            raw.map(dl_item).transpose()
        })
    }

    async fn downloads(&self, status: Option<DownloadStatus>) -> Result<Vec<DownloadItem>> {
        let status = status.map(|s| enum_str(&s)).transpose()?;
        self.read(|c| {
            let mut stmt = c
                .prepare(&format!(
                    "SELECT {DL_COLS} FROM downloads WHERE (?1 IS NULL OR status = ?1) \
                     ORDER BY requested_at, track_id"
                ))
                .db()?;
            let raws = stmt
                .query_map([status], dl_raw)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            raws.into_iter().map(dl_item).collect()
        })
    }

    async fn upsert_download(&self, item: &DownloadItem) -> Result<()> {
        if item.origin == DownloadOrigin::Smart && item.smart_reason.is_none() {
            return Err(SereneError::InvalidInput(
                "a smart download needs a smart_reason".into(),
            ));
        }
        let origin = enum_str(&item.origin)?;
        let status = enum_str(&item.status)?;
        let format = item.format.as_ref().map(enum_str).transpose()?;
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO downloads (track_id, origin, smart_reason, status, plugin_id, source_ref, \
                       file_path, format, bitrate_kbps, bytes_total, bytes_done, attempts, last_error, \
                       requested_at, completed_at, last_played_at, allow_mobile) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17) \
                     ON CONFLICT(track_id) DO UPDATE SET origin = excluded.origin, \
                       smart_reason = excluded.smart_reason, status = excluded.status, \
                       plugin_id = excluded.plugin_id, source_ref = excluded.source_ref, \
                       file_path = excluded.file_path, format = excluded.format, \
                       bitrate_kbps = excluded.bitrate_kbps, bytes_total = excluded.bytes_total, \
                       bytes_done = excluded.bytes_done, attempts = excluded.attempts, \
                       last_error = excluded.last_error, requested_at = excluded.requested_at, \
                       completed_at = excluded.completed_at, last_played_at = excluded.last_played_at, \
                       allow_mobile = excluded.allow_mobile",
                    params![
                        item.track_id.as_str(),
                        origin,
                        item.smart_reason,
                        status,
                        item.plugin_id,
                        item.source_ref,
                        item.file_path,
                        format,
                        item.bitrate_kbps.map(i64::from),
                        item.bytes_total.map(|v| v as i64),
                        item.bytes_done as i64,
                        i64::from(item.attempts),
                        item.last_error,
                        item.requested_at,
                        item.completed_at,
                        item.last_played_at,
                        i64::from(item.allow_mobile)
                    ],
                )
                .db()?;
            Ok(())
        })
    }

    async fn delete_download(&self, track_id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "DELETE FROM downloads WHERE track_id = ?1",
                    [track_id.as_str()],
                )
                .db()?;
            Ok(())
        })
    }

    async fn touch_download(&self, track_id: &SereneId, at: UnixMs) -> Result<()> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute(
                    "UPDATE downloads SET last_played_at = ?2 WHERE track_id = ?1",
                    params![track_id.as_str(), at],
                )
                .db()?;
            if n == 0 {
                return Err(not_found(format!("download {track_id}")));
            }
            Ok(())
        })
    }

    async fn download_rules(&self) -> Result<DownloadRules> {
        self.read(|c| {
            let (r, net, quality) = c
                .query_row(
                    "SELECT enabled, network, monthly_mobile_cap_mb, include_recent_playlists, \
                       include_recent_albums, include_liked, include_daily_mixes, recent_days, \
                       storage_limit_mb, only_while_charging, quality \
                     FROM download_rules WHERE id = 1",
                    [],
                    |r| {
                        Ok((
                            DownloadRules {
                                enabled: r.get::<_, i64>(0)? != 0,
                                network: NetworkPolicy::WifiOnly,
                                monthly_mobile_cap_mb: r
                                    .get::<_, Option<i64>>(2)?
                                    .map(|v| v as u32),
                                include_recent_playlists: r.get::<_, i64>(3)? != 0,
                                include_recent_albums: r.get::<_, i64>(4)? != 0,
                                include_liked: r.get::<_, i64>(5)? != 0,
                                include_daily_mixes: r.get::<_, i64>(6)? != 0,
                                recent_days: r.get::<_, i64>(7)? as u32,
                                storage_limit_mb: r.get::<_, i64>(8)? as u32,
                                only_while_charging: r.get::<_, i64>(9)? != 0,
                                quality: Default::default(),
                            },
                            r.get::<_, String>(1)?,
                            r.get::<_, String>(10)?,
                        ))
                    },
                )
                .db()?;
            Ok(DownloadRules {
                network: network_from(&net),
                quality: enum_from(&quality)?,
                ..r
            })
        })
    }

    async fn set_download_rules(&self, rules: &DownloadRules) -> Result<()> {
        if ![7, 14, 30].contains(&rules.recent_days) {
            return Err(SereneError::InvalidInput(
                "recent_days must be 7, 14 or 30".into(),
            ));
        }
        if rules.storage_limit_mb == 0 {
            return Err(SereneError::InvalidInput(
                "storage_limit_mb must be above 0".into(),
            ));
        }
        let quality = enum_str(&rules.quality)?;
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "UPDATE download_rules SET enabled = ?1, network = ?2, monthly_mobile_cap_mb = ?3, \
                       include_recent_playlists = ?4, include_recent_albums = ?5, include_liked = ?6, \
                       include_daily_mixes = ?7, recent_days = ?8, storage_limit_mb = ?9, \
                       only_while_charging = ?10, quality = ?11 WHERE id = 1",
                    params![
                        rules.enabled,
                        network_str(rules.network),
                        rules.monthly_mobile_cap_mb.map(i64::from),
                        rules.include_recent_playlists,
                        rules.include_recent_albums,
                        rules.include_liked,
                        rules.include_daily_mixes,
                        i64::from(rules.recent_days),
                        i64::from(rules.storage_limit_mb),
                        rules.only_while_charging,
                        quality
                    ],
                )
                .db()?;
            Ok(())
        })
    }

    async fn add_mobile_usage(&self, month: &str, bytes: u64) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO download_data_usage (month, mobile_bytes) VALUES (?1, ?2) \
                     ON CONFLICT(month) DO UPDATE SET mobile_bytes = mobile_bytes + excluded.mobile_bytes",
                    params![month, bytes as i64],
                )
                .db()?;
            Ok(())
        })
    }

    async fn mobile_usage(&self, month: &str) -> Result<u64> {
        self.read(|c| {
            let v: Option<i64> = c
                .query_row(
                    "SELECT mobile_bytes FROM download_data_usage WHERE month = ?1",
                    [month],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            Ok(v.unwrap_or(0) as u64)
        })
    }

    async fn add_play_day(&self, track_id: &SereneId, day: &str) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO download_play_days (track_id, day, plays) VALUES (?1, ?2, 1) \
                     ON CONFLICT(track_id, day) DO UPDATE SET plays = plays + 1",
                    params![track_id.as_str(), day],
                )
                .db()?;
            Ok(())
        })
    }

    async fn play_days(&self, track_id: &SereneId, since_day: &str) -> Result<Vec<u32>> {
        self.read(|c| {
            let mut st = c
                .prepare(
                    "SELECT plays FROM download_play_days \
                     WHERE track_id = ?1 AND day >= ?2 AND plays > 0 ORDER BY day",
                )
                .db()?;
            let rows = st
                .query_map(params![track_id.as_str(), since_day], |r| {
                    r.get::<_, i64>(0)
                })
                .db()?;
            let mut out = Vec::new();
            for r in rows {
                out.push(r.db()?.max(0) as u32);
            }
            Ok(out)
        })
    }

    async fn prune_play_days(&self, before_day: &str) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "DELETE FROM download_play_days WHERE day < ?1",
                    params![before_day],
                )
                .db()?;
            Ok(())
        })
    }

    async fn add_local_folder(&self, path: &str) -> Result<LocalFolder> {
        if path.trim().is_empty() {
            return Err(SereneError::InvalidInput("empty folder path".into()));
        }
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO local_folders (path, added_at) VALUES (?1, ?2) ON CONFLICT(path) DO NOTHING",
                    params![path, ctx.now],
                )
                .db()?;
            folder_by_path(ctx.tx, path)?.ok_or_else(|| not_found(format!("folder {path}")))
        })
    }

    async fn remove_local_folder(&self, path: &str) -> Result<()> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute("DELETE FROM local_folders WHERE path = ?1", [path])
                .db()?;
            if n == 0 {
                return Err(not_found(format!("folder {path}")));
            }
            Ok(())
        })
    }

    async fn local_folders(&self) -> Result<Vec<LocalFolder>> {
        self.read(|c| {
            let mut stmt = c
                .prepare(
                    "SELECT f.path, f.added_at, f.last_scan_at, \
                       (SELECT count(*) FROM local_files l WHERE l.folder_path = f.path) \
                     FROM local_folders f ORDER BY f.added_at, f.path",
                )
                .db()?;
            let rows = stmt
                .query_map([], folder_from_row)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(rows)
        })
    }

    async fn set_folder_scanned(&self, path: &str, at: UnixMs) -> Result<()> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute(
                    "UPDATE local_folders SET last_scan_at = ?2 WHERE path = ?1",
                    params![path, at],
                )
                .db()?;
            if n == 0 {
                return Err(not_found(format!("folder {path}")));
            }
            Ok(())
        })
    }

    async fn upsert_local_file(&self, file: &LocalFile) -> Result<()> {
        let tags = serde_json::to_string(&file.tags)
            .map_err(|e| SereneError::InvalidInput(format!("tags: {e}")))?;
        self.write(|ctx| {
            if folder_by_path(ctx.tx, &file.folder_path)?.is_none() {
                return Err(not_found(format!("folder {}", file.folder_path)));
            }
            ctx.tx
                .execute(
                    "INSERT INTO local_files (path, folder_path, track_id, size, mtime, tags_json) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6) \
                     ON CONFLICT(path) DO UPDATE SET folder_path = excluded.folder_path, \
                       track_id = excluded.track_id, size = excluded.size, mtime = excluded.mtime, \
                       tags_json = excluded.tags_json",
                    params![
                        file.path,
                        file.folder_path,
                        file.track_id.as_ref().map(SereneId::as_str),
                        file.size as i64,
                        file.mtime,
                        tags
                    ],
                )
                .db()?;
            Ok(())
        })
    }

    async fn remove_local_file(&self, path: &str) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute("DELETE FROM local_files WHERE path = ?1", [path])
                .db()?;
            Ok(())
        })
    }

    async fn local_files(&self, folder_path: Option<&str>) -> Result<Vec<LocalFile>> {
        self.read(|c| {
            let mut stmt = c
                .prepare(&format!(
                    "SELECT {LF_COLS} FROM local_files WHERE (?1 IS NULL OR folder_path = ?1) ORDER BY path"
                ))
                .db()?;
            let rows = stmt
                .query_map([folder_path], local_file_from_row)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            rows.into_iter().map(finish_file).collect()
        })
    }

    async fn local_file_for_track(&self, track_id: &SereneId) -> Result<Option<LocalFile>> {
        self.read(|c| {
            let row = c
                .query_row(
                    &format!("SELECT {LF_COLS} FROM local_files WHERE track_id = ?1 ORDER BY path LIMIT 1"),
                    [track_id.as_str()],
                    local_file_from_row,
                )
                .optional()
                .db()?;
            row.map(finish_file).transpose()
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests_common::store;

    /// Insert a bare track row (downloads and local files point at tracks).
    fn seed_track(s: &SqliteStore, id: &str) {
        s.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO tracks (id, title, artist_display, created_at, updated_at, updated_by) \
                     VALUES (?1, 't', 'a', 1, 1, 'x')",
                    [id],
                )
                .db()?;
            Ok(())
        })
        .unwrap();
    }

    fn item(id: &str, status: DownloadStatus, at: UnixMs) -> DownloadItem {
        DownloadItem {
            track_id: SereneId::from(id),
            origin: DownloadOrigin::Manual,
            allow_mobile: false,
            smart_reason: None,
            status,
            plugin_id: Some("p".into()),
            source_ref: Some("ref".into()),
            file_path: None,
            format: Some(StreamFormat::Opus),
            bitrate_kbps: Some(160),
            bytes_total: Some(5_000),
            bytes_done: 100,
            attempts: 1,
            last_error: None,
            requested_at: at,
            completed_at: None,
            last_played_at: None,
        }
    }

    fn outbox_count(s: &SqliteStore) -> i64 {
        s.read(|c| {
            c.query_row("SELECT count(*) FROM sync_outbox", [], |r| r.get(0))
                .db()
        })
        .unwrap()
    }

    #[tokio::test]
    async fn downloads_crud_filter_touch() {
        let s = store();
        seed_track(&s, "t1");
        seed_track(&s, "t2");
        let a = item("t1", DownloadStatus::Queued, 20);
        let mut b = item("t2", DownloadStatus::Done, 10);
        b.origin = DownloadOrigin::Smart;
        b.smart_reason = Some("liked".into());
        b.allow_mobile = true;
        s.upsert_download(&a).await.unwrap();
        s.upsert_download(&b).await.unwrap();
        assert_eq!(s.download(&a.track_id).await.unwrap(), Some(a.clone()));
        assert_eq!(s.download(&b.track_id).await.unwrap(), Some(b.clone()));
        assert!(s.download(&SereneId::from("zz")).await.unwrap().is_none());
        let all = s.downloads(None).await.unwrap();
        assert_eq!(
            all.iter().map(|d| d.track_id.as_str()).collect::<Vec<_>>(),
            ["t2", "t1"]
        );
        let done = s.downloads(Some(DownloadStatus::Done)).await.unwrap();
        assert_eq!(done, vec![b.clone()]);
        // Update in place.
        let mut a2 = a.clone();
        a2.status = DownloadStatus::Failed;
        a2.last_error = Some("x".into());
        a2.allow_mobile = true;
        s.upsert_download(&a2).await.unwrap();
        assert_eq!(s.download(&a.track_id).await.unwrap(), Some(a2));
        // A smart download needs a reason.
        let mut bad = item("t1", DownloadStatus::Queued, 1);
        bad.origin = DownloadOrigin::Smart;
        assert!(matches!(
            s.upsert_download(&bad).await,
            Err(SereneError::InvalidInput(_))
        ));
        s.touch_download(&a.track_id, 777).await.unwrap();
        assert_eq!(
            s.download(&a.track_id)
                .await
                .unwrap()
                .unwrap()
                .last_played_at,
            Some(777)
        );
        assert!(matches!(
            s.touch_download(&SereneId::from("zz"), 1).await,
            Err(SereneError::NotFound(_))
        ));
        s.delete_download(&a.track_id).await.unwrap();
        s.delete_download(&a.track_id).await.unwrap();
        assert!(s.download(&a.track_id).await.unwrap().is_none());
        assert_eq!(outbox_count(&s), 0);
    }

    #[tokio::test]
    async fn download_rules_round_trip() {
        let s = store();
        // The stored defaults are still the 0001 schema ones; the download
        // manager turns smart downloads on once (see `downloads.smart_on_v040`).
        assert_eq!(
            s.download_rules().await.unwrap(),
            DownloadRules {
                enabled: false,
                include_recent_playlists: true,
                include_recent_albums: true,
                ..DownloadRules::default()
            }
        );
        let r = DownloadRules {
            enabled: true,
            network: NetworkPolicy::Any,
            monthly_mobile_cap_mb: Some(500),
            include_recent_playlists: false,
            include_recent_albums: false,
            include_liked: true,
            include_daily_mixes: true,
            recent_days: 30,
            storage_limit_mb: 2048,
            only_while_charging: true,
            quality: StreamQuality::Lossless,
        };
        s.set_download_rules(&r).await.unwrap();
        assert_eq!(s.download_rules().await.unwrap(), r);
        let mut bad = r.clone();
        bad.recent_days = 5;
        assert!(s.set_download_rules(&bad).await.is_err());
        assert_eq!(s.download_rules().await.unwrap(), r);
    }

    #[tokio::test]
    async fn mobile_usage_accumulates() {
        let s = store();
        assert_eq!(s.mobile_usage("2026-12").await.unwrap(), 0);
        s.add_mobile_usage("2026-12", 1_000).await.unwrap();
        s.add_mobile_usage("2026-12", 2_500).await.unwrap();
        s.add_mobile_usage("2026-11", 7).await.unwrap();
        assert_eq!(s.mobile_usage("2026-12").await.unwrap(), 3_500);
        assert_eq!(s.mobile_usage("2026-11").await.unwrap(), 7);
    }

    #[tokio::test]
    async fn play_days_count_filter_prune() {
        let s = store();
        let t = SereneId::from_string("t1".to_string());
        let u = SereneId::from_string("t2".to_string());
        assert!(s.play_days(&t, "2026-01-01").await.unwrap().is_empty());
        s.add_play_day(&t, "2026-12-01").await.unwrap();
        s.add_play_day(&t, "2026-12-01").await.unwrap();
        s.add_play_day(&t, "2026-12-05").await.unwrap();
        s.add_play_day(&u, "2026-12-05").await.unwrap();
        assert_eq!(s.play_days(&t, "2026-12-01").await.unwrap(), vec![2, 1]);
        assert_eq!(s.play_days(&t, "2026-12-02").await.unwrap(), vec![1]);
        s.prune_play_days("2026-12-03").await.unwrap();
        assert_eq!(s.play_days(&t, "2026-12-01").await.unwrap(), vec![1]);
        assert_eq!(s.play_days(&u, "2026-12-01").await.unwrap(), vec![1]);
        assert_eq!(outbox_count(&s), 0);
    }

    fn lfile(path: &str, folder: &str, track: Option<&str>) -> LocalFile {
        LocalFile {
            path: path.into(),
            folder_path: folder.into(),
            track_id: track.map(SereneId::from),
            size: 1234,
            mtime: 99,
            tags: LocalTags {
                title: Some("Song".into()),
                artists: vec!["A".into(), "B".into()],
                track_number: Some(3),
                has_cover: true,
                ..Default::default()
            },
        }
    }

    #[tokio::test]
    async fn local_folders_and_files() {
        let s = store();
        seed_track(&s, "t1");
        assert!(s.add_local_folder("").await.is_err());
        let f = s.add_local_folder("/music").await.unwrap();
        assert_eq!((f.file_count, f.last_scan_at), (0, None));
        s.add_local_folder("/other").await.unwrap();
        let again = s.add_local_folder("/music").await.unwrap();
        assert_eq!(again.added_at, f.added_at);
        assert_eq!(s.local_folders().await.unwrap().len(), 2);

        assert!(matches!(
            s.upsert_local_file(&lfile("/x/a.mp3", "/x", None)).await,
            Err(SereneError::NotFound(_))
        ));
        let a = lfile("/music/a.mp3", "/music", Some("t1"));
        let b = lfile("/music/b.mp3", "/music", None);
        let c = lfile("/other/c.mp3", "/other", None);
        for f in [&a, &b, &c] {
            s.upsert_local_file(f).await.unwrap();
        }
        let mut a2 = a.clone();
        a2.size = 5;
        s.upsert_local_file(&a2).await.unwrap();
        assert_eq!(
            s.local_files(Some("/music")).await.unwrap(),
            vec![a2.clone(), b.clone()]
        );
        assert_eq!(s.local_files(None).await.unwrap().len(), 3);
        assert_eq!(
            s.local_file_for_track(&SereneId::from("t1")).await.unwrap(),
            Some(a2)
        );
        assert!(
            s.local_file_for_track(&SereneId::from("zz"))
                .await
                .unwrap()
                .is_none()
        );
        let folders = s.local_folders().await.unwrap();
        assert_eq!(folders[0].file_count, 2);

        s.set_folder_scanned("/music", 4242).await.unwrap();
        assert_eq!(folders_scan(&s, "/music").await, Some(4242));
        assert!(matches!(
            s.set_folder_scanned("/nope", 1).await,
            Err(SereneError::NotFound(_))
        ));

        s.remove_local_file("/music/b.mp3").await.unwrap();
        assert_eq!(s.local_files(Some("/music")).await.unwrap().len(), 1);
        s.remove_local_folder("/music").await.unwrap();
        assert_eq!(s.local_files(None).await.unwrap(), vec![c]);
        assert!(matches!(
            s.remove_local_folder("/music").await,
            Err(SereneError::NotFound(_))
        ));
        assert_eq!(outbox_count(&s), 0);
    }

    async fn folders_scan(s: &SqliteStore, path: &str) -> Option<UnixMs> {
        s.local_folders()
            .await
            .unwrap()
            .into_iter()
            .find(|f| f.path == path)
            .and_then(|f| f.last_scan_at)
    }
}
