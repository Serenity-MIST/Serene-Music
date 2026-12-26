//! Playback: the core owns the queue, the Flutter player is the clock.
//!
//! How it fits together:
//! 1. The app subscribes once to `playback_events`.
//! 2. It starts playback with `play_tracks` / `play_context` / `start_radio`.
//!    The core sends `NowPlaying` (song + stream to load) and `Preload` (the
//!    next song, for gapless playback).
//! 3. While playing, the app calls `report_player_state` every few seconds
//!    (about every 5 s) and on every state change. When a song ends it
//!    reports `Ended`; the core records the listen, moves on and sends the
//!    next `NowPlaying`. Expiring stream links are refreshed (`StreamRefreshed`).
//! 4. Listens are recorded by the core: `completed` if played to (nearly) the
//!    end, `skipped` if less than 30 s was heard. Private-session listens are
//!    marked private (kept out of stats, mixes and history).
//! 5. The queue is saved after every change and about every 15 s of playback,
//!    and restored at start ("continue where you left off": `resume_playback`).

use crate::convert::{self, u};
use crate::frb_generated::StreamSink;
use crate::models::{
    ContextType, PlayContext, PlaybackUpdate, PlaybackUpdateKind, PlayerStatus, QueueEntry,
    QueueState, QueueView, RadioSeedKind, RepeatMode, ResolvedStream, StreamCandidate, Track,
};
use crate::state::{self, Core, Listen, Prepared, SleepState, update};
use serene_types as st;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Duration;
use tokio::sync::broadcast;

/// Under this much listening a play counts as skipped.
const SKIP_THRESHOLD_MS: u64 = 30_000;
/// Device setting: when a play counts, `seconds:N` or `percent:N` (default `seconds:30`).
pub(crate) const PLAY_COUNT_RULE_KEY: &str = "play_count_rule";

/// How much of a song must be heard for the play to count.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum PlayCountRule {
    Seconds(u64),
    Percent(u64),
}

impl PlayCountRule {
    pub(crate) const DEFAULT: PlayCountRule = PlayCountRule::Seconds(SKIP_THRESHOLD_MS / 1000);

    /// Reads `seconds:N` / `percent:N` (plain text or JSON text); anything
    /// else gives the default.
    pub(crate) fn parse(value: Option<&serde_json::Value>) -> PlayCountRule {
        let Some(text) = value.and_then(|v| v.as_str()) else {
            return Self::DEFAULT;
        };
        let Some((kind, n)) = text.trim().split_once(':') else {
            return Self::DEFAULT;
        };
        let Ok(n) = n.trim().parse::<u64>() else {
            return Self::DEFAULT;
        };
        match kind.trim() {
            "seconds" => PlayCountRule::Seconds(n),
            "percent" if (1..=100).contains(&n) => PlayCountRule::Percent(n),
            _ => Self::DEFAULT,
        }
    }

    /// Was the song heard long enough to count?
    fn met(self, listened_ms: u64, duration_ms: Option<u64>) -> bool {
        match self {
            PlayCountRule::Seconds(n) => listened_ms >= n * 1000,
            PlayCountRule::Percent(n) => match duration_ms {
                Some(d) if d > 0 => listened_ms * 100 >= n * d,
                _ => listened_ms >= SKIP_THRESHOLD_MS,
            },
        }
    }
}
/// Within this much of the end a play counts as completed.
const COMPLETE_MARGIN_MS: u64 = 5_000;
/// Position jumps bigger than this between reports are seeks, not listening.
const MAX_REPORT_GAP_MS: u64 = 10_000;
/// Save the playback position at least this often while playing.
const SAVE_EVERY_MS: u64 = 60_000;
/// Refresh a stream link that expires within this time.
const EXPIRY_MARGIN_MS: i64 = 60_000;
/// Smart radio: fetch more songs when fewer than this are left.
const RADIO_LOW_WATER: usize = 5;
const RADIO_BATCH: u32 = 25;
/// How many hidden songs in a row we skip before giving up.
const MAX_HIDDEN_SKIPS: usize = 50;
/// How many unplayable songs in a row we skip (reporting each) before stopping.
const MAX_UNPLAYABLE_SKIPS: usize = 10;

static SLEEP_GENERATION: AtomicU64 = AtomicU64::new(1);

fn id(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

// ===========================================================================
// Events
// ===========================================================================

/// Live playback updates: queue changes, the song to play now, the next song
/// to preload, refreshed links, sleep timer and errors. Subscribe once at app
/// start; the stream stays open. Used by: the player service, mini player,
/// Now Playing and Queue screens.
pub fn playback_events(sink: StreamSink<PlaybackUpdate>) -> anyhow::Result<()> {
    let mut rx = subscribe()?;
    state::runtime().spawn(async move {
        loop {
            match rx.recv().await {
                Ok(update) => {
                    if sink.add(update).is_err() {
                        break; // Dart closed the stream.
                    }
                }
                Err(broadcast::error::RecvError::Lagged(n)) => {
                    tracing::warn!(missed = n, "playback events subscriber lagged");
                }
                Err(broadcast::error::RecvError::Closed) => break,
            }
        }
    });
    Ok(())
}

/// A raw subscriber to playback updates (the Dart stream and tests use this).
pub(crate) fn subscribe() -> anyhow::Result<broadcast::Receiver<PlaybackUpdate>> {
    Ok(state::core()?.events.subscribe())
}

fn emit_queue(core: &Core) {
    core.emit(PlaybackUpdate {
        queue: Some(core.services.queue.state().into()),
        ..update(PlaybackUpdateKind::QueueChanged)
    });
}

fn emit_error(core: &Core, message: String) {
    core.emit(PlaybackUpdate {
        message: Some(message),
        ..update(PlaybackUpdateKind::Error)
    });
}

/// The song waits for the connection (see [`WAITING_FOR_NETWORK`]).
fn tell_waiting(core: &Core) {
    core.player.lock().waiting_for_network = true;
    emit_error(core, WAITING_FOR_NETWORK.into());
}

/// The `Error` message the core sends while it waits for the connection
/// instead of skipping the song. The app matches this exact text until the
/// `waiting_for_network` field exists (see CONTRACT-CHANGES.md).
pub const WAITING_FOR_NETWORK: &str = "Waiting for connection";

/// Is this failure the connection's fault (so the song must wait, not be
/// skipped)? Decided by the error itself, not only by the phone's connectivity
/// flag: a phone on Wi-Fi with no internet says "connected" while every call
/// times out. Network-class: `Network`, plugin codes network / timeout /
/// rate-limited, and errors whose text says timeout, DNS, refused / reset /
/// aborted, no route / unreachable, TLS handshake cut, or an HTTP 5xx / 429.
/// "No source could play it" never counts here, whatever the app says about
/// the network: only [`failure_is_network`], which really tests it, can tell.
/// A 404 / 410 or "not found" is always the song's own failure.
pub(crate) fn is_network_failure(e: &st::SereneError) -> bool {
    use st::PluginErrorCode as C;
    match e {
        st::SereneError::Network(_) => true,
        st::SereneError::Plugin { code, message, .. } => match code {
            C::Network | C::Timeout | C::RateLimited => true,
            C::NotFound | C::Unsupported | C::Auth | C::BlockedDomain => false,
            C::BadResponse | C::Script => message_is_network(message),
        },
        st::SereneError::Other(m) => message_is_network(m),
        _ => false,
    }
}

/// Does an error text read like a connection problem (not a missing song)?
pub(crate) fn message_is_network(message: &str) -> bool {
    let m = message.to_lowercase();
    // The stream host said the song is gone: definite, whatever else it says.
    if let Some(code) = http_status(&m) {
        if code == 404 || code == 410 {
            return false;
        }
        if code == 429 || (500..=599).contains(&code) {
            return true;
        }
    }
    const WORDS: &[&str] = &[
        "timed out",
        "timeout",
        "dns",
        "failed to lookup",
        "name or service not known",
        "no address associated",
        "could not resolve",
        "failed to resolve",
        "temporary failure in name resolution",
        "connection refused",
        "connection reset",
        "connection aborted",
        "connection closed",
        "connection error",
        "connection failed",
        "broken pipe",
        "no route",
        "unreachable",
        "network is down",
        "network error",
        "network request failed",
        "tls handshake",
        "handshake",
        "unexpected eof",
        "early eof",
        "error sending request",
        "error trying to connect",
        "connect error",
        "too many requests",
        "service unavailable",
        "bad gateway",
        "gateway timeout",
        "internal server error",
        "offline",
    ];
    WORDS.iter().any(|w| m.contains(w))
}

/// An HTTP status named in an (already lower-case) error text, like
/// "http 503" or "status: 404", when the text talks about HTTP at all.
fn http_status(m: &str) -> Option<u16> {
    if !["http", "status", "response", "code"]
        .iter()
        .any(|w| m.contains(w))
    {
        return None;
    }
    m.split(|c: char| !c.is_ascii_digit())
        .filter(|t| t.len() == 3)
        .filter_map(|t| t.parse::<u16>().ok())
        .find(|c| *c == 429 || (400..=599).contains(c))
}

/// Test hook: 0 = no override (reachable), 1 = reachable, 2 = offline.
#[cfg(test)]
pub(crate) static PROBE_OVERRIDE: std::sync::atomic::AtomicU8 = std::sync::atomic::AtomicU8::new(0);

/// Places the internet probe tries, all at once (the first to answer wins).
/// Some networks block bare IPs like 1.1.1.1 and 8.8.8.8, or filter one
/// provider, so one pair of addresses is not proof of "no internet".
#[cfg(not(test))]
const PROBE_TARGETS: &[&str] = &[
    "1.1.1.1:443",
    "8.8.8.8:443",
    "9.9.9.9:443",
    "www.google.com:443",
    "connectivitycheck.gstatic.com:443",
];

/// `host:port` of an http(s) URL (None for file URLs and anything else).
pub(crate) fn host_port(url: &str) -> Option<String> {
    let (default_port, rest) = if let Some(r) = url.strip_prefix("https://") {
        (443, r)
    } else {
        let r = url.strip_prefix("http://")?;
        (80, r)
    };
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let authority = authority.rsplit('@').next().unwrap_or("");
    if authority.is_empty() || authority.starts_with('[') {
        return None;
    }
    if authority.contains(':') {
        Some(authority.to_string())
    } else {
        Some(format!("{authority}:{default_port}"))
    }
}

/// A cheap internet check: can a TCP connection to any well-known public
/// address, or to `extra` (the failed stream's own host), be opened within
/// 2 s? On Wi-Fi with no internet every one fails.
#[cfg(test)]
async fn internet_reachable(_extra: &[String]) -> bool {
    PROBE_OVERRIDE.load(std::sync::atomic::Ordering::SeqCst) != 2
}

#[cfg(not(test))]
async fn internet_reachable(extra: &[String]) -> bool {
    async fn one(addr: String) -> Result<(), ()> {
        match tokio::time::timeout(
            std::time::Duration::from_secs(2),
            tokio::net::TcpStream::connect(addr),
        )
        .await
        {
            Ok(Ok(_)) => Ok(()),
            _ => Err(()),
        }
    }
    let probes: Vec<_> = PROBE_TARGETS
        .iter()
        .map(|a| a.to_string())
        .chain(extra.iter().cloned())
        .map(|a| Box::pin(one(a)))
        .collect();
    futures::future::select_ok(probes).await.is_ok()
}

/// Is the internet really out? Only when no probe gets through. The app's
/// connectivity flag is not used on its own: it can read "none" for a moment
/// while the phone switches network, and the song would be held for nothing.
pub(crate) async fn internet_is_out(extra: &[String]) -> bool {
    !internet_reachable(extra).await
}

/// [`is_network_failure`], plus: "no source could play it" is the
/// connection's fault when the internet can't be reached (the matcher folds
/// every source's timeout into it). `network` is the app's own word for the
/// connection and is only logged: it can stay at "none" while the internet
/// works, and then one song without a good match was waited for 16 minutes
/// (24 Dec 2026 log).
pub(crate) async fn failure_is_network(e: &st::SereneError, network: st::NetworkKind) -> bool {
    if !matches!(e, st::SereneError::NoStream(_)) {
        return is_network_failure(e);
    }
    let began = std::time::Instant::now();
    let out = internet_is_out(&[]).await;
    tracing::info!(
        app_says = ?network,
        probe = if out { "no answer" } else { "internet works" },
        ms = began.elapsed().as_millis() as u64,
        "no source had the song: tested the internet"
    );
    out
}

/// The text shown when a song is skipped because it can't be played.
fn skipped_message(title: &str) -> String {
    format!("Couldn't play {title}, skipped")
}

// ===========================================================================
// Starting playback
// ===========================================================================

/// Replace the queue with these songs and play from `start_index`. With
/// `shuffle`, the start song plays first and the rest are shuffled.
/// `context` says where they came from ("Playing from ..."). Returns the new queue.
/// Used by: any song list (tap a song), search results.
pub async fn play_tracks(
    track_ids: Vec<String>,
    start_index: u32,
    context: Option<PlayContext>,
    shuffle: bool,
) -> anyhow::Result<QueueState> {
    let tap = std::time::Instant::now();
    let core = state::core()?;
    // A playlist's "skipped" songs are left out of what plays.
    let (track_ids, start_index) = match context.as_ref() {
        Some(PlayContext {
            context_type: ContextType::Playlist,
            context_id: Some(playlist_id),
            ..
        }) => {
            let (ids, start) = crate::library_tools_api::without_skipped(
                &core.services,
                playlist_id,
                track_ids,
                start_index as usize,
            )
            .await;
            (ids, start as u32)
        }
        _ => (track_ids, start_index),
    };
    // Only a tap that can play stops the song being loaded.
    check_playable(track_ids.len(), start_index as usize)?;
    let _guard = core.lock_for_tap().await;
    tracing::info!(
        "start timing: api play_tracks entered, waited for the player lock ms={} songs={} start_index={start_index}",
        tap.elapsed().as_millis(),
        track_ids.len()
    );
    play_ids(
        &core,
        convert::ids(track_ids),
        start_index as usize,
        context.map(Into::into),
        shuffle,
    )
    .await
}

fn check_playable(songs: usize, start_index: usize) -> anyhow::Result<()> {
    if songs == 0 {
        anyhow::bail!("invalid input: nothing to play");
    }
    if start_index >= songs {
        anyhow::bail!("invalid input: start index {start_index} is past the end of {songs} songs");
    }
    Ok(())
}

async fn play_ids(
    core: &Arc<Core>,
    ids: Vec<st::SereneId>,
    start_index: usize,
    context: Option<st::PlayContext>,
    shuffle: bool,
) -> anyhow::Result<QueueState> {
    check_playable(ids.len(), start_index)?;
    let entered = std::time::Instant::now();
    core.player.lock().repeat_remaining = None;
    crate::moments::steer::forget_skips(core);
    finish_listen(core, false).await;
    let finished = entered.elapsed().as_millis();
    stash_current_stream(core);
    core.services
        .queue
        .set_queue(ids, start_index, context, shuffle);
    emit_queue(core);
    announce_changing(core).await;
    tracing::info!(
        "start timing: api play_ids ready for begin_current ms={} (finish_listen ms={finished})",
        entered.elapsed().as_millis()
    );
    begin_current(core, None, true).await?;
    tracing::info!(
        "start timing: api play_ids done ms={}",
        entered.elapsed().as_millis()
    );
    Ok(core.services.queue.state().into())
}

/// Play an album, playlist, artist (top songs), Liked Songs (`context_id`
/// ignored) or mix. `start_track_id` picks the first song (None = the
/// first, or a random one with `shuffle`). Returns the new queue.
/// Used by: Play / Shuffle buttons on Album, Playlist, Artist, Liked and Mix screens.
pub async fn play_context(
    context_type: ContextType,
    context_id: String,
    start_track_id: Option<String>,
    shuffle: bool,
) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let s = &core.services;
    let (title, tracks): (Option<String>, Vec<st::SereneId>) = match context_type {
        ContextType::Album => {
            let d = s
                .catalog
                .album(&id(&context_id))
                .await?
                .ok_or_else(|| not_found("album", &context_id))?;
            (
                Some(d.album.title),
                d.tracks.into_iter().map(|t| t.id).collect(),
            )
        }
        ContextType::Playlist => {
            let p = s
                .library
                .playlist(&id(&context_id))
                .await?
                .ok_or_else(|| not_found("playlist", &context_id))?;
            let items = s.library.playlist_items(&p.id).await?;
            (
                Some(p.name),
                items.into_iter().map(|i| i.track.id).collect(),
            )
        }
        ContextType::Artist => {
            let d = s
                .catalog
                .artist(&id(&context_id))
                .await?
                .ok_or_else(|| not_found("artist", &context_id))?;
            (
                Some(d.artist.name),
                d.top_tracks.into_iter().map(|t| t.id).collect(),
            )
        }
        ContextType::Liked => {
            let liked = s
                .library
                .liked_tracks(st::Page {
                    limit: 10_000,
                    offset: 0,
                })
                .await?;
            (
                Some("Liked Songs".to_string()),
                liked.into_iter().map(|l| l.track.id).collect(),
            )
        }
        ContextType::Mix => {
            let mix = s
                .mixes
                .all()
                .await?
                .into_iter()
                .find(|m| m.id == context_id);
            let mix = mix.ok_or_else(|| not_found("mix", &context_id))?;
            (
                Some(mix.title),
                mix.tracks.into_iter().map(|t| t.id).collect(),
            )
        }
        ContextType::Radio => anyhow::bail!("invalid input: use start_radio to play radio"),
        ContextType::Search | ContextType::Local | ContextType::Other => {
            anyhow::bail!("invalid input: use play_tracks for this kind of list")
        }
    };
    let start = match start_track_id {
        Some(t) => tracks
            .iter()
            .position(|x| x.as_str() == t)
            .ok_or_else(|| not_found("song in this list", &t))?,
        None if shuffle && !tracks.is_empty() => random_index(tracks.len()),
        None => 0,
    };
    let context = st::PlayContext {
        context_type: context_type.into(),
        context_id: Some(context_id),
        title,
    };
    check_playable(tracks.len(), start)?;
    let _guard = core.lock_for_tap().await;
    play_ids(&core, tracks, start, Some(context), shuffle).await
}

