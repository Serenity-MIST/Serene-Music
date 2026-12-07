//! Opening the database, migrations, the connection lock and the outbox helper.
//!
//! Every trait method runs its SQL inline under one `parking_lot::Mutex`
//! (statements take microseconds to a few milliseconds; the lock is never held
//! across an `.await`). Writes go through [`SqliteStore::write`], which wraps
//! the closure in one transaction, so a synced change and its `sync_outbox`
//! row always commit together.

use crate::wire;
use parking_lot::Mutex;
use rusqlite::{Connection, OptionalExtension, Transaction, params};
use serde_json::Value;
use serene_types::{DeviceId, OutboxOp, Result, SereneError, UnixMs, now_ms};
use std::path::Path;
use std::sync::Arc;

/// Numbered migrations, applied in order. `PRAGMA user_version` holds the
/// number of the last one applied. Never edit a shipped file; add a new one.
const MIGRATIONS: &[(u32, &str)] = &[
    (1, include_str!("../migrations/0001_initial.sql")),
    (
        2,
        include_str!("../migrations/0002_download_allow_mobile.sql"),
    ),
    (
        3,
        include_str!("../migrations/0003_drop_unused_default_settings.sql"),
    ),
];

/// `device_settings` key holding this install's id.
pub(crate) const DEVICE_ID_KEY: &str = "device_id";

/// The real store: all four store traits on one SQLite file. Cheap to clone
/// (an `Arc` inside); the Join chat wraps one instance in four `Arc<dyn ...>`.
#[derive(Clone)]
pub struct SqliteStore {
    inner: Arc<Inner>,
}

struct Inner {
    conn: Mutex<Connection>,
    device_id: DeviceId,
}

/// Turn any displayable error into `SereneError::Storage`.
pub(crate) fn storage(e: impl std::fmt::Display) -> SereneError {
    SereneError::Storage(e.to_string())
}

/// `SereneError::NotFound` with a message.
pub(crate) fn not_found(what: impl std::fmt::Display) -> SereneError {
    SereneError::NotFound(what.to_string())
}

/// Lets `?` work on rusqlite results inside store closures.
pub(crate) trait SqlResultExt<T> {
    fn db(self) -> Result<T>;
}

impl<T> SqlResultExt<T> for rusqlite::Result<T> {
    fn db(self) -> Result<T> {
        self.map_err(storage)
    }
}

/// What a write closure gets: the open transaction, this device's id and the
/// time to stamp as `updated_at` (one value for the whole transaction).
pub(crate) struct Ctx<'a> {
    pub tx: &'a Transaction<'a>,
    pub device: &'a str,
    pub now: UnixMs,
}

impl Ctx<'_> {
    /// Record a change to a synced row in `sync_outbox`, in this transaction.
    ///
    /// Call it **after** writing the row (with `updated_at = self.now`,
    /// `updated_by = self.device`). `key` holds the primary-key columns, e.g.
    /// `json!({"track_id": id})`. The payload is read back from the table and
    /// converted with [`wire::row_to_wire`], so it is exactly the row Supabase
    /// should hold (booleans as booleans, `*_json` columns as JSON, tracks and
    /// albums with `artists_json`). Use `OutboxOp::Delete` for tombstones and
    /// `OutboxOp::Insert` for play events.
    ///
    /// Each payload is the whole row, so a new upsert/delete replaces any
    /// older pending upsert/delete of the same row (the queue is saved after
    /// every change; without this the outbox would fill with stale copies).
    /// The new entry always gets a fresh `seq`: if the sync engine is
    /// uploading the old one right now, acking that old seq later can't drop
    /// the newer change. So outbox order is "last change" order, not
    /// foreign-key order; Supabase has no foreign keys between user tables,
    /// and a local replay should go table by table (`synced_tables()`).
    pub fn record_change(&self, table: &str, key: Value, op: OutboxOp) -> Result<()> {
        let payload = wire::row_to_wire(self.tx, table, &key)?
            .ok_or_else(|| storage(format!("outbox: {table} row {key} not found after write")))?;
        let key_json = key.to_string();
        if op != OutboxOp::Insert {
            self.tx
                .execute(
                    "DELETE FROM sync_outbox WHERE table_name = ?1 AND row_key_json = ?2 \
                     AND op IN ('upsert', 'delete')",
                    params![table, key_json],
                )
                .db()?;
        }
        self.tx
            .execute(
                "INSERT INTO sync_outbox (table_name, row_key_json, op, payload_json, created_at) \
                 VALUES (?1, ?2, ?3, ?4, ?5)",
                params![table, key_json, op_str(op), payload.to_string(), self.now],
            )
            .db()?;
        Ok(())
    }
}

/// `sync_outbox.op` string.
pub(crate) fn op_str(op: OutboxOp) -> &'static str {
    match op {
        OutboxOp::Upsert => "upsert",
        OutboxOp::Delete => "delete",
        OutboxOp::Insert => "insert",
    }
}

