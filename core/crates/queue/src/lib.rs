//! Serene core: `queue` module. See README.md and core/CONTRACTS.md.
//! The trait this crate implements lives in `serene_types::traits`.
//!
//! [`Queue`] is the real play queue: pure in-memory logic behind a mutex.

use parking_lot::Mutex;
use rand::rngs::StdRng;
use rand::seq::SliceRandom;
use rand::{RngCore, SeedableRng};
use serene_types::traits::QueueEngine;
use serene_types::*;
use std::collections::HashMap;

/// Most track ids kept in `history`.
pub const HISTORY_CAP: usize = 100;
/// `previous` restarts the current song when the position is past this (ms).
pub const RESTART_THRESHOLD_MS: u64 = 3000;

struct Inner {
    q: QueueState,
    rng: StdRng,
    /// The last song finished with repeat off (already in history); not saved.
    ended: bool,
}

fn is_user(o: QueueOrigin) -> bool {
    matches!(o, QueueOrigin::User | QueueOrigin::PlayNext)
}

fn new_item(track_id: SereneId, origin: QueueOrigin) -> QueueItem {
    QueueItem {
        uid: SereneId::new().0,
        track_id,
        origin,
    }
}

/// SplitMix64 step: the next shuffle seed is derived from the saved one, so a
/// restored queue reshuffles exactly like the original would have.
fn mix(seed: u64) -> u64 {
    let mut z = seed.wrapping_add(0x9E37_79B9_7F4A_7C15);
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

fn shuffle_with(seed: u64, v: &mut [QueueItem]) {
    v.shuffle(&mut StdRng::seed_from_u64(seed));
}

impl Inner {
    fn touch(&mut self) {
        self.q.updated_at = now_ms();
    }

    /// A change that may make `next` work again after the queue ended.
    fn changed(&mut self) {
        self.ended = false;
        self.touch();
    }

    fn current(&self) -> Option<QueueItem> {
        self.q.current().cloned()
    }

    fn next_seed(&mut self) -> u64 {
        match self.q.shuffle_seed {
            Some(s) => mix(s),
            None => self.rng.next_u64(),
        }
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

    /// Move on one song (leaving the current one into history); wraps with
    /// repeat All / One, otherwise returns `None` and stays on the last song.
    fn advance(&mut self) -> Option<QueueItem> {
        if self.q.items.is_empty() {
            return None;
        }
        if self.q.index + 1 < self.q.items.len() {
            self.push_history();
            self.q.index += 1;
            self.q.position_ms = 0;
            self.changed();
            return self.current();
        }
        if self.q.repeat == RepeatMode::Off {
            if !self.ended {
                self.push_history();
                self.touch();
                self.ended = true;
            }
            return None;
        }
        if !self.ended {
            self.push_history();
        }
        self.wrap();
        self.q.position_ms = 0;
        self.changed();
        self.current()
    }

    /// Start a new round (repeat All at the end of the queue).
    fn wrap(&mut self) {
        let last_uid = self.q.current().map(|c| c.uid.clone());
        let old = std::mem::take(&mut self.q.items);
        // Songs added with "play next" / "add to queue" are used up.
        let mut rest: Vec<QueueItem> = old.iter().filter(|x| !is_user(x.origin)).cloned().collect();
        if rest.is_empty() {
            rest = old;
        }
        if self.q.shuffle {
            let seed = self.next_seed();
            let (radio, mut ctx): (Vec<_>, Vec<_>) = rest
                .into_iter()
                .partition(|x| x.origin == QueueOrigin::Radio);
            shuffle_with(seed, &mut ctx);
            if ctx.len() > 1 && Some(&ctx[0].uid) == last_uid.as_ref() {
                let n = ctx.len();
                ctx.swap(0, n - 1);
            }
            self.q.original_order = ctx
                .iter()
                .filter(|x| x.origin == QueueOrigin::Context)
                .map(|x| x.uid.clone())
                .collect();
            self.q.shuffle_seed = Some(seed);
            ctx.extend(radio);
            rest = ctx;
        }
        self.q.items = rest;
        self.q.index = 0;
    }

    fn insert_items(&mut self, at: usize, ids: Vec<SereneId>, origin: QueueOrigin) {
        if ids.is_empty() {
            return;
        }
        let was_empty = self.q.items.is_empty();
        let at = at.min(self.q.items.len());
        let new: Vec<QueueItem> = ids.into_iter().map(|t| new_item(t, origin)).collect();
        self.q.items.splice(at..at, new);
        if was_empty {
            self.q.index = 0;
        }
        self.changed();
    }

    fn shuffle_on(&mut self) {
        let seed = self.next_seed();
        self.q.shuffle = true;
        self.q.shuffle_seed = Some(seed);
        if self.q.items.is_empty() {
            self.q.original_order.clear();
            return;
        }
        let keep = (self.q.index + 1).min(self.q.items.len());
        let tail = self.q.items.split_off(keep);
        self.q.original_order = self
            .q
            .items
            .iter()
            .chain(tail.iter())
            .filter(|x| x.origin == QueueOrigin::Context)
            .map(|x| x.uid.clone())
            .collect();
        let mut users = Vec::new();
        let mut ctx = Vec::new();
        let mut radio = Vec::new();
        for it in tail {
            match it.origin {
                QueueOrigin::Context => ctx.push(it),
                QueueOrigin::Radio => radio.push(it),
                _ => users.push(it),
            }
        }
        shuffle_with(seed, &mut ctx);
        self.q.items.extend(users);
        self.q.items.extend(ctx);
        self.q.items.extend(radio);
    }

    fn shuffle_off(&mut self) {
        self.q.shuffle = false;
        self.q.shuffle_seed = None;
        let order = std::mem::take(&mut self.q.original_order);
        if self.q.items.is_empty() {
            return;
        }
        let rank: HashMap<&str, usize> = order
            .iter()
            .enumerate()
            .map(|(i, u)| (u.as_str(), i))
            .collect();
        let by_rank = |v: &mut Vec<QueueItem>| {
            v.sort_by_key(|x| rank.get(x.uid.as_str()).copied().unwrap_or(usize::MAX))
        };
        let idx = self.q.index.min(self.q.items.len() - 1);
        let cur = self.q.items[idx].clone();
        let (before, after) = (&self.q.items[..idx], &self.q.items[idx + 1..]);
        let past_non: Vec<QueueItem> = before
            .iter()
            .filter(|x| x.origin != QueueOrigin::Context)
            .cloned()
            .collect();
        let upcoming_user: Vec<QueueItem> = after
            .iter()
            .filter(|x| is_user(x.origin))
            .cloned()
            .collect();
        let upcoming_radio: Vec<QueueItem> = after
            .iter()
            .filter(|x| x.origin == QueueOrigin::Radio)
            .cloned()
            .collect();
        let mut items = Vec::with_capacity(self.q.items.len());
        let index;
        if cur.origin == QueueOrigin::Context {
            let mut base: Vec<QueueItem> = self
                .q
                .items
                .iter()
                .filter(|x| x.origin == QueueOrigin::Context)
                .cloned()
                .collect();
            by_rank(&mut base);
            let p = base.iter().position(|x| x.uid == cur.uid).unwrap_or(0);
            items.extend(base[..p].iter().cloned());
            items.extend(past_non.iter().cloned());
            index = items.len();
            items.push(cur);
            items.extend(upcoming_user);
            items.extend(base[p + 1..].iter().cloned());
        } else {
            let mut played: Vec<QueueItem> = before
                .iter()
                .filter(|x| x.origin == QueueOrigin::Context)
                .cloned()
                .collect();
            let mut unplayed: Vec<QueueItem> = after
                .iter()
                .filter(|x| x.origin == QueueOrigin::Context)
                .cloned()
                .collect();
            by_rank(&mut played);
            by_rank(&mut unplayed);
            items.extend(played);
            items.extend(past_non);
            index = items.len();
            items.push(cur);
            items.extend(upcoming_user);
            items.extend(unplayed);
        }
        items.extend(upcoming_radio);
        self.q.items = items;
        self.q.index = index;
    }
}

/// The real in-memory [`QueueEngine`].
///
/// History rule: a song's track id is added to `history` when it is left by
/// `next` (including repeat one, and finishing the last song with repeat
/// off), `skip_next` or `skip_to` (to a different index). `previous` and
/// restarting the same song do not add anything. History is capped at 100.
pub struct Queue {
    inner: Mutex<Inner>,
}

impl Default for Queue {
    fn default() -> Self {
        Self::new()
    }
}

impl Queue {
    /// An empty queue with a random shuffle seed source.
    pub fn new() -> Self {
        Self::from_rng(StdRng::from_os_rng())
    }

    /// An empty queue whose first shuffles are fully determined by `seed`
    /// (for tests).
    pub fn with_seed(seed: u64) -> Self {
        Self::from_rng(StdRng::seed_from_u64(seed))
    }

    fn from_rng(rng: StdRng) -> Self {
        Queue {
            inner: Mutex::new(Inner {
                q: QueueState::default(),
                rng,
                ended: false,
            }),
        }
    }
}

impl QueueEngine for Queue {
    fn state(&self) -> QueueState {
        self.inner.lock().q.clone()
    }

    fn set_queue(
        &self,
        track_ids: Vec<SereneId>,
        start_index: usize,
        context: Option<PlayContext>,
        shuffle: bool,
    ) -> QueueState {
        let mut st = self.inner.lock();
        let mut items: Vec<QueueItem> = track_ids
            .into_iter()
            .map(|t| new_item(t, QueueOrigin::Context))
            .collect();
        let start = if start_index < items.len() {
            start_index
        } else {
            0
        };
        st.q.context = context;
        st.q.position_ms = 0;
        st.q.shuffle = shuffle;
        if shuffle {
            let seed = st.rng.next_u64();
            st.q.shuffle_seed = Some(seed);
            st.q.original_order = items.iter().map(|x| x.uid.clone()).collect();
            if !items.is_empty() {
                let first = items.remove(start);
                shuffle_with(seed, &mut items);
                items.insert(0, first);
            }
            st.q.items = items;
            st.q.index = 0;
        } else {
            st.q.items = items;
            st.q.index = start;
            st.q.original_order.clear();
            st.q.shuffle_seed = None;
        }
        st.changed();
        st.q.clone()
    }

    fn restore(&self, state: QueueState) {
        let mut st = self.inner.lock();
        st.q = state;
        if st.q.index >= st.q.items.len() {
            tracing::warn!(
                index = st.q.index,
                len = st.q.items.len(),
                "restored queue index out of range; clamped"
            );
            st.q.index = st.q.items.len().saturating_sub(1);
        }
        st.ended = false;
    }

    fn current(&self) -> Option<QueueItem> {
        self.inner.lock().current()
    }

    fn next(&self) -> Option<QueueItem> {
        let mut st = self.inner.lock();
        if st.q.repeat == RepeatMode::One && !st.q.items.is_empty() {
            st.push_history();
            st.q.position_ms = 0;
            st.changed();
            return st.current();
        }
        st.advance()
    }

    fn skip_next(&self) -> Option<QueueItem> {
        self.inner.lock().advance()
    }

    fn previous(&self, position_ms: u64) -> Option<QueueItem> {
        let mut st = self.inner.lock();
        if st.q.items.is_empty() {
            return None;
        }
        if position_ms <= RESTART_THRESHOLD_MS {
            if st.q.index > 0 {
                st.q.index -= 1;
            } else if st.q.repeat == RepeatMode::All {
                // Repeat all goes round from the last song to the first, so
                // previous goes round the other way. A shuffled round has a
                // new order: the song just heard is looked up by name.
                let heard =
                    st.q.history
                        .last()
                        .filter(|_| st.q.shuffle)
                        .and_then(|h| st.q.items.iter().rposition(|i| i.track_id == *h));
                st.q.index = heard.unwrap_or(st.q.items.len() - 1);
            }
        }
        st.q.position_ms = 0;
        st.changed();
        st.current()
    }

    fn skip_to(&self, index: usize) -> Option<QueueItem> {
        let mut st = self.inner.lock();
        if index >= st.q.items.len() {
            return None;
        }
        if index != st.q.index {
            st.push_history();
        }
        st.q.index = index;
        st.q.position_ms = 0;
        st.changed();
        st.current()
    }

    fn peek_next(&self) -> Option<QueueItem> {
        let st = self.inner.lock();
        let q = &st.q;
        if q.items.is_empty() {
            return None;
        }
        if q.repeat == RepeatMode::One {
            return q.current().cloned();
        }
        if q.index + 1 < q.items.len() {
            return q.items.get(q.index + 1).cloned();
        }
        // At the end: a plain repeat-all wrap goes back to the first song;
        // with shuffle the next round is not made yet, so nothing to preload.
        if q.repeat == RepeatMode::All && !q.shuffle {
            return q
                .items
                .iter()
                .find(|x| !is_user(x.origin))
                .or(q.items.first())
                .cloned();
        }
        None
    }

    fn play_next(&self, track_ids: Vec<SereneId>) {
        let mut st = self.inner.lock();
        let mut p = if st.q.items.is_empty() {
            0
        } else {
            st.q.index + 1
        };
        while p < st.q.items.len() && st.q.items[p].origin == QueueOrigin::PlayNext {
            p += 1;
        }
        st.insert_items(p, track_ids, QueueOrigin::PlayNext);
    }

    fn add_to_queue(&self, track_ids: Vec<SereneId>) {
        let mut st = self.inner.lock();
        let mut p = if st.q.items.is_empty() {
            0
        } else {
            st.q.index + 1
        };
        while p < st.q.items.len() && is_user(st.q.items[p].origin) {
            p += 1;
        }
        st.insert_items(p, track_ids, QueueOrigin::User);
    }

    fn append_radio(&self, track_ids: Vec<SereneId>) {
        let mut st = self.inner.lock();
        let end = st.q.items.len();
        st.insert_items(end, track_ids, QueueOrigin::Radio);
    }

    fn remove(&self, uid: &str) {
        let mut st = self.inner.lock();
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
        st.changed();
    }

    fn move_item(&self, uid: &str, to_index: usize) {
        let mut st = self.inner.lock();
        let Some(pos) = st.q.items.iter().position(|x| x.uid == uid) else {
            return;
        };
        let cur = st.q.current().map(|c| c.uid.clone());
        let it = st.q.items.remove(pos);
        let to = to_index.min(st.q.items.len());
        st.q.items.insert(to, it);
        if let Some(cur) = cur {
            st.q.index = st.q.items.iter().position(|x| x.uid == cur).unwrap_or(0);
        }
        st.changed();
    }

    fn clear_upcoming(&self) {
        let mut st = self.inner.lock();
        if st.q.items.is_empty() {
            return;
        }
        let keep = st.q.index + 1;
        st.q.items.truncate(keep);
        let present: std::collections::HashSet<&str> =
            st.q.items.iter().map(|x| x.uid.as_str()).collect();
        let order: Vec<String> =
            st.q.original_order
                .iter()
                .filter(|u| present.contains(u.as_str()))
                .cloned()
                .collect();
        st.q.original_order = order;
        st.changed();
    }

    fn set_shuffle(&self, on: bool) {
        let mut st = self.inner.lock();
        if st.q.shuffle == on {
            return;
        }
        if on {
            st.shuffle_on();
        } else {
            st.shuffle_off();
        }
        st.changed();
    }

    fn set_repeat(&self, mode: RepeatMode) {
        let mut st = self.inner.lock();
        st.q.repeat = mode;
        st.touch();
    }

    fn set_position(&self, position_ms: u64) {
        let mut st = self.inner.lock();
        st.q.position_ms = position_ms;
        st.touch();
    }

    fn upcoming(&self, limit: usize) -> Vec<QueueItem> {
        let st = self.inner.lock();
        st.q.items
            .iter()
            .skip(st.q.index + 1)
            .take(limit)
            .cloned()
            .collect()
    }

    fn history(&self, limit: usize) -> Vec<SereneId> {
        self.inner
            .lock()
            .q
            .history
            .iter()
            .rev()
            .take(limit)
            .cloned()
            .collect()
    }
}

#[cfg(test)]
mod tests;