fn not_found(what: &str, id: &str) -> anyhow::Error {
    anyhow::anyhow!("{}", st::SereneError::NotFound(format!("{what} {id}")))
}

/// A cheap pseudo-random index (the queue does the real shuffling).
fn random_index(len: usize) -> usize {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.subsec_nanos())
        .unwrap_or(0);
    nanos as usize % len
}

/// Start smart radio from a song, artist, album or playlist: a new queue
/// (the seed song first, for song radio) that keeps topping itself up with
/// related songs and your history. Returns the new queue.
/// Used by: song/artist/album/playlist menu "Go to radio".
pub async fn start_radio(seed_kind: RadioSeedKind, seed_id: String) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let s = &core.services;
    let seed = radio_seed(seed_kind, &seed_id);
    let title = match seed_kind {
        RadioSeedKind::Track => s.catalog.track(&id(&seed_id)).await?.map(|t| t.title),
        RadioSeedKind::Artist => s.library.artist(&id(&seed_id)).await?.map(|a| a.name),
        RadioSeedKind::Album => s.library.album(&id(&seed_id)).await?.map(|a| a.title),
        RadioSeedKind::Playlist => s.library.playlist(&id(&seed_id)).await?.map(|p| p.name),
    };
    let exclude = if seed_kind == RadioSeedKind::Track {
        vec![id(&seed_id)]
    } else {
        Vec::new()
    };
    let radio = s.mixes.radio(&seed, &exclude, 50).await?;
    let mut ids: Vec<st::SereneId> = exclude;
    ids.extend(
        radio
            .into_iter()
            .map(|t| t.id)
            .filter(|t| t.as_str() != seed_id),
    );
    if ids.is_empty() {
        anyhow::bail!(
            "{}",
            st::SereneError::NotFound("no radio songs for this seed".into())
        );
    }
    let context = st::PlayContext {
        context_type: st::ContextType::Radio,
        context_id: Some(radio_context_id(seed_kind, &seed_id)),
        title: Some(match title {
            Some(t) => format!("{t} Radio"),
            None => "Radio".to_string(),
        }),
    };
    let _guard = core.lock_for_tap().await;
    play_ids(&core, ids, 0, Some(context), false).await
}

fn radio_seed(kind: RadioSeedKind, seed_id: &str) -> st::RadioSeed {
    let sid = id(seed_id);
    match kind {
        RadioSeedKind::Track => st::RadioSeed::Track(sid),
        RadioSeedKind::Artist => st::RadioSeed::Artist(sid),
        RadioSeedKind::Album => st::RadioSeed::Album(sid),
        RadioSeedKind::Playlist => st::RadioSeed::Playlist(sid),
    }
}

/// Radio context ids look like "track:<id>" so the seed can be read back.
fn radio_context_id(kind: RadioSeedKind, seed_id: &str) -> String {
    let k = match kind {
        RadioSeedKind::Track => "track",
        RadioSeedKind::Artist => "artist",
        RadioSeedKind::Album => "album",
        RadioSeedKind::Playlist => "playlist",
    };
    format!("{k}:{seed_id}")
}

fn parse_radio_context(context_id: &str) -> Option<st::RadioSeed> {
    let (k, v) = context_id.split_once(':')?;
    let kind = match k {
        "track" => RadioSeedKind::Track,
        "artist" => RadioSeedKind::Artist,
        "album" => RadioSeedKind::Album,
        "playlist" => RadioSeedKind::Playlist,
        _ => return None,
    };
    Some(radio_seed(kind, v))
}

/// Load the saved current song after app start ("continue where you left
/// off"): sends `NowPlaying` with the saved position. `autoplay` false loads
/// it paused. Returns the song, or None when the queue is empty.
/// Used by: app start (mini player), media "play" with nothing loaded.
pub async fn resume_playback(autoplay: bool) -> anyhow::Result<Option<Track>> {
    let core = state::core()?;
    let asked = st::now_ms();
    let seen = core.play_requests.load(std::sync::atomic::Ordering::SeqCst);
    let _guard = core.player_lock.lock().await;
    if core.play_requests.load(std::sync::atomic::Ordering::SeqCst) != seen {
        // The person picked a song while this waited: theirs plays instead.
        tracing::info!("start timing: resume skipped, a newer play request came first");
        return Ok(None);
    }
    {
        // Loading the song from last time never stops music, and never starts
        // a song over that another resume opened while this one waited.
        let p = core.player.lock();
        let opened = p.listen.as_ref().is_some_and(|l| l.started_at >= asked);
        if p.current_stream.is_some() && p.playing && (!autoplay || opened) {
            tracing::info!("start timing: resume skipped, the music plays already");
            return Ok(None);
        }
    }
    let st_state = core.services.queue.state();
    let Some(item) = st_state.current().cloned() else {
        return Ok(None);
    };
    emit_queue(&core);
    // Still no internet: searching every source again would only cost battery.
    let waiting = std::mem::take(&mut core.player.lock().waiting_for_network);
    if waiting
        && matches!(
            core.services.downloads.local_path(&item.track_id).await,
            Ok(None)
        )
        && internet_is_out(&[]).await
    {
        tell_waiting(&core);
        return Ok(None);
    }
    // A retry after a stall or a drop (and a restart) asks the source for a
    // new link, not the one it handed out before.
    let stale = core.player.lock().current_stream.clone();
    if let Some(stale) = stale.filter(|c| c.track_id == item.track_id) {
        drop_cached_stream(core.services.plugin_store.as_ref(), &stale).await;
    }
    // Loading the song from last time (often online, and slow on weak
    // signal) never holds up a song the person taps: a newer play request
    // stops it and takes the player.
    begin_current(&core, Some(st_state.position_ms), autoplay).await?;
    if core.play_requests.load(Ordering::SeqCst) != seen {
        tracing::info!("start timing: resume stopped, a newer play request takes over");
        return Ok(None);
    }
    Ok(core
        .services
        .catalog
        .track(&item.track_id)
        .await?
        .map(Into::into))
}

/// Restore the saved queue at start (no network; the stream is resolved on `resume_playback`).
pub(crate) async fn restore_saved_queue(core: &Core) {
    match core.services.library.playback_state().await {
        Ok(Some(mut saved)) => {
            // The context title isn't stored; rebuild it from the name.
            if let Some(ctx) = saved.context.as_mut().filter(|c| c.title.is_none()) {
                ctx.title = context_title(core, ctx).await;
            }
            core.services.queue.restore(saved)
        }
        Ok(None) => {}
        Err(e) => tracing::warn!(error = %e, "could not read the saved queue"),
    }
}

