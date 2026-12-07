//! [`FakeQueueEngine`]: a complete in-memory play queue following every rule
//! on [`QueueEngine`]. Good enough to drive a real player test screen.

use super::util::{SplitMix64, fnv1a};
use crate::traits::QueueEngine;
use crate::*;
use std::collections::HashSet;
use std::sync::Mutex;

/// Most track ids kept in `history`.
pub const HISTORY_CAP: usize = 100;
/// `previous` restarts the song when the position is past this (ms).
pub const RESTART_THRESHOLD_MS: u64 = 3000;

struct QState {
    q: QueueState,
    /// uids added with "play next" (not saved: a restored queue treats every
    /// user item alike).
    play_next: HashSet<String>,
    seeds: u64,
}

impl QState {
    fn touch(&mut self) {
        self.q.updated_at = now_ms();
    }

    fn uid_at(&self, i: usize) -> Option<String> {
        self.q.items.get(i).map(|x| x.uid.clone())
    }

    fn current_uid(&self) -> Option<String> {
        self.uid_at(self.q.index)
    }

    fn push_history(&mut self) {
        if let Some(c) = self.q.current() {
            let id = c.track_id.clone();
            self.q.history.push(id);
            let n = self.q.history.len();
            if n > HISTORY_CAP {
                self.q.history.drain(..n - HISTORY_CAP);
            }
        }
    }

    fn new_seed(&mut self) -> u64 {
        self.seeds = self.seeds.wrapping_add(1);
        fnv1a(format!("{}:{}", now_ms(), self.seeds).as_bytes())
    }

    fn current(&self) -> Option<QueueItem> {
        self.q.current().cloned()
    }

    /// Move to the next item; wraps unless repeat is off.
    fn advance(&mut self) -> Option<QueueItem> {
        if self.q.items.is_empty() {
            return None;
        }
        self.push_history();
        self.q.position_ms = 0;
        self.touch();
        if self.q.index + 1 < self.q.items.len() {
            self.q.index += 1;
            self.current()
        } else if self.q.repeat != RepeatMode::Off {
            self.q.index = 0;
            self.current()
        } else {
            None
        }
    }

    fn insert_items(&mut self, at: usize, ids: Vec<SereneId>, origin: QueueOrigin) -> Vec<String> {
        let was_empty = self.q.items.is_empty();
        let at = at.min(self.q.items.len());
        let new: Vec<QueueItem> = ids.into_iter().map(|t| item(t, origin)).collect();
        let uids = new.iter().map(|x| x.uid.clone()).collect();
        self.q.items.splice(at..at, new);
        if was_empty {
            self.q.index = 0;
        }
        self.touch();
        uids
    }
}

fn item(track_id: SereneId, origin: QueueOrigin) -> QueueItem {
    QueueItem {
        uid: SereneId::new().0,
        track_id,
        origin,
    }
}

/// In-memory [`QueueEngine`].
///
/// - Shuffle is a seeded permutation (SplitMix64, seed kept in
///   `shuffle_seed`), so no song repeats before every song has played.
///   Turning it on puts the current song first and the upcoming user-added
///   songs right after it, then shuffles the rest of the context (played
///   songs included). Turning it off restores `original_order` around the
///   current song.
/// - `next` with `RepeatMode::One` returns the same song; `skip_next` moves on
///   (and wraps at the end unless repeat is off).
/// - At the end with repeat off, `next`/`skip_next` return `None` and the last
///   song stays current.
/// - Every song left (by `next`, `skip_next`, `skip_to`) is added to history.
pub struct FakeQueueEngine {
    st: Mutex<QState>,
}

impl Default for FakeQueueEngine {
    fn default() -> Self {
        Self::new()
    }
}

impl FakeQueueEngine {
    /// An empty queue.
    pub fn new() -> Self {
        FakeQueueEngine {
            st: Mutex::new(QState {
                q: QueueState::default(),
                play_next: HashSet::new(),
                seeds: 0,
            }),
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, QState> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }
}

impl QueueEngine for FakeQueueEngine {
    fn state(&self) -> QueueState {
        self.lock().q.clone()
    }

