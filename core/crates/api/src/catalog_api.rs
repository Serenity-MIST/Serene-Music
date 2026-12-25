//! Song, album, artist and remote playlist pages; metadata edits; provider priority.

use crate::convert::{self, parse_json};
use crate::models::{
    AlbumPage, Artist, ArtistPage, EntityType, InsertAt, InsertAtKind, MetadataOverride, Playlist,
    ProviderPriority, RemotePlaylist, Track,
};
use crate::state;
use serene_types as st;

fn id(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

/// One song by id (from the device, no network). None if unknown.
/// Used by: song menu, now playing, edit screen.
pub async fn get_track(track_id: String) -> anyhow::Result<Option<Track>> {
    Ok(state::services()?
        .catalog
        .track(&id(&track_id))
        .await?
        .map(Into::into))
}

/// Many songs by id at once, from the library only. Unknown ids are left out,
/// so the answer can be shorter. Used by: Downloads, the car's lists.
pub async fn get_tracks(track_ids: Vec<String>) -> anyhow::Result<Vec<Track>> {
    let ids: Vec<st::SereneId> = track_ids.iter().map(|i| id(i)).collect();
    Ok(convert::vec(state::services()?.library.tracks(&ids).await?))
}

/// An album whose songs are stored is shown as stored after this long; the
/// sources fill it in later.
const ALBUM_PATIENCE: std::time::Duration = std::time::Duration::from_secs(4);
/// With nothing stored to show, this long before "try again".
const ALBUM_LIMIT: std::time::Duration = std::time::Duration::from_secs(25);

/// The album as the sources know it, or as stored when they take too long.
/// The question goes on behind it: once answered, open pages are told (once
/// per album, so a source that is always slow can't make them ask for ever).
async fn album_soon(
    core: &std::sync::Arc<state::Core>,
    aid: &st::SereneId,
    ask: impl Future<Output = st::Result<Option<st::AlbumDetail>>> + Send + 'static,
    patience: std::time::Duration,
    limit: std::time::Duration,
) -> anyhow::Result<Option<st::AlbumDetail>> {
    static TOLD: parking_lot::Mutex<std::collections::BTreeSet<String>> =
        parking_lot::Mutex::new(std::collections::BTreeSet::new());
    let mut asking = state::runtime().spawn(ask);
    if let Ok(r) = tokio::time::timeout(patience, &mut asking).await {
        return Ok(r??);
    }
    let lib = &core.services.library;
    let stored = match lib.album(aid).await? {
        Some(album) => {
            let tracks = lib.album_tracks(&album.id).await?;
            (!tracks.is_empty()).then_some(st::AlbumDetail { album, tracks })
        }
        None => None,
    };
    let Some(stored) = stored else {
        return match tokio::time::timeout(limit.saturating_sub(patience), asking).await {
            Ok(r) => Ok(r??),
            Err(_) => anyhow::bail!("the album took too long to load"),
        };
    };
    let c = core.clone();
    let album = aid.to_string();
    state::runtime().spawn(async move {
        if matches!(asking.await, Ok(Ok(Some(_)))) && TOLD.lock().insert(album) {
            crate::changes_api::synced_now(&c);
        }
    });
    Ok(Some(stored))
}

/// An album page: album, songs in order and whether it's saved. Fetches the
/// track list from providers the first time. None if unknown.
/// Used by: Album screen.
pub async fn album_page(album_id: String) -> anyhow::Result<Option<AlbumPage>> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let s = &core.services;
    let started = std::time::Instant::now();
    let aid = id(&album_id);
    // The saved flag is a quick local read; ask for it while the album loads.
    let (catalog, a) = (s.catalog.clone(), aid.clone());
    let ask = async move { catalog.album(&a).await };
    let (detail, saved) = futures::join!(
        album_soon(&core, &aid, ask, ALBUM_PATIENCE, ALBUM_LIMIT),
        s.library.is_album_saved(&aid)
    );
    let Some(detail) = detail? else {
        return Ok(None);
    };
    let saved = saved?;
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        songs = detail.tracks.len(),
        "api album_page"
    );
    Ok(Some(AlbumPage {
        album: detail.album.into(),
        tracks: convert::vec(detail.tracks),
        saved,
    }))
}

