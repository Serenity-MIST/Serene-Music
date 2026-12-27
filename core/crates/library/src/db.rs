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
use std::sync::atomic::{AtomicUsize, Ordering};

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
    (4, include_str!("../migrations/0004_download_play_days.sql")),
    (
        5,
        include_str!("../migrations/0005_clear_artist_cover_art.sql"),
    ),
    (
        6,
        include_str!("../migrations/0006_history_import_pending.sql"),
    ),
    (7, include_str!("../migrations/0007_import_songs.sql")),
    (8, include_str!("../migrations/0008_indexes.sql")),
    (9, include_str!("../migrations/0009_other_letters.sql")),
];

/// `device_settings` key holding this install's id.
pub(crate) const DEVICE_ID_KEY: &str = "device_id";

/// Memory for pages of the database (negative = KiB): enough for the search
/// index and the songs it points at, so a search does not read them again.
const CACHE_KIB: i32 = -8192;

/// Read-only connections. Each keeps at most 2 MB of pages.
const READERS: usize = 3;

/// The real store: all four store traits on one SQLite file. Cheap to clone
/// (an `Arc` inside); the Join chat wraps one instance in four `Arc<dyn ...>`.
#[derive(Clone)]
pub struct SqliteStore {
    inner: Arc<Inner>,
}

struct Inner {
    conn: Mutex<Connection>,
    /// Read-only connections (file databases only), so reads don't wait behind
    /// a write or behind each other. WAL lets them read while `conn` writes,
    /// and see everything it committed. Empty for in-memory databases.
    ro: Vec<Mutex<Connection>>,
    /// Which reader the next long read waits for when they are all busy.
    turn: AtomicUsize,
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
                .prepare_cached(
                    "DELETE FROM sync_outbox WHERE table_name = ?1 AND row_key_json = ?2 \
                     AND op IN ('upsert', 'delete')",
                )
                .db()?
                .execute(params![table, key_json])
                .db()?;
        }
        self.tx
            .prepare_cached(
                "INSERT INTO sync_outbox (table_name, row_key_json, op, payload_json, created_at) \
                 VALUES (?1, ?2, ?3, ?4, ?5)",
            )
            .db()?
            .execute(params![
                table,
                key_json,
                op_str(op),
                payload.to_string(),
                self.now
            ])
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
        Self::from_connection(conn, Some(path))
    }

    /// A private in-memory database (tests, CLI dry runs).
    pub fn open_in_memory() -> Result<Self> {
        let conn = Connection::open_in_memory().db()?;
        Self::from_connection(conn, None)
    }

    fn from_connection(mut conn: Connection, file: Option<&Path>) -> Result<Self> {
        let wal = file.is_some();
        conn.busy_timeout(std::time::Duration::from_secs(5)).db()?;
        conn.pragma_update(None, "foreign_keys", "ON").db()?;
        if wal {
            // journal_mode returns a row, so query it rather than update.
            let _: String = conn
                .query_row("PRAGMA journal_mode = WAL", [], |r| r.get(0))
                .db()?;
        }
        conn.pragma_update(None, "synchronous", "NORMAL").db()?;
        conn.set_prepared_statement_cache_capacity(128);
        conn.pragma_update(None, "cache_size", CACHE_KIB).db()?;
        migrate(&mut conn)?;
        let device_id = load_or_make_device_id(&conn)?;
        keep_changes_newest(&conn, &device_id)?;
        // Opened after the migrations and WAL are in place. If it can't be
        // opened, reads simply use the main connection.
        let reader = |p: &Path| {
            let c =
                Connection::open_with_flags(p, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).ok()?;
            c.busy_timeout(std::time::Duration::from_secs(5)).ok()?;
            c.set_prepared_statement_cache_capacity(64);
            Some(Mutex::new(c))
        };
        let ro = file.map_or_else(Vec::new, |p| {
            (0..READERS).filter_map(|_| reader(p)).collect()
        });
        let store = SqliteStore {
            inner: Arc::new(Inner {
                conn: Mutex::new(conn),
                ro,
                turn: AtomicUsize::new(0),
                device_id,
            }),
        };
        // The album-doubles repair (library_store/album_doubles.rs) is held back for a later version and is not run at open.
        Ok(store)
    }

    /// This install's device id.
    pub fn device(&self) -> &DeviceId {
        &self.inner.device_id
    }

    /// Schema version (`PRAGMA user_version`).
    pub fn schema_version(&self) -> Result<u32> {
        self.read(|c| c.query_row("PRAGMA user_version", [], |r| r.get(0)).db())
    }

    /// Run read-only work on the first free connection. `f` must only read: it
    /// does not see a write that is still under way, and can't make one.
    pub(crate) fn read<T>(&self, f: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        off_worker(|| {
            let ro = &self.inner.ro;
            let free = ro.iter().find_map(|c| c.try_lock());
            // The first one is kept free of long reads, so that wait is short.
            let conn = free
                .or_else(|| self.inner.conn.try_lock())
                .unwrap_or_else(|| ro.first().unwrap_or(&self.inner.conn).lock());
            f(&conn)
        })
    }

    /// Like [`Self::read`], for reads that go through a lot (the play history,
    /// thousands of songs): these never take the last connection, so a quick
    /// question is not held up by them.
    pub(crate) fn read_long<T>(&self, f: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        off_worker(|| {
            let Some((_, ro)) = self.inner.ro.split_first().filter(|(_, r)| !r.is_empty()) else {
                return f(&self.inner.conn.lock());
            };
            let conn = ro.iter().find_map(|c| c.try_lock()).unwrap_or_else(|| {
                let turn = self.inner.turn.fetch_add(1, Ordering::Relaxed);
                ro[turn % ro.len()].lock()
            });
            f(&conn)
        })
    }

    /// Run work in one transaction; commits if `f` returns `Ok`, rolls back otherwise.
    pub(crate) fn write<T>(&self, f: impl FnOnce(&Ctx) -> Result<T>) -> Result<T> {
        off_worker(|| {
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
        })
    }
}

