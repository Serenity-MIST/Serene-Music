//! Candidates and stream resolving: downloads, local files, saved picks, then
//! the best-scoring candidates from the enabled sources.

use crate::StreamMatcher;
use crate::cooldown::{is_hard_error, is_no_answer};
use crate::score::MIN_AUTO_SCORE;
use crate::uploads::{judge, rate, wordings};
use crate::wrong::wrong_uploads;
use futures::StreamExt;
use futures::stream::FuturesUnordered;
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::future::Future;
use std::time::Duration;
use tracing::{debug, info, warn};

/// How long the other sources' searches may still run once a good match is
/// in. A slow source must not hold up a good match.
pub(crate) const SEARCH_GRACE: Duration = Duration::from_millis(600);

/// A search result set per source: (plugin, its results or why it failed).
type SearchResults = Vec<(String, Result<ProviderSearchResults>)>;

/// Scores of what a wider search found, by (plugin, source id).
type WideScores = HashMap<(String, String), f32>;

/// What the searches gave, and how long they were waited for.
pub(crate) struct Gathered {
    pub results: SearchResults,
    /// Sources whose search was still running when the matcher moved on.
    pub gave_up_on: Vec<String>,
}

/// Wait for per-source searches as they finish. `tasks` is (rank, plugin id,
/// the search). Once a *good* match is in (`is_good` on one source's results)
/// the rest get `grace` more, and no wait at all when every source that the
/// user ranks above the good one has already answered or is in `cooled`.
pub(crate) async fn gather_searches<F>(
    tasks: Vec<(usize, String, F)>,
    cooled: &[String],
    grace: Duration,
    is_good: impl Fn(&str, &SearchResults) -> bool,
) -> Gathered
where
    F: Future<Output = SearchResults>,
{
    let ranks: Vec<(usize, String)> = tasks.iter().map(|(r, id, _)| (*r, id.clone())).collect();
    let mut pending: FuturesUnordered<_> = tasks
        .into_iter()
        .map(|(rank, id, f)| async move { (rank, id, f.await) })
        .collect();
    let mut results: SearchResults = Vec::new();
    let mut done: HashSet<String> = HashSet::new();
    let mut best_good: Option<usize> = None;
    let mut deadline: Option<tokio::time::Instant> = None;
    loop {
        let next = match deadline {
            Some(d) => match tokio::time::timeout_at(d, pending.next()).await {
                Ok(n) => n,
                Err(_) => break,
            },
            None => pending.next().await,
        };
        let Some((rank, id, mut got)) = next else {
            break;
        };
        done.insert(id.clone());
        if is_good(&id, &got) {
            best_good = Some(best_good.map_or(rank, |b| b.min(rank)));
        }
        results.append(&mut got);
        if let Some(b) = best_good {
            // Everyone the user ranks above the good match has answered (or
            // is cooling and not worth waiting for): go now.
            let all_ahead_in = ranks
                .iter()
                .filter(|(r, id)| *r < b && !cooled.contains(id))
                .all(|(_, id)| done.contains(id));
            if all_ahead_in {
                break;
            }
            deadline.get_or_insert_with(|| tokio::time::Instant::now() + grace);
        }
    }
    let mut gave_up_on: Vec<String> = ranks
        .into_iter()
        .map(|(_, id)| id)
        .filter(|id| !done.contains(id))
        .collect();
    gave_up_on.sort();
    Gathered {
        results,
        gave_up_on,
    }
}

/// Resolve `group` (different sources, best first) at once and return the
/// first stream that comes back; the others are dropped. Also the plugins
/// that failed and the race's winner index.
pub(crate) async fn race_first<T, Fut>(group: Vec<Fut>) -> (Option<(usize, T)>, Vec<usize>)
where
    Fut: Future<Output = Option<Result<T, ()>>>,
{
    // Option<Result<T, ()>>: Some(Ok) a stream, Some(Err) a hard failure,
    // None the source has nothing for this song.
    let mut pending: FuturesUnordered<_> = group
        .into_iter()
        .enumerate()
        .map(|(i, f)| async move { (i, f.await) })
        .collect();
    let mut failed = Vec::new();
    while let Some((i, r)) = pending.next().await {
        match r {
            Some(Ok(v)) => return (Some((i, v)), failed),
            Some(Err(())) => failed.push(i),
            None => {}
        }
    }
    (None, failed)
}

/// How long the last good source of a song is remembered in memory.
pub(crate) const LAST_GOOD_TTL_MS: i64 = 30 * 60 * 1000;

/// A candidate at least this good is "the same song": among these the
/// user's source order decides, not the score.
pub(crate) const GOOD_MATCH: f32 = 0.75;
/// Longest wait for each wider search (see `search_wider`).
const WIDER_SEARCH_MAX: Duration = Duration::from_secs(6);
/// Finds of a wider search below this are other songs, not worth listing.
const WIDER_KEEP: f32 = 0.35;

/// A saved link to a source at least this sure is tried straight away,
/// before searching every source (saves a search on every start).
///
/// 0.7 is the lowest confidence the catalog gives a title + artist match
/// (`CONF_NO_LENGTH`; with lengths within 3 s it is 0.75 to 0.95). A song
/// from a source's own search that the catalog merged into a song it already
/// had gets such a fuzzy link, often under 0.9 (a second or two of length
/// difference), so a 0.9 bar sent most Search taps to a full search first.
/// A link that turns out wrong costs one resolve call, then the search runs.
pub(crate) const DIRECT_LINK_CONFIDENCE: f32 = 0.7;

/// Device setting key for the play order: "phone_first" (default) or "online_first".
pub(crate) const PLAY_ORDER_KEY: &str = "playback.play_order";

/// A `file://` URL for a device path. Handles Windows drive paths
/// (`C:\Music\a b.mp3` becomes `file:///C:/Music/a%20b.mp3`), UNC paths,
/// Android/Unix paths and anything that already has a scheme (`content://`).
pub fn file_url(path: &str) -> String {
    if path.contains("://") {
        return path.to_string();
    }
    let p = path.replace('\\', "/");
    let b = p.as_bytes();
    if b.len() >= 2 && b[0].is_ascii_alphabetic() && b[1] == b':' {
        return format!("file:///{}:{}", &p[..1], encode(&p[2..]));
    }
    if let Some(rest) = p.strip_prefix("//") {
        return format!("file://{}", encode(rest));
    }
    let rooted = if p.starts_with('/') {
        p
    } else {
        format!("/{p}")
    };
    format!("file://{}", encode(&rooted))
}

fn encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for &b in s.as_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~' | b'/') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

