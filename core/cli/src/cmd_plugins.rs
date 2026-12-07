//! A2/A3: plugins, repos, health, raw plugin search.

use crate::Ctx;
use crate::fmt::*;
use anyhow::{Context, Result};
use clap::{Args, Subcommand};
use serene_types::*;

#[derive(Subcommand)]
pub enum PluginCmd {
    /// Install a plugin from a folder on disk (plugin.json + code).
    InstallDir { dir: String },
    /// List plugins offered by your repos (refreshes the repos first).
    Available,
    /// Install a plugin from a repo.
    Install { repo_url: String, plugin_id: String },
    /// Update one plugin, or all when no id is given.
    Update { plugin_id: Option<String> },
    /// Remove a plugin.
    Remove { plugin_id: String },
    /// List installed plugins.
    List,
    /// Set a plugin setting (value is JSON: true, 12, "text"; anything else is text).
    Set {
        plugin_id: String,
        key: String,
        value: String,
    },
}

#[derive(Subcommand)]
pub enum RepoCmd {
    /// Add a repo (URL of its repo.json).
    Add { url: String },
    /// List repos.
    List,
    /// Remove a repo.
    Remove { url: String },
}

#[derive(Args)]
pub struct SearchArgs {
    /// Words to search for.
    pub text: String,
    /// Only ask this plugin.
    #[arg(long)]
    pub plugin: Option<String>,
    /// Most results per kind.
    #[arg(long, default_value_t = 10)]
    pub limit: u32,
}

fn installed_line(p: &InstalledPlugin) -> String {
    let kinds: Vec<String> = p
        .manifest
        .kinds
        .iter()
        .map(|k| format!("{k:?}").to_lowercase())
        .collect();
    format!(
        "{}  v{}  enabled={}  kinds={}",
        p.manifest.id,
        p.manifest.version,
        p.enabled,
        kinds.join(",")
    )
}

pub async fn plugin(ctx: &Ctx, cmd: PluginCmd) -> Result<()> {
    let src = &ctx.s.sources;
    match cmd {
        PluginCmd::InstallDir { dir } => {
            let abs = std::path::absolute(&dir).unwrap_or_else(|_| dir.clone().into());
            let p = src
                .install_from_dir(&abs.to_string_lossy())
                .await
                .with_context(|| format!("installing from {}", abs.display()))?;
            println!("installed {}", installed_line(&p));
            let loaded = ctx.s.runtime.loaded();
            println!(
                "loaded in runtime: {}",
                loaded.iter().any(|m| m.id == p.manifest.id)
            );
        }
        PluginCmd::Available => {
            let list = src.refresh_repos().await.context("refreshing repos")?;
            if list.is_empty() {
                println!("(nothing available; add a repo with `repo add <url>`)");
            }
            for a in list {
                println!(
                    "{}  {}  v{}  installed={}  update={}  repo={}",
                    a.entry.id,
                    a.entry.name,
                    a.entry.version,
                    a.installed_version.as_deref().unwrap_or("no"),
                    a.update_available,
                    a.repo_url
                );
            }
        }
        PluginCmd::Install {
            repo_url,
            plugin_id,
        } => {
            let p = src
                .install(&repo_url, &plugin_id)
                .await
                .with_context(|| format!("installing {plugin_id}"))?;
            println!("installed {}", installed_line(&p));
        }
        PluginCmd::Update { plugin_id } => {
            let before: std::collections::BTreeMap<String, String> = src
                .installed()
                .await?
                .into_iter()
                .map(|p| (p.manifest.id, p.manifest.version))
                .collect();
            let updated = match plugin_id {
                Some(id) => vec![
                    src.update(&id)
                        .await
                        .with_context(|| format!("updating {id}"))?,
                ],
                None => src.update_all().await.context("updating all")?,
            };
            if updated.is_empty() {
                println!("nothing to update");
            }
            for p in updated {
                let old = before
                    .get(&p.manifest.id)
                    .map(String::as_str)
                    .unwrap_or("-");
                println!("{}: {} -> {}", p.manifest.id, old, p.manifest.version);
            }
        }
        PluginCmd::Remove { plugin_id } => {
            src.uninstall(&plugin_id)
                .await
                .with_context(|| format!("removing {plugin_id}"))?;
            println!("removed {plugin_id}");
        }
        PluginCmd::List => {
            let list = src.installed().await?;
            if list.is_empty() {
                println!("(no plugins installed)");
            }
            for p in list {
                println!("{}", installed_line(&p));
            }
        }
        PluginCmd::Set {
            plugin_id,
            key,
            value,
        } => {
            let sv: SettingValue =
                serde_json::from_str(&value).unwrap_or(SettingValue::Text(value.clone()));
            src.set_setting(&plugin_id, &key, sv.clone())
                .await
                .with_context(|| format!("setting {key} on {plugin_id}"))?;
            println!(
                "{plugin_id}.{key} = {}",
                serde_json::to_string(&sv).unwrap_or_default()
            );
        }
    }
    Ok(())
}

