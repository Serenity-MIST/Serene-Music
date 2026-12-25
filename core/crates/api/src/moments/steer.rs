//! Changing direction while music plays: new coming songs, never the one that
//! plays and never the ones the person queued.

use super::sets::{clamp_level, near_level, plain_reason};
use super::{Pick, Pool, Song, Taste, arrange, artist_key, main_artist, pool, remember};
use crate::moments_api::SteerKind;
use crate::player;
use crate::state::{self, Core};
use anyhow::{Result, bail};
use serene_types as st;
use std::collections::HashSet;
use std::sync::Arc;

/// Songs put after the current one.
const COMING: usize = 25;
/// Context of the queue the Play button starts (the app passes it).
const PLAY_BUTTON: &str = "moment:just_play";
/// A song left this soon after it started was the wrong one.
const QUICK_MS: i64 = 20_000;

/// What plays now, and what can't be offered again.
struct Now {
    track: st::Track,
    uid: String,
    /// The current song, songs the person queued, and songs just heard.
    used: HashSet<st::SereneId>,
    /// Coming songs that may be replaced, in order.
    coming: Vec<st::SereneId>,
    just_heard: Vec<st::SereneId>,
}

async fn playing(core: &Core) -> Result<Now> {
    let s = &core.services;
    let q = s.queue.state();
    let Some(item) = q.current().cloned() else {
        bail!("Play something first, then change it.");
    };
    let Some(track) = s.catalog.track(&item.track_id).await? else {
        bail!("Play something first, then change it.");
    };
    let mut used: HashSet<st::SereneId> = HashSet::from([item.track_id.clone()]);
    let mut coming = Vec::new();
    for i in q.items.iter().skip(q.index + 1) {
        if player::is_queued_by_person(i.origin) {
            used.insert(i.track_id.clone());
        } else {
            coming.push(i.track_id.clone());
        }
    }
    let just_heard = s.queue.history(40);
    used.extend(just_heard.iter().cloned());
    Ok(Now {
        track,
        uid: item.uid,
        used,
        coming,
        just_heard,
    })
}

/// Put `picks` in place of the coming songs and remember why.
async fn put(core: &Arc<Core>, now: &Now, picks: Vec<Pick>, none: &str) -> Result<()> {
    if picks.is_empty() {
        bail!("{none}");
    }
    let ids = picks.iter().map(|p| p.track.id.clone()).collect();
    if !player::replace_coming(core, &now.uid, ids).await {
        bail!("The music changed meanwhile, so nothing was replaced.");
    }
    remember(core, &picks);
    Ok(())
}

