//! Your library: likes, saved albums, followed artists, hidden items,
//! playlists, folders, pins, the library list, recently played and imports.

use crate::convert;
use crate::frb_generated::StreamSink;
use crate::models::{
    Artist, EntityType, Folder, HiddenItem, ImportEvent, ImportEventKind, InsertAt, LibraryFilter,
    LibrarySort, LibraryView, LikedTrack, Pin, Playlist, PlaylistItem, PlaylistPatch, RecentItem,
};
use crate::state;
use serene_types as st;
use std::sync::Arc;

fn id(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

fn opt_id(s: &Option<String>) -> Option<st::SereneId> {
    s.as_deref()
        .filter(|x| !x.is_empty())
        .map(st::SereneId::from)
}

/// Run a library write, then tell sync there is something to upload.
macro_rules! synced {
    ($core:ident, $body:expr) => {{
        let r = $body;
        $core.changed();
        r
    }};
}

// --- likes, saves, follows, hidden -----------------------------------------

/// Like a song (adds it to Liked Songs). Used by: heart button everywhere.
pub async fn like_track(track_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services.library.like_track(&id(&track_id)).await?
    );
    crate::changes_api::likes_changed(&core, &track_id);
    Ok(())
}

/// Unlike a song. Used by: heart button everywhere.
pub async fn unlike_track(track_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services.library.unlike_track(&id(&track_id)).await?
    );
    crate::changes_api::likes_changed(&core, &track_id);
    Ok(())
}

/// true if the song is liked. Used by: heart button state.
pub async fn is_track_liked(track_id: String) -> anyhow::Result<bool> {
    Ok(state::services()?.library.is_liked(&id(&track_id)).await?)
}

/// Liked songs, newest first, one page (`limit` 0 = 50). Used by: Liked Songs screen.
pub async fn liked_tracks(limit: u32, offset: u32) -> anyhow::Result<Vec<LikedTrack>> {
    let page = st::Page {
        limit: if limit == 0 { 50 } else { limit },
        offset,
    };
    Ok(convert::vec(
        state::services()?.library.liked_tracks(page).await?,
    ))
}

/// How many songs are liked. Used by: Liked Songs header, library row.
pub async fn liked_count() -> anyhow::Result<u32> {
    Ok(state::services()?.library.liked_count().await?)
}

/// Save an album to the library. Used by: Album screen "Save".
pub async fn save_album(album_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services.library.save_album(&id(&album_id)).await?
    );
    Ok(())
}

/// Remove a saved album from the library. Used by: Album screen.
pub async fn unsave_album(album_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services.library.unsave_album(&id(&album_id)).await?
    );
    Ok(())
}

/// true if the album is saved. Used by: Album screen.
pub async fn is_album_saved(album_id: String) -> anyhow::Result<bool> {
    Ok(state::services()?
        .library
        .is_album_saved(&id(&album_id))
        .await?)
}

/// Follow an artist. Used by: Artist screen "Follow".
pub async fn follow_artist(artist_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services.library.follow_artist(&id(&artist_id)).await?
    );
    Ok(())
}

/// Unfollow an artist. Used by: Artist screen.
pub async fn unfollow_artist(artist_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .unfollow_artist(&id(&artist_id))
            .await?
    );
    Ok(())
}

/// true if you follow the artist. Used by: Artist screen.
pub async fn is_following_artist(artist_id: String) -> anyhow::Result<bool> {
    Ok(state::services()?
        .library
        .is_following(&id(&artist_id))
        .await?)
}

/// Artists you follow. Used by: Library (artists), release radar settings.
pub async fn followed_artists() -> anyhow::Result<Vec<Artist>> {
    Ok(convert::vec(
        state::services()?.library.followed_artists().await?,
    ))
}

/// Hide a song (`entity_type` Track) or stop playing an artist (Artist).
/// Hidden items are skipped in the queue and left out of search and mixes.
/// Used by: song menu "Hide", artist menu "Don't play this artist".
pub async fn hide_item(entity_type: EntityType, entity_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .hide(entity_type.into(), &id(&entity_id))
            .await?
    );
    Ok(())
}

/// Undo hiding a song or artist. Used by: Settings > Hidden.
pub async fn unhide_item(entity_type: EntityType, entity_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .unhide(entity_type.into(), &id(&entity_id))
            .await?
    );
    Ok(())
}

