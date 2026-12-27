//! Listening stats. Used by the Stats screen and the yearly recap.
//! Private-session listens are never counted.

use crate::changes_api::{LibraryChange, LibraryChangeKind};
use crate::models::{
    DurationText, Heatmap, ListeningTotals, StatsPeriod, StatsSummary, Streaks, TopAlbum,
    TopArtist, TopGenre, TopTrack, YearRecap,
};
use crate::{convert, state};
use serene_types as st;
use std::collections::{HashMap, HashSet};

fn to_period(p: StatsPeriod) -> anyhow::Result<st::StatsPeriod> {
    p.try_into()
}

fn lim(limit: u32) -> u32 {
    if limit == 0 { 10 } else { limit }
}

/// Everything the Stats screen shows for one period in one call (tops
/// limited to 10). Used by: Stats screen.
pub async fn stats_summary(period: StatsPeriod) -> anyhow::Result<StatsSummary> {
    Ok(state::services()?
        .stats
        .summary(to_period(period)?)
        .await?
        .into())
}

/// Total listening time and plays, with the per-device split. Used by: Stats screen header.
pub async fn listening_totals(period: StatsPeriod) -> anyhow::Result<ListeningTotals> {
    Ok(state::services()?
        .stats
        .totals(to_period(period)?)
        .await?
        .into())
}

/// When the earliest counted play started (ms), imported plays included;
/// None with no plays. Used by: profile "Listening since".
pub async fn first_play_at() -> anyhow::Result<Option<i64>> {
    Ok(state::services()?.library.first_play_at().await?)
}

/// Most played songs (`limit` 0 = 10). Used by: Stats "Top songs" (see all).
pub async fn top_tracks(period: StatsPeriod, limit: u32) -> anyhow::Result<Vec<TopTrack>> {
    Ok(convert::vec(
        state::services()?
            .stats
            .top_tracks(to_period(period)?, lim(limit))
            .await?,
    ))
}

/// All-time plays of one song, for [`play_counts`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlayCount {
    pub id: String,
    pub plays: u32,
}

/// Every song's and artist's all-time plays, counted in one go and kept until
/// the history or the library changes: an artist page asks for both, and each
/// used to go through the whole history again.
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct CountedPlays {
    songs: HashMap<String, u32>,
    artists: HashMap<String, u32>,
    /// What changed since the count.
    changes: tokio::sync::broadcast::Receiver<LibraryChange>,
    at: std::time::Instant,
}

/// Joining two songs into one is not always told, so a count is not kept longer.
const COUNT_KEPT: std::time::Duration = std::time::Duration::from_secs(10 * 60);

impl CountedPlays {
    fn still_right(&mut self) -> bool {
        use tokio::sync::broadcast::error::TryRecvError;
        loop {
            match self.changes.try_recv() {
                Ok(c) => match c.kind {
                    LibraryChangeKind::Plays
                    | LibraryChangeKind::Library
                    | LibraryChangeKind::Synced => return false,
                    LibraryChangeKind::Mixes
                    | LibraryChangeKind::Profile
                    | LibraryChangeKind::Likes => {}
                },
                Err(TryRecvError::Empty) => return self.at.elapsed() < COUNT_KEPT,
                Err(_) => return false,
            }
        }
    }

    async fn count(core: &state::Core) -> anyhow::Result<Self> {
        // First, so a play saved while counting is not missed.
        let changes = core.changes.subscribe();
        let s = &core.services;
        let all = s
            .stats
            .top_tracks(st::StatsPeriod::AllTime, u32::MAX)
            .await?;
        let mut kept: HashMap<st::SereneId, Option<String>> = HashMap::new();
        let mut songs = HashMap::with_capacity(all.len());
        let mut artists: HashMap<String, u32> = HashMap::new();
        for t in all {
            // Two credits that merged into one artist count once.
            let mut credited = HashSet::new();
            for c in t.item.artists.iter().filter(|c| !c.featured) {
                if !kept.contains_key(&c.artist_id) {
                    let a = s.library.artist(&c.artist_id).await?;
                    kept.insert(c.artist_id.clone(), a.map(|a| a.id.0));
                }
                credited.extend(kept[&c.artist_id].clone());
            }
            for id in credited {
                *artists.entry(id).or_default() += t.plays;
            }
            songs.insert(t.item.id.0, t.plays);
        }
        Ok(CountedPlays {
            songs,
            artists,
            changes,
            at: std::time::Instant::now(),
        })
    }
}

