//! A7: the queue. Every command saves the playback state afterwards (main.rs).

use crate::Ctx;
use crate::fmt::*;
use anyhow::{Result, bail};
use clap::Subcommand;
use serene_types::*;

#[derive(Subcommand)]
pub enum QueueCmd {
    /// Replace the queue with these songs and start at the first.
    Play {
        #[arg(required = true, num_args = 1..)]
        track_ids: Vec<String>,
    },
    /// Skip to the next song.
    Next,
    /// Go back (restarts the song if more than 3 s in).
    Prev,
    /// Set the position in the current song, in milliseconds.
    Seek { ms: u64 },
    /// Shuffle on or off.
    Shuffle { mode: String },
    /// Repeat: off, all or one.
    Repeat { mode: String },
    /// Add songs to the end of the queue.
    Add {
        #[arg(required = true, num_args = 1..)]
        track_ids: Vec<String>,
    },
    /// Add songs right after the current one.
    PlayNext {
        #[arg(required = true, num_args = 1..)]
        track_ids: Vec<String>,
    },
    /// Show the queue.
    Show,
}

fn ids(v: Vec<String>) -> Vec<SereneId> {
    v.into_iter().map(SereneId::from).collect()
}

async fn line_for(ctx: &Ctx, id: &SereneId) -> String {
    match ctx.s.library.track(id).await {
        Ok(Some(t)) => track_line(&t),
        _ => format!("(unknown track) id={id}"),
    }
}

pub async fn queue(ctx: &Ctx, cmd: QueueCmd) -> Result<()> {
    let q = &ctx.s.queue;
    match cmd {
        QueueCmd::Play { track_ids } => {
            let ctx_play = PlayContext {
                context_type: ContextType::Other,
                context_id: None,
                title: Some("CLI".into()),
            };
            q.set_queue(ids(track_ids), 0, Some(ctx_play), false);
        }
        QueueCmd::Next => {
            if q.skip_next().is_none() {
                println!("(end of queue)");
            }
        }
        QueueCmd::Prev => {
            let pos = q.state().position_ms;
            if q.previous(pos).is_none() {
                println!("(nothing before)");
            }
        }
        QueueCmd::Seek { ms } => q.set_position(ms),
        QueueCmd::Shuffle { mode } => match mode.as_str() {
            "on" => q.set_shuffle(true),
            "off" => q.set_shuffle(false),
            _ => bail!("shuffle takes on or off"),
        },
        QueueCmd::Repeat { mode } => q.set_repeat(match mode.as_str() {
            "off" => RepeatMode::Off,
            "all" => RepeatMode::All,
            "one" => RepeatMode::One,
            _ => bail!("repeat takes off, all or one"),
        }),
        QueueCmd::Add { track_ids } => q.add_to_queue(ids(track_ids)),
        QueueCmd::PlayNext { track_ids } => q.play_next(ids(track_ids)),
        QueueCmd::Show => {}
    }
    show(ctx).await;
    Ok(())
}

async fn show(ctx: &Ctx) {
    let q = &ctx.s.queue;
    let st = q.state();
    match q.current() {
        Some(c) => println!("now:      {}", line_for(ctx, &c.track_id).await),
        None => println!("now:      (nothing)"),
    }
    println!(
        "position: {} ms   index: {} of {}   shuffle: {}   repeat: {:?}",
        st.position_ms,
        st.index,
        st.items.len(),
        if st.shuffle { "on" } else { "off" },
        st.repeat
    );
    if let Some(c) = &st.context {
        println!(
            "context:  {:?} {}",
            c.context_type,
            c.title.as_deref().unwrap_or("")
        );
    }
    println!("upcoming:");
    for (i, it) in q.upcoming(10).iter().enumerate() {
        println!(
            "  {:>2}. [{:?}] {}",
            i + 1,
            it.origin,
            line_for(ctx, &it.track_id).await
        );
    }
    println!("history:");
    for id in q.history(5) {
        println!("  {}", line_for(ctx, &id).await);
    }
}
