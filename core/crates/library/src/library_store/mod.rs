//! `LibraryStore` on SQLite: catalog rows, likes, playlists, search, play
//! history, playback state and settings.
//!
//! The trait methods are thin async wrappers; the work is in synchronous
//! `*_sync` methods split by topic:
//! - `catalog`: tracks, albums, artists, finders, merges, provider links,
//!   overrides, stream picks.
//! - `flags`: likes, saves, follows, hidden, pins and the library list.
//! - `playlists`: playlists and folders (fractional positions).
//! - `search`: FTS5 search and artist-by-name lookup.
//! - `history`: play events, recently played, playback state, settings,
//!   devices and mixes.
//!
//! Rules every write follows: stamp `updated_at`/`updated_by`, then call
//! `ctx.record_change` in the same transaction. Deletes are tombstones.
//! Never call `self.read`/`self.write` from inside a closure (the lock is not
//! re-entrant); closures use the free functions here on the connection.

mod album_doubles;
mod artist_doubles;
pub use artist_doubles::ArtistJoins;
mod catalog;
mod flags;
mod history;
mod playlists;
mod search;
#[cfg(test)]
mod tests;

use crate::SqliteStore;
use crate::db::{Ctx, SqlResultExt, not_found};
use crate::place_keys::keys_between;
use async_trait::async_trait;
use rusqlite::{Connection, OptionalExtension, Row, params};
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::{Map, Value};
use serene_types::traits::LibraryStore;
use serene_types::util::normalise;
use serene_types::*;
use std::collections::BTreeMap;

// ---------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------

/// The snake_case string of a serde enum (same strings as the SQL CHECKs).
pub(crate) fn to_s<T: Serialize>(v: &T) -> String {
    match serde_json::to_value(v) {
        Ok(Value::String(s)) => s,
        _ => String::new(),
    }
}

/// Parse a snake_case enum string.
pub(crate) fn from_s<T: DeserializeOwned>(s: &str) -> Option<T> {
    serde_json::from_value(Value::String(s.to_string())).ok()
}

fn json_list<T: DeserializeOwned>(s: Option<String>) -> Vec<T> {
    s.and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

fn to_json<T: Serialize>(v: &T) -> String {
    serde_json::to_string(v).unwrap_or_else(|_| "null".into())
}

fn opt_u32(v: Option<i64>) -> Option<u32> {
    v.map(|v| v as u32)
}

/// A key as the JSON object `record_change` wants.
fn key_json(key: &[(&str, &str)]) -> Value {
    let mut m = Map::new();
    for (c, v) in key {
        m.insert((*c).to_string(), Value::String((*v).to_string()));
    }
    Value::Object(m)
}

/// Tombstone a live row (all key columns are text). Returns false if there
/// was no live row, in which case nothing is written.
fn tombstone(ctx: &Ctx, table: &str, key: &[(&str, &str)]) -> Result<bool> {
    use rusqlite::types::Value as Sql;
    let where_sql = key
        .iter()
        .enumerate()
        .map(|(i, (c, _))| format!("{c} = ?{}", i + 3))
        .collect::<Vec<_>>()
        .join(" AND ");
    let sql = format!(
        "UPDATE {table} SET deleted = 1, updated_at = ?1, updated_by = ?2 WHERE {where_sql} AND deleted = 0"
    );
    let mut args = vec![Sql::Integer(ctx.now), Sql::Text(ctx.device.to_string())];
    args.extend(key.iter().map(|(_, v)| Sql::Text((*v).to_string())));
    let n = ctx
        .tx
        .execute(&sql, rusqlite::params_from_iter(args))
        .db()?;
    if n > 0 {
        ctx.record_change(table, key_json(key), OutboxOp::Delete)?;
    }
    Ok(n > 0)
}

/// Is there a row (tombstoned or not) with this id?
fn row_exists(conn: &Connection, table: &str, id: &str) -> Result<bool> {
    conn.query_row(
        &format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE id = ?1)"),
        [id],
        |r| r.get(0),
    )
    .db()
}