/// Every hidden song and blocked artist. Used by: Settings > Hidden.
pub async fn hidden_items() -> anyhow::Result<Vec<HiddenItem>> {
    Ok(convert::vec(state::services()?.library.hidden().await?))
}

/// true if the song is hidden or one of its artists is blocked. Used by: song menu.
pub async fn is_track_hidden(track_id: String) -> anyhow::Result<bool> {
    Ok(state::services()?
        .library
        .is_track_hidden(&id(&track_id))
        .await?)
}

// --- playlists and folders ------------------------------------------------

/// Make a new playlist at the end of a folder (None = top level).
/// Used by: Library "New playlist", add-to-playlist sheet.
pub async fn create_playlist(name: String, folder_id: Option<String>) -> anyhow::Result<Playlist> {
    let core = state::core()?;
    let name = name.trim();
    if name.is_empty() {
        anyhow::bail!("invalid input: a playlist needs a name");
    }
    let p = synced!(
        core,
        core.services
            .library
            .create_playlist(name, opt_id(&folder_id).as_ref())
            .await?
    );
    Ok(p.into())
}

/// Change a playlist's name, description or cover. Used by: Edit playlist screen.
pub async fn update_playlist(
    playlist_id: String,
    patch: PlaylistPatch,
) -> anyhow::Result<Playlist> {
    let core = state::core()?;
    let p = synced!(
        core,
        core.services
            .library
            .update_playlist(&id(&playlist_id), &patch.into())
            .await?
    );
    Ok(p.into())
}

/// Delete a playlist. Used by: playlist menu "Delete".
pub async fn delete_playlist(playlist_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .delete_playlist(&id(&playlist_id))
            .await?
    );
    Ok(())
}

/// One playlist (without items). None if unknown. Used by: Playlist screen header.
pub async fn get_playlist(playlist_id: String) -> anyhow::Result<Option<Playlist>> {
    Ok(state::services()?
        .library
        .playlist(&id(&playlist_id))
        .await?
        .map(Into::into))
}

/// Every playlist in folder/position order. Used by: add-to-playlist sheet.
pub async fn playlists() -> anyhow::Result<Vec<Playlist>> {
    Ok(convert::vec(state::services()?.library.playlists().await?))
}

/// A playlist's songs in order. Used by: Playlist screen.
pub async fn playlist_items(playlist_id: String) -> anyhow::Result<Vec<PlaylistItem>> {
    Ok(convert::vec(
        state::services()?
            .library
            .playlist_items(&id(&playlist_id))
            .await?,
    ))
}

/// Add songs (in this order) to a playlist at `at`. Returns the new entries.
/// Used by: add-to-playlist sheet.
pub async fn add_to_playlist(
    playlist_id: String,
    track_ids: Vec<String>,
    at: InsertAt,
) -> anyhow::Result<Vec<PlaylistItem>> {
    let core = state::core()?;
    let items = synced!(
        core,
        core.services
            .library
            .add_to_playlist(&id(&playlist_id), &convert::ids(track_ids), at.try_into()?)
            .await?
    );
    Ok(convert::vec(items))
}

/// Remove entries from a playlist by item id (`PlaylistItem.id`). Used by: Playlist screen.
pub async fn remove_playlist_items(item_ids: Vec<String>) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .remove_playlist_items(&convert::ids(item_ids))
            .await?
    );
    Ok(())
}

/// Move one playlist entry (drag to reorder). Used by: Playlist screen edit mode.
pub async fn move_playlist_item(item_id: String, at: InsertAt) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .move_playlist_item(&id(&item_id), at.try_into()?)
            .await?
    );
    Ok(())
}

/// Move a playlist into a folder (None = top level) and/or reorder it. Used by: Library.
pub async fn move_playlist(
    playlist_id: String,
    folder_id: Option<String>,
    at: InsertAt,
) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .move_playlist(
                &id(&playlist_id),
                opt_id(&folder_id).as_ref(),
                at.try_into()?
            )
            .await?
    );
    Ok(())
}

