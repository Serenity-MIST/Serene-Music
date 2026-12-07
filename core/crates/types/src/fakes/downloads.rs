//! [`FakeDownloads`] (rules, queue, smart pass, events; no real files) and
//! [`FakeLocalFiles`] (scans a virtual file system).

use super::data;
use super::stores::current_month;
use super::util::{broadcast_stream, normalise};
use crate::traits::{DeviceStore, Downloads, LibraryStore, LocalFiles, Matcher};
use crate::*;
use async_trait::async_trait;
use std::collections::{BTreeMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};
use tokio::sync::broadcast;

const MB: u64 = 1024 * 1024;

/// Fake file size: the song length at 256 kbps.
pub fn fake_size(duration_ms: Option<u64>) -> u64 {
    duration_ms.unwrap_or(200_000) * 32
}

struct DlState {
    conditions: DeviceConditions,
    paused: bool,
    /// Manual downloads the user allowed over mobile data.
    mobile_ok: HashSet<String>,
}

/// Downloads without files: `process_queue` resolves each song through the
/// [`Matcher`], "writes" `<download_dir>/<track_id>.<ext>` instantly (no
/// bytes on disk) and emits Progress/Done events. Rows live in the
/// [`DeviceStore`]. Starts on Wi-Fi and charging; change with `set_conditions`.
pub struct FakeDownloads {
    devices: Arc<dyn DeviceStore>,
    library: Arc<dyn LibraryStore>,
    matcher: Arc<dyn Matcher>,
    download_dir: String,
    st: Mutex<DlState>,
    worker: tokio::sync::Mutex<()>,
    tx: broadcast::Sender<DownloadEvent>,
}

impl FakeDownloads {
    /// Downloads into the fake folder `/fake/downloads`.
    pub fn new(
        devices: Arc<dyn DeviceStore>,
        library: Arc<dyn LibraryStore>,
        matcher: Arc<dyn Matcher>,
    ) -> Self {
        let (tx, _) = broadcast::channel(256);
        FakeDownloads {
            devices,
            library,
            matcher,
            download_dir: "/fake/downloads".into(),
            st: Mutex::new(DlState {
                conditions: DeviceConditions {
                    network: NetworkKind::Wifi,
                    charging: true,
                    free_bytes: None,
                },
                paused: false,
                mobile_ok: HashSet::new(),
            }),
            worker: tokio::sync::Mutex::new(()),
            tx,
        }
    }

    fn lock(&self) -> MutexGuard<'_, DlState> {
        self.st.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn emit(&self, e: DownloadEvent) {
        let _ = self.tx.send(e);
    }

