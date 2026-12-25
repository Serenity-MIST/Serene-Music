//! `SyncStore` on SQLite: the outbox, sync state, applying remote rows with
//! last-write-wins, and full export/import.

use crate::db::{SqlResultExt, SqliteStore, not_found};
use crate::wire::{self, SYNCED_TABLES};
use async_trait::async_trait;
use rusqlite::types::Value as Sql;
use rusqlite::{OptionalExtension, Transaction, params, params_from_iter};
use serde_json::Value;
use serene_types::traits::SyncStore;
use serene_types::*;
use std::collections::{BTreeMap, HashSet};

/// Entries that failed this often are dead: not offered, not counted (the
/// sync crate has the same number as `MAX_ATTEMPTS`). They stay stored.
const MAX_OUTBOX_ATTEMPTS: i64 = 10;

fn op_from(s: &str) -> Result<OutboxOp> {
    match s {
        "upsert" => Ok(OutboxOp::Upsert),
        "delete" => Ok(OutboxOp::Delete),
        "insert" => Ok(OutboxOp::Insert),
        other => Err(SereneError::Storage(format!("bad outbox op {other}"))),
    }
}

fn parse_json(s: &str) -> Result<Value> {
    serde_json::from_str(s).map_err(|e| SereneError::Storage(format!("bad stored json: {e}")))
}

/// Local column names of a synced table (without the local-only `pk`).
fn local_columns(tx: &Transaction, table: &str) -> Result<Vec<String>> {
    // `table` comes from SYNCED_TABLES, never from the caller.
    let mut stmt = tx.prepare(&format!("PRAGMA table_info({table})")).db()?;
    let cols = stmt
        .query_map([], |r| r.get::<_, String>(1))
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(cols.into_iter().filter(|c| c != "pk").collect())
}

/// A wire value as the SQL value for `column` of `table`.
fn wire_to_sql(table: &str, column: &str, v: &Value) -> Sql {
    if v.is_null() {
        return Sql::Null;
    }
    if wire::is_json_column(column) {
        return Sql::Text(v.to_string());
    }
    if wire::is_bool_column(table, column) {
        return match v {
            Value::Bool(b) => Sql::Integer(i64::from(*b)),
            Value::Number(n) => Sql::Integer(i64::from(n.as_i64().unwrap_or(0) != 0)),
            Value::String(s) => Sql::Integer(i64::from(s == "true" || s == "1")),
            _ => Sql::Null,
        };
    }
    wire::json_to_sql(v)
}

