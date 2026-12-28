//! Library change stream: tells the app when saved data changed, so screens
//! (Home, Stats, Profile, Recap) refresh by themselves.
//!
//! - `Plays`: a listen was saved (stats, recently played, This week).
//! - `Mixes`: the made-for-you mixes were rebuilt (Home "Made for you").
//! - `Synced`: rows arrived from another device (library, playlists, pins,
//!   settings, sources); re-read them. `tables` lists what changed.
//! - `Profile`: the display name or picture changed.
//!
//! After every saved play the core rebuilds the history mixes (On Repeat,
//! Top Songs, and the daily mixes once a day) in the background, then sends
//! `Mixes`. At start it builds any mix that is missing or out of date.

use crate::frb_generated::StreamSink;
use crate::state::{self, Core};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::broadcast;

/// What changed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LibraryChangeKind {
    /// A listen was saved: stats, recently played and "This week" changed.
    Plays,
    /// The made-for-you mixes were rebuilt.
    Mixes,
    /// The display name or picture changed (set here, or pulled from the account).
    Profile,
    /// A song was liked or unliked (see `track_id`).
    Likes,
    /// Something was changed here: playlists, saves, follows, hidden songs,
    /// pins, stars, folders, sources. Sent at most every two seconds.
    Library,
    /// Data arrived from another device (sync): library lists, playlists,
    /// pins, settings, sources changed. Re-read them; `tables` says which.
    Synced,
}

/// One change in the saved library.
#[derive(Debug, Clone)]
pub struct LibraryChange {
    pub kind: LibraryChangeKind,
    /// The song, for `Plays`.
    pub track_id: Option<String>,
    /// The synced tables that changed, for `Synced` (empty otherwise).
    pub tables: Vec<String>,
    /// Counts up for every change built in this process, so two changes that
    /// look the same are still different values (Riverpod skips equal ones).
    pub seq: u64,
}

static CHANGE_SEQ: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

impl LibraryChange {
    /// A change with the next `seq`.
    #[flutter_rust_bridge::frb(ignore)]
    pub(crate) fn new(
        kind: LibraryChangeKind,
        track_id: Option<String>,
        tables: Vec<String>,
    ) -> Self {
        LibraryChange {
            kind,
            track_id,
            tables,
            seq: CHANGE_SEQ.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1,
        }
    }
}

