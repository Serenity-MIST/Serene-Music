//! Downloads (manual and smart), device conditions, storage and local music
//! folders. Used by the Downloads screen, download buttons and Settings > Storage.
//!
//! Mobile-data flow: `download_tracks/album/playlist(.., allow_mobile: false)`
//! returns `needs_mobile_confirmation = true` when rules say Wi-Fi only and
//! the phone is on mobile data. The app asks "Download over mobile data?"
//! and, if yes, calls again with `allow_mobile: true`.

use crate::convert;
use crate::frb_generated::StreamSink;
use crate::models::{
    DeviceConditions, DownloadEvent, DownloadItem, DownloadRequestOutcome, DownloadRules,
    DownloadStatus, LocalFolder, ResolvedStream, ScanReport, SmartPassReport, StorageUsage,
};
use crate::state::{self, Core};
use futures::StreamExt;
use serene_types as st;
use std::sync::Arc;

fn id(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

/// Work through the download queue in the background (safe to call often).
pub(crate) fn kick_queue(core: &Arc<Core>) {
    let downloads = core.services.downloads.clone();
    let services = core.services.clone();
    state::runtime().spawn(async move {
        if let Err(e) = downloads.process_queue().await {
            tracing::warn!(error = %e, "download queue stopped");
        }
        // A downloaded song keeps its lyrics beside the file, so they show offline.
        crate::features_api::save_lyrics_for_downloads(&services, 20).await;
    });
}

/// Download songs (manual downloads are never removed automatically). See
/// the module note for `allow_mobile`. Used by: song menu "Download".
pub async fn download_tracks(
    track_ids: Vec<String>,
    allow_mobile: bool,
) -> anyhow::Result<DownloadRequestOutcome> {
    let core = state::core()?;
    let outcome = core
        .services
        .downloads
        .download_tracks(&convert::ids(track_ids), allow_mobile)
        .await?;
    if outcome.queued > 0 {
        kick_queue(&core);
    }
    Ok(outcome.into())
}

/// Download every song of an album. Used by: Album screen download toggle.
pub async fn download_album(
    album_id: String,
    allow_mobile: bool,
) -> anyhow::Result<DownloadRequestOutcome> {
    let core = state::core()?;
    let outcome = core
        .services
        .downloads
        .download_album(&id(&album_id), allow_mobile)
        .await?;
    if outcome.queued > 0 {
        kick_queue(&core);
    }
    Ok(outcome.into())
}

/// Download every song of a playlist. Used by: Playlist screen download toggle.
pub async fn download_playlist(
    playlist_id: String,
    allow_mobile: bool,
) -> anyhow::Result<DownloadRequestOutcome> {
    let core = state::core()?;
    let outcome = core
        .services
        .downloads
        .download_playlist(&id(&playlist_id), allow_mobile)
        .await?;
    if outcome.queued > 0 {
        kick_queue(&core);
    }
    Ok(outcome.into())
}

/// Delete a downloaded song's file. Used by: song menu "Remove download", Downloads screen.
pub async fn remove_download(track_id: String) -> anyhow::Result<()> {
    Ok(state::services()?.downloads.remove(&id(&track_id)).await?)
}

/// Cancel a queued or running download. Used by: Downloads screen.
pub async fn cancel_download(track_id: String) -> anyhow::Result<()> {
    Ok(state::services()?.downloads.cancel(&id(&track_id)).await?)
}

/// Pause every download. Used by: Downloads screen.
pub async fn pause_downloads() -> anyhow::Result<()> {
    Ok(state::services()?.downloads.pause_all().await?)
}

/// Resume downloads. Used by: Downloads screen.
pub async fn resume_downloads() -> anyhow::Result<()> {
    let core = state::core()?;
    core.services.downloads.resume_all().await?;
    kick_queue(&core);
    Ok(())
}

/// Every download, or only those with `status`. Used by: Downloads screen.
pub async fn list_downloads(status: Option<DownloadStatus>) -> anyhow::Result<Vec<DownloadItem>> {
    Ok(convert::vec(
        state::services()?
            .downloads
            .list(status.map(Into::into))
            .await?,
    ))
}

/// How much of one list is on the phone.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ListOnPhone {
    /// The playlist's id; empty for Liked Songs.
    pub id: String,
    pub saved: u32,
    pub total: u32,
}

/// Every playlist and Liked Songs: how many songs, and how many of them play
/// without internet. Used by: the counts on Home, Library and Search.
pub async fn lists_on_phone() -> anyhow::Result<Vec<ListOnPhone>> {
    let s = state::services()?;
    let done: std::collections::HashSet<st::SereneId> = s
        .downloads
        .list(Some(st::DownloadStatus::Done))
        .await?
        .into_iter()
        .map(|d| d.track_id)
        .collect();
    let count = |id: String, songs: Vec<&st::Track>| ListOnPhone {
        id,
        saved: songs
            .iter()
            .filter(|t| t.is_local || done.contains(&t.id))
            .count() as u32,
        total: songs.len() as u32,
    };
    let mut out = Vec::new();
    for p in s.library.playlists().await? {
        let items = s.library.playlist_items(&p.id).await?;
        out.push(count(p.id.0, items.iter().map(|i| &i.track).collect()));
    }
    let all = st::Page {
        limit: u32::MAX,
        offset: 0,
    };
    let liked = s.library.liked_tracks(all).await?;
    out.push(count(
        String::new(),
        liked.iter().map(|l| &l.track).collect(),
    ));
    Ok(out)
}

/// Songs being saved now or next in line, without the ones that wait for Wi-Fi
/// or the charger. Used by: the "Saving songs" notification.
pub async fn songs_saving() -> anyhow::Result<u32> {
    Ok(state::services()?.downloads.saving_now().await?)
}