pub(crate) fn mmss(ms: u64) -> String {
    let s = ms / 1000;
    format!("{}:{:02}", s / 60, s % 60)
}

/// What a source's version of a song says it is, from its title, whether it
/// belongs to an album (a streaming "Song" result, so official audio) and who
/// uploaded it. Words count only on their own ("live", not "alive"). A plugin's
/// `kind` (official_audio, music_video, live, lyric_video, upload, remix, cover,
/// sped_up, extended) beats the title rule; "sped_up" reads the title for
/// "Slowed" or "Nightcore".
pub(crate) fn version_kind(
    title: &str,
    has_album: bool,
    channel: &str,
    kind: Option<&str>,
) -> String {
    let t = format!(
        " {} ",
        title
            .to_lowercase()
            .chars()
            .map(|c| if c.is_alphanumeric() { c } else { ' ' })
            .collect::<String>()
    );
    let has = |w: &str| t.contains(&format!(" {w} "));
    let channel = channel.trim();
    let with_channel = |kind: &str| {
        if channel.is_empty() {
            kind.to_string()
        } else {
            format!("{kind} \u{b7} {channel}")
        }
    };
    match kind.map(|k| k.trim().to_lowercase()).as_deref() {
        Some("official_audio") => return "Official audio".to_string(),
        Some("music_video") => return "Music video".to_string(),
        Some("live") => return "Live".to_string(),
        Some("lyric_video") => return "Lyric video".to_string(),
        Some("upload") => return with_channel("Upload"),
        Some("remix") => return "Remix".to_string(),
        Some("cover") => return with_channel("Cover"),
        Some("sped_up") => {
            return if has("slowed") {
                "Slowed"
            } else if has("nightcore") {
                "Nightcore"
            } else {
                "Sped up"
            }
            .to_string();
        }
        Some("extended") => return "Extended".to_string(),
        _ => {} // unknown or missing: the title rule below
    }
    if has("lyric") || has("lyrics") {
        with_channel("Lyric video")
    } else if has("live") || has("concert") {
        with_channel("Live")
    } else if has("official video") || has("music video") {
        with_channel("Official video")
    } else if has_album {
        "Official audio".to_string()
    } else {
        with_channel("Video")
    }
}

/// The "switch source" label: "Serene DLP · Official audio · 4:41".
pub(crate) fn candidate_label(
    plugin_name: &str,
    title: &str,
    has_album: bool,
    channel: &str,
    kind: Option<&str>,
    duration_ms: Option<u64>,
) -> String {
    let mut s = format!(
        "{plugin_name} \u{b7} {}",
        version_kind(title, has_album, channel, kind)
    );
    if let Some(d) = duration_ms {
        s.push_str(" \u{b7} ");
        s.push_str(&mmss(d));
    }
    s
}

async fn file_exists(path: &str) -> bool {
    path.contains("://") || tokio::fs::metadata(path).await.is_ok_and(|m| m.is_file())
}

pub(crate) fn remote_stream(
    track: &Track,
    plugin: &str,
    source_ref: &str,
    s: ProviderStream,
    quality: StreamQuality,
) -> ResolvedStream {
    ResolvedStream {
        track_id: track.id.clone(),
        url: s.url,
        origin: StreamOrigin::Remote,
        plugin_id: plugin.into(),
        source_ref: source_ref.into(),
        format: Some(s.format),
        bitrate_kbps: s.bitrate_kbps,
        sample_rate_hz: s.sample_rate_hz,
        expires_at: s.expires_at,
        headers: s.headers,
        loudness_lufs: s.loudness_lufs.or(track.loudness_lufs),
        quality,
    }
}

/// Why each saved link was not used straight away, for the log: one short
/// entry per skipped link (`no link` when the song has none).
fn direct_link_skips(
    links: &[ProviderLink],
    order: &[String],
    tried: &[(String, String)],
    last_plugins: &[String],
) -> Vec<String> {
    if links.is_empty() {
        return vec!["no link for this song".to_string()];
    }
    links
        .iter()
        .filter_map(|l| {
            let why = if !order.contains(&l.plugin_id) {
                "source not enabled".to_string()
            } else if l.confidence < DIRECT_LINK_CONFIDENCE {
                format!("confidence {:.2} < {DIRECT_LINK_CONFIDENCE}", l.confidence)
            } else if tried
                .iter()
                .any(|(p, r)| p == &l.plugin_id && r == &l.provider_ref)
            {
                "already tried".to_string()
            } else if last_plugins.contains(&l.plugin_id) {
                "source failed to open before".to_string()
            } else {
                return None;
            };
            Some(format!("{}: {why}", l.plugin_id))
        })
        .collect()
}

/// What a search for one song needs (see `search_ctx`).
pub(crate) struct SearchCtx {
    order: Vec<String>,
    names: HashMap<String, String>,
    pick: Option<(String, String, Option<String>)>,
    q: ProviderSearchQuery,
    /// Uploads the person marked as wrong for this song.
    wrong: Vec<(String, String)>,
}

/// Leave out the uploads marked as wrong.
fn drop_wrong(results: &mut SearchResults, wrong: &[(String, String)]) {
    if wrong.is_empty() {
        return;
    }
    for (id, r) in results {
        if let Ok(r) = r {
            r.tracks
                .retain(|t| !wrong.iter().any(|(p, w)| p == id && *w == t.id));
        }
    }
}

/// What one `resolveStream` try gave.
pub(crate) enum Try {
    Got(ResolvedStream),
    /// The source answered but can't play it.
    Missing,
    /// The source itself is in trouble: no use asking it for another upload.
    Failed,
    /// It never answered (a poor signal): says nothing about the song.
    NoAnswer,
}

impl StreamMatcher {
    pub(crate) async fn try_source(
        &self,
        track: &Track,
        plugin: &str,
        source_ref: &str,
        quality: StreamQuality,
    ) -> Try {
        let req = StreamRequest {
            id: source_ref.into(),
            quality,
        };
        let began = std::time::Instant::now();
        let res = self.sources.resolve_stream(plugin, &req).await;
        let ms = began.elapsed().as_millis() as u64;
        match res {
            Ok(Some(s)) => {
                self.cooldowns.ok(plugin);
                info!(
                    "start timing: matcher resolveStream plugin={plugin} ref={source_ref} ms={ms} result=got"
                );
                Try::Got(remote_stream(track, plugin, source_ref, s, quality))
            }
            Ok(None) => {
                info!(
                    "start timing: matcher resolveStream plugin={plugin} ref={source_ref} ms={ms} result=cannot-play"
                );
                debug!(plugin, source_ref, "source cannot play this song");
                Try::Missing
            }
            Err(e) => {
                let hard = is_hard_error(&e);
                let cooled_ms = if is_no_answer(&e) {
                    self.cooldowns.no_answer(plugin, (self.clock)())
                } else if hard {
                    self.cooldowns.fail(plugin, (self.clock)())
                } else {
                    0
                };
                info!(
                    "start timing: matcher resolveStream plugin={plugin} ref={source_ref} ms={ms} result=failed cooldown_s={}",
                    cooled_ms / 1000
                );
                warn!(plugin, source_ref, error = %e, "resolveStream failed");
                // One refused video says nothing about the source's others.
                if is_no_answer(&e) {
                    Try::NoAnswer
                } else if hard {
                    Try::Failed
                } else {
                    Try::Missing
                }
            }
        }
    }

