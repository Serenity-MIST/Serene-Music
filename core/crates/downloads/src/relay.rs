//! The local relay: the player streams from `127.0.0.1` and the core saves the
//! song to storage while it plays, so a song is never downloaded twice.
//!
//! One [`Session`] per song: the upstream stream, a part file
//! `<download_dir>/<track_id>.relay` and a map of which 256 KiB chunks are in
//! the file. One fetcher task per session reads upstream with Range requests
//! (about 1.5 MiB at a time), starting where the player needs bytes, and keeps
//! reading ahead to the end of the song. The small HTTP/1.1 server answers
//! GET and HEAD with Range from the file as chunks arrive.
//!
//! A finished file stays temporary (`.relay`, no row, no events) until the
//! play counts (30 s heard or half the song, see [`DownloadManager::relay_mark_counted_impl`]).
//! Then it moves to `<track_id>.<ext>` and a Done "cache" row is written (see
//! [`DownloadManager::relay_finish`]). A song left before that is deleted.

use crate::manager::{DownloadManager, MB, REASON_CACHE, new_item};
use crate::util::{
    content_type_for_ext, ext_for_content_type, ext_for_format, format_for_ext, sniff_ext,
};
use futures::StreamExt;
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::io::SeekFrom;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, Weak};
use std::time::{Duration, Instant};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{Notify, watch};
use tokio_util::sync::CancellationToken;

/// Size of one tracked piece of the file. The player gets its first sound once
/// one is in, so it is small: 3 seconds of music, not 13.
const CHUNK: u64 = 64 * 1024;
/// Chunks fetched with one upstream request (1.5 MiB).
const PIECE_CHUNKS: usize = 24;
/// A wanted chunk this close ahead of the fetcher is waited for, not jumped to.
const NEAR_CHUNKS: usize = 32;
/// The song playing has the connection to itself until this much of it is in
/// (about 25 seconds of music); the songs after it load from then on.
const START_CHUNKS: usize = 8;
/// The songs after it wait no longer than this for that.
const START_LIMIT: Duration = Duration::from_secs(8);
/// How long the song playing gets to turn up here before the next one asks.
const START_GRACE: Duration = Duration::from_millis(300);
/// On mobile data, for a song that is not playing or next: how far past the highest requested offset to fetch.
const MOBILE_WINDOW: u64 = 4 * 1024 * 1024;
/// The song playing and the next two, first in the list given to `relay_keep`.
const AHEAD_SONGS: usize = 3;
/// Retries of one piece after a network error.
const RETRIES: u32 = 3;
/// How long relay_url waits for the first upstream answer.
const FIRST_ANSWER: Duration = Duration::from_secs(15);
/// How long a new version of a song has to answer (the player may be waiting).
const NEW_VERSION_ANSWER: Duration = Duration::from_secs(10);
/// A source whose file changes with every link is not followed for ever.
const MOST_VERSIONS: u32 = 3;
/// Most bytes sent to the player per read of the file.
const READ_BLOCK: usize = 128 * 1024;
/// A player connection waiting this long for a chunk is closed.
const READER_STALL: Duration = Duration::from_secs(90);

fn host_of(url: &str) -> String {
    reqwest::Url::parse(url)
        .ok()
        .and_then(|u| u.host_str().map(String::from))
        .unwrap_or_else(|| "?".into())
}

/// Streams the relay leaves alone: not http(s), HLS and DASH playlists.
fn skip_relay(s: &ResolvedStream) -> bool {
    if !(s.url.starts_with("http://") || s.url.starts_with("https://")) {
        return true;
    }
    if matches!(s.format, Some(StreamFormat::Hls | StreamFormat::Dash)) {
        return true;
    }
    let path = reqwest::Url::parse(&s.url)
        .map(|u| u.path().to_ascii_lowercase())
        .unwrap_or_default();
    path.ends_with(".m3u8") || path.ends_with(".mpd")
}

#[derive(Clone, PartialEq, Debug)]
enum Status {
    Active,
    /// Every chunk is in and the play has not counted yet: the file is still
    /// temporary (`.relay`), with no row.
    Ready,
    /// Every chunk is in and the play counted; the manager is moving the file
    /// and writing the row.
    Finishing,
    /// Upstream failed; a new `relay_url` for the same song may revive it.
    Failed(String),
    /// Left the queue window; part file deleted.
    Dropped,
    /// Finished. `kept` = the file is a cached download; otherwise the
    /// `.relay` file stays (for the player) until the song leaves the queue window.
    Complete {
        kept: bool,
    },
}

struct Sess {
    stream: ResolvedStream,
    total: u64,
    content_type: String,
    /// Where the bytes are now (part file, later the final file).
    path: PathBuf,
    have: Vec<bool>,
    have_count: usize,
    /// Next chunk the fetcher will write.
    cursor: usize,
    /// A chunk a player connection waits for far from the cursor (a seek).
    want: Option<usize>,
    /// Highest byte offset a player connection asked for.
    max_req: u64,
    range_ok: bool,
    status: Status,
    fetcher_running: bool,
    /// Left the queue window while finishing.
    released: bool,
    /// The play counted: the file is kept once it is complete.
    counted: bool,
    /// Counted and left the queue window: still fetching to the end; goes
    /// away when it finishes or fails.
    outside: bool,
    /// The link that turned out to be another version of the song.
    newer: Option<ResolvedStream>,
    started: Instant,
}

pub(crate) struct Session {
    track_id: SereneId,
    part: PathBuf,
    st: Mutex<Sess>,
    version: watch::Sender<u64>,
    wake: Notify,
    cancel: CancellationToken,
    readers: AtomicUsize,
    /// Counts up each time the song's file turns out to be another one. The
    /// address says which one the player opened, so it never gets a mix.
    version_no: u32,
    /// The version before this one. What was saved of it plays on.
    before: Option<Arc<Session>>,
    /// Replaced by a newer version: the file goes with the last user.
    replaced: AtomicBool,
}

impl Drop for Session {
    fn drop(&mut self) {
        if self.replaced.load(Ordering::Relaxed) {
            let path = self.sl().path.clone();
            let _ = std::fs::remove_file(path);
        }
    }
}

impl Sess {
    /// Nothing known yet but the stream.
    fn blank(stream: &ResolvedStream) -> Self {
        Sess {
            stream: stream.clone(),
            total: 0,
            content_type: String::new(),
            path: PathBuf::new(),
            have: Vec::new(),
            have_count: 0,
            cursor: 0,
            want: None,
            max_req: 0,
            range_ok: true,
            status: Status::Active,
            fetcher_running: false,
            released: false,
            counted: false,
            outside: false,
            newer: None,
            started: Instant::now(),
        }
    }
}

impl Session {
    fn new(part: PathBuf, st: Sess) -> Arc<Self> {
        Self::after(None, part, st)
    }

    fn after(before: Option<Arc<Session>>, part: PathBuf, st: Sess) -> Arc<Self> {
        let (version, _) = watch::channel(0u64);
        Arc::new(Session {
            track_id: st.stream.track_id.clone(),
            st: Mutex::new(Sess {
                path: part.clone(),
                ..st
            }),
            part,
            version,
            wake: Notify::new(),
            cancel: CancellationToken::new(),
            readers: AtomicUsize::new(0),
            version_no: before.as_ref().map_or(0, |b| b.version_no + 1),
            before,
            replaced: AtomicBool::new(false),
        })
    }