/// Is there a live (not tombstoned) row with this id?
fn live_exists(conn: &Connection, table: &str, id: &str) -> Result<bool> {
    conn.query_row(
        &format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE id = ?1 AND deleted = 0)"),
        [id],
        |r| r.get(0),
    )
    .db()
}

/// Follow `merged_into` to the live surviving id. `None` if the row is
/// missing, tombstoned, or the chain loops.
fn survivor(conn: &Connection, table: &str, id: &str) -> Result<Option<String>> {
    let sql = format!("SELECT deleted, merged_into FROM {table} WHERE id = ?1");
    let mut stmt = conn.prepare_cached(&sql).db()?;
    let mut cur = id.to_string();
    for _ in 0..16 {
        let row: Option<(i64, Option<String>)> = stmt
            .query_row([&cur], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()
            .db()?;
        match row {
            None | Some((1, _)) => return Ok(None),
            Some((_, Some(next))) if !next.is_empty() => cur = next,
            Some(_) => return Ok(Some(cur)),
        }
    }
    Ok(None)
}

// ---------------------------------------------------------------------------
// loaders: rows to model structs
// ---------------------------------------------------------------------------

const TRACK_COLS: &str = "t.id, t.title, t.artist_display, t.album_id, t.album_display, \
    t.duration_ms, t.isrc, t.mbid, t.track_number, t.disc_number, t.explicit, t.release_date, \
    t.bpm, t.genres_json, t.credits_json, t.artwork_url, t.loudness_lufs, t.created_at, \
    t.updated_at, EXISTS(SELECT 1 FROM local_files lf WHERE lf.track_id = t.id)";

fn track_from_row(r: &Row) -> rusqlite::Result<Track> {
    Ok(Track {
        id: SereneId(r.get(0)?),
        title: r.get(1)?,
        artists: Vec::new(),
        artist_display: r.get(2)?,
        album_id: r.get::<_, Option<String>>(3)?.map(SereneId),
        album_title: r.get(4)?,
        duration_ms: r.get::<_, Option<i64>>(5)?.map(|v| v as u64),
        isrc: r.get(6)?,
        mbid: r.get(7)?,
        track_number: opt_u32(r.get(8)?),
        disc_number: opt_u32(r.get(9)?),
        explicit: r.get::<_, Option<i64>>(10)?.map(|v| v != 0),
        release_date: r.get(11)?,
        bpm: opt_u32(r.get(12)?),
        genres: json_list(r.get(13)?),
        credits: json_list(r.get(14)?),
        artwork_url: r.get(15)?,
        loudness_lufs: r.get::<_, Option<f64>>(16)?.map(|v| v as f32),
        is_local: r.get::<_, i64>(19)? != 0,
        created_at: r.get(17)?,
        updated_at: r.get(18)?,
    })
}

/// `SELECT <track cols> FROM tracks t <tail>`, with artists filled in.
fn query_tracks(conn: &Connection, tail: &str, args: impl rusqlite::Params) -> Result<Vec<Track>> {
    let sql = format!("SELECT {TRACK_COLS} FROM tracks t {tail}");
    let mut stmt = conn.prepare_cached(&sql).db()?;
    let mut tracks = stmt
        .query_map(args, track_from_row)
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    drop(stmt);
    for t in &mut tracks {
        t.artists = credits(
            conn,
            "SELECT ta.artist_id, a.name, ta.role FROM track_artists ta \
             JOIN artists a ON a.id = ta.artist_id WHERE ta.track_id = ?1 ORDER BY ta.position",
            t.id.as_str(),
            true,
        )?;
    }
    Ok(tracks)
}

fn credits(conn: &Connection, sql: &str, id: &str, with_role: bool) -> Result<Vec<ArtistCredit>> {
    let mut stmt = conn.prepare_cached(sql).db()?;
    let list = stmt
        .query_map([id], |r| {
            let featured = if with_role {
                r.get::<_, String>(2)? == "featured"
            } else {
                false
            };
            Ok(ArtistCredit {
                artist_id: SereneId(r.get(0)?),
                name: r.get(1)?,
                featured,
            })
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

const ALBUM_COLS: &str = "al.id, al.title, al.artist_display, al.album_type, al.release_date, \
    al.upc, al.mbid, al.label, al.artwork_url, al.track_count, al.genres_json, al.created_at, \
    al.updated_at";

fn query_albums(conn: &Connection, tail: &str, args: impl rusqlite::Params) -> Result<Vec<Album>> {
    let sql = format!("SELECT {ALBUM_COLS} FROM albums al {tail}");
    let mut stmt = conn.prepare_cached(&sql).db()?;
    let mut albums = stmt
        .query_map(args, |r| {
            Ok(Album {
                id: SereneId(r.get(0)?),
                title: r.get(1)?,
                artists: Vec::new(),
                artist_display: r.get(2)?,
                album_type: r.get::<_, Option<String>>(3)?.and_then(|s| from_s(&s)),
                release_date: r.get(4)?,
                upc: r.get(5)?,
                mbid: r.get(6)?,
                label: r.get(7)?,
                artwork_url: r.get(8)?,
                track_count: opt_u32(r.get(9)?),
                genres: json_list(r.get(10)?),
                created_at: r.get(11)?,
                updated_at: r.get(12)?,
            })
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    drop(stmt);
    for a in &mut albums {
        a.artists = credits(
            conn,
            "SELECT aa.artist_id, a.name FROM album_artists aa \
             JOIN artists a ON a.id = aa.artist_id WHERE aa.album_id = ?1 ORDER BY aa.position",
            a.id.as_str(),
            false,
        )?;
    }
    Ok(albums)
}

const ARTIST_COLS: &str = "ar.id, ar.name, ar.sort_name, ar.mbid, ar.artwork_url, ar.genres_json, ar.created_at, ar.updated_at";

fn query_artists(
    conn: &Connection,
    tail: &str,
    args: impl rusqlite::Params,
) -> Result<Vec<Artist>> {
    let sql = format!("SELECT {ARTIST_COLS} FROM artists ar {tail}");
    let mut stmt = conn.prepare_cached(&sql).db()?;
    let list = stmt
        .query_map(args, |r| {
            Ok(Artist {
                id: SereneId(r.get(0)?),
                name: r.get(1)?,
                sort_name: r.get(2)?,
                mbid: r.get(3)?,
                artwork_url: r.get(4)?,
                genres: json_list(r.get(5)?),
                bio: None,
                created_at: r.get(6)?,
                updated_at: r.get(7)?,
            })
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

/// A track by id, following merges. `None` if missing or tombstoned.
fn load_track(conn: &Connection, id: &str) -> Result<Option<Track>> {
    let Some(sid) = survivor(conn, "tracks", id)? else {
        return Ok(None);
    };
    Ok(query_tracks(conn, "WHERE t.id = ?1", [&sid])?
        .into_iter()
        .next())
}

fn load_album(conn: &Connection, id: &str) -> Result<Option<Album>> {
    let Some(sid) = survivor(conn, "albums", id)? else {
        return Ok(None);
    };
    Ok(query_albums(conn, "WHERE al.id = ?1", [&sid])?
        .into_iter()
        .next())
}

fn load_artist(conn: &Connection, id: &str) -> Result<Option<Artist>> {
    let Some(sid) = survivor(conn, "artists", id)? else {
        return Ok(None);
    };
    Ok(query_artists(conn, "WHERE ar.id = ?1", [&sid])?
        .into_iter()
        .next())
}

const PLAYLIST_COLS: &str = "p.id, p.folder_id, p.name, p.description, p.cover_url, p.position, \
    p.import_source_url, p.created_at, p.updated_at, \
    (SELECT count(*) FROM playlist_items i JOIN tracks t ON t.id = i.track_id \
       WHERE i.playlist_id = p.id AND i.deleted = 0 AND t.deleted = 0), \
    (SELECT coalesce(sum(t.duration_ms), 0) FROM playlist_items i JOIN tracks t ON t.id = i.track_id \
       WHERE i.playlist_id = p.id AND i.deleted = 0 AND t.deleted = 0)";

fn query_playlists(
    conn: &Connection,
    tail: &str,
    args: impl rusqlite::Params,
) -> Result<Vec<Playlist>> {
    let sql = format!("SELECT {PLAYLIST_COLS} FROM playlists p {tail}");
    let mut stmt = conn.prepare_cached(&sql).db()?;
    let list = stmt
        .query_map(args, |r| {
            Ok(Playlist {
                id: SereneId(r.get(0)?),
                folder_id: r.get::<_, Option<String>>(1)?.map(SereneId),
                name: r.get(2)?,
                description: r.get(3)?,
                cover_url: r.get(4)?,
                position: r.get(5)?,
                import_source_url: r.get(6)?,
                created_at: r.get(7)?,
                updated_at: r.get(8)?,
                track_count: r.get::<_, i64>(9)? as u32,
                total_duration_ms: r.get::<_, i64>(10)? as u64,
            })
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

fn load_playlist(conn: &Connection, id: &str) -> Result<Option<Playlist>> {
    Ok(
        query_playlists(conn, "WHERE p.id = ?1 AND p.deleted = 0", [id])?
            .into_iter()
            .next(),
    )
}

const FOLDER_COLS: &str = "id, parent_id, name, position, created_at, updated_at";

fn query_folders(
    conn: &Connection,
    tail: &str,
    args: impl rusqlite::Params,
) -> Result<Vec<Folder>> {
    let sql = format!("SELECT {FOLDER_COLS} FROM folders {tail}");
    let mut stmt = conn.prepare_cached(&sql).db()?;
    let list = stmt
        .query_map(args, |r| {
            Ok(Folder {
                id: SereneId(r.get(0)?),
                parent_id: r.get::<_, Option<String>>(1)?.map(SereneId),
                name: r.get(2)?,
                position: r.get(3)?,
                created_at: r.get(4)?,
                updated_at: r.get(5)?,
            })
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

fn load_folder(conn: &Connection, id: &str) -> Result<Option<Folder>> {
    Ok(query_folders(conn, "WHERE id = ?1 AND deleted = 0", [id])?
        .into_iter()
        .next())
}

// ---------------------------------------------------------------------------
// the trait
// ---------------------------------------------------------------------------

#[async_trait]
impl LibraryStore for SqliteStore {
    fn device_id(&self) -> DeviceId {
        self.device().clone()
    }

    async fn upsert_track(&self, track: &Track) -> Result<()> {
        self.upsert_track_sync(track)
    }
    async fn upsert_album(&self, album: &Album) -> Result<()> {
        self.upsert_album_sync(album)
    }
    async fn upsert_artist(&self, artist: &Artist) -> Result<()> {
        self.upsert_artist_sync(artist)
    }
    async fn track(&self, id: &SereneId) -> Result<Option<Track>> {
        self.read(|c| load_track(c, id.as_str()))
    }
    async fn tracks(&self, ids: &[SereneId]) -> Result<Vec<Track>> {
        self.read_long(|c| {
            let mut out = Vec::with_capacity(ids.len());
            for id in ids {
                if let Some(t) = load_track(c, id.as_str())? {
                    out.push(t);
                }
            }
            Ok(out)
        })
    }
    async fn album(&self, id: &SereneId) -> Result<Option<Album>> {
        self.read(|c| load_album(c, id.as_str()))
    }
    async fn artist(&self, id: &SereneId) -> Result<Option<Artist>> {
        self.read(|c| load_artist(c, id.as_str()))
    }
    async fn album_tracks(&self, album_id: &SereneId) -> Result<Vec<Track>> {
        self.album_tracks_sync(album_id)
    }
    async fn artist_albums(&self, artist_id: &SereneId) -> Result<Vec<Album>> {
        self.artist_albums_sync(artist_id)
    }
    async fn artist_tracks(&self, artist_id: &SereneId, limit: u32) -> Result<Vec<Track>> {
        self.artist_tracks_sync(artist_id, limit)
    }
    async fn find_track_by_isrc(&self, isrc: &str) -> Result<Vec<Track>> {
        self.find_track_by_isrc_sync(isrc)
    }
    async fn find_track_by_mbid(&self, mbid: &str) -> Result<Option<Track>> {
        self.find_track_by_mbid_sync(mbid)
    }
    async fn find_album_by_upc(&self, upc: &str) -> Result<Option<Album>> {
        self.find_album_by_upc_sync(upc)
    }
    async fn find_album_by_mbid(&self, mbid: &str) -> Result<Option<Album>> {
        self.find_album_by_mbid_sync(mbid)
    }
    async fn find_artist_by_mbid(&self, mbid: &str) -> Result<Option<Artist>> {
        self.find_artist_by_mbid_sync(mbid)
    }
    async fn find_artist_by_name(&self, name: &str) -> Result<Vec<Artist>> {
        self.find_artist_by_name_sync(name)
    }
    async fn merge_entities(
        &self,
        entity_type: EntityType,
        from: &SereneId,
        into: &SereneId,
    ) -> Result<()> {
        self.merge_entities_sync(entity_type, from, into)
    }

    async fn link_provider(&self, link: &ProviderLink) -> Result<()> {
        self.link_provider_sync(link)
    }
    async fn provider_links(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<ProviderLink>> {
        self.provider_links_sync(entity_type, id)
    }
    async fn find_by_provider(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<SereneId>> {
        self.find_by_provider_sync(entity_type, plugin_id, provider_ref)
    }
    async fn put_provider_data(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        data: &serde_json::Value,
    ) -> Result<()> {
        self.put_provider_data_sync(entity_type, plugin_id, provider_ref, data)
    }
    async fn provider_data(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<(serde_json::Value, UnixMs)>> {
        self.provider_data_sync(entity_type, plugin_id, provider_ref)
    }

    async fn set_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: &serde_json::Value,
    ) -> Result<()> {
        self.set_override_sync(entity_type, id, field, value)
    }
    async fn clear_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
    ) -> Result<()> {
        self.clear_override_sync(entity_type, id, field)
    }
    async fn overrides(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<MetadataOverride>> {
        self.overrides_sync(entity_type, id)
    }

    async fn like_track(&self, id: &SereneId) -> Result<()> {
        self.like_track_sync(id)
    }
    async fn unlike_track(&self, id: &SereneId) -> Result<()> {
        self.unlike_track_sync(id)
    }
    async fn is_liked(&self, id: &SereneId) -> Result<bool> {
        self.is_liked_sync(id)
    }
    async fn liked_tracks(&self, page: Page) -> Result<Vec<LikedTrack>> {
        self.liked_tracks_sync(page)
    }
    async fn liked_count(&self) -> Result<u32> {
        self.liked_count_sync()
    }
    async fn save_album(&self, id: &SereneId) -> Result<()> {
        self.save_album_sync(id)
    }
    async fn unsave_album(&self, id: &SereneId) -> Result<()> {
        self.unsave_album_sync(id)
    }
    async fn is_album_saved(&self, id: &SereneId) -> Result<bool> {
        self.is_album_saved_sync(id)
    }
    async fn follow_artist(&self, id: &SereneId) -> Result<()> {
        self.follow_artist_sync(id)
    }
    async fn unfollow_artist(&self, id: &SereneId) -> Result<()> {
        self.unfollow_artist_sync(id)
    }
    async fn is_following(&self, id: &SereneId) -> Result<bool> {
        self.is_following_sync(id)
    }
    async fn followed_artists(&self) -> Result<Vec<Artist>> {
        self.followed_artists_sync()
    }
    async fn hide(&self, entity_type: EntityType, id: &SereneId) -> Result<()> {
        self.hide_sync(entity_type, id)
    }
    async fn unhide(&self, entity_type: EntityType, id: &SereneId) -> Result<()> {
        self.unhide_sync(entity_type, id)
    }
    async fn hidden(&self) -> Result<Vec<HiddenItem>> {
        self.hidden_sync()
    }
    async fn is_track_hidden(&self, id: &SereneId) -> Result<bool> {
        self.is_track_hidden_sync(id)
    }

    async fn create_playlist(&self, name: &str, folder_id: Option<&SereneId>) -> Result<Playlist> {
        self.create_playlist_sync(name, folder_id)
    }
    async fn update_playlist(&self, id: &SereneId, patch: &PlaylistPatch) -> Result<Playlist> {
        self.update_playlist_sync(id, patch)
    }
    async fn delete_playlist(&self, id: &SereneId) -> Result<()> {
        self.delete_playlist_sync(id)
    }
    async fn playlist(&self, id: &SereneId) -> Result<Option<Playlist>> {
        self.read(|c| load_playlist(c, id.as_str()))
    }
    async fn playlists(&self) -> Result<Vec<Playlist>> {
        self.playlists_sync()
    }
    async fn playlist_items(&self, id: &SereneId) -> Result<Vec<PlaylistItem>> {
        self.playlist_items_sync(id)
    }
    async fn add_to_playlist(
        &self,
        id: &SereneId,
        track_ids: &[SereneId],
        at: InsertAt,
    ) -> Result<Vec<PlaylistItem>> {
        self.add_to_playlist_sync(id, track_ids, at)
    }
    async fn remove_playlist_items(&self, item_ids: &[SereneId]) -> Result<()> {
        self.remove_playlist_items_sync(item_ids)
    }
    async fn move_playlist_item(&self, item_id: &SereneId, at: InsertAt) -> Result<()> {
        self.move_playlist_item_sync(item_id, at)
    }
    async fn set_import_report(&self, id: &SereneId, report: &ImportReport) -> Result<()> {
        self.set_import_report_sync(id, report)
    }
    async fn create_folder(&self, name: &str, parent_id: Option<&SereneId>) -> Result<Folder> {
        self.create_folder_sync(name, parent_id)
    }
    async fn rename_folder(&self, id: &SereneId, name: &str) -> Result<()> {
        self.rename_folder_sync(id, name)
    }
    async fn move_folder(
        &self,
        id: &SereneId,
        parent_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()> {
        self.move_folder_sync(id, parent_id, at)
    }
    async fn delete_folder(&self, id: &SereneId) -> Result<()> {
        self.delete_folder_sync(id)
    }
    async fn folders(&self) -> Result<Vec<Folder>> {
        self.read(|c| query_folders(c, "WHERE deleted = 0 ORDER BY position, id", []))
    }
    async fn move_playlist(
        &self,
        id: &SereneId,
        folder_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()> {
        self.move_playlist_sync(id, folder_id, at)
    }

    async fn pin(&self, entity_type: EntityType, entity_id: &str) -> Result<()> {
        self.pin_sync(entity_type, entity_id)
    }
    async fn unpin(&self, entity_type: EntityType, entity_id: &str) -> Result<()> {
        self.unpin_sync(entity_type, entity_id)
    }
    async fn pins(&self) -> Result<Vec<Pin>> {
        self.pins_sync()
    }
    async fn library(&self, sort: LibrarySort, filter: LibraryFilter) -> Result<LibraryView> {
        self.library_sync(sort, filter)
    }

    async fn search(&self, text: &str, limit: u32) -> Result<LibrarySearchResults> {
        self.search_sync(text, limit)
    }
    async fn search_tracks(&self, text: &str, limit: u32) -> Result<Vec<Track>> {
        self.search_tracks_sync(text, limit)
    }
    async fn search_albums(&self, text: &str, limit: u32) -> Result<Vec<Album>> {
        self.search_albums_sync(text, limit)
    }
    async fn artist_covers(&self, artist_id: &SereneId) -> Result<Vec<String>> {
        self.artist_covers_sync(artist_id)
    }

    async fn set_stream_pick(
        &self,
        track_id: &SereneId,
        plugin_id: &str,
        source_ref: &str,
        label: Option<&str>,
    ) -> Result<()> {
        self.set_stream_pick_sync(track_id, plugin_id, source_ref, label)
    }
    async fn stream_pick(
        &self,
        track_id: &SereneId,
    ) -> Result<Option<(PluginId, String, Option<String>)>> {
        self.stream_pick_sync(track_id)
    }
    async fn clear_stream_pick(&self, track_id: &SereneId) -> Result<()> {
        self.clear_stream_pick_sync(track_id)
    }

    async fn record_play(&self, event: &PlayEvent) -> Result<()> {
        self.record_play_sync(event)
    }
    async fn add_pending_plays(&self, plays: &[PendingPlay]) -> Result<u32> {
        self.add_pending_plays_sync(plays)
    }
    async fn pending_songs(&self, limit: u32) -> Result<Vec<PendingSong>> {
        self.pending_songs_sync(limit)
    }
    async fn pending_plays_for(&self, title: &str, artist: &str) -> Result<Vec<PendingPlay>> {
        self.pending_plays_for_sync(title, artist)
    }
    async fn link_pending_song(
        &self,
        title: &str,
        artist: &str,
        events: &[PlayEvent],
    ) -> Result<()> {
        self.link_pending_song_sync(title, artist, events)
    }
    async fn mark_pending_unmatched(&self, title: &str, artist: &str) -> Result<()> {
        self.mark_pending_unmatched_sync(title, artist)
    }
    async fn pending_counts(&self) -> Result<PendingCounts> {
        self.pending_counts_sync()
    }
    async fn import_songs(&self, song_keys: &[String]) -> Result<Vec<ImportSong>> {
        self.import_songs_sync(song_keys)
    }
    async fn save_import_file(
        &self,
        name: &str,
        songs: &[ImportSong],
        plays: &[PlayEvent],
    ) -> Result<u32> {
        self.save_import_file_sync(name, songs, plays)
    }
    async fn waiting_import_songs(&self, limit: u32) -> Result<Vec<ImportSong>> {
        self.waiting_import_songs_sync(limit)
    }
    async fn set_import_song_status(&self, song_key: &str, status: ImportSongStatus) -> Result<()> {
        self.set_import_song_status_sync(song_key, status)
    }
    async fn import_files(&self) -> Result<Vec<ImportFileProgress>> {
        self.import_files_sync()
    }
    async fn play_events(&self, range: TimeRange, include_private: bool) -> Result<Vec<PlayEvent>> {
        self.play_events_sync(range, include_private)
    }
    async fn first_play_at(&self) -> Result<Option<UnixMs>> {
        self.first_play_at_sync()
    }
    async fn recently_played(&self, limit: u32) -> Result<Vec<RecentItem>> {
        self.recently_played_sync(limit)
    }

    async fn save_playback_state(&self, state: &QueueState) -> Result<()> {
        self.save_playback_state_sync(state)
    }
    async fn playback_state(&self) -> Result<Option<QueueState>> {
        self.playback_state_sync()
    }

    async fn setting(&self, key: &str) -> Result<Option<serde_json::Value>> {
        self.setting_sync(key)
    }
    async fn set_setting(&self, key: &str, value: &serde_json::Value) -> Result<()> {
        self.set_setting_sync(key, value)
    }
    async fn settings(&self) -> Result<BTreeMap<String, serde_json::Value>> {
        self.settings_sync()
    }
    async fn device_setting(&self, key: &str) -> Result<Option<serde_json::Value>> {
        self.device_setting_sync(key)
    }
    async fn set_device_setting(&self, key: &str, value: &serde_json::Value) -> Result<()> {
        self.set_device_setting_sync(key, value)
    }

    async fn register_device(&self, name: &str, platform: Platform) -> Result<Device> {
        self.register_device_sync(name, platform)
    }
    async fn devices(&self) -> Result<Vec<Device>> {
        self.devices_sync()
    }

    async fn save_mixes(&self, mixes: &[Mix]) -> Result<()> {
        self.save_mixes_sync(mixes)
    }
    async fn mixes(&self) -> Result<Vec<Mix>> {
        self.mixes_sync()
    }
    async fn delete_mixes(&self, ids: &[String]) -> Result<()> {
        self.delete_mixes_sync(ids)
    }
}
