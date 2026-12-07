use crate::*;
use async_trait::async_trait;

/// Lyrics (crate `lyrics`, build step A9). Asks plugins that provide
/// `getLyrics` (LRCLIB first, then others in provider priority) through
/// [`SourceManager`], prefers synced over plain, and caches the result per
/// track (via plugin cache or provider data).
#[async_trait]
pub trait LyricsProvider: Send + Sync {
    /// Lyrics for a song, or None if no provider has them.
    async fn lyrics(&self, track: &Track) -> Result<Option<crate::lyrics::Lyrics>>;
    /// Parse LRC text: `[mm:ss.xx]`, `[mm:ss]`, `[mm:ss.xxx]`, several tags per
    /// line, `[offset:+/-ms]`; metadata tags (`[ar:]`, `[ti:]`...) skipped;
    /// sorted by time. Pure.
    fn parse_lrc(&self, text: &str) -> Vec<LrcLine>;
    /// Index of the line showing at `position_ms` (last line with
    /// `start_ms <= position_ms`), or None before the first line. Pure.
    fn line_at(&self, lines: &[LrcLine], position_ms: u64) -> Option<usize>;
}