/// After start-up, once the plugins are ready: resolve the restored current
/// song in the background (into the prepared cache), so "resume" starts at
/// once. Does nothing when there is no current song, when something already
/// plays, or when the song is hidden. A failure only logs; the cache never
/// keeps one. Touches no queue, history, stats or saved pick, and sends no
/// events.
pub(crate) async fn prepare_restored(core: &Core) {
    let s = &core.services;
    let Some(item) = s.queue.current() else {
        return;
    };
    if core.player.lock().current_stream.is_some() {
        return;
    }
    if s.library
        .is_track_hidden(&item.track_id)
        .await
        .unwrap_or(false)
    {
        return;
    }
    let Ok(Some(track)) = s.catalog.track(&item.track_id).await else {
        return;
    };
    let began = std::time::Instant::now();
    // A resolve is bounded by the plugin call limits; this is a backstop.
    let done = tokio::time::timeout(Duration::from_secs(60), prepared_stream(core, &track)).await;
    match done {
        Ok(Ok(stream)) => tracing::info!(
            "start timing: restored song prepared ms={} track={} plugin={}",
            began.elapsed().as_millis(),
            track.id,
            stream.plugin_id
        ),
        Ok(Err(e)) => tracing::info!(
            "start timing: restored song not prepared ms={} ({e})",
            began.elapsed().as_millis()
        ),
        Err(_) => tracing::info!("start timing: restored song not prepared: gave up after 60 s"),
    }
}

/// "Playing from ..." text for a restored context (looked up by id).
async fn context_title(core: &Core, ctx: &st::PlayContext) -> Option<String> {
    let lib = &core.services.library;
    let id = ctx.context_id.as_deref();
    match ctx.context_type {
        st::ContextType::Liked => Some("Liked Songs".into()),
        st::ContextType::Album => Some(lib.album(&id?.into()).await.ok()??.title),
        st::ContextType::Playlist => Some(lib.playlist(&id?.into()).await.ok()??.name),
        st::ContextType::Artist => Some(lib.artist(&id?.into()).await.ok()??.name),
        st::ContextType::Mix => {
            let id = id?;
            let mixes = lib.mixes().await.ok()?;
            mixes.into_iter().find(|m| m.id == id).map(|m| m.title)
        }
        _ => None,
    }
}

/// Resolve `track` into the prepared cache and return the stream. A usable
/// entry is reused; one still being resolved is waited for (a second caller
/// shares the same resolve). The entry stays in the cache. Never touches the
/// queue, history, stats or the saved source pick, and sends no events.
async fn prepared_stream(
    core: &Core,
    track: &st::Track,
) -> Result<st::ResolvedStream, st::SereneError> {
    let _loading = core.song_load();
    let quality = core.stream_quality();
    let cell = {
        let mut cache = core.prepared.lock();
        match cache.get_fresh(&track.id, quality) {
            Some(entry) => entry.cell,
            None => {
                let entry = Prepared::new(quality);
                let cell = entry.cell.clone();
                cache.insert(track.id.clone(), entry);
                cell
            }
        }
    };
    match cell
        .get_or_try_init(|| core.services.matcher.resolve(track, quality))
        .await
    {
        Ok(stream) => Ok(stream.clone()),
        Err(e) => {
            // A failure is never kept: it must not look "in flight" later.
            core.prepared.lock().remove_if_same(&track.id, &cell);
            Err(e)
        }
    }
}

/// How long starting a song waits for a stream that is still being prepared.
const PREPARED_WAIT: Duration = Duration::from_secs(10);

/// The stream to start `track` with: a usable prepared one (taken out of the
/// cache), else the matcher.
/// Also says where it came from: "prepared", "waited" or "fresh".
async fn resolve_for_start(
    core: &Core,
    track: &st::Track,
) -> Result<(st::ResolvedStream, &'static str), st::SereneError> {
    let _loading = core.song_load();
    let quality = core.stream_quality();
    let entry = core.prepared.lock().take_fresh(&track.id, quality);
    if let Some(entry) = entry {
        if let Some(stream) = entry.usable_stream() {
            tracing::info!(track = %track.id, "start timing: starting with a prepared stream (no resolve)");
            return Ok((stream, "prepared"));
        }
        tracing::info!(track = %track.id, "start timing: a resolve for this song is already running, waiting for it");
        let waiting_since = std::time::Instant::now();
        // Still being resolved: wait for it rather than start a second one.
        // (If the resolve started elsewhere fails, tokio hands the cell to
        // this waiter, whose own resolve then runs; `ran_here` tells.)
        let ran_here = std::sync::atomic::AtomicBool::new(false);
        let waiting = entry.cell.get_or_try_init(|| {
            ran_here.store(true, std::sync::atomic::Ordering::SeqCst);
            core.services.matcher.resolve(track, quality)
        });
        match tokio::time::timeout(PREPARED_WAIT, waiting).await {
            Ok(Ok(stream)) => {
                let how = if ran_here.load(std::sync::atomic::Ordering::SeqCst) {
                    "fresh"
                } else {
                    "waited"
                };
                tracing::info!(track = %track.id, "start timing: in-flight resolve finished ms={} how={how}", waiting_since.elapsed().as_millis());
                return Ok((stream.clone(), how));
            }
            // The error came from a resolve made elsewhere: ask once for
            // this start before it counts against the song.
            Ok(Err(e)) if !ran_here.load(std::sync::atomic::Ordering::SeqCst) => {
                tracing::warn!(track = %track.id, error = %e, "prepared resolve failed, resolving for this start");
            }
            Ok(Err(e)) => return Err(e),
            Err(_) => {
                tracing::warn!(track = %track.id, "start timing: prepared stream too slow after {} ms, resolving again", waiting_since.elapsed().as_millis())
            }
        }
    }
    core.services
        .matcher
        .resolve(track, quality)
        .await
        .map(|s| (s, "fresh"))
}

/// Keep the stream of the song being left, so coming back to it is instant.
/// Only a healthy remote stream is kept (never one the player failed on).
fn stash_current_stream(core: &Core) {
    let stream = {
        let p = core.player.lock();
        if p.stream_failures > 0 || !p.failed_streams.is_empty() {
            return;
        }
        p.current_stream.clone()
    };
    let Some(stream) = stream.filter(|s| s.origin == st::StreamOrigin::Remote) else {
        return;
    };
    core.prepared
        .lock()
        .insert(stream.track_id.clone(), Prepared::finished(stream));
}

/// Tell the app the current song is changing, before its stream is resolved:
/// the song's details come from the catalog and library only (no network).
async fn announce_changing(core: &Core) {
    let s = &core.services;
    let Some(item) = s.queue.current() else {
        return;
    };
    let Ok(Some(track)) = s.catalog.track(&item.track_id).await else {
        return;
    };
    let track = with_album_art(s, track).await;
    core.emit(PlaybackUpdate {
        track: Some(track.into()),
        position_ms: Some(0),
        ..update(PlaybackUpdateKind::TrackChanging)
    });
}

/// Resolve a song's stream ahead of time, so a tap on it starts fast. Touches
/// nothing else: no queue, history, stats, listens, saved source pick or
/// playback events. A second call while one is running waits for the same
/// resolve. Used by: song rows (finger down), so a tap starts fast.
pub async fn prepare_track(track_id: String) -> anyhow::Result<()> {
    preview_stream(track_id).await?;
    Ok(())
}

/// The stream of a song without playing it (None if the song isn't in the
/// library). Shares the prepared cache with [`prepare_track`] and touches
/// nothing else: no queue, history, stats, listens or saved source pick.
/// Used by: year-in-music clips.
pub async fn preview_stream(track_id: String) -> anyhow::Result<Option<ResolvedStream>> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let Some(track) = core.services.catalog.track(&id(&track_id)).await? else {
        return Ok(None);
    };
    let stream = prepared_stream(&core, &track).await?;
    Ok(Some(stream.into()))
}

/// Resolve and announce the current song; preload the next; save the queue.
/// Hidden songs are skipped. Stops as soon as the person taps another song:
/// that tap waits for the player lock held here, and loads its own.
async fn begin_current(
    core: &Arc<Core>,
    mut position_ms: Option<u64>,
    autoplay: bool,
) -> anyhow::Result<()> {
    // Plugins load in the background after start-up; resolving needs them.
    let entered = std::time::Instant::now();
    // The tap this load is for; without one, whatever was asked for so far.
    let tap = core.player.lock().tap.take();
    let seen = tap.unwrap_or_else(|| core.play_requests.load(Ordering::SeqCst));
    let given_way = || {
        tracing::info!("start timing: this song was given up, a newer play request came");
        core.player.lock().current_stream = None;
    };
    tokio::select! {
        _ = state::wait_plugins_ready(core) => {}
        _ = core.newer_play_request(seen) => {
            given_way();
            return Ok(());
        }
    }
    let s = &core.services;
    let started = std::time::Instant::now();
    tracing::info!(
        "start timing: begin_current waited for plugins ms={}",
        entered.elapsed().as_millis()
    );
    let mut skipped_hidden = 0;
    let mut skipped_unplayable = 0;
    let (track, stream) = loop {
        let item = loop {
            let Some(item) = s.queue.current() else {
                end_of_queue(core);
                return Ok(());
            };
            if skipped_hidden < MAX_HIDDEN_SKIPS
                && s.library
                    .is_track_hidden(&item.track_id)
                    .await
                    .unwrap_or(false)
            {
                skipped_hidden += 1;
                position_ms = None;
                if s.queue.skip_next().is_none() {
                    end_of_queue(core);
                    return Ok(());
                }
                continue;
            }
            break item;
        };
        if skipped_hidden > 0 {
            emit_queue(core);
            skipped_hidden = 0;
        }
        // A song that can't be played is reported, then skipped (up to a
        // cap), so one bad song doesn't stop the whole queue. A network
        // failure is not the song's fault: stay on it and wait.
        let looked = std::time::Instant::now();
        let found = s.catalog.track(&item.track_id).await?;
        tracing::info!(
            "start timing: begin_current library and catalog lookup (local, no network) ms={} since_begin_ms={} found={}",
            looked.elapsed().as_millis(),
            started.elapsed().as_millis(),
            found.is_some()
        );
        let (failure, title) = match found {
            Some(track) => match tokio::select! {
                r = resolve_for_start(core, &track) => r,
                _ = core.newer_play_request(seen) => {
                    given_way();
                    return Ok(());
                }
            } {
                Ok((stream, how)) => {
                    tracing::info!(
                        "start timing: stream resolved for this start since_begin_ms={} track={} from={how} plugin={}",
                        started.elapsed().as_millis(),
                        track.id,
                        stream.plugin_id
                    );
                    break (track, stream);
                }
                Err(e) => {
                    let network = *core.network.read();
                    if failure_is_network(&e, network).await {
                        tracing::warn!(track = %track.id, error = %e, app_says = ?network, "no connection: waiting, not skipping");
                        core.player.lock().current_stream = None;
                        tell_waiting(core);
                        return Ok(());
                    }
                    help_with_match(core, &track, &e, autoplay);
                    (
                        anyhow::anyhow!("Couldn't play \"{}\": {e}", track.title),
                        Some(track.title),
                    )
                }
            },
            None => (
                anyhow::anyhow!("Song {} is not in the library.", item.track_id),
                None,
            ),
        };
        core.player.lock().current_stream = None;
        if skipped_unplayable >= MAX_UNPLAYABLE_SKIPS || s.queue.skip_next().is_none() {
            emit_error(core, failure.to_string());
            return Err(failure);
        }
        emit_error(
            core,
            title.map_or_else(|| failure.to_string(), |t| skipped_message(&t)),
        );
        skipped_unplayable += 1;
        // The place was the skipped song's, not the next one's.
        position_ms = None;
        emit_queue(core);
    };
    tracing::info!(
        "start timing: song ready to play since_begin_ms={} track={} plugin={}",
        started.elapsed().as_millis(),
        track.id,
        stream.plugin_id
    );
    {
        let mut p = core.player.lock();
        p.current_stream = Some(stream.clone());
        p.failed_streams.clear();
        p.local_retried.clear();
        p.stream_failures = 0;
        p.playing = autoplay;
        p.preloaded = None; // opening a song drops the next one, sent again below
        p.listen = Some(Listen {
            track_id: track.id.clone(),
            started_at: st::now_ms(),
            duration_ms: track.duration_ms,
            plugin_id: Some(stream.plugin_id.clone()),
            context: s.queue.state().context,
            listened_ms: 0,
            last_position_ms: position_ms.unwrap_or(0),
            relay_told: false,
        });
    }
    // A song without a cover of its own shows its album's cover.
    let art = std::time::Instant::now();
    let track = with_album_art(s, track).await;
    let art_ms = art.elapsed().as_millis();
    // artwork fill (background, never blocks playback)
    let art_probe = (
        track.id.clone(),
        track.artwork_url.clone(),
        track.album_id.clone(),
        track
            .artists
            .iter()
            .map(|c| c.artist_id.clone())
            .collect::<Vec<_>>(),
    );
    core.emit(PlaybackUpdate {
        track: Some(track.into()),
        stream: Some(stream.into()),
        position_ms: position_ms.map(convert::i),
        autoplay,
        ..update(PlaybackUpdateKind::NowPlaying)
    });
    tracing::info!(
        "start timing: NowPlaying emitted since_begin_ms={} (cover lookup ms={art_ms})",
        started.elapsed().as_millis()
    );
    fill_artwork_in_background(core, art_probe);
    // These two run while the player lock is held, so a quick second tap
    // waits for them: they are timed too.
    let after = std::time::Instant::now();
    tokio::select! {
        _ = preload(core) => {}
        _ = core.newer_play_request(seen) => {}
    }
    // The relay keeps the queue window: current, next two, last three back.
    s.downloads.relay_keep(&relay_window(s.queue.as_ref()));
    let preloaded = after.elapsed().as_millis();
    save_state(core).await;
    maybe_extend_radio(core);
    tracing::info!(
        "start timing: begin_current finished ms={} (preload of the next song ms={preloaded})",
        started.elapsed().as_millis()
    );
    Ok(())
}

