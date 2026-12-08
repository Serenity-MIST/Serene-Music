//! The "wire" shape of synced rows: the JSON object a row has in Supabase
//! (`supabase/migrations/20261206000000_serene_initial.sql`), without `user_id`
//! and `server_updated_at`. Outbox payloads, `export_all` and `apply_remote`
//! all use it.
//!
//! Differences from the SQLite columns:
//! - flag columns (`deleted`, `explicit`, `shuffle`, ...) are JSON booleans,
//!   not 0/1;
//! - `*_json` columns are JSON values, not strings;
//! - `tracks` and `albums` carry their artist list as `artists_json`
//!   (tracks: `[{"artist_id", "role"}]`, albums: `["artist id", ...]`) instead
//!   of the local `track_artists` / `album_artists` child tables;
//! - the local-only `pk` column is left out.

use crate::db::SqlResultExt;
use rusqlite::Connection;
use rusqlite::types::ValueRef;
use serde_json::{Map, Value, json};
use serene_types::{Result, SereneError};

/// Synced tables in foreign-key order with their primary-key columns. Same
/// names in SQLite and Supabase, and the same order as the fakes.
pub const SYNCED_TABLES: &[(&str, &[&str])] = &[
    ("devices", &["id"]),
    ("artists", &["id"]),
    ("albums", &["id"]),
    ("tracks", &["id"]),
    (
        "provider_links",
        &["entity_type", "plugin_id", "provider_ref"],
    ),
    ("overrides", &["entity_type", "entity_id", "field"]),
    ("stream_picks", &["track_id"]),
    ("likes", &["track_id"]),
    ("saved_albums", &["album_id"]),
    ("followed_artists", &["artist_id"]),
    ("hidden", &["entity_type", "entity_id"]),
    ("folders", &["id"]),
    ("playlists", &["id"]),
    ("playlist_items", &["id"]),
    ("pins", &["entity_type", "entity_id"]),
    ("play_events", &["id"]),
    ("playback_state", &["id"]),
    ("repos", &["url"]),
    ("plugins", &["id"]),
    ("plugin_settings", &["plugin_id", "key"]),
    ("settings", &["key"]),
];

/// Columns stored as 0/1 locally and as booleans on the wire.
const BOOL_COLUMNS: &[(&str, &str)] = &[
    ("tracks", "explicit"),
    ("play_events", "completed"),
    ("play_events", "skipped"),
    ("play_events", "private"),
    ("playback_state", "shuffle"),
    ("repos", "enabled"),
    ("plugins", "enabled"),
    ("plugin_settings", "is_secret"),
];

/// Local-only columns never sent to the server.
const LOCAL_ONLY_COLUMNS: &[&str] = &["pk"];

/// Columns that exist locally and on the server but carry nothing across:
/// the server keeps only links for sources (repo URL, id, version, on/off),
/// never the manifest. They are left out of every wire row and ignored on
/// pull. The server columns are NOT NULL, so the sync crate fills them with
/// empty values on upload (`{}` and `[]`).
const NEVER_SENT_COLUMNS: &[(&str, &str)] =
    &[("plugins", "manifest_json"), ("plugins", "kinds_json")];

/// true if `column` of `table` never travels (see `NEVER_SENT_COLUMNS`).
pub fn is_never_sent(table: &str, column: &str) -> bool {
    NEVER_SENT_COLUMNS
        .iter()
        .any(|(t, c)| *t == table && *c == column)
}

/// Primary-key columns of a synced table, or `None` if `table` isn't synced.
pub fn key_columns(table: &str) -> Option<&'static [&'static str]> {
    SYNCED_TABLES
        .iter()
        .find(|(t, _)| *t == table)
        .map(|(_, k)| *k)
}

/// true if `column` of `table` is a flag (boolean on the wire). `deleted` is
/// a flag in every synced table.
pub fn is_bool_column(table: &str, column: &str) -> bool {
    column == "deleted"
        || BOOL_COLUMNS
            .iter()
            .any(|(t, c)| *t == table && *c == column)
}

/// true if the column holds JSON text locally (`*_json`), a JSON value on the wire.
pub fn is_json_column(column: &str) -> bool {
    column.ends_with("_json")
}

/// `{"col": value, ...}` of the key columns of `row`. `InvalidInput` for an
/// unknown table or a missing key column.
pub fn key_of(table: &str, row: &Value) -> Result<Value> {
    let cols = key_columns(table)
        .ok_or_else(|| SereneError::InvalidInput(format!("unknown synced table {table}")))?;
    let mut m = Map::new();
    for c in cols {
        let v = row
            .get(*c)
            .cloned()
            .ok_or_else(|| SereneError::InvalidInput(format!("{table} row without {c}")))?;
        m.insert((*c).to_string(), v);
    }
    Ok(Value::Object(m))
}

/// A JSON key value as SQL (strings stay strings, numbers stay numbers).
pub fn json_to_sql(v: &Value) -> rusqlite::types::Value {
    use rusqlite::types::Value as S;
    match v {
        Value::Null => S::Null,
        Value::Bool(b) => S::Integer(i64::from(*b)),
        Value::Number(n) => n
            .as_i64()
            .map(S::Integer)
            .or_else(|| n.as_f64().map(S::Real))
            .unwrap_or(S::Null),
        Value::String(s) => S::Text(s.clone()),
        other => S::Text(other.to_string()),
    }
}

