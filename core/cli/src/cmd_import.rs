//! B4: import a playlist from another app and print the not-found report.

use crate::Ctx;
use anyhow::{Context, Result};
use clap::Args;
use serene_types::*;
use std::sync::{Arc, Mutex};

#[derive(Args)]
pub struct ImportArgs {
    /// Share link of the playlist (Spotify or YouTube).
    pub url: String,
    /// Most not-found / uncertain lines to print (0 = all).
    #[arg(long, default_value_t = 0)]
    pub show: usize,
}

/// One printable report line, e.g. `  #12 Title - A, B (reason)`.
fn miss_line(m: &ImportMiss) -> String {
    let artists = if m.artists.is_empty() {
        String::new()
    } else {
        format!(" - {}", m.artists.join(", "))
    };
    format!("  #{} {}{} ({})", m.position, m.title, artists, m.reason)
}

/// The whole report as text (pure, so it is unit-tested).
pub fn format_report(r: &ImportReport, show: usize) -> String {
    let mut out = String::new();
    out.push_str(&format!("imported \"{}\" from {}\n", r.title, r.source_url));
    out.push_str(&format!(
        "playlist id: {}\n",
        r.playlist_id
            .as_ref()
            .map(|i| i.to_string())
            .unwrap_or_else(|| "(none)".into())
    ));
    out.push_str(&format!(
        "total {}  matched {}  not found {}  uncertain {}  complete {}\n",
        r.total,
        r.matched,
        r.not_found.len(),
        r.uncertain.len(),
        r.complete
    ));
    for w in &r.warnings {
        out.push_str(&format!("warning: {w}\n"));
    }
    for (label, list) in [("not found", &r.not_found), ("uncertain", &r.uncertain)] {
        if list.is_empty() {
            continue;
        }
        out.push_str(&format!("{label}:\n"));
        let n = if show == 0 {
            list.len()
        } else {
            show.min(list.len())
        };
        for m in &list[..n] {
            out.push_str(&miss_line(m));
            out.push('\n');
        }
        if n < list.len() {
            out.push_str(&format!("  ... and {} more\n", list.len() - n));
        }
    }
    out
}

pub async fn import_playlist(ctx: &Ctx, a: ImportArgs) -> Result<()> {
    let last = Arc::new(Mutex::new(0u32));
    let last2 = last.clone();
    let progress: Box<dyn Fn(ImportProgress) + Send + Sync> = Box::new(move |p| {
        let mut l = last2.lock().unwrap();
        // Print every 10th song so a long playlist stays readable.
        if p.done == p.total || p.done >= *l + 10 || p.done == 1 {
            *l = p.done;
            eprintln!(
                "  {}/{}  {}",
                p.done,
                p.total,
                p.current_title.unwrap_or_default()
            );
        }
    });
    let report = ctx
        .s
        .matcher
        .import_playlist(a.url.trim(), Some(progress))
        .await
        .context("importing the playlist")?;
    print!("{}", format_report(&report, a.show));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn report_text_lists_misses_and_truncates() {
        let miss = |n: u32| ImportMiss {
            position: n,
            title: format!("Song {n}"),
            artists: vec!["A".into(), "B".into()],
            reason: "no match".into(),
        };
        let r = ImportReport {
            title: "Mix".into(),
            source_url: "https://x".into(),
            total: 3,
            matched: 1,
            not_found: vec![miss(2), miss(3)],
            warnings: vec!["Read 3 of 9".into()],
            ..Default::default()
        };
        let t = format_report(&r, 1);
        assert!(t.contains("total 3  matched 1  not found 2"));
        assert!(t.contains("#2 Song 2 - A, B (no match)"));
        assert!(!t.contains("#3 Song 3"));
        assert!(t.contains("... and 1 more"));
        assert!(t.contains("warning: Read 3 of 9"));
    }
}
