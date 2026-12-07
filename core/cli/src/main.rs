//! `serene`: the command-line tool that proves each PLAN.md build step works
//! with the real modules (no fakes). One tokio main, one subcommand per check.

mod cmd_catalog;
mod cmd_dl;
mod cmd_import;
mod cmd_insights;
mod cmd_library;
mod cmd_plugins;
mod cmd_queue;
mod cmd_sync;
mod fmt;

use anyhow::{Context, Result};
use clap::{Parser, Subcommand};
use serene_types::traits::Services;
use serene_types::*;
use std::path::PathBuf;

/// Everything a command needs: the real modules and where they live.
pub struct Ctx {
    pub s: Services,
    pub config: CoreConfig,
    pub data: PathBuf,
}

#[derive(Parser)]
#[command(
    name = "serene",
    version,
    about = "Serene Music core command-line tool: exercises the real modules, step by step."
)]
struct Cli {
    /// Data folder (database, plugins, downloads, cache).
    #[arg(long, global = true, default_value = "./serene-data")]
    data: PathBuf,
    /// Device name registered in the library.
    #[arg(long, global = true, default_value = "CLI")]
    device_name: String,
    /// Allow http:// plugin repos (only for a repo served from localhost in tests).
    #[arg(long, global = true)]
    allow_http: bool,
    /// Turn on tracing (-v info, -vv debug). RUST_LOG overrides.
    #[arg(short = 'v', long, global = true, action = clap::ArgAction::Count)]
    verbose: u8,
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Install, update, remove and configure plugins.
    #[command(subcommand)]
    Plugin(cmd_plugins::PluginCmd),
    /// Manage plugin repositories.
    #[command(subcommand)]
    Repo(cmd_plugins::RepoCmd),
    /// Source health table (calls, failures, speed).
    Health,
    /// Raw plugin search (no catalog): per-plugin results.
    Search(cmd_plugins::SearchArgs),
    /// Catalog: search, inspect, enrich, override.
    #[command(subcommand)]
    Catalog(cmd_catalog::CatalogCmd),
    /// Resolve a song (Serene id or search text) to a playable URL.
    PlayUrl(cmd_catalog::PlayUrlArgs),
    /// Scored stream candidates for a song.
    Candidates(cmd_catalog::CandidatesArgs),
    /// Like a song.
    Like(cmd_library::IdArg),
    /// Unlike a song.
    Unlike(cmd_library::IdArg),
    /// List liked songs.
    Liked,
    /// Playlists.
    #[command(subcommand)]
    Playlist(cmd_library::PlaylistCmd),
    /// Playlist folders.
    #[command(subcommand)]
    Folder(cmd_library::FolderCmd),
    /// Offline library search and the library list.
    #[command(subcommand)]
    Lib(cmd_library::LibCmd),
    /// The queue (saved between runs).
    #[command(subcommand)]
    Queue(cmd_queue::QueueCmd),
    /// Fake listening history for testing stats.
    #[command(subcommand)]
    History(cmd_insights::HistoryCmd),
    /// Listening stats.
    Stats(cmd_insights::StatsArgs),
    /// Daily mixes, all mixes, radio.
    #[command(subcommand)]
    Mix(cmd_insights::MixCmd),
    /// Lyrics for a song.
    Lyrics(cmd_library::IdArg),
    /// Downloads and smart-download rules.
    #[command(subcommand)]
    Dl(cmd_dl::DlCmd),
    /// Sync with Supabase.
    #[command(subcommand)]
    Sync(cmd_sync::SyncCmd),
    /// Backup files.
    #[command(subcommand)]
    Backup(cmd_sync::BackupCmd),
    /// Passphrase for plugin API keys.
    #[command(subcommand)]
    Secrets(cmd_sync::SecretsCmd),
    /// Import a playlist from another app by its share link; prints the report.
    ImportPlaylist(cmd_import::ImportArgs),
    /// Local music folders.
    #[command(subcommand)]
    Local(cmd_library::LocalCmd),
    /// Devices that use this library.
    Devices,
    /// This install: device id, data folder, version, counts.
    Info,
}

fn init_tracing(verbose: u8) {
    use tracing_subscriber::EnvFilter;
    let default = match verbose {
        0 => "warn",
        1 => "info",
        _ => "debug",
    };
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new(default));
    let _ = tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_writer(std::io::stderr)
        .with_ansi(false)
        .try_init();
}

