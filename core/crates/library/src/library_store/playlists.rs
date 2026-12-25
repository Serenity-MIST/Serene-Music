//! Playlists, playlist items and folders. Ordered lists use fractional
//! position keys, so a move rewrites exactly one row.

use super::catalog::bump;
use super::*;
use serde_json::json;

/// (id, position) of the siblings, sorted by position.
type Siblings = Vec<(String, String)>;

/// The two keys a new item goes between, for an [`InsertAt`] in `sorted`.
fn insert_bounds(
    sorted: &[(String, String)],
    at: &InsertAt,
) -> Result<(Option<String>, Option<String>)> {
    let find = |id: &SereneId| {
        sorted
            .iter()
            .position(|(i, _)| i == id.as_str())
            .ok_or_else(|| not_found(format!("item {id}")))
    };
    Ok(match at {
        InsertAt::Start => (None, sorted.first().map(|x| x.1.clone())),
        InsertAt::End => (sorted.last().map(|x| x.1.clone()), None),
        InsertAt::After(id) => {
            let p = find(id)?;
            (
                Some(sorted[p].1.clone()),
                sorted.get(p + 1).map(|x| x.1.clone()),
            )
        }
        InsertAt::Before(id) => {
            let p = find(id)?;
            (
                if p == 0 {
                    None
                } else {
                    Some(sorted[p - 1].1.clone())
                },
                Some(sorted[p].1.clone()),
            )
        }
    })
}

