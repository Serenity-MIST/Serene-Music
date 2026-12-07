//! A10 downloads.

use crate::Ctx;
use crate::cmd_catalog::get_track;
use anyhow::{Context, Result, bail};
use clap::{Args, Subcommand};
use futures::StreamExt;
use serene_types::*;
use std::time::Duration;

#[derive(Args, Default)]
pub struct Conditions {
    /// Pretend we are on mobile data (default: Wi-Fi).
    #[arg(long)]
    pub mobile: bool,
    /// Pretend the phone is not charging (default: charging).
    #[arg(long)]
    pub not_charging: bool,
    /// Give up waiting for the downloads after this many seconds.
    #[arg(long, default_value_t = 120)]
    pub timeout_secs: u64,
}

#[derive(Subcommand)]
pub enum DlCmd {
    /// Show the smart-download rules, or change the ones you give.
    Rules {
        #[arg(long)]
        enabled: Option<bool>,
        /// wifi or any.
        #[arg(long)]
        network: Option<String>,
        #[arg(long)]
        monthly_mobile_cap_mb: Option<u32>,
        #[arg(long)]
        include_recent_playlists: Option<bool>,
        #[arg(long)]
        include_recent_albums: Option<bool>,
        #[arg(long)]
        include_liked: Option<bool>,
        #[arg(long)]
        include_daily_mixes: Option<bool>,
        #[arg(long)]
        recent_days: Option<u32>,
        #[arg(long)]
        storage_mb: Option<u32>,
        #[arg(long)]
        only_while_charging: Option<bool>,
        /// low, normal, high or lossless.
        #[arg(long)]
        quality: Option<String>,
    },
    /// Download songs now (manual downloads).
    Add {
        #[arg(required = true, num_args = 1..)]
        track_ids: Vec<String>,
        #[command(flatten)]
        cond: Conditions,
    },
    /// Run the smart pass, then process the queue until done.
    Smart {
        #[command(flatten)]
        cond: Conditions,
    },
    /// Work through the queued downloads.
    Process {
        #[command(flatten)]
        cond: Conditions,
    },
    /// List downloads.
    List,
    /// Storage use.
    Storage,
    /// Delete a download.
    Remove { track_id: String },
}

fn set_cond(c: &Conditions) -> DeviceConditions {
    DeviceConditions {
        network: if c.mobile {
            NetworkKind::Mobile
        } else {
            NetworkKind::Wifi
        },
        charging: !c.not_charging,
        free_bytes: None,
    }
}

/// Run the download worker, printing events, until it finishes or the time is up.
async fn process(ctx: &Ctx, c: &Conditions) -> Result<()> {
    let d = &ctx.s.downloads;
    d.set_conditions(set_cond(c)).await?;
    let mut events = d.events();
    let printer = tokio::spawn(async move {
        while let Some(e) = events.next().await {
            println!("  event: {}", event_line(&e));
        }
    });
    let run = tokio::time::timeout(Duration::from_secs(c.timeout_secs), d.process_queue()).await;
    // Let the last events print.
    tokio::time::sleep(Duration::from_millis(300)).await;
    printer.abort();
    match run {
        Ok(r) => r.context("processing the queue")?,
        Err(_) => println!("(stopped waiting after {} s)", c.timeout_secs),
    }
    Ok(())
}

fn event_line(e: &DownloadEvent) -> String {
    match e {
        DownloadEvent::Queued { track_id } => format!("queued {track_id}"),
        DownloadEvent::Progress {
            track_id,
            bytes_done,
            bytes_total,
        } => format!(
            "progress {track_id} {bytes_done}/{}",
            bytes_total.map(|b| b.to_string()).unwrap_or("?".into())
        ),
        DownloadEvent::Done {
            track_id,
            file_path,
        } => format!("done {track_id} -> {file_path}"),
        DownloadEvent::Failed { track_id, error } => format!("FAILED {track_id}: {error}"),
        DownloadEvent::Removed { track_id } => format!("removed {track_id}"),
        DownloadEvent::Waiting { reason } => format!("waiting: {reason}"),
        DownloadEvent::Storage { usage } => format!("storage {} files", usage.files),
    }
}

fn print_rules(r: &DownloadRules) {
    println!("enabled:                  {}", r.enabled);
    println!("network:                  {:?}", r.network);
    println!("monthly mobile cap (MB):  {:?}", r.monthly_mobile_cap_mb);
    println!("include recent playlists: {}", r.include_recent_playlists);
    println!("include recent albums:    {}", r.include_recent_albums);
    println!("include liked:            {}", r.include_liked);
    println!("include daily mixes:      {}", r.include_daily_mixes);
    println!("recent days:              {}", r.recent_days);
    println!("storage limit (MB):       {}", r.storage_limit_mb);
    println!("only while charging:      {}", r.only_while_charging);
    println!("quality:                  {:?}", r.quality);
}