// --- artwork fill (background) ---------------------------------------------

/// Covers missing on the song, its album or its first artists are looked up
/// in the background with short time limits. Never delays playback; the
/// stored result shows the next time the screen loads.
fn fill_artwork_in_background(
    core: &Arc<Core>,
    probe: (
        st::SereneId,
        Option<String>,
        Option<st::SereneId>,
        Vec<st::SereneId>,
    ),
) {
    let (track_id, shown_art, album_id, artist_ids) = probe;
    let core = core.clone();
    state::runtime().spawn(async move {
        let s = &core.services;
        let limit = |secs| Duration::from_secs(secs);
        // The song's cover is what is on screen: it does not wait for the album
        // or the artists, and its sources get time to answer when they are busy.
        let song = async {
            if shown_art.is_none() {
                let asked = s.catalog.enrich_track(&track_id);
                if tokio::time::timeout(limit(20), asked).await.is_err() {
                    tracing::info!(track = %track_id, "no cover yet: the sources took too long");
                }
            }
        };
        let album = async {
            if let Some(aid) = album_id {
                let missing =
                    matches!(s.library.album(&aid).await, Ok(Some(a)) if a.artwork_url.is_none());
                if missing {
                    // Only the cover is fetched here, from the providers already
                    // linked: the catalog editions are for an opened album page.
                    let engine = core.search_engine.read().clone();
                    match engine {
                        Some(e) => {
                            let _ = tokio::time::timeout(limit(8), e.album_for_artwork(&aid)).await;
                        }
                        None => {
                            let _ = tokio::time::timeout(limit(8), s.catalog.album(&aid)).await;
                        }
                    }
                }
            }
        };
        tokio::join!(song, album);
        // Tell the player when the cover it shows has changed.
        let still_current = s.queue.current().is_some_and(|i| i.track_id == track_id);
        if still_current && let Ok(Some(t)) = s.catalog.track(&track_id).await {
            let t = with_album_art(s, t).await;
            if shown_art.is_none() && t.artwork_url.is_none() {
                tracing::info!(track = %track_id, "no source has a cover for this song");
            }
            if t.artwork_url.is_some() && t.artwork_url != shown_art {
                core.emit(PlaybackUpdate {
                    track: Some(t.into()),
                    ..update(PlaybackUpdateKind::TrackUpdated)
                });
            }
        }
        for id in artist_ids.iter().take(2) {
            let missing =
                matches!(s.library.artist(id).await, Ok(Some(a)) if a.artwork_url.is_none());
            if missing {
                let _ = tokio::time::timeout(limit(8), s.catalog.artist(id)).await;
            }
        }
    });
}

fn end_of_queue(core: &Core) {
    {
        let mut p = core.player.lock();
        p.current_stream = None;
        p.preloaded = None;
    }
    // Play after this starts the last song again, not at its last second.
    core.services.queue.set_position(0);
    core.emit(update(PlaybackUpdateKind::QueueEnded));
}

/// How many songs ahead are prepared, and how many back the relay keeps.
const PREPARE_AHEAD: usize = 2;
const KEEP_BEHIND: usize = 3;

/// The queue window the relay keeps bytes for: the current song, the next
/// two and the last three songs left (a Previous reuses their bytes).
pub(crate) fn relay_window(queue: &dyn st::traits::QueueEngine) -> Vec<st::SereneId> {
    let mut window: Vec<st::SereneId> = Vec::new();
    let mut add = |id: st::SereneId| {
        if !window.contains(&id) {
            window.push(id);
        }
    };
    if let Some(i) = queue.current() {
        add(i.track_id);
    }
    if let Some(i) = queue.peek_next() {
        add(i.track_id);
    }
    for i in queue.upcoming(PREPARE_AHEAD) {
        add(i.track_id);
    }
    for id in queue.history(KEEP_BEHIND) {
        add(id);
    }
    window
}

/// Prepare the next two songs into the prepared cache. The very next song is
/// resolved here and sent as `Preload` (errors only log: the next
/// `NowPlaying` resolves again); the one after it is resolved in the
/// background, so it never delays the first.
/// How many replacement links are tried for a song that is not playing yet.
const MAX_AHEAD_RETRIES: usize = 2;

/// Start saving a coming song's bytes now, while there is signal, so a tunnel
/// or dead spot two songs later does not stop the music. The relay follows the
/// user's Wi-Fi-only rule and skips songs already on the phone. A link the
/// source refuses is replaced here, while other songs still play, not when
/// the song's turn comes.
pub(crate) async fn save_ahead(core: &Arc<Core>, track: &st::Track) {
    let s = &core.services;
    let mut refused: Vec<(String, String)> = Vec::new();
    loop {
        let stream = match prepared_stream(core, track).await {
            Ok(stream) => stream,
            Err(e) => {
                tracing::debug!(error = %e, "preparing the second song failed");
                return;
            }
        };
        if let Err(e) = s.downloads.relay_url(&stream).await {
            tracing::debug!(error = %e, "saving the second song ahead failed");
            return;
        }
        if !s.downloads.take_refused_link(&track.id) {
            tracing::info!(track = %track.id, "saving the second song ahead");
            return;
        }
        // Never keep a refused link: at worst the song is looked up at its turn.
        drop_cached_stream(s.plugin_store.as_ref(), &stream).await;
        core.prepared.lock().remove(&track.id);
        refused.push((stream.plugin_id.clone(), stream.source_ref.clone()));
        if refused.len() > MAX_AHEAD_RETRIES {
            tracing::warn!(track = %track.id, "every link tried ahead was refused");
            return;
        }
        let quality = core.stream_quality();
        let other = match s.matcher.resolve_excluding(track, quality, &refused).await {
            Ok(stream) => Ok(stream),
            // Only one source has it: ask that one for a new link.
            Err(_) => s.matcher.resolve(track, quality).await,
        };
        match other {
            Ok(new) => {
                tracing::info!(track = %track.id, plugin = %new.plugin_id, "link refused ahead of time, got another");
                let entry = Prepared::new(quality);
                let _ = entry.cell.set(new);
                core.prepared.lock().insert(track.id.clone(), entry);
            }
            Err(e) => {
                tracing::warn!(track = %track.id, error = %e, "link refused ahead of time, no other found");
                return;
            }
        }
    }
}

async fn preload(core: &Arc<Core>) {
    let s = &core.services;
    // The player goes on to a song it holds by itself. While this song is to
    // be played again, or the music stops after it, it must hold none.
    let holds_none = {
        let p = core.player.lock();
        p.repeat_remaining.is_some() || p.sleep.as_ref().is_some_and(|s| s.end_of_track)
    };
    let next = s.queue.peek_next();
    let gone = {
        let mut p = core.player.lock();
        let keeps = next
            .as_ref()
            .filter(|_| !holds_none)
            .map(|n| n.track_id.clone());
        let gone = p.preloaded.is_some() && p.preloaded != keeps;
        if gone {
            p.preloaded = None;
        }
        gone
    };
    if gone {
        // Removed from the queue, moved or not wanted now: it must not play.
        core.emit(update(PlaybackUpdateKind::Preload));
    }
    let Some(next) = next else {
        return;
    };
    let after = if s.queue.state().repeat == st::RepeatMode::One {
        None
    } else {
        s.queue
            .upcoming(PREPARE_AHEAD)
            .into_iter()
            .nth(1)
            .filter(|i| i.track_id != next.track_id)
    };
    if let Some(after) = after {
        let core = core.clone();
        state::runtime().spawn(async move {
            let s = &core.services;
            let Ok(Some(track)) = s.catalog.track(&after.track_id).await else {
                return;
            };
            let track = with_album_art(s, track).await;
            save_ahead(&core, &track).await;
        });
    }
    let Ok(Some(track)) = s.catalog.track(&next.track_id).await else {
        return;
    };
    let track = with_album_art(s, track).await;
    // Kept in the prepared cache too, so the next skip starts at once.
    match prepared_stream(core, &track).await {
        Ok(_) if holds_none => {}
        Ok(stream) => {
            core.player.lock().preloaded = Some(track.id.clone());
            core.emit(PlaybackUpdate {
                track: Some(track.into()),
                stream: Some(stream.into()),
                ..update(PlaybackUpdateKind::Preload)
            })
        }
        Err(e) => tracing::debug!(error = %e, "preload failed"),
    }
}

/// Whether the player may hold the next song changed: look again, without
/// making the caller wait for its stream.
fn preload_again(core: &Arc<Core>) {
    let core = core.clone();
    state::runtime().spawn(async move {
        let _guard = core.player_lock.lock().await;
        let seen = core.play_requests.load(Ordering::SeqCst);
        if core.player.lock().current_stream.is_none() {
            return;
        }
        tokio::select! {
            _ = preload(&core) => {}
            _ = core.newer_play_request(seen) => {}
        }
    });
}

async fn save_state(core: &Core) {
    if save_place(core).await {
        core.sync_soon();
    }
}

/// Saves the queue and the place in the song. Sync is not woken for it: the
/// place moves all the time, and a round costs battery and data. It goes along
/// with the next change.
async fn save_place(core: &Core) -> bool {
    let q = core.services.queue.state();
    let pos = q.position_ms;
    match core.services.library.save_playback_state(&q).await {
        Ok(()) => {
            core.player.lock().last_saved_position_ms = pos;
            true
        }
        Err(e) => {
            tracing::warn!(error = %e, "could not save the queue");
            false
        }
    }
}

/// When playing radio and the queue runs low, fetch more songs in the background.
fn maybe_extend_radio(core: &Arc<Core>) {
    let q = core.services.queue.state();
    let Some(ctx) = q.context.as_ref() else {
        return;
    };
    if ctx.context_type != st::ContextType::Radio
        || core.services.queue.upcoming(RADIO_LOW_WATER).len() >= RADIO_LOW_WATER
    {
        return;
    }
    let Some(seed) = ctx.context_id.as_deref().and_then(parse_radio_context) else {
        return;
    };
    let core = core.clone();
    state::runtime().spawn(async move {
        let q = core.services.queue.state();
        let mut exclude: Vec<st::SereneId> = q.items.iter().map(|i| i.track_id.clone()).collect();
        exclude.extend(q.history.iter().cloned());
        match core
            .services
            .mixes
            .radio(&seed, &exclude, RADIO_BATCH)
            .await
        {
            Ok(tracks) if !tracks.is_empty() => {
                let tracks = crate::moments::tidy_radio(&core, tracks).await;
                let _guard = core.player_lock.lock().await;
                core.services
                    .queue
                    .append_radio(tracks.into_iter().map(|t| t.id).collect());
                emit_queue(&core);
                save_state(&core).await;
            }
            Ok(_) => {}
            Err(e) => tracing::debug!(error = %e, "radio top-up failed"),
        }
    });
}

// ===========================================================================
// Recording listens
// ===========================================================================

/// Finish the current listen and record it as a play event. `ended` = the
/// player reported the song played to the end.
async fn finish_listen(core: &Arc<Core>, ended: bool) {
    let (listen, private) = {
        let mut p = core.player.lock();
        (p.listen.take(), p.private_session)
    };
    let Some(l) = listen else { return };
    // In case no report crossed the line (cheap, and safe to repeat).
    if !l.relay_told && serene_downloads::play_counts(l.listened_ms, l.duration_ms) {
        core.services.downloads.relay_mark_counted(&l.track_id);
    }
    let rule = PlayCountRule::parse(
        core.services
            .library
            .device_setting(PLAY_COUNT_RULE_KEY)
            .await
            .ok()
            .flatten()
            .as_ref(),
    );
    if let Some(event) =
        play_event_with_rule(&l, ended, private, core.services.library.device_id(), rule)
    {
        let s = &core.services;
        match s.library.record_play(&event).await {
            Ok(()) => {
                core.sync_soon();
                tracing::info!(
                    track = %l.track_id,
                    seconds = event.seconds_played,
                    completed = event.completed,
                    skipped = event.skipped,
                    private,
                    "play saved"
                );
                if !private {
                    crate::changes_api::play_saved(core, l.track_id.as_str());
                }
            }
            Err(e) => tracing::warn!(error = %e, "could not record a play"),
        }
        if let Err(e) = s.downloads.mark_played(&l.track_id).await {
            tracing::debug!(error = %e, "downloads.mark_played failed");
        }
        match s
            .downloads
            .record_listen(&l.track_id, l.listened_ms, l.duration_ms, private)
            .await
        {
            Ok(()) => kick_download_queue(core),
            Err(e) => tracing::debug!(error = %e, "downloads.record_listen failed"),
        }
    }
}