    fn remember(&self, track_id: &SereneId, plugin: &str, source_ref: &str) {
        self.last_good
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(
                track_id.clone(),
                (plugin.to_string(), source_ref.to_string(), (self.clock)()),
            );
    }

    pub(crate) fn forget(&self, track_id: &SereneId) {
        self.last_good
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(track_id);
    }

    fn recall(&self, track_id: &SereneId) -> Option<(String, String)> {
        let now = (self.clock)();
        let mut map = self.last_good.lock().unwrap_or_else(|e| e.into_inner());
        match map.get(track_id) {
            Some((p, r, at)) if now - at <= LAST_GOOD_TTL_MS => Some((p.clone(), r.clone())),
            Some(_) => {
                map.remove(track_id);
                None
            }
            None => None,
        }
    }

    /// What every search for `track` needs: the user's source order, plugin
    /// names, the saved pick and the query.
    async fn search_ctx(&self, track: &Track) -> Result<SearchCtx> {
        let order = self.sources.source_order().await?;
        let names: HashMap<String, String> = self
            .sources
            .runtime()
            .loaded()
            .into_iter()
            .map(|m| (m.id, m.name))
            .collect();
        let pick = self.library.stream_pick(&track.id).await?;
        let main = track
            .artists
            .iter()
            .find(|a| !a.featured)
            .or_else(|| track.artists.first())
            .map(|a| a.name.clone())
            .or_else(|| Some(track.artist_display.clone()).filter(|s| !s.is_empty()));
        let q = ProviderSearchQuery {
            text: Some(
                [main.clone().unwrap_or_default(), track.title.clone()]
                    .join(" ")
                    .trim()
                    .to_string(),
            ),
            title: Some(track.title.clone()),
            artist: main,
            album: track.album_title.clone(),
            duration_ms: track.duration_ms,
            isrc: track.isrc.clone(),
            types: vec![ProviderSearchType::Track],
            limit: Some(10),
            ..Default::default()
        };
        let wrong = wrong_uploads(&*self.library, &track.id).await?;
        let pick = pick.filter(|(p, r, _)| !wrong.iter().any(|(wp, wr)| wp == p && wr == r));
        Ok(SearchCtx {
            order,
            names,
            pick,
            q,
            wrong,
        })
    }

    pub(crate) async fn do_candidates(&self, track: &Track) -> Result<Vec<StreamCandidate>> {
        let cx = self.search_ctx(track).await?;
        let mut results = self
            .sources
            .search_all(&cx.q, Some(cx.order.clone()))
            .await?;
        drop_wrong(&mut results, &cx.wrong);
        let (results, wide) = self.search_wider(track, &cx, results, GOOD_MATCH).await;
        self.build_candidates(track, &cx, results, &wide).await
    }

    /// The candidates for playing a song now: every source is searched at
    /// once, but once one gives a good match the slow ones get only
    /// [`SEARCH_GRACE`] more (and nothing when every source the user ranks
    /// above it has answered). Also the sources not waited for.
    async fn search_for_resolve(
        &self,
        track: &Track,
        cooled: &[String],
        exclude: &[(String, String)],
    ) -> Result<(Vec<StreamCandidate>, Vec<String>)> {
        let cx = self.search_ctx(track).await?;
        let tasks: Vec<_> = cx
            .order
            .iter()
            .enumerate()
            .map(|(rank, id)| {
                let q = &cx.q;
                let (sources, wrong) = (&self.sources, &cx.wrong);
                let id = id.clone();
                let own = id.clone();
                (rank, id, async move {
                    match sources.search_all(q, Some(vec![own.clone()])).await {
                        Ok(mut v) => {
                            drop_wrong(&mut v, wrong);
                            v
                        }
                        Err(e) => vec![(own, Err(e))],
                    }
                })
            })
            .collect();
        let g = gather_searches(tasks, cooled, SEARCH_GRACE, |id, got| {
            // A source whose link was just refused does not end the wait: the
            // point is to hear from another one.
            !exclude.iter().any(|(p, _)| p == id)
                && got.iter().any(|(_, r)| {
                    r.as_ref()
                        .is_ok_and(|r| r.tracks.iter().any(|pt| rate(track, pt) >= GOOD_MATCH))
                })
        })
        .await;
        let (results, wide) = self
            .search_wider(track, &cx, g.results, MIN_AUTO_SCORE)
            .await;
        let cands = self.build_candidates(track, &cx, results, &wide).await?;
        Ok((cands, g.gave_up_on))
    }

