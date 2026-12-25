//! Listening stats. Used by the Stats screen and the yearly recap.
//! Private-session listens are never counted.

use crate::models::{
    DurationText, Heatmap, ListeningTotals, StatsPeriod, StatsSummary, Streaks, TopAlbum,
    TopArtist, TopGenre, TopTrack, YearRecap,
};
use crate::{convert, state};
use serene_types as st;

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

/// All-time plays of each of these songs; one never played is left out.
/// Used by: Artist screen "Popular".
pub async fn play_counts(track_ids: Vec<String>) -> anyhow::Result<Vec<PlayCount>> {
    let want: std::collections::HashSet<String> = track_ids.into_iter().collect();
    let all = state::services()?
        .stats
        .top_tracks(st::StatsPeriod::AllTime, u32::MAX)
        .await?;
    Ok(all
        .into_iter()
        .filter(|t| want.contains(t.item.id.as_str()))
        .map(|t| PlayCount {
            id: t.item.id.0,
            plays: t.plays,
        })
        .collect())
}

/// All-time plays of songs by this artist. Used by: Artist screen.
pub async fn artist_play_count(artist_id: String) -> anyhow::Result<u32> {
    let all = state::services()?
        .stats
        .top_artists(st::StatsPeriod::AllTime, u32::MAX)
        .await?;
    Ok(all
        .into_iter()
        .find(|a| a.item.id.as_str() == artist_id)
        .map_or(0, |a| a.plays))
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