fn sibling_query(
    conn: &Connection,
    sql: &str,
    parent: Option<&str>,
    exclude: &str,
) -> Result<Siblings> {
    let mut stmt = conn.prepare_cached(sql).db()?;
    let list = stmt
        .query_map(params![parent, exclude], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    Ok(list)
}

fn playlist_siblings(conn: &Connection, folder: Option<&str>, exclude: &str) -> Result<Siblings> {
    sibling_query(
        conn,
        "SELECT id, position FROM playlists WHERE deleted = 0 AND folder_id IS ?1 AND id <> ?2 \
         ORDER BY position, id",
        folder,
        exclude,
    )
}

fn folder_siblings(conn: &Connection, parent: Option<&str>, exclude: &str) -> Result<Siblings> {
    sibling_query(
        conn,
        "SELECT id, position FROM folders WHERE deleted = 0 AND parent_id IS ?1 AND id <> ?2 \
         ORDER BY position, id",
        parent,
        exclude,
    )
}

fn item_siblings(conn: &Connection, playlist: &str, exclude: &str) -> Result<Siblings> {
    sibling_query(
        conn,
        "SELECT id, position FROM playlist_items WHERE deleted = 0 AND playlist_id = ?1 AND id <> ?2 \
         ORDER BY position, id",
        Some(playlist),
        exclude,
    )
}

fn append_key(siblings: &Siblings) -> String {
    next_key(siblings.last().map(|x| x.1.as_str()))
}

pub(super) fn next_key(last: Option<&str>) -> String {
    keys_between(last, None, 1).remove(0)
}

/// `n` keys for new places at `at` among `sorted`. Rows that share a place
/// (two devices added at the same time) first get places of their own, in the
/// order they are shown, or nothing could go between them.
fn places_at(
    ctx: &Ctx,
    table: &str,
    sorted: &mut Siblings,
    at: &InsertAt,
    n: usize,
) -> Result<Vec<String>> {
    let (mut lo, mut hi) = insert_bounds(sorted, at)?;
    if let (Some(l), true) = (lo.clone(), lo.is_some() && lo == hi) {
        let first = sorted.partition_point(|x| x.1 < l);
        let end = sorted.partition_point(|x| x.1 <= l);
        let next = sorted.get(end).map(|x| x.1.clone());
        let fresh = keys_between(Some(&l), next.as_deref(), end - first - 1);
        for (row, position) in sorted[first + 1..end].iter_mut().zip(fresh) {
            ctx.tx
                .execute(
                    &format!(
                        "UPDATE {table} SET position = ?1, updated_at = ?2, updated_by = ?3 \
                         WHERE id = ?4"
                    ),
                    params![position, ctx.now, ctx.device, row.0],
                )
                .db()?;
            ctx.record_change(table, json!({"id": row.0}), OutboxOp::Upsert)?;
            row.1 = position;
        }
        (lo, hi) = insert_bounds(sorted, at)?;
    }
    Ok(keys_between(lo.as_deref(), hi.as_deref(), n))
}

fn clean_name(name: &str, what: &str) -> Result<String> {
    let n = name.trim();
    if n.is_empty() {
        return Err(SereneError::InvalidInput(format!("{what} name is empty")));
    }
    Ok(n.to_string())
}

fn item_from_row(conn: &Connection, playlist_id: &str, r: &Row) -> Result<Option<PlaylistItem>> {
    let track_id: String = r.get(1).db()?;
    Ok(load_track(conn, &track_id)?.map(|track| PlaylistItem {
        id: SereneId(r.get(0).unwrap_or_default()),
        playlist_id: SereneId(playlist_id.to_string()),
        track,
        position: r.get(2).unwrap_or_default(),
        added_at: r.get(3).unwrap_or_default(),
    }))
}

impl SqliteStore {
    pub(super) fn create_playlist_sync(
        &self,
        name: &str,
        folder_id: Option<&SereneId>,
    ) -> Result<Playlist> {
        let name = clean_name(name, "playlist")?;
        self.write(|ctx| {
            let folder = folder_id.map(|f| f.as_str());
            if let Some(f) = folder {
                if !live_exists(ctx.tx, "folders", f)? {
                    return Err(not_found(format!("folder {f}")));
                }
            }
            let position = append_key(&playlist_siblings(ctx.tx, folder, "")?);
            let id = SereneId::new();
            ctx.tx
                .execute(
                    "INSERT INTO playlists (id, folder_id, name, position, created_at, updated_at, \
                       updated_by, deleted) VALUES (?1, ?2, ?3, ?4, ?5, ?5, ?6, 0)",
                    params![id.as_str(), folder, name, position, ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change("playlists", json!({"id": id.as_str()}), OutboxOp::Upsert)?;
            load_playlist(ctx.tx, id.as_str())?.ok_or_else(|| not_found("new playlist"))
        })
    }

    pub(super) fn update_playlist_sync(
        &self,
        id: &SereneId,
        patch: &PlaylistPatch,
    ) -> Result<Playlist> {
        self.write(|ctx| {
            let cur = load_playlist(ctx.tx, id.as_str())?
                .ok_or_else(|| not_found(format!("playlist {id}")))?;
            let name = match &patch.name {
                Some(n) => clean_name(n, "playlist")?,
                None => cur.name.clone(),
            };
            let description = match &patch.description {
                Some(d) => d.clone(),
                None => cur.description.clone(),
            };
            let cover = match &patch.cover_url {
                Some(c) => c.clone(),
                None => cur.cover_url.clone(),
            };
            let (folder, position) = match &patch.folder_id {
                Some(f) => {
                    if let Some(fid) = f {
                        if !live_exists(ctx.tx, "folders", fid.as_str())? {
                            return Err(not_found(format!("folder {fid}")));
                        }
                    }
                    let sib = playlist_siblings(ctx.tx, f.as_ref().map(|x| x.as_str()), id.as_str())?;
                    (f.clone(), append_key(&sib))
                }
                None => (cur.folder_id.clone(), cur.position.clone()),
            };
            ctx.tx
                .execute(
                    "UPDATE playlists SET name = ?1, description = ?2, cover_url = ?3, folder_id = ?4, \
                       position = ?5, updated_at = ?6, updated_by = ?7 WHERE id = ?8",
                    params![
                        name,
                        description,
                        cover,
                        folder.as_ref().map(|f| f.as_str()),
                        position,
                        ctx.now,
                        ctx.device,
                        id.as_str()
                    ],
                )
                .db()?;
            ctx.record_change("playlists", json!({"id": id.as_str()}), OutboxOp::Upsert)?;
            load_playlist(ctx.tx, id.as_str())?.ok_or_else(|| not_found(format!("playlist {id}")))
        })
    }

    pub(super) fn delete_playlist_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            if !tombstone(ctx, "playlists", &[("id", id.as_str())])? {
                return Err(not_found(format!("playlist {id}")));
            }
            let mut stmt = ctx
                .tx
                .prepare(
                    "SELECT id FROM playlist_items WHERE playlist_id = ?1 AND deleted = 0 ORDER BY position, id",
                )
                .db()?;
            let items = stmt
                .query_map([id.as_str()], |r| r.get::<_, String>(0))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            drop(stmt);
            for item in items {
                tombstone(ctx, "playlist_items", &[("id", &item)])?;
            }
            tombstone(
                ctx,
                "pins",
                &[("entity_type", "playlist"), ("entity_id", id.as_str())],
            )?;
            Ok(())
        })
    }

    pub(super) fn playlists_sync(&self) -> Result<Vec<Playlist>> {
        self.read_only(|c| {
            query_playlists(
                c,
                "LEFT JOIN folders f ON f.id = p.folder_id WHERE p.deleted = 0 \
                 ORDER BY p.folder_id IS NOT NULL, f.position, p.position, p.id",
                [],
            )
        })
    }

    pub(super) fn playlist_items_sync(&self, id: &SereneId) -> Result<Vec<PlaylistItem>> {
        self.read(|c| {
            if !live_exists(c, "playlists", id.as_str())? {
                return Err(not_found(format!("playlist {id}")));
            }
            let mut stmt = c
                .prepare_cached(
                    "SELECT id, track_id, position, added_at FROM playlist_items \
                     WHERE playlist_id = ?1 AND deleted = 0 ORDER BY position, id",
                )
                .db()?;
            let mut rows = stmt.query([id.as_str()]).db()?;
            let mut out = Vec::new();
            while let Some(r) = rows.next().db()? {
                if let Some(item) = item_from_row(c, id.as_str(), r)? {
                    out.push(item);
                }
            }
            Ok(out)
        })
    }

    pub(super) fn add_to_playlist_sync(
        &self,
        id: &SereneId,
        track_ids: &[SereneId],
        at: InsertAt,
    ) -> Result<Vec<PlaylistItem>> {
        self.write(|ctx| {
            if !live_exists(ctx.tx, "playlists", id.as_str())? {
                return Err(not_found(format!("playlist {id}")));
            }
            let mut tracks = Vec::with_capacity(track_ids.len());
            let mut missing = None;
            for t in track_ids {
                match load_track(ctx.tx, t.as_str())? {
                    Some(track) => tracks.push(track),
                    None => missing = Some(t),
                }
            }
            if let Some(t) = missing {
                // One song that is gone must not stop the others.
                if tracks.is_empty() {
                    return Err(not_found(format!("track {t}")));
                }
                tracing::warn!(
                    left_out = track_ids.len() - tracks.len(),
                    added = tracks.len(),
                    "some songs are not in the library any more"
                );
            }
            if tracks.is_empty() {
                return Ok(Vec::new());
            }
            let mut sorted = item_siblings(ctx.tx, id.as_str(), "")?;
            let keys = places_at(ctx, "playlist_items", &mut sorted, &at, tracks.len())?;
            let mut out = Vec::with_capacity(tracks.len());
            for (track, position) in tracks.into_iter().zip(keys) {
                let item_id = SereneId::new();
                ctx.tx
                    .execute(
                        "INSERT INTO playlist_items (id, playlist_id, track_id, position, added_at, \
                           updated_at, updated_by, deleted) VALUES (?1, ?2, ?3, ?4, ?5, ?5, ?6, 0)",
                        params![
                            item_id.as_str(),
                            id.as_str(),
                            track.id.as_str(),
                            position,
                            ctx.now,
                            ctx.device
                        ],
                    )
                    .db()?;
                ctx.record_change(
                    "playlist_items",
                    json!({"id": item_id.as_str()}),
                    OutboxOp::Upsert,
                )?;
                out.push(PlaylistItem {
                    id: item_id,
                    playlist_id: id.clone(),
                    track,
                    position,
                    added_at: ctx.now,
                });
            }
            bump(ctx, "playlists", id.as_str())?;
            Ok(out)
        })
    }

    pub(super) fn remove_playlist_items_sync(&self, item_ids: &[SereneId]) -> Result<()> {
        self.write(|ctx| {
            let mut touched = std::collections::BTreeSet::new();
            for id in item_ids {
                let playlist: Option<String> = ctx
                    .tx
                    .query_row(
                        "SELECT playlist_id FROM playlist_items WHERE id = ?1 AND deleted = 0",
                        [id.as_str()],
                        |r| r.get(0),
                    )
                    .optional()
                    .db()?;
                if let Some(p) = playlist {
                    tombstone(ctx, "playlist_items", &[("id", id.as_str())])?;
                    touched.insert(p);
                }
            }
            for p in touched {
                if live_exists(ctx.tx, "playlists", &p)? {
                    bump(ctx, "playlists", &p)?;
                }
            }
            Ok(())
        })
    }

    pub(super) fn move_playlist_item_sync(&self, item_id: &SereneId, at: InsertAt) -> Result<()> {
        self.write(|ctx| {
            let playlist: String = ctx
                .tx
                .query_row(
                    "SELECT playlist_id FROM playlist_items WHERE id = ?1 AND deleted = 0",
                    [item_id.as_str()],
                    |r| r.get(0),
                )
                .optional()
                .db()?
                .ok_or_else(|| not_found(format!("playlist item {item_id}")))?;
            let mut sorted = item_siblings(ctx.tx, &playlist, item_id.as_str())?;
            let position = places_at(ctx, "playlist_items", &mut sorted, &at, 1)?.remove(0);
            ctx.tx
                .execute(
                    "UPDATE playlist_items SET position = ?1, updated_at = ?2, updated_by = ?3 WHERE id = ?4",
                    params![position, ctx.now, ctx.device, item_id.as_str()],
                )
                .db()?;
            ctx.record_change(
                "playlist_items",
                json!({"id": item_id.as_str()}),
                OutboxOp::Upsert,
            )
        })
    }

    pub(super) fn set_import_report_sync(
        &self,
        id: &SereneId,
        report: &ImportReport,
    ) -> Result<()> {
        self.write(|ctx| {
            if !live_exists(ctx.tx, "playlists", id.as_str())? {
                return Err(not_found(format!("playlist {id}")));
            }
            ctx.tx
                .execute(
                    "UPDATE playlists SET import_source_url = ?1, import_report_json = ?2, \
                       updated_at = ?3, updated_by = ?4 WHERE id = ?5",
                    params![
                        report.source_url,
                        to_json(report),
                        ctx.now,
                        ctx.device,
                        id.as_str()
                    ],
                )
                .db()?;
            ctx.record_change("playlists", json!({"id": id.as_str()}), OutboxOp::Upsert)
        })
    }

    pub(super) fn create_folder_sync(
        &self,
        name: &str,
        parent_id: Option<&SereneId>,
    ) -> Result<Folder> {
        let name = clean_name(name, "folder")?;
        self.write(|ctx| {
            let parent = parent_id.map(|p| p.as_str());
            if let Some(p) = parent {
                if !live_exists(ctx.tx, "folders", p)? {
                    return Err(not_found(format!("folder {p}")));
                }
            }
            let position = append_key(&folder_siblings(ctx.tx, parent, "")?);
            let id = SereneId::new();
            ctx.tx
                .execute(
                    "INSERT INTO folders (id, parent_id, name, position, created_at, updated_at, \
                       updated_by, deleted) VALUES (?1, ?2, ?3, ?4, ?5, ?5, ?6, 0)",
                    params![id.as_str(), parent, name, position, ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change("folders", json!({"id": id.as_str()}), OutboxOp::Upsert)?;
            load_folder(ctx.tx, id.as_str())?.ok_or_else(|| not_found("new folder"))
        })
    }

    pub(super) fn rename_folder_sync(&self, id: &SereneId, name: &str) -> Result<()> {
        let name = clean_name(name, "folder")?;
        self.write(|ctx| {
            if !live_exists(ctx.tx, "folders", id.as_str())? {
                return Err(not_found(format!("folder {id}")));
            }
            ctx.tx
                .execute(
                    "UPDATE folders SET name = ?1, updated_at = ?2, updated_by = ?3 WHERE id = ?4",
                    params![name, ctx.now, ctx.device, id.as_str()],
                )
                .db()?;
            ctx.record_change("folders", json!({"id": id.as_str()}), OutboxOp::Upsert)
        })
    }

    pub(super) fn move_folder_sync(
        &self,
        id: &SereneId,
        parent_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()> {
        self.write(|ctx| {
            if !live_exists(ctx.tx, "folders", id.as_str())? {
                return Err(not_found(format!("folder {id}")));
            }
            if let Some(p) = parent_id {
                // Refuse cycles: walk up from the new parent.
                let mut cur = Some(p.0.clone());
                let mut steps = 0;
                while let Some(c) = cur {
                    if c == id.0 {
                        return Err(SereneError::InvalidInput(
                            "a folder cannot go inside itself".into(),
                        ));
                    }
                    let f = load_folder(ctx.tx, &c)?.ok_or_else(|| not_found(format!("folder {c}")))?;
                    cur = f.parent_id.map(|x| x.0);
                    steps += 1;
                    if steps > 64 {
                        break;
                    }
                }
            }
            let parent = parent_id.map(|p| p.as_str());
            let mut sib = folder_siblings(ctx.tx, parent, id.as_str())?;
            let position = places_at(ctx, "folders", &mut sib, &at, 1)?.remove(0);
            ctx.tx
                .execute(
                    "UPDATE folders SET parent_id = ?1, position = ?2, updated_at = ?3, updated_by = ?4 \
                     WHERE id = ?5",
                    params![
                        parent,
                        position,
                        ctx.now,
                        ctx.device,
                        id.as_str()
                    ],
                )
                .db()?;
            ctx.record_change("folders", json!({"id": id.as_str()}), OutboxOp::Upsert)
        })
    }

    pub(super) fn delete_folder_sync(&self, id: &SereneId) -> Result<()> {
        self.write(|ctx| {
            let folder = load_folder(ctx.tx, id.as_str())?
                .ok_or_else(|| not_found(format!("folder {id}")))?;
            let parent = folder.parent_id.as_ref().map(|p| p.0.clone());
            let parent = parent.as_deref();
            let children = query_folders(
                ctx.tx,
                "WHERE deleted = 0 AND parent_id = ?1 ORDER BY position, id",
                [id.as_str()],
            )?;
            for child in children {
                let sib = folder_siblings(ctx.tx, parent, id.as_str())?;
                ctx.tx
                    .execute(
                        "UPDATE folders SET parent_id = ?1, position = ?2, updated_at = ?3, updated_by = ?4 \
                         WHERE id = ?5",
                        params![parent, append_key(&sib), ctx.now, ctx.device, child.id.as_str()],
                    )
                    .db()?;
                ctx.record_change("folders", json!({"id": child.id.as_str()}), OutboxOp::Upsert)?;
            }
            let mut stmt = ctx
                .tx
                .prepare(
                    "SELECT id FROM playlists WHERE deleted = 0 AND folder_id = ?1 ORDER BY position, id",
                )
                .db()?;
            let playlists = stmt
                .query_map([id.as_str()], |r| r.get::<_, String>(0))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            drop(stmt);
            for p in playlists {
                let sib = playlist_siblings(ctx.tx, parent, "")?;
                ctx.tx
                    .execute(
                        "UPDATE playlists SET folder_id = ?1, position = ?2, updated_at = ?3, updated_by = ?4 \
                         WHERE id = ?5",
                        params![parent, append_key(&sib), ctx.now, ctx.device, p],
                    )
                    .db()?;
                ctx.record_change("playlists", json!({"id": p}), OutboxOp::Upsert)?;
            }
            tombstone(ctx, "folders", &[("id", id.as_str())])?;
            tombstone(
                ctx,
                "pins",
                &[("entity_type", "folder"), ("entity_id", id.as_str())],
            )?;
            Ok(())
        })
    }

    pub(super) fn move_playlist_sync(
        &self,
        id: &SereneId,
        folder_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()> {
        self.write(|ctx| {
            if !live_exists(ctx.tx, "playlists", id.as_str())? {
                return Err(not_found(format!("playlist {id}")));
            }
            let folder = folder_id.map(|f| f.as_str());
            if let Some(f) = folder {
                if !live_exists(ctx.tx, "folders", f)? {
                    return Err(not_found(format!("folder {f}")));
                }
            }
            let mut sib = playlist_siblings(ctx.tx, folder, id.as_str())?;
            let position = places_at(ctx, "playlists", &mut sib, &at, 1)?.remove(0);
            ctx.tx
                .execute(
                    "UPDATE playlists SET folder_id = ?1, position = ?2, updated_at = ?3, updated_by = ?4 \
                     WHERE id = ?5",
                    params![
                        folder,
                        position,
                        ctx.now,
                        ctx.device,
                        id.as_str()
                    ],
                )
                .db()?;
            ctx.record_change("playlists", json!({"id": id.as_str()}), OutboxOp::Upsert)
        })
    }
}