/// Live library changes (`Plays` after each saved listen, `Mixes` after
/// the mixes are rebuilt). Subscribe once; the stream stays open.
/// Used by: the app's refresh providers (Home, Stats, Profile, Recap).
pub fn library_changes(sink: StreamSink<LibraryChange>) -> anyhow::Result<()> {
    let mut rx = state::core()?.changes.subscribe();
    state::runtime().spawn(async move {
        loop {
            match rx.recv().await {
                Ok(change) => {
                    if sink.add(change).is_err() {
                        break; // Dart closed the stream.
                    }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => {}
                Err(broadcast::error::RecvError::Closed) => break,
            }
        }
    });
    Ok(())
}

/// Wait this long after a play before rebuilding (several quick skips
/// rebuild once).
const REBUILD_DELAY: Duration = Duration::from_secs(2);

/// Plays rebuild the mixes at most this often.
const PLAYS_GAP: Duration = Duration::from_secs(10 * 60);

/// First rebuild after start-up waits this long after the plugins are ready,
/// so Home's first screen has the core to itself.
pub(crate) const START_REBUILD_DELAY: Duration = Duration::from_secs(10);

/// A listen was saved: tell the app, and rebuild the history mixes soon.
pub(crate) fn play_saved(core: &Arc<Core>, track_id: &str) {
    let _ = core.changes.send(LibraryChange::new(
        LibraryChangeKind::Plays,
        Some(track_id.to_string()),
        Vec::new(),
    ));
    // Every rebuild reads the whole history: not after every single song.
    let last = core.mix_rebuild.lock().last;
    let wait = last.map_or(REBUILD_DELAY, |at| {
        PLAYS_GAP.saturating_sub(at.elapsed()).max(REBUILD_DELAY)
    });
    schedule_mix_rebuild_after(core, false, wait);
}

/// Many listens were saved at once (a history import): tell the app once.
pub(crate) fn plays_imported(core: &Core) {
    let _ = core.changes.send(LibraryChange::new(
        LibraryChangeKind::Plays,
        None,
        Vec::new(),
    ));
}

/// A play was taken out of the history: stats, Home and the mixes change.
pub(crate) fn plays_edited(core: &Arc<Core>) {
    plays_imported(core);
    schedule_mix_rebuild(core, false);
}

/// Rebuild the mixes in the background. `full` also builds Release Radar
/// (network). Calls that arrive while a rebuild runs make it run once more.
pub(crate) fn schedule_mix_rebuild(core: &Arc<Core>, full: bool) {
    schedule_mix_rebuild_after(core, full, REBUILD_DELAY);
}

/// Clears the mark when a rebuild ends, also when it crashed: the next one
/// can then still start.
#[flutter_rust_bridge::frb(ignore)]
struct Rebuilding(Arc<Core>, bool);

impl Drop for Rebuilding {
    fn drop(&mut self) {
        if self.1 {
            self.0.mix_rebuild.lock().running = false;
        }
    }
}

/// Like [`schedule_mix_rebuild`], but it starts after `delay`. One rebuild
/// waits at a time, for the soonest time asked.
pub(crate) fn schedule_mix_rebuild_after(core: &Arc<Core>, full: bool, delay: Duration) {
    let due = tokio::time::Instant::now() + delay;
    {
        let mut r = core.mix_rebuild.lock();
        r.full |= full;
        r.due = Some(r.due.map_or(due, |d| d.min(due)));
        if r.running {
            r.sooner.notify_one();
            return;
        }
        r.running = true;
    }
    let core = core.clone();
    state::runtime().spawn(async move {
        let mut busy = Rebuilding(core.clone(), true);
        let sooner = core.mix_rebuild.lock().sooner.clone();
        loop {
            let due = {
                let mut r = core.mix_rebuild.lock();
                let Some(due) = r.due else {
                    // Under the lock, so a call right now starts a new one.
                    r.running = false;
                    busy.1 = false;
                    return;
                };
                due
            };
            if due > tokio::time::Instant::now() {
                tokio::select! {
                    _ = tokio::time::sleep_until(due) => {}
                    _ = sooner.notified() => {}
                }
                continue;
            }
            let full = {
                let mut r = core.mix_rebuild.lock();
                r.due = None;
                std::mem::take(&mut r.full)
            };
            rebuild_mixes(&core, full).await;
            core.mix_rebuild.lock().last = Some(tokio::time::Instant::now());
            let _ = core.changes.send(LibraryChange::new(
                LibraryChangeKind::Mixes,
                None,
                Vec::new(),
            ));
        }
    });
}

async fn rebuild_mixes(core: &Core, full: bool) {
    use chrono::Datelike;
    let mixes = &core.services.mixes;
    let started = std::time::Instant::now();
    tracing::info!(
        since_start_ms = state::since_start_ms(),
        full,
        "mix rebuild started"
    );
    if let Err(e) = mixes.on_repeat().await {
        tracing::debug!(error = %e, "on repeat rebuild failed");
    }
    if let Err(e) = mixes.top_songs(chrono::Local::now().year()).await {
        tracing::debug!(error = %e, "top songs rebuild failed");
    }
    // Rebuilt at most once a day, or when there are none yet.
    if let Err(e) = mixes.daily_mixes(false).await {
        tracing::debug!(error = %e, "daily mixes rebuild failed");
    }
    if full {
        if let Err(e) = mixes.release_radar().await {
            tracing::debug!(error = %e, "release radar rebuild failed");
        }
    }
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        full,
        "mixes rebuilt"
    );
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        since_start_ms = state::since_start_ms(),
        full,
        "mix rebuild done"
    );
}

