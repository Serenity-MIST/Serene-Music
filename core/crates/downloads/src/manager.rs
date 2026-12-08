//! [`DownloadManager`]: manual and smart downloads.

use crate::tags::{self, Cover};
use crate::util::{current_month, ext_for_content_type, ext_for_format, file_url};
use async_trait::async_trait;
use futures::StreamExt;
use serene_types::traits::{DeviceStore, Downloads, LibraryStore, Matcher};
use serene_types::*;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};
use tokio::io::AsyncWriteExt;
use tokio::sync::broadcast;
use tokio_util::sync::CancellationToken;

/// One "MB" of a download setting is decimal (1,000,000 bytes), like the
/// pickers in the app: `storage_limit_mb` and `monthly_mobile_cap_mb` are
/// stored and compared in this unit (4300 MB is 4.3 GB). No GiB anywhere.
const MB: u64 = 1_000_000;
const DAY_MS: i64 = 86_400_000;
/// Size guess for a song when no finished download exists to average.
const DEFAULT_TRACK_BYTES: u64 = 8 * MB;
const MAX_ATTEMPTS: u32 = 3;
const PROGRESS_EVERY: Duration = Duration::from_millis(200);

struct State {
    conditions: DeviceConditions,
    paused: bool,
    /// Cancelled by `pause_all`; replaced by `resume_all`.
    global: CancellationToken,
    /// The download the worker is on right now.
    active: Option<(SereneId, CancellationToken)>,
}

/// Why a download can't run now.
struct Block {
    reason: &'static str,
    /// Status to put on the row.
    status: DownloadStatus,
    /// Nothing at all can run (no network).
    everything: bool,
}

enum Outcome {
    Done,
    /// `pause_all` stopped it; the partial file stays.
    Paused,
    /// `cancel` / `remove` stopped it.
    Aborted,
    /// Conditions changed mid-download; the partial file stays.
    Blocked(Block),
}

/// Manual and smart downloads. See the crate README.
pub struct DownloadManager {
    devices: Arc<dyn DeviceStore>,
    library: Arc<dyn LibraryStore>,
    matcher: Arc<dyn Matcher>,
    download_dir: PathBuf,
    client: reqwest::Client,
    st: Mutex<State>,
    worker: tokio::sync::Mutex<()>,
    tx: broadcast::Sender<DownloadEvent>,
}

fn new_item(id: &SereneId, origin: DownloadOrigin, reason: Option<String>) -> DownloadItem {
    DownloadItem {
        track_id: id.clone(),
        origin,
        allow_mobile: false,
        smart_reason: reason,
        status: DownloadStatus::Queued,
        plugin_id: None,
        source_ref: None,
        file_path: None,
        format: None,
        bitrate_kbps: None,
        bytes_total: None,
        bytes_done: 0,
        attempts: 0,
        last_error: None,
        requested_at: now_ms(),
        completed_at: None,
        last_played_at: None,
    }
}

fn size_of(d: &DownloadItem) -> u64 {
    d.bytes_total.unwrap_or(d.bytes_done)
}

fn blocked(
    rules: &DownloadRules,
    cond: &DeviceConditions,
    mobile_used: u64,
    origin: DownloadOrigin,
    allow_mobile: bool,
) -> Option<Block> {
    if cond.network == NetworkKind::None {
        return Some(Block {
            reason: "no network",
            status: DownloadStatus::Queued,
            everything: true,
        });
    }
    if origin == DownloadOrigin::Smart {
        if !rules.enabled {
            return Some(Block {
                reason: "smart downloads off",
                status: DownloadStatus::Queued,
                everything: false,
            });
        }
        if rules.only_while_charging && !cond.charging {
            return Some(Block {
                reason: "not charging",
                status: DownloadStatus::Queued,
                everything: false,
            });
        }
    }
    if cond.network == NetworkKind::Mobile {
        let ok = rules.network == NetworkPolicy::Any
            || (origin == DownloadOrigin::Manual && allow_mobile);
        if !ok {
            return Some(Block {
                reason: "waiting for Wi-Fi",
                status: DownloadStatus::WaitingWifi,
                everything: false,
            });
        }
        if rules
            .monthly_mobile_cap_mb
            .is_some_and(|c| mobile_used >= c as u64 * MB)
        {
            return Some(Block {
                reason: "mobile data cap reached",
                status: DownloadStatus::WaitingWifi,
                everything: false,
            });
        }
    }
    None
}

