//! A4 library, A12 local files, devices and info.

use crate::Ctx;
use crate::cmd_catalog::get_track;
use crate::fmt::*;
use anyhow::{Context, Result};
use clap::{Args, Subcommand};
use serene_types::*;

#[derive(Args)]
pub struct IdArg {
    /// Serene track id.
    pub id: String,
}

#[derive(Subcommand)]
pub enum PlaylistCmd {
    /// Make a playlist.
    Create {
        name: String,
        #[arg(long)]
        folder: Option<String>,
    },
    /// Add songs (Serene track ids) to the end of a playlist.
    Add {
        playlist_id: String,
        #[arg(required = true, num_args = 1..)]
        track_ids: Vec<String>,
    },
    /// List playlists.
    List,
    /// Show a playlist and its songs.
    Show { id: String },
}

#[derive(Subcommand)]
pub enum FolderCmd {
    /// Make a folder.
    Create {
        name: String,
        #[arg(long)]
        parent: Option<String>,
    },
    /// List folders.
    List,
}

#[derive(Subcommand)]
pub enum LibCmd {
    /// Offline search of your library.
    Search { text: String },
    /// The library list (playlists, folders, albums, artists, liked).
    List,
}

#[derive(Subcommand)]
pub enum LocalCmd {
    /// Add a music folder and scan it.
    Add { folder: String },
    /// Re-scan one folder, or all.
    Scan { folder: Option<String> },
    /// List folders and their files.
    List,
}

pub async fn like(ctx: &Ctx, a: IdArg, on: bool) -> Result<()> {
    let t = get_track(ctx, &a.id).await?;
    if on {
        ctx.s.library.like_track(&t.id).await.context("liking")?;
    } else {
        ctx.s
            .library
            .unlike_track(&t.id)
            .await
            .context("unliking")?;
    }
    println!(
        "{} {}  (liked now: {}, total liked: {})",
        if on { "liked" } else { "unliked" },
        track_line(&t),
        ctx.s.library.is_liked(&t.id).await?,
        ctx.s.library.liked_count().await?
    );
    Ok(())
}

pub async fn liked(ctx: &Ctx) -> Result<()> {
    let list = ctx
        .s
        .library
        .liked_tracks(Page {
            limit: 1000,
            offset: 0,
        })
        .await?;
    println!("{} liked", list.len());
    for l in list {
        println!("  {}  liked {}", track_line(&l.track), when(l.liked_at));
    }
    Ok(())
}

pub async fn playlist(ctx: &Ctx, cmd: PlaylistCmd) -> Result<()> {
    let lib = &ctx.s.library;
    match cmd {
        PlaylistCmd::Create { name, folder } => {
            let f = folder.map(SereneId::from);
            let p = lib.create_playlist(&name, f.as_ref()).await?;
            println!("created playlist \"{}\" id={}", p.name, p.id);
        }
        PlaylistCmd::Add {
            playlist_id,
            track_ids,
        } => {
            let ids: Vec<SereneId> = track_ids
                .iter()
                .map(|s| SereneId::from(s.as_str()))
                .collect();
            for id in &ids {
                get_track(ctx, id.as_str()).await?;
            }
            let items = lib
                .add_to_playlist(&SereneId::from(playlist_id.as_str()), &ids, InsertAt::End)
                .await
                .context("adding to playlist")?;
            println!("added {} song(s)", items.len());
        }
        PlaylistCmd::List => {
            let list = lib.playlists().await?;
            println!("{} playlist(s)", list.len());
            for p in list {
                println!(
                    "  {} ({} songs, {}) folder={} id={}",
                    p.name,
                    p.track_count,
                    mmss(Some(p.total_duration_ms)),
                    p.folder_id
                        .map(|f| f.to_string())
                        .unwrap_or_else(|| "-".into()),
                    p.id
                );
            }
        }
        PlaylistCmd::Show { id } => {
            let pid = SereneId::from(id.as_str());
            let p = lib
                .playlist(&pid)
                .await?
                .ok_or_else(|| anyhow::anyhow!("no playlist {id}"))?;
            println!("{} ({} songs) id={}", p.name, p.track_count, p.id);
            for (i, it) in lib.playlist_items(&pid).await?.iter().enumerate() {
                println!("  {:>3}. {}  item={}", i + 1, track_line(&it.track), it.id);
            }
        }
    }
    Ok(())
}

pub async fn folder(ctx: &Ctx, cmd: FolderCmd) -> Result<()> {
    let lib = &ctx.s.library;
    match cmd {
        FolderCmd::Create { name, parent } => {
            let p = parent.map(SereneId::from);
            let f = lib.create_folder(&name, p.as_ref()).await?;
            println!("created folder \"{}\" id={}", f.name, f.id);
        }
        FolderCmd::List => {
            let list = lib.folders().await?;
            println!("{} folder(s)", list.len());
            for f in list {
                println!(
                    "  {} parent={} id={}",
                    f.name,
                    f.parent_id
                        .map(|p| p.to_string())
                        .unwrap_or_else(|| "-".into()),
                    f.id
                );
            }
        }
    }
    Ok(())
}

