//! A11 sync, backups and secrets.

use crate::Ctx;
use crate::fmt::*;
use anyhow::{Context, Result, anyhow, bail};
use clap::Subcommand;
use futures::StreamExt;
use serene_types::*;
use std::time::Duration;

/// Device-setting keys the sync crate uses (see `core/crates/sync/src/lib.rs`).
const SETTING_CONFIG: &str = "sync.config";
const SETTING_SESSION: &str = "sync.session";

#[derive(Subcommand)]
pub enum SyncCmd {
    /// Save the Supabase URL and anon key (from .env SUPABASE_URL / SUPABASE_ANON_KEY, or flags).
    Setup {
        #[arg(long)]
        url: Option<String>,
        #[arg(long)]
        key: Option<String>,
    },
    /// Sign in anonymously (for tests).
    Anon,
    /// Test tool: use the same account as another CLI data folder (copies its config and session).
    ///
    /// Copies `sync.config` and `sync.session` raw. Both folders then share one
    /// refresh token; Supabase may rotate it, so run `sync anon`/`sync link` again
    /// if one side reports it is signed out.
    Link { other_data_dir: String },
    /// Sync state: config, account, pending changes.
    Status,
    /// One full round now.
    Now,
    /// Run background sync and print events and liked-song changes.
    Watch {
        #[arg(long, default_value_t = 30)]
        secs: u64,
    },
    /// Upload a snapshot.
    Snapshot,
    /// List snapshots.
    Snapshots,
    /// Pull everything and reinstall plugins (new device).
    RestoreEverything,
    /// Forget the account on this device.
    Signout,
}

#[derive(Subcommand)]
pub enum BackupCmd {
    /// Write a backup file.
    Export { file: String },
    /// Restore from a backup file.
    Import { file: String },
}

#[derive(Subcommand)]
pub enum SecretsCmd {
    /// First-time passphrase (env SERENE_PASSPHRASE or --passphrase).
    Setup {
        #[arg(long)]
        passphrase: Option<String>,
    },
    /// Check the passphrase (keeps the key only for this run).
    Unlock {
        #[arg(long)]
        passphrase: Option<String>,
    },
    /// Is a passphrase set up, and is it unlocked in this run?
    Status,
}

fn passphrase(arg: Option<String>) -> Result<String> {
    arg.or_else(|| std::env::var("SERENE_PASSPHRASE").ok())
        .ok_or_else(|| anyhow!("give --passphrase or set SERENE_PASSPHRASE"))
}

fn snap_line(s: &SnapshotInfo) -> String {
    format!(
        "{}  {}  {} bytes  kind={}  device={}",
        s.id,
        when(s.created_at),
        s.size_bytes,
        s.kind,
        s.device_name.as_deref().unwrap_or("-")
    )
}

fn print_restore(r: &RestoreReport) {
    for (t, n) in &r.tables {
        println!("  {t}: {n} row(s)");
    }
    println!(
        "plugins reinstalled: {}  failed: {}",
        r.plugins_reinstalled,
        r.plugins_failed.len()
    );
    for f in &r.plugins_failed {
        println!("  failed: {f}");
    }
}

pub async fn sync(ctx: &Ctx, cmd: SyncCmd) -> Result<()> {
    let sy = &ctx.s.sync;
    match cmd {
        SyncCmd::Setup { url, key } => {
            let url = url
                .or_else(|| std::env::var("SUPABASE_URL").ok())
                .ok_or_else(|| anyhow!("no URL: use --url or put SUPABASE_URL in .env"))?;
            let anon_key = key
                .or_else(|| std::env::var("SUPABASE_ANON_KEY").ok())
                .ok_or_else(|| anyhow!("no key: use --key or put SUPABASE_ANON_KEY in .env"))?;
            sy.configure(SupabaseConfig {
                url: url.clone(),
                anon_key,
            })
            .await
            .context("configuring sync")?;
            println!("sync configured for {url} (key saved, not shown)");
        }
        SyncCmd::Anon => {
            let s = sy
                .sign_in_anonymously()
                .await
                .context("anonymous sign-in")?;
            println!("signed in anonymously, user id: {}", s.user_id);
        }
        SyncCmd::Link { other_data_dir } => link(ctx, &other_data_dir).await?,
        SyncCmd::Status => {
            match sy.config().await? {
                Some(c) => println!("config:   {} (key hidden)", c.url),
                None => println!("config:   none"),
            }
            match sy.session().await {
                Ok(Some(s)) => println!(
                    "account:  {} anonymous={} expires {}",
                    s.user_id,
                    s.is_anonymous,
                    when(s.expires_at)
                ),
                Ok(None) => println!("account:  signed out"),
                Err(e) => println!("account:  error: {e}"),
            }
            let st = sy.status();
            println!("phase:    {:?}", st.phase);
            println!(
                "pending:  {} (outbox rows: {})",
                st.pending_changes,
                ctx.s.sync_store.outbox_len().await?
            );
            println!(
                "last sync: {}",
                st.last_synced_at
                    .map(when)
                    .unwrap_or_else(|| "never".into())
            );
            if let Some(e) = st.last_error {
                println!("last error: {e}");
            }
        }
        SyncCmd::Now => {
            let r = sy.sync_now().await.context("sync")?;
            println!(
                "uploaded={} downloaded={} skipped older={} tables={}",
                r.uploaded,
                r.downloaded,
                r.skipped_older,
                r.tables.join(",")
            );
            println!("finished {}", when(r.finished_at));
        }
        SyncCmd::Watch { secs } => watch(ctx, secs).await?,
        SyncCmd::Snapshot => {
            let s = sy.snapshot_now().await.context("snapshot")?;
            println!("{}", snap_line(&s));
        }
        SyncCmd::Snapshots => {
            let list = sy.snapshots().await.context("listing snapshots")?;
            println!("{} snapshot(s)", list.len());
            for s in list {
                println!("  {}", snap_line(&s));
            }
        }
        SyncCmd::RestoreEverything => {
            let r = sy.restore_everything().await.context("restoring")?;
            print_restore(&r);
        }
        SyncCmd::Signout => {
            sy.sign_out().await.context("signing out")?;
            println!("signed out");
        }
    }
    Ok(())
}