/// Move a playlist into a folder (None = top level), at the end.
/// Used by: playlist menu "Move to folder".
pub async fn move_playlist_to_folder(
    playlist_id: String,
    folder_id: Option<String>,
) -> anyhow::Result<()> {
    move_playlist(
        playlist_id,
        folder_id,
        InsertAt {
            kind: crate::models::InsertAtKind::End,
            id: None,
        },
    )
    .await
}

/// Set a playlist's cover to a picture (a web address or a file path on this
/// device), or None to go back to the automatic mosaic of its songs.
/// Used by: Edit playlist screen "Change cover".
pub async fn set_playlist_cover(
    playlist_id: String,
    image_path_or_url: Option<String>,
) -> anyhow::Result<Playlist> {
    let cover = image_path_or_url
        .map(|p| p.trim().to_string())
        .filter(|p| !p.is_empty());
    let core = state::core()?;
    // A picture file is copied into the app's own folder, so it stays when the
    // picker's copy goes and can be sent to the account (and come back on
    // another phone). Web addresses are kept as they are.
    let cover = match cover {
        Some(p)
            if !p.to_ascii_lowercase().starts_with("http://")
                && !p.to_ascii_lowercase().starts_with("https://")
                && !p.to_ascii_lowercase().starts_with("cover://") =>
        {
            let dest = serene_sync::local_cover_path(
                std::path::Path::new(&core.config.data_dir),
                &playlist_id,
            );
            if std::path::Path::new(&p) != dest {
                let bytes = std::fs::read(&p).map_err(|e| {
                    anyhow::anyhow!("invalid input: could not read that picture ({e})")
                })?;
                if let Some(dir) = dest.parent() {
                    std::fs::create_dir_all(dir)?;
                }
                std::fs::write(&dest, bytes).map_err(|e| {
                    anyhow::anyhow!("storage error: could not save the cover ({e})")
                })?;
            }
            Some(dest.to_string_lossy().into_owned())
        }
        other => other,
    };
    let patch = st::PlaylistPatch {
        cover_url: Some(cover),
        ..Default::default()
    };
    let p = synced!(
        core,
        core.services
            .library
            .update_playlist(&id(&playlist_id), &patch)
            .await?
    );
    Ok(p.into())
}

/// Make a folder inside `parent_id` (None = top level). Used by: Library "New folder".
pub async fn create_folder(name: String, parent_id: Option<String>) -> anyhow::Result<Folder> {
    let core = state::core()?;
    let name = name.trim();
    if name.is_empty() {
        anyhow::bail!("invalid input: a folder needs a name");
    }
    let f = synced!(
        core,
        core.services
            .library
            .create_folder(name, opt_id(&parent_id).as_ref())
            .await?
    );
    Ok(f.into())
}

/// Rename a folder. Used by: folder menu.
pub async fn rename_folder(folder_id: String, name: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .rename_folder(&id(&folder_id), name.trim())
            .await?
    );
    Ok(())
}

/// Move a folder into another (None = top level) and/or reorder it. Refuses
/// to move a folder into itself. Used by: Library.
pub async fn move_folder(
    folder_id: String,
    parent_id: Option<String>,
    at: InsertAt,
) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .move_folder(&id(&folder_id), opt_id(&parent_id).as_ref(), at.try_into()?)
            .await?
    );
    Ok(())
}

/// Delete a folder; what's inside moves up to its parent. Used by: folder menu.
pub async fn delete_folder(folder_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services.library.delete_folder(&id(&folder_id)).await?
    );
    Ok(())
}

/// Every folder. Used by: Library, move-to-folder sheet.
pub async fn folders() -> anyhow::Result<Vec<Folder>> {
    Ok(convert::vec(state::services()?.library.folders().await?))
}

// --- pins and the library list -----------------------------------------------

/// Pin a playlist, album, artist, folder or Liked Songs (`entity_id` "") to
/// the top of the library. Used by: long-press menu "Pin".
pub async fn pin_item(entity_type: EntityType, entity_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .pin(entity_type.into(), &entity_id)
            .await?
    );
    Ok(())
}

/// Unpin. Used by: long-press menu "Unpin".
pub async fn unpin_item(entity_type: EntityType, entity_id: String) -> anyhow::Result<()> {
    let core = state::core()?;
    synced!(
        core,
        core.services
            .library
            .unpin(entity_type.into(), &entity_id)
            .await?
    );
    Ok(())
}