pub async fn lib(ctx: &Ctx, cmd: LibCmd) -> Result<()> {
    let lib = &ctx.s.library;
    match cmd {
        LibCmd::Search { text } => {
            let r = lib.search(&text, 20).await?;
            println!("tracks ({}):", r.tracks.len());
            for t in &r.tracks {
                println!("  {}", track_line(t));
            }
            println!("albums ({}):", r.albums.len());
            for a in &r.albums {
                println!("  {}", album_line(a));
            }
            println!("artists ({}):", r.artists.len());
            for a in &r.artists {
                println!("  {}", artist_line(a));
            }
            println!("playlists ({}):", r.playlists.len());
            for p in &r.playlists {
                println!("  {} ({} songs) id={}", p.name, p.track_count, p.id);
            }
        }
        LibCmd::List => {
            let v = lib.library(LibrarySort::Recent, LibraryFilter::All).await?;
            println!("pinned:");
            for e in &v.pinned {
                println!("  {}", entry_line(e));
            }
            println!("items:");
            for e in &v.items {
                println!("  {}", entry_line(e));
            }
        }
    }
    Ok(())
}

fn entry_line(e: &LibraryEntry) -> String {
    match e {
        LibraryEntry::Liked { count } => format!("Liked songs ({count})"),
        LibraryEntry::Playlist { playlist: p } => {
            format!("playlist  {} ({} songs) id={}", p.name, p.track_count, p.id)
        }
        LibraryEntry::Folder {
            folder,
            playlist_count,
        } => format!(
            "folder    {} ({} playlists) id={}",
            folder.name, playlist_count, folder.id
        ),
        LibraryEntry::Album { album, .. } => format!("album     {}", album_line(album)),
        LibraryEntry::Artist { artist, .. } => format!("artist    {}", artist_line(artist)),
    }
}

pub async fn local(ctx: &Ctx, cmd: LocalCmd) -> Result<()> {
    let lf = &ctx.s.local_files;
    match cmd {
        LocalCmd::Add { folder } => {
            let abs = std::path::absolute(&folder).unwrap_or_else(|_| folder.clone().into());
            let path = abs.to_string_lossy().into_owned();
            let f = lf.add_folder(&path).await.context("adding folder")?;
            println!("folder added: {}", f.path);
            let r = lf.scan(Some(&f.path)).await.context("scanning")?;
            print_scan(&r);
        }
        LocalCmd::Scan { folder } => {
            let abs = folder.map(|f| {
                std::path::absolute(&f)
                    .unwrap_or_else(|_| f.clone().into())
                    .to_string_lossy()
                    .into_owned()
            });
            let r = lf.scan(abs.as_deref()).await.context("scanning")?;
            print_scan(&r);
        }
        LocalCmd::List => {
            for f in lf.folders().await? {
                println!(
                    "folder {}  files={}  last scan={}",
                    f.path,
                    f.file_count,
                    f.last_scan_at.map(when).unwrap_or_else(|| "never".into())
                );
            }
            for f in ctx.s.device_store.local_files(None).await? {
                println!(
                    "  {}  track={}  {} — {}",
                    f.path,
                    f.track_id
                        .map(|t| t.to_string())
                        .unwrap_or_else(|| "-".into()),
                    f.tags.title.as_deref().unwrap_or("?"),
                    f.tags.artists.join(", ")
                );
            }
        }
    }
    Ok(())
}

fn print_scan(r: &ScanReport) {
    println!(
        "scan: folders={} files seen={} added={} updated={} removed={} errors={}",
        r.folders,
        r.files_seen,
        r.added,
        r.updated,
        r.removed,
        r.errors.len()
    );
    for (p, e) in &r.errors {
        println!("  error: {p}: {e}");
    }
}

pub async fn devices(ctx: &Ctx) -> Result<()> {
    let me = ctx.s.library.device_id();
    for d in ctx.s.library.devices().await? {
        println!(
            "{}{}  {} ({})  first seen {}  last seen {}",
            d.id,
            if d.id == me { " *this device*" } else { "" },
            d.name,
            d.platform.as_str(),
            when(d.first_seen_at),
            when(d.last_seen_at)
        );
    }
    Ok(())
}

pub async fn info(ctx: &Ctx) -> Result<()> {
    let s = &ctx.s;
    println!("device id:    {}", s.library.device_id());
    println!("device name:  {}", ctx.config.device_name);
    println!("data dir:     {}", ctx.data.display());
    println!("core version: {CORE_VERSION}");
    println!("plugins:      {}", s.sources.installed().await?.len());
    println!("repos:        {}", s.sources.list_repos().await?.len());
    println!("liked:        {}", s.library.liked_count().await?);
    println!("playlists:    {}", s.library.playlists().await?.len());
    println!("folders:      {}", s.library.folders().await?.len());
    println!("downloads:    {}", s.downloads.list(None).await?.len());
    println!("local folders:{}", s.local_files.folders().await?.len());
    println!("devices:      {}", s.library.devices().await?.len());
    println!("queue:        {} item(s)", s.queue.state().items.len());
    Ok(())
}