/// Start the download queue in the background (a finished listen may have
/// queued a cache or smart download).
fn kick_download_queue(core: &Core) {
    let downloads = core.services.downloads.clone();
    state::runtime().spawn(async move {
        if let Err(e) = downloads.process_queue().await {
            tracing::warn!(error = %e, "download queue stopped");
        }
    });
}

/// The play event for a finished listen, or None if nothing was heard.
/// `completed`: ended, or stopped within 5 s of the end. `skipped`: not
/// completed and under 30 s heard.
#[cfg(test)]
pub(crate) fn play_event_for(
    l: &Listen,
    ended: bool,
    private: bool,
    device: st::DeviceId,
) -> Option<st::PlayEvent> {
    play_event_with_rule(l, ended, private, device, PlayCountRule::DEFAULT)
}

/// Same, with the "when a play counts" rule (below it = saved as a skip).
pub(crate) fn play_event_with_rule(
    l: &Listen,
    ended: bool,
    private: bool,
    device: st::DeviceId,
    rule: PlayCountRule,
) -> Option<st::PlayEvent> {
    // Nothing heard: no play. (An "ended" with nothing heard is a stream
    // that failed to open, not a finished song.)
    if l.listened_ms == 0 {
        return None;
    }
    let near_end = l
        .duration_ms
        .is_some_and(|d| d > 0 && l.last_position_ms + COMPLETE_MARGIN_MS >= d);
    let completed = ended || near_end;
    let skipped = !completed && !rule.met(l.listened_ms, l.duration_ms);
    let tz_offset_min = chrono::Local::now().offset().local_minus_utc() / 60;
    Some(st::PlayEvent {
        id: st::SereneId::new(),
        track_id: l.track_id.clone(),
        device_id: device,
        started_at: l.started_at,
        seconds_played: u32::try_from(l.listened_ms / 1000).unwrap_or(u32::MAX),
        track_duration_ms: l.duration_ms,
        completed,
        skipped,
        private,
        context_type: l.context.as_ref().map(|c| c.context_type),
        context_id: l.context.as_ref().and_then(|c| c.context_id.clone()),
        plugin_id: l.plugin_id.clone(),
        tz_offset_min,
    })
}

// ===========================================================================
// Reports from the Flutter player
// ===========================================================================

/// The Flutter player reports its state and position: call about every 5 s
/// while playing and on every change (play, pause, seek, ended, error).
/// `Ended` moves to the next song (or stops at the end / for the sleep
/// timer); `Error` tries another stream. Used by: the player service.
pub async fn report_player_state(
    status: PlayerStatus,
    position_ms: i64,
    duration_ms: Option<i64>,
) -> anyhow::Result<()> {
    let core = state::core()?;
    let pos = u(position_ms);
    let playing = status == PlayerStatus::Playing;
    let mut now_counts: Option<st::SereneId> = None;
    {
        let mut heard = false;
        let mut p = core.player.lock();
        if let Some(l) = p.listen.as_mut() {
            if (playing || status == PlayerStatus::Ended) && pos > l.last_position_ms {
                let delta = pos - l.last_position_ms;
                if delta <= MAX_REPORT_GAP_MS {
                    l.listened_ms += delta;
                    heard = true;
                }
            }
            l.last_position_ms = pos;
            if l.duration_ms.is_none() {
                l.duration_ms = duration_ms.map(u).filter(|d| *d > 0);
            }
            // The first time the play counts, the relay may keep the song.
            if !l.relay_told && serene_downloads::play_counts(l.listened_ms, l.duration_ms) {
                l.relay_told = true;
                now_counts = Some(l.track_id.clone());
            }
        }
        if heard {
            p.unplayable_in_a_row = 0;
        }
        // What the user wants: playing, or paused part-way. (A pause at 0
        // while a stream fails to open is not the user's pause.)
        if playing {
            p.playing = true;
        } else if status == PlayerStatus::Paused && pos > 0 {
            p.playing = false;
        }
    }
    if let Some(id) = now_counts {
        core.services.downloads.relay_mark_counted(&id);
    }
    core.services.queue.set_position(pos);
    // Which song the report is about: while it waits its turn, the person's
    // tap may load another one, which must not be skipped for it.
    let about = || {
        let listen = core.player.lock().listen.as_ref().map(|l| l.started_at);
        (core.play_requests.load(Ordering::SeqCst), listen)
    };
    let reported = about();
    match status {
        PlayerStatus::Ended | PlayerStatus::Error => {
            let _guard = core.player_lock.lock().await;
            if about() != reported {
                tracing::info!(?status, "the song changed meanwhile: report ignored");
                return Ok(());
            }
            if status == PlayerStatus::Ended {
                on_track_ended(&core).await
            } else {
                retry_stream(&core).await
            }
        }
        _ => {
            let last_saved = core.player.lock().last_saved_position_ms;
            if status == PlayerStatus::Paused {
                save_state(&core).await;
            } else if pos.abs_diff(last_saved) >= SAVE_EVERY_MS {
                save_place(&core).await;
            }
            if playing {
                refresh_if_expiring(&core).await;
            }
            Ok(())
        }
    }
}

async fn on_track_ended(core: &Arc<Core>) -> anyhow::Result<()> {
    crate::moments::steer::forget_skips(core);
    finish_listen(core, true).await;
    let stop_here = {
        let mut p = core.player.lock();
        let stop = p.sleep.as_ref().is_some_and(|s| s.end_of_track);
        if stop {
            p.sleep = None;
        }
        stop
    };
    // "Repeat this song N times": play the same song again.
    if !stop_here {
        let again = {
            let mut p = core.player.lock();
            match p.repeat_remaining {
                Some(n) if n > 0 => {
                    p.repeat_remaining = (n > 1).then_some(n - 1);
                    true
                }
                _ => false,
            }
        };
        if again {
            return begin_current(core, None, true).await;
        }
    }
    let mut next = core.services.queue.next();
    if next.is_none() && continue_with_similar(core).await {
        next = core.services.queue.next();
    }
    emit_queue(core);
    if stop_here {
        core.emit(update(PlaybackUpdateKind::Pause));
        core.emit(update(PlaybackUpdateKind::SleepTimer));
    }
    match next {
        Some(_) => begin_current(core, None, !stop_here).await,
        None => {
            end_of_queue(core);
            save_state(core).await;
            Ok(())
        }
    }
}

/// Device setting (written by Settings > Playback): keep playing similar
/// songs when the queue ends. On unless set to false.
pub(crate) const KEEP_SIMILAR_KEY: &str = "keep_playing_similar";

/// Is "keep playing similar songs" on? (On unless set to false.)
async fn keep_similar_on(s: &st::traits::Services) -> bool {
    match s.library.device_setting(KEEP_SIMILAR_KEY).await {
        Ok(Some(v)) => v != serde_json::Value::Bool(false) && v.as_str() != Some("false"),
        _ => true,
    }
}

/// The queue ran out: if "keep playing similar songs" is on, add smart
/// radio songs based on the last song. Returns true if songs were added.
async fn continue_with_similar(core: &Arc<Core>) -> bool {
    let s = &core.services;
    if !keep_similar_on(s).await {
        return false;
    }
    let q = s.queue.state();
    let Some(seed) = q.items.last().map(|i| i.track_id.clone()) else {
        return false;
    };
    let mut exclude: Vec<st::SereneId> = q.items.iter().map(|i| i.track_id.clone()).collect();
    exclude.extend(q.history.iter().cloned());
    match s
        .mixes
        .radio(&st::RadioSeed::Track(seed), &exclude, RADIO_BATCH)
        .await
    {
        Ok(tracks) if !tracks.is_empty() => {
            // Not an artist the person had enough of today.
            let tracks = crate::moments::tidy_radio(core, tracks).await;
            tracing::info!(n = tracks.len(), "queue ended: keep playing similar songs");
            let any = !tracks.is_empty();
            s.queue
                .append_radio(tracks.into_iter().map(|t| t.id).collect());
            any
        }
        Ok(_) => false,
        Err(e) => {
            tracing::debug!(error = %e, "keep playing similar failed");
            false
        }
    }
}

/// Plugins may keep the link they last resolved for a song (serene-dlp does,
/// under `stream:<source id>:<quality>`, for up to two hours). After a stall,
/// a drop or a stream error that link is the suspect, so it is thrown away:
/// the next resolve asks the source again, and may well pick the same source
/// with a new link. Errors only log.
pub(crate) async fn drop_cached_stream(
    store: &dyn st::traits::PluginStore,
    stream: &st::ResolvedStream,
) {
    if stream.origin != st::StreamOrigin::Remote {
        return;
    }
    for q in ["low", "normal", "high", "lossless"] {
        let key = format!("stream:{}:{q}", stream.source_ref);
        if let Err(e) = store.cache_delete(&stream.plugin_id, &key).await {
            tracing::debug!(error = %e, "could not drop the cached stream link");
        }
    }
}

/// How long a refused link may hold up the song while another is looked up.
const NEW_LINK_WAIT: Duration = Duration::from_secs(5);

/// The address the player opens for `stream`. A link its source refuses is
/// replaced here, before the player tries it: the same source is asked for a
/// new link, then the other sources. (The refused link used to be opened
/// anyway, and the song started 8 to 14 s late.)
pub(crate) async fn open_relay(core: &Arc<Core>, stream: st::ResolvedStream) -> st::Result<String> {
    let s = &core.services;
    let first = s.downloads.relay_url(&stream).await?;
    if !s.downloads.take_refused_link(&stream.track_id) {
        return Ok(first);
    }
    let _loading = core.song_load();
    let replaced = async {
        let track = s.catalog.track(&stream.track_id).await.ok()??;
        let mut old = stream.clone();
        let mut refused = Vec::new();
        for _ in 0..2 {
            drop_cached_stream(s.plugin_store.as_ref(), &old).await;
            core.prepared.lock().remove(&track.id);
            // First any source (the same one has a new link ready), then not
            // the ones that refused.
            let new = if refused.is_empty() {
                s.matcher.resolve(&track, stream.quality).await
            } else {
                let q = stream.quality;
                s.matcher.resolve_excluding(&track, q, &refused).await
            }
            .ok()?;
            let url = s.downloads.relay_url(&new).await.ok()?;
            if !s.downloads.take_refused_link(&track.id) {
                return Some((new, url));
            }
            refused.push((new.plugin_id.clone(), new.source_ref.clone()));
            old = new;
        }
        None
    };
    let Ok(Some((new, url))) = tokio::time::timeout(NEW_LINK_WAIT, replaced).await else {
        tracing::warn!(track = %stream.track_id, "link refused, no other in time");
        return Ok(first); // the player reports it and the core looks further
    };
    tracing::info!(track = %new.track_id, plugin = %new.plugin_id, "link refused, playing another");
    let mut p = core.player.lock();
    if let Some(cur) = p
        .current_stream
        .as_mut()
        .filter(|c| c.track_id == new.track_id)
    {
        *cur = new;
    }
    Ok(url)
}

/// Smallest file that can be a whole song (anything under this is a stub).
const MIN_PHONE_COPY_BYTES: u64 = 64 * 1024;

/// Is a phone copy of this size sound? Over 64 KiB and, when the expected
/// size is known, within 1 % of it.
pub(crate) fn phone_copy_size_ok(len: u64, total: Option<u64>) -> bool {
    if len <= MIN_PHONE_COPY_BYTES {
        return false;
    }
    match total {
        Some(t) if t > 0 => len.abs_diff(t).saturating_mul(100) <= t,
        _ => true,
    }
}