/// Build the real modules and do the same start-up as the app's `init_core`.
async fn start(cli: &Cli) -> Result<Ctx> {
    let data = std::path::absolute(&cli.data).unwrap_or_else(|_| cli.data.clone());
    for sub in ["", "downloads", "cache"] {
        std::fs::create_dir_all(data.join(sub))
            .with_context(|| format!("creating {}", data.join(sub).display()))?;
    }
    let config = CoreConfig {
        data_dir: data.to_string_lossy().into_owned(),
        download_dir: data.join("downloads").to_string_lossy().into_owned(),
        cache_dir: data.join("cache").to_string_lossy().into_owned(),
        platform: Platform::Cli,
        device_name: cli.device_name.clone(),
        country: "GB".into(),
        locale: "en-GB".into(),
    };
    let store = serene_library::SqliteStore::open(data.join("serene.db"))
        .await
        .context("opening the database")?;
    let sources_config = serene_sources::SourcesConfig {
        allow_http: cli.allow_http,
        ..Default::default()
    };
    let s = serene_api::wiring::build_with(store, &config, sources_config);
    s.library
        .register_device(&config.device_name, Platform::Cli)
        .await
        .context("registering this device")?;
    // Plugin API keys are encrypted: unlock first when a passphrase is given.
    if let Ok(pass) = std::env::var("SERENE_PASSPHRASE") {
        if s.secrets.is_set_up().await.unwrap_or(false) {
            if let Err(e) = s.secrets.unlock(&pass).await {
                eprintln!("warning: could not unlock secrets: {e}");
            }
        }
    }
    match s.sources.load_all().await {
        Ok(failed) => {
            for (id, reason) in failed {
                eprintln!("warning: plugin {id} failed to load: {reason}");
            }
        }
        Err(e) => eprintln!("warning: loading plugins failed: {e}"),
    }
    if let Ok(Some(state)) = s
        .library
        .playback_state()
        .await
        .map(|o| o.filter(|st| !st.items.is_empty()))
    {
        s.queue.restore(state);
    }
    Ok(Ctx { s, config, data })
}

#[tokio::main]
async fn main() -> Result<()> {
    // Finds `.env` in this folder or any parent; fine if there isn't one.
    let _ = dotenvy::dotenv();
    let cli = Cli::parse();
    init_tracing(cli.verbose);
    let ctx = start(&cli).await?;
    let changes_queue = matches!(cli.command, Command::Queue(_));
    run(&ctx, cli.command).await?;
    if changes_queue {
        ctx.s
            .library
            .save_playback_state(&ctx.s.queue.state())
            .await
            .context("saving the queue")?;
    }
    Ok(())
}

async fn run(ctx: &Ctx, command: Command) -> Result<()> {
    use cmd_library as lib;
    match command {
        Command::Plugin(c) => cmd_plugins::plugin(ctx, c).await,
        Command::Repo(c) => cmd_plugins::repo(ctx, c).await,
        Command::Health => cmd_plugins::health(ctx).await,
        Command::Search(a) => cmd_plugins::search(ctx, a).await,
        Command::Catalog(c) => cmd_catalog::catalog(ctx, c).await,
        Command::PlayUrl(a) => cmd_catalog::play_url(ctx, a).await,
        Command::Candidates(a) => cmd_catalog::candidates(ctx, a).await,
        Command::Like(a) => lib::like(ctx, a, true).await,
        Command::Unlike(a) => lib::like(ctx, a, false).await,
        Command::Liked => lib::liked(ctx).await,
        Command::Playlist(c) => lib::playlist(ctx, c).await,
        Command::Folder(c) => lib::folder(ctx, c).await,
        Command::Lib(c) => lib::lib(ctx, c).await,
        Command::Queue(c) => cmd_queue::queue(ctx, c).await,
        Command::History(c) => cmd_insights::history(ctx, c).await,
        Command::Stats(a) => cmd_insights::stats(ctx, a).await,
        Command::Mix(c) => cmd_insights::mix(ctx, c).await,
        Command::Lyrics(a) => cmd_insights::lyrics(ctx, a).await,
        Command::Dl(c) => cmd_dl::dl(ctx, c).await,
        Command::Sync(c) => cmd_sync::sync(ctx, c).await,
        Command::Backup(c) => cmd_sync::backup(ctx, c).await,
        Command::Secrets(c) => cmd_sync::secrets(ctx, c).await,
        Command::Local(c) => lib::local(ctx, c).await,
        Command::ImportPlaylist(a) => cmd_import::import_playlist(ctx, a).await,
        Command::Devices => lib::devices(ctx).await,
        Command::Info => lib::info(ctx).await,
    }
}