    /// When nothing found reaches `enough`, search again in other words (see
    /// [`wordings`]) and look through ordinary uploads too. Small artists are
    /// often put online by somebody else, or under another spelling, and the
    /// "artist title" search then finds nothing. An upload that is not a sure
    /// match gets a score too low to play by itself.
    async fn search_wider(
        &self,
        track: &Track,
        cx: &SearchCtx,
        mut results: SearchResults,
        enough: f32,
    ) -> (SearchResults, WideScores) {
        let mut wide = WideScores::new();
        let found = results
            .iter()
            .filter_map(|(_, r)| r.as_ref().ok())
            .flat_map(|r| &r.tracks)
            .any(|pt| rate(track, pt) >= enough);
        // No source answered at all: there is no signal, not a wrong word.
        if found || !results.iter().any(|(_, r)| r.is_ok()) {
            return (results, wide);
        }
        let mut seen: HashSet<(String, String)> = results
            .iter()
            .filter_map(|(id, r)| r.as_ref().ok().map(|r| (id, r)))
            .flat_map(|(id, r)| r.tracks.iter().map(|t| (id.clone(), t.id.clone())))
            .collect();
        let artist = cx.q.artist.clone().unwrap_or_default();
        for round in wordings(&track.title, &artist) {
            // Every source by itself: a slow one used to take the finds of all
            // the others with it.
            let each = round
                .into_iter()
                .flat_map(|text| cx.order.iter().map(move |id| (text.clone(), id.clone())));
            let searches = each.map(|(text, id)| {
                let q = ProviderSearchQuery {
                    text: Some(text),
                    album: None,
                    duration_ms: None,
                    isrc: None,
                    uploads: Some(true),
                    limit: Some(25),
                    ..cx.q.clone()
                };
                async move {
                    let search = self.sources.search_all(&q, Some(vec![id]));
                    tokio::time::timeout(WIDER_SEARCH_MAX, search).await
                }
            });
            let mut sure = false;
            for more in futures::future::join_all(searches).await {
                let Ok(Ok(mut more)) = more else { continue };
                drop_wrong(&mut more, &cx.wrong);
                for (id, r) in more {
                    let Ok(mut r) = r else { continue };
                    // Only what could be the song: such a search brings many others.
                    r.tracks.retain(|pt| {
                        let key = (id.clone(), pt.id.clone());
                        if seen.contains(&key) {
                            return false;
                        }
                        let Some(s) = judge(track, pt).filter(|s| *s >= WIDER_KEEP) else {
                            return false;
                        };
                        sure |= s >= enough;
                        seen.insert(key.clone());
                        wide.insert(key, s);
                        true
                    });
                    if !r.tracks.is_empty() {
                        results.push((id, Ok(r)));
                    }
                }
            }
            if sure {
                info!(title = %track.title, "found with a wider search");
                break;
            }
        }
        (results, wide)
    }

    /// Score and order what the sources' searches gave (plus the song's
    /// saved links) into candidates, best first.
    async fn build_candidates(
        &self,
        track: &Track,
        cx: &SearchCtx,
        mut results: SearchResults,
        wide: &WideScores,
    ) -> Result<Vec<StreamCandidate>> {
        let SearchCtx {
            order,
            names,
            pick,
            wrong,
            ..
        } = cx;
        let rank = |id: &str| order.iter().position(|o| o == id).unwrap_or(usize::MAX);
        results.retain(|(id, _)| order.contains(id));
        results.sort_by_key(|(id, _)| rank(id));

        let mut out: Vec<(usize, StreamCandidate)> = Vec::new();
        let mut search_failed: Vec<String> = Vec::new();
        for (plugin, res) in results {
            let r = match res {
                Ok(r) => r,
                Err(e) => {
                    search_failed.push(plugin.clone());
                    debug!(plugin = %plugin, error = %e, "search failed, skipping source");
                    continue;
                }
            };
            let name = names
                .get(&plugin)
                .cloned()
                .unwrap_or_else(|| plugin.clone());
            for pt in r.tracks {
                if out
                    .iter()
                    .any(|(_, c)| c.plugin_id == plugin && c.source_ref == pt.id)
                {
                    continue;
                }
                let artist_display = pt
                    .artists
                    .iter()
                    .map(|a| a.name.clone())
                    .collect::<Vec<_>>()
                    .join(", ");
                let label = candidate_label(
                    &name,
                    &pt.title,
                    pt.album.is_some(),
                    pt.artists.first().map(|a| a.name.as_str()).unwrap_or(""),
                    pt.kind.as_deref(),
                    pt.duration_ms,
                );
                let picked = pick
                    .as_ref()
                    .is_some_and(|(p, r, _)| p == &plugin && r == &pt.id);
                out.push((
                    rank(&plugin),
                    StreamCandidate {
                        track_id: track.id.clone(),
                        plugin_id: plugin.clone(),
                        source_ref: pt.id.clone(),
                        title: pt.title.clone(),
                        artist_display,
                        album_title: pt.album.as_ref().map(|a| a.title.clone()),
                        duration_ms: pt.duration_ms,
                        score: wide
                            .get(&(plugin.clone(), pt.id.clone()))
                            .copied()
                            .unwrap_or_else(|| rate(track, &pt)),
                        label,
                        picked,
                    },
                ));
            }
        }
        // A song that came from a source plugin (or was linked to one by the
        // catalog) already knows its source id: offer that link, scored by
        // the link's confidence, even when a fresh search doesn't return it.
        let links = self
            .library
            .provider_links(EntityType::Track, &track.id)
            .await
            .unwrap_or_default();
        for link in links.into_iter().filter(|l| {
            order.contains(&l.plugin_id)
                && !wrong
                    .iter()
                    .any(|(p, r)| *p == l.plugin_id && *r == l.provider_ref)
        }) {
            if let Some((_, c)) = out
                .iter_mut()
                .find(|(_, c)| c.plugin_id == link.plugin_id && c.source_ref == link.provider_ref)
            {
                c.score = c.score.max(link.confidence);
                continue;
            }
            // Its source could not even search: a last resort, after all others.
            let score = if search_failed.contains(&link.plugin_id) {
                link.confidence.min(MIN_AUTO_SCORE)
            } else {
                link.confidence.clamp(0.0, 1.0)
            };
            let name = names
                .get(&link.plugin_id)
                .cloned()
                .unwrap_or_else(|| link.plugin_id.clone());
            let label = candidate_label(
                &name,
                &track.title,
                track.album_title.is_some(),
                "",
                None,
                track.duration_ms,
            );
            let picked = pick
                .as_ref()
                .is_some_and(|(p, r, _)| p == &link.plugin_id && r == &link.provider_ref);
            out.push((
                rank(&link.plugin_id),
                StreamCandidate {
                    track_id: track.id.clone(),
                    plugin_id: link.plugin_id.clone(),
                    source_ref: link.provider_ref.clone(),
                    title: track.title.clone(),
                    artist_display: track.artist_display.clone(),
                    album_title: track.album_title.clone(),
                    duration_ms: track.duration_ms,
                    score,
                    label,
                    picked,
                },
            ));
        }
        // Good matches (score >= GOOD_MATCH) go by the user's source order,
        // best score first within one source; weaker matches follow, best
        // first. Scores within 0.0001 tie and go by source order (stable).
        out.sort_by(|(ra, a), (rb, b)| {
            let (ga, gb) = (a.score >= GOOD_MATCH, b.score >= GOOD_MATCH);
            if ga != gb {
                return gb.cmp(&ga);
            }
            if ga && ra != rb {
                return ra.cmp(rb);
            }
            if (a.score - b.score).abs() < 1e-4 {
                ra.cmp(rb)
            } else {
                b.score.total_cmp(&a.score)
            }
        });
        let mut out: Vec<StreamCandidate> = out.into_iter().map(|(_, c)| c).collect();
        if let Some((plugin, source_ref, label)) = pick.clone() {
            if !out
                .iter()
                .any(|c| c.plugin_id == plugin && c.source_ref == source_ref)
            {
                out.push(StreamCandidate {
                    track_id: track.id.clone(),
                    title: label.clone().unwrap_or_else(|| source_ref.clone()),
                    artist_display: track.artist_display.clone(),
                    album_title: None,
                    duration_ms: None,
                    score: 0.0,
                    label: label.unwrap_or_else(|| format!("{source_ref} \u{b7} {plugin}")),
                    picked: true,
                    plugin_id: plugin,
                    source_ref,
                });
            }
        }
        Ok(out)
    }