    /// This version of the song, if it is still here.
    fn numbered(self: &Arc<Self>, no: u32) -> Option<Arc<Self>> {
        let mut s = self;
        while s.version_no != no {
            s = s.before.as_ref()?;
        }
        Some(s.clone())
    }

    /// `url` with the version, once there is more than one.
    fn address(&self, url: &str) -> String {
        match self.version_no {
            0 => url.to_string(),
            n => format!("{url}?v={n}"),
        }
    }

    /// A song saved whole by an earlier run: played from the phone, without
    /// asking its source (there may be no internet).
    fn all_saved(part: &Path, stream: &ResolvedStream) -> Option<Arc<Self>> {
        let map: serde_json::Value =
            serde_json::from_slice(&std::fs::read(map_path(part)).ok()?).ok()?;
        let total = map["total"].as_u64().filter(|t| *t > 0)?;
        let have = load_map(part, &stream.source_ref, total)?;
        if !have.iter().all(|h| *h) || std::fs::metadata(part).ok()?.len() != total {
            return None;
        }
        let ext = sniff_ext(part).or_else(|| stream.format.and_then(ext_for_format));
        Some(Session::new(
            part.to_path_buf(),
            Sess {
                total,
                content_type: content_type_for_ext(ext.unwrap_or_default()).into(),
                have_count: have.len(),
                have,
                status: Status::Ready,
                ..Sess::blank(stream)
            },
        ))
    }

    /// Can the player still get this song from here?
    fn still_plays(&self) -> bool {
        let st = self.sl();
        match st.status {
            Status::Active => st.have_count > 0,
            Status::Ready | Status::Finishing | Status::Complete { .. } => st.path.is_file(),
            Status::Failed(_) | Status::Dropped => false,
        }
    }

    fn sl(&self) -> MutexGuard<'_, Sess> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn bump(&self) {
        self.version.send_modify(|v| *v += 1);
    }

    /// The song left the current/next window (or smart downloads went off).
    fn release(&self, why: &str) {
        let mut st = self.sl();
        st.released = true;
        match st.status.clone() {
            Status::Active | Status::Failed(_) => {
                st.status = Status::Dropped;
                self.cancel.cancel();
                let _ = std::fs::remove_file(&self.part);
                let _ = std::fs::remove_file(map_path(&self.part));
                if st.counted {
                    tracing::info!("relay: dropped track={} ({why})", self.track_id);
                } else {
                    tracing::info!(
                        "relay: temporary file deleted (left before the play counted) track={} ({why})",
                        self.track_id
                    );
                }
            }
            Status::Ready => {
                st.status = Status::Dropped;
                let _ = std::fs::remove_file(&st.path);
                let _ = std::fs::remove_file(map_path(&st.path));
                tracing::info!(
                    "relay: temporary file deleted (left before the play counted) track={} ({why})",
                    self.track_id
                );
            }
            Status::Complete { kept: false } => {
                let _ = std::fs::remove_file(&st.path);
                let _ = std::fs::remove_file(map_path(&st.path));
                tracing::info!("relay: dropped track={} ({why})", self.track_id);
            }
            Status::Finishing | Status::Complete { kept: true } | Status::Dropped => {}
        }
        drop(st);
        self.wake.notify_one();
        self.bump();
    }
}

enum Pick {
    Done,
    Chunk(usize),
}

pub(crate) struct RelayCore {
    sessions: Mutex<HashMap<SereneId, Arc<Session>>>,
    token: String,
    /// `None` inside = the server could not start.
    server: tokio::sync::OnceCell<Option<u16>>,
    /// For each song, one session is created at a time. (One lock for all songs
    /// made a tapped song wait behind another one's slow first answer.)
    create: Mutex<HashMap<SereneId, Arc<tokio::sync::Mutex<()>>>>,
    /// Songs whose link the source refused, until the caller has been told.
    refused: Mutex<HashSet<SereneId>>,
    mobile: AtomicBool,
    /// The song playing and the next two: all that mobile data is spent on.
    ahead: Mutex<Vec<SereneId>>,
}

/// May a song after the one playing load now?
enum Turn {
    Now,
    Wait,
    /// Nothing is known of the song playing (a file, or not asked for yet).
    Unknown,
}

impl RelayCore {
    pub(crate) fn new() -> Arc<Self> {
        Arc::new(RelayCore {
            sessions: Mutex::new(HashMap::new()),
            token: uuid::Uuid::new_v4().simple().to_string(),
            server: tokio::sync::OnceCell::new(),
            create: Mutex::new(HashMap::new()),
            refused: Mutex::new(HashSet::new()),
            mobile: AtomicBool::new(false),
            ahead: Mutex::new(Vec::new()),
        })
    }

    fn map(&self) -> MutexGuard<'_, HashMap<SereneId, Arc<Session>>> {
        self.sessions.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub(crate) fn refused(&self) -> MutexGuard<'_, HashSet<SereneId>> {
        self.refused.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn create_lock(&self, id: &SereneId) -> Arc<tokio::sync::Mutex<()>> {
        let mut m = self.create.lock().unwrap_or_else(|e| e.into_inner());
        // Only the locks somebody holds are worth keeping.
        m.retain(|_, l| Arc::strong_count(l) > 1);
        m.entry(id.clone()).or_default().clone()
    }

    fn get(&self, id: &SereneId) -> Option<Arc<Session>> {
        self.map().get(id).cloned()
    }

    pub(crate) fn set_mobile(&self, mobile: bool) {
        self.mobile.store(mobile, Ordering::Relaxed);
        for s in self.map().values() {
            s.wake.notify_one();
        }
        self.drop_gated_outside();
    }

    /// Songs left behind that were still fetching only because their play
    /// counted: when read-ahead is held back they are dropped (the queued
    /// cache download fetches them later on Wi-Fi).
    fn drop_gated_outside(&self) {
        if !self.gated() {
            return;
        }
        let gone: Vec<Arc<Session>> = {
            let mut m = self.map();
            let ids: Vec<SereneId> = m
                .iter()
                .filter(|(_, s)| {
                    let st = s.sl();
                    st.outside && st.status == Status::Active
                })
                .map(|(k, _)| k.clone())
                .collect();
            ids.into_iter().filter_map(|k| m.remove(&k)).collect()
        };
        for s in gone {
            s.release("read-ahead is held back");
        }
    }

    /// Tidy the temporary files a run that never ended left behind. A
    /// half-saved song with its map (which pieces are in) and under
    /// [`KEEP_HALF_SAVED`] old is kept, so playing it again only fetches the
    /// rest; anything else goes.
    pub(crate) fn clean_leftovers(dir: &Path) {
        let Ok(rd) = std::fs::read_dir(dir) else {
            return;
        };
        for e in rd.flatten() {
            let p = e.path();
            let ext = p.extension().and_then(|x| x.to_str()).unwrap_or("");
            let keep = match ext {
                "relay" => fresh_file(&map_path(&p)),
                "relaymap" => fresh_file(&p) && p.with_extension("relay").is_file(),
                _ => continue,
            };
            if keep {
                tracing::info!("relay: kept a half-saved song from last time");
            } else {
                let _ = std::fs::remove_file(&p);
                tracing::info!("relay: deleted a leftover temporary file");
            }
        }
    }