impl DownloadManager {
    /// `download_dir` should be an absolute path (the app's private files
    /// folder); it is created when the first download starts.
    pub fn new(
        device_store: Arc<dyn DeviceStore>,
        library: Arc<dyn LibraryStore>,
        matcher: Arc<dyn Matcher>,
        download_dir: PathBuf,
    ) -> Arc<Self> {
        let client = reqwest::Client::builder()
            .connect_timeout(Duration::from_secs(15))
            .read_timeout(Duration::from_secs(30))
            .no_gzip()
            .build()
            .unwrap_or_default();
        let (tx, _) = broadcast::channel(512);
        Arc::new(DownloadManager {
            devices: device_store,
            library,
            matcher,
            download_dir,
            client,
            st: Mutex::new(State {
                conditions: DeviceConditions::default(),
                paused: false,
                global: CancellationToken::new(),
                active: None,
            }),
            worker: tokio::sync::Mutex::new(()),
            tx,
        })
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn emit(&self, e: DownloadEvent) {
        let _ = self.tx.send(e);
    }

    fn conditions(&self) -> DeviceConditions {
        self.lock().conditions
    }

    fn part_path(&self, id: &SereneId) -> PathBuf {
        self.download_dir.join(format!("{id}.part"))
    }

    async fn remove_file_quiet(path: &Path) {
        if let Err(e) = tokio::fs::remove_file(path).await {
            if e.kind() != std::io::ErrorKind::NotFound {
                tracing::warn!("could not delete {}: {e}", path.display());
            }
        }
    }

    /// Stop the worker if it is on this song and wait until it lets go of the file.
    async fn stop_active(&self, id: &SereneId) {
        let token = self
            .lock()
            .active
            .as_ref()
            .filter(|(a, _)| a == id)
            .map(|(_, t)| t.clone());
        let Some(token) = token else { return };
        token.cancel();
        for _ in 0..300 {
            if self.lock().active.as_ref().is_none_or(|(a, _)| a != id) {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
    }

    async fn usage(&self) -> Result<StorageUsage> {
        let rules = self.devices.download_rules().await?;
        let mut u = StorageUsage {
            limit_bytes: rules.storage_limit_mb as u64 * MB,
            ..Default::default()
        };
        for d in self.devices.downloads(Some(DownloadStatus::Done)).await? {
            match d.origin {
                DownloadOrigin::Manual => u.manual_bytes += size_of(&d),
                DownloadOrigin::Smart => u.smart_bytes += size_of(&d),
            }
            u.files += 1;
        }
        u.mobile_bytes_this_month = self.devices.mobile_usage(&current_month()).await?;
        Ok(u)
    }

    async fn emit_storage(&self) {
        if let Ok(usage) = self.usage().await {
            self.emit(DownloadEvent::Storage { usage });
        }
    }

    // ----- manual requests -------------------------------------------------

    async fn queue_manual(
        &self,
        ids: &[SereneId],
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        let rules = self.devices.download_rules().await?;
        let cond = self.conditions();
        if rules.network == NetworkPolicy::WifiOnly
            && cond.network == NetworkKind::Mobile
            && !allow_mobile
        {
            return Ok(DownloadRequestOutcome {
                needs_mobile_confirmation: true,
                ..Default::default()
            });
        }
        let mut out = DownloadRequestOutcome::default();
        let mut seen = HashSet::new();
        for id in ids.iter().filter(|i| seen.insert((*i).clone())) {
            self.library
                .track(id)
                .await?
                .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
            if self.devices.local_file_for_track(id).await?.is_some() {
                out.already_downloaded += 1;
                continue;
            }
            match self.devices.download(id).await? {
                Some(mut d) => {
                    d.origin = DownloadOrigin::Manual;
                    d.smart_reason = None;
                    d.allow_mobile |= allow_mobile;
                    if d.status == DownloadStatus::Done {
                        out.already_downloaded += 1;
                    } else {
                        if d.status == DownloadStatus::Failed {
                            d.status = DownloadStatus::Queued;
                            d.attempts = 0;
                            d.last_error = None;
                        }
                        out.queued += 1;
                    }
                    self.devices.upsert_download(&d).await?;
                }
                None => {
                    self.devices
                        .upsert_download(&DownloadItem {
                            allow_mobile,
                            ..new_item(id, DownloadOrigin::Manual, None)
                        })
                        .await?;
                    out.queued += 1;
                    self.emit(DownloadEvent::Queued {
                        track_id: id.clone(),
                    });
                }
            }
        }
        Ok(out)
    }

    // ----- eviction --------------------------------------------------------

    /// Remove smart downloads until the done files fit the limit. Order: songs
    /// no longer wanted first (when `wanted` is known), then oldest played.
    /// Manual downloads are never touched. Returns (count, freed bytes).
    async fn evict(
        &self,
        rules: &DownloadRules,
        wanted: Option<&HashSet<SereneId>>,
    ) -> Result<(u32, u64)> {
        let limit = rules.storage_limit_mb as u64 * MB;
        let done = self.devices.downloads(Some(DownloadStatus::Done)).await?;
        let mut total: u64 = done.iter().map(size_of).sum();
        if total <= limit {
            return Ok((0, 0));
        }
        let mut smart: Vec<DownloadItem> = done
            .into_iter()
            .filter(|d| d.origin == DownloadOrigin::Smart)
            .collect();
        smart.sort_by_key(|d| {
            (
                wanted.is_some_and(|w| w.contains(&d.track_id)),
                d.last_played_at.or(d.completed_at).unwrap_or(0),
            )
        });
        let (mut count, mut freed) = (0u32, 0u64);
        for d in smart {
            if total <= limit {
                break;
            }
            let b = size_of(&d);
            if let Some(p) = &d.file_path {
                Self::remove_file_quiet(Path::new(p)).await;
            }
            self.devices.delete_download(&d.track_id).await?;
            self.emit(DownloadEvent::Removed {
                track_id: d.track_id.clone(),
            });
            total = total.saturating_sub(b);
            count += 1;
            freed += b;
        }
        if count > 0 {
            self.emit_storage().await;
        }
        Ok((count, freed))
    }

    // ----- one download ----------------------------------------------------

    async fn fail_item(&self, id: &SereneId, error: String) -> Result<()> {
        // The row may be gone (cancel/remove): don't bring it back.
        let Some(mut d) = self.devices.download(id).await? else {
            return Ok(());
        };
        d.attempts += 1;
        d.last_error = Some(error.clone());
        let terminal = d.attempts >= MAX_ATTEMPTS;
        d.status = if terminal {
            DownloadStatus::Failed
        } else {
            DownloadStatus::Queued
        };
        self.devices.upsert_download(&d).await?;
        if terminal {
            self.emit(DownloadEvent::Failed {
                track_id: id.clone(),
                error,
            });
        }
        Ok(())
    }

    async fn run_item(
        &self,
        mut item: DownloadItem,
        rules: &DownloadRules,
        global: &CancellationToken,
    ) -> Result<()> {
        let id = item.track_id.clone();
        let Some(track) = self.library.track(&id).await? else {
            item.attempts = MAX_ATTEMPTS;
            item.status = DownloadStatus::Failed;
            item.last_error = Some("song not found".into());
            self.devices.upsert_download(&item).await?;
            self.emit(DownloadEvent::Failed {
                track_id: id,
                error: "song not found".into(),
            });
            return Ok(());
        };
        let token = global.child_token();
        self.lock().active = Some((id.clone(), token.clone()));
        item.status = DownloadStatus::Downloading;
        self.devices.upsert_download(&item).await?;
        let result = self
            .download_file(&mut item, &track, rules, &token, global)
            .await;
        self.lock().active = None;
        match result {
            Ok(Outcome::Done) => {
                self.evict(rules, None).await?;
            }
            Ok(Outcome::Paused) => {
                if let Some(mut d) = self.devices.download(&id).await? {
                    d.status = DownloadStatus::Paused;
                    d.bytes_done = item.bytes_done;
                    self.devices.upsert_download(&d).await?;
                }
            }
            Ok(Outcome::Aborted) => {
                Self::remove_file_quiet(&self.part_path(&id)).await;
                self.devices.delete_download(&id).await?;
            }
            Ok(Outcome::Blocked(b)) => {
                if let Some(mut d) = self.devices.download(&id).await? {
                    d.status = b.status;
                    d.bytes_done = item.bytes_done;
                    self.devices.upsert_download(&d).await?;
                }
                self.emit(DownloadEvent::Waiting {
                    reason: b.reason.into(),
                });
            }
            Err(e) => {
                tracing::warn!("download of {id} failed: {e}");
                self.fail_item(&id, e.to_string()).await?;
            }
        }
        Ok(())
    }

    async fn request(&self, stream: &ResolvedStream, from: u64) -> Result<reqwest::Response> {
        let mut req = self.client.get(&stream.url);
        for (k, v) in &stream.headers {
            req = req.header(k, v);
        }
        if from > 0 {
            req = req.header("Range", format!("bytes={from}-"));
        }
        req.send()
            .await
            .map_err(|e| SereneError::Network(e.to_string()))
    }

    async fn download_file(
        &self,
        item: &mut DownloadItem,
        track: &Track,
        rules: &DownloadRules,
        token: &CancellationToken,
        global: &CancellationToken,
    ) -> Result<Outcome> {
        let id = track.id.clone();
        let stream = self.matcher.resolve(track, rules.quality).await?;
        if stream.url.starts_with("file://") {
            return Err(SereneError::InvalidInput(
                "this song is already on the device".into(),
            ));
        }
        let stopped = |token: &CancellationToken| {
            if token.is_cancelled() && !global.is_cancelled() {
                Outcome::Aborted
            } else {
                Outcome::Paused
            }
        };
        tokio::fs::create_dir_all(&self.download_dir)
            .await
            .map_err(|e| SereneError::Storage(e.to_string()))?;
        let part = self.part_path(&id);
        let mut existing = tokio::fs::metadata(&part)
            .await
            .map(|m| m.len())
            .unwrap_or(0);

        let mut resp = tokio::select! {
            _ = token.cancelled() => return Ok(stopped(token)),
            r = self.request(&stream, existing) => r?,
        };
        if resp.status().as_u16() == 416 && existing > 0 {
            // The partial file is not usable: start again.
            Self::remove_file_quiet(&part).await;
            existing = 0;
            resp = self.request(&stream, 0).await?;
        }
        let status = resp.status();
        if !status.is_success() {
            return Err(SereneError::Network(format!("server answered {status}")));
        }
        let resumed = existing > 0 && status.as_u16() == 206;
        if !resumed {
            existing = 0;
        }
        let body_len = resp.content_length();
        let total = if resumed {
            resp.headers()
                .get("content-range")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.rsplit('/').next())
                .and_then(|t| t.trim().parse::<u64>().ok())
                .or(body_len.map(|l| l + existing))
        } else {
            body_len
        };
        let ext = stream
            .format
            .and_then(ext_for_format)
            .or_else(|| {
                resp.headers()
                    .get("content-type")
                    .and_then(|v| v.to_str().ok())
                    .and_then(ext_for_content_type)
            })
            .unwrap_or("bin");
        if let (Some(free), Some(t)) = (self.conditions().free_bytes, total) {
            if t.saturating_sub(existing) > free {
                return Err(SereneError::Storage("not enough free space".into()));
            }
        }

        item.plugin_id = Some(stream.plugin_id.clone());
        item.source_ref = Some(stream.source_ref.clone());
        item.format = stream.format;
        item.bitrate_kbps = stream.bitrate_kbps;
        item.bytes_total = total;
        item.bytes_done = existing;
        self.devices.upsert_download(item).await?;

        let mut file = if resumed {
            tokio::fs::OpenOptions::new().append(true).open(&part).await
        } else {
            tokio::fs::File::create(&part).await
        }
        .map_err(|e| SereneError::Storage(e.to_string()))?;

        let mut body = resp.bytes_stream();
        let mut written = existing;
        let mut pending_mobile = 0u64;
        let mut last_flush = Instant::now();
        let mut early: Option<Outcome> = None;
        let copy: Result<()> = async {
            loop {
                let chunk = tokio::select! {
                    _ = token.cancelled() => {
                        early = Some(stopped(token));
                        break;
                    }
                    c = body.next() => c,
                };
                let Some(chunk) = chunk else { break };
                let chunk = chunk.map_err(|e| SereneError::Network(e.to_string()))?;
                file.write_all(&chunk)
                    .await
                    .map_err(|e| SereneError::Storage(e.to_string()))?;
                written += chunk.len() as u64;
                pending_mobile += chunk.len() as u64;
                if last_flush.elapsed() >= PROGRESS_EVERY {
                    last_flush = Instant::now();
                    item.bytes_done = written;
                    self.emit(DownloadEvent::Progress {
                        track_id: id.clone(),
                        bytes_done: written,
                        bytes_total: total,
                    });
                    let cond = self.conditions();
                    if cond.network == NetworkKind::Mobile && pending_mobile > 0 {
                        self.devices
                            .add_mobile_usage(&current_month(), pending_mobile)
                            .await?;
                    }
                    pending_mobile = 0;
                    if token.is_cancelled() {
                        continue;
                    }
                    self.devices.upsert_download(item).await?;
                    let used = self.devices.mobile_usage(&current_month()).await?;
                    if let Some(b) = blocked(rules, &cond, used, item.origin, item.allow_mobile) {
                        early = Some(Outcome::Blocked(b));
                        break;
                    }
                }
            }
            Ok(())
        }
        .await;
        item.bytes_done = written;
        let _ = file.flush().await;
        drop(file);
        if pending_mobile > 0 && self.conditions().network == NetworkKind::Mobile {
            self.devices
                .add_mobile_usage(&current_month(), pending_mobile)
                .await?;
        }
        copy?;
        if let Some(o) = early {
            return Ok(o);
        }
        if let Some(t) = total {
            if written != t {
                return Err(SereneError::Network(format!(
                    "download ended early ({written} of {t} bytes)"
                )));
            }
        }

        // Finished: move into place, then tags and cover (never fatal).
        let final_path = self.download_dir.join(format!("{id}.{ext}"));
        tokio::fs::rename(&part, &final_path)
            .await
            .map_err(|e| SereneError::Storage(e.to_string()))?;
        let cover = self.fetch_cover(track).await;
        let (p, t) = (final_path.clone(), track.clone());
        match tokio::task::spawn_blocking(move || tags::write_tags(&p, &t, cover)).await {
            Ok(Ok(())) => {}
            Ok(Err(e)) => tracing::warn!("could not write tags for {id}: {e}"),
            Err(e) => tracing::warn!("tag task failed for {id}: {e}"),
        }
        let size = tokio::fs::metadata(&final_path)
            .await
            .map(|m| m.len())
            .unwrap_or(written);
        // Cancelled while finishing: undo.
        if token.is_cancelled() && !global.is_cancelled() {
            Self::remove_file_quiet(&final_path).await;
            return Ok(Outcome::Aborted);
        }
        let path_str = final_path.to_string_lossy().to_string();
        item.status = DownloadStatus::Done;
        item.file_path = Some(path_str.clone());
        item.bytes_total = Some(size);
        item.bytes_done = size;
        item.last_error = None;
        item.completed_at = Some(now_ms());
        self.devices.upsert_download(item).await?;
        self.emit(DownloadEvent::Progress {
            track_id: id.clone(),
            bytes_done: size,
            bytes_total: Some(size),
        });
        self.emit(DownloadEvent::Done {
            track_id: id,
            file_path: path_str,
        });
        self.emit_storage().await;
        Ok(Outcome::Done)
    }

    async fn fetch_cover(&self, track: &Track) -> Option<Cover> {
        let url = track.artwork_url.as_deref()?;
        let res = async {
            let resp = self
                .client
                .get(url)
                .timeout(Duration::from_secs(15))
                .send()
                .await?
                .error_for_status()?;
            let data = resp.bytes().await?.to_vec();
            Ok::<_, reqwest::Error>(data)
        }
        .await;
        match res {
            Ok(data) if data.is_empty() => None,
            Ok(data) => {
                let mime = tags::sniff_mime(&data);
                Some(Cover { data, mime })
            }
            Err(e) => {
                tracing::warn!("cover download failed for {}: {e}", track.id);
                None
            }
        }
    }

    // ----- smart pass ------------------------------------------------------

    async fn wanted_set(&self, rules: &DownloadRules) -> Result<Vec<(SereneId, String)>> {
        let mut wanted: Vec<(SereneId, String)> = Vec::new();
        let since = now_ms() - rules.recent_days as i64 * DAY_MS;
        let recent: Vec<RecentItem> = self
            .library
            .recently_played(200)
            .await?
            .into_iter()
            .filter(|r| r.last_played_at >= since)
            .collect();
        if rules.include_recent_playlists {
            for r in recent
                .iter()
                .filter(|r| r.context_type == ContextType::Playlist)
            {
                let pid = SereneId::from_string(r.context_id.clone());
                if let Ok(items) = self.library.playlist_items(&pid).await {
                    wanted.extend(
                        items
                            .into_iter()
                            .map(|i| (i.track.id, format!("playlist:{}", r.context_id))),
                    );
                }
            }
        }
        if rules.include_recent_albums {
            for r in recent
                .iter()
                .filter(|r| r.context_type == ContextType::Album)
            {
                let aid = SereneId::from_string(r.context_id.clone());
                if let Ok(tracks) = self.library.album_tracks(&aid).await {
                    wanted.extend(
                        tracks
                            .into_iter()
                            .map(|t| (t.id, format!("album:{}", r.context_id))),
                    );
                }
            }
        }
        if rules.include_liked {
            let n = self.library.liked_count().await?.max(1);
            for l in self
                .library
                .liked_tracks(Page {
                    limit: n,
                    offset: 0,
                })
                .await?
            {
                wanted.push((l.track.id, "liked".into()));
            }
        }
        if rules.include_daily_mixes {
            for m in self
                .library
                .mixes()
                .await?
                .into_iter()
                .filter(|m| m.kind == MixKind::Daily)
            {
                wanted.extend(
                    m.tracks
                        .into_iter()
                        .map(|t| (t.id, format!("mix:{}", m.id))),
                );
            }
        }
        let mut seen = HashSet::new();
        wanted.retain(|(id, _)| seen.insert(id.clone()));
        let mut out = Vec::with_capacity(wanted.len());
        for (id, reason) in wanted {
            if self.library.is_track_hidden(&id).await?
                || self.devices.local_file_for_track(&id).await?.is_some()
            {
                continue;
            }
            out.push((id, reason));
        }
        Ok(out)
    }
}

#[async_trait]
impl Downloads for DownloadManager {
    async fn download_tracks(
        &self,
        track_ids: &[SereneId],
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        self.queue_manual(track_ids, allow_mobile).await
    }

    async fn download_album(
        &self,
        album_id: &SereneId,
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        self.library
            .album(album_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("album {album_id}")))?;
        let ids: Vec<SereneId> = self
            .library
            .album_tracks(album_id)
            .await?
            .into_iter()
            .map(|t| t.id)
            .collect();
        self.queue_manual(&ids, allow_mobile).await
    }

    async fn download_playlist(
        &self,
        playlist_id: &SereneId,
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome> {
        self.library
            .playlist(playlist_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("playlist {playlist_id}")))?;
        let ids: Vec<SereneId> = self
            .library
            .playlist_items(playlist_id)
            .await?
            .into_iter()
            .map(|i| i.track.id)
            .collect();
        self.queue_manual(&ids, allow_mobile).await
    }

    async fn remove(&self, track_id: &SereneId) -> Result<()> {
        let d = self
            .devices
            .download(track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("download {track_id}")))?;
        self.stop_active(track_id).await;
        if let Some(p) = &d.file_path {
            Self::remove_file_quiet(Path::new(p)).await;
        }
        Self::remove_file_quiet(&self.part_path(track_id)).await;
        self.devices.delete_download(track_id).await?;
        self.emit(DownloadEvent::Removed {
            track_id: track_id.clone(),
        });
        self.emit_storage().await;
        Ok(())
    }

