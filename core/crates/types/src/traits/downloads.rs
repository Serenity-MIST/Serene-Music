use crate::*;
use async_trait::async_trait;

/// Manual and smart downloads (crate `downloads`, build step A10).
///
/// Files go to `<download_dir>/<track_id>.<ext>` with tags and cover written
/// (lofty). Resumes partial downloads with HTTP Range. Streams are resolved
/// through [`Matcher::resolve`] at `DownloadRules::quality`. Rows go through
/// [`DeviceStore`]. Never synced.
///
/// Rules: Wi-Fi only unless `network = Any`; on mobile data stop when the
/// month's usage reaches `monthly_mobile_cap_mb` (then wait for Wi-Fi);
/// `only_while_charging` pauses smart downloads when not charging; when over
/// `storage_limit_mb` remove the smart downloads with the oldest
/// `last_played_at` first — manual downloads are never removed automatically.
#[async_trait]
pub trait Downloads: Send + Sync {
    /// Queue songs as manual downloads. If rules say Wi-Fi only, we're on mobile
    /// data and `allow_mobile` is false, nothing is queued and
    /// `needs_mobile_confirmation` is true.
    async fn download_tracks(
        &self,
        track_ids: &[SereneId],
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome>;
    /// Every song of an album (manual).
    async fn download_album(
        &self,
        album_id: &SereneId,
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome>;
    /// Every song of a playlist (manual).
    async fn download_playlist(
        &self,
        playlist_id: &SereneId,
        allow_mobile: bool,
    ) -> Result<DownloadRequestOutcome>;
    /// Delete the file and row.
    async fn remove(&self, track_id: &SereneId) -> Result<()>;
    /// Cancel a queued/in-progress download (removes partial file).
    async fn cancel(&self, track_id: &SereneId) -> Result<()>;
    async fn pause_all(&self) -> Result<()>;
    async fn resume_all(&self) -> Result<()>;
    /// All downloads, optionally one status.
    async fn list(&self, status: Option<DownloadStatus>) -> Result<Vec<DownloadItem>>;
    async fn rules(&self) -> Result<DownloadRules>;
    async fn set_rules(&self, rules: DownloadRules) -> Result<()>;
    /// The app reports network/charging/free space whenever they change.
    async fn set_conditions(&self, conditions: DeviceConditions) -> Result<()>;
    /// Decide what smart downloads should exist now (recent playlists/albums
    /// within `recent_days`, liked, daily mixes as enabled), queue missing ones
    /// and evict to fit the limit.
    async fn run_smart_pass(&self) -> Result<SmartPassReport>;
    /// Work through the queue until it's empty or conditions block it.
    /// Safe to call repeatedly; only one worker runs at a time.
    async fn process_queue(&self) -> Result<()>;
    /// Songs being saved now or next in line. Not the ones that wait for
    /// something (Wi-Fi, the charger) or that nobody works on.
    async fn saving_now(&self) -> Result<u32> {
        let busy = self.list(Some(DownloadStatus::Downloading)).await?.len();
        let next = self.list(Some(DownloadStatus::Queued)).await?.len();
        Ok((busy + next) as u32)
    }
    /// `file://` path of a finished download, if any.
    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>>;
    /// Tell downloads a song was played (eviction order).
    async fn mark_played(&self, track_id: &SereneId) -> Result<()>;
    /// A listen ended (called for every play, also private ones). `listened_ms`
    /// = time actually heard. Counts toward the recently played cache when at
    /// least half the song or 30 s was heard. Private listens may be cached but
    /// never count toward turning a cached song into a download.
    async fn record_listen(
        &self,
        track_id: &SereneId,
        listened_ms: u64,
        duration_ms: Option<u64>,
        private: bool,
    ) -> Result<()> {
        let _ = (track_id, listened_ms, duration_ms, private);
        Ok(())
    }
    /// The URL the player should open for this stream. A local relay on
    /// 127.0.0.1 that saves the song to storage while it plays (so it is never
    /// downloaded twice), or `stream.url` unchanged when the URL is a file, the
    /// stream is HLS or smart downloads are off. A song whose download is
    /// finished gives its `file://` URL. Call it for every stream sent to the
    /// player.
    async fn relay_url(&self, stream: &ResolvedStream) -> Result<String> {
        Ok(stream.url.clone())
    }
    /// True once if the source refused (4xx) this song's link the last time
    /// `relay_url` tried it, so the caller can get another link early.
    fn take_refused_link(&self, track_id: &SereneId) -> bool {
        let _ = track_id;
        false
    }
    /// The songs the player may still open (current and next). Relay sessions
    /// of other songs stop and their part files are deleted.
    fn relay_keep(&self, track_ids: &[SereneId]) {
        let _ = track_ids;
    }
    /// The play of this song now counts (30 s heard, or half the song): the
    /// relay keeps the file it saved while streaming. Until then the file is
    /// temporary and is deleted when the song is left. Safe to call twice.
    fn relay_mark_counted(&self, track_id: &SereneId) {
        let _ = track_id;
    }
    /// Recommended smart-download size in MB (decimal, 1 MB = 1,000,000 bytes) from the
    /// last free space the app reported: 10 % of free space, at least 2000, at most 32000. None if free space is unknown.
    fn recommended_limit_mb(&self) -> Option<u32> {
        None
    }
    async fn storage(&self) -> Result<StorageUsage>;
    /// Live progress events.
    fn events(&self) -> EventStream<DownloadEvent>;
}

/// Local music files (crate `downloads`, module `local_files`, build step A12).
/// Writes songs into the library only through [`LibraryStore`] (tracks with
/// `is_local = true`, provider link plugin `"local"`, ref = file path) and
/// file rows through [`DeviceStore`].
#[async_trait]
pub trait LocalFiles: Send + Sync {
    async fn add_folder(&self, path: &str) -> Result<LocalFolder>;
    async fn remove_folder(&self, path: &str) -> Result<()>;
    async fn folders(&self) -> Result<Vec<LocalFolder>>;
    /// Scan one folder (or all when None): read tags of new/changed audio files
    /// (mp3, m4a, flac, ogg, opus, wav), add/update tracks, drop rows of
    /// deleted files. Unchanged files (same size + mtime) are skipped.
    async fn scan(&self, path: Option<&str>) -> Result<ScanReport>;
    /// `file://` URL for a local song.
    async fn local_path(&self, track_id: &SereneId) -> Result<Option<String>>;
}