    pub(crate) async fn do_resolve(
        &self,
        track: &Track,
        quality: StreamQuality,
        exclude: &[(String, String)],
    ) -> Result<ResolvedStream> {
        let began = std::time::Instant::now();
        let online_first = self.play_order_online_first().await;
        // A copy on the phone of an upload marked as wrong is not used either.
        let wrong = wrong_uploads(&*self.library, &track.id).await?;
        let not_these = [exclude, &wrong].concat();
        info!(
            "start timing: matcher play order ms={} online_first={online_first}",
            began.elapsed().as_millis()
        );
        if !online_first {
            let phone = std::time::Instant::now();
            let found = self.resolve_on_phone(track, quality, &not_these).await?;
            info!(
                "start timing: matcher phone copy lookup ms={} found={}",
                phone.elapsed().as_millis(),
                found.is_some()
            );
            if let Some(s) = found {
                return Ok(s);
            }
        }
        match self.resolve_online(track, quality, exclude, &wrong).await {
            Err(e @ (SereneError::NoStream(_) | SereneError::Network(_))) if online_first => {
                // Every online step failed: a phone copy is the last chance.
                match self.resolve_on_phone(track, quality, &not_these).await? {
                    Some(s) => Ok(s),
                    None => Err(e),
                }
            }
            other => other,
        }
    }

    /// The "Play order" setting (device only): true for "online_first". A
    /// missing, unreadable or unknown value means "phone_first".
    async fn play_order_online_first(&self) -> bool {
        match self.library.device_setting(PLAY_ORDER_KEY).await {
            Ok(Some(v)) => v.as_str() == Some("online_first"),
            _ => false,
        }
    }

    /// (a) a finished download (any "Done" row, smart-download cache copies
    /// included), then (b) a local file. `None` when there is neither.
    async fn resolve_on_phone(
        &self,
        track: &Track,
        quality: StreamQuality,
        exclude: &[(String, String)],
    ) -> Result<Option<ResolvedStream>> {
        let excluded = |p: &str, r: &str| exclude.iter().any(|(ep, er)| ep == p && er == r);
        // (a) a finished download
        if let Some(d) = self.device.download(&track.id).await? {
            if d.status == DownloadStatus::Done {
                if let Some(path) = d.file_path.clone() {
                    if file_exists(&path).await {
                        let s = ResolvedStream {
                            track_id: track.id.clone(),
                            url: file_url(&path),
                            origin: StreamOrigin::Downloaded,
                            plugin_id: d
                                .plugin_id
                                .clone()
                                .unwrap_or_else(|| LOCAL_PLUGIN_ID.into()),
                            source_ref: d.source_ref.clone().unwrap_or(path),
                            format: d.format,
                            bitrate_kbps: d.bitrate_kbps,
                            sample_rate_hz: None,
                            expires_at: None,
                            headers: Default::default(),
                            loudness_lufs: track.loudness_lufs,
                            quality,
                        };
                        if !excluded(&s.plugin_id, &s.source_ref) {
                            if let Err(e) =
                                self.device.touch_download(&track.id, (self.clock)()).await
                            {
                                debug!(error = %e, "touch_download failed");
                            }
                            return Ok(Some(s));
                        }
                    } else {
                        warn!(path = %path, "downloaded file is missing, using another source");
                    }
                }
            }
        }
        // (b) a local file
        if let Some(f) = self.device.local_file_for_track(&track.id).await? {
            if !file_exists(&f.path).await {
                warn!(path = %f.path, "local file is missing, using another source");
            } else if !excluded(LOCAL_PLUGIN_ID, &f.path) {
                return Ok(Some(ResolvedStream {
                    track_id: track.id.clone(),
                    url: file_url(&f.path),
                    origin: StreamOrigin::LocalFile,
                    plugin_id: LOCAL_PLUGIN_ID.into(),
                    source_ref: f.path,
                    format: None,
                    bitrate_kbps: None,
                    sample_rate_hz: None,
                    expires_at: None,
                    headers: Default::default(),
                    loudness_lufs: track.loudness_lufs,
                    quality,
                }));
            }
        }
        Ok(None)
    }

