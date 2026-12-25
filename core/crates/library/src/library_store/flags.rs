//! Likes, saved albums, followed artists, hidden items, pins and the library list.

use super::*;
use serde_json::json;
use std::collections::HashSet;

/// Switch a flag row on (insert, or revive a tombstone). No-op if already on.
fn flag_on(ctx: &Ctx, table: &str, key_col: &str, at_col: &str, id: &str) -> Result<()> {
    let live: bool = ctx
        .tx
        .query_row(
            &format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE {key_col} = ?1 AND deleted = 0)"),
            [id],
            |r| r.get(0),
        )
        .db()?;
    if live {
        return Ok(());
    }
    ctx.tx
        .execute(
            &format!(
                "INSERT INTO {table} ({key_col}, {at_col}, updated_at, updated_by, deleted) \
                 VALUES (?1, ?2, ?2, ?3, 0) ON CONFLICT({key_col}) DO UPDATE SET \
                 {at_col} = excluded.{at_col}, updated_at = excluded.updated_at, \
                 updated_by = excluded.updated_by, deleted = 0"
            ),
            params![id, ctx.now, ctx.device],
        )
        .db()?;
    ctx.record_change(table, key_json(&[(key_col, id)]), OutboxOp::Upsert)
}

fn flag_is_on(conn: &Connection, table: &str, key_col: &str, id: &str) -> Result<bool> {
    conn.query_row(
        &format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE {key_col} = ?1 AND deleted = 0)"),
        [id],
        |r| r.get(0),
    )
    .db()
}

/// The id to use for a flag: the surviving id if the entity was merged.
fn resolved(conn: &Connection, table: &str, id: &SereneId) -> Result<String> {
    Ok(survivor(conn, table, id.as_str())?.unwrap_or_else(|| id.0.clone()))
}

fn pin_key(entity_type: EntityType, entity_id: &str) -> (&'static str, String) {
    let eid = if entity_type == EntityType::Liked {
        String::new()
    } else {
        entity_id.to_string()
    };
    (entity_type.as_str(), eid)
}

fn last_play_in_context(
    conn: &Connection,
    ct: ContextType,
    id: Option<&str>,
) -> Result<Option<UnixMs>> {
    // Two queries, so that both use the index.
    let max = "SELECT max(started_at) FROM play_events WHERE private = 0 AND context_type = ?1";
    match id {
        Some(id) => conn
            .prepare_cached(&format!("{max} AND context_id = ?2"))
            .db()?
            .query_row(params![to_s(&ct), id], |r| r.get(0)),
        None => conn.query_row(max, [to_s(&ct)], |r| r.get(0)),
    }
    .db()
}

