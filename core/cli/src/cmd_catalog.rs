//! A5 catalog and A6 stream matching.

use crate::Ctx;
use crate::fmt::*;
use anyhow::{Context, Result, anyhow, bail};
use clap::{Args, Subcommand};
use serene_types::*;

#[derive(Subcommand)]
pub enum CatalogCmd {
    /// Search tracks, albums and artists (results are saved in the library).
    Search {
        text: String,
        #[arg(long, default_value_t = 10)]
        limit: u32,
    },
    /// Show every field of a song.
    Track { id: String },
    /// Fetch more details for a song from other sources.
    Enrich { id: String },
    /// Set a manual override (value is JSON or text), e.g. `override <id> title "New"`.
    Override {
        track_id: String,
        field: String,
        value: String,
    },
    /// Remove a manual override.
    ClearOverride { track_id: String, field: String },
    /// Show which plugins win for each field.
    Priority,
}

#[derive(Args)]
pub struct PlayUrlArgs {
    /// A Serene track id, or words to search for (first track is used).
    #[arg(required = true, num_args = 1..)]
    pub query: Vec<String>,
}

#[derive(Args)]
pub struct CandidatesArgs {
    pub track_id: String,
}

/// A track from the library (or catalog) by Serene id. Fails if unknown.
pub async fn get_track(ctx: &Ctx, id: &str) -> Result<Track> {
    let sid = SereneId::from(id);
    if let Some(t) = ctx.s.library.track(&sid).await? {
        return Ok(t);
    }
    ctx.s
        .catalog
        .track(&sid)
        .await?
        .ok_or_else(|| anyhow!("no track with id {id}"))
}

pub async fn catalog(ctx: &Ctx, cmd: CatalogCmd) -> Result<()> {
    let cat = &ctx.s.catalog;
    match cmd {
        CatalogCmd::Search { text, limit } => {
            let r = cat
                .search(
                    &text,
                    &[SearchKind::Track, SearchKind::Album, SearchKind::Artist],
                    limit,
                )
                .await
                .context("catalog search")?;
            println!("tracks ({}):", r.tracks.len());
            for t in &r.tracks {
                println!("  {}", track_line(t));
                let mut extra = Vec::new();
                if let Some(u) = &t.artwork_url {
                    extra.push(format!("cover={u}"));
                }
                if let Some(i) = &t.isrc {
                    extra.push(format!("isrc={i}"));
                }
                if !t.credits.is_empty() {
                    let c: Vec<String> = t
                        .credits
                        .iter()
                        .map(|c| format!("{} ({})", c.name, c.role))
                        .collect();
                    extra.push(format!("credits={}", c.join("; ")));
                }
                if !extra.is_empty() {
                    println!("      {}", extra.join("  "));
                }
            }
            println!("albums ({}):", r.albums.len());
            for a in &r.albums {
                println!("  {}", album_line(a));
                if let Some(u) = &a.artwork_url {
                    println!("      cover={u}");
                }
            }
            println!("artists ({}):", r.artists.len());
            for a in &r.artists {
                println!("  {}", artist_line(a));
                if let Some(u) = &a.artwork_url {
                    println!("      image={u}");
                }
            }
        }
        CatalogCmd::Track { id } => {
            let t = get_track(ctx, &id).await?;
            print_track(ctx, &t).await?;
        }
        CatalogCmd::Enrich { id } => {
            let before = get_track(ctx, &id).await?;
            let after = cat
                .enrich_track(&SereneId::from(id.as_str()))
                .await
                .context("enriching")?;
            println!(
                "before: isrc={:?} credits={} genres={} artwork={:?}",
                before.isrc,
                before.credits.len(),
                before.genres.len(),
                before.artwork_url
            );
            println!(
                "after:  isrc={:?} credits={} genres={} artwork={:?}",
                after.isrc,
                after.credits.len(),
                after.genres.len(),
                after.artwork_url
            );
            print_track(ctx, &after).await?;
        }
        CatalogCmd::Override {
            track_id,
            field,
            value,
        } => {
            let id = SereneId::from(track_id.as_str());
            cat.set_override(EntityType::Track, &id, &field, json_or_text(&value))
                .await
                .context("setting override")?;
            let t = get_track(ctx, &track_id).await?;
            println!("override set; track is now: {}", track_line(&t));
        }
        CatalogCmd::ClearOverride { track_id, field } => {
            let id = SereneId::from(track_id.as_str());
            cat.clear_override(EntityType::Track, &id, &field)
                .await
                .context("clearing override")?;
            let t = get_track(ctx, &track_id).await?;
            println!("override cleared; track is now: {}", track_line(&t));
        }
        CatalogCmd::Priority => {
            let p = cat.provider_priority().await?;
            println!("default order: {}", p.default_order.join(", "));
            for (field, order) in &p.per_field {
                println!("  {field}: {}", order.join(", "));
            }
        }
    }
    Ok(())
}