/// How many songs an album holds right now, read from the library only: no
/// provider is asked, nothing is fetched. For download totals and lists; the
/// album page (`album_page`) is the call that checks the catalogs.
/// Used by: Downloads counts.
pub async fn album_song_count(album_id: String) -> anyhow::Result<Option<u32>> {
    let s = state::services_with_plugins().await?;
    let aid = id(&album_id);
    if s.library.album(&aid).await?.is_none() {
        return Ok(None);
    }
    Ok(Some(s.library.album_tracks(&aid).await?.len() as u32))
}

/// An artist page: top songs, albums (newest first), similar artists and
/// whether you follow them. None if unknown. Used by: Artist screen.
pub async fn artist_page(artist_id: String) -> anyhow::Result<Option<ArtistPage>> {
    let s = state::services_with_plugins().await?;
    let started = std::time::Instant::now();
    let aid = id(&artist_id);
    let (detail, following) = futures::join!(s.catalog.artist(&aid), s.library.is_following(&aid));
    let Some(detail) = detail? else {
        return Ok(None);
    };
    let following = following?;
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        top = detail.top_tracks.len(),
        albums = detail.albums.len(),
        "api artist_page"
    );
    Ok(Some(ArtistPage {
        artist: detail.artist.into(),
        top_tracks: convert::vec(detail.top_tracks),
        albums: convert::vec(detail.albums),
        similar: convert::vec(detail.similar),
        following,
    }))
}

/// Open a playlist that lives on a source (from search results), with its songs.
/// Used by: Playlist screen (remote).
pub async fn remote_playlist(
    plugin_id: String,
    provider_ref: String,
) -> anyhow::Result<RemotePlaylist> {
    let services = state::services_with_plugins().await?;
    let started = std::time::Instant::now();
    let playlist = services
        .catalog
        .remote_playlist(&plugin_id, &provider_ref)
        .await?;
    tracing::info!(
        ms = started.elapsed().as_millis() as u64,
        songs = playlist.tracks.len(),
        "api remote_playlist"
    );
    Ok(playlist.into())
}

/// Save a source's playlist into the library as a new playlist with the same
/// name, description and songs. Returns the new library playlist.
/// Used by: Playlist screen (remote) "Save".
pub async fn save_remote_playlist(
    plugin_id: String,
    provider_ref: String,
) -> anyhow::Result<Playlist> {
    let core = state::core()?;
    state::wait_plugins_ready(&core).await;
    let s = &core.services;
    let remote = s.catalog.remote_playlist(&plugin_id, &provider_ref).await?;
    let playlist = s.library.create_playlist(&remote.title, None).await?;
    let saved = fill_playlist(s, &playlist.id, &remote).await;
    if saved.is_err() {
        // No empty playlist left behind.
        let _ = s.library.delete_playlist(&playlist.id).await;
    }
    core.changed();
    Ok(saved?.into())
}

async fn fill_playlist(
    s: &st::traits::Services,
    id: &st::SereneId,
    remote: &st::RemotePlaylist,
) -> anyhow::Result<st::Playlist> {
    let patch = st::PlaylistPatch {
        description: remote.description.clone().map(Some),
        cover_url: remote.artwork_url.clone().map(Some),
        ..Default::default()
    };
    let mut playlist = s.library.update_playlist(id, &patch).await?;
    let track_ids: Vec<st::SereneId> = remote.tracks.iter().map(|t| t.id.clone()).collect();
    if !track_ids.is_empty() {
        let at: st::InsertAt = InsertAt {
            kind: InsertAtKind::End,
            id: None,
        }
        .try_into()?;
        s.library.add_to_playlist(id, &track_ids, at).await?;
        if let Some(p) = s.library.playlist(id).await? {
            playlist = p;
        }
    }
    Ok(playlist)
}

/// Ask metadata providers for more about a song (credits, genres, better
/// cover) and return the updated song. Used by: song credits sheet.
pub async fn enrich_track(track_id: String) -> anyhow::Result<Track> {
    Ok(state::services_with_plugins()
        .await?
        .catalog
        .enrich_track(&id(&track_id))
        .await?
        .into())
}

/// Songs related to a song (`limit` 0 = 20). Used by: now playing "Related", song menu.
pub async fn related_tracks(track_id: String, limit: u32) -> anyhow::Result<Vec<Track>> {
    let limit = if limit == 0 { 20 } else { limit };
    Ok(convert::vec(
        state::services_with_plugins()
            .await?
            .catalog
            .related_tracks(&id(&track_id), limit)
            .await?,
    ))
}

