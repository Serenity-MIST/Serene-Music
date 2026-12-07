use crate::*;
use async_trait::async_trait;

/// Listening stats (crate `stats`, build step A8). Reads play events through
/// [`LibraryStore::play_events`] with `include_private = false`; never counts
/// private plays. Calendar periods use the event's `tz_offset_min`.
#[async_trait]
pub trait Stats: Send + Sync {
    /// Total time and per-device split.
    async fn totals(&self, period: StatsPeriod) -> Result<ListeningTotals>;
    async fn top_tracks(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Track>>>;
    async fn top_artists(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Artist>>>;
    async fn top_albums(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Album>>>;
    async fn top_genres(&self, period: StatsPeriod, limit: u32) -> Result<Vec<TopEntry<Genre>>>;
    async fn streaks(&self) -> Result<Streaks>;
    async fn heatmap(&self, period: StatsPeriod) -> Result<Heatmap>;
    /// Everything for the stats screen in one call (tops limited to 10).
    async fn summary(&self, period: StatsPeriod) -> Result<StatsSummary>;
    async fn recap(&self, year: i32) -> Result<YearRecap>;
    /// Auto-scaled text: under 1 h "45 min"; under 1 d "3 h 20 min"; under
    /// 10 d "2 d 4 h"; otherwise "18 d 6 h". Pure.
    fn format_duration(&self, ms: u64) -> DurationText;
}

/// Made-for-you mixes and smart radio (crate `mixes`, build step A8). Built on
/// the device from play history ([`LibraryStore::play_events`], non-private),
/// likes, follows, and [`Catalog`] related/similar/new releases. Results are
/// cached with [`LibraryStore::save_mixes`]. Hidden songs/artists never appear.
#[async_trait]
pub trait Mixes: Send + Sync {
    /// Up to 6 daily mixes grouped by the styles you listen to, ~50 songs each.
    /// Rebuilt at most once per local day unless `force`.
    async fn daily_mixes(&self, force: bool) -> Result<Vec<Mix>>;
    /// Your Top Songs for a year (most played).
    async fn top_songs(&self, year: i32) -> Result<Mix>;
    /// Songs played most in the last 30 days.
    async fn on_repeat(&self) -> Result<Mix>;
    /// New releases from followed artists in the last 14 days.
    async fn release_radar(&self) -> Result<Mix>;
    /// Every cached mix (no rebuilding); for Home.
    async fn all(&self) -> Result<Vec<Mix>>;
    /// Rebuild everything now.
    async fn refresh_all(&self) -> Result<Vec<Mix>>;
    /// Smart radio: `limit` songs from the seed, using sources' related lists
    /// and your history, excluding `exclude` (already queued).
    async fn radio(&self, seed: &RadioSeed, exclude: &[SereneId], limit: u32)
    -> Result<Vec<Track>>;
}