    /// A song's relay session goes away (it finished or failed after the
    /// song was left).
    fn forget(&self, s: &Arc<Session>) {
        let mut m = self.map();
        if m.get(&s.track_id).is_some_and(|x| Arc::ptr_eq(x, s)) {
            m.remove(&s.track_id);
        }
    }

    /// On mobile data only the song playing and the next two are saved,
    /// whatever the download rules say.
    fn gated(&self) -> bool {
        self.mobile.load(Ordering::Relaxed)
    }

    /// Keep the sessions of these songs, stop and delete the rest. A song
    /// whose play counted keeps fetching to the end (unless read-ahead is
    /// held back).
    pub(crate) fn keep(&self, keep: &[SereneId]) {
        let gated = self.gated();
        *self.ahead.lock().unwrap_or_else(|e| e.into_inner()) =
            keep.iter().take(AHEAD_SONGS).cloned().collect();
        for s in self.map().values() {
            s.wake.notify_one();
        }
        let gone: Vec<Arc<Session>> = {
            let mut m = self.map();
            let ids: Vec<SereneId> = m.keys().filter(|k| !keep.contains(k)).cloned().collect();
            let mut gone = Vec::new();
            for k in ids {
                let exempt = m.get(&k).is_some_and(|s| {
                    let mut st = s.sl();
                    let go_on = st.counted
                        && !gated
                        && matches!(st.status, Status::Active | Status::Finishing);
                    if go_on {
                        st.outside = true;
                        st.released = true;
                        tracing::info!("relay: waiting to finish (counted) track={}", s.track_id);
                    }
                    go_on
                });
                if !exempt {
                    gone.extend(m.remove(&k));
                }
            }
            gone
        };
        for s in gone {
            s.release("left the queue window");
        }
    }

    /// A relay session already covers this song: its bytes are being saved
    /// (or are saved), so no second download is needed.
    pub(crate) fn covers(&self, id: &SereneId) -> bool {
        let Some(s) = self.get(id) else { return false };
        let status = s.sl().status.clone();
        match status {
            Status::Active | Status::Finishing => !self.gated() || self.is_ahead(id),
            // Complete and temporary: only a play that counted makes it a download.
            Status::Ready | Status::Complete { .. } => true,
            Status::Failed(_) | Status::Dropped => false,
        }
    }

    fn is_ahead(&self, id: &SereneId) -> bool {
        let a = self.ahead.lock().unwrap_or_else(|e| e.into_inner());
        a.contains(id)
    }

    /// The song playing is still loading its start, so `id`, a song after it,
    /// leaves the connection to it.
    fn after_start(&self, id: &SereneId) -> Turn {
        let playing = {
            let a = self.ahead.lock().unwrap_or_else(|e| e.into_inner());
            match a.first() {
                Some(p) if p != id && a.contains(id) => p.clone(),
                _ => return Turn::Now,
            }
        };
        if let Some(s) = self.get(&playing) {
            let st = s.sl();
            let loading = st.status == Status::Active
                && st.have_count < START_CHUNKS.min(st.have.len())
                && st.started.elapsed() < START_LIMIT;
            return if loading { Turn::Wait } else { Turn::Now };
        }
        // Asked for, no answer yet: whoever asks holds this lock.
        let m = self.create.lock().unwrap_or_else(|e| e.into_inner());
        match m.get(&playing) {
            Some(l) if l.try_lock().is_err() => Turn::Wait,
            _ => Turn::Unknown,
        }
    }

    /// Wait for [`Self::after_start`], never longer than [`START_LIMIT`].
    async fn wait_for_start(&self, id: &SereneId) {
        let since = Instant::now();
        while since.elapsed() < START_LIMIT {
            match self.after_start(id) {
                Turn::Now => return,
                Turn::Unknown if since.elapsed() >= START_GRACE => return,
                _ => tokio::time::sleep(Duration::from_millis(50)).await,
            }
        }
    }

    /// A player is connected and reading this song right now.
    pub(crate) fn has_readers(&self, id: &SereneId) -> bool {
        self.get(id)
            .is_some_and(|s| s.readers.load(Ordering::Relaxed) > 0)
    }

    /// Start the server on first use (after deleting leftover temporary files).
    async fn port(self: &Arc<Self>, dir: &Path) -> Option<u16> {
        *self
            .server
            .get_or_init(|| async {
                Self::clean_leftovers(dir);
                match TcpListener::bind(("127.0.0.1", 0)).await {
                    Ok(l) => {
                        let port = l.local_addr().ok()?.port();
                        tracing::info!("relay: listening on 127.0.0.1:{port}");
                        let core = self.clone();
                        tokio::spawn(accept_loop(core, l));
                        Some(port)
                    }
                    Err(e) => {
                        tracing::warn!("relay: could not start the local server: {e}");
                        None
                    }
                }
            })
            .await
    }
}

// ----- the server --------------------------------------------------------------