fn strings(conn: &Connection, sql: &str, arg: &str) -> Result<Vec<String>> {
    let mut stmt = conn.prepare_cached(sql).db()?;
    let list = stmt
        .query_map([arg], |r| r.get::<_, String>(0))
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

struct Entry {
    entry: LibraryEntry,
    kind: EntityType,
    id: String,
    recent: UnixMs,
    creator: String,
}

fn entry_name(e: &LibraryEntry) -> String {
    match e {
        LibraryEntry::Liked { .. } => "Liked Songs".into(),
        LibraryEntry::Playlist { playlist } => playlist.name.clone(),
        LibraryEntry::Folder { folder, .. } => folder.name.clone(),
        LibraryEntry::Album { album, .. } => album.title.clone(),
        LibraryEntry::Artist { artist, .. } => artist.name.clone(),
    }
}

fn build_library(
    conn: &Connection,
    sort: LibrarySort,
    filter: LibraryFilter,
) -> Result<LibraryView> {
    let downloaded: HashSet<String> = if filter == LibraryFilter::Downloaded {
        let mut stmt = conn
            .prepare("SELECT track_id FROM downloads WHERE status = 'done'")
            .db()?;
        stmt.query_map([], |r| r.get::<_, String>(0))
            .db()?
            .collect::<rusqlite::Result<HashSet<_>>>()
            .db()?
    } else {
        HashSet::new()
    };
    let all_downloaded =
        |ids: &[String]| !ids.is_empty() && ids.iter().all(|t| downloaded.contains(t));

    let mut entries: Vec<Entry> = Vec::new();

    // Liked Songs
    let (liked_count, liked_recent): (i64, Option<i64>) = conn
        .query_row(
            "SELECT count(*), max(liked_at) FROM likes WHERE deleted = 0",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .db()?;
    let liked_ok = match filter {
        LibraryFilter::All | LibraryFilter::Playlists => true,
        LibraryFilter::Downloaded => {
            let mut stmt = conn
                .prepare("SELECT track_id FROM likes WHERE deleted = 0")
                .db()?;
            let ids = stmt
                .query_map([], |r| r.get::<_, String>(0))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            all_downloaded(&ids)
        }
        _ => false,
    };
    if liked_ok {
        let recent = liked_recent
            .unwrap_or(0)
            .max(last_play_in_context(conn, ContextType::Liked, None)?.unwrap_or(0));
        entries.push(Entry {
            entry: LibraryEntry::Liked {
                count: liked_count as u32,
            },
            kind: EntityType::Liked,
            id: String::new(),
            recent,
            creator: "You".into(),
        });
    }

    // Playlists and folders
    let playlists = query_playlists(conn, "WHERE p.deleted = 0 ORDER BY p.id", [])?;
    let playlist_recent = |p: &Playlist| -> Result<UnixMs> {
        Ok(p.updated_at.max(
            last_play_in_context(conn, ContextType::Playlist, Some(p.id.as_str()))?.unwrap_or(0),
        ))
    };
    for p in &playlists {
        let ok = match filter {
            LibraryFilter::All | LibraryFilter::Playlists => p.folder_id.is_none(),
            LibraryFilter::Downloaded => all_downloaded(&strings(
                conn,
                "SELECT track_id FROM playlist_items WHERE playlist_id = ?1 AND deleted = 0",
                p.id.as_str(),
            )?),
            _ => false,
        };
        if ok {
            entries.push(Entry {
                entry: LibraryEntry::Playlist {
                    playlist: p.clone(),
                },
                kind: EntityType::Playlist,
                id: p.id.0.clone(),
                recent: playlist_recent(p)?,
                creator: "You".into(),
            });
        }
    }
    if matches!(filter, LibraryFilter::All | LibraryFilter::Playlists) {
        let folders = query_folders(
            conn,
            "WHERE deleted = 0 AND parent_id IS NULL ORDER BY position, id",
            [],
        )?;
        for f in folders {
            let inside: Vec<&Playlist> = playlists
                .iter()
                .filter(|p| p.folder_id.as_ref() == Some(&f.id))
                .collect();
            let mut recent = f.updated_at;
            for p in &inside {
                recent = recent.max(playlist_recent(p)?);
            }
            entries.push(Entry {
                id: f.id.0.clone(),
                entry: LibraryEntry::Folder {
                    playlist_count: inside.len() as u32,
                    folder: f,
                },
                kind: EntityType::Folder,
                recent,
                creator: "You".into(),
            });
        }
    }

    // Saved albums
    {
        let mut stmt = conn
            .prepare(
                "SELECT album_id, saved_at FROM saved_albums WHERE deleted = 0 ORDER BY album_id",
            )
            .db()?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))
            .db()?
            .collect::<rusqlite::Result<Vec<_>>>()
            .db()?;
        drop(stmt);
        for (album_id, saved_at) in rows {
            let Some(album) = load_album(conn, &album_id)? else {
                continue;
            };
            let ok = match filter {
                LibraryFilter::All | LibraryFilter::Albums => true,
                LibraryFilter::Downloaded => all_downloaded(&strings(
                    conn,
                    "SELECT id FROM tracks WHERE album_id = ?1 AND deleted = 0 AND merged_into IS NULL",
                    album.id.as_str(),
                )?),
                _ => false,
            };
            if ok {
                let recent = saved_at.max(
                    last_play_in_context(conn, ContextType::Album, Some(album.id.as_str()))?
                        .unwrap_or(0),
                );
                entries.push(Entry {
                    id: album.id.0.clone(),
                    creator: album.artist_display.clone(),
                    entry: LibraryEntry::Album { album, saved_at },
                    kind: EntityType::Album,
                    recent,
                });
            }
        }
    }

    // Followed artists
    if matches!(filter, LibraryFilter::All | LibraryFilter::Artists) {
        let mut stmt = conn
            .prepare(
                "SELECT artist_id, followed_at FROM followed_artists WHERE deleted = 0 ORDER BY artist_id",
            )
            .db()?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)))
            .db()?
            .collect::<rusqlite::Result<Vec<_>>>()
            .db()?;
        drop(stmt);
        for (artist_id, followed_at) in rows {
            let Some(artist) = load_artist(conn, &artist_id)? else {
                continue;
            };
            let recent = followed_at.max(
                last_play_in_context(conn, ContextType::Artist, Some(artist.id.as_str()))?
                    .unwrap_or(0),
            );
            entries.push(Entry {
                id: artist.id.0.clone(),
                creator: artist.name.clone(),
                entry: LibraryEntry::Artist {
                    artist,
                    followed_at,
                },
                kind: EntityType::Artist,
                recent,
            });
        }
    }

    match sort {
        LibrarySort::Recent => entries.sort_by_key(|e| std::cmp::Reverse(e.recent)),
        LibrarySort::Alphabetical => entries.sort_by_key(|e| normalise(&entry_name(&e.entry))),
        LibrarySort::Creator => {
            entries.sort_by_key(|e| (normalise(&e.creator), normalise(&entry_name(&e.entry))))
        }
    }

    // Pins first.
    let pins = read_pins(conn)?;
    let mut view = LibraryView::default();
    let mut pinned_keys = HashSet::new();
    for p in &pins {
        let eid = if p.entity_type == EntityType::Liked {
            String::new()
        } else {
            p.entity_id.clone()
        };
        pinned_keys.insert((p.entity_type, eid.clone()));
        let found = entries
            .iter()
            .find(|e| e.kind == p.entity_type && e.id == eid)
            .map(|e| e.entry.clone());
        let entry = match found {
            Some(e) => Some(e),
            // Pinned playlists inside folders still show when the filter allows playlists.
            None if p.entity_type == EntityType::Playlist
                && matches!(filter, LibraryFilter::All | LibraryFilter::Playlists) =>
            {
                load_playlist(conn, &eid)?.map(|playlist| LibraryEntry::Playlist { playlist })
            }
            None => None,
        };
        if let Some(e) = entry {
            view.pinned.push(e);
        }
    }
    view.items = entries
        .into_iter()
        .filter(|e| !pinned_keys.contains(&(e.kind, e.id.clone())))
        .map(|e| e.entry)
        .collect();
    Ok(view)
}