    /// The online steps: saved pick, last good, sure links, then search, in
    /// the user's per-source order.
    async fn resolve_online(
        &self,
        track: &Track,
        quality: StreamQuality,
        exclude: &[(String, String)],
        wrong: &[(String, String)],
    ) -> Result<ResolvedStream> {
        let started = std::time::Instant::now();
        let excluded = |p: &str, r: &str| {
            exclude
                .iter()
                .chain(wrong)
                .any(|(ep, er)| ep == p && er == r)
        };
        // The user's source order. When it changed since the last song, the
        // remembered "last good" sources were chosen under the old order.
        let order = self.sources.source_order().await?;
        info!(
            "start timing: matcher source order ms={} order={order:?}",
            started.elapsed().as_millis()
        );
        {
            let mut last = self.last_order.lock().unwrap_or_else(|e| e.into_inner());
            if *last != order {
                if !last.is_empty() {
                    self.last_good
                        .lock()
                        .unwrap_or_else(|e| e.into_inner())
                        .clear();
                }
                *last = order.clone();
            }
        }
        // (c) the saved pick (kept if it fails)
        let pick = self.library.stream_pick(&track.id).await?;
        info!(
            "start timing: matcher saved pick ms={} has_pick={}",
            started.elapsed().as_millis(),
            pick.is_some()
        );
        // Sources whose stream calls just failed hard: left to the end.
        let cooled: Vec<String> = self
            .cooldowns
            .cooling((self.clock)())
            .into_iter()
            .filter(|id| order.contains(id))
            .collect();
        if !cooled.is_empty() {
            info!(
                "start timing: matcher cooled-down sources={cooled:?} (left: {})",
                cooled
                    .iter()
                    .map(|id| format!("{id} {}s", self.cooldowns.left(id, (self.clock)()) / 1000))
                    .collect::<Vec<_>>()
                    .join(", ")
            );
        }
        let mut tried: Vec<(String, String)> = [exclude, wrong].concat();
        // Plugins whose stream the player could not open go last.
        let mut failed_plugins: Vec<String> = Vec::new();
        // Known or good matches whose source did not answer in time.
        let unanswered = std::sync::Mutex::new(Vec::<(String, String)>::new());
        let no_answer = |p: &str, r: &str| {
            let mut list = unanswered.lock().unwrap_or_else(|e| e.into_inner());
            list.push((p.to_string(), r.to_string()));
        };
        let mut last_plugins: Vec<String> = exclude.iter().map(|(p, _)| p.clone()).collect();
        if let Some((plugin, source_ref, _)) = &pick {
            if !excluded(plugin, source_ref) {
                tried.push((plugin.clone(), source_ref.clone()));
                match self.try_source(track, plugin, source_ref, quality).await {
                    Try::Got(s) => {
                        info!(
                            "start timing: matcher resolved (saved pick) ms={} plugin={plugin}",
                            started.elapsed().as_millis()
                        );
                        return Ok(s);
                    }
                    Try::NoAnswer => no_answer(plugin, source_ref),
                    _ => {}
                }
                warn!(plugin = %plugin, source_ref = %source_ref, "saved pick failed, falling back");
            }
        } else if let Some((plugin, source_ref)) = self.recall(&track.id) {
            info!("start timing: matcher last good source {plugin} is tried first");
            // (c2) the source that worked last time (saves a search)
            if excluded(&plugin, &source_ref) {
                self.forget(&track.id);
            } else if cooled.contains(&plugin) {
                info!("start timing: matcher last good source {plugin} skipped (cooling down)");
            } else {
                tried.push((plugin.clone(), source_ref.clone()));
                match self.try_source(track, &plugin, &source_ref, quality).await {
                    Try::Got(s) => {
                        info!(
                            "start timing: matcher resolved (last good) ms={} plugin={plugin}",
                            started.elapsed().as_millis()
                        );
                        return Ok(s);
                    }
                    Try::NoAnswer => {
                        no_answer(&plugin, &source_ref);
                        self.forget(&track.id);
                    }
                    _ => self.forget(&track.id),
                }
            }
        }
        // (c3) a sure link to an enabled source (the song came from that
        // source's search, or the catalog linked it): try it before searching
        // every source. Sources in the user's order.
        let rank = |id: &str| order.iter().position(|o| o == id).unwrap_or(usize::MAX);
        let all_links: Vec<ProviderLink> = self
            .library
            .provider_links(EntityType::Track, &track.id)
            .await
            .unwrap_or_default();
        let skipped = direct_link_skips(&all_links, &order, &tried, &last_plugins);
        let sure = |l: &&ProviderLink| {
            order.contains(&l.plugin_id) && l.confidence >= DIRECT_LINK_CONFIDENCE
        };
        let resting_links: Vec<(String, String)> = all_links
            .iter()
            .filter(sure)
            .filter(|l| cooled.contains(&l.plugin_id))
            .map(|l| (l.plugin_id.clone(), l.provider_ref.clone()))
            .collect();
        let mut links: Vec<ProviderLink> = all_links
            .into_iter()
            .filter(|l| {
                order.contains(&l.plugin_id)
                    && l.confidence >= DIRECT_LINK_CONFIDENCE
                    && !tried
                        .iter()
                        .any(|(p, r)| p == &l.plugin_id && r == &l.provider_ref)
                    && !last_plugins.contains(&l.plugin_id)
                    && !cooled.contains(&l.plugin_id)
            })
            .collect();
        links.sort_by_key(|l| rank(&l.plugin_id));
        // Only when the best-ranked source has a sure link: otherwise a
        // higher-priority source may have the song too, so search.
        let best_source = order
            .iter()
            .find(|o| !last_plugins.contains(o) && !cooled.contains(o))
            .cloned();
        let use_direct = links
            .first()
            .is_some_and(|l| best_source.as_ref() == Some(&l.plugin_id));
        info!(
            "start timing: matcher direct link ms={} use={use_direct} usable={} skipped=[{}] best_source={}",
            started.elapsed().as_millis(),
            links.len(),
            skipped.join(", "),
            best_source.as_deref().unwrap_or("-")
        );
        if use_direct {
            for l in links {
                tried.push((l.plugin_id.clone(), l.provider_ref.clone()));
                match self
                    .try_source(track, &l.plugin_id, &l.provider_ref, quality)
                    .await
                {
                    Try::Got(s) => {
                        if pick.is_none() {
                            self.remember(&track.id, &l.plugin_id, &l.provider_ref);
                        }
                        info!(
                            "start timing: matcher resolved (direct link) ms={} plugin={}",
                            started.elapsed().as_millis(),
                            l.plugin_id
                        );
                        return Ok(s);
                    }
                    Try::Missing => {}
                    Try::Failed => failed_plugins.push(l.plugin_id.clone()),
                    Try::NoAnswer => {
                        no_answer(&l.plugin_id, &l.provider_ref);
                        failed_plugins.push(l.plugin_id.clone());
                    }
                }
            }
        }
        // (d) search the sources, but don't wait for the slowest one once a
        // good match is in (see `gather_searches`), then race the best two
        // candidates from different sources.
        let search_started = std::time::Instant::now();
        let (cands, gave_up_on) = self.search_for_resolve(track, &cooled, exclude).await?;
        info!(
            "start timing: matcher stream candidates searched ms={} n={} gave_up_on={gave_up_on:?} (no direct link or it failed)",
            search_started.elapsed().as_millis(),
            cands.len()
        );
        last_plugins.dedup();
        // A song no source finds (or finds only weakly): say what came back
        // and how close it was, so the log shows why it was turned down.
        if !cands.iter().any(|c| c.score >= MIN_AUTO_SCORE) {
            let mut near: Vec<_> = cands.iter().collect();
            near.sort_by(|a, b| b.score.total_cmp(&a.score));
            let near: Vec<String> = near
                .iter()
                .take(5)
                .map(|c| format!("{:.2} {} ({})", c.score, c.label, c.plugin_id))
                .collect();
            warn!(
                title = %track.title,
                artist = %track.artist_display,
                "no good match: closest {near:?} (needs {MIN_AUTO_SCORE})"
            );
        }
        let mut cands = cands;
        cands.sort_by_key(|c| last_plugins.contains(&c.plugin_id)); // stable
        // Cooling sources wait for the good matches of the others, but a weak
        // match (often another recording) does not go before their good ones.
        let (good, weak): (Vec<_>, Vec<_>) = cands
            .into_iter()
            .filter(|c| c.score >= MIN_AUTO_SCORE)
            .partition(|c| c.score >= GOOD_MATCH);
        let healthy = |v: Vec<StreamCandidate>| -> (Vec<_>, Vec<_>) {
            v.into_iter().partition(|c| !cooled.contains(&c.plugin_id))
        };
        let (primary, fallback) = healthy(good);
        let (weak, weak_cooled) = healthy(weak);
        if !primary.is_empty() {
            let mut skipped: Vec<&str> = fallback.iter().map(|c| c.plugin_id.as_str()).collect();
            skipped.dedup();
            if !skipped.is_empty() {
                info!(
                    "start timing: matcher skipped cooled-down sources={skipped:?} (others exist)"
                );
            }
        }
        let this = self;
        let any_weak = !weak.is_empty() || !weak_cooled.is_empty();
        for (n, queue) in [primary, fallback, weak, weak_cooled]
            .into_iter()
            .enumerate()
        {
            // A weak match is often another song. Before one plays, the links
            // known to be right get one more chance: their source only did
            // not answer in time, or was resting.
            if n == 2 && any_weak {
                let mut again =
                    std::mem::take(&mut *unanswered.lock().unwrap_or_else(|e| e.into_inner()));
                for l in &resting_links {
                    if !tried.contains(l) {
                        tried.push(l.clone());
                        again.push(l.clone());
                    }
                }
                for (plugin, source_ref) in again {
                    info!("start timing: matcher asks {plugin} again before a weak match");
                    if let Try::Got(s) = this.try_source(track, &plugin, &source_ref, quality).await
                    {
                        if pick.is_none() {
                            self.remember(&track.id, &plugin, &source_ref);
                        }
                        return Ok(s);
                    }
                }
            }
            let mut i = 0;
            while i < queue.len() {
                let eligible =
                    |c: &StreamCandidate, tried: &[(String, String)], failed: &[String]| {
                        !tried
                            .iter()
                            .any(|(p, r)| p == &c.plugin_id && r == &c.source_ref)
                            && !failed.contains(&c.plugin_id)
                    };
                if !eligible(&queue[i], &tried, &failed_plugins) {
                    i += 1;
                    continue;
                }
                // Race partner: the next eligible candidate from another
                // source that is about as good.
                let first = queue[i].clone();
                let partner = queue[i + 1..]
                    .iter()
                    .find(|c| {
                        eligible(c, &tried, &failed_plugins)
                            && c.plugin_id != first.plugin_id
                            && (c.score >= GOOD_MATCH || c.score >= first.score - 0.05)
                    })
                    .cloned();
                let group: Vec<StreamCandidate> = std::iter::once(first).chain(partner).collect();
                for c in &group {
                    tried.push((c.plugin_id.clone(), c.source_ref.clone()));
                }
                let raced: Vec<String> = group.iter().map(|c| c.plugin_id.clone()).collect();
                let race_started = std::time::Instant::now();
                let (won, failed) = race_first(
                    group
                        .iter()
                        .map(|c| async move {
                            match this
                                .try_source(track, &c.plugin_id, &c.source_ref, quality)
                                .await
                            {
                                Try::Got(s) => Some(Ok(s)),
                                Try::Missing => None,
                                Try::Failed => Some(Err(())),
                                Try::NoAnswer => {
                                    if c.score >= GOOD_MATCH {
                                        no_answer(&c.plugin_id, &c.source_ref);
                                    }
                                    Some(Err(()))
                                }
                            }
                        })
                        .collect(),
                )
                .await;
                if raced.len() > 1 {
                    info!(
                        "start timing: matcher race raced={raced:?} winner={} ms={}",
                        won.as_ref()
                            .map_or("none", |(i, _)| group[*i].plugin_id.as_str()),
                        race_started.elapsed().as_millis()
                    );
                }
                for i in failed {
                    // A failing source is not asked again for this song.
                    failed_plugins.push(group[i].plugin_id.clone());
                }
                if let Some((w, s)) = won {
                    let c = &group[w];
                    if pick.is_none() {
                        self.remember(&track.id, &c.plugin_id, &c.source_ref);
                    }
                    info!(
                        "start timing: matcher resolved (search) ms={} plugin={} score={:.2} raced={}",
                        started.elapsed().as_millis(),
                        c.plugin_id,
                        c.score,
                        raced.len() > 1
                    );
                    return Ok(s);
                }
                i += 1;
            }
        }
        Err(SereneError::NoStream(format!(
            "{} \u{b7} {}",
            track.title, track.artist_display
        )))
    }
}
#[cfg(test)]
mod tests {
    use super::{candidate_label, file_url, version_kind};