/// The database blocks its thread. With a few slow reads at once (a start on an
/// old PC) that was every thread the async work has, and then nothing at all
/// answered. This tells tokio to carry on with the rest on another thread.
fn off_worker<T>(f: impl FnOnce() -> T) -> T {
    use tokio::runtime::{Handle, RuntimeFlavor};
    match Handle::try_current().map(|h| h.runtime_flavor()) {
        Ok(RuntimeFlavor::MultiThread) => tokio::task::block_in_place(f),
        _ => f(),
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

/// Sync keeps the row with the later `updated_at`. When another device's clock
/// runs ahead, a change made here would look older than the row it changes and
/// be thrown away. So a row changed on this device always gets a later time
/// than it had. Rows from other devices carry their own `updated_by` and are
/// left as they are. (Temporary triggers: they belong to this connection.)
fn keep_changes_newest(conn: &Connection, device: &DeviceId) -> Result<()> {
    let me = device.as_str().replace('\'', "''");
    for (table, key) in wire::SYNCED_TABLES {
        let stamped: i64 = conn
            .query_row(
                "SELECT count(*) FROM pragma_table_info(?1) \
                 WHERE name IN ('updated_at', 'updated_by')",
                [table],
                |r| r.get(0),
            )
            .db()?;
        if stamped < 2 {
            continue;
        }
        let same_row: Vec<String> = key.iter().map(|k| format!("{k} = NEW.{k}")).collect();
        conn.execute_batch(&format!(
            "CREATE TEMP TRIGGER newest_{table} AFTER UPDATE OF updated_at ON main.{table} \
             WHEN NEW.updated_at <= OLD.updated_at AND NEW.updated_by = '{me}' BEGIN \
             UPDATE {table} SET updated_at = OLD.updated_at + 1 WHERE {}; END;",
            same_row.join(" AND ")
        ))
        .db()?;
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

    /// Pure reads use the second connection: they see committed writes and
    /// don't wait while the main connection is busy.
    #[tokio::test]
    #[allow(clippy::await_holding_lock)]
    async fn reads_do_not_wait_behind_the_write_connection() {
        use crate::tests_common::{artist, track};
        use serene_types::traits::LibraryStore;
        use serene_types::{DeviceId, PlayEvent, SereneId, TimeRange};
        let dir = tempfile::tempdir().unwrap();
        let s = SqliteStore::open(dir.path().join("serene.db"))
            .await
            .unwrap();
        assert_eq!(s.inner.ro.len(), READERS);
        let a = artist("a1", "A");
        s.upsert_artist(&a).await.unwrap();
        s.upsert_track(&track("t1", "One", &a)).await.unwrap();
        s.record_play(&PlayEvent {
            id: SereneId::from("e1"),
            track_id: SereneId::from("t1"),
            device_id: DeviceId("dev".into()),
            started_at: 1_000,
            seconds_played: 60,
            track_duration_ms: Some(200_000),
            completed: true,
            skipped: false,
            private: false,
            context_type: None,
            context_id: None,
            plugin_id: None,
            tz_offset_min: 0,
        })
        .await
        .unwrap();
        // The main connection is busy (as during a long scan or write):
        // reads still answer, and they see what was committed.
        let busy = s.inner.conn.lock();
        let events = s.play_events(TimeRange::all(), false).await.unwrap();
        assert_eq!(events.len(), 1);
        assert!(s.mixes().await.unwrap().is_empty());
        assert!(s.playlists().await.unwrap().is_empty());
        assert_eq!(s.recently_played(10).await.unwrap().len(), 1);
        // Two long reads at once: a quick one still has a connection.
        let _long: Vec<_> = s.inner.ro[1..].iter().map(|c| c.lock()).collect();
        assert_eq!(s.liked_count().await.unwrap(), 0);
        drop(busy);
    }

    /// Reads that wait for the database leave the async threads free: here there
    /// is only one, every connection is busy, and other work still answers.
    #[tokio::test(flavor = "multi_thread", worker_threads = 1)]
    async fn a_busy_database_does_not_stop_everything_else() {
        use serene_types::traits::LibraryStore;
        let dir = tempfile::tempdir().unwrap();
        let s = SqliteStore::open(dir.path().join("serene.db"))
            .await
            .unwrap();
        let (held, is_held) = std::sync::mpsc::channel();
        let (done, is_done) = std::sync::mpsc::channel::<()>();
        let inner = s.inner.clone();
        let holder = std::thread::spawn(move || {
            let _all: Vec<_> = inner.ro.iter().map(|c| c.lock()).collect();
            let _main = inner.conn.lock();
            held.send(()).unwrap();
            let _ = is_done.recv_timeout(std::time::Duration::from_secs(20));
        });
        is_held.recv().unwrap();
        let reads: Vec<_> = (0..4)
            .map(|_| {
                let s = s.clone();
                tokio::spawn(async move { s.liked_count().await })
            })
            .collect();
        let other = tokio::spawn(async {
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
            7
        });
        let got = tokio::time::timeout(std::time::Duration::from_secs(5), other).await;
        assert_eq!(got.expect("the rest stood still").unwrap(), 7);
        assert!(reads.iter().all(|r| !r.is_finished()));
        done.send(()).unwrap();
        for r in reads {
            assert_eq!(r.await.unwrap().unwrap(), 0);
        }
        holder.join().unwrap();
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