    fn conditions(&self) -> DeviceConditions {
        self.lock().conditions
    }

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
                queued: 0,
                already_downloaded: 0,
                needs_mobile_confirmation: true,
            });
        }
        let mut out = DownloadRequestOutcome::default();
        for id in ids {
            self.library
                .track(id)
                .await?
                .ok_or_else(|| SereneError::NotFound(format!("track {id}")))?;
            match self.devices.download(id).await? {
                Some(mut d) => {
                    d.origin = DownloadOrigin::Manual;
                    d.smart_reason = None;
                    if d.status == DownloadStatus::Done {
                        out.already_downloaded += 1;
                    } else {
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
            if allow_mobile {
                self.lock().mobile_ok.insert(id.0.clone());
            }
        }
        Ok(out)
    }

    async fn usage(&self) -> Result<StorageUsage> {
        let rules = self.devices.download_rules().await?;
        let mut u = StorageUsage {
            limit_bytes: rules.storage_limit_mb as u64 * MB,
            ..Default::default()
        };
        for d in self.devices.downloads(Some(DownloadStatus::Done)).await? {
            let b = d.bytes_total.unwrap_or(d.bytes_done);
            match d.origin {
                DownloadOrigin::Manual => u.manual_bytes += b,
                DownloadOrigin::Smart => u.smart_bytes += b,
            }
            u.files += 1;
        }
        u.mobile_bytes_this_month = self.devices.mobile_usage(&current_month()).await?;
        Ok(u)
    }

    fn blocked_reason(
        rules: &DownloadRules,
        cond: &DeviceConditions,
        mobile_used: u64,
        smart: bool,
    ) -> Option<String> {
        match cond.network {
            NetworkKind::None => return Some("no network".into()),
            NetworkKind::Mobile if rules.network == NetworkPolicy::WifiOnly => {
                return Some("waiting for Wi-Fi".into());
            }
            NetworkKind::Mobile
                if rules
                    .monthly_mobile_cap_mb
                    .is_some_and(|c| mobile_used >= c as u64 * MB) =>
            {
                return Some("mobile data cap reached".into());
            }
            _ => {}
        }
        if smart && rules.only_while_charging && !cond.charging {
            return Some("not charging".into());
        }
        None
    }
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

#[async_trait]
impl Downloads for FakeDownloads {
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
        self.devices
            .download(track_id)
            .await?
            .ok_or_else(|| SereneError::NotFound(format!("download {track_id}")))?;
        self.devices.delete_download(track_id).await?;
        self.emit(DownloadEvent::Removed {
            track_id: track_id.clone(),
        });
        self.emit(DownloadEvent::Storage {
            usage: self.usage().await?,
        });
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
        self.devices.delete_download(track_id).await?;
        self.emit(DownloadEvent::Removed {
            track_id: track_id.clone(),
        });
        Ok(())
    }

    async fn pause_all(&self) -> Result<()> {
        self.lock().paused = true;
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
        self.lock().paused = false;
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
                blocked_reason: Some("smart downloads are off".into()),
                ..Default::default()
            });
        }
        let cond = self.conditions();
        let used = self.devices.mobile_usage(&current_month()).await?;
        if let Some(reason) = Self::blocked_reason(&rules, &cond, used, true) {
            return Ok(SmartPassReport {
                blocked_reason: Some(reason),
                ..Default::default()
            });
        }
        let since = now_ms() - rules.recent_days as i64 * data::DAY_MS;
        let events = self
            .library
            .play_events(
                TimeRange {
                    from: Some(since),
                    to: None,
                },
                false,
            )
            .await?;
        let mut wanted: Vec<(SereneId, String)> = Vec::new();
        if rules.include_recent_playlists {
            let mut ids: Vec<String> = events
                .iter()
                .filter(|e| e.context_type == Some(ContextType::Playlist))
                .filter_map(|e| e.context_id.clone())
                .collect();
            ids.extend(
                self.library
                    .playlists()
                    .await?
                    .into_iter()
                    .filter(|p| p.updated_at >= since)
                    .map(|p| p.id.0),
            );
            let mut seen = HashSet::new();
            for pid in ids.into_iter().filter(|p| seen.insert(p.clone())) {
                if let Ok(items) = self.library.playlist_items(&SereneId(pid.clone())).await {
                    wanted.extend(
                        items
                            .into_iter()
                            .map(|i| (i.track.id, format!("playlist:{pid}"))),
                    );
                }
            }
        }
        if rules.include_recent_albums {
            let mut seen = HashSet::new();
            for aid in events
                .iter()
                .filter(|e| e.context_type == Some(ContextType::Album))
                .filter_map(|e| e.context_id.clone())
                .filter(|a| seen.insert(a.clone()))
            {
                for t in self.library.album_tracks(&SereneId(aid.clone())).await? {
                    wanted.push((t.id, format!("album:{aid}")));
                }
            }
        }
        if rules.include_liked {
            for l in self
                .library
                .liked_tracks(Page {
                    limit: 100_000,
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
        let mut report = SmartPassReport {
            wanted: wanted.len() as u32,
            ..Default::default()
        };
        for (id, reason) in &wanted {
            if self.library.is_track_hidden(id).await? || self.devices.download(id).await?.is_some()
            {
                continue;
            }
            self.devices
                .upsert_download(&new_item(id, DownloadOrigin::Smart, Some(reason.clone())))
                .await?;
            self.emit(DownloadEvent::Queued {
                track_id: id.clone(),
            });
            report.queued += 1;
        }
        // Evict smart downloads, oldest played first, until under the limit.
        let limit = rules.storage_limit_mb as u64 * MB;
        let all = self.devices.downloads(None).await?;
        let mut total: u64 = 0;
        for d in &all {
            total += match d.status {
                DownloadStatus::Done => d.bytes_total.unwrap_or(d.bytes_done),
                _ => match self.library.track(&d.track_id).await? {
                    Some(t) => fake_size(t.duration_ms),
                    None => 0,
                },
            };
        }
        let mut smart_done: Vec<DownloadItem> = all
            .into_iter()
            .filter(|d| d.origin == DownloadOrigin::Smart && d.status == DownloadStatus::Done)
            .collect();
        smart_done.sort_by_key(|d| d.last_played_at.unwrap_or(i64::MIN));
        for d in smart_done {
            if total <= limit {
                break;
            }
            let b = d.bytes_total.unwrap_or(d.bytes_done);
            self.devices.delete_download(&d.track_id).await?;
            self.emit(DownloadEvent::Removed {
                track_id: d.track_id.clone(),
            });
            total = total.saturating_sub(b);
            report.evicted += 1;
            report.freed_bytes += b;
        }
        Ok(report)
    }

    async fn process_queue(&self) -> Result<()> {
        let Ok(_guard) = self.worker.try_lock() else {
            return Ok(());
        };
        let rules = self.devices.download_rules().await?;
        let mut pending: Vec<DownloadItem> = self
            .devices
            .downloads(None)
            .await?
            .into_iter()
            .filter(|d| {
                matches!(
                    d.status,
                    DownloadStatus::Queued | DownloadStatus::WaitingWifi
                )
            })
            .collect();
        pending.sort_by_key(|d| d.requested_at);
        for mut d in pending {
            let (cond, paused, mobile_ok) = {
                let st = self.lock();
                (
                    st.conditions,
                    st.paused,
                    st.mobile_ok.contains(d.track_id.as_str()),
                )
            };
            if paused {
                break;
            }
            let used = self.devices.mobile_usage(&current_month()).await?;
            let mut effective = rules.clone();
            if mobile_ok {
                effective.network = NetworkPolicy::Any;
            }
            if let Some(reason) =
                Self::blocked_reason(&effective, &cond, used, d.origin == DownloadOrigin::Smart)
            {
                if cond.network == NetworkKind::Mobile {
                    d.status = DownloadStatus::WaitingWifi;
                    self.devices.upsert_download(&d).await?;
                }
                self.emit(DownloadEvent::Waiting {
                    reason: reason.clone(),
                });
                if cond.network == NetworkKind::None {
                    break;
                }
                continue;
            }
            let Some(track) = self.library.track(&d.track_id).await? else {
                d.status = DownloadStatus::Failed;
                d.last_error = Some("song not found".into());
                self.devices.upsert_download(&d).await?;
                self.emit(DownloadEvent::Failed {
                    track_id: d.track_id.clone(),
                    error: "song not found".into(),
                });
                continue;
            };
            d.status = DownloadStatus::Downloading;
            d.attempts += 1;
            self.devices.upsert_download(&d).await?;
            match self.matcher.resolve(&track, rules.quality).await {
                Err(e) => {
                    d.status = DownloadStatus::Failed;
                    d.last_error = Some(e.to_string());
                    self.devices.upsert_download(&d).await?;
                    self.emit(DownloadEvent::Failed {
                        track_id: d.track_id.clone(),
                        error: e.to_string(),
                    });
                }
                Ok(stream) => {
                    let total = fake_size(track.duration_ms);
                    self.emit(DownloadEvent::Progress {
                        track_id: d.track_id.clone(),
                        bytes_done: total / 2,
                        bytes_total: Some(total),
                    });
                    self.emit(DownloadEvent::Progress {
                        track_id: d.track_id.clone(),
                        bytes_done: total,
                        bytes_total: Some(total),
                    });
                    let ext = match stream.format {
                        Some(StreamFormat::Flac) => "flac",
                        Some(StreamFormat::Mp3) => "mp3",
                        Some(StreamFormat::Opus) | Some(StreamFormat::Ogg) => "ogg",
                        _ => "m4a",
                    };
                    let path = format!("{}/{}.{ext}", self.download_dir, d.track_id);
                    d.status = DownloadStatus::Done;
                    d.plugin_id = Some(stream.plugin_id.clone());
                    d.source_ref = Some(stream.source_ref.clone());
                    d.file_path = Some(path.clone());
                    d.format = stream.format;
                    d.bitrate_kbps = stream.bitrate_kbps;
                    d.bytes_total = Some(total);
                    d.bytes_done = total;
                    d.last_error = None;
                    d.completed_at = Some(now_ms());
                    self.devices.upsert_download(&d).await?;
                    if cond.network == NetworkKind::Mobile {
                        self.devices
                            .add_mobile_usage(&current_month(), total)
                            .await?;
                    }
                    self.emit(DownloadEvent::Done {
                        track_id: d.track_id.clone(),
                        file_path: path,
                    });
                }
            }
        }
        self.emit(DownloadEvent::Storage {
            usage: self.usage().await?,
        });
        Ok(())
    }

    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>> {
        Ok(self
            .devices
            .download(track_id)
            .await?
            .filter(|d| d.status == DownloadStatus::Done)
            .and_then(|d| d.file_path)
            .map(|p| format!("file://{p}")))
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
        broadcast_stream(&self.tx)
    }
}

// ---------------------------------------------------------------------------
// FakeLocalFiles
// ---------------------------------------------------------------------------

/// A file in the fake file system scanned by [`FakeLocalFiles`].
#[derive(Debug, Clone, PartialEq)]
pub struct VirtualFile {
    /// Absolute path, e.g. `/storage/emulated/0/Music/a.mp3`.
    pub path: String,
    /// Bytes; 0 makes the scan report the file as unreadable.
    pub size: u64,
    pub mtime: UnixMs,
    /// The tags a real scanner would read.
    pub tags: LocalTags,
}

const AUDIO_EXT: [&str; 6] = ["mp3", "m4a", "flac", "ogg", "opus", "wav"];

/// The sample virtual files under [`data::SAMPLE_LOCAL_FOLDER`]: two songs
/// by "The Garage Choir", one unreadable file and one non-audio file.
pub fn sample_virtual_files() -> Vec<VirtualFile> {
    let dir = data::SAMPLE_LOCAL_FOLDER;
    let tags = |title: &str, n: u32, dur: u64| LocalTags {
        title: Some(title.into()),
        artists: vec!["The Garage Choir".into()],
        album: Some("Basement Tapes".into()),
        album_artist: Some("The Garage Choir".into()),
        track_number: Some(n),
        disc_number: Some(1),
        year: Some("2023".into()),
        genre: Some("lo-fi".into()),
        duration_ms: Some(dur),
        isrc: None,
        mbid: None,
        has_cover: n == 1,
    };
    vec![
        VirtualFile {
            path: format!("{dir}/Basement Tapes/01 - Home Demo.mp3"),
            size: 4_400_000,
            mtime: data::BASE_TIME,
            tags: tags("Home Demo", 1, 184_000),
        },
        VirtualFile {
            path: format!("{dir}/Basement Tapes/02 - Kitchen Radio.flac"),
            size: 21_000_000,
            mtime: data::BASE_TIME,
            tags: tags("Kitchen Radio", 2, 203_000),
        },
        VirtualFile {
            path: format!("{dir}/broken.ogg"),
            size: 0,
            mtime: data::BASE_TIME,
            tags: LocalTags::default(),
        },
        VirtualFile {
            path: format!("{dir}/notes.txt"),
            size: 120,
            mtime: data::BASE_TIME,
            tags: LocalTags::default(),
        },
    ]
}

/// Local files over a virtual file system (no disk access). Add the folder,
/// then `scan` creates tracks (`is_local = true`, provider link `"local"`,
/// ref = path) through [`LibraryStore`] and file rows through [`DeviceStore`].
pub struct FakeLocalFiles {
    devices: Arc<dyn DeviceStore>,
    library: Arc<dyn LibraryStore>,
    vfs: Mutex<BTreeMap<String, VirtualFile>>,
}

impl FakeLocalFiles {
    /// Empty virtual file system.
    pub fn new(devices: Arc<dyn DeviceStore>, library: Arc<dyn LibraryStore>) -> Self {
        FakeLocalFiles {
            devices,
            library,
            vfs: Mutex::new(BTreeMap::new()),
        }
    }

    /// With [`sample_virtual_files`] on the virtual disk (the folder is not added yet).
    pub fn with_sample_files(
        devices: Arc<dyn DeviceStore>,
        library: Arc<dyn LibraryStore>,
    ) -> Self {
        let f = Self::new(devices, library);
        for v in sample_virtual_files() {
            f.add_virtual_file(v);
        }
        f
    }

    fn vfs(&self) -> MutexGuard<'_, BTreeMap<String, VirtualFile>> {
        self.vfs.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Put a file on the virtual disk (replaces one at the same path).
    pub fn add_virtual_file(&self, f: VirtualFile) {
        self.vfs().insert(f.path.clone(), f);
    }

    /// Delete a file from the virtual disk.
    pub fn remove_virtual_file(&self, path: &str) {
        self.vfs().remove(path);
    }

    async fn artist_for(&self, name: &str) -> Result<Artist> {
        if let Some(a) = self
            .library
            .find_artist_by_name(name)
            .await?
            .into_iter()
            .next()
        {
            return Ok(a);
        }
        let now = now_ms();
        let a = Artist {
            id: SereneId::new(),
            name: name.into(),
            created_at: now,
            updated_at: now,
            ..Default::default()
        };
        self.library.upsert_artist(&a).await?;
        Ok(a)
    }

    async fn album_for(&self, title: &str, artist: &Artist, tags: &LocalTags) -> Result<Album> {
        let n = normalise(title);
        let found = self
            .library
            .search(title, 50)
            .await?
            .albums
            .into_iter()
            .find(|a| {
                normalise(&a.title) == n && a.artists.iter().any(|c| c.artist_id == artist.id)
            });
        if let Some(a) = found {
            return Ok(a);
        }
        let now = now_ms();
        let a = Album {
            id: SereneId::new(),
            title: title.into(),
            artists: vec![ArtistCredit {
                artist_id: artist.id.clone(),
                name: artist.name.clone(),
                featured: false,
            }],
            artist_display: artist.name.clone(),
            album_type: Some(AlbumType::Album),
            release_date: tags.year.clone(),
            genres: tags.genre.iter().cloned().collect(),
            created_at: now,
            updated_at: now,
            ..Default::default()
        };
        self.library.upsert_album(&a).await?;
        Ok(a)
    }
}

#[async_trait]
impl LocalFiles for FakeLocalFiles {
    async fn add_folder(&self, path: &str) -> Result<LocalFolder> {
        self.devices.add_local_folder(path).await
    }

    async fn remove_folder(&self, path: &str) -> Result<()> {
        self.devices.remove_local_folder(path).await
    }

    async fn folders(&self) -> Result<Vec<LocalFolder>> {
        self.devices.local_folders().await
    }

    async fn scan(&self, path: Option<&str>) -> Result<ScanReport> {
        let all = self.devices.local_folders().await?;
        let folders: Vec<LocalFolder> = match path {
            Some(p) => vec![
                all.into_iter()
                    .find(|f| f.path == p)
                    .ok_or_else(|| SereneError::NotFound(format!("folder {p}")))?,
            ],
            None => all,
        };
        let mut report = ScanReport::default();
        for folder in folders {
            report.folders += 1;
            let prefix = format!("{}/", folder.path.trim_end_matches('/'));
            let files: Vec<VirtualFile> = self
                .vfs()
                .values()
                .filter(|f| f.path.starts_with(&prefix))
                .cloned()
                .collect();
            let existing: BTreeMap<String, LocalFile> = self
                .devices
                .local_files(Some(&folder.path))
                .await?
                .into_iter()
                .map(|f| (f.path.clone(), f))
                .collect();
            let mut present = HashSet::new();
            for f in files {
                let ext = f.path.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
                if !AUDIO_EXT.contains(&ext.as_str()) {
                    continue;
                }
                report.files_seen += 1;
                present.insert(f.path.clone());
                if f.size == 0 {
                    report
                        .errors
                        .push((f.path.clone(), "could not read tags: empty file".into()));
                    continue;
                }
                let old = existing.get(&f.path);
                if old.is_some_and(|o| o.size == f.size && o.mtime == f.mtime) {
                    continue;
                }
                let stem = f
                    .path
                    .rsplit('/')
                    .next()
                    .unwrap_or(&f.path)
                    .rsplit_once('.')
                    .map(|x| x.0)
                    .unwrap_or("")
                    .to_string();
                let title = f.tags.title.clone().unwrap_or(stem);
                let names = if f.tags.artists.is_empty() {
                    vec!["Unknown artist".to_string()]
                } else {
                    f.tags.artists.clone()
                };
                let mut credits = Vec::new();
                for (i, n) in names.iter().enumerate() {
                    let a = self.artist_for(n).await?;
                    credits.push(ArtistCredit {
                        artist_id: a.id,
                        name: a.name,
                        featured: i > 0,
                    });
                }
                let album = match &f.tags.album {
                    Some(t) => {
                        let main = self
                            .library
                            .artist(&credits[0].artist_id)
                            .await?
                            .unwrap_or_default();
                        Some(self.album_for(t, &main, &f.tags).await?)
                    }
                    None => None,
                };
                let now = now_ms();
                let id = old.and_then(|o| o.track_id.clone()).unwrap_or_default();
                let track = Track {
                    id: id.clone(),
                    title,
                    artist_display: names.join(", "),
                    artists: credits,
                    album_id: album.as_ref().map(|a| a.id.clone()),
                    album_title: album.as_ref().map(|a| a.title.clone()),
                    duration_ms: f.tags.duration_ms,
                    isrc: f.tags.isrc.clone(),
                    mbid: f.tags.mbid.clone(),
                    track_number: f.tags.track_number,
                    disc_number: f.tags.disc_number,
                    release_date: f.tags.year.clone(),
                    genres: f.tags.genre.iter().cloned().collect(),
                    is_local: true,
                    created_at: now,
                    updated_at: now,
                    ..Default::default()
                };
                self.library.upsert_track(&track).await?;
                self.library
                    .link_provider(&ProviderLink {
                        entity_type: EntityType::Track,
                        plugin_id: LOCAL_PLUGIN_ID.into(),
                        provider_ref: f.path.clone(),
                        entity_id: id.clone(),
                        match_method: MatchMethod::Manual,
                        confidence: 1.0,
                    })
                    .await?;
                self.devices
                    .upsert_local_file(&LocalFile {
                        path: f.path.clone(),
                        folder_path: folder.path.clone(),
                        track_id: Some(id),
                        size: f.size,
                        mtime: f.mtime,
                        tags: f.tags.clone(),
                    })
                    .await?;
                if old.is_some() {
                    report.updated += 1;
                } else {
                    report.added += 1;
                }
            }
            for p in existing.keys().filter(|p| !present.contains(*p)) {
                self.devices.remove_local_file(p).await?;
                report.removed += 1;
            }
            self.devices
                .set_folder_scanned(&folder.path, now_ms())
                .await?;
        }
        Ok(report)
    }

    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>> {
        Ok(self
            .devices
            .local_file_for_track(track_id)
            .await?
            .map(|f| format!("file://{}", f.path)))
    }
}