    #[test]
    fn source_kind_decides_the_label() {
        let k =
            |title: &str, album: bool, kind: Option<&str>| version_kind(title, album, "Chan", kind);
        assert_eq!(k("X", false, Some("official_audio")), "Official audio");
        assert_eq!(k("X", false, Some("music_video")), "Music video");
        assert_eq!(k("X", false, Some("live")), "Live");
        assert_eq!(k("X", false, Some("lyric_video")), "Lyric video");
        assert_eq!(k("X", true, Some("upload")), "Upload \u{b7} Chan");
        // A kind beats what the title says.
        assert_eq!(
            k("X (Live)", false, Some("official_audio")),
            "Official audio"
        );
        // The 0.3.1 kinds.
        assert_eq!(k("X", false, Some("remix")), "Remix");
        assert_eq!(k("X", false, Some("cover")), "Cover \u{b7} Chan");
        assert_eq!(k("X", true, Some("cover")), "Cover \u{b7} Chan");
        assert_eq!(k("X", false, Some("extended")), "Extended");
        assert_eq!(k("X", false, Some("sped_up")), "Sped up");
        assert_eq!(k("X (Slowed + Reverb)", false, Some("sped_up")), "Slowed");
        assert_eq!(k("X nightcore", false, Some("sped_up")), "Nightcore");
        // Unknown or missing: the old title rule.
        assert_eq!(k("X (Live)", false, Some("unknown")), "Live \u{b7} Chan");
        assert_eq!(k("X", true, None), "Official audio");
        assert_eq!(k("X", false, None), "Video \u{b7} Chan");
        assert_eq!(
            candidate_label(
                "Serene DLP",
                "X",
                false,
                "Chan",
                Some("live"),
                Some(281_000)
            ),
            "Serene DLP \u{b7} Live \u{b7} 4:41"
        );
    }