    fn set_queue(
        &self,
        track_ids: Vec<SereneId>,
        start_index: usize,
        context: Option<PlayContext>,
        shuffle: bool,
    ) -> QueueState {
        let mut st = self.lock();
        let mut items: Vec<QueueItem> = track_ids
            .into_iter()
            .map(|t| item(t, QueueOrigin::Context))
            .collect();
        let start = start_index.min(items.len().saturating_sub(1));
        st.play_next.clear();
        st.q.context = context;
        st.q.position_ms = 0;
        if shuffle && !items.is_empty() {
            let seed = st.new_seed();
            st.q.original_order = items.iter().map(|x| x.uid.clone()).collect();
            let first = items.remove(start);
            SplitMix64(seed).shuffle(&mut items);
            items.insert(0, first);
            st.q.items = items;
            st.q.index = 0;
            st.q.shuffle = true;
            st.q.shuffle_seed = Some(seed);
        } else {
            st.q.items = items;
            st.q.index = start;
            st.q.original_order.clear();
            st.q.shuffle = shuffle;
            st.q.shuffle_seed = None;
        }
        st.touch();
        st.q.clone()
    }

    fn restore(&self, state: QueueState) {
        let mut st = self.lock();
        st.q = state;
        st.play_next.clear();
    }

    fn current(&self) -> Option<QueueItem> {
        self.lock().current()
    }

    fn next(&self) -> Option<QueueItem> {
        let mut st = self.lock();
        if st.q.repeat == RepeatMode::One && !st.q.items.is_empty() {
            st.push_history();
            st.q.position_ms = 0;
            st.touch();
            return st.current();
        }
        st.advance()
    }

    fn skip_next(&self) -> Option<QueueItem> {
        self.lock().advance()
    }

    fn previous(&self, position_ms: u64) -> Option<QueueItem> {
        let mut st = self.lock();
        if st.q.items.is_empty() {
            return None;
        }
        if position_ms <= RESTART_THRESHOLD_MS {
            if st.q.index > 0 {
                st.q.index -= 1;
            } else if st.q.repeat == RepeatMode::All {
                st.q.index = st.q.items.len() - 1;
            }
        }
        st.q.position_ms = 0;
        st.touch();
        st.current()
    }

    fn skip_to(&self, index: usize) -> Option<QueueItem> {
        let mut st = self.lock();
        if index >= st.q.items.len() {
            return None;
        }
        if index != st.q.index {
            st.push_history();
        }
        st.q.index = index;
        st.q.position_ms = 0;
        st.touch();
        st.current()
    }

    fn peek_next(&self) -> Option<QueueItem> {
        let st = self.lock();
        let q = &st.q;
        if q.items.is_empty() {
            return None;
        }
        match q.repeat {
            RepeatMode::One => q.current().cloned(),
            _ if q.index + 1 < q.items.len() => q.items.get(q.index + 1).cloned(),
            RepeatMode::All => q.items.first().cloned(),
            RepeatMode::Off => None,
        }
    }

    fn play_next(&self, track_ids: Vec<SereneId>) {
        let mut st = self.lock();
        let mut p = if st.q.items.is_empty() {
            0
        } else {
            st.q.index + 1
        };
        while p < st.q.items.len() && st.play_next.contains(&st.q.items[p].uid) {
            p += 1;
        }
        let uids = st.insert_items(p, track_ids, QueueOrigin::PlayNext);
        st.play_next.extend(uids);
    }

    fn add_to_queue(&self, track_ids: Vec<SereneId>) {
        let mut st = self.lock();
        let mut p = if st.q.items.is_empty() {
            0
        } else {
            st.q.index + 1
        };
        while p < st.q.items.len()
            && matches!(
                st.q.items[p].origin,
                QueueOrigin::User | QueueOrigin::PlayNext
            )
        {
            p += 1;
        }
        st.insert_items(p, track_ids, QueueOrigin::User);
    }

    fn append_radio(&self, track_ids: Vec<SereneId>) {
        let mut st = self.lock();
        let end = st.q.items.len();
        let uids = st.insert_items(end, track_ids, QueueOrigin::Radio);
        if st.q.shuffle {
            st.q.original_order.extend(uids);
        }
    }

    fn remove(&self, uid: &str) {
        let mut st = self.lock();
        let Some(pos) = st.q.items.iter().position(|x| x.uid == uid) else {
            return;
        };
        st.q.items.remove(pos);
        if pos < st.q.index {
            st.q.index -= 1;
        } else if pos == st.q.index {
            st.q.position_ms = 0;
        }
        if st.q.index >= st.q.items.len() {
            st.q.index = st.q.items.len().saturating_sub(1);
        }
        st.q.original_order.retain(|u| u != uid);
        st.play_next.remove(uid);
        st.touch();
    }