async fn accept_loop(core: Arc<RelayCore>, listener: TcpListener) {
    loop {
        match listener.accept().await {
            Ok((sock, _)) => {
                let core = core.clone();
                tokio::spawn(async move {
                    let _ = handle(core, sock).await;
                });
            }
            Err(e) => {
                tracing::warn!("relay: accept failed: {e}");
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
        }
    }
}

async fn read_head(sock: &mut TcpStream) -> std::io::Result<String> {
    let mut buf = Vec::new();
    let mut tmp = [0u8; 1024];
    loop {
        let n = sock.read(&mut tmp).await?;
        if n == 0 {
            return Err(std::io::ErrorKind::UnexpectedEof.into());
        }
        buf.extend_from_slice(&tmp[..n]);
        if buf.windows(4).any(|w| w == b"\r\n\r\n") {
            break;
        }
        if buf.len() > 16 * 1024 {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
    }
    Ok(String::from_utf8_lossy(&buf).into_owned())
}

async fn send_status(
    sock: &mut TcpStream,
    code: u16,
    reason: &str,
    extra: &str,
) -> std::io::Result<()> {
    let head = format!(
        "HTTP/1.1 {code} {reason}\r\n{extra}Content-Length: 0\r\nConnection: close\r\n\r\n"
    );
    sock.write_all(head.as_bytes()).await?;
    sock.shutdown().await
}

enum RangeReq {
    Whole,
    Span(u64, u64),
    Unsatisfiable,
}

/// `bytes=a-`, `bytes=a-b`, `bytes=-n`. Anything else is ignored (whole file).
fn parse_range(header: Option<&str>, total: u64) -> RangeReq {
    let Some(spec) = header.and_then(|h| crate::util::after_prefix(h.trim(), "bytes=")) else {
        return RangeReq::Whole;
    };
    let spec = spec.split(',').next().unwrap_or("").trim();
    let Some((a, b)) = spec.split_once('-') else {
        return RangeReq::Whole;
    };
    let (a, b) = (a.trim(), b.trim());
    if a.is_empty() {
        return match b.parse::<u64>() {
            Ok(0) => RangeReq::Unsatisfiable,
            Ok(n) => RangeReq::Span(total.saturating_sub(n), total - 1),
            Err(_) => RangeReq::Whole,
        };
    }
    let Ok(start) = a.parse::<u64>() else {
        return RangeReq::Whole;
    };
    let end = if b.is_empty() {
        total - 1
    } else {
        match b.parse::<u64>() {
            Ok(e) if e >= start => e.min(total - 1),
            _ => return RangeReq::Whole,
        }
    };
    if start >= total {
        RangeReq::Unsatisfiable
    } else {
        RangeReq::Span(start, end)
    }
}

struct ReaderGuard(Arc<Session>);

impl ReaderGuard {
    fn new(s: &Arc<Session>) -> Self {
        s.readers.fetch_add(1, Ordering::Relaxed);
        ReaderGuard(s.clone())
    }
}

impl Drop for ReaderGuard {
    fn drop(&mut self) {
        self.0.readers.fetch_sub(1, Ordering::Relaxed);
    }
}

async fn handle(core: Arc<RelayCore>, mut sock: TcpStream) -> std::io::Result<()> {
    let head = match tokio::time::timeout(Duration::from_secs(10), read_head(&mut sock)).await {
        Ok(Ok(h)) => h,
        _ => return Ok(()),
    };
    let mut lines = head.split("\r\n");
    let mut req = lines.next().unwrap_or("").split_whitespace();
    let (method, target) = (req.next().unwrap_or(""), req.next().unwrap_or(""));
    let mut range = None;
    for l in lines {
        if let Some((k, v)) = l.split_once(':') {
            if k.trim().eq_ignore_ascii_case("range") {
                range = Some(v.trim().to_string());
            }
        }
    }
    if method != "GET" && method != "HEAD" {
        return send_status(&mut sock, 405, "Method Not Allowed", "Allow: GET, HEAD\r\n").await;
    }
    let path = target.split(['?', '#']).next().unwrap_or("");
    let mut seg = path.trim_start_matches('/').split('/');
    let (tok, id) = (seg.next().unwrap_or(""), seg.next().unwrap_or(""));
    if tok != core.token || id.is_empty() || seg.next().is_some() {
        return send_status(&mut sock, 404, "Not Found", "").await;
    }
    let Some(newest) = core.get(&SereneId::from(id)) else {
        return send_status(&mut sock, 404, "Not Found", "").await;
    };
    let asked_no = target
        .split_once("?v=")
        .and_then(|(_, v)| v.parse().ok())
        .unwrap_or(0);
    let Some(sess) = newest.numbered(asked_no) else {
        return send_status(&mut sock, 404, "Not Found", "").await;
    };
    drop(newest);
    let _reader = ReaderGuard::new(&sess);
    let (total, ctype) = {
        let st = sess.sl();
        (st.total, st.content_type.clone())
    };
    let (code, start, end, extra) = match parse_range(range.as_deref(), total) {
        RangeReq::Unsatisfiable => {
            let extra = format!("Content-Range: bytes */{total}\r\n");
            return send_status(&mut sock, 416, "Range Not Satisfiable", &extra).await;
        }
        RangeReq::Whole => (200, 0, total - 1, String::new()),
        RangeReq::Span(a, b) => (
            206,
            a,
            b,
            format!("Content-Range: bytes {a}-{b}/{total}\r\n"),
        ),
    };
    let head = format!(
        "HTTP/1.1 {code} {}\r\nContent-Type: {ctype}\r\nContent-Length: {}\r\nAccept-Ranges: bytes\r\n{extra}Connection: close\r\n\r\n",
        if code == 206 { "Partial Content" } else { "OK" },
        end - start + 1
    );
    if method == "HEAD" {
        sock.write_all(head.as_bytes()).await?;
        return sock.shutdown().await;
    }
    let mut rx = sess.version.subscribe();
    // Nothing is sent before the first bytes exist, so an upstream failure is a 502.
    if wait_chunk(&sess, (start / CHUNK) as usize, start, &mut rx)
        .await
        .is_err()
    {
        return send_status(&mut sock, 502, "Bad Gateway", "").await;
    }
    sock.write_all(head.as_bytes()).await?;
    let mut buf = vec![0u8; READ_BLOCK];
    let mut pos = start;
    while pos <= end {
        let c = (pos / CHUNK) as usize;
        if wait_chunk(&sess, c, pos, &mut rx).await.is_err() {
            break;
        }
        // Bytes ready from here: the rest of this chunk and the next one if it is in too.
        let ready_to = {
            let st = sess.sl();
            let mut last = c;
            while last + 1 < st.have.len() && last < c + 1 && st.have[last + 1] {
                last += 1;
            }
            ((last as u64 + 1) * CHUNK).min(st.total)
        };
        let n = (ready_to - pos).min(end + 1 - pos).min(READ_BLOCK as u64) as usize;
        let got = read_at(&sess, pos, &mut buf[..n]).await?;
        if got == 0 {
            break;
        }
        sock.write_all(&buf[..got]).await?;
        pos += got as u64;
    }
    sock.shutdown().await
}

async fn read_at(sess: &Session, pos: u64, buf: &mut [u8]) -> std::io::Result<usize> {
    let mut last = std::io::Error::from(std::io::ErrorKind::NotFound);
    // The file may be moving from the part name to its final name.
    for _ in 0..4 {
        let path = sess.sl().path.clone();
        match tokio::fs::File::open(&path).await {
            // Moved in between: this may be another version's file by now.
            Ok(_) if sess.sl().path != path => continue,
            Ok(mut f) => {
                f.seek(SeekFrom::Start(pos)).await?;
                let mut got = 0;
                while got < buf.len() {
                    let n = f.read(&mut buf[got..]).await?;
                    if n == 0 {
                        break;
                    }
                    got += n;
                }
                return Ok(got);
            }
            Err(e) => {
                last = e;
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
        }
    }
    Err(last)
}

enum WaitErr {
    Failed,
    Dropped,
}

/// Wait until chunk `c` is in the file; ask the fetcher to jump there when
/// it is far from where it is reading.
async fn wait_chunk(
    sess: &Session,
    c: usize,
    pos: u64,
    rx: &mut watch::Receiver<u64>,
) -> std::result::Result<(), WaitErr> {
    loop {
        rx.borrow_and_update();
        let mut poke = false;
        {
            let mut st = sess.sl();
            if pos > st.max_req {
                st.max_req = pos;
                poke = true;
            }
            if st.have.get(c).copied().unwrap_or(false) {
                drop(st);
                if poke {
                    sess.wake.notify_one();
                }
                return Ok(());
            }
            match &st.status {
                Status::Failed(_) => return Err(WaitErr::Failed),
                Status::Dropped => return Err(WaitErr::Dropped),
                _ => {}
            }
            let near = c >= st.cursor && c < st.cursor + NEAR_CHUNKS;
            if !near && st.range_ok && st.want != Some(c) {
                st.want = Some(c);
                poke = true;
            }
        }
        if poke {
            sess.wake.notify_one();
        }
        match tokio::time::timeout(READER_STALL, rx.changed()).await {
            Ok(Ok(())) => {}
            Ok(Err(_)) => return Err(WaitErr::Dropped),
            Err(_) => return Err(WaitErr::Failed),
        }
    }
}

// ----- the fetcher -------------------------------------------------------------

struct FetchErr {
    msg: String,
    retryable: bool,
}

fn net_err(e: reqwest::Error) -> FetchErr {
    FetchErr {
        msg: e.without_url().to_string(),
        retryable: true,
    }
}

async fn request(
    client: &reqwest::Client,
    stream: &ResolvedStream,
    from: u64,
    to: u64,
) -> std::result::Result<reqwest::Response, FetchErr> {
    let mut req = client
        .get(&stream.url)
        .header("Range", format!("bytes={from}-{to}"));
    for (k, v) in &stream.headers {
        req = req.header(k, v);
    }
    req.send().await.map_err(net_err)
}

/// The start of "bytes a-b/total".
fn content_range_start(resp: &reqwest::Response) -> Option<u64> {
    let range = resp.headers().get("content-range")?.to_str().ok()?.trim();
    crate::util::after_prefix(range, "bytes ")?
        .split('-')
        .next()?
        .trim()
        .parse()
        .ok()
}

fn content_range_total(resp: &reqwest::Response) -> Option<u64> {
    resp.headers()
        .get("content-range")?
        .to_str()
        .ok()?
        .rsplit('/')
        .next()?
        .trim()
        .parse()
        .ok()
}

impl Session {
    fn pick(&self) -> Pick {
        let mut st = self.sl();
        let n = st.have.len();
        if st.have_count == n {
            return Pick::Done;
        }
        if let Some(w) = st.want {
            if st.have.get(w).copied().unwrap_or(true) {
                st.want = None;
            } else if st.range_ok {
                return Pick::Chunk(w);
            }
        }
        let from = st.cursor.min(n);
        let next = (from..n)
            .chain(0..from)
            .find(|&i| !st.have[i])
            .unwrap_or(n - 1);
        Pick::Chunk(next)
    }

    /// May the fetcher read this chunk now? On mobile data any song but the
    /// one playing and the next two stays within a small window past what the
    /// player asked for. A song nobody reads yet lets the song playing load its
    /// start first.
    fn allowed(&self, core: &RelayCore, chunk: usize) -> bool {
        if self.readers.load(Ordering::Relaxed) == 0
            && matches!(core.after_start(&self.track_id), Turn::Wait)
        {
            return false;
        }
        if !core.gated() || core.is_ahead(&self.track_id) {
            return true;
        }
        let st = self.sl();
        st.want.is_some() || (chunk as u64) * CHUNK < st.max_req + MOBILE_WINDOW
    }
}

enum Fin {
    Complete,
    Cancelled,
}

async fn run_fetcher(
    mgr: Weak<DownloadManager>,
    core: Arc<RelayCore>,
    sess: Arc<Session>,
    client: reqwest::Client,
    first: Option<reqwest::Response>,
) {
    let result = fetch_all(&core, &sess, &client, first).await;
    sess.sl().fetcher_running = false;
    match result {
        Ok(Fin::Complete) => {
            // Counted: keep it now. Not counted: it stays temporary.
            let finish = {
                let mut st = sess.sl();
                if st.status != Status::Active {
                    false
                } else if st.counted {
                    st.status = Status::Finishing;
                    true
                } else {
                    st.status = Status::Ready;
                    false
                }
            };
            if finish {
                if let Some(m) = mgr.upgrade() {
                    m.relay_finish(&sess).await;
                }
            } else {
                sess.bump();
            }
        }
        Ok(Fin::Cancelled) => {
            // Another session may use the same file by now.
            if sess.sl().status == Status::Dropped && core.get(&sess.track_id).is_none() {
                let _ = tokio::fs::remove_file(&sess.part).await;
                let _ = tokio::fs::remove_file(map_path(&sess.part)).await;
            }
        }
        Err(msg) => {
            let mut st = sess.sl();
            let mut gone = false;
            if st.status == Status::Active {
                tracing::warn!("relay: upstream error track={} {msg}", sess.track_id);
                if st.outside {
                    // Left behind and failed: it goes away.
                    st.status = Status::Dropped;
                    let _ = std::fs::remove_file(&sess.part);
                    let _ = std::fs::remove_file(map_path(&sess.part));
                    gone = true;
                } else {
                    st.status = Status::Failed(msg);
                }
            }
            drop(st);
            if gone {
                core.forget(&sess);
            }
            sess.bump();
            if !gone
                && sess.sl().newer.is_some()
                && let Some(m) = mgr.upgrade()
            {
                tokio::spawn(new_version(m, sess));
            }
        }
    }
}

/// Boxed: the new version's fetcher is [`run_fetcher`] again.
fn new_version(
    m: Arc<DownloadManager>,
    old: Arc<Session>,
) -> futures::future::BoxFuture<'static, ()> {
    Box::pin(async move { m.relay_new_version(&old).await })
}

async fn fetch_all(
    core: &RelayCore,
    sess: &Arc<Session>,
    client: &reqwest::Client,
    mut first: Option<reqwest::Response>,
) -> std::result::Result<Fin, String> {
    let mut file = tokio::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(&sess.part)
        .await
        .map_err(|e| format!("could not open the part file: {e}"))?;
    let mut fails = 0u32;
    loop {
        if sess.cancel.is_cancelled() {
            return Ok(Fin::Cancelled);
        }
        let target = match sess.pick() {
            Pick::Done => return Ok(Fin::Complete),
            Pick::Chunk(c) => c,
        };
        if !sess.allowed(core, target) {
            tokio::select! {
                _ = sess.cancel.cancelled() => {}
                _ = sess.wake.notified() => {}
                _ = tokio::time::sleep(Duration::from_secs(1)) => {}
            }
            continue;
        }
        let preset = match first.take() {
            Some(r) if target == 0 => Some(r),
            _ => None,
        };
        let before = sess.sl().have_count;
        match fetch_piece(sess, client, &mut file, target, preset).await {
            Ok(()) => fails = 0,
            Err(e) => {
                if sess.cancel.is_cancelled() {
                    return Ok(Fin::Cancelled);
                }
                if sess.sl().have_count > before {
                    fails = 0;
                }
                if !e.retryable || fails >= RETRIES {
                    return Err(e.msg);
                }
                fails += 1;
                tracing::info!(
                    "relay: retry {fails} track={} after: {}",
                    sess.track_id,
                    e.msg
                );
                tokio::select! {
                    _ = sess.cancel.cancelled() => {}
                    _ = tokio::time::sleep(Duration::from_millis(300 * fails as u64)) => {}
                }
            }
        }
    }
}

/// Fetch one piece starting at `start_chunk` and write it into the part file.
async fn fetch_piece(
    sess: &Arc<Session>,
    client: &reqwest::Client,
    file: &mut tokio::fs::File,
    start_chunk: usize,
    preset: Option<reqwest::Response>,
) -> std::result::Result<(), FetchErr> {
    let (stream, total, end_chunk) = {
        let st = sess.sl();
        let n = st.have.len();
        let mut e = start_chunk + 1;
        while e < start_chunk + PIECE_CHUNKS && e < n && !st.have[e] {
            e += 1;
        }
        (st.stream.clone(), st.total, e)
    };
    let s = start_chunk as u64 * CHUNK;
    let e = (end_chunk as u64 * CHUNK).min(total);
    let resp = match preset {
        Some(r) => r,
        None => request(client, &stream, s, e - 1).await?,
    };
    let status = resp.status();
    let mut pos;
    let limit;
    if status.as_u16() == 206 {
        if content_range_start(&resp) != Some(s) {
            return Err(FetchErr {
                msg: "the server answered a different range".into(),
                retryable: false,
            });
        }
        pos = s;
        limit = e;
    } else if status.as_u16() == 200 {
        // The server ignores Range: it sends the whole song from the start.
        sess.sl().range_ok = false;
        pos = 0;
        limit = total;
    } else {
        return Err(FetchErr {
            msg: format!("server answered {status}"),
            retryable: status.is_server_error(),
        });
    }
    // A new link can give another version of the song under the same id. Pieces
    // of two versions in one file are noise: start over.
    let size = match status.as_u16() {
        206 => content_range_total(&resp),
        _ => resp.content_length(),
    };
    if size == Some(0) {
        // A dead link can answer "fine" with nothing in it.
        return Err(FetchErr {
            msg: "the server sent an empty answer".into(),
            retryable: true,
        });
    }
    if size.is_some_and(|t| t != total) {
        let _ = std::fs::remove_file(map_path(&sess.part));
        // Matches no link any more, so the next one gets a session of its own.
        let mut st = sess.sl();
        st.newer = Some(st.stream.clone());
        st.stream.source_ref.clear();
        drop(st);
        return Err(FetchErr {
            msg: format!("the song has another size now ({size:?}, was {total})"),
            retryable: false,
        });
    }
    let piece_end_chunk = limit.div_ceil(CHUNK) as usize;
    let mut next_mark = (pos / CHUNK) as usize;
    file.seek(SeekFrom::Start(pos))
        .await
        .map_err(|e| FetchErr {
            msg: e.to_string(),
            retryable: false,
        })?;
    let mut body = resp.bytes_stream();
    while pos < limit {
        let item = tokio::select! {
            _ = sess.cancel.cancelled() => return Ok(()),
            it = body.next() => it,
        };
        let Some(item) = item else { break };
        let data = item.map_err(net_err)?;
        let room = (limit - pos) as usize;
        let data = &data[..data.len().min(room)];
        file.write_all(data).await.map_err(|e| FetchErr {
            msg: format!("could not write the part file: {e}"),
            retryable: false,
        })?;
        pos += data.len() as u64;
        let complete_to = if pos >= total {
            sess_chunks(total)
        } else {
            (pos / CHUNK) as usize
        };
        if complete_to > next_mark {
            file.flush().await.map_err(|e| FetchErr {
                msg: e.to_string(),
                retryable: false,
            })?;
            {
                let mut st = sess.sl();
                if st.status == Status::Dropped {
                    return Ok(());
                }
                while next_mark < complete_to {
                    if !st.have[next_mark] {
                        st.have[next_mark] = true;
                        st.have_count += 1;
                    }
                    next_mark += 1;
                }
                st.cursor = next_mark;
                save_map(&sess.part, &st.stream.source_ref, total, &st.have);
            }
            sess.bump();
        }
        // A seek far from this piece: stop here and jump.
        let jump = {
            let st = sess.sl();
            st.range_ok
                && st
                    .want
                    .is_some_and(|w| !st.have[w] && !(w >= next_mark && w < piece_end_chunk))
        };
        if jump {
            return Ok(());
        }
    }
    if pos < limit {
        return Err(FetchErr {
            msg: format!("the download ended early ({pos} of {limit} bytes)"),
            retryable: true,
        });
    }
    Ok(())
}

/// How long a half-saved song is kept between runs.
const KEEP_HALF_SAVED: Duration = Duration::from_secs(3 * 24 * 3600);

/// The map beside a part file: which pieces are in.
fn map_path(part: &Path) -> PathBuf {
    part.with_extension("relaymap")
}

fn fresh_file(p: &Path) -> bool {
    std::fs::metadata(p)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.elapsed().ok())
        .is_some_and(|age| age < KEEP_HALF_SAVED)
}

/// Write the map of a part file: its source, size and pieces in ("1" in, "0" not).
fn save_map(part: &Path, source_ref: &str, total: u64, have: &[bool]) {
    let bits: String = have.iter().map(|h| if *h { '1' } else { '0' }).collect();
    let json = serde_json::json!({ "source_ref": source_ref, "total": total, "have": bits });
    let _ = std::fs::write(map_path(part), json.to_string());
}

/// The pieces already in a part file from an earlier run, when its map says it
/// is the same source and size; None to start afresh.
fn load_map(part: &Path, source_ref: &str, total: u64) -> Option<Vec<bool>> {
    if !part.is_file() {
        return None;
    }
    let v: serde_json::Value = serde_json::from_slice(&std::fs::read(map_path(part)).ok()?).ok()?;
    if v["source_ref"].as_str()? != source_ref || v["total"].as_u64()? != total {
        return None;
    }
    let have: Vec<bool> = v["have"].as_str()?.chars().map(|c| c == '1').collect();
    (have.len() == sess_chunks(total)).then_some(have)
}

fn sess_chunks(total: u64) -> usize {
    total.div_ceil(CHUNK) as usize
}

// ----- the manager side ----------------------------------------------------------

enum Reuse {
    Yes,
    No,
}

impl DownloadManager {
    /// See [`Downloads::relay_url`].
    pub(crate) async fn relay_url_impl(&self, stream: &ResolvedStream) -> Result<String> {
        let pass = || Ok(stream.url.clone());
        if skip_relay(stream) {
            return pass();
        }
        let id = stream.track_id.clone();
        if let Some(u) = self.local_path_of(&id).await? {
            return Ok(u);
        }
        if id.as_str().is_empty()
            || id
                .as_str()
                .chars()
                .any(|c| matches!(c, '/' | '\\' | '?' | '#' | '%') || c.is_whitespace())
        {
            return pass();
        }
        // Also with smart downloads off: songs still load ahead, so they start
        // at once and survive a lost signal. They are only not kept afterwards.
        let Some(port) = self.relay.port(&self.download_dir).await else {
            return pass();
        };
        let url = format!("http://127.0.0.1:{port}/{}/{id}", self.relay.token);

        self.relay.wait_for_start(&id).await;
        let create = self.relay.create_lock(&id);
        let _one = create.lock().await;
        self.relay.refused().remove(&id);
        let mut old = None;
        if let Some(s) = self.relay.get(&id) {
            match self.relay_reuse(&s, stream) {
                Reuse::Yes => return Ok(s.address(&url)),
                Reuse::No => old = Some(s),
            }
        }
        // The new link may be dead. What is saved from another source goes only
        // once the new one has answered, and plays on when it doesn't.
        let drop_old = || {
            if let Some(s) = &old {
                self.relay.forget(s);
                s.release("a different source");
            }
        };
        let instead = || -> Result<String> {
            if let Some(s) = old.as_ref().filter(|s| s.still_plays()) {
                tracing::info!(
                    "relay: the new link gives nothing, keeping the saved copy track={}",
                    s.track_id
                );
                return Ok(s.address(&url));
            }
            drop_old();
            pass()
        };

        let part = self.download_dir.join(format!("{id}.relay"));
        if old.is_none() {
            if let Some(sess) = Session::all_saved(&part, stream) {
                tracing::info!("relay: the whole song is saved already track={id}");
                self.relay.map().insert(id, sess);
                return Ok(url);
            }
        }

        tracing::info!(
            "relay: session start track={id} host={}",
            host_of(&stream.url)
        );
        let started = Instant::now();
        tokio::fs::create_dir_all(&self.download_dir)
            .await
            .map_err(|e| SereneError::Storage(e.to_string()))?;
        let first = match tokio::time::timeout(
            FIRST_ANSWER,
            request(&self.client, stream, 0, PIECE_CHUNKS as u64 * CHUNK - 1),
        )
        .await
        {
            Ok(Ok(r)) => r,
            Ok(Err(e)) => {
                tracing::warn!("relay: upstream error track={id} {}", e.msg);
                return instead();
            }
            Err(_) => {
                tracing::warn!("relay: upstream error track={id} no answer");
                return instead();
            }
        };
        let status = first.status().as_u16();
        let total = match status {
            206 => content_range_total(&first),
            200 => first.content_length(),
            _ => {
                tracing::warn!("relay: upstream error track={id} server answered {status}");
                // 408 and 429 are "try later", not a refused link.
                if (400..500).contains(&status)
                    && !matches!(status, 408 | 429)
                    && !old.as_ref().is_some_and(|s| s.still_plays())
                {
                    self.relay.refused().insert(id);
                }
                return instead();
            }
        };
        let Some(total) = total.filter(|t| *t > 0) else {
            tracing::warn!("relay: upstream gave no size track={id}; not relaying");
            return instead();
        };
        drop_old();
        let content_type = first
            .headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("application/octet-stream")
            .to_string();
        tracing::info!(
            "relay: upstream size track={id} bytes={total} first_answer_ms={}",
            started.elapsed().as_millis()
        );
        let chunks = sess_chunks(total);
        let (have, have_count) = match load_map(&part, &stream.source_ref, total) {
            Some(h) => {
                let n = h.iter().filter(|x| **x).count();
                tracing::info!("relay: resuming a half-saved song track={id} pieces={n}/{chunks}");
                (h, n)
            }
            None => {
                let _ = std::fs::remove_file(&part);
                let _ = std::fs::remove_file(map_path(&part));
                (vec![false; chunks], 0)
            }
        };
        let sess = Session::new(
            part,
            Sess {
                total,
                content_type,
                have,
                have_count,
                range_ok: status == 206,
                status: Status::Active,
                fetcher_running: true,
                started,
                ..Sess::blank(stream)
            },
        );
        self.relay.map().insert(id, sess.clone());
        tokio::spawn(run_fetcher(
            self.me.clone(),
            self.relay.clone(),
            sess,
            self.client.clone(),
            Some(first),
        ));
        Ok(url)
    }

    /// A new link turned out to be another version of the song. Its saving
    /// starts at once, while the player still has the old version's saved part
    /// to play, so the new one is ready by the time that runs out.
    async fn relay_new_version(&self, old: &Arc<Session>) {
        let id = old.track_id.clone();
        let Some(stream) = old.sl().newer.clone() else {
            return;
        };
        if old.version_no >= MOST_VERSIONS {
            return;
        }
        let create = self.relay.create_lock(&id);
        let _one = create.lock().await;
        let current = |r: &RelayCore| r.get(&id).is_some_and(|s| Arc::ptr_eq(&s, old));
        if !current(&self.relay) {
            return;
        }
        let asked = request(&self.client, &stream, 0, PIECE_CHUNKS as u64 * CHUNK - 1);
        let first = match tokio::time::timeout(NEW_VERSION_ANSWER, asked).await {
            Ok(Ok(r)) => r,
            _ => {
                tracing::warn!("relay: the new version gives no answer track={id}");
                return;
            }
        };
        let status = first.status().as_u16();
        let total = match status {
            206 => content_range_total(&first),
            200 => first.content_length(),
            _ => None,
        };
        let Some(total) = total.filter(|t| *t > 0) else {
            tracing::warn!("relay: the new version can't be used track={id} answer={status}");
            return;
        };
        let content_type = first
            .headers()
            .get("content-type")
            .and_then(|v| v.to_str().ok())
            .unwrap_or("application/octet-stream")
            .to_string();
        let sess = {
            let mut map = self.relay.map();
            // Left the queue while we asked.
            if !map.get(&id).is_some_and(|s| Arc::ptr_eq(s, old)) {
                return;
            }
            let mut st = old.sl();
            let aside = old
                .part
                .with_extension(format!("old{}.relay", old.version_no));
            if let Err(e) = std::fs::rename(&old.part, &aside) {
                tracing::warn!("relay: could not set the old version aside track={id}: {e}");
                return;
            }
            st.path = aside;
            old.replaced.store(true, Ordering::Relaxed);
            let sess = Session::after(
                Some(old.clone()),
                old.part.clone(),
                Sess {
                    total,
                    content_type,
                    have: vec![false; sess_chunks(total)],
                    range_ok: status == 206,
                    fetcher_running: true,
                    counted: st.counted,
                    outside: st.outside,
                    released: st.released,
                    ..Sess::blank(&stream)
                },
            );
            drop(st);
            map.insert(id.clone(), sess.clone());
            sess
        };
        tracing::info!("relay: saving the new version already track={id} bytes={total}");
        tokio::spawn(run_fetcher(
            self.me.clone(),
            self.relay.clone(),
            sess,
            self.client.clone(),
            Some(first),
        ));
    }

    /// An existing session for this song: reuse it, switch it to a refreshed
    /// link, or start over when the source differs.
    fn relay_reuse(&self, s: &Arc<Session>, stream: &ResolvedStream) -> Reuse {
        let mut st = s.sl();
        if st.stream.source_ref != stream.source_ref {
            return Reuse::No;
        }
        match st.status.clone() {
            Status::Dropped => return Reuse::No,
            Status::Complete { kept: true } if !st.path.is_file() => return Reuse::No,
            Status::Complete { kept: false } if !st.path.is_file() => return Reuse::No,
            Status::Ready if !st.path.is_file() => return Reuse::No,
            Status::Failed(_) => {
                // A refreshed link revives a failed session; the bytes stay.
                st.status = Status::Active;
                st.stream = stream.clone();
                if !st.fetcher_running {
                    st.fetcher_running = true;
                    tokio::spawn(run_fetcher(
                        self.me.clone(),
                        self.relay.clone(),
                        s.clone(),
                        self.client.clone(),
                        None,
                    ));
                }
                drop(st);
                s.bump();
                return Reuse::Yes;
            }
            _ => {}
        }
        // Asked for again while kept: back in the window.
        st.outside = false;
        st.released = false;
        if st.stream.url != stream.url {
            tracing::info!(
                "relay: new link for track={} host={}",
                s.track_id,
                host_of(&stream.url)
            );
            st.stream = stream.clone();
        }
        Reuse::Yes
    }

    async fn local_path_of(&self, id: &SereneId) -> Result<Option<String>> {
        use serene_types::traits::Downloads;
        self.local_path(id).await
    }

    /// The play of this song counts: keep its file. Complete = finalise now;
    /// still fetching = finalise when it completes (even when the song has
    /// been left by then).
    pub(crate) fn relay_mark_counted_impl(&self, id: &SereneId) {
        let Some(s) = self.relay.get(id) else {
            self.log_loudness_of_saved(id);
            return;
        };
        let finish_now = {
            let mut st = s.sl();
            if st.counted {
                return;
            }
            st.counted = true;
            match st.status {
                Status::Ready => {
                    st.status = Status::Finishing;
                    true
                }
                Status::Active => {
                    tracing::info!("relay: waiting to finish (counted) track={id}");
                    false
                }
                _ => false,
            }
        };
        if !finish_now {
            return;
        }
        match (self.me.upgrade(), tokio::runtime::Handle::try_current()) {
            (Some(m), Ok(h)) => {
                h.spawn(async move { m.relay_finish(&s).await });
            }
            _ => {
                s.sl().status = Status::Ready;
            }
        }
    }

    /// Every chunk is in and the play counted (status is `Finishing`): keep
    /// the song as a cached download (or leave it where it is when it must
    /// not be kept).
    pub(crate) async fn relay_finish(&self, sess: &Arc<Session>) {
        let (stream, total, ctype, started) = {
            let st = sess.sl();
            if st.status != Status::Finishing {
                return;
            }
            (
                st.stream.clone(),
                st.total,
                st.content_type.clone(),
                st.started,
            )
        };
        let id = sess.track_id.clone();
        let outcome = self.relay_store(sess, &stream, total, &ctype).await;
        let gone;
        let kept = match outcome {
            Ok(Ok(path)) => {
                tracing::info!("relay: kept (play counted) track={id}");
                tracing::info!(
                    "relay: done and cached track={id} bytes={total} ms={} file={}",
                    started.elapsed().as_millis(),
                    path.display()
                );
                true
            }
            Ok(Err(why)) => {
                tracing::info!("relay: dropped track={id} bytes={total} ({why})");
                false
            }
            Err(e) => {
                tracing::warn!("relay: could not save track={id}: {e}");
                false
            }
        };
        {
            let mut st = sess.sl();
            st.status = Status::Complete { kept };
            if st.released && !kept {
                let _ = std::fs::remove_file(&st.path);
                let _ = std::fs::remove_file(map_path(&st.path));
            }
            gone = st.outside;
        }
        if gone {
            self.relay.forget(sess);
        }
        sess.bump();
    }

    /// Ok(Ok(path)) = kept; Ok(Err(why)) = not kept.
    async fn relay_store(
        &self,
        sess: &Arc<Session>,
        stream: &ResolvedStream,
        total: u64,
        ctype: &str,
    ) -> Result<std::result::Result<PathBuf, String>> {
        let id = &sess.track_id;
        let rules = self.devices.download_rules().await?;
        let row = self.devices.download(id).await?;
        let manual = row
            .as_ref()
            .is_some_and(|d| d.origin == DownloadOrigin::Manual);
        if self.is_downloading(id) {
            return Ok(Err("a normal download of this song is running".into()));
        }
        if row.as_ref().is_some_and(|d| {
            d.status == DownloadStatus::Done
                && d.file_path
                    .as_deref()
                    .is_some_and(|p| Path::new(p).is_file())
        }) {
            return Ok(Err("the song is already downloaded".into()));
        }
        if !rules.enabled && row.is_none() {
            return Ok(Err("smart downloads are off".into()));
        }
        if !manual && total > rules.storage_limit_mb as u64 * MB {
            return Ok(Err("bigger than the whole storage limit".into()));
        }
        if self.conditions().free_bytes.is_some_and(|f| total > f) {
            return Ok(Err("not enough free space".into()));
        }
        let ext = stream
            .format
            .and_then(ext_for_format)
            .or_else(|| ext_for_content_type(ctype))
            .unwrap_or("bin");
        let part = sess.part.clone();
        // The extension comes from the real bytes; the format/header is the fallback.
        let sniff_part = part.clone();
        let sniffed = tokio::task::spawn_blocking(move || sniff_ext(&sniff_part))
            .await
            .ok()
            .flatten();
        let ext = sniffed.unwrap_or(ext);
        let mut format = stream.format;
        if sniffed.is_some() && format.is_some_and(|old| ext_for_format(old) != Some(ext)) {
            if let Some(f) = format_for_ext(ext) {
                format = Some(f);
            }
        }
        let final_path = self.download_dir.join(format!("{id}.{ext}"));
        crate::util::settle_on_disk(&part).await;
        let _ = tokio::fs::remove_file(&final_path).await;
        let mut moved = Err(std::io::Error::from(std::io::ErrorKind::Other));
        for _ in 0..10 {
            moved = tokio::fs::rename(&part, &final_path).await;
            if moved.is_ok() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        moved.map_err(|e| SereneError::Storage(e.to_string()))?;
        sess.sl().path = final_path.clone();

        let now = now_ms();
        // As it is now: the person may have asked for it while the file moved.
        let row = self.devices.download(id).await?.or(row);
        let mut item = row.unwrap_or_else(|| DownloadItem {
            last_played_at: Some(now),
            requested_at: now,
            ..new_item(id, DownloadOrigin::Smart, Some(REASON_CACHE.into()))
        });
        item.status = DownloadStatus::Done;
        item.file_path = Some(final_path.to_string_lossy().into_owned());
        item.plugin_id = Some(stream.plugin_id.clone());
        item.source_ref = Some(stream.source_ref.clone());
        item.format = format;
        item.bitrate_kbps = stream.bitrate_kbps;
        item.bytes_total = Some(total);
        item.bytes_done = total;
        item.last_error = None;
        item.completed_at = Some(now);
        item.last_played_at = Some(now);
        self.devices.upsert_download(&item).await?;
        self.emit(DownloadEvent::Done {
            track_id: id.clone(),
            file_path: item.file_path.clone().unwrap_or_default(),
        });
        self.note_loudness(id, &final_path).await;
        self.emit_storage().await;
        self.evict(&rules, None).await?;
        Ok(Ok(final_path))
    }
}

#[cfg(test)]
mod half_saved_tests {
    use super::*;

    #[test]
    fn a_half_saved_song_is_kept_and_resumed_from_its_map() {
        let dir = tempfile::tempdir().unwrap();
        let part = dir.path().join("t1.relay");
        std::fs::write(&part, vec![0u8; 10]).unwrap();
        let total = CHUNK * 3 + 5;
        save_map(&part, "yt:abc", total, &[true, true, false, false]);
        RelayCore::clean_leftovers(dir.path());
        assert!(part.is_file(), "kept between runs");
        assert_eq!(
            load_map(&part, "yt:abc", total),
            Some(vec![true, true, false, false])
        );
        // Another source or size: start afresh.
        assert_eq!(load_map(&part, "yt:other", total), None);
        assert_eq!(load_map(&part, "yt:abc", total + CHUNK), None);
    }

    #[test]
    fn a_part_file_without_a_map_and_an_orphan_map_are_deleted() {
        let dir = tempfile::tempdir().unwrap();
        let bare = dir.path().join("a.relay");
        std::fs::write(&bare, b"x").unwrap();
        let orphan = dir.path().join("b.relaymap");
        std::fs::write(&orphan, b"{}").unwrap();
        RelayCore::clean_leftovers(dir.path());
        assert!(!bare.exists());
        assert!(!orphan.exists());
    }
}