pub async fn repo(ctx: &Ctx, cmd: RepoCmd) -> Result<()> {
    let src = &ctx.s.sources;
    match cmd {
        RepoCmd::Add { url } => {
            let r = src.add_repo(&url).await.context("adding repo")?;
            println!("added {} ({})", r.url, r.name.unwrap_or_default());
        }
        RepoCmd::List => {
            let list = src.list_repos().await?;
            if list.is_empty() {
                println!("(no repos)");
            }
            for r in list {
                println!(
                    "{}  name={}  enabled={}  last fetched={}",
                    r.url,
                    r.name.as_deref().unwrap_or("-"),
                    r.enabled,
                    r.last_fetched_at
                        .map(when)
                        .unwrap_or_else(|| "never".into())
                );
            }
        }
        RepoCmd::Remove { url } => {
            src.remove_repo(&url).await.context("removing repo")?;
            println!("removed {url}");
        }
    }
    Ok(())
}

pub async fn health(ctx: &Ctx) -> Result<()> {
    let rows = ctx.s.sources.health().await?;
    if rows.is_empty() {
        println!("(no calls recorded yet)");
        return Ok(());
    }
    println!(
        "{:<22} {:<8} {:>6} {:>8} {:>8} {:>8} {:>7}  last error",
        "plugin", "status", "calls", "failures", "timeouts", "success", "avg ms"
    );
    for h in rows {
        println!(
            "{:<22} {:<8} {:>6} {:>8} {:>8} {:>7.0}% {:>7}  {}",
            h.plugin_id,
            format!("{:?}", h.status).to_lowercase(),
            h.calls,
            h.failures,
            h.timeouts,
            h.success_rate * 100.0,
            h.avg_ms,
            h.last_error.as_deref().unwrap_or("-")
        );
    }
    Ok(())
}

pub async fn search(ctx: &Ctx, a: SearchArgs) -> Result<()> {
    let query = ProviderSearchQuery {
        text: Some(a.text.clone()),
        types: vec![
            ProviderSearchType::Track,
            ProviderSearchType::Album,
            ProviderSearchType::Artist,
        ],
        limit: Some(a.limit),
        ..Default::default()
    };
    let results: Vec<(PluginId, Result<ProviderSearchResults, SereneError>)> = match &a.plugin {
        Some(id) => {
            let r = ctx.s.sources.runtime().search(id, &query).await;
            vec![(id.clone(), r)]
        }
        None => ctx.s.sources.search_all(&query, None).await?,
    };
    if results.is_empty() {
        println!("(no enabled plugin can search)");
    }
    for (plugin_id, res) in results {
        println!("== {plugin_id}");
        match res {
            Err(e) => println!("  error: {e}"),
            Ok(r) => {
                println!("  tracks ({}):", r.tracks.len());
                for t in &r.tracks {
                    println!("    {}", provider_track_line(t));
                }
                println!("  albums ({}):", r.albums.len());
                for al in &r.albums {
                    let artists: Vec<&str> = al.artists.iter().map(|x| x.name.as_str()).collect();
                    println!("    {} — {} id={}", al.title, artists.join(", "), al.id);
                }
                println!("  artists ({}):", r.artists.len());
                for ar in &r.artists {
                    println!("    {} id={}", ar.name, ar.id);
                }
            }
        }
    }
    Ok(())
}
