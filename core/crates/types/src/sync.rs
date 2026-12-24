//! Sync with the user's own Supabase project.

use crate::ids::UnixMs;
use serde::{Deserialize, Serialize};

/// Project URL and public anon (publishable) key. Never the service-role key.
/// Entered in settings or read from a QR code; kept in `device_settings`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SupabaseConfig {
    /// `https://<ref>.supabase.co`
    pub url: String,
    pub anon_key: String,
}

/// A signed-in Supabase session. Tokens stay inside the core; the app only
/// gets the public parts.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AuthSession {
    pub user_id: String,
    /// None for anonymous sign-ins (automated tests).
    pub email: Option<String>,
    pub is_anonymous: bool,
    pub expires_at: UnixMs,
}

/// Overall sync state for the UI.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SyncPhase {
    /// No Supabase URL/key yet.
    #[default]
    NotConfigured,
    SignedOut,
    /// Connecting / catching up.
    Syncing,
    /// Live updates connected and the outbox is empty.
    UpToDate,
    /// No network; changes wait in the outbox.
    Offline,
    Error,
}

/// Sync status snapshot.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct SyncStatus {
    pub phase: SyncPhase,
    pub pending_changes: u32,
    pub last_synced_at: Option<UnixMs>,
    pub last_error: Option<String>,
    pub signed_in_as: Option<String>,
}

/// A short-lived note between the person's signed-in devices ("this song is
/// playing here", "pause"). It is never stored on the receiving device and an
/// old one is never delivered later.
#[derive(Debug, Clone, PartialEq)]
pub struct LiveNote {
    pub name: String,
    pub from: crate::DeviceId,
    pub value: serde_json::Value,
}

/// Live sync events streamed to the UI.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum SyncEvent {
    Status {
        status: SyncStatus,
    },
    /// Rows from another device were applied; the UI should refresh these tables.
    RemoteChanges {
        tables: Vec<String>,
        rows: u32,
    },
    /// Upload progress.
    Uploaded {
        rows: u32,
        remaining: u32,
    },
    SignedIn {
        session: AuthSession,
    },
    SignedOut,
    /// Restore / snapshot progress, 0.0..=1.0.
    Progress {
        label: String,
        fraction: f32,
    },
}

/// One pending local change (`sync_outbox` row).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct OutboxEntry {
    pub seq: i64,
    /// Supabase/SQLite table name (same names on both sides).
    pub table_name: String,
    /// Primary key values, e.g. `{"track_id": "..."}`.
    pub row_key: serde_json::Value,
    pub op: OutboxOp,
    /// The full row as it should look on the server (without `user_id`).
    pub payload: serde_json::Value,
    pub created_at: UnixMs,
    pub attempts: u32,
    pub last_error: Option<String>,
}

/// `sync_outbox.op`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OutboxOp {
    Upsert,
    /// Tombstone (the payload has `deleted = true`).
    Delete,
    /// Append-only rows (play events).
    Insert,
}

/// Result of one sync round.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct SyncReport {
    pub uploaded: u32,
    pub downloaded: u32,
    /// Remote rows ignored because the local copy was newer.
    pub skipped_older: u32,
    pub tables: Vec<String>,
    pub finished_at: UnixMs,
}

/// A backup snapshot (weekly in Supabase Storage, or an exported file).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SnapshotInfo {
    pub id: String,
    pub created_at: UnixMs,
    pub size_bytes: u64,
    /// "weekly", "manual", "export"
    pub kind: String,
    pub device_name: Option<String>,
}

/// What "restore everything" brought back.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct RestoreReport {
    /// Rows per table.
    pub tables: Vec<(String, u32)>,
    pub plugins_reinstalled: u32,
    pub plugins_failed: Vec<String>,
    pub finished_at: UnixMs,
}

/// A full export of synced data (backup file / snapshot body). `tables` maps
/// table name to its rows as JSON objects (same columns as Supabase, no `user_id`).
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct BackupData {
    /// Format version, 1.
    pub version: u32,
    pub created_at: UnixMs,
    pub device_id: String,
    pub tables: std::collections::BTreeMap<String, Vec<serde_json::Value>>,
}
