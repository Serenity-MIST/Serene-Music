//! Catalog rows, finders, merges, provider links, overrides and stream picks.

use super::*;
use serde_json::json;

/// Set `updated_at`/`updated_by` on a row keyed by `id` and record an upsert.
pub(super) fn bump(ctx: &Ctx, table: &str, id: &str) -> Result<()> {
    ctx.tx
        .execute(
            &format!("UPDATE {table} SET updated_at = ?1, updated_by = ?2 WHERE id = ?3"),
            params![ctx.now, ctx.device, id],
        )
        .db()?;
    ctx.record_change(table, json!({"id": id}), OutboxOp::Upsert)
}

/// Provider links, overrides: only track/album/artist (and playlist for overrides).
fn entity_str(et: EntityType, allow_playlist: bool) -> Result<&'static str> {
    match et {
        EntityType::Track | EntityType::Album | EntityType::Artist => Ok(et.as_str()),
        EntityType::Playlist if allow_playlist => Ok(et.as_str()),
        other => Err(SereneError::InvalidInput(format!(
            "unsupported entity type {}",
            other.as_str()
        ))),
    }
}

/// Move a "flag" row (like, save, follow) from `from` to `into` when merging.
fn move_flag(
    ctx: &Ctx,
    table: &str,
    key_col: &str,
    at_col: &str,
    from: &str,
    into: &str,
) -> Result<()> {
    let at: Option<i64> = ctx
        .tx
        .query_row(
            &format!("SELECT {at_col} FROM {table} WHERE {key_col} = ?1 AND deleted = 0"),
            [from],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    let Some(at) = at else { return Ok(()) };
    let into_live: bool = ctx
        .tx
        .query_row(
            &format!("SELECT EXISTS(SELECT 1 FROM {table} WHERE {key_col} = ?1 AND deleted = 0)"),
            [into],
            |r| r.get(0),
        )
        .db()?;
    if !into_live {
        ctx.tx
            .execute(
                &format!(
                    "INSERT INTO {table} ({key_col}, {at_col}, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, 0) ON CONFLICT({key_col}) DO UPDATE SET \
                     {at_col} = excluded.{at_col}, updated_at = excluded.updated_at, \
                     updated_by = excluded.updated_by, deleted = 0"
                ),
                params![into, at, ctx.now, ctx.device],
            )
            .db()?;
        ctx.record_change(table, key_json(&[(key_col, into)]), OutboxOp::Upsert)?;
    }
    tombstone(ctx, table, &[(key_col, from)])?;
    Ok(())
}

/// What else points at a song, album or artist (`kind`) besides its likes and
/// links: hidden or blocked, a pin in the library list, and the user's own edits
/// (an edit on the kept one wins).
fn move_extras(ctx: &Ctx, kind: &str, from: &str, into: &str) -> Result<()> {
    let conn: &Connection = ctx.tx;
    let hidden: Option<i64> = conn
        .query_row(
            "SELECT hidden_at FROM hidden WHERE entity_type = ?1 AND entity_id = ?2 AND deleted = 0",
            [kind, from],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    if let Some(at) = hidden {
        conn.execute(
            "INSERT INTO hidden (entity_type, entity_id, hidden_at, updated_at, updated_by, deleted) \
             VALUES (?1, ?2, ?3, ?4, ?5, 0) ON CONFLICT(entity_type, entity_id) DO UPDATE SET \
             hidden_at = CASE WHEN deleted = 0 THEN hidden_at ELSE excluded.hidden_at END, \
             updated_at = excluded.updated_at, updated_by = excluded.updated_by, deleted = 0",
            params![kind, into, at, ctx.now, ctx.device],
        )
        .db()?;
        ctx.record_change(
            "hidden",
            key_json(&[("entity_type", kind), ("entity_id", into)]),
            OutboxOp::Upsert,
        )?;
        tombstone(ctx, "hidden", &[("entity_type", kind), ("entity_id", from)])?;
    }

    let pin: Option<String> = conn
        .query_row(
            &format!(
"SELECT position FROM pins WHERE entity_type = '{kind}' AND entity_id = ?1 AND deleted = 0"),
            [from],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    if let Some(position) = pin {
        let into_live: bool = conn
            .query_row(
                &format!(
"SELECT EXISTS(SELECT 1 FROM pins WHERE entity_type = '{kind}' AND entity_id = ?1 AND deleted = 0)"),
                [into],
                |r| r.get(0),
            )
            .db()?;
        if !into_live {
            conn.execute(
                &format!(
"INSERT INTO pins (entity_type, entity_id, position, updated_at, updated_by, deleted)                  VALUES ('{kind}', ?1, ?2, ?3, ?4, 0) ON CONFLICT(entity_type, entity_id) DO UPDATE SET                  position = excluded.position, updated_at = excluded.updated_at,                  updated_by = excluded.updated_by, deleted = 0"),
                params![into, position, ctx.now, ctx.device],
            )
            .db()?;
            ctx.record_change(
                "pins",
                key_json(&[("entity_type", kind), ("entity_id", into)]),
                OutboxOp::Upsert,
            )?;
        }
        tombstone(ctx, "pins", &[("entity_type", kind), ("entity_id", from)])?;
    }

    let edits: Vec<(String, String)> = {
        let mut stmt = conn
            .prepare(
                &format!(
"SELECT field, value_json FROM overrides                  WHERE entity_type = '{kind}' AND entity_id = ?1 AND deleted = 0 ORDER BY field"),
            )
            .db()?;
        stmt.query_map([from], |r| Ok((r.get(0)?, r.get(1)?)))
            .db()?
            .collect::<rusqlite::Result<Vec<_>>>()
            .db()?
    };
    for (field, value) in edits {
        let into_live: bool = conn
            .query_row(
                &format!(
"SELECT EXISTS(SELECT 1 FROM overrides WHERE entity_type = '{kind}'                    AND entity_id = ?1 AND field = ?2 AND deleted = 0)"),
                params![into, field],
                |r| r.get(0),
            )
            .db()?;
        if !into_live {
            conn.execute(
                &format!(
"INSERT INTO overrides (entity_type, entity_id, field, value_json, updated_at, updated_by, deleted)                  VALUES ('{kind}', ?1, ?2, ?3, ?4, ?5, 0) ON CONFLICT(entity_type, entity_id, field) DO UPDATE SET                  value_json = excluded.value_json, updated_at = excluded.updated_at,                  updated_by = excluded.updated_by, deleted = 0"),
                params![into, field, value, ctx.now, ctx.device],
            )
            .db()?;
            ctx.record_change(
                "overrides",
                key_json(&[
                    ("entity_type", kind),
                    ("entity_id", into),
                    ("field", &field),
                ]),
                OutboxOp::Upsert,
            )?;
        }
        tombstone(
            ctx,
            "overrides",
            &[
                ("entity_type", kind),
                ("entity_id", from),
                ("field", &field),
            ],
        )?;
    }
    Ok(())
}

/// A song's download and files on this device go along with it. The kept song's
/// own download wins; the other row then stays for the downloads code to clear.
fn move_files(conn: &Connection, from: &str, into: &str) -> Result<()> {
    conn.execute(
        "UPDATE downloads SET track_id = ?1 WHERE track_id = ?2 AND status = 'done' \
         AND NOT EXISTS (SELECT 1 FROM downloads WHERE track_id = ?1)",
        params![into, from],
    )
    .db()?;
    conn.execute(
        "UPDATE local_files SET track_id = ?1 WHERE track_id = ?2",
        params![into, from],
    )
    .db()?;
    Ok(())
}

/// A merged album keeps the artist credits of the other one when it has none.
fn move_album_credits(ctx: &Ctx, from: &str, into: &str) -> Result<()> {
    let conn: &Connection = ctx.tx;

    let has_credits: bool = conn
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM album_artists WHERE album_id = ?1)",
            [into],
            |r| r.get(0),
        )
        .db()?;
    if !has_credits {
        let n = conn
            .execute(
                "INSERT INTO album_artists (album_id, position, artist_id)                  SELECT ?1, position, artist_id FROM album_artists WHERE album_id = ?2",
                params![into, from],
            )
            .db()?;
        if n > 0 {
            bump(ctx, "albums", into)?;
        }
    }
    Ok(())
}

fn ids_for(conn: &Connection, sql: &str, arg: &str) -> Result<Vec<String>> {
    let mut stmt = conn.prepare_cached(sql).db()?;
    let list = stmt
        .query_map([arg], |r| r.get::<_, String>(0))
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

impl SqliteStore {
    pub(super) fn upsert_track_sync(&self, t: &Track) -> Result<()> {
        let isrc = match &t.isrc {
            Some(s) => {
                let n = s.to_uppercase().replace('-', "");
                if n.len() != 12 {
                    return Err(SereneError::InvalidInput(format!("bad ISRC {s}")));
                }
                Some(n)
            }
            None => None,
        };
        self.write(|ctx| {
            for a in &t.artists {
                if !row_exists(ctx.tx, "artists", a.artist_id.as_str())? {
                    return Err(not_found(format!("artist {}", a.artist_id)));
                }
            }
            if let Some(al) = &t.album_id {
                if !row_exists(ctx.tx, "albums", al.as_str())? {
                    return Err(not_found(format!("album {al}")));
                }
            }
            // Saved under the ones that are left after a merge, or the song
            // would be missing from their pages.
            let album = match &t.album_id {
                Some(al) => survivor(ctx.tx, "albums", al.as_str())?.or(Some(al.0.clone())),
                None => None,
            };
            let created = if t.created_at == 0 { ctx.now } else { t.created_at };
            ctx.tx
                .execute(
                    "INSERT INTO tracks (id, title, artist_display, album_id, album_display, \
                       duration_ms, isrc, mbid, track_number, disc_number, explicit, release_date, \
                       bpm, genres_json, credits_json, artwork_url, loudness_lufs, created_at, \
                       updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, \
                       ?17, ?18, ?19, ?20, 0) \
                     ON CONFLICT(id) DO UPDATE SET title = excluded.title, \
                       artist_display = excluded.artist_display, album_id = excluded.album_id, \
                       album_display = excluded.album_display, duration_ms = excluded.duration_ms, \
                       isrc = excluded.isrc, mbid = excluded.mbid, \
                       track_number = excluded.track_number, disc_number = excluded.disc_number, \
                       explicit = excluded.explicit, release_date = excluded.release_date, \
                       bpm = excluded.bpm, genres_json = excluded.genres_json, \
                       credits_json = excluded.credits_json, artwork_url = excluded.artwork_url, \
                       loudness_lufs = COALESCE(excluded.loudness_lufs, tracks.loudness_lufs), updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![
                        t.id.as_str(),
                        t.title,
                        t.artist_display,
                        album,
                        t.album_title,
                        t.duration_ms.map(|v| v as i64),
                        isrc,
                        t.mbid,
                        t.track_number.map(i64::from),
                        t.disc_number.map(i64::from),
                        t.explicit.map(i64::from),
                        t.release_date,
                        t.bpm.map(i64::from),
                        to_json(&t.genres),
                        to_json(&t.credits),
                        t.artwork_url,
                        t.loudness_lufs.map(f64::from),
                        created,
                        ctx.now,
                        ctx.device,
                    ],
                )
                .db()?;
            ctx.tx
                .execute("DELETE FROM track_artists WHERE track_id = ?1", [t.id.as_str()])
                .db()?;
            for (i, a) in t.artists.iter().enumerate() {
                let artist = survivor(ctx.tx, "artists", a.artist_id.as_str())?;
                ctx.tx
                    .execute(
                        "INSERT INTO track_artists (track_id, position, artist_id, role) \
                         VALUES (?1, ?2, ?3, ?4)",
                        params![
                            t.id.as_str(),
                            i as i64,
                            artist.as_deref().unwrap_or(a.artist_id.as_str()),
                            if a.featured { "featured" } else { "main" }
                        ],
                    )
                    .db()?;
            }
            crate::art_guard::clear_for_cover(ctx.tx, t.artwork_url.as_deref())?;
            ctx.record_change("tracks", json!({"id": t.id.as_str()}), OutboxOp::Upsert)
        })
    }

    pub(super) fn upsert_album_sync(&self, a: &Album) -> Result<()> {
        self.write(|ctx| {
            for c in &a.artists {
                if !row_exists(ctx.tx, "artists", c.artist_id.as_str())? {
                    return Err(not_found(format!("artist {}", c.artist_id)));
                }
            }
            let created = if a.created_at == 0 { ctx.now } else { a.created_at };
            ctx.tx
                .execute(
                    "INSERT INTO albums (id, title, artist_display, album_type, release_date, upc, \
                       mbid, label, artwork_url, track_count, genres_json, created_at, updated_at, \
                       updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, 0) \
                     ON CONFLICT(id) DO UPDATE SET title = excluded.title, \
                       artist_display = excluded.artist_display, album_type = excluded.album_type, \
                       release_date = excluded.release_date, upc = excluded.upc, \
                       mbid = excluded.mbid, label = excluded.label, \
                       artwork_url = excluded.artwork_url, track_count = excluded.track_count, \
                       genres_json = excluded.genres_json, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![
                        a.id.as_str(),
                        a.title,
                        a.artist_display,
                        a.album_type.map(|t| to_s(&t)),
                        a.release_date,
                        a.upc,
                        a.mbid,
                        a.label,
                        a.artwork_url,
                        a.track_count.map(i64::from),
                        to_json(&a.genres),
                        created,
                        ctx.now,
                        ctx.device,
                    ],
                )
                .db()?;
            ctx.tx
                .execute("DELETE FROM album_artists WHERE album_id = ?1", [a.id.as_str()])
                .db()?;
            for (i, c) in a.artists.iter().enumerate() {
                let artist = survivor(ctx.tx, "artists", c.artist_id.as_str())?;
                ctx.tx
                    .execute(
                        "INSERT INTO album_artists (album_id, position, artist_id) VALUES (?1, ?2, ?3)",
                        params![
                            a.id.as_str(),
                            i as i64,
                            artist.as_deref().unwrap_or(c.artist_id.as_str())
                        ],
                    )
                    .db()?;
            }
            crate::art_guard::clear_for_cover(ctx.tx, a.artwork_url.as_deref())?;
            ctx.record_change("albums", json!({"id": a.id.as_str()}), OutboxOp::Upsert)
        })
    }

    pub(super) fn upsert_artist_sync(&self, a: &Artist) -> Result<()> {
        self.write(|ctx| {
            let created = if a.created_at == 0 { ctx.now } else { a.created_at };
            ctx.tx
                .execute(
                    "INSERT INTO artists (id, name, sort_name, mbid, artwork_url, genres_json, \
                       created_at, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, 0) \
                     ON CONFLICT(id) DO UPDATE SET name = excluded.name, \
                       sort_name = excluded.sort_name, mbid = excluded.mbid, \
                       artwork_url = excluded.artwork_url, genres_json = excluded.genres_json, \
                       updated_at = excluded.updated_at, updated_by = excluded.updated_by, deleted = 0",
                    params![
                        a.id.as_str(),
                        a.name,
                        a.sort_name,
                        a.mbid,
                        a.artwork_url,
                        to_json(&a.genres),
                        created,
                        ctx.now,
                        ctx.device,
                    ],
                )
                .db()?;
            // An artist picture is never a cover or a video thumbnail.
            crate::art_guard::clear_for_artist(ctx.tx, a.id.as_str())?;
            ctx.record_change("artists", json!({"id": a.id.as_str()}), OutboxOp::Upsert)
        })
    }

    pub(super) fn album_tracks_sync(&self, album_id: &SereneId) -> Result<Vec<Track>> {
        self.read(|c| {
            let target =
                survivor(c, "albums", album_id.as_str())?.unwrap_or_else(|| album_id.0.clone());
            query_tracks(
                c,
                "WHERE t.album_id = ?1 AND t.deleted = 0 AND t.merged_into IS NULL \
                 ORDER BY (t.track_number IS NULL), coalesce(t.disc_number, 1), t.track_number, t.pk",
                [target],
            )
        })
    }

    pub(super) fn artist_albums_sync(&self, artist_id: &SereneId) -> Result<Vec<Album>> {
        self.read(|c| {
            query_albums(
                c,
                "WHERE al.deleted = 0 AND al.merged_into IS NULL \
                   AND al.id IN (SELECT album_id FROM album_artists WHERE artist_id = ?1) \
                 ORDER BY al.release_date DESC, al.title, al.id",
                [artist_id.as_str()],
            )
        })
    }

    pub(super) fn artist_covers_sync(&self, artist_id: &SereneId) -> Result<Vec<String>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT al.artwork_url FROM album_artists aa JOIN albums al ON al.id = aa.album_id \
                       WHERE aa.artist_id = ?1 AND al.deleted = 0 AND al.merged_into IS NULL \
                         AND al.artwork_url IS NOT NULL \
                     UNION SELECT t.artwork_url FROM track_artists ta JOIN tracks t ON t.id = ta.track_id \
                       WHERE ta.artist_id = ?1 AND t.deleted = 0 AND t.merged_into IS NULL \
                         AND t.artwork_url IS NOT NULL",
                )
                .db()?;
            let list = stmt
                .query_map([artist_id.as_str()], |r| r.get(0))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(list)
        })
    }

    pub(super) fn artist_tracks_sync(
        &self,
        artist_id: &SereneId,
        limit: u32,
    ) -> Result<Vec<Track>> {
        self.read(|c| {
            query_tracks(
                c,
                "WHERE t.deleted = 0 AND t.merged_into IS NULL \
                   AND t.id IN (SELECT track_id FROM track_artists WHERE artist_id = ?1) \
                 ORDER BY (SELECT count(*) FROM play_events pe WHERE pe.track_id = t.id AND pe.private = 0) \
                     + (SELECT count(*) FROM tracks m JOIN play_events pe ON pe.track_id = m.id \
                        WHERE m.merged_into = t.id AND pe.private = 0) DESC, \
                   t.title, t.id LIMIT ?2",
                params![artist_id.as_str(), i64::from(limit)],
            )
        })
    }

    pub(super) fn find_track_by_isrc_sync(&self, isrc: &str) -> Result<Vec<Track>> {
        let want: String = isrc
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .collect::<String>()
            .to_uppercase();
        self.read(|c| {
            query_tracks(
                c,
                "WHERE t.isrc = ?1 AND t.deleted = 0 AND t.merged_into IS NULL ORDER BY t.pk",
                [want],
            )
        })
    }

    pub(super) fn find_track_by_mbid_sync(&self, mbid: &str) -> Result<Option<Track>> {
        self.read(|c| {
            Ok(query_tracks(
                c,
                "WHERE t.mbid = ?1 AND t.deleted = 0 AND t.merged_into IS NULL ORDER BY t.pk LIMIT 1",
                [mbid],
            )?
            .into_iter()
            .next())
        })
    }

    pub(super) fn find_album_by_upc_sync(&self, upc: &str) -> Result<Option<Album>> {
        self.read(|c| {
            Ok(query_albums(
                c,
                "WHERE al.upc = ?1 AND al.deleted = 0 AND al.merged_into IS NULL ORDER BY al.pk LIMIT 1",
                [upc],
            )?
            .into_iter()
            .next())
        })
    }

    pub(super) fn find_album_by_mbid_sync(&self, mbid: &str) -> Result<Option<Album>> {
        self.read(|c| {
            Ok(query_albums(
                c,
                "WHERE al.mbid = ?1 AND al.deleted = 0 AND al.merged_into IS NULL ORDER BY al.pk LIMIT 1",
                [mbid],
            )?
            .into_iter()
            .next())
        })
    }

    pub(super) fn find_artist_by_mbid_sync(&self, mbid: &str) -> Result<Option<Artist>> {
        self.read(|c| {
            Ok(query_artists(
                c,
                "WHERE ar.mbid = ?1 AND ar.deleted = 0 AND ar.merged_into IS NULL ORDER BY ar.pk LIMIT 1",
                [mbid],
            )?
            .into_iter()
            .next())
        })
    }

    pub(super) fn merge_entities_sync(
        &self,
        entity_type: EntityType,
        from: &SereneId,
        into: &SereneId,
    ) -> Result<()> {
        let table = match entity_type {
            EntityType::Track => "tracks",
            EntityType::Album => "albums",
            EntityType::Artist => "artists",
            other => {
                return Err(SereneError::InvalidInput(format!(
                    "cannot merge {}",
                    other.as_str()
                )));
            }
        };
        if from == into {
            return Err(SereneError::InvalidInput(
                "cannot merge an entity into itself".into(),
            ));
        }
        self.write(|ctx| Self::merge_entities_in(ctx, entity_type, table, from, into))
    }

    /// The merge itself, inside a transaction the caller owns (so a batch of
    /// merges can commit or roll back together).
    pub(super) fn merge_entities_in(
        ctx: &Ctx,
        entity_type: EntityType,
        table: &str,
        from: &SereneId,
        into: &SereneId,
    ) -> Result<()> {
        {
            let conn: &Connection = ctx.tx;
            let from = from.as_str();
            if !live_exists(conn, table, from)? {
                return Err(not_found(format!("{table} {from}")));
            }
            // Merged before: its plays, likes and places have moved already.
            if survivor(conn, table, from)?.is_some_and(|s| s != from) {
                return Ok(());
            }
            let target = survivor(conn, table, into.as_str())?
                .ok_or_else(|| not_found(format!("{table} {into}")))?;
            if target == from {
                return Err(SereneError::InvalidInput("that merge would loop".into()));
            }
            let into = target.as_str();
            conn.execute(
                &format!(
                    "UPDATE {table} SET merged_into = ?1, updated_at = ?2, updated_by = ?3 WHERE id = ?4"
                ),
                params![into, ctx.now, ctx.device, from],
            )
            .db()?;
            ctx.record_change(table, json!({"id": from}), OutboxOp::Upsert)?;

            // Provider links follow the survivor.
            let mut stmt = conn
                .prepare(
                    "SELECT plugin_id, provider_ref FROM provider_links \
                     WHERE entity_type = ?1 AND entity_id = ?2 AND deleted = 0",
                )
                .db()?;
            let links = stmt
                .query_map(params![entity_type.as_str(), from], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            drop(stmt);
            for (plugin_id, provider_ref) in links {
                conn.execute(
                    "UPDATE provider_links SET entity_id = ?1, updated_at = ?2, updated_by = ?3 \
                     WHERE entity_type = ?4 AND plugin_id = ?5 AND provider_ref = ?6",
                    params![
                        into,
                        ctx.now,
                        ctx.device,
                        entity_type.as_str(),
                        plugin_id,
                        provider_ref
                    ],
                )
                .db()?;
                ctx.record_change(
                    "provider_links",
                    key_json(&[
                        ("entity_type", entity_type.as_str()),
                        ("plugin_id", &plugin_id),
                        ("provider_ref", &provider_ref),
                    ]),
                    OutboxOp::Upsert,
                )?;
            }

            match entity_type {
                EntityType::Track => {
                    move_flag(ctx, "likes", "track_id", "liked_at", from, into)?;
                    let items = ids_for(
                        conn,
                        "SELECT id FROM playlist_items WHERE track_id = ?1 AND deleted = 0 ORDER BY id",
                        from,
                    )?;
                    for item in items {
                        conn.execute(
                            "UPDATE playlist_items SET track_id = ?1, updated_at = ?2, updated_by = ?3 WHERE id = ?4",
                            params![into, ctx.now, ctx.device, item],
                        )
                        .db()?;
                        ctx.record_change("playlist_items", json!({"id": item}), OutboxOp::Upsert)?;
                    }
                    let pick: Option<(String, String, Option<String>)> = conn
                        .query_row(
                            "SELECT plugin_id, source_ref, label FROM stream_picks \
                             WHERE track_id = ?1 AND deleted = 0",
                            [from],
                            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                        )
                        .optional()
                        .db()?;
                    if let Some((plugin_id, source_ref, label)) = pick {
                        let into_live: bool = conn
                            .query_row(
                                "SELECT EXISTS(SELECT 1 FROM stream_picks WHERE track_id = ?1 AND deleted = 0)",
                                [into],
                                |r| r.get(0),
                            )
                            .db()?;
                        if !into_live {
                            write_stream_pick(
                                ctx,
                                into,
                                &plugin_id,
                                &source_ref,
                                label.as_deref(),
                            )?;
                        }
                        tombstone(ctx, "stream_picks", &[("track_id", from)])?;
                    }
                    move_wrong_uploads(ctx, from, into)?;
                    move_extras(ctx, "track", from, into)?;
                    move_files(conn, from, into)?;
                }
                EntityType::Album => {
                    move_flag(ctx, "saved_albums", "album_id", "saved_at", from, into)?;
                    let tracks = ids_for(
                        conn,
                        "SELECT id FROM tracks WHERE album_id = ?1 AND deleted = 0 ORDER BY id",
                        from,
                    )?;
                    for t in tracks {
                        conn.execute(
                            "UPDATE tracks SET album_id = ?1, updated_at = ?2, updated_by = ?3 WHERE id = ?4",
                            params![into, ctx.now, ctx.device, t],
                        )
                        .db()?;
                        ctx.record_change("tracks", json!({"id": t}), OutboxOp::Upsert)?;
                    }
                    move_extras(ctx, "album", from, into)?;
                    move_album_credits(ctx, from, into)?;
                }
                EntityType::Artist => {
                    move_flag(
                        ctx,
                        "followed_artists",
                        "artist_id",
                        "followed_at",
                        from,
                        into,
                    )?;
                    for (child, owner, owner_table) in [
                        ("track_artists", "track_id", "tracks"),
                        ("album_artists", "album_id", "albums"),
                    ] {
                        let owners = ids_for(
                            conn,
                            &format!(
                                "SELECT DISTINCT c.{owner} FROM {child} c JOIN {owner_table} o ON o.id = c.{owner} \
                                 WHERE c.artist_id = ?1 AND o.deleted = 0 ORDER BY c.{owner}"
                            ),
                            from,
                        )?;
                        conn.execute(
                            &format!("UPDATE {child} SET artist_id = ?1 WHERE artist_id = ?2"),
                            params![into, from],
                        )
                        .db()?;
                        // One that named both names the artist once.
                        conn.execute(
                            &format!(
                                "DELETE FROM {child} WHERE artist_id = ?1 AND EXISTS (SELECT 1 FROM {child} c \
                                 WHERE c.{owner} = {child}.{owner} AND c.artist_id = ?1 AND c.position < {child}.position)"
                            ),
                            [into],
                        )
                        .db()?;
                        for id in owners {
                            bump(ctx, owner_table, &id)?;
                        }
                    }
                    move_extras(ctx, "artist", from, into)?;
                }
                _ => {}
            }
            Ok(())
        }
    }

    pub(super) fn link_provider_sync(&self, link: &ProviderLink) -> Result<()> {
        let et = entity_str(link.entity_type, false)?;
        self.write(|ctx| {
            ctx.tx
                .prepare_cached(
                    "INSERT INTO provider_links (entity_type, plugin_id, provider_ref, entity_id, \
                       match_method, confidence, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, 0) \
                     ON CONFLICT(entity_type, plugin_id, provider_ref) DO UPDATE SET \
                       entity_id = excluded.entity_id, match_method = excluded.match_method, \
                       confidence = excluded.confidence, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                )
                .db()?
                .execute(params![
                    et,
                    link.plugin_id,
                    link.provider_ref,
                    link.entity_id.as_str(),
                    to_s(&link.match_method),
                    f64::from(link.confidence).clamp(0.0, 1.0),
                    ctx.now,
                    ctx.device,
                ])
                .db()?;
            ctx.record_change(
                "provider_links",
                key_json(&[
                    ("entity_type", et),
                    ("plugin_id", &link.plugin_id),
                    ("provider_ref", &link.provider_ref),
                ]),
                OutboxOp::Upsert,
            )
        })
    }

    pub(super) fn provider_links_sync(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<ProviderLink>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT plugin_id, provider_ref, entity_id, match_method, confidence \
                     FROM provider_links WHERE entity_type = ?1 AND entity_id = ?2 AND deleted = 0 \
                     ORDER BY plugin_id, provider_ref",
                )
                .db()?;
            let list = stmt
                .query_map(params![entity_type.as_str(), id.as_str()], |r| {
                    Ok(ProviderLink {
                        entity_type,
                        plugin_id: r.get(0)?,
                        provider_ref: r.get(1)?,
                        entity_id: SereneId(r.get(2)?),
                        match_method: from_s(&r.get::<_, String>(3)?).unwrap_or(MatchMethod::Fuzzy),
                        confidence: r.get::<_, f64>(4)? as f32,
                    })
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(list)
        })
    }

    pub(super) fn find_by_provider_sync(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<SereneId>> {
        self.read(|c| {
            c.prepare_cached(
                "SELECT entity_id FROM provider_links WHERE entity_type = ?1 AND plugin_id = ?2 \
                 AND provider_ref = ?3 AND deleted = 0",
            )
            .db()?
            .query_row(
                params![entity_type.as_str(), plugin_id, provider_ref],
                |r| r.get::<_, String>(0),
            )
            .optional()
            .db()
            .map(|o| o.map(SereneId))
        })
    }

    pub(super) fn put_provider_data_sync(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        data: &Value,
    ) -> Result<()> {
        let et = entity_str(entity_type, false)?;
        self.write(|ctx| {
            ctx.tx
                .prepare_cached(
                    "INSERT INTO provider_data (entity_type, plugin_id, provider_ref, data_json, fetched_at) \
                     VALUES (?1, ?2, ?3, ?4, ?5) \
                     ON CONFLICT(entity_type, plugin_id, provider_ref) DO UPDATE SET \
                       data_json = excluded.data_json, fetched_at = excluded.fetched_at").db()?.execute(
                    params![et, plugin_id, provider_ref, data.to_string(), ctx.now],
                )
                .db()?;
            Ok(())
        })
    }

    pub(super) fn provider_data_sync(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<(Value, UnixMs)>> {
        self.read(|c| {
            let row: Option<(String, i64)> = c
                .prepare_cached(
                    "SELECT data_json, fetched_at FROM provider_data \
                     WHERE entity_type = ?1 AND plugin_id = ?2 AND provider_ref = ?3",
                )
                .db()?
                .query_row(
                    params![entity_type.as_str(), plugin_id, provider_ref],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .db()?;
            Ok(row.map(|(json, at)| (serde_json::from_str(&json).unwrap_or(Value::Null), at)))
        })
    }

    pub(super) fn set_override_sync(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: &Value,
    ) -> Result<()> {
        if field.is_empty() {
            return Err(SereneError::InvalidInput("empty field name".into()));
        }
        let et = entity_str(entity_type, true)?;
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO overrides (entity_type, entity_id, field, value_json, updated_at, \
                       updated_by, deleted) VALUES (?1, ?2, ?3, ?4, ?5, ?6, 0) \
                     ON CONFLICT(entity_type, entity_id, field) DO UPDATE SET \
                       value_json = excluded.value_json, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![
                        et,
                        id.as_str(),
                        field,
                        value.to_string(),
                        ctx.now,
                        ctx.device
                    ],
                )
                .db()?;
            ctx.record_change(
                "overrides",
                key_json(&[
                    ("entity_type", et),
                    ("entity_id", id.as_str()),
                    ("field", field),
                ]),
                OutboxOp::Upsert,
            )
        })
    }

    pub(super) fn clear_override_sync(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
    ) -> Result<()> {
        self.write(|ctx| {
            tombstone(
                ctx,
                "overrides",
                &[
                    ("entity_type", entity_type.as_str()),
                    ("entity_id", id.as_str()),
                    ("field", field),
                ],
            )?;
            Ok(())
        })
    }

    pub(super) fn overrides_sync(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<MetadataOverride>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT field, value_json, updated_at FROM overrides \
                     WHERE entity_type = ?1 AND entity_id = ?2 AND deleted = 0 ORDER BY field",
                )
                .db()?;
            let list = stmt
                .query_map(params![entity_type.as_str(), id.as_str()], |r| {
                    Ok(MetadataOverride {
                        entity_type,
                        entity_id: id.clone(),
                        field: r.get(0)?,
                        value: serde_json::from_str(&r.get::<_, String>(1)?).unwrap_or(Value::Null),
                        updated_at: r.get(2)?,
                    })
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(list)
        })
    }

    pub(super) fn set_stream_pick_sync(
        &self,
        track_id: &SereneId,
        plugin_id: &str,
        source_ref: &str,
        label: Option<&str>,
    ) -> Result<()> {
        self.write(|ctx| {
            let id = survivor(ctx.tx, "tracks", track_id.as_str())?
                .ok_or_else(|| not_found(format!("track {track_id}")))?;
            write_stream_pick(ctx, &id, plugin_id, source_ref, label)
        })
    }

    pub(super) fn stream_pick_sync(
        &self,
        track_id: &SereneId,
    ) -> Result<Option<(PluginId, String, Option<String>)>> {
        self.read(|c| {
            let id =
                survivor(c, "tracks", track_id.as_str())?.unwrap_or_else(|| track_id.0.clone());
            c.query_row(
                "SELECT plugin_id, source_ref, label FROM stream_picks WHERE track_id = ?1 AND deleted = 0",
                [id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()
            .db()
        })
    }

    pub(super) fn clear_stream_pick_sync(&self, track_id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let id = survivor(ctx.tx, "tracks", track_id.as_str())?
                .unwrap_or_else(|| track_id.0.clone());
            tombstone(ctx, "stream_picks", &[("track_id", &id)])?;
            Ok(())
        })
    }
}