/// Similar artists (`limit` 0 = 20). Used by: Artist screen "Fans also like".
pub async fn similar_artists(artist_id: String, limit: u32) -> anyhow::Result<Vec<Artist>> {
    let limit = if limit == 0 { 20 } else { limit };
    Ok(convert::vec(
        state::services_with_plugins()
            .await?
            .catalog
            .similar_artists(&id(&artist_id), limit)
            .await?,
    ))
}

/// Save your edit of one field of a song, album or artist; it always wins
/// over providers. `field` is a column name (`title`, `artwork_url`,
/// `release_date`, `genres`, ...); `value_json` is its JSON value, e.g.
/// `"\"New title\""` or `"[\"rock\"]"`. Used by: Edit details screen.
pub async fn set_metadata_override(
    entity_type: EntityType,
    entity_id: String,
    field: String,
    value_json: String,
) -> anyhow::Result<()> {
    let core = state::core()?;
    let value = parse_json(&value_json)?;
    core.services
        .catalog
        .set_override(entity_type.into(), &id(&entity_id), &field, value)
        .await?;
    core.changed();
    Ok(())
}

/// Remove your edit of one field; the provider value comes back. Used by: Edit details screen.
pub async fn clear_metadata_override(
    entity_type: EntityType,
    entity_id: String,
    field: String,
) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services
        .catalog
        .clear_override(entity_type.into(), &id(&entity_id), &field)
        .await?;
    core.changed();
    Ok(())
}

/// Your edits of one song, album or artist. Used by: Edit details screen.
pub async fn metadata_overrides(
    entity_type: EntityType,
    entity_id: String,
) -> anyhow::Result<Vec<MetadataOverride>> {
    Ok(convert::vec(
        state::services()?
            .catalog
            .overrides(entity_type.into(), &id(&entity_id))
            .await?,
    ))
}

/// Which provider wins for each metadata field. Used by: Settings > Metadata providers.
pub async fn provider_priority() -> anyhow::Result<ProviderPriority> {
    Ok(state::services()?.catalog.provider_priority().await?.into())
}

/// Save the provider order (preferred first), overall and per field.
/// Used by: Settings > Metadata providers.
pub async fn set_provider_priority(priority: ProviderPriority) -> anyhow::Result<()> {
    let core = state::core()?;
    core.services
        .catalog
        .set_provider_priority(priority.into())
        .await?;
    core.changed();
    Ok(())
}

/// The fields of a song, album or artist you can edit with
/// `set_metadata_override` (empty for anything else).
/// Used by: Edit details screen.
#[flutter_rust_bridge::frb(sync)]
pub fn editable_metadata_fields(entity_type: EntityType) -> Vec<String> {
    serene_catalog::overrides::editable_fields(entity_type.into())
        .iter()
        .map(|f| f.to_string())
        .collect()
}

#[cfg(test)]
mod album_tests {
    use super::*;
    use crate::tests::{LOCK, fresh};
    use serene_types::fakes::data;
    use std::time::Duration;

    #[tokio::test]
    async fn a_slow_album_shows_what_is_stored_and_tells_once_when_it_is_there() {
        let _l = LOCK.lock().await;
        let core = fresh();
        let (soon, limit) = (Duration::from_millis(20), Duration::from_millis(60));
        let aid = core.services.library.track(&id(data::TRACK_01)).await;
        let aid = aid.unwrap().unwrap().album_id.unwrap();
        let mut rx = core.changes.subscribe();
        for told in [true, false] {
            let (c, a) = (core.clone(), aid.clone());
            let ask = async move {
                tokio::time::sleep(Duration::from_millis(80)).await;
                c.services.catalog.album(&a).await
            };
            let got = album_soon(&core, &aid, ask, soon, limit).await.unwrap();
            assert!(!got.unwrap().tracks.is_empty());
            let news = tokio::time::timeout(Duration::from_millis(400), rx.recv()).await;
            assert_eq!(news.is_ok(), told);
        }
        // Nothing stored: it waits, but not for ever.
        let never = std::future::pending::<st::Result<Option<st::AlbumDetail>>>();
        assert!(
            album_soon(&core, &id("al-unknown"), never, soon, limit)
                .await
                .is_err()
        );
    }
}