/// `(updated_at, updated_by)` of a stored row, if there is one.
fn stored_stamp(
    tx: &Transaction,
    table: &str,
    key_cols: &[&str],
    key_vals: &[Sql],
) -> Result<Option<(i64, String)>> {
    let where_sql: Vec<String> = key_cols
        .iter()
        .enumerate()
        .map(|(i, c)| format!("{c} = ?{}", i + 1))
        .collect();
    let sql = format!(
        "SELECT updated_at, updated_by FROM {table} WHERE {}",
        where_sql.join(" AND ")
    );
    tx.prepare_cached(&sql)
        .db()?
        .query_row(params_from_iter(key_vals.iter()), |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .optional()
        .db()
}

fn row_exists(tx: &Transaction, table: &str, key_cols: &[&str], key_vals: &[Sql]) -> Result<bool> {
    let where_sql: Vec<String> = key_cols
        .iter()
        .enumerate()
        .map(|(i, c)| format!("{c} = ?{}", i + 1))
        .collect();
    let sql = format!("SELECT 1 FROM {table} WHERE {}", where_sql.join(" AND "));
    Ok(tx
        .prepare_cached(&sql)
        .db()?
        .query_row(params_from_iter(key_vals.iter()), |_| Ok(()))
        .optional()
        .db()?
        .is_some())
}

/// Replace `track_artists` from the wire `artists_json` (`[{"artist_id","role"}]`).
fn rewrite_track_artists(tx: &Transaction, track_id: &str, list: &[Value]) -> Result<bool> {
    tx.execute("DELETE FROM track_artists WHERE track_id = ?1", [track_id])
        .db()?;
    let mut position = 0i64;
    let mut complete = true;
    for entry in list {
        let Some(artist_id) = entry.get("artist_id").and_then(Value::as_str) else {
            tracing::warn!(track = track_id, "track artist entry without artist_id");
            continue;
        };
        if !artist_exists(tx, artist_id)? {
            complete = false;
            continue;
        }
        let role = match entry.get("role").and_then(Value::as_str) {
            Some("featured") => "featured",
            _ => "main",
        };
        tx.execute(
            "INSERT INTO track_artists (track_id, position, artist_id, role) VALUES (?1, ?2, ?3, ?4)",
            params![track_id, position, artist_id, role],
        )
        .db()?;
        position += 1;
    }
    Ok(complete)
}

/// Replace `album_artists` from the wire `artists_json` (`["artist id", ...]`).
fn rewrite_album_artists(tx: &Transaction, album_id: &str, list: &[Value]) -> Result<bool> {
    tx.execute("DELETE FROM album_artists WHERE album_id = ?1", [album_id])
        .db()?;
    let mut position = 0i64;
    let mut complete = true;
    for entry in list {
        let id = entry
            .as_str()
            .or_else(|| entry.get("artist_id").and_then(Value::as_str));
        let Some(artist_id) = id else {
            tracing::warn!(album = album_id, "album artist entry is not an id");
            continue;
        };
        if !artist_exists(tx, artist_id)? {
            complete = false;
            continue;
        }
        tx.execute(
            "INSERT INTO album_artists (album_id, position, artist_id) VALUES (?1, ?2, ?3)",
            params![album_id, position, artist_id],
        )
        .db()?;
        position += 1;
    }
    Ok(complete)
}

/// `sync_state` key holding the artist lists that could not be fully applied.
const PENDING_LINKS_KEY: &str = "pending_artist_links";
/// A parked list that never completes is dropped (and logged once) after this.
const PENDING_MAX_AGE_MS: i64 = 30 * 24 * 3600 * 1000;
/// Never park more owners than this.
const PENDING_MAX: usize = 5000;

type Pending = serde_json::Map<String, Value>;

fn load_pending(tx: &Transaction) -> Result<Pending> {
    let raw: Option<String> = tx
        .query_row(
            "SELECT value_json FROM sync_state WHERE key = ?1",
            [PENDING_LINKS_KEY],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    Ok(raw
        .and_then(|s| serde_json::from_str::<Value>(&s).ok())
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default())
}

fn save_pending(tx: &Transaction, pending: &Pending) -> Result<()> {
    tx.execute(
        "INSERT INTO sync_state (key, value_json) VALUES (?1, ?2) \
         ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json",
        params![
            PENDING_LINKS_KEY,
            Value::Object(pending.clone()).to_string()
        ],
    )
    .db()?;
    Ok(())
}

/// Record (or clear) the artist list of a track/album after it was applied:
/// an incomplete list is parked and retried when artists arrive.
fn note_pending(
    tx: &Transaction,
    table: &str,
    id: &str,
    list: &[Value],
    complete: bool,
) -> Result<()> {
    let mut pending = load_pending(tx)?;
    let key = format!("{table}:{id}");
    if complete {
        if pending.remove(&key).is_some() {
            save_pending(tx, &pending)?;
        }
        return Ok(());
    }
    if let Some(entry) = pending.get_mut(&key) {
        entry["list"] = Value::Array(list.to_vec());
    } else if pending.len() >= PENDING_MAX {
        tracing::warn!(
            table,
            id,
            "too many parked artist links; this one is dropped"
        );
        return Ok(());
    } else {
        tracing::warn!(
            table,
            id,
            "artist not stored yet; link parked until it arrives"
        );
        pending.insert(key, serde_json::json!({"list": list, "since": now_ms()}));
    }
    save_pending(tx, &pending)
}

/// Re-apply parked artist lists whose artists have arrived. Drops (logging
/// once) lists parked longer than `PENDING_MAX_AGE_MS`.
fn retry_pending(tx: &Transaction) -> Result<()> {
    let mut pending = load_pending(tx)?;
    if pending.is_empty() {
        return Ok(());
    }
    let now = now_ms();
    let mut changed = false;
    for key in pending.keys().cloned().collect::<Vec<_>>() {
        let entry = pending[&key].clone();
        let since = entry.get("since").and_then(Value::as_i64).unwrap_or(now);
        let list: Vec<Value> = entry
            .get("list")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        let Some((table, id)) = key.split_once(':') else {
            pending.remove(&key);
            changed = true;
            continue;
        };
        let mut any_known = false;
        for e in &list {
            let aid = e
                .as_str()
                .or_else(|| e.get("artist_id").and_then(Value::as_str));
            if let Some(aid) = aid {
                if artist_exists(tx, aid)? {
                    any_known = true;
                    break;
                }
            }
        }
        if any_known && row_exists(tx, table, &["id"], &[Sql::Text(id.to_string())])? {
            let complete = match table {
                "tracks" => rewrite_track_artists(tx, id, &list)?,
                _ => rewrite_album_artists(tx, id, &list)?,
            };
            if complete {
                pending.remove(&key);
                changed = true;
                continue;
            }
        }
        if now - since > PENDING_MAX_AGE_MS {
            tracing::warn!(table, id, "artist never arrived; parked link dropped");
            pending.remove(&key);
            changed = true;
        }
    }
    if changed {
        save_pending(tx, &pending)?;
    }
    Ok(())
}

fn artist_exists(tx: &Transaction, id: &str) -> Result<bool> {
    Ok(tx
        .query_row("SELECT 1 FROM artists WHERE id = ?1", [id], |_| Ok(()))
        .optional()
        .db()?
        .is_some())
}

/// What a pulled `plugins` row (which carries no manifest) writes into the
/// local NOT NULL `manifest_json` / `kinds_json`: a placeholder built from the
/// row's id and version, so the row inserts and shows up as "files missing"
/// until the restore pass downloads the plugin and saves the real manifest.
/// The flag is true when the row already exists with the same version: the
/// stored manifest is still right and is kept (the placeholder only fills the
/// INSERT half, which SQLite checks for NOT NULL even when the row exists).
fn plugin_placeholder(
    tx: &Transaction,
    obj: &serde_json::Map<String, Value>,
) -> Result<(String, String, bool)> {
    let id = obj.get("id").and_then(Value::as_str).unwrap_or_default();
    let version = obj
        .get("version")
        .and_then(Value::as_str)
        .unwrap_or("0.0.0");
    let stored: Option<String> = tx
        .query_row("SELECT version FROM plugins WHERE id = ?1", [id], |r| {
            r.get(0)
        })
        .optional()
        .db()?;
    Ok((
        placeholder_manifest_json(id, version),
        "[]".to_string(),
        stored.as_deref() == Some(version),
    ))
}

/// The manifest JSON of a plugin known only by id and version (no kinds, no
/// functions). Sources treat a manifest with no kinds and no functions as
/// "not downloaded yet".
pub fn placeholder_manifest_json(id: &str, version: &str) -> String {
    serde_json::json!({
        "sdk": 1,
        "id": id,
        "name": id,
        "version": version,
        "kinds": [],
        "provides": [],
        "domains": [],
        "rateLimit": { "requests": 1, "perSeconds": 1.0 },
    })
    .to_string()
}

/// Apply wire rows to one table inside `tx`. Returns (applied, skipped).
/// Never writes to the outbox.
fn apply_rows(tx: &Transaction, table: &str, rows: &[Value]) -> Result<(u32, u32)> {
    let key_cols = wire::key_columns(table)
        .ok_or_else(|| SereneError::InvalidInput(format!("unknown synced table {table}")))?;
    let columns = local_columns(tx, table)?;
    let (mut applied, mut skipped) = (0u32, 0u32);
    let mut covers: HashSet<&str> = HashSet::new();
    for row in rows {
        let obj = row
            .as_object()
            .ok_or_else(|| SereneError::InvalidInput(format!("{table} row is not an object")))?;
        let key = wire::key_of(table, row)?;
        let key_vals: Vec<Sql> = key_cols
            .iter()
            .map(|c| wire::json_to_sql(&key[*c]))
            .collect();
        if table == "play_events" {
            if row_exists(tx, table, key_cols, &key_vals)? {
                skipped += 1;
                continue;
            }
        } else {
            let incoming_at = obj
                .get("updated_at")
                .and_then(Value::as_i64)
                .ok_or_else(|| {
                    SereneError::InvalidInput(format!("{table} row without updated_at"))
                })?;
            let incoming_by = obj.get("updated_by").and_then(Value::as_str).unwrap_or("");
            if let Some((at, by)) = stored_stamp(tx, table, key_cols, &key_vals)? {
                if (incoming_at, incoming_by) <= (at, by.as_str()) {
                    skipped += 1;
                    continue;
                }
            }
        }

        // The server never holds manifests: ignore them if an old row has one.
        let mut pairs: Vec<(&str, Sql)> = columns
            .iter()
            .filter(|c| obj.contains_key(c.as_str()) && !wire::is_never_sent(table, c))
            .map(|c| (c.as_str(), wire_to_sql(table, c, &obj[c.as_str()])))
            .collect();
        let mut keep_manifest = false;
        if table == "plugins" {
            let (m, k, keep) = plugin_placeholder(tx, obj)?;
            pairs.push(("manifest_json", Sql::Text(m)));
            pairs.push(("kinds_json", Sql::Text(k)));
            keep_manifest = keep;
        }
        let values: Vec<Sql> = pairs.iter().map(|(_, v)| v.clone()).collect();
        let placeholders: Vec<String> = (1..=pairs.len()).map(|i| format!("?{i}")).collect();
        let updates: Vec<String> = pairs
            .iter()
            .filter(|(c, _)| !key_cols.contains(c))
            .filter(|(c, _)| !(keep_manifest && (*c == "manifest_json" || *c == "kinds_json")))
            .map(|(c, _)| {
                if table == "tracks" && *c == "loudness_lufs" {
                    // Another device that never measured it must not wipe ours.
                    format!("{c} = COALESCE(excluded.{c}, {table}.{c})")
                } else if *c == "merged_into" {
                    // A device that hasn't heard of a merge must not undo it.
                    format!("{c} = COALESCE(excluded.{c}, {table}.{c})")
                } else {
                    format!("{c} = excluded.{c}")
                }
            })
            .collect();
        let conflict = if updates.is_empty() {
            "DO NOTHING".to_string()
        } else {
            format!("DO UPDATE SET {}", updates.join(", "))
        };
        let sql = format!(
            "INSERT INTO {table} ({}) VALUES ({}) ON CONFLICT({}) {conflict}",
            pairs.iter().map(|(c, _)| *c).collect::<Vec<_>>().join(", "),
            placeholders.join(", "),
            key_cols.join(", "),
        );
        tx.prepare_cached(&sql)
            .db()?
            .execute(params_from_iter(values.iter()))
            .db()?;

        if let Some(list) = obj.get("artists_json").and_then(Value::as_array) {
            let id = obj.get("id").and_then(Value::as_str).unwrap_or_default();
            match table {
                "tracks" => {
                    let ok = rewrite_track_artists(tx, id, list)?;
                    note_pending(tx, table, id, list, ok)?;
                }
                "albums" => {
                    let ok = rewrite_album_artists(tx, id, list)?;
                    note_pending(tx, table, id, list, ok)?;
                }
                _ => {}
            }
        }
        // An artist picture is never a cover or a video thumbnail, whichever
        // order the rows arrive in.
        match table {
            "artists" => {
                let id = obj.get("id").and_then(Value::as_str).unwrap_or_default();
                crate::art_guard::clear_for_artist(tx, id)?;
            }
            "tracks" | "albums" => {
                covers.extend(obj.get("artwork_url").and_then(Value::as_str));
            }
            _ => {}
        }
        applied += 1;
    }
    crate::art_guard::clear_for_covers(tx, &covers)?;
    // Artists may have just arrived for albums or tracks parked earlier.
    if matches!(table, "artists" | "albums" | "tracks") {
        retry_pending(tx)?;
    }
    Ok((applied, skipped))
}

#[async_trait]
impl SyncStore for SqliteStore {
    async fn outbox(&self, limit: u32) -> Result<Vec<OutboxEntry>> {
        self.read(|c| {
            let mut stmt = c
                .prepare(
                    "SELECT seq, table_name, row_key_json, op, payload_json, created_at, attempts, last_error \
                     FROM sync_outbox WHERE attempts < ?2 ORDER BY seq LIMIT ?1",
                )
                .db()?;
            let raws = stmt
                .query_map(params![i64::from(limit), MAX_OUTBOX_ATTEMPTS], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, String>(4)?,
                        r.get::<_, i64>(5)?,
                        r.get::<_, i64>(6)?,
                        r.get::<_, Option<String>>(7)?,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            raws.into_iter()
                .map(|(seq, table_name, key, op, payload, created_at, attempts, last_error)| {
                    Ok(OutboxEntry {
                        seq,
                        table_name,
                        row_key: parse_json(&key)?,
                        op: op_from(&op)?,
                        payload: parse_json(&payload)?,
                        created_at,
                        attempts: attempts as u32,
                        last_error,
                    })
                })
                .collect()
        })
    }

    async fn outbox_len(&self) -> Result<u32> {
        self.read(|c| {
            let n: i64 = c
                .query_row(
                    "SELECT count(*) FROM sync_outbox WHERE attempts < ?1",
                    [MAX_OUTBOX_ATTEMPTS],
                    |r| r.get(0),
                )
                .db()?;
            Ok(n as u32)
        })
    }

    async fn ack_outbox(&self, seqs: &[i64]) -> Result<()> {
        self.write(|ctx| {
            let mut stmt = ctx
                .tx
                .prepare("DELETE FROM sync_outbox WHERE seq = ?1")
                .db()?;
            for s in seqs {
                stmt.execute([s]).db()?;
            }
            Ok(())
        })
    }

    async fn fail_outbox(&self, seq: i64, error: &str) -> Result<()> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute(
                    "UPDATE sync_outbox SET attempts = attempts + 1, last_error = ?2 WHERE seq = ?1",
                    params![seq, error],
                )
                .db()?;
            if n == 0 {
                return Err(not_found(format!("outbox entry {seq}")));
            }
            Ok(())
        })
    }

    async fn sync_state(&self, key: &str) -> Result<Option<Value>> {
        self.read(|c| {
            let v: Option<String> = c
                .query_row(
                    "SELECT value_json FROM sync_state WHERE key = ?1",
                    [key],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            v.as_deref().map(parse_json).transpose()
        })
    }

    async fn set_sync_state(&self, key: &str, value: &Value) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO sync_state (key, value_json) VALUES (?1, ?2) \
                     ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json",
                    params![key, value.to_string()],
                )
                .db()?;
            Ok(())
        })
    }

    async fn apply_remote(&self, table: &str, rows: &[Value]) -> Result<(u32, u32)> {
        if wire::key_columns(table).is_none() {
            return Err(SereneError::InvalidInput(format!(
                "unknown synced table {table}"
            )));
        }
        self.write(|ctx| {
            ctx.tx
                .execute_batch("PRAGMA defer_foreign_keys = ON")
                .db()?;
            apply_rows(ctx.tx, table, rows)
        })
    }

    async fn export_all(&self) -> Result<BackupData> {
        let device_id = self.device().0.clone();
        self.read(|c| {
            let mut tables = BTreeMap::new();
            for (t, _) in SYNCED_TABLES {
                let mut rows = wire::table_to_wire(c, t)?;
                if *t == "play_events" {
                    // Private plays never leave the device.
                    rows.retain(|r| r.get("private") != Some(&Value::Bool(true)));
                }
                tables.insert((*t).to_string(), rows);
            }
            Ok(BackupData {
                version: 1,
                created_at: now_ms(),
                device_id,
                tables,
            })
        })
    }

    async fn import_all(&self, data: &BackupData) -> Result<RestoreReport> {
        if data.version != 1 {
            return Err(SereneError::InvalidInput(format!(
                "unsupported backup version {}",
                data.version
            )));
        }
        for t in data.tables.keys() {
            if wire::key_columns(t).is_none() {
                return Err(SereneError::InvalidInput(format!(
                    "unknown synced table {t}"
                )));
            }
        }
        self.write(|ctx| {
            ctx.tx
                .execute_batch("PRAGMA defer_foreign_keys = ON")
                .db()?;
            let mut report = RestoreReport::default();
            for (t, _) in SYNCED_TABLES {
                if let Some(rows) = data.tables.get(*t) {
                    let (applied, _) = apply_rows(ctx.tx, t, rows)?;
                    report.tables.push(((*t).to_string(), applied));
                }
            }
            report.finished_at = now_ms();
            Ok(report)
        })
    }

    fn synced_tables(&self) -> Vec<String> {
        SYNCED_TABLES
            .iter()
            .map(|(t, _)| (*t).to_string())
            .collect()
    }
}