impl SqliteStore {
    /// Open (or create) the database at `path` (normally `<data_dir>/serene.db`),
    /// apply pending migrations and make this install's device id on first open.
    pub async fn open(path: impl AsRef<Path>) -> Result<Self> {
        let path = path.as_ref();
        if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
            std::fs::create_dir_all(dir)?;
        }
        let conn = Connection::open(path).db()?;
        Self::from_connection(conn, true)
    }

    /// A private in-memory database (tests, CLI dry runs).
    pub fn open_in_memory() -> Result<Self> {
        let conn = Connection::open_in_memory().db()?;
        Self::from_connection(conn, false)
    }

    fn from_connection(mut conn: Connection, wal: bool) -> Result<Self> {
        conn.busy_timeout(std::time::Duration::from_secs(5)).db()?;
        conn.pragma_update(None, "foreign_keys", "ON").db()?;
        if wal {
            // journal_mode returns a row, so query it rather than update.
            let _: String = conn
                .query_row("PRAGMA journal_mode = WAL", [], |r| r.get(0))
                .db()?;
        }
        conn.pragma_update(None, "synchronous", "NORMAL").db()?;
        migrate(&mut conn)?;
        let device_id = load_or_make_device_id(&conn)?;
        Ok(SqliteStore {
            inner: Arc::new(Inner {
                conn: Mutex::new(conn),
                device_id,
            }),
        })
    }

    /// This install's device id.
    pub fn device(&self) -> &DeviceId {
        &self.inner.device_id
    }

    /// Schema version (`PRAGMA user_version`).
    pub fn schema_version(&self) -> Result<u32> {
        self.read(|c| c.query_row("PRAGMA user_version", [], |r| r.get(0)).db())
    }

    /// Run read-only work on the connection.
    pub(crate) fn read<T>(&self, f: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        let conn = self.inner.conn.lock();
        f(&conn)
    }

    /// Run work in one transaction; commits if `f` returns `Ok`, rolls back otherwise.
    pub(crate) fn write<T>(&self, f: impl FnOnce(&Ctx) -> Result<T>) -> Result<T> {
        let mut conn = self.inner.conn.lock();
        let tx = conn.transaction().db()?;
        let out = {
            let ctx = Ctx {
                tx: &tx,
                device: self.inner.device_id.as_str(),
                now: now_ms(),
            };
            f(&ctx)?
        };
        tx.commit().db()?;
        Ok(out)
    }
}

fn migrate(conn: &mut Connection) -> Result<()> {
    let current: u32 = conn
        .query_row("PRAGMA user_version", [], |r| r.get(0))
        .db()?;
    for (number, sql) in MIGRATIONS {
        if *number <= current {
            continue;
        }
        let tx = conn.transaction().db()?;
        tx.execute_batch(sql)
            .map_err(|e| storage(format!("migration {number:04}: {e}")))?;
        tx.pragma_update(None, "user_version", number).db()?;
        tx.commit().db()?;
        tracing::info!(migration = number, "applied database migration");
    }
    Ok(())
}

fn load_or_make_device_id(conn: &Connection) -> Result<DeviceId> {
    let stored: Option<String> = conn
        .query_row(
            "SELECT value_json FROM device_settings WHERE key = ?1",
            [DEVICE_ID_KEY],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    if let Some(json) = stored {
        if let Ok(Value::String(id)) = serde_json::from_str::<Value>(&json) {
            if !id.is_empty() {
                return Ok(DeviceId(id));
            }
        }
    }
    let id = DeviceId::new();
    conn.execute(
        "INSERT INTO device_settings (key, value_json) VALUES (?1, ?2) \
         ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json",
        params![DEVICE_ID_KEY, Value::String(id.0.clone()).to_string()],
    )
    .db()?;
    Ok(id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn opens_migrates_and_keeps_device_id() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("sub").join("serene.db");
        let first = SqliteStore::open(&path).await.unwrap();
        assert_eq!(
            first.schema_version().unwrap(),
            MIGRATIONS.last().unwrap().0
        );
        let id = first.device().clone();
        drop(first);
        let again = SqliteStore::open(&path).await.unwrap();
        assert_eq!(again.device(), &id);
        assert_eq!(
            again.schema_version().unwrap(),
            MIGRATIONS.last().unwrap().0
        );
    }

    #[test]
    fn fts5_is_available() {
        let s = SqliteStore::open_in_memory().unwrap();
        let n: i64 = s
            .read(|c| {
                c.query_row("SELECT count(*) FROM tracks_fts", [], |r| r.get(0))
                    .db()
            })
            .unwrap();
        assert_eq!(n, 0);
    }

    #[test]
    fn write_rolls_back_on_error() {
        let s = SqliteStore::open_in_memory().unwrap();
        let r: Result<()> = s.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO device_settings (key, value_json) VALUES ('x', '1')",
                    [],
                )
                .db()?;
            Err(SereneError::Other("boom".into()))
        });
        assert!(r.is_err());
        let n: i64 = s
            .read(|c| {
                c.query_row(
                    "SELECT count(*) FROM device_settings WHERE key = 'x'",
                    [],
                    |r| r.get(0),
                )
                .db()
            })
            .unwrap();
        assert_eq!(n, 0);
    }
}