/// Copy the Supabase config and session from another CLI data folder.
async fn link(ctx: &Ctx, other: &str) -> Result<()> {
    let db = std::path::Path::new(other).join("serene.db");
    if !db.exists() {
        bail!("{} has no serene.db", other);
    }
    let theirs = serene_library::SqliteStore::open(&db)
        .await
        .context("opening the other data folder")?;
    use serene_types::traits::LibraryStore;
    let cfg = theirs
        .device_setting(SETTING_CONFIG)
        .await?
        .filter(|v| !v.is_null())
        .ok_or_else(|| anyhow!("the other folder has no sync config (run `sync setup` there)"))?;
    let session = theirs
        .device_setting(SETTING_SESSION)
        .await?
        .filter(|v| !v.is_null())
        .ok_or_else(|| anyhow!("the other folder is not signed in (run `sync anon` there)"))?;
    let cfg: SupabaseConfig = serde_json::from_value(cfg).context("reading the other config")?;
    ctx.s.sync.configure(cfg).await.context("configuring")?;
    ctx.s
        .library
        .set_device_setting(SETTING_SESSION, &session)
        .await
        .context("copying the session")?;
    match ctx.s.sync.session().await? {
        Some(s) => println!("linked: now using account {}", s.user_id),
        None => println!("copied, but the session did not load (expired?)"),
    }
    Ok(())
}

async fn watch(ctx: &Ctx, secs: u64) -> Result<()> {
    let sy = &ctx.s.sync;
    let mut events = sy.events();
    sy.start().await.context("starting sync")?;
    println!("watching for {secs} s ...");
    let deadline = tokio::time::sleep(Duration::from_secs(secs));
    tokio::pin!(deadline);
    let mut tick = tokio::time::interval(Duration::from_secs(1));
    let mut liked = ctx.s.library.liked_count().await?;
    println!("liked songs now: {liked}");
    loop {
        tokio::select! {
            _ = &mut deadline => break,
            Some(e) = events.next() => println!("event: {}", event_line(&e)),
            _ = tick.tick() => {
                let n = ctx.s.library.liked_count().await?;
                if n != liked {
                    println!("liked songs changed: {liked} -> {n}");
                    liked = n;
                }
            }
        }
    }
    sy.stop().await.context("stopping sync")?;
    println!("stopped");
    Ok(())
}

fn event_line(e: &SyncEvent) -> String {
    match e {
        SyncEvent::Status { status } => format!(
            "status {:?} pending={} error={}",
            status.phase,
            status.pending_changes,
            status.last_error.as_deref().unwrap_or("-")
        ),
        SyncEvent::RemoteChanges { tables, rows } => {
            format!("remote changes: {rows} row(s) in {}", tables.join(","))
        }
        SyncEvent::Uploaded { rows, remaining } => format!("uploaded {rows}, {remaining} left"),
        SyncEvent::SignedIn { session } => format!("signed in {}", session.user_id),
        SyncEvent::SignedOut => "signed out".into(),
        SyncEvent::Progress { label, fraction } => format!("{label} {:.0}%", fraction * 100.0),
    }
}

pub async fn backup(ctx: &Ctx, cmd: BackupCmd) -> Result<()> {
    match cmd {
        BackupCmd::Export { file } => {
            let s = ctx.s.sync.export_backup(&file).await.context("exporting")?;
            println!("wrote {file}: {}", snap_line(&s));
        }
        BackupCmd::Import { file } => {
            let r = ctx.s.sync.import_backup(&file).await.context("importing")?;
            print_restore(&r);
        }
    }
    Ok(())
}

pub async fn secrets(ctx: &Ctx, cmd: SecretsCmd) -> Result<()> {
    let sc = &ctx.s.secrets;
    match cmd {
        SecretsCmd::Setup { passphrase: p } => {
            sc.set_up(&passphrase(p)?).await.context("setting up")?;
            println!("passphrase set up; unlocked for this run");
        }
        SecretsCmd::Unlock { passphrase: p } => {
            sc.unlock(&passphrase(p)?).await.context("unlocking")?;
            println!("passphrase correct; unlocked for this run");
        }
        SecretsCmd::Status => {
            println!("set up:   {}", sc.is_set_up().await?);
            println!("unlocked: {} (this run)", sc.is_unlocked());
        }
    }
    Ok(())
}