/// true if the song has a finished download on this device. Used by: download badge on song rows.
pub async fn is_downloaded(track_id: String) -> anyhow::Result<bool> {
    Ok(state::services()?
        .downloads
        .local_path(&id(&track_id))
        .await?
        .is_some())
}

/// Smart-download and network rules. Used by: Settings > Downloads.
pub async fn download_rules() -> anyhow::Result<DownloadRules> {
    Ok(state::services()?.downloads.rules().await?.into())
}

/// Save the rules (then a smart pass runs in the background).
/// Used by: Settings > Downloads.
pub async fn set_download_rules(rules: DownloadRules) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services.downloads.set_rules(rules.into()).await?;
    let downloads = core.services.downloads.clone();
    state::runtime().spawn(async move {
        if let Err(e) = downloads.run_smart_pass().await {
            tracing::warn!(error = %e, "smart pass failed");
        } else if let Err(e) = downloads.process_queue().await {
            tracing::warn!(error = %e, "download queue stopped");
        }
    });
    Ok(())
}

/// Report network, charging and free space whenever they change (also sets
/// the streaming quality: Wi-Fi vs mobile). Downloads start or wait to match.
/// Used by: the app's connectivity/battery listeners.
pub async fn set_device_conditions(conditions: DeviceConditions) -> anyhow::Result<()> {
    let core = state::core()?;
    *core.network.write() = conditions.network.into();
    core.services
        .downloads
        .set_conditions(conditions.into())
        .await?;
    kick_queue(&core);
    Ok(())
}

/// Decide what smart downloads should exist now, queue missing ones and
/// remove old ones over the limit. Used by: Settings > Downloads "Update now", background task.
pub async fn run_smart_downloads() -> anyhow::Result<SmartPassReport> {
    let core = state::core()?;
    let report = core.services.downloads.run_smart_pass().await?;
    kick_queue(&core);
    Ok(report.into())
}

/// The URL the player should open for this stream: a local relay that saves
/// the song while it plays, or the stream's own URL when the song is already
/// on the phone or is HLS. With smart downloads off the song still loads ahead,
/// it is only not kept afterwards. Call it for every stream
/// the core sends (NowPlaying, Preload, StreamRefreshed). Used by: the player service.
pub async fn relay_url(stream: ResolvedStream) -> anyhow::Result<String> {
    let stream = st::ResolvedStream {
        track_id: id(&stream.track_id),
        url: stream.url,
        origin: stream.origin.into(),
        plugin_id: stream.plugin_id,
        source_ref: stream.source_ref,
        format: stream.format.map(Into::into),
        bitrate_kbps: stream.bitrate_kbps,
        sample_rate_hz: stream.sample_rate_hz,
        expires_at: stream.expires_at,
        headers: stream.headers.into_iter().collect(),
        loudness_lufs: stream.loudness_lufs,
        quality: stream.quality.into(),
    };
    Ok(crate::player::open_relay(&state::core()?, stream).await?)
}

/// Space used by downloads and mobile data used this month. Used by: Settings > Storage.
pub async fn storage_usage() -> anyhow::Result<StorageUsage> {
    Ok(state::services()?.downloads.storage().await?.into())
}

/// Recommended smart-download size in MB (1 MB = 1,000,000 bytes): 10 % of the
/// free space the app last reported with `set_device_conditions`, at least
/// 2000 and at most 32000. None until the app has reported free space.
/// Used by: Settings > Smart downloads (the suggested size).
pub async fn recommended_download_limit_mb() -> anyhow::Result<Option<u32>> {
    Ok(state::services()?.downloads.recommended_limit_mb())
}

/// Live download progress (queued, progress, done, failed, waiting, storage).
/// Subscribe once; the stream stays open. Used by: Downloads screen, download badges.
pub fn download_events(sink: StreamSink<DownloadEvent>) -> anyhow::Result<()> {
    let mut events = state::services()?.downloads.events();
    state::runtime().spawn(async move {
        while let Some(e) = events.next().await {
            if sink.add(e.into()).is_err() {
                break;
            }
        }
    });
    Ok(())
}

// --- local music folders ----------------------------------------------------

/// Add a music folder on this device and scan it. Used by: Settings > Local files.
pub async fn add_local_folder(path: String) -> anyhow::Result<LocalFolder> {
    let core = state::core()?;
    let folder = core.services.local_files.add_folder(&path).await?;
    let local = core.services.local_files.clone();
    state::runtime().spawn(async move {
        if let Err(e) = local.scan(Some(&path)).await {
            tracing::warn!(error = %e, "local folder scan failed");
        }
        crate::changes_api::library_changed(&core);
    });
    Ok(folder.into())
}

/// Remove a music folder (its songs stop playing from this device).
/// Used by: Settings > Local files.
pub async fn remove_local_folder(path: String) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services.local_files.remove_folder(&path).await?;
    crate::changes_api::library_changed(&core);
    Ok(())
}

/// Music folders added on this device. Used by: Settings > Local files.
pub async fn local_folders() -> anyhow::Result<Vec<LocalFolder>> {
    Ok(convert::vec(
        state::services()?.local_files.folders().await?,
    ))
}

/// Scan one folder (or all when None) for new, changed and deleted files.
/// Used by: Settings > Local files "Scan now".
pub async fn scan_local_folders(path: Option<String>) -> anyhow::Result<ScanReport> {
    let core = state::core()?;
    let report = core.services.local_files.scan(path.as_deref()).await?;
    // Serene looks at each start: a look that found nothing changes nothing.
    if report.added + report.updated + report.removed > 0 {
        crate::changes_api::library_changed(&core);
    }
    Ok(report.into())
}