fn read_pins(conn: &Connection) -> Result<Vec<Pin>> {
    let mut stmt = conn
        .prepare_cached(
            "SELECT entity_type, entity_id, position FROM pins WHERE deleted = 0 ORDER BY position, entity_type, entity_id",
        )
        .db()?;
    let list = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
            ))
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list
        .into_iter()
        .filter_map(|(t, id, position)| {
            from_s::<EntityType>(&t).map(|entity_type| Pin {
                entity_type,
                entity_id: id,
                position,
            })
        })
        .collect())
}

impl SqliteStore {
    pub(super) fn like_track_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let sid = survivor(ctx.tx, "tracks", id.as_str())?
                .ok_or_else(|| not_found(format!("track {id}")))?;
            flag_on(ctx, "likes", "track_id", "liked_at", &sid)
        })
    }

    pub(super) fn unlike_track_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let sid = resolved(ctx.tx, "tracks", id)?;
            tombstone(ctx, "likes", &[("track_id", &sid)])?;
            Ok(())
        })
    }

    pub(super) fn is_liked_sync(&self, id: &SereneId) -> Result<bool> {
        self.read(|c| flag_is_on(c, "likes", "track_id", &resolved(c, "tracks", id)?))
    }

    pub(super) fn liked_tracks_sync(&self, page: Page) -> Result<Vec<LikedTrack>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT l.track_id, l.liked_at FROM likes l JOIN tracks t ON t.id = l.track_id \
                     WHERE l.deleted = 0 AND t.deleted = 0 \
                     ORDER BY l.liked_at DESC, l.track_id LIMIT ?1 OFFSET ?2",
                )
                .db()?;
            let rows = stmt
                .query_map(
                    params![i64::from(page.limit), i64::from(page.offset)],
                    |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?)),
                )
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            drop(stmt);
            let mut out = Vec::with_capacity(rows.len());
            for (id, liked_at) in rows {
                if let Some(track) = load_track(c, &id)? {
                    out.push(LikedTrack { track, liked_at });
                }
            }
            Ok(out)
        })
    }

    pub(super) fn liked_count_sync(&self) -> Result<u32> {
        self.read(|c| {
            c.query_row("SELECT count(*) FROM likes WHERE deleted = 0", [], |r| {
                r.get::<_, i64>(0)
            })
            .db()
            .map(|n| n as u32)
        })
    }

    pub(super) fn save_album_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let sid = survivor(ctx.tx, "albums", id.as_str())?
                .ok_or_else(|| not_found(format!("album {id}")))?;
            flag_on(ctx, "saved_albums", "album_id", "saved_at", &sid)
        })
    }

    pub(super) fn unsave_album_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let sid = resolved(ctx.tx, "albums", id)?;
            tombstone(ctx, "saved_albums", &[("album_id", &sid)])?;
            Ok(())
        })
    }

    pub(super) fn is_album_saved_sync(&self, id: &SereneId) -> Result<bool> {
        self.read(|c| flag_is_on(c, "saved_albums", "album_id", &resolved(c, "albums", id)?))
    }

    pub(super) fn follow_artist_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let sid = survivor(ctx.tx, "artists", id.as_str())?
                .ok_or_else(|| not_found(format!("artist {id}")))?;
            flag_on(ctx, "followed_artists", "artist_id", "followed_at", &sid)
        })
    }

    pub(super) fn unfollow_artist_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let sid = resolved(ctx.tx, "artists", id)?;
            tombstone(ctx, "followed_artists", &[("artist_id", &sid)])?;
            Ok(())
        })
    }

    pub(super) fn is_following_sync(&self, id: &SereneId) -> Result<bool> {
        self.read(|c| {
            flag_is_on(
                c,
                "followed_artists",
                "artist_id",
                &resolved(c, "artists", id)?,
            )
        })
    }

    pub(super) fn followed_artists_sync(&self) -> Result<Vec<Artist>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT artist_id FROM followed_artists WHERE deleted = 0 \
                     ORDER BY followed_at DESC, artist_id",
                )
                .db()?;
            let ids = stmt
                .query_map([], |r| r.get::<_, String>(0))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            drop(stmt);
            let mut out = Vec::new();
            for id in ids {
                if let Some(a) = load_artist(c, &id)? {
                    out.push(a);
                }
            }
            Ok(out)
        })
    }

    pub(super) fn hide_sync(&self, entity_type: EntityType, id: &SereneId) -> Result<()> {
        let table = match entity_type {
            EntityType::Track => "tracks",
            EntityType::Artist => "artists",
            other => {
                return Err(SereneError::InvalidInput(format!(
                    "cannot hide {}",
                    other.as_str()
                )));
            }
        };
        self.write(|ctx| {
            let sid = survivor(ctx.tx, table, id.as_str())?
                .ok_or_else(|| not_found(format!("{} {id}", entity_type.as_str())))?;
            let live: bool = ctx
                .tx
                .query_row(
                    "SELECT EXISTS(SELECT 1 FROM hidden WHERE entity_type = ?1 AND entity_id = ?2 AND deleted = 0)",
                    params![entity_type.as_str(), sid],
                    |r| r.get(0),
                )
                .db()?;
            if live {
                return Ok(());
            }
            ctx.tx
                .execute(
                    "INSERT INTO hidden (entity_type, entity_id, hidden_at, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?3, ?4, 0) ON CONFLICT(entity_type, entity_id) DO UPDATE SET \
                       hidden_at = excluded.hidden_at, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![entity_type.as_str(), sid, ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change(
                "hidden",
                key_json(&[("entity_type", entity_type.as_str()), ("entity_id", &sid)]),
                OutboxOp::Upsert,
            )
        })
    }

    pub(super) fn unhide_sync(&self, entity_type: EntityType, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let table = if entity_type == EntityType::Artist {
                "artists"
            } else {
                "tracks"
            };
            let sid = resolved(ctx.tx, table, id)?;
            tombstone(
                ctx,
                "hidden",
                &[("entity_type", entity_type.as_str()), ("entity_id", &sid)],
            )?;
            if sid != id.0 {
                tombstone(
                    ctx,
                    "hidden",
                    &[
                        ("entity_type", entity_type.as_str()),
                        ("entity_id", id.as_str()),
                    ],
                )?;
            }
            Ok(())
        })
    }

    pub(super) fn hidden_sync(&self) -> Result<Vec<HiddenItem>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT entity_type, entity_id, hidden_at FROM hidden WHERE deleted = 0 \
                     ORDER BY hidden_at DESC, entity_id",
                )
                .db()?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, i64>(2)?,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            drop(stmt);
            let mut out = Vec::with_capacity(rows.len());
            for (kind, id, hidden_at) in rows {
                let entity_type = if kind == "artist" {
                    EntityType::Artist
                } else {
                    EntityType::Track
                };
                let display = match entity_type {
                    EntityType::Artist => load_artist(c, &id)?.map(|a| a.name),
                    _ => load_track(c, &id)?
                        .map(|t| format!("{} \u{b7} {}", t.title, t.artist_display)),
                }
                .unwrap_or_else(|| id.clone());
                out.push(HiddenItem {
                    entity_type,
                    entity_id: SereneId(id),
                    display,
                    hidden_at,
                });
            }
            Ok(out)
        })
    }

    pub(super) fn is_track_hidden_sync(&self, id: &SereneId) -> Result<bool> {
        self.read(|c| {
            let sid = resolved(c, "tracks", id)?;
            c.query_row(
                "SELECT EXISTS(SELECT 1 FROM hidden WHERE entity_type = 'track' \
                                AND entity_id IN (?1, ?2) AND deleted = 0) \
                    OR EXISTS(SELECT 1 FROM track_artists ta \
                              JOIN hidden h ON h.entity_type = 'artist' AND h.entity_id = ta.artist_id \
                                           AND h.deleted = 0 \
                              WHERE ta.track_id = ?2)",
                params![id.as_str(), sid],
                |r| r.get(0),
            )
            .db()
        })
    }

    pub(super) fn pin_sync(&self, entity_type: EntityType, entity_id: &str) -> Result<()> {
        let (kind, eid) = pin_key(entity_type, entity_id);
        let table = match entity_type {
            EntityType::Liked => None,
            EntityType::Playlist => Some("playlists"),
            EntityType::Album => Some("albums"),
            EntityType::Artist => Some("artists"),
            EntityType::Folder => Some("folders"),
            EntityType::Track => {
                return Err(SereneError::InvalidInput("songs cannot be pinned".into()));
            }
        };
        self.write(|ctx| {
            if let Some(table) = table {
                let ok = if table == "playlists" || table == "folders" {
                    live_exists(ctx.tx, table, &eid)?
                } else {
                    survivor(ctx.tx, table, &eid)?.is_some()
                };
                if !ok {
                    return Err(not_found(format!("{kind} {eid}")));
                }
            }
            let live: bool = ctx
                .tx
                .query_row(
                    "SELECT EXISTS(SELECT 1 FROM pins WHERE entity_type = ?1 AND entity_id = ?2 AND deleted = 0)",
                    params![kind, eid],
                    |r| r.get(0),
                )
                .db()?;
            if live {
                return Ok(());
            }
            let last: Option<String> = ctx
                .tx
                .query_row(
                    "SELECT max(position) FROM pins WHERE deleted = 0",
                    [],
                    |r| r.get(0),
                )
                .db()?;
            let position = super::playlists::next_key(last.as_deref());
            ctx.tx
                .execute(
                    "INSERT INTO pins (entity_type, entity_id, position, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, 0) ON CONFLICT(entity_type, entity_id) DO UPDATE SET \
                       position = excluded.position, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![kind, eid, position, ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change(
                "pins",
                json!({"entity_type": kind, "entity_id": eid}),
                OutboxOp::Upsert,
            )
        })
    }

    pub(super) fn unpin_sync(&self, entity_type: EntityType, entity_id: &str) -> Result<()> {
        let (kind, eid) = pin_key(entity_type, entity_id);
        self.write(|ctx| {
            tombstone(ctx, "pins", &[("entity_type", kind), ("entity_id", &eid)])?;
            Ok(())
        })
    }

    pub(super) fn pins_sync(&self) -> Result<Vec<Pin>> {
        self.read(read_pins)
    }

    pub(super) fn library_sync(
        &self,
        sort: LibrarySort,
        filter: LibraryFilter,
    ) -> Result<LibraryView> {
        self.read(|c| build_library(c, sort, filter))
    }
}
