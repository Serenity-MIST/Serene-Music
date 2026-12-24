//! "Wrong song": the upload a song plays from is not that song. It is never
//! used for it again, on any device, and the next best one takes its place.

use crate::player;
use crate::state::{self, Core};
use serene_matcher::{set_wrong_uploads, wrong_uploads};
use serene_types as st;
use std::sync::Arc;

/// What "Wrong song" did. Give it back to [`undo_wrong_song`] to undo it.
#[derive(Debug, Clone, PartialEq)]
pub struct WrongSong {
    pub track_id: String,
    /// The upload marked as wrong; empty when no source has one for the song.
    pub plugin_id: String,
    pub source_ref: String,
    /// Another upload is used from now on. False: let the person choose.
    pub has_next: bool,
    /// It was the version the person had chosen.
    pub was_pick: bool,
    pub pick_label: Option<String>,
    /// The song's own saved copy of that upload was removed.
    pub removed_download: bool,
    /// ... and the person had asked for that copy.
    pub was_download: bool,
}

fn id(s: &str) -> st::SereneId {
    s.into()
}

async fn track_of(core: &Core, track_id: &str) -> anyhow::Result<st::Track> {
    let t = core.services.catalog.track(&id(track_id)).await?;
    t.ok_or_else(|| anyhow::anyhow!("not found: song {track_id}"))
}

/// The upload `track` plays from: the one open now, else the saved copy's,
/// else the one that would be played.
async fn upload_of(core: &Core, track: &st::Track) -> anyhow::Result<Option<(String, String)>> {
    let now = core.player.lock().current_stream.clone();
    if let Some(s) = now.filter(|s| s.track_id == track.id) {
        return Ok(Some((s.plugin_id, s.source_ref)));
    }
    let found = core
        .services
        .matcher
        .resolve(track, core.stream_quality())
        .await;
    match found {
        Ok(s) => Ok(Some((s.plugin_id, s.source_ref))),
        Err(st::SereneError::NoStream(_)) => Ok(None),
        Err(e) => Err(e.into()),
    }
}

/// Never use the upload this song plays from again. If the song is playing,
/// the next best upload starts from the beginning. Used by: Now Playing menu
/// and song menu, "Wrong song".
pub async fn wrong_song(track_id: String) -> anyhow::Result<WrongSong> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let track = track_of(&core, &track_id).await?;
    let s = &core.services;
    let mut out = WrongSong {
        track_id,
        plugin_id: String::new(),
        source_ref: String::new(),
        has_next: false,
        was_pick: false,
        pick_label: None,
        removed_download: false,
        was_download: false,
    };
    let Some((plugin, source_ref)) = upload_of(&core, &track).await? else {
        return Ok(out);
    };
    let mut wrong = wrong_uploads(&*s.library, &track.id).await?;
    let this = (plugin.clone(), source_ref.clone());
    if !wrong.contains(&this) {
        wrong.push(this);
        set_wrong_uploads(&*s.library, &track.id, &wrong).await?;
    }
    let pick = s.library.stream_pick(&track.id).await?;
    if let Some((_, _, label)) = pick.filter(|(p, r, _)| *p == plugin && *r == source_ref) {
        out.was_pick = true;
        out.pick_label = label;
        s.matcher.clear_pick(&track.id).await?;
    }
    // Only this song's own copy, and only when it is that upload. A file of
    // the person's own is left alone: it is just not used for this song.
    let saved = s.device_store.download(&track.id).await?.filter(|d| {
        d.plugin_id.as_deref() == Some(plugin.as_str())
            && d.source_ref.as_deref() == Some(source_ref.as_str())
    });
    if let Some(d) = saved {
        s.downloads.remove(&track.id).await?;
        out.removed_download = true;
        out.was_download = d.origin == st::DownloadOrigin::Manual;
    }
    tracing::info!(track = %track.id, plugin = %plugin, "marked as the wrong upload");
    out.plugin_id = plugin;
    out.source_ref = source_ref;
    // No signal to look for another one now: that happens at the next play.
    out.has_next = match player::use_other_upload(&core, &track).await {
        Ok(found) => found,
        Err(e) => {
            tracing::info!(track = %track.id, error = %e, "no other upload looked for yet");
            true
        }
    };
    core.changed();
    Ok(out)
}

