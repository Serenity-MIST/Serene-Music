//! Candidates and stream resolving: downloads, local files, saved picks, then
//! the best-scoring candidates from the enabled sources.

use crate::StreamMatcher;
use crate::score::{MIN_AUTO_SCORE, score};
use serene_types::*;
use std::collections::HashMap;
use tracing::{debug, info, warn};

/// How long the last good source of a song is remembered in memory.
pub(crate) const LAST_GOOD_TTL_MS: i64 = 30 * 60 * 1000;

/// A candidate at least this good is "the same song": among these the
/// user's source order decides, not the score.
pub(crate) const GOOD_MATCH: f32 = 0.75;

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

/// What one `resolveStream` try gave.
pub(crate) enum Try {
    Got(ResolvedStream),
    /// The source answered but can't play it.
    Missing,
    /// The call failed.
    Failed,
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
                info!("start timing: matcher resolveStream plugin={plugin} ref={source_ref} ms={ms} result=got");
                Try::Got(remote_stream(track, plugin, source_ref, s, quality))
            }
            Ok(None) => {
                info!("start timing: matcher resolveStream plugin={plugin} ref={source_ref} ms={ms} result=cannot-play");
                debug!(plugin, source_ref, "source cannot play this song");
                Try::Missing
            }
            Err(e) => {
                info!("start timing: matcher resolveStream plugin={plugin} ref={source_ref} ms={ms} result=failed");
                warn!(plugin, source_ref, error = %e, "resolveStream failed");
                Try::Failed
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

    pub(crate) async fn do_candidates(&self, track: &Track) -> Result<Vec<StreamCandidate>> {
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
        let mut results = self.sources.search_all(&q, Some(order.clone())).await?;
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
                        score: score(track, &pt),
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
        for link in links
            .into_iter()
            .filter(|l| order.contains(&l.plugin_id) && !search_failed.contains(&l.plugin_id))
        {
            if let Some((_, c)) = out
                .iter_mut()
                .find(|(_, c)| c.plugin_id == link.plugin_id && c.source_ref == link.provider_ref)
            {
                c.score = c.score.max(link.confidence);
                continue;
            }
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
                    score: link.confidence.clamp(0.0, 1.0),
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
        if let Some((plugin, source_ref, label)) = pick {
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
        info!(
            "start timing: matcher play order ms={} online_first={online_first}",
            began.elapsed().as_millis()
        );
        if !online_first {
            let phone = std::time::Instant::now();
            let found = self.resolve_on_phone(track, quality, exclude).await?;
            info!(
                "start timing: matcher phone copy lookup ms={} found={}",
                phone.elapsed().as_millis(),
                found.is_some()
            );
            if let Some(s) = found {
                return Ok(s);
            }
        }
        match self.resolve_online(track, quality, exclude).await {
            Err(e @ (SereneError::NoStream(_) | SereneError::Network(_))) if online_first => {
                // Every online step failed: a phone copy is the last chance.
                match self.resolve_on_phone(track, quality, exclude).await? {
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
    ) -> Result<ResolvedStream> {
        let started = std::time::Instant::now();
        let excluded = |p: &str, r: &str| exclude.iter().any(|(ep, er)| ep == p && er == r);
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
        let mut tried: Vec<(String, String)> = exclude.to_vec();
        // Plugins whose stream the player could not open go last.
        let mut failed_plugins: Vec<String> = Vec::new();
        let mut last_plugins: Vec<String> = exclude.iter().map(|(p, _)| p.clone()).collect();
        if let Some((plugin, source_ref, _)) = &pick {
            if !excluded(plugin, source_ref) {
                tried.push((plugin.clone(), source_ref.clone()));
                if let Try::Got(s) = self.try_source(track, plugin, source_ref, quality).await {
                    info!("start timing: matcher resolved (saved pick) ms={} plugin={plugin}", started.elapsed().as_millis());
                    return Ok(s);
                }
                warn!(plugin = %plugin, source_ref = %source_ref, "saved pick failed, falling back");
            }
        } else if let Some((plugin, source_ref)) = self.recall(&track.id) {
            info!("start timing: matcher last good source {plugin} is tried first");
            // (c2) the source that worked last time (saves a search)
            if excluded(&plugin, &source_ref) {
                self.forget(&track.id);
            } else {
                tried.push((plugin.clone(), source_ref.clone()));
                match self.try_source(track, &plugin, &source_ref, quality).await {
                    Try::Got(s) => {
                        info!("start timing: matcher resolved (last good) ms={} plugin={plugin}", started.elapsed().as_millis());
                        return Ok(s);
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
        let mut links: Vec<ProviderLink> = all_links
            .into_iter()
            .filter(|l| {
                order.contains(&l.plugin_id)
                    && l.confidence >= DIRECT_LINK_CONFIDENCE
                    && !tried
                        .iter()
                        .any(|(p, r)| p == &l.plugin_id && r == &l.provider_ref)
                    && !last_plugins.contains(&l.plugin_id)
            })
            .collect();
        links.sort_by_key(|l| rank(&l.plugin_id));
        // Only when the best-ranked source has a sure link: otherwise a
        // higher-priority source may have the song too, so search.
        let best_source = order.iter().find(|o| !last_plugins.contains(o)).cloned();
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
                        info!("start timing: matcher resolved (direct link) ms={} plugin={}", started.elapsed().as_millis(), l.plugin_id);
                        return Ok(s);
                    }
                    Try::Missing => {}
                    Try::Failed => failed_plugins.push(l.plugin_id.clone()),
                }
            }
        }
        // (d) best candidates, best first (sources that failed to open last)
        let search_started = std::time::Instant::now();
        let mut cands = self.do_candidates(track).await?;
        info!(
            "start timing: matcher stream candidates searched ms={} n={} (no direct link or it failed)",
            search_started.elapsed().as_millis(),
            cands.len()
        );
        last_plugins.dedup();
        cands.sort_by_key(|c| last_plugins.contains(&c.plugin_id)); // stable
        for c in cands {
            if c.score < MIN_AUTO_SCORE {
                continue;
            }
            if tried
                .iter()
                .any(|(p, r)| p == &c.plugin_id && r == &c.source_ref)
                || failed_plugins.contains(&c.plugin_id)
            {
                continue;
            }
            match self
                .try_source(track, &c.plugin_id, &c.source_ref, quality)
                .await
            {
                Try::Got(s) => {
                    if pick.is_none() {
                        self.remember(&track.id, &c.plugin_id, &c.source_ref);
                    }
                    info!("start timing: matcher resolved (search) ms={} plugin={} score={:.2}", started.elapsed().as_millis(), c.plugin_id, c.score);
                    return Ok(s);
                }
                Try::Missing => {}
                // A failing source is not asked again for this song.
                Try::Failed => failed_plugins.push(c.plugin_id.clone()),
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
