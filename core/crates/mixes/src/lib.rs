//! Serene core: `mixes` module (build step A8).
//!
//! Made-for-you mixes (daily, Top Songs, On Repeat, Release Radar) and smart
//! radio. See README.md. The trait this crate implements lives in
//! `serene_types::traits::Mixes`.

mod common;
mod daily;
mod genre;
mod history;
pub mod less;
mod lists;
mod radio;
pub mod snooze;

pub use genre::{
    Mood, PoolTrack, energy_from_tags, genre_mix, genre_mix_from, library_pool, mood_mix,
    mood_mix_from,
};

use async_trait::async_trait;
use common::{is_empty, order_key};
use serene_types::traits::{Catalog, LibraryStore, Mixes};
use serene_types::{Mix, RadioSeed, Result, SereneId, Track, UnixMs, now_ms};
use std::sync::Arc;

/// Builds and caches the mixes; see the crate README.
#[derive(Clone)]
pub struct MixService {
    pub(crate) library: Arc<dyn LibraryStore>,
    pub(crate) catalog: Arc<dyn Catalog>,
    pub(crate) clock: Arc<dyn Fn() -> UnixMs + Send + Sync>,
    /// Set by with_shared_history.
    pub(crate) shared: Option<Arc<history::SharedHistory>>,
}

impl MixService {
    /// Mixes over `library` (history, likes, follows, cache) and `catalog`
    /// (related songs, similar artists, new releases).
    pub fn new(library: Arc<dyn LibraryStore>, catalog: Arc<dyn Catalog>) -> Self {
        MixService {
            library,
            catalog,
            clock: Arc::new(now_ms),
            shared: None,
        }
    }

    /// Use `clock` for every "now" / "today" (tests; default is the system clock).
    pub fn with_clock(mut self, clock: Arc<dyn Fn() -> UnixMs + Send + Sync>) -> Self {
        self.clock = clock;
        self
    }

    /// Let Top Songs hand the full history it just loaded to the daily mixes
    /// (used once, for at most a few seconds), so one rebuild loads it once.
    /// Off by default; the app turns it on because it rebuilds both in a row.
    pub fn with_shared_history(mut self) -> Self {
        self.shared = Some(Arc::new(history::SharedHistory::default()));
        self
    }

    pub(crate) fn now(&self) -> UnixMs {
        (self.clock)()
    }
}

#[async_trait]
impl Mixes for MixService {
    async fn daily_mixes(&self, force: bool) -> Result<Vec<Mix>> {
        self.daily_impl(force).await
    }

    async fn top_songs(&self, year: i32) -> Result<Mix> {
        self.top_songs_impl(year).await
    }

    async fn on_repeat(&self) -> Result<Mix> {
        self.on_repeat_impl().await
    }

    async fn release_radar(&self) -> Result<Mix> {
        self.release_radar_impl().await
    }

    async fn all(&self) -> Result<Vec<Mix>> {
        let snoozed = self.snoozed_now().await;
        // Hidden since the mix was made.
        let hidden = self.hidden_set().await?;
        let mut v: Vec<Mix> = self
            .library
            .mixes()
            .await?
            .into_iter()
            .map(|mut m| {
                m.tracks
                    .retain(|t| !snoozed.contains(&t.id) && !hidden.is_hidden(t));
                m
            })
            .filter(|m| !is_empty(m))
            .collect();
        v.sort_by_key(|m| order_key(&m.id));
        Ok(v)
    }

    async fn refresh_all(&self) -> Result<Vec<Mix>> {
        use chrono::Datelike;
        if let Err(e) = self.daily_impl(true).await {
            tracing::warn!("mixes: daily mixes failed: {e}");
        }
        if let Err(e) = self.on_repeat_impl().await {
            tracing::warn!("mixes: on repeat failed: {e}");
        }
        if let Err(e) = self.release_radar_impl().await {
            tracing::warn!("mixes: release radar failed: {e}");
        }
        let tz = self.tz_offset().await.unwrap_or(0);
        let year = common::local_date(self.now(), tz).year();
        if let Err(e) = self.top_songs_impl(year).await {
            tracing::warn!("mixes: top songs failed: {e}");
        }
        self.all().await
    }

    async fn radio(
        &self,
        seed: &RadioSeed,
        exclude: &[SereneId],
        limit: u32,
    ) -> Result<Vec<Track>> {
        self.radio_impl(seed, exclude, limit).await
    }
}