    /// Plugin JSON (the shape serene-dlp 0.3.0 returns) to the switch-source label.
    #[test]
    fn a_plugin_kind_survives_to_the_label() {
        let json = |kind: &str| {
            format!(
                r#"{{"id":"abc","title":"X","artists":[{{"name":"Chan"}}],"album":{{"id":"b","title":"Alb"}},"durationMs":281000,"kind":"{kind}"}}"#
            )
        };
        let label = |kind: &str| {
            let pt: serene_types::ProviderTrack = serde_json::from_str(&json(kind)).unwrap();
            assert_eq!(pt.kind.as_deref(), Some(kind));
            candidate_label(
                "Serene DLP",
                &pt.title,
                pt.album.is_some(),
                pt.artists.first().map(|a| a.name.as_str()).unwrap_or(""),
                pt.kind.as_deref(),
                pt.duration_ms,
            )
        };
        // Even with an album present, the kind decides, not "Official audio".
        assert_eq!(label("music_video"), "Serene DLP · Music video · 4:41");
        assert_eq!(label("live"), "Serene DLP · Live · 4:41");
        assert_eq!(label("lyric_video"), "Serene DLP · Lyric video · 4:41");
        assert_eq!(label("upload"), "Serene DLP · Upload · Chan · 4:41");
        assert_eq!(
            label("official_audio"),
            "Serene DLP · Official audio · 4:41"
        );
        // The 0.3.1 kinds.
        assert_eq!(label("remix"), "Serene DLP · Remix · 4:41");
        assert_eq!(label("cover"), "Serene DLP · Cover · Chan · 4:41");
        assert_eq!(label("sped_up"), "Serene DLP · Sped up · 4:41");
        assert_eq!(label("extended"), "Serene DLP · Extended · 4:41");
    }

    #[test]
    fn file_urls() {
        assert_eq!(file_url("C:\\Music\\a b.mp3"), "file:///C:/Music/a%20b.mp3");
        assert_eq!(
            file_url("/storage/emulated/0/Music/x.flac"),
            "file:///storage/emulated/0/Music/x.flac"
        );
        assert_eq!(file_url("\\\\nas\\music\\x.mp3"), "file://nas/music/x.mp3");
        assert_eq!(file_url("content://media/1"), "content://media/1");
    }
}

#[cfg(test)]
mod timing_tests {
    use super::{SearchResults, gather_searches, race_first};
    use std::time::{Duration, Instant};

    /// A search that answers after `ms` with no tracks (the id is what counts).
    fn task(
        rank: usize,
        id: &str,
        ms: u64,
    ) -> (
        usize,
        String,
        impl std::future::Future<Output = SearchResults>,
    ) {
        let own = id.to_string();
        (rank, id.to_string(), async move {
            tokio::time::sleep(Duration::from_millis(ms)).await;
            vec![(own, Ok(Default::default()))]
        })
    }

    fn ids(g: &super::Gathered) -> Vec<String> {
        let mut v: Vec<String> = g.results.iter().map(|(id, _)| id.clone()).collect();
        v.sort();
        v
    }

    #[tokio::test]
    async fn a_slow_source_does_not_delay_a_good_match_beyond_the_grace() {
        let began = Instant::now();
        // "top" is ranked first but takes 5 s; "fast" has the good match.
        let g = gather_searches(
            vec![task(0, "top", 5_000), task(1, "fast", 20)],
            &[],
            Duration::from_millis(150),
            |id, _| id == "fast",
        )
        .await;
        let took = began.elapsed();
        assert!(
            took >= Duration::from_millis(140),
            "waited the grace: {took:?}"
        );
        assert!(took < Duration::from_millis(1_000), "not the 5 s: {took:?}");
        assert_eq!(ids(&g), vec!["fast".to_string()]);
        assert_eq!(g.gave_up_on, vec!["top".to_string()]);
    }

    #[tokio::test]
    async fn a_good_match_from_the_top_source_goes_at_once() {
        let began = Instant::now();
        let g = gather_searches(
            vec![task(0, "top", 20), task(1, "slow", 5_000)],
            &[],
            Duration::from_secs(3),
            |id, _| id == "top",
        )
        .await;
        assert!(began.elapsed() < Duration::from_millis(1_000));
        assert_eq!(g.gave_up_on, vec!["slow".to_string()]);
    }

    #[tokio::test]
    async fn a_cooling_source_ranked_higher_is_not_waited_for() {
        let began = Instant::now();
        let g = gather_searches(
            vec![task(0, "cooling", 5_000), task(1, "fast", 20)],
            &["cooling".to_string()],
            Duration::from_secs(3),
            |id, _| id == "fast",
        )
        .await;
        assert!(began.elapsed() < Duration::from_millis(1_000));
        assert_eq!(g.gave_up_on, vec!["cooling".to_string()]);
    }

    #[tokio::test]
    async fn with_no_good_match_every_source_is_waited_for() {
        let g = gather_searches(
            vec![task(0, "a", 120), task(1, "b", 40)],
            &[],
            Duration::from_millis(10),
            |_, _| false,
        )
        .await;
        assert_eq!(ids(&g), vec!["a".to_string(), "b".to_string()]);
        assert!(g.gave_up_on.is_empty());
    }

    /// A resolver that answers after `ms`: Some(Ok(name)) a stream, Some(Err)
    /// a hard failure, None "can't play it".
    async fn resolver(
        ms: u64,
        out: Option<Result<&'static str, ()>>,
    ) -> Option<Result<&'static str, ()>> {
        tokio::time::sleep(Duration::from_millis(ms)).await;
        out
    }

    #[tokio::test]
    async fn the_race_picks_the_first_resolver() {
        let began = Instant::now();
        let (won, failed) = race_first(vec![
            resolver(3_000, Some(Ok("slow"))),
            resolver(20, Some(Ok("quick"))),
        ])
        .await;
        assert_eq!(won, Some((1, "quick")));
        assert!(failed.is_empty());
        assert!(
            began.elapsed() < Duration::from_millis(1_000),
            "the loser is dropped"
        );
    }

    #[tokio::test]
    async fn a_failed_racer_does_not_stop_the_other() {
        let (won, failed) = race_first(vec![
            resolver(10, Some(Err(()))),
            resolver(60, Some(Ok("b"))),
        ])
        .await;
        assert_eq!(won, Some((1, "b")));
        assert_eq!(failed, vec![0]);
        let (won, failed) = race_first(vec![resolver(10, None), resolver(20, Some(Err(())))]).await;
        assert_eq!(won, None);
        assert_eq!(failed, vec![1]);
    }
}