/// The device path in a `file://` URL (percent-decoded; a Windows drive
/// path like `file:///C:/x` loses the leading slash).
pub(crate) fn file_url_path(url: &str) -> Option<std::path::PathBuf> {
    let rest = url.strip_prefix("file://")?;
    let bytes = rest.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Some(v) = std::str::from_utf8(&bytes[i + 1..i + 3])
                .ok()
                .and_then(|h| u8::from_str_radix(h, 16).ok())
            {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    let mut path = String::from_utf8(out).ok()?;
    let b = path.as_bytes();
    if b.len() > 2 && b[0] == b'/' && b[2] == b':' && b[1].is_ascii_alphabetic() {
        path.remove(0);
    }
    Some(path.into())
}

/// Does the phone copy this stream points at exist with a sensible size?
async fn phone_copy_is_sound(core: &Core, stream: &st::ResolvedStream) -> bool {
    let Some(path) = file_url_path(&stream.url) else {
        return false;
    };
    let Ok(meta) = tokio::fs::metadata(&path).await else {
        return false;
    };
    if !meta.is_file() {
        return false;
    }
    let total = match core
        .services
        .downloads
        .list(Some(st::DownloadStatus::Done))
        .await
    {
        Ok(rows) => rows
            .into_iter()
            .find(|d| d.track_id == stream.track_id)
            .and_then(|d| d.bytes_total),
        Err(_) => None,
    };
    phone_copy_size_ok(meta.len(), total)
}

/// Other streams tried for one song after the player fails to open one.
const MAX_STREAM_RETRIES: usize = 3;

/// The player couldn't open or play the stream: ask the matcher for another
/// one (never the ones that failed, other sources first) and send
/// `StreamRefreshed` with the position to resume at. When nothing else
/// works, report it and move on to the next song instead of stopping.
async fn retry_stream(core: &Arc<Core>) -> anyhow::Result<()> {
    let s = &core.services;
    let Some(item) = s.queue.current() else {
        return Ok(());
    };
    let Some(track) = s.catalog.track(&item.track_id).await? else {
        return Ok(());
    };
    // A phone copy that failed once is tried once more before going online
    // (the error is often a side file or a brief hiccup, not the copy), when
    // the file is really there and the right size. It counts as a failure
    // but is not excluded yet. A missing, empty or short file goes online at
    // once, as does a second failure.
    {
        let (cur, tried, failures, autoplay, position) = {
            let p = core.player.lock();
            (
                p.current_stream.clone().filter(|c| c.track_id == track.id),
                p.local_retried.clone(),
                p.stream_failures + 1,
                p.playing,
                p.listen.as_ref().map(|l| l.last_position_ms).unwrap_or(0),
            )
        };
        if let Some(cur) = cur.filter(|c| {
            matches!(
                c.origin,
                st::StreamOrigin::Downloaded | st::StreamOrigin::LocalFile
            ) && !tried.contains(&(c.plugin_id.clone(), c.source_ref.clone()))
        }) {
            if failures <= MAX_STREAM_RETRIES && phone_copy_is_sound(core, &cur).await {
                tracing::warn!(track = %track.id, "phone copy failed to play: trying the same file once more");
                {
                    let mut p = core.player.lock();
                    p.local_retried
                        .push((cur.plugin_id.clone(), cur.source_ref.clone()));
                    p.stream_failures = failures;
                }
                core.emit(PlaybackUpdate {
                    stream: Some(cur.into()),
                    position_ms: Some(convert::i(position)),
                    autoplay,
                    ..update(PlaybackUpdateKind::StreamRefreshed)
                });
                return Ok(());
            }
        }
    }
    // The player says only "I couldn't play it", not why. When the internet
    // can't be reached (Wi-Fi with no internet; no probe gets through, one
    // of them the stream's own host) it is the connection's fault: keep the
    // song and position, change no counter and blame no stream. The app asks
    // again (`resume_playback`) with its backoff when the connection is back.
    // The app's own network flag is not trusted alone: it can be "none" for
    // a moment after a network switch while the phone is in fact online.
    let network = *core.network.read();
    let probe_hosts: Vec<String> = core
        .player
        .lock()
        .current_stream
        .as_ref()
        .filter(|c| c.origin == st::StreamOrigin::Remote)
        .and_then(|c| host_port(&c.url))
        .into_iter()
        .collect();
    // A phone copy needs no internet: its failure is never the connection's,
    // so it goes on to another source or the next song instead of waiting.
    let playing_local = core.player.lock().current_stream.as_ref().is_some_and(|c| {
        c.track_id == track.id
            && matches!(
                c.origin,
                st::StreamOrigin::Downloaded | st::StreamOrigin::LocalFile
            )
    });
    if !playing_local && internet_is_out(&probe_hosts).await {
        tracing::warn!(track = %track.id, ?network, "player error with no internet: waiting, not skipping");
        tell_waiting(core);
        return Ok(());
    }
    // Skip counter: only definite failures count (the internet is reachable
    // yet the player can't open the stream, or the source says it can't play
    // the song). A network-class failure neither adds to the count nor resets
    // it, so interleaved drops can't cause a skip and can't hide a bad song.
    // The new count and the failed stream are stored only once we know this
    // failure was definite (see below).
    let (failed, failures, autoplay, position) = {
        let p = core.player.lock();
        let mut failed = p.failed_streams.clone();
        if let Some(cur) = p.current_stream.as_ref().filter(|c| c.track_id == track.id) {
            let pair = (cur.plugin_id.clone(), cur.source_ref.clone());
            if !failed.contains(&pair) {
                failed.push(pair);
            }
        }
        let pos = p.listen.as_ref().map(|l| l.last_position_ms).unwrap_or(0);
        (failed, p.stream_failures + 1, p.playing, pos)
    };
    tracing::warn!(track = %track.id, failed = failed.len(), "stream failed to play, trying another");
    let stale = core.player.lock().current_stream.clone();
    if let Some(stale) = stale.filter(|c| c.track_id == track.id) {
        drop_cached_stream(s.plugin_store.as_ref(), &stale).await;
    }
    // Past the limit the song is skipped, unless the source can't even be
    // asked because of the connection: then it waits like any other drop.
    let over_limit = failures > MAX_STREAM_RETRIES;
    let started = std::time::Instant::now();
    let quality = core.stream_quality();
    // A failed or half-made prepared entry must never be reused here.
    core.prepared.lock().remove(&track.id);
    // Hand the new stream to the player at the saved position.
    let refresh = |stream: st::ResolvedStream, failed: Vec<(String, String)>| {
        {
            let mut p = core.player.lock();
            p.failed_streams = failed;
            p.stream_failures = failures;
            if let Some(l) = p.listen.as_mut() {
                l.plugin_id = Some(stream.plugin_id.clone());
            }
            p.current_stream = Some(stream.clone());
        }
        core.emit(PlaybackUpdate {
            stream: Some(stream.into()),
            position_ms: Some(convert::i(position)),
            autoplay,
            ..update(PlaybackUpdateKind::StreamRefreshed)
        });
    };
    let _loading = core.song_load();
    let err = match s.matcher.resolve_excluding(&track, quality, &failed).await {
        Ok(_) if over_limit => {
            return skip_after_failure(core, &track.title, autoplay).await;
        }
        Ok(stream) => {
            tracing::info!(
                ms = started.elapsed().as_millis() as u64,
                plugin = %stream.plugin_id,
                path = "other source",
                "fallback stream ready"
            );
            refresh(stream, failed);
            return Ok(());
        }
        Err(e) => e,
    };
    if failure_is_network(&err, network).await {
        // The connection dropped: keep the song and position; the app
        // waits and asks again (`resume_playback`) when it is back.
        tracing::warn!(track = %track.id, error = %err, app_says = ?network, "no connection: waiting, not skipping");
        tell_waiting(core);
        return Ok(());
    }
    if over_limit {
        tracing::info!(track = %track.id, error = %err, path = "over the limit", ms = started.elapsed().as_millis() as u64, "skipping");
        help_with_match(core, &track, &err, autoplay);
        return skip_after_failure(core, &track.title, autoplay).await;
    }
    // No other source (for instance only one is installed): ask again with
    // no exclusions. The cached link was dropped above, so the source gives
    // a new one. Only a failure of this fresh resolve skips the song.
    match s.matcher.resolve(&track, quality).await {
        Ok(stream) => {
            tracing::info!(
                ms = started.elapsed().as_millis() as u64,
                plugin = %stream.plugin_id,
                path = "fresh resolve",
                "fallback stream ready"
            );
            refresh(stream, failed);
            Ok(())
        }
        Err(e) if failure_is_network(&e, network).await => {
            tracing::warn!(track = %track.id, error = %e, app_says = ?network, "no connection: waiting, not skipping");
            tell_waiting(core);
            Ok(())
        }
        Err(e) => {
            tracing::info!(track = %track.id, error = %e, path = "fresh resolve failed", ms = started.elapsed().as_millis() as u64, "skipping");
            help_with_match(core, &track, &e, autoplay);
            skip_after_failure(core, &track.title, autoplay).await
        }
    }
}

/// After this many songs in a row that no source could play, the music stops
/// and says why, instead of running through the whole queue.
const MAX_UNPLAYABLE_IN_A_ROW: usize = 3;
/// The text shown then.
pub(crate) const SOURCES_REFUSE: &str = "Your music sources aren't giving songs right now. Turn on another source in Settings, or try again later.";

/// The current song can't be played by any source: go to the next one.
async fn skip_after_failure(core: &Arc<Core>, title: &str, autoplay: bool) -> anyhow::Result<()> {
    finish_listen(core, false).await;
    let in_a_row = {
        let mut p = core.player.lock();
        p.unplayable_in_a_row += 1;
        p.unplayable_in_a_row
    };
    if in_a_row >= MAX_UNPLAYABLE_IN_A_ROW {
        tracing::warn!(in_a_row, "no source plays anything: stopping");
        {
            let mut p = core.player.lock();
            p.unplayable_in_a_row = 0;
            p.playing = false;
        }
        emit_error(core, SOURCES_REFUSE.into());
        end_of_queue(core);
        save_state(core).await;
        return Ok(());
    }
    emit_error(core, skipped_message(title));
    if core.services.queue.skip_next().is_none() {
        end_of_queue(core);
        save_state(core).await;
        return Ok(());
    }
    emit_queue(core);
    begin_current(core, None, autoplay).await
}

fn swap_stream(core: &Core, stream: st::ResolvedStream) {
    {
        let mut p = core.player.lock();
        if let Some(l) = p.listen.as_mut() {
            l.plugin_id = Some(stream.plugin_id.clone());
        }
        p.current_stream = Some(stream.clone());
    }
    core.emit(PlaybackUpdate {
        stream: Some(stream.into()),
        ..update(PlaybackUpdateKind::StreamRefreshed)
    });
}

async fn refresh_if_expiring(core: &Core) {
    let current = core.player.lock().current_stream.clone();
    let Some(stream) = current else { return };
    if !stream.expires_within(st::now_ms(), EXPIRY_MARGIN_MS) {
        return;
    }
    match core
        .services
        .matcher
        .refresh_if_expiring(&stream, EXPIRY_MARGIN_MS)
        .await
    {
        Ok(fresh) if fresh.url != stream.url || fresh.expires_at != stream.expires_at => {
            swap_stream(core, fresh)
        }
        Ok(_) => {}
        Err(e) => tracing::warn!(error = %e, "stream refresh failed"),
    }
}

// ===========================================================================
// Queue control
// ===========================================================================

/// The user pressed next. Returns the queue. Used by: player controls, media buttons.
pub async fn skip_next() -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.lock_for_tap().await;
    let left = {
        let mut p = core.player.lock();
        p.repeat_remaining = None;
        p.listen
            .as_ref()
            .map(|l| (l.started_at, l.last_position_ms))
    };
    finish_listen(&core, false).await;
    let mut moved = core.services.queue.skip_next();
    if moved.is_none() && continue_with_similar(&core).await {
        moved = core.services.queue.skip_next();
    }
    if moved.is_some() {
        stash_current_stream(&core);
        // Two quick skips in the Play button's set change direction, in a task
        // of its own that waits for this skip to be done.
        crate::moments::steer::on_skip(&core, left.map(|l| l.0), left.map_or(0, |l| l.1));
    }
    emit_queue(&core);
    match moved {
        Some(_) => {
            announce_changing(&core).await;
            begin_current(&core, None, true).await?
        }
        None => {
            end_of_queue(&core);
            save_state(&core).await;
        }
    }
    Ok(core.services.queue.state().into())
}

/// The user pressed previous: restarts the song if more than 3 s in
/// (`position_ms`), otherwise goes to the previous song. Returns the queue.
/// Used by: player controls, media buttons.
pub async fn skip_previous(position_ms: i64) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.lock_for_tap().await;
    finish_listen(&core, false).await;
    let index_before = core.services.queue.state().index;
    let moved = core.services.queue.previous(u(position_ms));
    let after = core.services.queue.state();
    let changed_song = after.index != index_before;
    tracing::info!(
        position_ms,
        from = index_before,
        to = after.index,
        songs = after.items.len(),
        repeat = ?after.repeat,
        "previous"
    );
    emit_queue(&core);
    if moved.is_some() {
        if changed_song {
            stash_current_stream(&core);
            announce_changing(&core).await;
        }
        begin_current(&core, None, true).await?;
    }
    Ok(core.services.queue.state().into())
}