/// Undo [`wrong_song`]: the upload may be used again, the person's choice is
/// back and a removed download is fetched again (on Wi-Fi, by the usual rules).
pub async fn undo_wrong_song(done: WrongSong) -> anyhow::Result<()> {
    let core = state::core()?;
    let track = track_of(&core, &done.track_id).await?;
    let s = &core.services;
    let mut wrong = wrong_uploads(&*s.library, &track.id).await?;
    wrong.retain(|(p, r)| *p != done.plugin_id || *r != done.source_ref);
    set_wrong_uploads(&*s.library, &track.id, &wrong).await?;
    if done.was_pick {
        s.library
            .set_stream_pick(
                &track.id,
                &done.plugin_id,
                &done.source_ref,
                done.pick_label.as_deref(),
            )
            .await?;
    }
    if done.was_download {
        let ids = [track.id.clone()];
        if let Err(e) = s.downloads.download_tracks(&ids, false).await {
            tracing::warn!(error = %e, "the removed download could not be asked for again");
        }
    }
    if let Err(e) = player::use_other_upload(&core, &track).await {
        tracing::info!(track = %track.id, error = %e, "the upload is used at the next play");
    }
    core.changed();
    Ok(())
}

/// How many uploads are marked as wrong for a song. Used by: "Switch source".
pub async fn wrong_song_count(track_id: String) -> anyhow::Result<u32> {
    let s = state::services()?;
    Ok(wrong_uploads(&*s.library, &id(&track_id)).await?.len() as u32)
}