/// `read` on the count of now.
async fn counted<T>(read: impl FnOnce(&CountedPlays) -> T) -> anyhow::Result<T> {
    let core = state::core()?;
    // Held while counting: the second to ask waits for the same count.
    let mut kept = core.counted_plays.lock().await;
    if !kept.as_mut().is_some_and(CountedPlays::still_right) {
        *kept = None;
    }
    if kept.is_none() {
        *kept = Some(CountedPlays::count(&core).await?);
    }
    Ok(read(kept.as_ref().expect("just counted")))
}

/// All-time plays of each of these songs; one never played is left out.
/// Used by: Artist screen "Popular".
pub async fn play_counts(track_ids: Vec<String>) -> anyhow::Result<Vec<PlayCount>> {
    let want: HashSet<String> = track_ids.into_iter().collect();
    counted(|c| {
        let mut out: Vec<PlayCount> = want
            .into_iter()
            .filter_map(|id| c.songs.get(&id).map(|&plays| PlayCount { id, plays }))
            .collect();
        out.sort_by(|a, b| b.plays.cmp(&a.plays).then(a.id.cmp(&b.id)));
        out
    })
    .await
}

/// All-time plays of songs by this artist. Used by: Artist screen.
pub async fn artist_play_count(artist_id: String) -> anyhow::Result<u32> {
    counted(|c| c.artists.get(&artist_id).copied().unwrap_or(0)).await
}

/// Most played artists (`limit` 0 = 10). Used by: Stats "Top artists" (see all).
pub async fn top_artists(period: StatsPeriod, limit: u32) -> anyhow::Result<Vec<TopArtist>> {
    Ok(convert::vec(
        state::services()?
            .stats
            .top_artists(to_period(period)?, lim(limit))
            .await?,
    ))
}

/// Most played albums (`limit` 0 = 10). Used by: Stats "Top albums" (see all).
pub async fn top_albums(period: StatsPeriod, limit: u32) -> anyhow::Result<Vec<TopAlbum>> {
    Ok(convert::vec(
        state::services()?
            .stats
            .top_albums(to_period(period)?, lim(limit))
            .await?,
    ))
}

/// Most played genres (`limit` 0 = 10). Used by: Stats "Top genres".
pub async fn top_genres(period: StatsPeriod, limit: u32) -> anyhow::Result<Vec<TopGenre>> {
    Ok(convert::vec(
        state::services()?
            .stats
            .top_genres(to_period(period)?, lim(limit))
            .await?,
    ))
}

/// Current and longest listening streaks. Used by: Stats screen.
pub async fn listening_streaks() -> anyhow::Result<Streaks> {
    Ok(state::services()?.stats.streaks().await?.into())
}

/// When you listen: minutes per weekday and hour. Used by: Stats heatmap.
pub async fn listening_heatmap(period: StatsPeriod) -> anyhow::Result<Heatmap> {
    Ok(state::services()?
        .stats
        .heatmap(to_period(period)?)
        .await?
        .into())
}

/// The yearly recap. Used by: Recap screen.
pub async fn year_recap(year: i32) -> anyhow::Result<YearRecap> {
    Ok(state::services()?.stats.recap(year).await?.into())
}

/// Listening time as text: "45 min", "3 h 20 min", "2 d 4 h", "18 d 6 h".
/// Used by: anywhere a duration total is shown.
pub async fn format_listening_time(ms: i64) -> anyhow::Result<DurationText> {
    Ok(state::services()?
        .stats
        .format_duration(convert::u(ms))
        .into())
}
