//! Serene core: `matcher` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.

mod cooldown;
mod import;
mod normalise;
mod resolve;
mod score;
mod uploads;
mod wrong;

pub use import::importer_accepts;
pub use resolve::file_url;
pub use score::{MIN_AUTO_SCORE, UNCERTAIN_BELOW, score};
pub use wrong::{set_wrong_uploads, wrong_uploads};

use async_trait::async_trait;
use serene_types::traits::{Catalog, DeviceStore, LibraryStore, Matcher, SourceManager};
use serene_types::*;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

type Clock = Arc<dyn Fn() -> UnixMs + Send + Sync>;

/// Song to best stream, and playlist import. See the README.
pub struct StreamMatcher {
    pub(crate) library: Arc<dyn LibraryStore>,
    pub(crate) device: Arc<dyn DeviceStore>,
    pub(crate) sources: Arc<dyn SourceManager>,
    pub(crate) catalog: Arc<dyn Catalog>,
    pub(crate) clock: Clock,
    /// Last source that played each song: (plugin, source_ref, when).
    pub(crate) last_good: Mutex<HashMap<SereneId, (String, String, UnixMs)>>,
    /// The source order the last-good memory was made under; a different
    /// order (the user dragged sources) clears it so the new order is used.
    pub(crate) last_order: Mutex<Vec<String>>,
    /// Sources whose stream calls just failed hard, left alone for a while.
    pub(crate) cooldowns: cooldown::Cooldowns,
}

impl StreamMatcher {
    /// A matcher. `device` is the same store object as `library` in the real
    /// app (`SqliteStore` implements both); downloads and local files are
    /// read through it, never through `Downloads`/`LocalFiles`.
    pub fn new(
        library: Arc<dyn LibraryStore>,
        device: Arc<dyn DeviceStore>,
        sources: Arc<dyn SourceManager>,
        catalog: Arc<dyn Catalog>,
    ) -> Self {
        Self::with_clock(library, device, sources, catalog, Arc::new(now_ms))
    }

    /// Like [`StreamMatcher::new`] with your own clock (unix ms), for tests.
    pub fn with_clock(
        library: Arc<dyn LibraryStore>,
        device: Arc<dyn DeviceStore>,
        sources: Arc<dyn SourceManager>,
        catalog: Arc<dyn Catalog>,
        clock: Clock,
    ) -> Self {
        StreamMatcher {
            library,
            device,
            sources,
            catalog,
            clock,
            last_good: Mutex::new(HashMap::new()),
            last_order: Mutex::new(Vec::new()),
            cooldowns: Default::default(),
        }
    }
}

#[async_trait]
impl Matcher for StreamMatcher {
    async fn candidates(&self, track: &Track) -> Result<Vec<StreamCandidate>> {
        self.do_candidates(track).await
    }

    async fn resolve(&self, track: &Track, quality: StreamQuality) -> Result<ResolvedStream> {
        self.do_resolve(track, quality, &[]).await
    }

    async fn resolve_excluding(
        &self,
        track: &Track,
        quality: StreamQuality,
        exclude: &[(String, String)],
    ) -> Result<ResolvedStream> {
        self.do_resolve(track, quality, exclude).await
    }

    async fn refresh_if_expiring(
        &self,
        stream: &ResolvedStream,
        margin_ms: i64,
    ) -> Result<ResolvedStream> {
        if stream.origin != StreamOrigin::Remote
            || !stream.expires_within((self.clock)(), margin_ms)
        {
            return Ok(stream.clone());
        }
        let track = self
            .catalog
            .track(&stream.track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("song {}", stream.track_id)))?;
        // Same source first: a fresh link for the same song.
        if let resolve::Try::Got(s) = self
            .try_source(
                &track,
                &stream.plugin_id,
                &stream.source_ref,
                stream.quality,
            )
            .await
        {
            return Ok(s);
        }
        self.forget(&track.id);
        self.do_resolve(&track, stream.quality, &[]).await
    }

    async fn pick(&self, candidate: &StreamCandidate) -> Result<()> {
        self.library
            .set_stream_pick(
                &candidate.track_id,
                &candidate.plugin_id,
                &candidate.source_ref,
                Some(&candidate.label),
            )
            .await?;
        self.forget(&candidate.track_id);
        Ok(())
    }

    async fn clear_pick(&self, track_id: &SereneId) -> Result<()> {
        self.library.clear_stream_pick(track_id).await?;
        self.forget(track_id);
        Ok(())
    }

    fn score(&self, track: &Track, candidate: &ProviderTrack) -> f32 {
        score::score(track, candidate)
    }

    async fn match_imported(&self, item: &ImportedTrack) -> Result<Option<(Track, f32)>> {
        self.do_match_imported(item).await
    }

    async fn match_for_import(
        &self,
        item: &ImportedTrack,
        slow_left: &std::sync::atomic::AtomicU32,
    ) -> Result<Option<(Track, f32)>> {
        self.do_match_for_import(item, slow_left).await
    }

    async fn import_sources(&self) -> Result<Vec<PluginId>> {
        self.do_import_sources().await
    }

    async fn match_imported_on(
        &self,
        item: &ImportedTrack,
        plugin: &PluginId,
    ) -> Result<Option<(Track, f32)>> {
        self.do_match_imported_on(item, plugin).await
    }

    async fn import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(ImportProgress) + Send + Sync>>,
    ) -> Result<ImportReport> {
        self.do_import_playlist(url, progress).await
    }
}