/// Something that was still loading is in the library now: open pages read again.
pub(crate) fn synced_now(core: &Core) {
    let _ = core.changes.send(LibraryChange::new(
        LibraryChangeKind::Synced,
        None,
        Vec::new(),
    ));
}

/// A song was liked or unliked: tell the app (notification heart, Now Playing).
pub(crate) fn likes_changed(core: &Core, track_id: &str) {
    let _ = core.changes.send(LibraryChange::new(
        LibraryChangeKind::Likes,
        Some(track_id.to_string()),
        Vec::new(),
    ));
}

/// A change made here waits this long, so a few at once are told once.
const LOCAL_FIRST: Duration = Duration::from_millis(300);
/// The least time between two such messages (an import changes the library
/// many times a second).
const LOCAL_EVERY: Duration = Duration::from_secs(2);

/// When the app was last told of a change made here.
#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct LocalPending {
    waiting: bool,
    last: Option<std::time::Instant>,
}

/// Something in the library was changed on this device: tell the app soon.
pub(crate) fn library_changed(core: &Core) {
    let wait = {
        let mut p = core.local_pending.lock();
        if p.waiting {
            return;
        }
        p.waiting = true;
        p.last.map_or(LOCAL_FIRST, |t| {
            LOCAL_EVERY.saturating_sub(t.elapsed()).max(LOCAL_FIRST)
        })
    };
    let (changes, pending) = (core.changes.clone(), core.local_pending.clone());
    state::runtime().spawn(async move {
        tokio::time::sleep(wait).await;
        {
            let mut p = pending.lock();
            p.waiting = false;
            p.last = Some(std::time::Instant::now());
        }
        let _ = changes.send(LibraryChange::new(
            LibraryChangeKind::Library,
            None,
            Vec::new(),
        ));
    });
}

// ---- one artist, one entry ----

/// After the start, and at most this often after songs or pulled rows came in.
const ARTISTS_FIRST: Duration = Duration::from_secs(20);
const ARTISTS_WAIT: Duration = Duration::from_secs(10);

/// Join artists that are stored more than once: after the start, and each time
/// the library got new songs, from here or from another device.
#[flutter_rust_bridge::frb(ignore)]
pub(crate) fn keep_artists_single(core: &Arc<Core>) {
    use tokio::sync::broadcast::error::RecvError;
    let mut changes = core.changes.subscribe();
    let core = core.clone();
    state::runtime().spawn(async move {
        let mut wait = ARTISTS_FIRST;
        let mut apart = None;
        loop {
            tokio::time::sleep(wait).await;
            wait = ARTISTS_WAIT;
            // What came in until now is looked at in this round.
            changes = changes.resubscribe();
            join_artists(&core, &mut apart);
            loop {
                match changes.recv().await {
                    Ok(c)
                        if matches!(
                            c.kind,
                            LibraryChangeKind::Library | LibraryChangeKind::Synced
                        ) =>
                    {
                        break;
                    }
                    Ok(_) => {}
                    Err(RecvError::Lagged(_)) => break,
                    Err(RecvError::Closed) => return,
                }
            }
        }
    });
}

/// `apart` is how many were left as two people the last time: said when it changes.
pub(crate) fn join_artists(core: &Core, apart: &mut Option<usize>) {
    let Some(store) = serene_library::store_behind(&core.services.sync_store) else {
        return;
    };
    let started = std::time::Instant::now();
    match store.join_artist_doubles() {
        Ok(j) => {
            if !j.joined.is_empty() || *apart != Some(j.kept_apart) {
                tracing::info!(
                    joined = j.joined.len(),
                    kept_apart = j.kept_apart,
                    ms = started.elapsed().as_millis() as u64,
                    "artists stored more than once"
                );
            }
            *apart = Some(j.kept_apart);
            if !j.joined.is_empty() {
                core.services.sync.notify_local_change();
                library_changed(core);
            }
        }
        Err(e) => tracing::warn!(error = %e, "artists stored twice were not joined"),
    }
}

