//! Sync with your own Supabase project, backups and restore.
//! Used by Settings > Sync and the first-run "Restore everything" screen.

use crate::frb_generated::StreamSink;
use crate::models::{
    AuthSession, RestoreReport, SnapshotInfo, SupabaseConfig, SyncEvent, SyncReport, SyncStatus,
};
use crate::{convert, player, state};
use futures::StreamExt;
use serene_types as st;

/// Save the Supabase project URL (HTTPS) and anon key. Never the service-role key.
/// Used by: Settings > Sync set-up.
pub async fn configure_sync(url: String, anon_key: String) -> anyhow::Result<()> {
    let config = st::SupabaseConfig {
        url: url.trim().to_string(),
        anon_key: anon_key.trim().to_string(),
    };
    crate::logging::add_secret(&config.anon_key);
    Ok(state::services()?.sync.configure(config).await?)
}

/// The saved Supabase config, or None. Used by: Settings > Sync.
pub async fn sync_config() -> anyhow::Result<Option<SupabaseConfig>> {
    let cfg = state::services()?.sync.config().await?;
    if let Some(c) = &cfg {
        crate::logging::add_secret(&c.anon_key);
    }
    Ok(cfg.map(Into::into))
}

/// Forget the Supabase config and sign out. Used by: Settings > Sync "Disconnect".
pub async fn clear_sync_config() -> anyhow::Result<()> {
    Ok(state::services()?.sync.clear_config().await?)
}

/// Text for the QR code another device scans to join (URL + anon key).
/// Used by: Settings > Sync "Show QR code".
pub async fn sync_qr_payload() -> anyhow::Result<String> {
    Ok(state::services()?.sync.config_qr_payload().await?)
}

/// Configure sync from a scanned QR code. Used by: Settings > Sync "Scan QR code".
pub async fn apply_sync_qr_payload(payload: String) -> anyhow::Result<SupabaseConfig> {
    let cfg = state::services()?.sync.apply_qr_payload(&payload).await?;
    crate::logging::add_secret(&cfg.anon_key);
    Ok(cfg.into())
}

/// Sign in with email and password, then start syncing. Used by: Sync sign-in screen.
pub async fn sign_in(email: String, password: String) -> anyhow::Result<AuthSession> {
    let s = state::services()?;
    let session = s.sync.sign_in(email.trim(), &password).await?;
    start_in_background(&s);
    Ok(session.into())
}

/// Create the account (only while sign-ups are on in your project), then
/// start syncing. Used by: Sync sign-in screen "Create account".
pub async fn sign_up(email: String, password: String) -> anyhow::Result<AuthSession> {
    let s = state::services()?;
    let session = s.sync.sign_up(email.trim(), &password).await?;
    start_in_background(&s);
    Ok(session.into())
}

/// Anonymous sign-in (automated tests only), then start syncing.
/// Used by: integration tests.
pub async fn sign_in_anonymously() -> anyhow::Result<AuthSession> {
    let s = state::services()?;
    let session = s.sync.sign_in_anonymously().await?;
    start_in_background(&s);
    Ok(session.into())
}

/// Set the Supabase URL and anon key the app was built with, but only when
/// this device has no sync set up yet. Never throws for empty or bad values
/// and never overwrites a config the user chose. Returns true only when it
/// saved the config just now.
/// Used by: app start-up, after `init_core` (values come from build-time defines).
pub async fn ensure_sync_config(url: String, anon_key: String) -> anyhow::Result<bool> {
    let (url, anon_key) = (url.trim().to_string(), anon_key.trim().to_string());
    if url.is_empty() || anon_key.is_empty() {
        return Ok(false);
    }
    crate::logging::add_secret(&anon_key);
    let s = state::services()?;
    if s.sync.config().await?.is_some() {
        return Ok(false);
    }
    match s.sync.configure(st::SupabaseConfig { url, anon_key }).await {
        Ok(()) => Ok(true),
        Err(e) => {
            tracing::warn!(error = %e, "built-in sync config was not accepted");
            Ok(false)
        }
    }
}

/// The real sync engine behind the services (for the sign-in extras the
/// `SyncEngine` trait doesn't have).
pub(crate) fn engine(
    s: &serene_types::traits::Services,
) -> anyhow::Result<std::sync::Arc<serene_sync::SupabaseSync>> {
    serene_sync::engine_for_library(&s.library)
        .ok_or_else(|| anyhow::Error::from(st::SereneError::SyncNotConfigured))
}

/// Email a "reset your password" link. Says nothing about whether the
/// address has an account. Used by: sign-in screen "Forgot password?".
pub async fn send_password_reset(email: String) -> anyhow::Result<()> {
    let email = email.trim();
    if email.is_empty() || !email.contains('@') {
        anyhow::bail!("invalid input: type your email address first");
    }
    Ok(engine(&state::services()?)?
        .send_password_reset(email)
        .await?)
}