    fn move_item(&self, uid: &str, to_index: usize) {
        let mut st = self.lock();
        let Some(pos) = st.q.items.iter().position(|x| x.uid == uid) else {
            return;
        };
        let cur = st.current_uid();
        let it = st.q.items.remove(pos);
        let to = to_index.min(st.q.items.len());
        st.q.items.insert(to, it);
        if let Some(cur) = cur {
            st.q.index = st.q.items.iter().position(|x| x.uid == cur).unwrap_or(0);
        }
        st.touch();
    }

    fn clear_upcoming(&self) {
        let mut st = self.lock();
        if st.q.items.is_empty() {
            return;
        }
        let keep = st.q.index + 1;
        st.q.items.truncate(keep);
        let present: HashSet<String> = st.q.items.iter().map(|x| x.uid.clone()).collect();
        st.q.original_order.retain(|u| present.contains(u));
        st.play_next.retain(|u| present.contains(u));
        st.touch();
    }

    fn set_shuffle(&self, on: bool) {
        let mut st = self.lock();
        if st.q.shuffle == on {
            return;
        }
        let cur = st.current();
        let upcoming_users: Vec<QueueItem> =
            st.q.items
                .iter()
                .skip(st.q.index + 1)
                .filter(|x| matches!(x.origin, QueueOrigin::User | QueueOrigin::PlayNext))
                .cloned()
                .collect();
        let cur_uid = cur.as_ref().map(|c| c.uid.clone());
        if on {
            let seed = st.new_seed();
            st.q.original_order =
                st.q.items
                    .iter()
                    .filter(|x| !matches!(x.origin, QueueOrigin::User | QueueOrigin::PlayNext))
                    .map(|x| x.uid.clone())
                    .collect();
            let mut pool: Vec<QueueItem> =
                st.q.items
                    .iter()
                    .filter(|x| {
                        !matches!(x.origin, QueueOrigin::User | QueueOrigin::PlayNext)
                            && Some(&x.uid) != cur_uid.as_ref()
                    })
                    .cloned()
                    .collect();
            SplitMix64(seed).shuffle(&mut pool);
            let mut items: Vec<QueueItem> = cur.into_iter().collect();
            items.extend(upcoming_users);
            items.extend(pool);
            st.q.items = items;
            st.q.index = 0;
            st.q.shuffle = true;
            st.q.shuffle_seed = Some(seed);
        } else {
            let by_uid = |uid: &str| st.q.items.iter().find(|x| x.uid == uid).cloned();
            let mut base: Vec<QueueItem> =
                st.q.original_order
                    .iter()
                    .filter_map(|u| by_uid(u))
                    .collect();
            let known: HashSet<String> = st.q.original_order.iter().cloned().collect();
            base.extend(
                st.q.items
                    .iter()
                    .filter(|x| {
                        !matches!(x.origin, QueueOrigin::User | QueueOrigin::PlayNext)
                            && !known.contains(&x.uid)
                    })
                    .cloned(),
            );
            let (items, index) = match cur_uid
                .as_ref()
                .and_then(|c| base.iter().position(|x| &x.uid == c))
            {
                Some(idx) => {
                    let mut v: Vec<QueueItem> = base[..=idx].to_vec();
                    v.extend(upcoming_users);
                    v.extend(base[idx + 1..].iter().cloned());
                    (v, idx)
                }
                None => {
                    let mut v: Vec<QueueItem> = cur.into_iter().collect();
                    v.extend(upcoming_users);
                    v.extend(base);
                    (v, 0)
                }
            };
            st.q.items = items;
            st.q.index = index;
            st.q.original_order.clear();
            st.q.shuffle = false;
            st.q.shuffle_seed = None;
        }
        st.touch();
    }

    fn set_repeat(&self, mode: RepeatMode) {
        let mut st = self.lock();
        st.q.repeat = mode;
        st.touch();
    }

    fn set_position(&self, position_ms: u64) {
        let mut st = self.lock();
        st.q.position_ms = position_ms;
        st.touch();
    }

    fn upcoming(&self, limit: usize) -> Vec<QueueItem> {
        let st = self.lock();
        st.q.items
            .iter()
            .skip(st.q.index + 1)
            .take(limit)
            .cloned()
            .collect()
    }

    fn history(&self, limit: usize) -> Vec<SereneId> {
        self.lock()
            .q
            .history
            .iter()
            .rev()
            .take(limit)
            .cloned()
            .collect()
    }
}
