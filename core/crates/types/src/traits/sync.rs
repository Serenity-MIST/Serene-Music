use crate::*;
use async_trait::async_trait;

/// Sync with the user's Supabase project (crate `sync`, build step A11).
///
/// - Auth: Supabase GoTrue over HTTPS (email + password, anonymous for
///   automated tests). Tokens are kept in `device_settings` and refreshed
///   before they expire. Never uses the service-role key.
/// - Upload: drains [`SyncStore::outbox`] through PostgREST upserts (adding
///   `user_id`), acking each batch; the server's `lww_guard` trigger ignores
///   older writes. Retries with backoff while offline.
/// - Download: on start pulls every synced table with `updated_at` newer than
///   the last pull (kept in `sync_state`), then listens to Supabase Realtime
///   (websocket, `postgres_changes`) and applies rows with
///   [`SyncStore::apply_remote`].
/// - Snapshots: weekly gzip JSON of [`SyncStore::export_all`] to the private
///   `snapshots` Storage bucket under `<user_id>/`, plus export/import files.
#[async_trait]
pub trait SyncEngine: Send + Sync {
    /// Save project URL + anon key (device setting). Validates the URL is HTTPS.
    async fn configure(&self, config: SupabaseConfig) -> Result<()>;
    async fn config(&self) -> Result<Option<SupabaseConfig>>;
    /// Forget the config and sign out.
    async fn clear_config(&self) -> Result<()>;
    /// JSON for the QR code another device scans: `{"url":..,"anonKey":..}`.
    async fn config_qr_payload(&self) -> Result<String>;
    /// Read a scanned QR payload and configure from it.
    async fn apply_qr_payload(&self, payload: &str) -> Result<SupabaseConfig>;

    async fn sign_in(&self, email: &str, password: &str) -> Result<AuthSession>;
    /// Create the account (only works while sign-ups are on in the project).
    async fn sign_up(&self, email: &str, password: &str) -> Result<AuthSession>;
    /// Anonymous sign-in, for automated tests.
    async fn sign_in_anonymously(&self) -> Result<AuthSession>;
    async fn sign_out(&self) -> Result<()>;
    /// The current session, refreshed if near expiry; None when signed out.
    async fn session(&self) -> Result<Option<AuthSession>>;

    /// Start background sync: catch up, then live updates and outbox uploads.
    /// No-op if already running. Needs config + session.
    async fn start(&self) -> Result<()>;
    async fn stop(&self) -> Result<()>;
    /// One full round now (upload outbox, pull changes). Returns what moved.
    async fn sync_now(&self) -> Result<SyncReport>;
    /// Tell the engine new outbox rows exist so it uploads right away.
    fn notify_local_change(&self);
    fn status(&self) -> SyncStatus;
    fn events(&self) -> EventStream<SyncEvent>;

    /// Send a [`LiveNote`] to the account's other devices that are on right
    /// now. A newer note of the same name replaces an older one. Needs a
    /// sign-in; engines without live notes do nothing.
    async fn send_live(&self, _name: &str, _value: serde_json::Value) -> Result<()> {
        Ok(())
    }
    /// Live notes from the other devices, from now on.
    fn live_notes(&self) -> EventStream<LiveNote> {
        Box::pin(futures::stream::pending())
    }

    /// Upload a snapshot now (`kind = "manual"`).
    async fn snapshot_now(&self) -> Result<SnapshotInfo>;
    /// Weekly snapshot if the last one is older than 7 days.
    async fn snapshot_if_due(&self) -> Result<Option<SnapshotInfo>>;
    async fn snapshots(&self) -> Result<Vec<SnapshotInfo>>;
    async fn restore_snapshot(&self, id: &str) -> Result<RestoreReport>;
    /// Write a backup file (gzip JSON) to `path`.
    async fn export_backup(&self, path: &str) -> Result<SnapshotInfo>;
    async fn import_backup(&self, path: &str) -> Result<RestoreReport>;
    /// New device: pull every synced table, then reinstall plugins from their
    /// repos (via [`SourceManager`]) and restore the playback state.
    async fn restore_everything(&self) -> Result<RestoreReport>;
}