/// Email a sign-in link plus a 6-digit code (creates the account if the
/// address is new). Follow up with `verify_sign_in_code` or
/// `complete_sign_in_link`. Used by: sign-in screen "Email me a link".
pub async fn send_sign_in_link(email: String) -> anyhow::Result<()> {
    let email = email.trim();
    if email.is_empty() || !email.contains('@') {
        anyhow::bail!("invalid input: type your email address first");
    }
    Ok(engine(&state::services()?)?
        .send_sign_in_link(email)
        .await?)
}

/// Sign in with the 6-digit code from the email, then start syncing.
/// Used by: sign-in screen "Enter the code".
pub async fn verify_sign_in_code(email: String, code: String) -> anyhow::Result<AuthSession> {
    let s = state::services()?;
    let session = engine(&s)?
        .verify_sign_in_code(email.trim(), code.trim())
        .await?;
    start_in_background(&s);
    Ok(session.into())
}

/// Finish signing in from the link in the email, when the app is opened with
/// it (e.g. `serene://auth#access_token=...&refresh_token=...`); starts syncing.
/// Used by: app deep-link handler.
pub async fn complete_sign_in_link(url: String) -> anyhow::Result<AuthSession> {
    let s = state::services()?;
    let session = engine(&s)?.complete_sign_in_link(url.trim()).await?;
    start_in_background(&s);
    Ok(session.into())
}

/// Sign out (sync stops; your data stays on this device). Used by: Settings > Sync.
pub async fn sign_out() -> anyhow::Result<()> {
    let s = state::services()?;
    crate::remote_api::say_goodbye().await;
    s.sync.sign_out().await?;
    crate::secrets_api::forget(&s).await
}

/// Sign out on every device of the account. Used by: account sheet.
pub async fn sign_out_everywhere() -> anyhow::Result<()> {
    let s = state::services()?;
    crate::remote_api::say_goodbye().await;
    engine(&s)?.sign_out_everywhere().await?;
    crate::secrets_api::forget(&s).await
}

/// The signed-in account, or None. Used by: Settings > Sync.
pub async fn auth_session() -> anyhow::Result<Option<AuthSession>> {
    Ok(state::services()?.sync.session().await?.map(Into::into))
}

fn start_in_background(s: &serene_types::traits::Services) {
    // Pull the name and picture from the account (the account wins).
    if let Ok(core) = state::core() {
        state::runtime().spawn(async move {
            crate::profile_api::sync_profile(&core, true).await;
        });
    }
    let sync = s.sync.clone();
    state::runtime().spawn(async move {
        if let Err(e) = sync.start().await {
            tracing::warn!(error = %e, "sync did not start");
        }
    });
}

/// Local check (no network): sync must be set up and someone signed in.
async fn ensure_ready(s: &serene_types::traits::Services) -> anyhow::Result<()> {
    if s.sync.config().await?.is_none() {
        return Err(st::SereneError::SyncNotConfigured.into());
    }
    if s.sync.session().await?.is_none() {
        return Err(st::SereneError::Auth("sign in first".into()).into());
    }
    Ok(())
}

/// Start background sync (catch up, then live updates). No-op if running.
/// Used by: app resume, Settings > Sync.
pub async fn start_sync() -> anyhow::Result<()> {
    Ok(state::services()?.sync.start().await?)
}

/// Stop background sync. Used by: Settings > Sync.
pub async fn stop_sync() -> anyhow::Result<()> {
    Ok(state::services()?.sync.stop().await?)
}

/// One full sync round now. Used by: Settings > Sync "Sync now", pull to refresh.
pub async fn sync_now() -> anyhow::Result<SyncReport> {
    let s = state::services()?;
    ensure_ready(&s).await?;
    let report = s.sync.sync_now().await?;
    if let Ok(core) = state::core() {
        state::runtime().spawn(async move {
            crate::profile_api::sync_profile(&core, false).await;
        });
    }
    Ok(report.into())
}

/// Sync status right now. Used by: Settings > Sync, sync badge.
pub async fn sync_status() -> anyhow::Result<SyncStatus> {
    let s = state::services()?;
    let mut status: SyncStatus = s.sync.status().into();
    status.failed_changes = failed_count(&s).await;
    status.round_running =
        serene_sync::engine_for_library(&s.library).is_some_and(|e| e.is_round_running());
    Ok(status)
}

async fn failed_count(s: &serene_types::traits::Services) -> u32 {
    match serene_library::store_behind(&s.sync_store) {
        Some(store) => store.failed_outbox_len().await.unwrap_or(0),
        None => 0,
    }
}

/// How many changes on this phone could not be sent to your sync server even
/// after many tries (they are kept, and tried once more at the start of every
/// sync round). 0 when all is well.
/// Used by: Settings > Sync, to show "N changes couldn't sync · Retry".
pub async fn sync_failed_changes() -> anyhow::Result<u32> {
    let s = state::services()?;
    match serene_library::store_behind(&s.sync_store) {
        Some(store) => Ok(store.failed_outbox_len().await?),
        None => Ok(0),
    }
}