async fn print_track(ctx: &Ctx, t: &Track) -> Result<()> {
    println!("id:           {}", t.id);
    println!("title:        {}", t.title);
    println!("artist:       {}", t.artist_display);
    for a in &t.artists {
        println!(
            "  artist id:  {} ({}){}",
            a.artist_id,
            a.name,
            if a.featured { " featured" } else { "" }
        );
    }
    println!(
        "album:        {} (id {})",
        t.album_title.as_deref().unwrap_or("-"),
        t.album_id
            .as_ref()
            .map(|i| i.to_string())
            .unwrap_or_else(|| "-".into())
    );
    println!("duration:     {}", mmss(t.duration_ms));
    println!("isrc:         {}", t.isrc.as_deref().unwrap_or("-"));
    println!("mbid:         {}", t.mbid.as_deref().unwrap_or("-"));
    println!("track/disc:   {:?} / {:?}", t.track_number, t.disc_number);
    println!("explicit:     {:?}", t.explicit);
    println!("release date: {}", t.release_date.as_deref().unwrap_or("-"));
    println!("bpm:          {:?}", t.bpm);
    println!("genres:       {}", t.genres.join(", "));
    println!("artwork:      {}", t.artwork_url.as_deref().unwrap_or("-"));
    println!("loudness:     {:?}", t.loudness_lufs);
    println!("local:        {}", t.is_local);
    println!("credits:");
    for c in &t.credits {
        println!(
            "  {} — {}{}",
            c.name,
            c.role,
            c.detail
                .as_deref()
                .map(|d| format!(" ({d})"))
                .unwrap_or_default()
        );
    }
    println!("provider links:");
    for l in ctx
        .s
        .library
        .provider_links(EntityType::Track, &t.id)
        .await?
    {
        println!(
            "  {} ref={} via {:?} confidence={:.2}",
            l.plugin_id, l.provider_ref, l.match_method, l.confidence
        );
    }
    println!("overrides:");
    for o in ctx.s.library.overrides(EntityType::Track, &t.id).await? {
        println!("  {} = {}", o.field, o.value);
    }
    Ok(())
}

/// First track of a catalog search when `arg` isn't a known track id.
pub async fn track_by_id_or_search(ctx: &Ctx, arg: &str) -> Result<Track> {
    let sid = SereneId::from(arg);
    if let Some(t) = ctx.s.library.track(&sid).await? {
        return Ok(t);
    }
    let r = ctx
        .s
        .catalog
        .search(arg, &[SearchKind::Track], 5)
        .await
        .context("catalog search")?;
    match r.tracks.into_iter().next() {
        Some(t) => {
            println!("(searched for \"{arg}\"; using {})", track_line(&t));
            Ok(t)
        }
        None => bail!("no track id or search result for \"{arg}\""),
    }
}

pub async fn play_url(ctx: &Ctx, a: PlayUrlArgs) -> Result<()> {
    let t = track_by_id_or_search(ctx, &a.query.join(" ")).await?;
    let r = ctx
        .s
        .matcher
        .resolve(&t, StreamQuality::High)
        .await
        .context("resolving a stream")?;
    println!("track:   {}", track_line(&t));
    println!(
        "plugin:  {}  ref={}  origin={:?}",
        r.plugin_id, r.source_ref, r.origin
    );
    println!(
        "quality: {:?}  format={:?}  bitrate={:?} kbps",
        r.quality, r.format, r.bitrate_kbps
    );
    match r.expires_at {
        Some(e) => println!("expires: {} (in {} s)", when(e), (e - now_ms()) / 1000),
        None => println!("expires: never"),
    }
    println!("url:");
    println!("{}", r.url);
    Ok(())
}

pub async fn candidates(ctx: &Ctx, a: CandidatesArgs) -> Result<()> {
    let t = get_track(ctx, &a.track_id).await?;
    println!("track: {}", track_line(&t));
    let list = ctx
        .s
        .matcher
        .candidates(&t)
        .await
        .context("finding candidates")?;
    if list.is_empty() {
        println!("(no candidates)");
    }
    for c in list {
        println!(
            "{:.3}  {}  {} — {} [{}] ref={}{}  label={}",
            c.score,
            c.plugin_id,
            c.title,
            c.artist_display,
            mmss(c.duration_ms),
            c.source_ref,
            if c.picked { "  PICKED" } else { "" },
            c.label
        );
    }
    Ok(())
}