// ---- changes that arrive from other devices (sync) ----

/// Wait this long after the first pulled rows before telling the app (a big
/// pull arrives as many events and sends one or two changes).
pub(crate) const SYNCED_DEBOUNCE: Duration = Duration::from_secs(1);

/// Wait this long before rebuilding mixes from pulled plays, likes or songs.
pub(crate) const REMOTE_MIX_DELAY: Duration = Duration::from_secs(3);

/// What a set of pulled tables means for the app.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct RemoteEffects {
    pub plays: bool,
    pub likes: bool,
    pub profile: bool,
    pub rebuild_mixes: bool,
}

/// Map pulled table names to what changed. `Synced` is always sent.
pub(crate) fn remote_effects<S: AsRef<str>>(tables: &[S]) -> RemoteEffects {
    let has = |n: &str| tables.iter().any(|t| t.as_ref() == n);
    RemoteEffects {
        plays: has("play_events"),
        likes: has("likes"),
        profile: has("profile") || has("profiles"),
        rebuild_mixes: has("play_events") || has("likes") || has("tracks"),
    }
}

/// Pulled tables waiting for the debounce.
#[derive(Default)]
#[flutter_rust_bridge::frb(ignore)]
pub(crate) struct RemotePending {
    tables: std::collections::BTreeSet<String>,
    flushing: bool,
    mix_scheduled: bool,
}

/// Rows from another device were applied: after a short debounce, tell the
/// app (`Plays`, `Likes`, `Profile`, one `Synced`) and rebuild the mixes once.
pub(crate) fn remote_changes(
    core: &Arc<Core>,
    tables: &[String],
    debounce: Duration,
    mix_delay: Duration,
) {
    let fx = remote_effects(tables);
    {
        let mut p = core.remote_pending.lock();
        p.tables.extend(tables.iter().cloned());
        if fx.rebuild_mixes && !p.mix_scheduled {
            p.mix_scheduled = true;
            let c = core.clone();
            state::runtime().spawn(async move {
                tokio::time::sleep(mix_delay).await;
                c.remote_pending.lock().mix_scheduled = false;
                schedule_mix_rebuild_after(&c, false, Duration::ZERO);
            });
        }
        if p.flushing {
            return;
        }
        p.flushing = true;
    }
    let core = core.clone();
    state::runtime().spawn(async move {
        tokio::time::sleep(debounce).await;
        let all: Vec<String> = {
            let mut p = core.remote_pending.lock();
            p.flushing = false;
            std::mem::take(&mut p.tables).into_iter().collect()
        };
        let fx = remote_effects(&all);
        let send = |kind, tables: Vec<String>| {
            let _ = core.changes.send(LibraryChange::new(kind, None, tables));
        };
        if fx.plays {
            send(LibraryChangeKind::Plays, Vec::new());
        }
        if fx.likes {
            send(LibraryChangeKind::Likes, Vec::new());
        }
        if fx.profile {
            send(LibraryChangeKind::Profile, Vec::new());
        }
        send(LibraryChangeKind::Synced, all);
    });
}

/// Listen to sync once: pulled rows from other devices become library changes.
#[flutter_rust_bridge::frb(ignore)]
pub(crate) fn watch_remote_changes(core: &Arc<Core>) {
    use futures::StreamExt;
    let mut events = core.services.sync.events();
    let core = core.clone();
    state::runtime().spawn(async move {
        while let Some(e) = events.next().await {
            if let serene_types::SyncEvent::RemoteChanges { tables, .. } = e {
                remote_changes(&core, &tables, SYNCED_DEBOUNCE, REMOTE_MIX_DELAY);
            }
        }
    });
}