pub(crate) async fn steer(core: &Arc<Core>, kind: SteerKind) -> Result<String> {
    let now = playing(core).await?;
    let title = now.track.title.clone();
    let after = artist_key(&now.track);
    match kind {
        SteerKind::Calmer | SteerKind::Livelier => {
            let up = kind == SteerKind::Livelier;
            let pool = pool(core).await?;
            let mut taste = Taste::read(core).await?;
            let from = taste.energy(&now.track);
            let level = clamp_level(from.unwrap_or(0.5) + if up { 0.3 } else { -0.3 });
            let picks = near_level(&pool, &mut taste, level, 10, |s, e| {
                !now.used.contains(&s.track.id)
                    && from.is_none_or(|f| if up { e > f + 0.03 } else { e < f - 0.03 })
            });
            let (done, none) = if up {
                (
                    "Livelier songs are next.",
                    "None of your songs is known to be livelier than this one.",
                )
            } else {
                (
                    "Calmer songs are next.",
                    "None of your songs is known to be calmer than this one.",
                )
            };
            put(core, &now, arrange(picks, COMING, Some(&after)), none).await?;
            Ok(done.into())
        }
        SteerKind::MoreLikeThis => {
            let mut picks = radio(core, &now, COMING, &format!("Goes with {title}")).await;
            if picks.len() < 5 {
                let pool = pool(core).await?;
                let mut taste = Taste::read(core).await?;
                picks.extend(alike(&pool, &mut taste, &now, &picks));
            }
            let picks = arrange(picks, COMING, Some(&after));
            put(core, &now, picks, "No songs like this one turned up.").await?;
            Ok(format!("More songs like {title} are next."))
        }
        SteerKind::SomethingElse => {
            something_else(core, &now).await?;
            Ok("Something different is next.".into())
        }
        SteerKind::NotThisArtist => {
            let Some(artist) = main_artist(&now.track).cloned() else {
                bail!("Serene doesn't know who plays this song.");
            };
            super::set_not_today(core, artist.artist_id.as_str()).await?;
            let pool = pool(core).await?;
            let mut taste = Taste::read(core).await?;
            // Songs already coming stay when they are by someone else.
            let mut keep = Vec::new();
            for t in core.services.library.tracks(&now.coming).await? {
                if taste.allows(&t) && !now.used.contains(&t.id) {
                    keep.push(t);
                }
            }
            let ids: HashSet<st::SereneId> = keep.iter().map(|t| t.id.clone()).collect();
            let mut picks: Vec<Pick> = keep
                .into_iter()
                .map(|t| Pick {
                    reason: super::why(core, t.id.as_str())
                        .unwrap_or_else(|| "Was coming up already".into()),
                    track: t,
                    score: 0.0,
                })
                .collect();
            if picks.len() < 10 {
                let more = liked_most(&pool, &mut taste, |s| {
                    !now.used.contains(&s.track.id) && !ids.contains(&s.track.id)
                });
                let room = COMING - picks.len();
                picks.extend(arrange(more, room, None));
            }
            if picks.is_empty() {
                // Nothing else to play, but their songs still go.
                player::replace_coming(core, &now.uid, Vec::new()).await;
            } else {
                put(core, &now, picks, "").await?;
            }
            Ok(format!("No more {} today.", artist.name))
        }
        SteerKind::OnlyNew => {
            let pool = pool(core).await?;
            let mut picks = radio(core, &now, 60, &format!("New to you, close to {title}")).await;
            // New means no play at all, not even a skipped one.
            picks.retain(|p| {
                pool.get(&p.track.id)
                    .is_none_or(|s| s.plays.is_empty() && s.skips == 0)
            });
            let picks = arrange(picks, COMING, Some(&after));
            put(
                core,
                &now,
                picks,
                "No songs that are new to you turned up. Try again online or from another song.",
            )
            .await?;
            Ok("Only songs you have never played are next.".into())
        }
    }
}

pub(crate) async fn steer_energy(core: &Arc<Core>, level: f64) -> Result<()> {
    let level = clamp_level(level);
    let now = playing(core).await?;
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    let picks = near_level(&pool, &mut taste, level, 10, |s, _| {
        !now.used.contains(&s.track.id)
    });
    let picks = arrange(picks, COMING, Some(&artist_key(&now.track)));
    put(
        core,
        &now,
        picks,
        "None of your songs is known to sound like that yet.",
    )
    .await
}

/// Radio on the current song, best first.
async fn radio(core: &Core, now: &Now, limit: usize, reason: &str) -> Vec<Pick> {
    let exclude: Vec<st::SereneId> = now.used.iter().cloned().collect();
    let seed = st::RadioSeed::Track(now.track.id.clone());
    let found = core
        .services
        .mixes
        .radio(&seed, &exclude, limit as u32)
        .await
        .unwrap_or_else(|e| {
            tracing::debug!(error = %e, "moments: radio for a new direction failed");
            Vec::new()
        });
    let found = super::tidy_radio(core, found).await;
    let n = found.len() as f64;
    found
        .into_iter()
        .enumerate()
        .map(|(i, track)| Pick {
            track,
            reason: reason.to_string(),
            // Above anything from the listener's own songs.
            score: 100.0 + n - i as f64,
        })
        .collect()
}