/// Changes that could not be uploaded (kept, but out of the queue).
impl SqliteStore {
    /// How many outbox changes failed so often that sync gave up on them
    /// (`outbox()` and `outbox_len()` hide these).
    pub async fn failed_outbox_len(&self) -> Result<u32> {
        self.read(|c| {
            let n: i64 = c
                .query_row(
                    "SELECT count(*) FROM sync_outbox WHERE attempts >= ?1",
                    [MAX_OUTBOX_ATTEMPTS],
                    |r| r.get(0),
                )
                .db()?;
            Ok(n as u32)
        })
    }

    /// Give every failed change a fresh start (attempts back to 0, the last
    /// error text kept). Returns how many there were.
    pub async fn reset_failed_outbox(&self) -> Result<u32> {
        self.write(|ctx| {
            let n = ctx
                .tx
                .execute(
                    "UPDATE sync_outbox SET attempts = 0 WHERE attempts >= ?1",
                    [MAX_OUTBOX_ATTEMPTS],
                )
                .db()?;
            Ok(n as u32)
        })
    }

    /// For the start of a sync round: let each failed change have exactly one
    /// more try (attempts set to one below the limit, so one more failure
    /// puts it back out of the queue). Returns the sequence numbers revived.
    pub async fn revive_failed_outbox(&self) -> Result<Vec<i64>> {
        self.write(|ctx| {
            let seqs: Vec<i64> = {
                let mut stmt = ctx
                    .tx
                    .prepare("SELECT seq FROM sync_outbox WHERE attempts >= ?1 ORDER BY seq")
                    .db()?;
                stmt.query_map([MAX_OUTBOX_ATTEMPTS], |r| r.get(0))
                    .db()?
                    .collect::<rusqlite::Result<_>>()
                    .db()?
            };
            ctx.tx
                .execute(
                    "UPDATE sync_outbox SET attempts = ?1 WHERE attempts >= ?2",
                    params![MAX_OUTBOX_ATTEMPTS - 1, MAX_OUTBOX_ATTEMPTS],
                )
                .db()?;
            Ok(seqs)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::tests_common::store;
    use serde_json::json;
    use serene_types::traits::PluginStore;

    fn count(s: &SqliteStore, sql: &str) -> i64 {
        s.read(|c| c.query_row(sql, [], |r| r.get(0)).db()).unwrap()
    }

    fn wire_track(id: &str, at: i64, by: &str, title: &str) -> Value {
        json!({
            "id": id, "title": title, "artist_display": "Daft Punk",
            "album_id": null, "album_display": null, "duration_ms": 200000, "isrc": null,
            "mbid": null, "track_number": 1, "disc_number": null, "explicit": true,
            "release_date": null, "bpm": null, "genres_json": ["electronic"],
            "credits_json": null, "artwork_url": null, "loudness_lufs": null,
            "merged_into": null, "created_at": 10, "updated_at": at, "updated_by": by,
            "deleted": false,
            "artists_json": [{"artist_id": "ar1", "role": "main"}, {"artist_id": "ghost", "role": "featured"}],
            "user_id": "u1", "server_updated_at": "2026-01-01T00:00:00Z"
        })
    }

    fn wire_artist(id: &str, at: i64) -> Value {
        json!({"id": id, "name": "Daft Punk", "created_at": 5, "updated_at": at, "updated_by": "dev",
               "deleted": false, "extra_server_column": 1})
    }

    fn wire_album(id: &str, artists: &[&str]) -> Value {
        json!({
            "id": id, "title": id, "artist_display": "x", "album_type": "album",
            "created_at": 1, "updated_at": 100, "updated_by": "dev", "deleted": false,
            "artists_json": artists
        })
    }

    #[tokio::test]
    async fn albums_pulled_before_their_artists_end_with_every_link() {
        let s = store();
        let albums: Vec<Value> = (0..5)
            .map(|i| wire_album(&format!("al{i}"), &["ar1", "ar2"]))
            .collect();
        s.apply_remote("albums", &albums).await.unwrap();
        assert_eq!(count(&s, "SELECT count(*) FROM albums"), 5);
        assert_eq!(count(&s, "SELECT count(*) FROM album_artists"), 0);
        // One artist arrives: still parked for the other.
        s.apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        assert_eq!(count(&s, "SELECT count(*) FROM album_artists"), 5);
        // Next round: the second parent arrives and the lists complete in order.
        s.apply_remote("artists", &[wire_artist("ar2", 100)])
            .await
            .unwrap();
        assert_eq!(count(&s, "SELECT count(*) FROM album_artists"), 10);
        assert_eq!(
            count(
                &s,
                "SELECT artist_id = 'ar2' FROM album_artists WHERE album_id = 'al0' AND position = 1"
            ),
            1
        );
        // Nothing stays parked.
        assert_eq!(
            s.sync_state("pending_artist_links").await.unwrap(),
            Some(json!({}))
        );
    }

    #[tokio::test]
    async fn a_parked_link_never_loops_and_old_ones_are_dropped() {
        let s = store();
        s.apply_remote("albums", &[wire_album("al1", &["never"])])
            .await
            .unwrap();
        // Other batches come and go without the artist: no error, still parked.
        s.apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        let parked = s.sync_state("pending_artist_links").await.unwrap().unwrap();
        assert!(parked.get("albums:al1").is_some());
        // Age it past the cap: the next batch drops it.
        let mut old = parked.clone();
        old["albums:al1"]["since"] = json!(1);
        s.set_sync_state("pending_artist_links", &old)
            .await
            .unwrap();
        s.apply_remote("artists", &[wire_artist("ar2", 100)])
            .await
            .unwrap();
        assert_eq!(
            s.sync_state("pending_artist_links").await.unwrap(),
            Some(json!({}))
        );
        assert_eq!(count(&s, "SELECT count(*) FROM albums"), 1);
    }

    #[tokio::test]
    async fn outbox_order_ack_fail_and_state() {
        let s = store();
        s.add_repo("https://a", None).await.unwrap();
        s.add_repo("https://b", None).await.unwrap();
        s.remove_repo("https://a").await.unwrap();
        // The delete of "a" replaced its pending upsert and moved to the end.
        assert_eq!(s.outbox_len().await.unwrap(), 2);
        let all = s.outbox(10).await.unwrap();
        assert_eq!(all.len(), 2);
        assert!(all.windows(2).all(|w| w[0].seq < w[1].seq));
        assert_eq!(all[0].table_name, "repos");
        assert_eq!(all[0].row_key, json!({"url": "https://b"}));
        assert_eq!(all[0].op, OutboxOp::Upsert);
        assert_eq!(all[0].payload["enabled"], json!(true));
        assert_eq!(all[1].row_key, json!({"url": "https://a"}));
        assert_eq!(all[1].op, OutboxOp::Delete);
        assert_eq!(all[1].payload["deleted"], json!(true));
        assert_eq!(s.outbox(1).await.unwrap().len(), 1);
        s.fail_outbox(all[0].seq, "offline").await.unwrap();
        s.fail_outbox(all[0].seq, "offline again").await.unwrap();
        let first = &s.outbox(1).await.unwrap()[0];
        assert_eq!(
            (first.attempts, first.last_error.as_deref()),
            (2, Some("offline again"))
        );
        assert!(matches!(
            s.fail_outbox(9999, "x").await,
            Err(SereneError::NotFound(_))
        ));
        s.ack_outbox(&[all[0].seq]).await.unwrap();
        assert_eq!(s.outbox_len().await.unwrap(), 1);
        assert_eq!(s.outbox(10).await.unwrap()[0].seq, all[1].seq);
        // Acking an entry that a newer change already replaced is harmless.
        s.add_repo("https://c", None).await.unwrap();
        let c_seq = s.outbox(10).await.unwrap()[1].seq;
        s.remove_repo("https://c").await.unwrap();
        s.ack_outbox(&[c_seq]).await.unwrap();
        let left = s.outbox(10).await.unwrap();
        assert_eq!(left.len(), 2);
        assert_eq!(left[1].row_key, json!({"url": "https://c"}));
        assert_eq!(left[1].op, OutboxOp::Delete);

        assert_eq!(s.sync_state("cursor").await.unwrap(), None);
        s.set_sync_state("cursor", &json!({"a": "2026"}))
            .await
            .unwrap();
        s.set_sync_state("cursor", &json!({"a": "2027"}))
            .await
            .unwrap();
        assert_eq!(
            s.sync_state("cursor").await.unwrap(),
            Some(json!({"a": "2027"}))
        );
    }

    #[tokio::test]
    async fn dead_outbox_rows_are_neither_offered_nor_counted() {
        let s = store();
        s.add_repo("https://a", None).await.unwrap();
        s.add_repo("https://b", None).await.unwrap();
        let all = s.outbox(10).await.unwrap();
        for _ in 0..MAX_OUTBOX_ATTEMPTS {
            s.fail_outbox(all[0].seq, "refused").await.unwrap();
        }
        let live = s.outbox(1).await.unwrap();
        assert_eq!(live.len(), 1);
        assert_eq!(
            live[0].seq, all[1].seq,
            "a dead row does not fill the window"
        );
        assert_eq!(s.outbox_len().await.unwrap(), 1);
    }

    #[tokio::test]
    async fn synced_tables_in_order() {
        let s = store();
        let t = s.synced_tables();
        assert_eq!(t.len(), SYNCED_TABLES.len());
        assert_eq!(t[0], "devices");
        assert_eq!(t.last().unwrap(), "settings");
    }

    #[tokio::test]
    async fn apply_remote_lww_and_ignored_columns() {
        let s = store();
        assert!(matches!(
            s.apply_remote("nope", &[]).await,
            Err(SereneError::InvalidInput(_))
        ));
        let (a, k) = s
            .apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        assert_eq!((a, k), (1, 0));
        // Older and equal are skipped; newer applies.
        let mut older = wire_artist("ar1", 50);
        older["name"] = json!("Old");
        let mut newer = wire_artist("ar1", 200);
        newer["name"] = json!("New");
        assert_eq!(
            s.apply_remote("artists", &[older.clone()]).await.unwrap(),
            (0, 1)
        );
        assert_eq!(
            s.apply_remote("artists", &[wire_artist("ar1", 100)])
                .await
                .unwrap(),
            (0, 1)
        );
        assert_eq!(s.apply_remote("artists", &[newer]).await.unwrap(), (1, 0));
        let name: String = s
            .read(|c| {
                c.query_row("SELECT name FROM artists WHERE id = 'ar1'", [], |r| {
                    r.get(0)
                })
                .db()
            })
            .unwrap();
        assert_eq!(name, "New");
        // Same time: the larger updated_by wins.
        let mut tie = wire_artist("ar1", 200);
        tie["updated_by"] = json!("zzz");
        tie["name"] = json!("Tie");
        assert_eq!(s.apply_remote("artists", &[tie]).await.unwrap(), (1, 0));
        assert_eq!(s.outbox_len().await.unwrap(), 0);
        // Missing updated_at is invalid.
        assert!(
            s.apply_remote("artists", &[json!({"id": "x", "name": "n"})])
                .await
                .is_err()
        );
    }

    #[tokio::test]
    async fn apply_remote_tombstone_and_bool_json_conversion() {
        let s = store();
        s.apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        s.apply_remote("tracks", &[wire_track("t1", 100, "dev", "One")])
            .await
            .unwrap();
        let (explicit, genres): (i64, String) = s
            .read(|c| {
                c.query_row(
                    "SELECT explicit, genres_json FROM tracks WHERE id = 't1'",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .db()
            })
            .unwrap();
        assert_eq!(explicit, 1);
        assert_eq!(genres, "[\"electronic\"]");
        let mut dead = wire_track("t1", 300, "dev", "One");
        dead["deleted"] = json!(true);
        assert_eq!(s.apply_remote("tracks", &[dead]).await.unwrap(), (1, 0));
        assert_eq!(count(&s, "SELECT deleted FROM tracks WHERE id = 't1'"), 1);
        // The pk stays the same through upserts.
        assert_eq!(count(&s, "SELECT count(*) FROM tracks"), 1);
    }

    #[tokio::test]
    async fn apply_remote_tracks_artists_and_fts() {
        let s = store();
        s.apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        s.apply_remote("tracks", &[wire_track("t1", 100, "dev", "Harder Better")])
            .await
            .unwrap();
        // The unknown artist "ghost" is skipped.
        assert_eq!(
            count(
                &s,
                "SELECT count(*) FROM track_artists WHERE track_id = 't1'"
            ),
            1
        );
        assert_eq!(
            count(
                &s,
                "SELECT count(*) FROM tracks_fts WHERE tracks_fts MATCH 'harder'"
            ),
            1
        );
        // A rename updates FTS, and the artist list is rewritten.
        let mut t = wire_track("t1", 200, "dev", "Around the World");
        t["artists_json"] = json!([]);
        s.apply_remote("tracks", &[t]).await.unwrap();
        assert_eq!(
            count(
                &s,
                "SELECT count(*) FROM track_artists WHERE track_id = 't1'"
            ),
            0
        );
        assert_eq!(
            count(
                &s,
                "SELECT count(*) FROM tracks_fts WHERE tracks_fts MATCH 'harder'"
            ),
            0
        );
        assert_eq!(
            count(
                &s,
                "SELECT count(*) FROM tracks_fts WHERE tracks_fts MATCH 'around'"
            ),
            1
        );
        // Albums.
        let album = json!({
            "id": "al1", "title": "Discovery", "artist_display": "Daft Punk", "album_type": "album",
            "created_at": 1, "updated_at": 100, "updated_by": "dev", "deleted": false,
            "artists_json": ["ar1", "ghost"]
        });
        s.apply_remote("albums", &[album]).await.unwrap();
        assert_eq!(
            count(
                &s,
                "SELECT count(*) FROM album_artists WHERE album_id = 'al1'"
            ),
            1
        );
        assert_eq!(s.outbox_len().await.unwrap(), 0);
    }

    #[tokio::test]
    async fn apply_remote_play_events_insert_only() {
        let s = store();
        s.apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        s.apply_remote("tracks", &[wire_track("t1", 100, "dev", "One")])
            .await
            .unwrap();
        let ev = json!({"id": "e1", "track_id": "t1", "device_id": "d", "started_at": 5,
            "seconds_played": 30, "track_duration_ms": null, "completed": true, "skipped": false,
            "private": false, "context_type": null, "context_id": null, "plugin_id": "p",
            "tz_offset_min": 60, "user_id": "u"});
        assert_eq!(
            s.apply_remote("play_events", std::slice::from_ref(&ev))
                .await
                .unwrap(),
            (1, 0)
        );
        let mut changed = ev.clone();
        changed["seconds_played"] = json!(99);
        assert_eq!(
            s.apply_remote("play_events", &[ev, changed]).await.unwrap(),
            (0, 2)
        );
        assert_eq!(
            count(&s, "SELECT seconds_played FROM play_events WHERE id = 'e1'"),
            30
        );
        assert_eq!(
            count(&s, "SELECT completed FROM play_events WHERE id = 'e1'"),
            1
        );
        assert_eq!(s.outbox_len().await.unwrap(), 0);
    }

    #[tokio::test]
    async fn outbox_payload_applies_to_other_store() {
        let a = store();
        let b = store();
        a.add_repo("https://r", Some("R")).await.unwrap();
        a.save_plugin(&plugin_for_test("demo"), &[]).await.unwrap();
        a.set_plugin_setting("demo", "k", &json!({"x": [1, 2]}), true)
            .await
            .unwrap();
        a.set_plugin_enabled("demo", false).await.unwrap();
        // Replay like a pull: table by table in foreign-key order.
        let entries = a.outbox(100).await.unwrap();
        for t in a.synced_tables() {
            let rows: Vec<Value> = entries
                .iter()
                .filter(|e| e.table_name == t)
                .map(|e| e.payload.clone())
                .collect();
            if !rows.is_empty() {
                b.apply_remote(&t, &rows).await.unwrap();
            }
        }
        assert_eq!(b.outbox_len().await.unwrap(), 0);
        for t in ["repos", "plugins", "plugin_settings"] {
            let ra = a.read(|c| wire::table_to_wire(c, t)).unwrap();
            let rb = b.read(|c| wire::table_to_wire(c, t)).unwrap();
            assert_eq!(ra, rb, "table {t}");
        }
        assert!(!b.plugin("demo").await.unwrap().unwrap().enabled);
    }

    #[tokio::test]
    async fn a_pulled_plugin_row_at_the_same_version_saves_and_keeps_the_manifest() {
        let a = store();
        a.save_plugin(&plugin_for_test("demo"), &[]).await.unwrap();
        let mut row = a
            .read(|c| wire::table_to_wire(c, "plugins"))
            .unwrap()
            .remove(0);
        // The server copy: same version, newer stamp, no manifest columns.
        let o = row.as_object_mut().unwrap();
        o.remove("manifest_json");
        o.remove("kinds_json");
        let at = o["updated_at"].as_i64().unwrap() + 1;
        o.insert("updated_at".into(), json!(at));
        o.insert("enabled".into(), json!(false));
        a.apply_remote("plugins", &[row]).await.unwrap();
        let p = a.plugin("demo").await.unwrap().unwrap();
        assert!(!p.enabled, "the pulled change was saved");
        assert_eq!(p.manifest.provides.len(), 1, "the real manifest was kept");
    }

    fn plugin_for_test(id: &str) -> InstalledPlugin {
        InstalledPlugin {
            manifest: serde_json::from_value(json!({
                "sdk": 1, "id": id, "name": id, "version": "1.0.0",
                "kinds": ["source"], "provides": ["search"],
                "rateLimit": {"requests": 5, "perSeconds": 1.0}, "domains": []
            }))
            .unwrap(),
            repo_url: Some("https://r".into()),
            enabled: true,
            source_rank: Some(2),
            installed_at: 5,
            updated_at: 5,
        }
    }

    fn strip(mut d: BackupData) -> BTreeMap<String, Vec<Value>> {
        d.created_at = 0;
        d.tables
    }

    #[tokio::test]
    async fn export_import_round_trip() {
        let a = store();
        a.apply_remote("artists", &[wire_artist("ar1", 100)])
            .await
            .unwrap();
        a.apply_remote("tracks", &[wire_track("t1", 100, "dev", "One")])
            .await
            .unwrap();
        a.add_repo("https://r", Some("R")).await.unwrap();
        a.save_plugin(&plugin_for_test("demo"), &[]).await.unwrap();
        a.set_plugin_setting("demo", "k", &json!("v"), false)
            .await
            .unwrap();
        a.set_plugin_setting("demo", "gone", &json!(1), false)
            .await
            .unwrap();
        a.remove_plugin("demo").await.unwrap();
        a.save_plugin(&plugin_for_test("keep"), &[]).await.unwrap();
        a.apply_remote(
            "play_events",
            &[
                json!({"id": "e1", "track_id": "t1", "device_id": "d", "started_at": 5,
                "seconds_played": 30, "completed": false, "skipped": false, "private": false,
                "tz_offset_min": 0}),
                json!({"id": "e2", "track_id": "t1", "device_id": "d", "started_at": 6,
                "seconds_played": 30, "completed": false, "skipped": false, "private": true,
                "tz_offset_min": 0}),
            ],
        )
        .await
        .unwrap();

        let data = a.export_all().await.unwrap();
        assert_eq!(data.version, 1);
        assert_eq!(data.device_id, a.device().0);
        assert_eq!(data.tables.len(), SYNCED_TABLES.len());
        // Tombstones are included; private plays are not.
        assert!(
            data.tables["plugins"]
                .iter()
                .any(|r| r["deleted"] == json!(true))
        );
        assert_eq!(data.tables["play_events"].len(), 1);

        let b = store();
        let report = b.import_all(&data).await.unwrap();
        assert_eq!(report.plugins_reinstalled, 0);
        assert_eq!(report.tables.len(), SYNCED_TABLES.len());
        let applied = |t: &str| report.tables.iter().find(|(n, _)| n == t).unwrap().1;
        assert_eq!(applied("tracks"), 1);
        assert_eq!(applied("plugins"), 2);
        assert_eq!(b.outbox_len().await.unwrap(), 0);
        assert_eq!(strip(b.export_all().await.unwrap()), strip(data.clone()));
        // Importing again changes nothing.
        let again = b.import_all(&data).await.unwrap();
        assert!(again.tables.iter().all(|(_, n)| *n == 0));
        assert!(b.plugin("keep").await.unwrap().is_some());
        assert!(b.plugin("demo").await.unwrap().is_none());

        let mut bad = data;
        bad.version = 2;
        assert!(b.import_all(&bad).await.is_err());
    }

    fn stored_loudness(s: &SqliteStore) -> Option<f64> {
        s.read(|c| {
            c.query_row(
                "SELECT loudness_lufs FROM tracks WHERE id = 'tl1'",
                [],
                |r| r.get::<_, Option<f64>>(0),
            )
            .db()
        })
        .unwrap()
    }

    #[tokio::test]
    async fn a_newer_pulled_track_without_loudness_keeps_the_measured_value() {
        let s = store();
        let mut row = wire_track("tl1", 100, "dev-a", "Song");
        row["loudness_lufs"] = json!(-9.0);
        s.apply_remote("tracks", &[row]).await.unwrap();
        assert_eq!(stored_loudness(&s), Some(-9.0));
        // Newer row from another device that never measured it.
        let mut newer = wire_track("tl1", 200, "dev-b", "Song (remaster)");
        newer["loudness_lufs"] = Value::Null;
        s.apply_remote("tracks", &[newer]).await.unwrap();
        assert_eq!(stored_loudness(&s), Some(-9.0), "kept");
        let title: String = s
            .read(|c| {
                c.query_row("SELECT title FROM tracks WHERE id = 'tl1'", [], |r| {
                    r.get(0)
                })
                .db()
            })
            .unwrap();
        assert_eq!(
            title, "Song (remaster)",
            "the rest of the row still updated"
        );
        // A newer row that has a value replaces it.
        let mut newest = wire_track("tl1", 300, "dev-b", "Song (remaster)");
        newest["loudness_lufs"] = json!(-7.0);
        s.apply_remote("tracks", &[newest]).await.unwrap();
        assert_eq!(stored_loudness(&s), Some(-7.0));
    }

    /// Another device's clock runs ahead: a change made here still wins.
    #[tokio::test]
    async fn a_change_made_here_is_newer_than_the_row_it_changes() {
        use serene_types::traits::LibraryStore;
        let s = store();
        let ahead = now_ms() + 3_600_000;
        let theirs = json!({"key": "a.b", "value_json": 1, "updated_at": ahead,
                            "updated_by": "other", "deleted": false});
        s.apply_remote("settings", std::slice::from_ref(&theirs))
            .await
            .unwrap();
        s.set_setting("a.b", &json!(2)).await.unwrap();
        let sent = s.outbox(10).await.unwrap().pop().unwrap().payload;
        assert_eq!(sent["updated_at"], json!(ahead + 1));
        // Their old row comes in again: ours stays. A newer one still wins.
        s.apply_remote("settings", std::slice::from_ref(&theirs))
            .await
            .unwrap();
        assert_eq!(s.setting("a.b").await.unwrap(), Some(json!(2)));
        let mut newer = theirs;
        newer["updated_at"] = json!(ahead + 5);
        s.apply_remote("settings", &[newer]).await.unwrap();
        assert_eq!(s.setting("a.b").await.unwrap(), Some(json!(1)));
    }
}
