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

/// An album page: album, songs in order and whether it's saved. Fetches the
/// track list from providers the first time. None if unknown.
/// Used by: Album screen.
pub async fn album_page(album_id: String) -> anyhow::Result<Option<AlbumPage>> {
    let s = state::services_with_plugins().await?;
    let started = std::time::Instant::now();
    let aid = id(&album_id);
    // The saved flag is a quick local read; ask for it while the album loads.
    let (detail, saved) = futures::join!(s.catalog.album(&aid), s.library.is_album_saved(&aid));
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