/// The listener's own songs by the same artist or with the same tag.
fn alike(pool: &Pool, taste: &mut Taste, now: &Now, have: &[Pick]) -> Vec<Pick> {
    let artist = artist_key(&now.track);
    let mut out = Vec::new();
    for s in &pool.songs {
        if now.used.contains(&s.track.id)
            || !taste.allows(&s.track)
            || have.iter().any(|p| p.track.id == s.track.id)
        {
            continue;
        }
        let tag = s
            .track
            .genres
            .iter()
            .find(|g| now.track.genres.iter().any(|x| x.eq_ignore_ascii_case(g)));
        let reason = if artist_key(&s.track) == artist {
            format!("Also by {}", now.track.artist_display)
        } else if let Some(g) = tag {
            format!("Also tagged {g}")
        } else {
            continue;
        };
        out.push(Pick {
            track: s.track.clone(),
            reason,
            score: taste.liking(s),
        });
    }
    out
}

fn liked_most(pool: &Pool, taste: &mut Taste, keep: impl Fn(&Song) -> bool) -> Vec<Pick> {
    let mut out = Vec::new();
    for s in &pool.songs {
        if keep(s) && taste.allows(&s.track) {
            out.push(Pick {
                track: s.track.clone(),
                reason: plain_reason(s),
                score: taste.liking(s),
            });
        }
    }
    out
}

/// Songs unlike the last few: other artists, and other styles when there are
/// any.
async fn something_else(core: &Arc<Core>, now: &Now) -> Result<()> {
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    let mut away_from = vec![now.track.clone()];
    let last: Vec<st::SereneId> = now.just_heard.iter().take(3).cloned().collect();
    away_from.extend(core.services.library.tracks(&last).await?);
    let artists: HashSet<String> = away_from.iter().map(artist_key).collect();
    let genres: HashSet<String> = away_from
        .iter()
        .flat_map(|t| t.genres.iter().map(|g| g.to_lowercase()))
        .collect();
    let coming: HashSet<&st::SereneId> = now.coming.iter().collect();
    let mut picks = liked_most(&pool, &mut taste, |s| {
        !now.used.contains(&s.track.id) && !artists.contains(&artist_key(&s.track))
    });
    for p in &mut picks {
        // Songs that were coming anyway are not a new direction.
        if coming.contains(&p.track.id) {
            p.score -= 3.0;
        }
        if p.track
            .genres
            .iter()
            .any(|g| genres.contains(&g.to_lowercase()))
        {
            p.score -= 3.0;
        }
    }
    let picks = arrange(picks, COMING, Some(&artist_key(&now.track)));
    put(
        core,
        now,
        picks,
        "There is nothing different in your songs.",
    )
    .await
}

pub(crate) async fn less_like(core: &Core, track_id: &str) -> Result<()> {
    let id = st::SereneId::from(track_id);
    let Some(t) = core.services.catalog.track(&id).await? else {
        bail!("not found: song {track_id}");
    };
    serene_mixes::less::add_less(core.services.library.as_ref(), &t, st::now_ms()).await?;
    core.sync_soon();
    Ok(())
}

// ===========================================================================
// Two quick skips
// ===========================================================================

/// The person pressed next. Counts skips within 20 s of the start in the Play
/// button's set; the second in a row changes direction. Only counts here: the
/// change runs in its own task, so the skip never waits for it.
pub(crate) fn on_skip(core: &Arc<Core>, started_at: Option<i64>, position_ms: u64) {
    let from_play_button = core
        .services
        .queue
        .state()
        .context
        .and_then(|c| c.context_id)
        .is_some_and(|c| c.starts_with(PLAY_BUTTON));
    let quick = from_play_button
        && started_at.is_some_and(|at| st::now_ms() - at < QUICK_MS)
        && position_ms < QUICK_MS as u64;
    {
        let mut m = core.moments.lock();
        m.quick_skips = if quick { m.quick_skips + 1 } else { 0 };
        if m.quick_skips < 2 {
            return;
        }
        m.quick_skips = 0;
    }
    let core = core.clone();
    state::runtime().spawn(async move {
        match steer(&core, SteerKind::SomethingElse).await {
            Ok(_) => tracing::info!("two quick skips: changed direction"),
            Err(e) => tracing::info!("two quick skips, but nothing else to play: {e}"),
        }
    });
}

/// A song was heard to its end, or something else was started.
pub(crate) fn forget_skips(core: &Core) {
    core.moments.lock().quick_skips = 0;
}