/// Uploads marked as wrong for `from` are wrong for the song it became.
fn move_wrong_uploads(ctx: &Ctx, from: &str, into: &str) -> Result<()> {
    let read = |id: &str| -> Result<Vec<(String, String)>> {
        let v: Option<String> = ctx
            .tx
            .query_row(
                "SELECT value_json FROM settings WHERE key = ?1 AND deleted = 0",
                [format!("{WRONG_UPLOADS_PREFIX}{id}")],
                |r| r.get(0),
            )
            .optional()
            .db()?;
        Ok(v.and_then(|v| serde_json::from_str(&v).ok())
            .unwrap_or_default())
    };
    let moved = read(from)?;
    if moved.is_empty() {
        return Ok(());
    }
    let mut list = read(into)?;
    for m in moved {
        if !list.contains(&m) {
            list.push(m);
        }
    }
    let key = format!("{WRONG_UPLOADS_PREFIX}{into}");
    ctx.tx
        .execute(
            "INSERT INTO settings (key, value_json, updated_at, updated_by, deleted) \
             VALUES (?1, ?2, ?3, ?4, 0) ON CONFLICT(key) DO UPDATE SET \
               value_json = excluded.value_json, updated_at = excluded.updated_at, \
               updated_by = excluded.updated_by, deleted = 0",
            params![key, json!(list).to_string(), ctx.now, ctx.device],
        )
        .db()?;
    ctx.record_change("settings", json!({"key": key}), OutboxOp::Upsert)?;
    tombstone(
        ctx,
        "settings",
        &[("key", &format!("{WRONG_UPLOADS_PREFIX}{from}"))],
    )?;
    Ok(())
}

fn write_stream_pick(
    ctx: &Ctx,
    track_id: &str,
    plugin_id: &str,
    source_ref: &str,
    label: Option<&str>,
) -> Result<()> {
    ctx.tx
        .execute(
            "INSERT INTO stream_picks (track_id, plugin_id, source_ref, label, updated_at, updated_by, deleted) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, 0) \
             ON CONFLICT(track_id) DO UPDATE SET plugin_id = excluded.plugin_id, \
               source_ref = excluded.source_ref, label = excluded.label, \
               updated_at = excluded.updated_at, updated_by = excluded.updated_by, deleted = 0",
            params![track_id, plugin_id, source_ref, label, ctx.now, ctx.device],
        )
        .db()?;
    ctx.record_change(
        "stream_picks",
        json!({"track_id": track_id}),
        OutboxOp::Upsert,
    )
}