/// One SQLite column value as JSON, converted for the wire.
fn cell_to_wire(table: &str, column: &str, v: ValueRef<'_>) -> Value {
    match v {
        ValueRef::Null => Value::Null,
        ValueRef::Integer(n) if is_bool_column(table, column) => Value::Bool(n != 0),
        ValueRef::Integer(n) => json!(n),
        ValueRef::Real(f) => json!(f),
        ValueRef::Text(t) => {
            let s = String::from_utf8_lossy(t).into_owned();
            if is_json_column(column) {
                serde_json::from_str(&s).unwrap_or(Value::String(s))
            } else {
                Value::String(s)
            }
        }
        ValueRef::Blob(b) => Value::String(String::from_utf8_lossy(b).into_owned()),
    }
}

/// Read one synced row (tombstones included) in its wire shape. `key` is
/// `{"col": value}` for every key column. `Ok(None)` if there's no such row.
pub fn row_to_wire(conn: &Connection, table: &str, key: &Value) -> Result<Option<Value>> {
    let cols = key_columns(table)
        .ok_or_else(|| SereneError::InvalidInput(format!("unknown synced table {table}")))?;
    let mut where_sql = Vec::with_capacity(cols.len());
    let mut args = Vec::with_capacity(cols.len());
    for (i, c) in cols.iter().enumerate() {
        where_sql.push(format!("{c} = ?{}", i + 1));
        let v = key
            .get(*c)
            .ok_or_else(|| SereneError::InvalidInput(format!("{table} key without {c}")))?;
        args.push(json_to_sql(v));
    }
    let sql = format!("SELECT * FROM {table} WHERE {}", where_sql.join(" AND "));
    let rows = select_wire(conn, table, &sql, rusqlite::params_from_iter(args))?;
    Ok(rows.into_iter().next())
}

/// Every row of a synced table (tombstones included) in its wire shape,
/// ordered by primary key.
pub fn table_to_wire(conn: &Connection, table: &str) -> Result<Vec<Value>> {
    let cols = key_columns(table)
        .ok_or_else(|| SereneError::InvalidInput(format!("unknown synced table {table}")))?;
    let sql = format!("SELECT * FROM {table} ORDER BY {}", cols.join(", "));
    select_wire(conn, table, &sql, [])
}

fn select_wire(
    conn: &Connection,
    table: &str,
    sql: &str,
    args: impl rusqlite::Params,
) -> Result<Vec<Value>> {
    let mut stmt = conn.prepare(sql).db()?;
    let names: Vec<String> = stmt.column_names().iter().map(|s| s.to_string()).collect();
    let mut rows = stmt.query(args).db()?;
    let mut out = Vec::new();
    while let Some(r) = rows.next().db()? {
        let mut m = Map::new();
        for (i, name) in names.iter().enumerate() {
            if LOCAL_ONLY_COLUMNS.contains(&name.as_str()) || is_never_sent(table, name) {
                continue;
            }
            m.insert(name.clone(), cell_to_wire(table, name, r.get_ref(i).db()?));
        }
        out.push(Value::Object(m));
    }
    drop(rows);
    for row in &mut out {
        add_artists_json(conn, table, row)?;
    }
    Ok(out)
}

/// Tracks and albums carry their artist list as `artists_json` on the wire.
fn add_artists_json(conn: &Connection, table: &str, row: &mut Value) -> Result<()> {
    let id = row
        .get("id")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let artists = match table {
        "tracks" => {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT artist_id, role FROM track_artists WHERE track_id = ?1 ORDER BY position",
                )
                .db()?;
            let list = stmt
                .query_map([&id], |r| {
                    Ok(json!({"artist_id": r.get::<_, String>(0)?, "role": r.get::<_, String>(1)?}))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Value::Array(list)
        }
        "albums" => {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT artist_id FROM album_artists WHERE album_id = ?1 ORDER BY position",
                )
                .db()?;
            let list = stmt
                .query_map([&id], |r| r.get::<_, String>(0).map(Value::String))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Value::Array(list)
        }
        _ => return Ok(()),
    };
    if let Some(o) = row.as_object_mut() {
        o.insert("artists_json".into(), artists);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::SqliteStore;
    use serene_types::OutboxOp;

    #[test]
    fn settings_row_round_trips_to_wire_with_outbox() {
        let s = SqliteStore::open_in_memory().unwrap();
        s.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO settings (key, value_json, updated_at, updated_by) VALUES ('a.b', '{\"x\":1}', ?1, ?2)",
                    rusqlite::params![ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change("settings", json!({"key": "a.b"}), OutboxOp::Upsert)
        })
        .unwrap();
        let (payload, op): (String, String) = s
            .read(|c| {
                c.query_row(
                    "SELECT payload_json, op FROM sync_outbox ORDER BY seq DESC LIMIT 1",
                    [],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .db()
            })
            .unwrap();
        let payload: Value = serde_json::from_str(&payload).unwrap();
        assert_eq!(op, "upsert");
        assert_eq!(payload["value_json"], json!({"x": 1}));
        assert_eq!(payload["deleted"], json!(false));
        assert_eq!(payload["updated_by"], json!(s.device().0));
    }

    #[test]
    fn default_settings_export_as_wire_rows() {
        let s = SqliteStore::open_in_memory().unwrap();
        let rows = s.read(|c| table_to_wire(c, "settings")).unwrap();
        let prio = rows
            .iter()
            .find(|r| r["key"] == "catalog.provider_priority")
            .unwrap();
        assert!(prio["value_json"].is_array());
        assert_eq!(prio["updated_by"], "default");
    }
}