fn mb(bytes: u64) -> String {
    format!("{:.1} MB", bytes as f64 / 1_048_576.0)
}

pub async fn dl(ctx: &Ctx, cmd: DlCmd) -> Result<()> {
    let d = &ctx.s.downloads;
    match cmd {
        DlCmd::Rules {
            enabled,
            network,
            monthly_mobile_cap_mb,
            include_recent_playlists,
            include_recent_albums,
            include_liked,
            include_daily_mixes,
            recent_days,
            storage_mb,
            only_while_charging,
            quality,
        } => {
            let mut r = d.rules().await?;
            let mut changed = false;
            macro_rules! set {
                ($field:ident, $val:expr) => {
                    if let Some(v) = $val {
                        r.$field = v;
                        changed = true;
                    }
                };
            }
            set!(enabled, enabled);
            set!(include_recent_playlists, include_recent_playlists);
            set!(include_recent_albums, include_recent_albums);
            set!(include_liked, include_liked);
            set!(include_daily_mixes, include_daily_mixes);
            set!(recent_days, recent_days);
            set!(storage_limit_mb, storage_mb);
            set!(only_while_charging, only_while_charging);
            if let Some(c) = monthly_mobile_cap_mb {
                r.monthly_mobile_cap_mb = if c == 0 { None } else { Some(c) };
                changed = true;
            }
            if let Some(n) = network {
                r.network = match n.as_str() {
                    "wifi" => NetworkPolicy::WifiOnly,
                    "any" => NetworkPolicy::Any,
                    _ => bail!("network takes wifi or any"),
                };
                changed = true;
            }
            if let Some(q) = quality {
                r.quality = match q.as_str() {
                    "low" => StreamQuality::Low,
                    "normal" => StreamQuality::Normal,
                    "high" => StreamQuality::High,
                    "lossless" => StreamQuality::Lossless,
                    _ => bail!("quality takes low, normal, high or lossless"),
                };
                changed = true;
            }
            if changed {
                d.set_rules(r.clone()).await.context("saving rules")?;
                println!("rules saved:");
            }
            print_rules(&r);
        }
        DlCmd::Add { track_ids, cond } => {
            let ids: Vec<SereneId> = track_ids
                .iter()
                .map(|s| SereneId::from(s.as_str()))
                .collect();
            for id in &ids {
                get_track(ctx, id.as_str()).await?;
            }
            d.set_conditions(set_cond(&cond)).await?;
            let o = d
                .download_tracks(&ids, cond.mobile)
                .await
                .context("queueing")?;
            println!(
                "queued={} already downloaded={} needs mobile confirmation={}",
                o.queued, o.already_downloaded, o.needs_mobile_confirmation
            );
            process(ctx, &cond).await?;
            list(ctx).await?;
        }
        DlCmd::Smart { cond } => {
            d.set_conditions(set_cond(&cond)).await?;
            let r = d.run_smart_pass().await.context("smart pass")?;
            println!(
                "smart pass: wanted={} queued={} evicted={} freed={} blocked={}",
                r.wanted,
                r.queued,
                r.evicted,
                mb(r.freed_bytes),
                r.blocked_reason.as_deref().unwrap_or("no")
            );
            process(ctx, &cond).await?;
            list(ctx).await?;
        }
        DlCmd::Process { cond } => {
            process(ctx, &cond).await?;
            list(ctx).await?;
        }
        DlCmd::List => list(ctx).await?,
        DlCmd::Storage => {
            let u = d.storage().await?;
            println!("manual:  {}", mb(u.manual_bytes));
            println!("smart:   {}", mb(u.smart_bytes));
            println!("limit:   {}", mb(u.limit_bytes));
            println!("files:   {}", u.files);
            println!("mobile data this month: {}", mb(u.mobile_bytes_this_month));
        }
        DlCmd::Remove { track_id } => {
            d.remove(&SereneId::from(track_id.as_str()))
                .await
                .context("removing")?;
            println!("removed download of {track_id}");
        }
    }
    Ok(())
}

async fn list(ctx: &Ctx) -> Result<()> {
    let items = ctx.s.downloads.list(None).await?;
    println!("{} download(s)", items.len());
    for it in items {
        let title = match ctx.s.library.track(&it.track_id).await {
            Ok(Some(t)) => format!("{} — {}", t.title, t.artist_display),
            _ => "?".into(),
        };
        println!(
            "  {:?} {:?}  {}  {}/{} bytes  file={}  id={}{}",
            it.status,
            it.origin,
            title,
            it.bytes_done,
            it.bytes_total.map(|b| b.to_string()).unwrap_or("?".into()),
            it.file_path.as_deref().unwrap_or("-"),
            it.track_id,
            it.last_error
                .map(|e| format!("  error: {e}"))
                .unwrap_or_default()
        );
    }
    Ok(())
}