    async fn cancel(&self, track_id: &SereneId) -> Result<()> {
        let d = self
            .devices
            .download(track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("download {track_id}")))?;
        if d.status == DownloadStatus::Done {
            return Err(SereneError::InvalidInput(
                "already downloaded; use remove".into(),
            ));
        }
        self.stop_active(track_id).await;
        Self::remove_file_quiet(&self.part_path(track_id)).await;
        self.devices.delete_download(track_id).await?;
        self.emit(DownloadEvent::Removed {
            track_id: track_id.clone(),
        });
        Ok(())
    }

    async fn pause_all(&self) -> Result<()> {
        {
            let mut st = self.lock();
            st.paused = true;
            st.global.cancel();
        }
        for mut d in self.devices.downloads(None).await? {
            if matches!(
                d.status,
                DownloadStatus::Queued | DownloadStatus::Downloading | DownloadStatus::WaitingWifi
            ) {
                d.status = DownloadStatus::Paused;
                self.devices.upsert_download(&d).await?;
            }
        }
        Ok(())
    }

    async fn resume_all(&self) -> Result<()> {
        {
            let mut st = self.lock();
            st.paused = false;
            st.global = CancellationToken::new();
        }
        for mut d in self.devices.downloads(Some(DownloadStatus::Paused)).await? {
            d.status = DownloadStatus::Queued;
            self.devices.upsert_download(&d).await?;
        }
        Ok(())
    }

    async fn list(&self, status: Option<DownloadStatus>) -> Result<Vec<DownloadItem>> {
        self.devices.downloads(status).await
    }

    async fn rules(&self) -> Result<DownloadRules> {
        self.devices.download_rules().await
    }

    async fn set_rules(&self, rules: DownloadRules) -> Result<()> {
        if ![7, 14, 30].contains(&rules.recent_days) {
            return Err(SereneError::InvalidInput(
                "recent_days must be 7, 14 or 30".into(),
            ));
        }
        if rules.storage_limit_mb == 0 {
            return Err(SereneError::InvalidInput(
                "storage limit must be above 0".into(),
            ));
        }
        self.devices.set_download_rules(&rules).await
    }

    async fn set_conditions(&self, conditions: DeviceConditions) -> Result<()> {
        self.lock().conditions = conditions;
        Ok(())
    }

    async fn run_smart_pass(&self) -> Result<SmartPassReport> {
        let rules = self.devices.download_rules().await?;
        if !rules.enabled {
            return Ok(SmartPassReport {
                blocked_reason: Some("smart downloads off".into()),
                ..Default::default()
            });
        }
        let cond = self.conditions();
        let used = self.devices.mobile_usage(&current_month()).await?;
        if let Some(b) = blocked(&rules, &cond, used, DownloadOrigin::Smart, false) {
            return Ok(SmartPassReport {
                blocked_reason: Some(b.reason.into()),
                ..Default::default()
            });
        }
        let wanted = self.wanted_set(&rules).await?;
        let wanted_ids: HashSet<SereneId> = wanted.iter().map(|(i, _)| i.clone()).collect();
        let mut report = SmartPassReport {
            wanted: wanted.len() as u32,
            ..Default::default()
        };
        let all = self.devices.downloads(None).await?;
        let existing: HashMap<SereneId, DownloadItem> = all
            .iter()
            .map(|d| (d.track_id.clone(), d.clone()))
            .collect();

        // Smart songs nobody wants any more and that never started: drop.
        let mut dropped: HashSet<SereneId> = HashSet::new();
        for d in all.iter().filter(|d| {
            d.origin == DownloadOrigin::Smart
                && !wanted_ids.contains(&d.track_id)
                && matches!(
                    d.status,
                    DownloadStatus::Queued | DownloadStatus::WaitingWifi | DownloadStatus::Failed
                )
        }) {
            Self::remove_file_quiet(&self.part_path(&d.track_id)).await;
            self.devices.delete_download(&d.track_id).await?;
            self.emit(DownloadEvent::Removed {
                track_id: d.track_id.clone(),
            });
            dropped.insert(d.track_id.clone());
        }

        // Queue what is missing, in priority order, while it should fit.
        let done: Vec<&DownloadItem> = all
            .iter()
            .filter(|d| d.status == DownloadStatus::Done)
            .collect();
        let done_bytes: u64 = done.iter().map(|d| size_of(d)).sum();
        let estimate = if done.is_empty() {
            DEFAULT_TRACK_BYTES
        } else {
            (done_bytes / done.len() as u64).max(1)
        };
        let limit = rules.storage_limit_mb as u64 * MB;
        let in_flight = all
            .iter()
            .filter(|d| d.status != DownloadStatus::Done && !dropped.contains(&d.track_id))
            .count() as u64;
        let mut projected = done_bytes + in_flight * estimate;
        for (id, reason) in &wanted {
            if existing.contains_key(id) {
                continue;
            }
            if projected + estimate > limit {
                continue;
            }
            projected += estimate;
            self.devices
                .upsert_download(&new_item(id, DownloadOrigin::Smart, Some(reason.clone())))
                .await?;
            self.emit(DownloadEvent::Queued {
                track_id: id.clone(),
            });
            report.queued += 1;
        }

        let (evicted, freed) = self.evict(&rules, Some(&wanted_ids)).await?;
        report.evicted = evicted;
        report.freed_bytes = freed;
        Ok(report)
    }

    async fn process_queue(&self) -> Result<()> {
        let Ok(_guard) = self.worker.try_lock() else {
            return Ok(());
        };
        let global = {
            let st = self.lock();
            if st.paused {
                return Ok(());
            }
            st.global.clone()
        };
        let mut tried: HashSet<SereneId> = HashSet::new();
        let mut waiting: HashSet<&'static str> = HashSet::new();
        loop {
            if global.is_cancelled() {
                break;
            }
            let rules = self.devices.download_rules().await?;
            let cond = self.conditions();
            let mut pending: Vec<DownloadItem> = self
                .devices
                .downloads(None)
                .await?
                .into_iter()
                .filter(|d| {
                    matches!(
                        d.status,
                        DownloadStatus::Queued | DownloadStatus::WaitingWifi
                    ) && !tried.contains(&d.track_id)
                })
                .collect();
            pending.sort_by_key(|d| (d.origin == DownloadOrigin::Smart, d.requested_at));
            let Some(mut item) = pending.into_iter().next() else {
                break;
            };
            tried.insert(item.track_id.clone());
            let used = self.devices.mobile_usage(&current_month()).await?;
            if let Some(b) = blocked(&rules, &cond, used, item.origin, item.allow_mobile) {
                if item.status != b.status && b.status == DownloadStatus::WaitingWifi {
                    item.status = b.status;
                    self.devices.upsert_download(&item).await?;
                }
                if waiting.insert(b.reason) {
                    self.emit(DownloadEvent::Waiting {
                        reason: b.reason.into(),
                    });
                }
                if b.everything {
                    break;
                }
                continue;
            }
            self.run_item(item, &rules, &global).await?;
        }
        self.emit_storage().await;
        Ok(())
    }

    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>> {
        Ok(self
            .devices
            .download(track_id)
            .await?
            .filter(|d| d.status == DownloadStatus::Done)
            .and_then(|d| d.file_path)
            .filter(|p| Path::new(p).is_file())
            .map(|p| file_url(Path::new(&p))))
    }

    async fn mark_played(&self, track_id: &SereneId) -> Result<()> {
        if self.devices.download(track_id).await?.is_some() {
            self.devices.touch_download(track_id, now_ms()).await?;
        }
        Ok(())
    }

    async fn storage(&self) -> Result<StorageUsage> {
        self.usage().await
    }

    fn events(&self) -> EventStream<DownloadEvent> {
        let rx = self.tx.subscribe();
        futures::stream::unfold(rx, |mut rx| async move {
            loop {
                match rx.recv().await {
                    Ok(v) => return Some((v, rx)),
                    Err(broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(broadcast::error::RecvError::Closed) => return None,
                }
            }
        })
        .boxed()
    }
}
