use crate::*;

/// The play queue (crate `queue`, build step A7). Pure in-memory logic, no
/// I/O, so methods are synchronous; implementations use interior mutability
/// (`&self`). The api layer saves [`QueueEngine::state`] through
/// [`LibraryStore::save_playback_state`] after changes, and restores it at start.
///
/// Rules:
/// - Shuffle never repeats a song until every song in the context has played;
///   turning it on keeps the current song first; turning it off restores
///   `original_order` and keeps the current song.
/// - User-added items ("play next", "add to queue") play before the rest of
///   the context and keep their order when shuffling.
/// - `RepeatMode::One` makes [`QueueEngine::next`] (automatic advance) return
///   the same song; [`QueueEngine::skip_next`] (user skip) still moves on.
/// - `RepeatMode::All` wraps around; `Off` returns `None` at the end.
/// - History holds the last 100 played track ids.
pub trait QueueEngine: Send + Sync {
    fn state(&self) -> QueueState;
    /// Replace the queue with `track_ids` from `context`, starting at `start_index`
    /// (if `shuffle`, the start song plays first and the rest are shuffled).
    fn set_queue(
        &self,
        track_ids: Vec<SereneId>,
        start_index: usize,
        context: Option<PlayContext>,
        shuffle: bool,
    ) -> QueueState;
    /// Restore a saved state (app start / another device's state).
    fn restore(&self, state: QueueState);
    fn current(&self) -> Option<QueueItem>;
    /// Automatic advance at the end of a song (honours repeat one).
    fn next(&self) -> Option<QueueItem>;
    /// User pressed next.
    fn skip_next(&self) -> Option<QueueItem>;
    /// User pressed previous: if `position_ms` > 3000, restart the current
    /// song (returns it); otherwise go to the previous one.
    fn previous(&self, position_ms: u64) -> Option<QueueItem>;
    /// Jump to an index in `items`.
    fn skip_to(&self, index: usize) -> Option<QueueItem>;
    /// The song after the current one, without moving (for preloading).
    fn peek_next(&self) -> Option<QueueItem>;
    /// Insert right after the current song (and after earlier "play next" items).
    fn play_next(&self, track_ids: Vec<SereneId>);
    /// Append after the last user-added item, before the rest of the context.
    fn add_to_queue(&self, track_ids: Vec<SereneId>);
    /// Append smart-radio songs at the very end.
    fn append_radio(&self, track_ids: Vec<SereneId>);
    fn remove(&self, uid: &str);
    /// Move the item with `uid` to `to_index` in `items`.
    fn move_item(&self, uid: &str, to_index: usize);
    /// Remove everything after the current song.
    fn clear_upcoming(&self);
    fn set_shuffle(&self, on: bool);
    fn set_repeat(&self, mode: RepeatMode);
    /// Remember the position in the current song (for resume).
    fn set_position(&self, position_ms: u64);
    /// Upcoming items after the current one, up to `limit`.
    fn upcoming(&self, limit: usize) -> Vec<QueueItem>;
    /// Track ids played, most recent first, up to `limit`.
    fn history(&self, limit: usize) -> Vec<SereneId>;
}