/// Jump to a song in the queue by its index in `QueueState.items`. Returns
/// the queue. Used by: Queue screen (tap a song).
pub async fn skip_to(index: u32) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let in_queue = |len: usize| {
        anyhow::ensure!(
            (index as usize) < len,
            "invalid input: queue index {index} is past the end of {len} songs"
        );
        Ok(())
    };
    in_queue(core.services.queue.state().items.len())?;
    let _guard = core.lock_for_tap().await;
    in_queue(core.services.queue.state().items.len())?;
    core.player.lock().repeat_remaining = None;
    finish_listen(&core, false).await;
    stash_current_stream(&core);
    core.services.queue.skip_to(index as usize);
    emit_queue(&core);
    announce_changing(&core).await;
    begin_current(&core, None, true).await?;
    Ok(core.services.queue.state().into())
}

/// Run a queue edit that doesn't change the current song: send the new
/// queue, re-preload (the next song may have changed) and save.
async fn after_queue_edit(core: &Arc<Core>) -> QueueState {
    emit_queue(core);
    preload(core).await;
    save_state(core).await;
    core.services.queue.state().into()
}

/// Did the person put this song in the queue ("play next", "add to queue")?
pub(crate) fn is_queued_by_person(origin: st::QueueOrigin) -> bool {
    matches!(origin, st::QueueOrigin::PlayNext | st::QueueOrigin::User)
}

/// Replace the coming songs, except the ones the person queued, with `ids`.
/// The current song plays on untouched. False (and nothing changed) when the
/// queue is no longer the one that had `uid` in it: the person started
/// something else meanwhile.
pub(crate) async fn replace_coming(core: &Arc<Core>, uid: &str, ids: Vec<st::SereneId>) -> bool {
    let _guard = core.player_lock.lock().await;
    // Read before anything changes: a tap from here on stops the preload.
    let seen = core.play_requests.load(Ordering::SeqCst);
    let queue = &core.services.queue;
    let q = queue.state();
    if !q.items.iter().any(|i| i.uid == uid) {
        return false;
    }
    let mut taken: Vec<st::SereneId> = q
        .current()
        .map(|i| i.track_id.clone())
        .into_iter()
        .collect();
    for item in q.items.iter().skip(q.index + 1) {
        if is_queued_by_person(item.origin) {
            taken.push(item.track_id.clone());
        } else {
            queue.remove(&item.uid);
        }
    }
    queue.append_radio(ids.into_iter().filter(|i| !taken.contains(i)).collect());
    emit_queue(core);
    // Like any queue edit, but a quick tap never waits for the next song's
    // stream: that tap prepares its own.
    tokio::select! {
        _ = preload(core) => {}
        _ = core.newer_play_request(seen) => {}
    }
    save_state(core).await;
    true
}

/// Test hook: what the AI's look at unsure matches answers (0 = ask it,
/// 1 = it chose one).
#[cfg(test)]
pub(crate) static MATCH_HELP_OVERRIDE: std::sync::atomic::AtomicU8 =
    std::sync::atomic::AtomicU8::new(0);

async fn ask_for_match(core: &Core, track: &st::Track) -> anyhow::Result<bool> {
    #[cfg(test)]
    if MATCH_HELP_OVERRIDE.swap(0, Ordering::SeqCst) == 1 {
        return Ok(true);
    }
    crate::ai::ask::choose_match(&core.services, track).await
}

/// No source could play `track` although the internet works: let the AI (when
/// the person has keys) choose between matches Serene was unsure of, in the
/// background. The skip goes on as usual. If a match was chosen and the song
/// is still the current one and silent, it is started once more. It can't go
/// round in circles: the AI is asked once per song.
fn help_with_match(core: &Arc<Core>, track: &st::Track, e: &st::SereneError, autoplay: bool) {
    if !matches!(e, st::SereneError::NoStream(_)) {
        return;
    }
    let (core, track) = (core.clone(), track.clone());
    let e = st::SereneError::NoStream(track.title.clone());
    state::runtime().spawn(async move {
        // A phone copy can fail while offline: that says nothing about the
        // sources, and would use up the one question.
        let network = *core.network.read();
        if failure_is_network(&e, network).await {
            return;
        }
        match ask_for_match(&core, &track).await {
            Ok(true) => {}
            Ok(false) => return offer_choices(&core, &track).await,
            Err(e) => {
                tracing::debug!(track = %track.id, error = %e, "asking the AI for a match failed");
                return offer_choices(&core, &track).await;
            }
        }
        tracing::info!(track = %track.id, "a match was chosen for a song no source could play");
        core.prepared.lock().remove(&track.id);
        let _guard = core.player_lock.lock().await;
        let current = core
            .services
            .queue
            .current()
            .is_some_and(|i| i.track_id == track.id);
        // A song that failed has no stream; one that plays after all has.
        let silent = core.player.lock().current_stream.is_none();
        if current && silent {
            if let Err(e) = begin_current(&core, None, autoplay).await {
                tracing::info!(track = %track.id, error = %e, "the chosen match did not play either");
            }
        }
    });
}

/// Nothing was sure enough to play: when some uploads may still be the song,
/// tell the app, so the person can choose.
async fn offer_choices(core: &Core, track: &st::Track) {
    let s = &core.services;
    // Their own choice did not play: they know the list already.
    if !matches!(s.library.stream_pick(&track.id).await, Ok(None)) {
        return;
    }
    let found = match s.matcher.candidates(track).await {
        Ok(list) => list.iter().any(|c| c.score >= CHOICE_MIN),
        Err(e) => {
            tracing::debug!(track = %track.id, error = %e, "looking for choices failed");
            false
        }
    };
    if found {
        tracing::info!(track = %track.id, "uploads that may be the song are offered");
        core.emit(PlaybackUpdate {
            track: Some(track.clone().into()),
            ..update(PlaybackUpdateKind::Choices)
        });
    }
}

/// An upload scoring less is another song: not worth offering.
const CHOICE_MIN: f32 = 0.35;

/// Play these songs right after the current one (after earlier "play next"
/// songs). If nothing is playing, starts playing them. Used by: song menu "Play next".
pub async fn play_next(track_ids: Vec<String>) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    if core.services.queue.current().is_none() {
        check_playable(track_ids.len(), 0)?;
        core.note_play_request(); // a tap on a song, not an edit of the queue
        return play_ids(&core, convert::ids(track_ids), 0, None, false).await;
    }
    core.services.queue.play_next(convert::ids(track_ids));
    Ok(after_queue_edit(&core).await)
}

/// Add songs to the end of your queue (before the rest of the album/playlist).
/// If nothing is playing, starts playing them. Used by: song menu "Add to queue".
pub async fn add_to_queue(track_ids: Vec<String>) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    if core.services.queue.current().is_none() {
        check_playable(track_ids.len(), 0)?;
        core.note_play_request(); // a tap on a song, not an edit of the queue
        return play_ids(&core, convert::ids(track_ids), 0, None, false).await;
    }
    core.services.queue.add_to_queue(convert::ids(track_ids));
    Ok(after_queue_edit(&core).await)
}

/// Remove one queue entry by `uid` (not the current song). Used by: Queue screen (swipe).
pub async fn remove_from_queue(uid: String) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    if core.services.queue.current().is_some_and(|c| c.uid == uid) {
        anyhow::bail!("invalid input: can't remove the song that is playing; skip it instead");
    }
    core.services.queue.remove(&uid);
    Ok(after_queue_edit(&core).await)
}

/// Move one queue entry to `to_index` in `QueueState.items`. Used by: Queue screen (drag).
pub async fn move_in_queue(uid: String, to_index: u32) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    core.services.queue.move_item(&uid, to_index as usize);
    Ok(after_queue_edit(&core).await)
}

/// Remove everything after the current song. Used by: Queue screen "Clear".
pub async fn clear_upcoming() -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    core.services.queue.clear_upcoming();
    Ok(after_queue_edit(&core).await)
}

/// Shuffle on/off (the current song keeps playing). Used by: shuffle button.
pub async fn set_shuffle(on: bool) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    core.services.queue.set_shuffle(on);
    Ok(after_queue_edit(&core).await)
}

/// Repeat off / all / one. Used by: repeat button.
pub async fn set_repeat(mode: RepeatMode) -> anyhow::Result<QueueState> {
    let core = state::core()?;
    let _guard = core.player_lock.lock().await;
    core.services.queue.set_repeat(mode.into());
    Ok(after_queue_edit(&core).await)
}

/// The queue as it is now. Used by: mini player, Now Playing.
pub async fn queue_state() -> anyhow::Result<QueueState> {
    Ok(state::services()?.queue.state().into())
}

/// The queue with song details: current song and up to `limit` upcoming
/// (0 = 100). Used by: Queue screen.
pub async fn queue_view(limit: u32) -> anyhow::Result<QueueView> {
    let s = state::services()?;
    let limit = if limit == 0 { 100 } else { limit as usize };
    let q = s.queue.state();
    let current = s.queue.current();
    let upcoming = s.queue.upcoming(limit);
    let mut ids: Vec<st::SereneId> = upcoming.iter().map(|i| i.track_id.clone()).collect();
    if let Some(c) = &current {
        ids.push(c.track_id.clone());
    }
    let tracks = s.library.tracks(&ids).await?;
    let find = |item: &st::QueueItem| {
        tracks
            .iter()
            .find(|t| t.id == item.track_id)
            .map(|t| QueueEntry {
                uid: item.uid.clone(),
                origin: item.origin.into(),
                track: t.clone().into(),
            })
    };
    Ok(QueueView {
        state: q.into(),
        current: current.as_ref().and_then(find),
        upcoming: upcoming.iter().filter_map(find).collect(),
    })
}

// ===========================================================================
// Streams and "switch source"
// ===========================================================================

/// The stream of the current song (resolving it if needed). None when the
/// queue is empty. Used by: the player service after a restart.
pub async fn current_stream() -> anyhow::Result<Option<ResolvedStream>> {
    let core = state::core()?;
    if let Some(stream) = core.player.lock().current_stream.clone() {
        return Ok(Some(stream.into()));
    }
    state::wait_plugins_ready(&core).await;
    let s = &core.services;
    let Some(item) = s.queue.current() else {
        return Ok(None);
    };
    let Some(track) = s.catalog.track(&item.track_id).await? else {
        return Ok(None);
    };
    let stream = s.matcher.resolve(&track, core.stream_quality()).await?;
    core.player.lock().current_stream = Some(stream.clone());
    Ok(Some(stream.into()))
}

/// The stream of the next song, for preloading. None at the end of the queue.
/// Used by: the player service (gapless).
pub async fn next_stream() -> anyhow::Result<Option<ResolvedStream>> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let s = &core.services;
    let Some(item) = s.queue.peek_next() else {
        return Ok(None);
    };
    let Some(track) = s.catalog.track(&item.track_id).await? else {
        return Ok(None);
    };
    Ok(Some(prepared_stream(&core, &track).await?.into()))
}

/// Every version of a song the sources can play, best match first; the
/// saved pick has `picked = true`. Used by: "Switch source" sheet.
pub async fn stream_candidates(track_id: String) -> anyhow::Result<Vec<StreamCandidate>> {
    let s = state::services_with_plugins().await?;
    let track = s
        .catalog
        .track(&id(&track_id))
        .await?
        .ok_or_else(|| not_found("song", &track_id))?;
    let core = state::core()?;
    let now = core.player.lock().current_stream.clone();
    let mut out: Vec<StreamCandidate> = convert::vec(s.matcher.candidates(&track).await?);
    mark_playing(&mut out, now.as_ref());
    Ok(out)
}

/// Tick the version the player has open now (same song, same source and id).
pub(crate) fn mark_playing(list: &mut [StreamCandidate], now: Option<&st::ResolvedStream>) {
    let Some(now) = now else { return };
    for c in list.iter_mut() {
        c.playing = c.track_id == now.track_id.0
            && c.plugin_id == now.plugin_id
            && c.source_ref == now.source_ref;
    }
}

/// Always play this version of the song (saved and synced). If the song is
/// playing, the player gets `StreamRefreshed` to switch at the same position.
/// Used by: "Switch source" sheet.
pub async fn pick_stream(
    track_id: String,
    plugin_id: String,
    source_ref: String,
) -> anyhow::Result<()> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let s = &core.services;
    let track = s
        .catalog
        .track(&id(&track_id))
        .await?
        .ok_or_else(|| not_found("song", &track_id))?;
    let candidates = s.matcher.candidates(&track).await?;
    let candidate = candidates
        .into_iter()
        .find(|c| c.plugin_id == plugin_id && c.source_ref == source_ref)
        .ok_or_else(|| not_found("source for this song", &format!("{plugin_id}/{source_ref}")))?;
    s.matcher.pick(&candidate).await?;
    core.prepared.lock().remove(&track.id);
    core.sync_soon();
    switch_if_current(&core, &track).await
}