/// Give the changes that could not sync a fresh start (their try count goes
/// back to 0, the last error text stays) and sync now.
/// Used by: Settings > Sync, the "Retry" button.
pub async fn retry_failed_changes() -> anyhow::Result<()> {
    let s = state::services()?;
    if let Some(store) = serene_library::store_behind(&s.sync_store) {
        store.reset_failed_outbox().await?;
    }
    s.sync.notify_local_change();
    let sync = s.sync.clone();
    state::runtime().spawn(async move {
        // Quiet when sync is not set up or signed in.
        let _ = sync.sync_now().await;
    });
    Ok(())
}

/// Live sync updates (status, changes from other devices, upload and
/// restore progress). Subscribe once; the stream stays open. On
/// `RemoteChanges`, refresh screens showing those tables. Used by: app shell, Settings > Sync.
pub fn sync_events(sink: StreamSink<SyncEvent>) -> anyhow::Result<()> {
    let mut events = state::services()?.sync.events();
    state::runtime().spawn(async move {
        while let Some(e) = events.next().await {
            if sink.add(e.into()).is_err() {
                break;
            }
        }
    });
    Ok(())
}

/// Upload a backup snapshot now. Used by: Settings > Backups "Back up now".
pub async fn snapshot_now() -> anyhow::Result<SnapshotInfo> {
    Ok(state::services()?.sync.snapshot_now().await?.into())
}

/// Backup snapshots in your Supabase storage, newest first. Used by: Settings > Backups.
pub async fn snapshots() -> anyhow::Result<Vec<SnapshotInfo>> {
    let s = state::services()?;
    // Not set up or signed out: nothing to list, no network wait.
    if ensure_ready(&s).await.is_err() {
        return Ok(Vec::new());
    }
    Ok(convert::vec(s.sync.snapshots().await?))
}

/// Restore a snapshot (newer local changes win). Used by: Settings > Backups.
pub async fn restore_snapshot(snapshot_id: String) -> anyhow::Result<RestoreReport> {
    let core = state::core()?;
    let report = core.services.sync.restore_snapshot(&snapshot_id).await?;
    player::restore_saved_queue(&core).await;
    Ok(report.into())
}

/// Write a backup file (gzip JSON) to `path`. Used by: Settings > Backups "Export".
pub async fn export_backup(path: String) -> anyhow::Result<SnapshotInfo> {
    Ok(state::services()?.sync.export_backup(&path).await?.into())
}

/// Restore from a backup file (newer local changes win). Used by: Settings > Backups "Import".
pub async fn import_backup(path: String) -> anyhow::Result<RestoreReport> {
    let core = state::core()?;
    let report = core.services.sync.import_backup(&path).await?;
    player::restore_saved_queue(&core).await;
    Ok(report.into())
}

/// New device: pull everything, reinstall your plugins and restore the
/// queue. Used by: first-run "Restore everything".
pub async fn restore_everything() -> anyhow::Result<RestoreReport> {
    let core = state::core()?;
    let report = core.services.sync.restore_everything().await?;
    player::restore_saved_queue(&core).await;
    Ok(report.into())
}

/// What happened when someone created an account.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SignUpKind {
    /// Signed in straight away (the server doesn't need an email check).
    SignedIn,
    /// The account was made; tap the link in the email, then sign in.
    ConfirmEmailSent,
    /// Refused; `message` says why in one plain sentence.
    Failed,
}

/// The answer to `create_account`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SignUpOutcome {
    pub kind: SignUpKind,
    /// The new session, only for `SignedIn`.
    pub session: Option<AuthSession>,
    /// The address as sent (trimmed).
    pub email: String,
    /// One friendly line for the screen.
    pub message: String,
}

/// Create an account with email and password. Auth problems come back as
/// `Failed` with a friendly `message` (they don't throw); only "sync is not
/// set up" throws. `SignedIn` also starts syncing; `ConfirmEmailSent` means the
/// server emailed a link that opens `serene://auth`.
/// Used by: sign-in panel "Create account".
pub async fn create_account(email: String, password: String) -> anyhow::Result<SignUpOutcome> {
    let s = state::services()?;
    let email = email.trim().to_string();
    let result = engine(&s)?.create_account(&email, &password).await?;
    Ok(match result {
        serene_sync::SignUpResult::SignedIn(session) => {
            start_in_background(&s);
            SignUpOutcome {
                kind: SignUpKind::SignedIn,
                session: Some(session.into()),
                email,
                message: "Account created. You're signed in.".into(),
            }
        }
        serene_sync::SignUpResult::ConfirmEmailSent => SignUpOutcome {
            kind: SignUpKind::ConfirmEmailSent,
            session: None,
            message: format!(
                "Check your email to confirm your account. We sent a link to {email}."
            ),
            email,
        },
        serene_sync::SignUpResult::Failed(message) => SignUpOutcome {
            kind: SignUpKind::Failed,
            session: None,
            email,
            message,
        },
    })
}

/// Send the sign-up confirmation email again. Used by: sign-in panel "Resend".
pub async fn resend_confirmation(email: String) -> anyhow::Result<()> {
    let email = email.trim();
    if email.is_empty() || !email.contains('@') {
        anyhow::bail!("invalid input: type your email address first");
    }
    Ok(engine(&state::services()?)?
        .resend_confirmation(email)
        .await?)
}