/// Let every upload marked as wrong for a song be used again. Used by:
/// "Switch source".
pub async fn forget_wrong_songs(track_id: String) -> anyhow::Result<()> {
    let core: Arc<Core> = state::core()?;
    set_wrong_uploads(&*core.services.library, &id(&track_id), &[]).await?;
    core.changed();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::player;
    use crate::tests::{LOCK, config};
    use serene_types::fakes::{FakeBundle, data};
    use std::sync::atomic::Ordering::SeqCst;

    /// The sample library with the real matcher.
    fn fresh() -> Arc<Core> {
        let mut b = FakeBundle::sample();
        b.services.matcher = Arc::new(serene_matcher::StreamMatcher::new(
            b.store.clone(),
            b.store.clone(),
            b.sources.clone(),
            b.catalog.clone(),
        ));
        for id in ["other-1", "other-2"] {
            let t = data::sample_tracks().remove(0);
            let up = st::ProviderTrack {
                id: id.into(),
                title: format!("{} - {}", t.artist_display, t.title),
                duration_ms: t.duration_ms,
                ..Default::default()
            };
            b.runtime.add_upload(data::PLUGIN_TEST_SOURCE, up);
        }
        player::PROBE_OVERRIDE.store(1, SeqCst);
        state::install_for_tests(b.services, config())
    }

    fn playing(core: &Core) -> String {
        let s = core.player.lock().current_stream.clone();
        s.unwrap().source_ref
    }

    #[tokio::test]
    async fn the_wrong_upload_gives_way_and_undo_brings_it_back() {
        let _l = LOCK.lock().await;
        let core = fresh();
        let t = data::TRACK_01.to_string();
        let lib = &core.services.library;
        lib.clear_stream_pick(&id(&t)).await.unwrap();
        let _ = core.services.downloads.remove(&id(&t)).await;
        player::play_tracks(vec![t.clone()], 0, None, false)
            .await
            .unwrap();
        let first = playing(&core);
        player::pick_stream(t.clone(), data::PLUGIN_TEST_SOURCE.into(), first.clone())
            .await
            .unwrap();

        let done = wrong_song(t.clone()).await.unwrap();
        assert_eq!(done.source_ref, first);
        assert!(done.has_next && done.was_pick, "{done:?}");
        assert_ne!(playing(&core), first, "the next best one plays");
        assert!(core.player.lock().playing);
        assert!(lib.stream_pick(&id(&t)).await.unwrap().is_none());
        assert_eq!(wrong_song_count(t.clone()).await.unwrap(), 1);
        // In the synced settings, so other devices know too.
        let key = format!("{}{t}", st::WRONG_UPLOADS_PREFIX);
        assert!(lib.setting(&key).await.unwrap().is_some());

        undo_wrong_song(done).await.unwrap();
        assert_eq!(playing(&core), first);
        assert_eq!(wrong_song_count(t.clone()).await.unwrap(), 0);
        assert_eq!(lib.stream_pick(&id(&t)).await.unwrap().unwrap().1, first);
    }

    #[tokio::test]
    async fn only_the_songs_own_saved_copy_of_that_upload_goes() {
        let _l = LOCK.lock().await;
        let core = fresh();
        let t = id(data::TRACK_01);
        let s = &core.services;
        s.library.clear_stream_pick(&t).await.unwrap();
        let _ = s.downloads.remove(&t).await;
        let others = s.downloads.list(None).await.unwrap();
        let used = s
            .matcher
            .resolve(
                &s.catalog.track(&t).await.unwrap().unwrap(),
                st::StreamQuality::Normal,
            )
            .await
            .unwrap();
        let save = |source_ref: &str| st::DownloadItem {
            track_id: t.clone(),
            origin: st::DownloadOrigin::Manual,
            allow_mobile: false,
            smart_reason: None,
            status: st::DownloadStatus::Done,
            plugin_id: Some(used.plugin_id.clone()),
            source_ref: Some(source_ref.into()),
            file_path: Some("content://copy".into()),
            format: None,
            bitrate_kbps: None,
            bytes_total: None,
            bytes_done: 0,
            attempts: 1,
            last_error: None,
            requested_at: 1,
            completed_at: Some(2),
            last_played_at: None,
        };
        // The saved copy is the wrong upload: it goes, and undo asks for it again.
        let item = save(&used.source_ref);
        s.device_store.upsert_download(&item).await.unwrap();
        let done = wrong_song(t.to_string()).await.unwrap();
        assert!(done.removed_download && done.was_download, "{done:?}");
        assert!(s.device_store.download(&t).await.unwrap().is_none());
        assert_eq!(s.downloads.list(None).await.unwrap(), others);
        undo_wrong_song(done).await.unwrap();
        assert!(s.device_store.download(&t).await.unwrap().is_some());

        // The song plays from another upload than the saved copy's: it stays.
        s.device_store
            .upsert_download(&save("something-else"))
            .await
            .unwrap();
        let v = serde_json::json!("online_first");
        s.library
            .set_device_setting("playback.play_order", &v)
            .await
            .unwrap();
        let done = wrong_song(t.to_string()).await.unwrap();
        assert!(!done.removed_download, "{done:?}");
        assert!(s.device_store.download(&t).await.unwrap().is_some());
    }

    #[tokio::test]
    async fn with_nothing_left_the_person_chooses() {
        let _l = LOCK.lock().await;
        let core = fresh();
        let t = data::TRACK_01.to_string();
        let _ = core.services.downloads.remove(&id(&t)).await;
        let mut left = 10;
        while wrong_song(t.clone()).await.unwrap().has_next {
            left -= 1;
            assert!(left > 0, "it comes to an end");
        }
        assert!(wrong_song_count(t.clone()).await.unwrap() >= 1);
        // Forgetting the marks brings them all back.
        forget_wrong_songs(t.clone()).await.unwrap();
        assert_eq!(wrong_song_count(t).await.unwrap(), 0);
    }
}