/// Forget the saved version; the best match is used again. Used by: "Switch source" sheet.
pub async fn clear_stream_pick(track_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    let s = &core.services;
    s.matcher.clear_pick(&id(&track_id)).await?;
    core.prepared.lock().remove(&id(&track_id));
    core.sync_soon();
    let Some(track) = s.catalog.track(&id(&track_id)).await? else {
        return Ok(());
    };
    switch_if_current(&core, &track).await
}

async fn switch_if_current(core: &Arc<Core>, track: &st::Track) -> anyhow::Result<()> {
    let _guard = core.player_lock.lock().await;
    if core
        .services
        .queue
        .current()
        .is_some_and(|c| c.track_id == track.id)
    {
        // It had not played at all: start it.
        if core.player.lock().current_stream.is_none() {
            return begin_current(core, None, true).await;
        }
        let stream = core
            .services
            .matcher
            .resolve(track, core.stream_quality())
            .await?;
        swap_stream(core, stream);
    }
    Ok(())
}

/// The uploads `track` may use changed: is there one to play? If it is the
/// current song, it starts again from that one; with none it is left as it is.
pub(crate) async fn use_other_upload(core: &Arc<Core>, track: &st::Track) -> anyhow::Result<bool> {
    core.prepared.lock().remove(&track.id);
    let _guard = core.player_lock.lock().await;
    let found = core
        .services
        .matcher
        .resolve(track, core.stream_quality())
        .await;
    match found {
        Ok(_) => {}
        Err(st::SereneError::NoStream(_)) => return Ok(false),
        Err(e) => return Err(e.into()),
    }
    let current = core.services.queue.current();
    if current.is_some_and(|c| c.track_id == track.id) {
        let playing = {
            let mut p = core.player.lock();
            // What was heard was not this song.
            p.listen = None;
            p.playing
        };
        begin_current(core, None, playing).await?;
    }
    Ok(true)
}

// ===========================================================================
// Private session and sleep timer
// ===========================================================================

/// Private session on/off: while on, listens don't count toward history,
/// stats or mixes. Lasts until turned off or the app is closed.
/// Used by: Settings / Now Playing menu "Private session".
pub async fn set_private_session(on: bool) -> anyhow::Result<()> {
    state::core()?.player.lock().private_session = on;
    Ok(())
}

/// true while a private session is on. Used by: private-session badge.
pub async fn is_private_session() -> anyhow::Result<bool> {
    Ok(state::core()?.player.lock().private_session)
}

fn cancel_sleep(core: &Core) {
    if let Some(old) = core.player.lock().sleep.take() {
        if let Some(task) = old.task {
            task.abort();
        }
    }
}

/// Stop playback after `minutes`, fading out over the last `fade_seconds`
/// (sends `SleepTimer` every second, `sleep_fading` during the fade, then
/// `Pause`). Replaces any running timer. Used by: Sleep timer sheet.
pub async fn set_sleep_timer(minutes: u32, fade_seconds: u32) -> anyhow::Result<()> {
    let core = state::core()?;
    if minutes == 0 {
        anyhow::bail!("invalid input: the sleep timer needs at least 1 minute");
    }
    cancel_sleep(&core);
    let total = Duration::from_secs(u64::from(minutes) * 60);
    let fade = Duration::from_secs(u64::from(fade_seconds)).min(total);
    let generation = SLEEP_GENERATION.fetch_add(1, Ordering::Relaxed);
    let ticker_core = core.clone();
    let task = state::runtime().spawn(async move {
        let end = tokio::time::Instant::now() + total;
        loop {
            let remaining = end.saturating_duration_since(tokio::time::Instant::now());
            if remaining.is_zero() {
                break;
            }
            ticker_core.emit(PlaybackUpdate {
                sleep_remaining_ms: Some(i64::try_from(remaining.as_millis()).unwrap_or(i64::MAX)),
                sleep_fading: remaining <= fade,
                ..update(PlaybackUpdateKind::SleepTimer)
            });
            tokio::time::sleep(remaining.min(Duration::from_secs(1))).await;
        }
        {
            let mut p = ticker_core.player.lock();
            if p.sleep.as_ref().is_some_and(|s| s.generation == generation) {
                p.sleep = None;
            }
        }
        ticker_core.emit(update(PlaybackUpdateKind::Pause));
        ticker_core.emit(update(PlaybackUpdateKind::SleepTimer));
    });
    core.player.lock().sleep = Some(SleepState {
        generation,
        end_of_track: false,
        task: Some(task),
    });
    Ok(())
}

/// Stop playback when the current song ends (the next song is loaded paused).
/// Replaces any running timer. Used by: Sleep timer sheet "End of song".
pub async fn set_sleep_timer_end_of_track() -> anyhow::Result<()> {
    let core = state::core()?;
    cancel_sleep(&core);
    let generation = SLEEP_GENERATION.fetch_add(1, Ordering::Relaxed);
    core.player.lock().sleep = Some(SleepState {
        generation,
        end_of_track: true,
        task: None,
    });
    core.emit(PlaybackUpdate {
        sleep_end_of_track: true,
        ..update(PlaybackUpdateKind::SleepTimer)
    });
    preload_again(&core);
    Ok(())
}

/// Cancel the sleep timer (sends `SleepTimer` with everything off; restore
/// the volume if it was fading). Used by: Sleep timer sheet.
pub async fn cancel_sleep_timer() -> anyhow::Result<()> {
    let core = state::core()?;
    cancel_sleep(&core);
    core.emit(update(PlaybackUpdateKind::SleepTimer));
    preload_again(&core);
    Ok(())
}

/// The song with its own cover, or its album's cover when it has none, so
/// the mini player never has to paint a stand-in disc for a song whose album
/// has art. A video-frame cover is replaced by a real album cover too.
pub(crate) async fn with_album_art(s: &st::traits::Services, mut track: st::Track) -> st::Track {
    let real = |u: &Option<String>| {
        u.as_deref().is_some_and(|u| {
            let u = u.to_ascii_lowercase();
            !((u.contains("ytimg.com/") && u.contains("/vi")) || u.contains("img.youtube.com/vi"))
        })
    };
    if real(&track.artwork_url) {
        return track;
    }
    if let Some(aid) = &track.album_id {
        if let Ok(Some(album)) = s.library.album(aid).await {
            if real(&album.artwork_url) {
                track.artwork_url = album.artwork_url;
            }
        }
    }
    track
}

/// Play the current song `n` more times, then move on (None or 0 turns it
/// off). Skipping, picking another song or starting a new queue also turns
/// it off. Used by: Now Playing "Repeat this song".
pub async fn set_repeat_count(n: Option<u32>) -> anyhow::Result<()> {
    let core = state::core()?;
    core.player.lock().repeat_remaining = n.filter(|n| *n > 0);
    preload_again(&core);
    Ok(())
}

/// How many more times the current song plays before the queue moves on; None
/// when that is off. Used by: queue screen, "Repeat this song".
pub async fn repeats_left() -> anyhow::Result<Option<u32>> {
    Ok(state::core()?.player.lock().repeat_remaining)
}

/// The songs the core would add when the queue ends (smart radio from the
/// last song), without adding them. Empty when "keep playing similar songs"
/// is off or nothing is queued. `limit` 0 = 10. Used by: Now Playing "Suggested".
pub async fn suggested_after_queue(limit: u32) -> anyhow::Result<Vec<Track>> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let s = &core.services;
    if !keep_similar_on(s).await {
        return Ok(Vec::new());
    }
    let q = s.queue.state();
    let Some(seed) = q.items.last().map(|i| i.track_id.clone()) else {
        return Ok(Vec::new());
    };
    let mut exclude: Vec<st::SereneId> = q.items.iter().map(|i| i.track_id.clone()).collect();
    exclude.extend(q.history.iter().cloned());
    let limit = if limit == 0 { 10 } else { limit };
    match s
        .mixes
        .radio(&st::RadioSeed::Track(seed), &exclude, limit)
        .await
    {
        Ok(tracks) => Ok(convert::vec(
            crate::moments::tidy_radio(&core, tracks).await,
        )),
        Err(e) => {
            tracing::debug!(error = %e, "suggested songs failed");
            Ok(Vec::new())
        }
    }
}

#[cfg(test)]
mod switch_source_tests {
    use super::*;

    fn cand(plugin: &str, source_ref: &str) -> StreamCandidate {
        StreamCandidate {
            track_id: "t1".into(),
            plugin_id: plugin.into(),
            source_ref: source_ref.into(),
            title: "Song".into(),
            artist_display: "Artist".into(),
            album_title: None,
            duration_ms: Some(1000),
            score: 0.9,
            label: format!("{plugin} \u{b7} Official audio \u{b7} 0:01"),
            picked: false,
            playing: false,
        }
    }

    fn stream(track: &str, plugin: &str, source_ref: &str) -> st::ResolvedStream {
        st::ResolvedStream {
            track_id: track.into(),
            url: "https://x/y".into(),
            origin: st::StreamOrigin::Remote,
            plugin_id: plugin.into(),
            source_ref: source_ref.into(),
            format: None,
            bitrate_kbps: None,
            sample_rate_hz: None,
            expires_at: None,
            headers: Default::default(),
            loudness_lufs: None,
            quality: st::StreamQuality::High,
        }
    }

    #[test]
    fn network_errors_wait_and_definite_ones_skip() {
        use st::{PluginErrorCode as C, SereneError as E};
        let plugin = |code| E::plugin("ytm", code, "x");
        // always the connection's fault
        assert!(is_network_failure(&E::Network("reset".into())));
        assert!(is_network_failure(&plugin(C::Network)));
        assert!(is_network_failure(&plugin(C::Timeout)));
        // "no source" says nothing by itself: the internet is tested for it
        assert!(!is_network_failure(&E::NoStream("a".into())));
        // definite failures of the song or the source
        assert!(!is_network_failure(&plugin(C::NotFound)));
        assert!(!is_network_failure(&plugin(C::BadResponse)));
        assert!(!is_network_failure(&plugin(C::Auth)));
        assert!(!is_network_failure(&E::NotFound("t".into())));
        assert!(!is_network_failure(&E::Storage("disk".into())));
    }

    #[test]
    fn classification_table() {
        use st::{PluginErrorCode as C, SereneError as E};
        let plug = |code, m: &str| E::plugin("ytm", code, m);
        // (error, network-class?)
        let table: Vec<(E, bool)> = vec![
            (E::Network("getting your sources failed".into()), true),
            (plug(C::Timeout, "x"), true),
            (plug(C::Network, "x"), true),
            (plug(C::RateLimited, "x"), true),
            (plug(C::Script, "request timed out after 15s"), true),
            (plug(C::Script, "dns error: failed to lookup address"), true),
            (plug(C::Script, "Connection refused (os error 111)"), true),
            (plug(C::Script, "connection reset by peer"), true),
            (plug(C::Script, "connection aborted"), true),
            (
                plug(C::Script, "Network is unreachable (os error 101)"),
                true,
            ),
            (plug(C::Script, "no route to host"), true),
            (plug(C::Script, "TLS handshake eof"), true),
            (plug(C::BadResponse, "HTTP 503 Service Unavailable"), true),
            (plug(C::BadResponse, "status: 502"), true),
            (plug(C::BadResponse, "http status 429"), true),
            (E::Other("error sending request for url".into()), true),
            // definite failures of the song or the source
            (E::NoStream("Blue".into()), false),
            (plug(C::NotFound, "timed out looking"), false),
            (plug(C::Unsupported, "x"), false),
            (plug(C::Auth, "x"), false),
            (plug(C::BadResponse, "HTTP 404 Not Found"), false),
            (plug(C::BadResponse, "http 410 gone, 503 not shown"), false),
            (plug(C::BadResponse, "unexpected shape"), false),
            (plug(C::Script, "resolveStream threw: bad format"), false),
            (E::NotFound("t".into()), false),
            (E::Storage("disk".into()), false),
            (E::Other("track 503 is hidden".into()), false),
        ];
        for (e, want) in table {
            assert_eq!(is_network_failure(&e), want, "{e:?}");
        }
    }

    #[test]
    fn the_skip_message_names_the_song() {
        assert_eq!(skipped_message("Blue"), "Couldn't play Blue, skipped");
    }

    #[test]
    fn exactly_the_open_version_is_marked_playing() {
        let mut list = vec![cand("dlp", "a"), cand("dlp", "b"), cand("ytm", "a")];
        mark_playing(&mut list, Some(&stream("t1", "dlp", "b")));
        let flags: Vec<bool> = list.iter().map(|c| c.playing).collect();
        assert_eq!(flags, [false, true, false]);
        // another song playing, or nothing playing: no tick
        mark_playing(&mut list, Some(&stream("t2", "dlp", "b")));
        assert!(list.iter().all(|c| !c.playing));
        mark_playing(&mut list, None);
        assert!(list.iter().all(|c| !c.playing));
    }
}
