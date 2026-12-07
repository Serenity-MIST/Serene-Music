//! A8 stats and mixes, A9 lyrics.

use crate::Ctx;
use crate::cmd_catalog::get_track;
use crate::cmd_library::IdArg;
use crate::fmt::*;
use anyhow::{Context, Result, bail};
use clap::{Args, Subcommand};
use serene_types::*;

#[derive(Subcommand)]
pub enum HistoryCmd {
    /// Record N test plays of a song, spread over the last D days.
    Add {
        track_id: String,
        #[arg(long, default_value_t = 1)]
        count: u32,
        /// Spread the plays back over this many days (0 = just now).
        #[arg(long, default_value_t = 0)]
        days_ago: u32,
        /// Listened time per play in ms (default: the full song).
        #[arg(long)]
        ms: Option<u64>,
        /// Record the plays as played from this playlist (default: no context).
        #[arg(long)]
        playlist: Option<String>,
    },
}

#[derive(Args)]
pub struct StatsArgs {
    /// week, month, year or all.
    #[arg(long, default_value = "all")]
    pub period: String,
}

#[derive(Subcommand)]
pub enum MixCmd {
    /// Daily mixes (cached for a day unless --force).
    Daily {
        #[arg(long)]
        force: bool,
    },
    /// Every mix, rebuilt now.
    All,
    /// Radio from a song.
    Radio { track_id: String },
}

pub async fn history(ctx: &Ctx, cmd: HistoryCmd) -> Result<()> {
    let HistoryCmd::Add {
        track_id,
        count,
        days_ago,
        ms,
        playlist,
    } = cmd;
    let t = get_track(ctx, &track_id).await?;
    let dur_ms = t.duration_ms.unwrap_or(200_000);
    let listened = ms.unwrap_or(dur_ms);
    let span_ms = days_ago as i64 * 86_400_000;
    let now = now_ms();
    let device = ctx.s.library.device_id();
    for i in 0..count as i64 {
        // Evenly spread back from now; plays never overlap or sit in the future.
        let back = span_ms * i / count.max(1) as i64 + (i + 1) * dur_ms as i64;
        let ev = PlayEvent {
            id: SereneId::new(),
            track_id: t.id.clone(),
            device_id: device.clone(),
            started_at: now - back,
            seconds_played: (listened / 1000) as u32,
            track_duration_ms: t.duration_ms,
            completed: listened >= dur_ms,
            skipped: false,
            private: false,
            context_type: Some(if playlist.is_some() {
                ContextType::Playlist
            } else {
                ContextType::Other
            }),
            context_id: playlist.clone(),
            plugin_id: None,
            tz_offset_min: 0,
        };
        ctx.s
            .library
            .record_play(&ev)
            .await
            .context("recording play")?;
    }
    println!("recorded {count} play(s) of {}", track_line(&t));
    Ok(())
}

fn period(s: &str) -> Result<StatsPeriod> {
    Ok(match s {
        "week" => StatsPeriod::ThisWeek,
        "month" => StatsPeriod::ThisMonth,
        "year" => StatsPeriod::ThisYear,
        "all" => StatsPeriod::AllTime,
        _ => bail!("period takes week, month, year or all"),
    })
}

pub async fn stats(ctx: &Ctx, a: StatsArgs) -> Result<()> {
    let st = &ctx.s.stats;
    let sum = st.summary(period(&a.period)?).await.context("stats")?;
    println!("period: {}", a.period);
    println!(
        "total: {} ({} ms, {} plays)",
        sum.totals.total.text, sum.totals.total.ms, sum.totals.plays
    );
    println!(
        "  formatted again: {}",
        st.format_duration(sum.totals.total.ms).text
    );
    for d in &sum.totals.per_device {
        println!(
            "  device {} ({}): {}",
            d.device_name, d.device_id, d.time.text
        );
    }
    println!("top tracks:");
    for e in &sum.top_tracks {
        println!(
            "  {:>2}. {}  {} plays, {}",
            e.rank,
            track_line(&e.item),
            e.plays,
            e.time.text
        );
    }
    println!("top artists:");
    for e in &sum.top_artists {
        println!(
            "  {:>2}. {}  {} plays, {}",
            e.rank,
            artist_line(&e.item),
            e.plays,
            e.time.text
        );
    }
    println!("top albums:");
    for e in &sum.top_albums {
        println!(
            "  {:>2}. {}  {} plays, {}",
            e.rank,
            album_line(&e.item),
            e.plays,
            e.time.text
        );
    }
    println!("top genres:");
    for e in &sum.top_genres {
        println!(
            "  {:>2}. {}  {} plays, {}",
            e.rank, e.item.name, e.plays, e.time.text
        );
    }
    println!(
        "streaks: current {} day(s), longest {} day(s) ({} to {})",
        sum.streaks.current_days,
        sum.streaks.longest_days,
        sum.streaks.longest_start.as_deref().unwrap_or("-"),
        sum.streaks.longest_end.as_deref().unwrap_or("-")
    );
    println!(
        "heatmap max minutes in one cell: {}",
        sum.heatmap.max_minutes
    );
    Ok(())
}

fn print_mix(m: &Mix) {
    println!(
        "{} [{:?}] id={}  {} songs  made {}",
        m.title,
        m.kind,
        m.id,
        m.tracks.len(),
        when(m.generated_at)
    );
    if let Some(s) = &m.subtitle {
        println!("    {s}");
    }
    for t in m.tracks.iter().take(8) {
        println!("    {}", track_line(t));
    }
    if m.tracks.len() > 8 {
        println!("    ... {} more", m.tracks.len() - 8);
    }
}

pub async fn mix(ctx: &Ctx, cmd: MixCmd) -> Result<()> {
    let m = &ctx.s.mixes;
    match cmd {
        MixCmd::Daily { force } => {
            let list = m.daily_mixes(force).await.context("daily mixes")?;
            println!("{} daily mix(es)", list.len());
            list.iter().for_each(print_mix);
        }
        MixCmd::All => {
            let list = m.refresh_all().await.context("refreshing mixes")?;
            println!("{} mix(es)", list.len());
            list.iter().for_each(print_mix);
        }
        MixCmd::Radio { track_id } => {
            let t = get_track(ctx, &track_id).await?;
            let list = m
                .radio(&RadioSeed::Track(t.id.clone()), &[], 25)
                .await
                .context("radio")?;
            println!("radio from {}: {} songs", track_line(&t), list.len());
            for t in &list {
                println!("  {}", track_line(t));
            }
        }
    }
    Ok(())
}

pub async fn lyrics(ctx: &Ctx, a: IdArg) -> Result<()> {
    let t = get_track(ctx, &a.id).await?;
    println!("track: {}", track_line(&t));
    match ctx.s.lyrics.lyrics(&t).await.context("getting lyrics")? {
        None => println!("(no lyrics found)"),
        Some(l) => {
            if l.instrumental {
                println!("(instrumental)");
            }
            if l.is_synced() {
                for line in &l.synced {
                    let s = line.start_ms;
                    println!(
                        "[{:02}:{:02}.{:02}] {}",
                        s / 60_000,
                        (s / 1000) % 60,
                        (s % 1000) / 10,
                        line.text
                    );
                }
            } else if let Some(p) = &l.plain {
                println!("{p}");
            }
            println!(
                "source: {}  synced: {}  language: {}",
                l.plugin_id.as_deref().unwrap_or("?"),
                l.is_synced(),
                l.language.as_deref().unwrap_or("-")
            );
        }
    }
    Ok(())
}
