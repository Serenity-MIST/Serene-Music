//! Serene core: `stats` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.
//!
//! [`StatsService`] computes listening stats on the fly from
//! [`LibraryStore::play_events`] (never including private plays).

mod aggregate;
mod format;
mod period;
mod tops;

pub use format::format_duration;

use async_trait::async_trait;
use serene_types::traits::{LibraryStore, Stats};
use serene_types::{
    Album, Artist, DurationText, Genre, Heatmap, ListeningTotals, PlayEvent, Result, StatsPeriod,
    StatsSummary, Streaks, TopEntry, Track, UnixMs, YearRecap, now_ms,
};
use std::sync::Arc;
use tops::Resolver;

type Clock = Arc<dyn Fn() -> UnixMs + Send + Sync>;

/// Listening stats over a [`LibraryStore`].
pub struct StatsService {
    library: Arc<dyn LibraryStore>,
    clock: Clock,
}

impl StatsService {
    /// Stats over `library`, using the system clock.
    pub fn new(library: Arc<dyn LibraryStore>) -> Self {
        StatsService {
            library,
            clock: Arc::new(now_ms),
        }
    }

    /// Replace the clock used for Today / This week / ... and the current
    /// streak (for tests).
    pub fn with_clock(mut self, clock: Arc<dyn Fn() -> UnixMs + Send + Sync>) -> Self {
        self.clock = clock;
        self
    }

    fn now(&self) -> UnixMs {
        (self.clock)()
    }

    /// Non-private events that counted as a play (not skipped, by the "when a
    /// play counts" rule applied when the play was saved) in `period`, oldest
    /// first (ties by id).
    async fn events(&self, period: StatsPeriod, now: UnixMs) -> Result<Vec<PlayEvent>> {
        let Some(range) = period::query_range(period, now) else {
            tracing::debug!(?period, "stats period has no valid window");
            return Ok(Vec::new());
        };
        let mut ev: Vec<PlayEvent> = self
            .library
            .play_events(range, false)
            .await?
            .into_iter()
            .filter(|e| !e.private && !e.skipped && period::matches(period, e, now))
            .collect();
        ev.sort_by(|a, b| a.started_at.cmp(&b.started_at).then(a.id.cmp(&b.id)));
        Ok(ev)
    }

    async fn all_events(&self) -> Result<Vec<PlayEvent>> {
        self.events(StatsPeriod::AllTime, self.now()).await
    }

    async fn totals_of(&self, ev: &[PlayEvent]) -> Result<ListeningTotals> {
        Ok(aggregate::totals(ev, &self.library.devices().await?))
    }
}

#[async_trait]
impl Stats for StatsService {
    async fn totals(&self, period: StatsPeriod) -> Result<ListeningTotals> {
        let ev = self.events(period, self.now()).await?;
        self.totals_of(&ev).await
    }

    async fn top_tracks(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Track>>> {
        let ev = self.events(period, self.now()).await?;
        let mut r = Resolver::new(self.library.as_ref());
        r.load_tracks(&ev).await?;
        Ok(r.top_tracks(&ev, limit))
    }

    async fn top_artists(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Artist>>> {
        let ev = self.events(period, self.now()).await?;
        let mut r = Resolver::new(self.library.as_ref());
        r.load_tracks(&ev).await?;
        r.top_artists(&ev, limit).await
    }

    async fn top_albums(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Album>>> {
        let ev = self.events(period, self.now()).await?;
        let mut r = Resolver::new(self.library.as_ref());
        r.load_tracks(&ev).await?;
        r.top_albums(&ev, limit).await
    }

    async fn top_genres(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Genre>>> {
        let ev = self.events(period, self.now()).await?;
        let mut r = Resolver::new(self.library.as_ref());
        r.load_tracks(&ev).await?;
        Ok(r.top_genres(&ev, limit))
    }

    async fn streaks(&self) -> Result<Streaks> {
        let ev = self.all_events().await?;
        Ok(aggregate::streaks(&ev, self.now()))
    }

    async fn heatmap(&self, period: StatsPeriod) -> Result<Heatmap> {
        let ev = self.events(period, self.now()).await?;
        Ok(aggregate::heatmap(&ev))
    }

    async fn summary(&self, period: StatsPeriod) -> Result<StatsSummary> {
        let now = self.now();
        let ev = self.events(period, now).await?;
        let mut r = Resolver::new(self.library.as_ref());
        r.load_tracks(&ev).await?;
        let all = self.events(StatsPeriod::AllTime, now).await?;
        Ok(StatsSummary {
            period,
            totals: self.totals_of(&ev).await?,
            top_tracks: r.top_tracks(&ev, 10),
            top_artists: r.top_artists(&ev, 10).await?,
            top_albums: r.top_albums(&ev, 10).await?,
            top_genres: r.top_genres(&ev, 10),
            streaks: aggregate::streaks(&all, now),
            heatmap: aggregate::heatmap(&ev),
        })
    }

    async fn recap(&self, year: i32) -> Result<YearRecap> {
        let now = self.now();
        // One load of all history; the year is cut from it by local date.
        let all = self.events(StatsPeriod::AllTime, now).await?;
        let ev: Vec<PlayEvent> = all
            .iter()
            .filter(|e| period::matches(StatsPeriod::Year { year }, e, now))
            .cloned()
            .collect();
        let mut r = Resolver::new(self.library.as_ref());
        r.load_tracks(&all).await?;
        let secs = aggregate::month_seconds(&ev);
        Ok(YearRecap {
            year,
            totals: self.totals_of(&ev).await?,
            top_tracks: r.top_tracks(&ev, 10),
            top_artists: r.top_artists(&ev, 10).await?,
            top_albums: r.top_albums(&ev, 10).await?,
            top_genres: r.top_genres(&ev, 10),
            new_artists_discovered: r.new_artists_in(&all, year).await?,
            longest_streak_days: aggregate::longest_run(&aggregate::play_days(&ev)).0,
            top_month: aggregate::top_month(&secs),
            minutes_per_month: aggregate::minutes_per_month(&secs),
        })
    }

    fn format_duration(&self, ms: u64) -> DurationText {
        format::format_duration(ms)
    }
}