/// Pinned items in order. Used by: Library.
pub async fn pins() -> anyhow::Result<Vec<Pin>> {
    Ok(convert::vec(state::services()?.library.pins().await?))
}

/// The library list: pinned first, then everything sorted and filtered.
/// Used by: Library screen.
pub async fn library_view(sort: LibrarySort, filter: LibraryFilter) -> anyhow::Result<LibraryView> {
    Ok(state::services()?
        .library
        .library(sort.into(), filter.into())
        .await?
        .into())
}

/// Recently played albums/playlists/artists/mixes/songs, newest first
/// (`limit` 0 = 20). Private-session plays are left out.
/// Used by: Home "Recently played".
pub async fn recently_played(limit: u32) -> anyhow::Result<Vec<RecentItem>> {
    let limit = if limit == 0 { 20 } else { limit };
    Ok(convert::vec(
        state::services()?.library.recently_played(limit).await?,
    ))
}

// --- import -------------------------------------------------------------------

/// Import a playlist from another app by its share link. Streams progress
/// (one `Progress` per song), then one `Done` with the report (matched, not
/// found, unsure), or one `Failed` with the reason; then the stream closes.
/// Used by: Import playlist screen.
pub async fn import_playlist(url: String, sink: StreamSink<ImportEvent>) -> anyhow::Result<()> {
    let sink = Arc::new(sink);
    run_import(url, move |e| {
        let _ = sink.add(e);
    })
    .await;
    Ok(())
}

/// The import logic, with any event callback (the stream sink, or a test collector).
pub(crate) async fn run_import(url: String, emit: impl Fn(ImportEvent) + Send + Sync + 'static) {
    let blank = |kind| ImportEvent {
        kind,
        done: 0,
        total: 0,
        current_title: None,
        report: None,
        error: None,
    };
    let core = match state::core() {
        Ok(c) => c,
        Err(e) => {
            return emit(ImportEvent {
                error: Some(e.to_string()),
                ..blank(ImportEventKind::Failed)
            });
        }
    };
    let emit = Arc::new(emit);
    let progress_emit = emit.clone();
    let progress: Box<dyn Fn(st::ImportProgress) + Send + Sync> =
        Box::new(move |p: st::ImportProgress| {
            progress_emit(ImportEvent {
                kind: ImportEventKind::Progress,
                done: p.done,
                total: p.total,
                current_title: p.current_title,
                report: None,
                error: None,
            })
        });
    match core
        .services
        .matcher
        .import_playlist(url.trim(), Some(progress))
        .await
    {
        Ok(report) => {
            crate::playlist_tools_api::record_import_origin(&core.services, &url, &report).await;
            core.changed();
            emit(ImportEvent {
                done: report.total,
                total: report.total,
                report: Some(report.into()),
                ..blank(ImportEventKind::Done)
            })
        }
        Err(e) => emit(ImportEvent {
            error: Some(e.to_string()),
            ..blank(ImportEventKind::Failed)
        }),
    }
}

/// Keep a loudness the player measured on the first play of a song (for
/// "Normalise volume"). Stored only when the song has none yet: a tag or a
/// value measured at download time always wins. `lufs` outside -70..0 (or not
/// a number) is ignored, and so is an unknown song. Returns true when the
/// value was stored; the change syncs like any other song update.
/// Used by: the player, after measuring a song with no known loudness.
pub async fn set_track_loudness(track_id: String, lufs: f64) -> anyhow::Result<bool> {
    if !lufs.is_finite() || !(-70.0..=0.0).contains(&lufs) {
        return Ok(false);
    }
    let core = state::core()?;
    let Some(mut track) = core.services.library.track(&id(&track_id)).await? else {
        return Ok(false);
    };
    if track.loudness_lufs.is_some() {
        return Ok(false);
    }
    track.loudness_lufs = Some(lufs as f32);
    synced!(core, core.services.library.upsert_track(&track).await?);
    // A stream prepared earlier (or playing now) was resolved with no loudness:
    // give it the value so the next start, or a replay, normalises.
    let lufs = lufs as f32;
    core.prepared.lock().set_loudness(&id(&track_id), lufs);
    if let Some(s) = core.player.lock().current_stream.as_mut() {
        if s.track_id.as_str() == track_id {
            s.loudness_lufs = Some(lufs);
        }
    }
    Ok(true)
}
