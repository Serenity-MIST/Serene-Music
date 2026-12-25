//! Play events, recently played, playback state, settings, devices and mixes.

use super::*;
use serde_json::json;
use std::collections::HashSet;

/// Ids of plays the user removed from their history (synced setting
/// [`DELETED_PLAYS_KEY`]). The rows stay in the table and in sync; every
/// read here hides them.
fn deleted_play_ids(c: &Connection) -> Result<HashSet<String>> {
    let v: Option<String> = c
        .query_row(
            "SELECT value_json FROM settings WHERE key = ?1 AND deleted = 0",
            [crate::DELETED_PLAYS_KEY],
            |r| r.get(0),
        )
        .optional()
        .db()?;
    Ok(v.and_then(|s| serde_json::from_str::<Vec<String>>(&s).ok())
        .unwrap_or_default()
        .into_iter()
        .collect())
}

fn event_from_row(r: &Row) -> rusqlite::Result<PlayEvent> {
    Ok(PlayEvent {
        id: SereneId(r.get(0)?),
        track_id: SereneId(r.get(1)?),
        device_id: DeviceId(r.get(2)?),
        started_at: r.get(3)?,
        seconds_played: r.get::<_, i64>(4)? as u32,
        track_duration_ms: r.get::<_, Option<i64>>(5)?.map(|v| v as u64),
        completed: r.get::<_, i64>(6)? != 0,
        skipped: r.get::<_, i64>(7)? != 0,
        private: r.get::<_, i64>(8)? != 0,
        context_type: r.get::<_, Option<String>>(9)?.and_then(|s| from_s(&s)),
        context_id: r.get(10)?,
        plugin_id: r.get(11)?,
        tz_offset_min: r.get::<_, i64>(12)? as i32,
    })
}

/// (title, subtitle, artwork) shown for one collapsed recent context.
type RecentDisplay = (String, Option<String>, Option<String>);

/// What `recently_played` shows for one collapsed context.
fn recent_display(conn: &Connection, ct: ContextType, cid: &str) -> Result<Option<RecentDisplay>> {
    Ok(match ct {
        ContextType::Album => {
            load_album(conn, cid)?.map(|a| (a.title, Some(a.artist_display), a.artwork_url))
        }
        ContextType::Playlist => {
            load_playlist(conn, cid)?.map(|p| (p.name, Some("Playlist".to_string()), p.cover_url))
        }
        ContextType::Artist => match load_artist(conn, cid)? {
            Some(a) => {
                // Only a real artist picture: never an album or song cover.
                let art = match a.artwork_url {
                    Some(u) if crate::art_guard::is_cover_art(conn, &u)? => None,
                    other => other,
                };
                Some((a.name, Some("Artist".to_string()), art))
            }
            None => None,
        },
        ContextType::Liked => {
            let n: i64 = conn
                .query_row("SELECT count(*) FROM likes WHERE deleted = 0", [], |r| {
                    r.get(0)
                })
                .db()?;
            Some(("Liked Songs".to_string(), Some(format!("{n} songs")), None))
        }
        _ => {
            let mix: Option<(String, Option<String>, String)> = if ct == ContextType::Mix {
                conn.query_row(
                    "SELECT title, subtitle, items_json FROM mixes WHERE id = ?1",
                    [cid],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()
                .db()?
            } else {
                None
            };
            if let Some((title, subtitle, items)) = mix {
                let art = serde_json::from_str::<Value>(&items)
                    .ok()
                    .and_then(|v| v.get("artwork_urls")?.get(0)?.as_str().map(str::to_string));
                Some((title, subtitle, art))
            } else if let (ContextType::Radio, Some((kind, seed))) = (ct, cid.split_once(':')) {
                let (name, art) = match kind {
                    "track" => load_track(conn, seed)?.map(|t| (t.title, t.artwork_url)),
                    "album" => load_album(conn, seed)?.map(|a| (a.title, a.artwork_url)),
                    "artist" => load_artist(conn, seed)?.map(|a| (a.name, None)),
                    _ => load_playlist(conn, seed)?.map(|p| (p.name, p.cover_url)),
                }
                .unwrap_or_else(|| ("Song".to_string(), None));
                Some((format!("{name} Radio"), None, art))
            } else {
                load_track(conn, cid)?.map(|t| (t.title, Some(t.artist_display), t.artwork_url))
            }
        }
    })
}

fn mix_exists(conn: &Connection, id: &str) -> Result<bool> {
    conn.prepare_cached("SELECT 1 FROM mixes WHERE id = ?1")
        .db()?
        .exists([id])
        .db()
}

fn queue_origin_default(s: &str) -> QueueOrigin {
    from_s(s).unwrap_or_default()
}

impl SqliteStore {
    pub(super) fn add_pending_plays_sync(&self, plays: &[PendingPlay]) -> Result<u32> {
        self.write(|ctx| {
            let mut added = 0;
            let mut ins = ctx
                .tx
                .prepare_cached(
                    "INSERT OR IGNORE INTO history_import_pending \
                       (id, started_at, title, artist, ms_played) \
                     SELECT ?1, ?2, ?3, ?4, ?5 \
                     WHERE NOT EXISTS (SELECT 1 FROM play_events WHERE id = ?1)",
                )
                .db()?;
            for p in plays {
                added += ins
                    .execute(params![
                        p.id,
                        p.started_at,
                        p.title,
                        p.artist,
                        p.ms_played.map(|v| v as i64)
                    ])
                    .db()? as u32;
            }
            Ok(added)
        })
    }

    pub(super) fn pending_songs_sync(&self, limit: u32) -> Result<Vec<PendingSong>> {
        self.read(|c| {
            let mut q = c
                .prepare_cached(
                    "SELECT title, artist, COUNT(*) AS n FROM history_import_pending \
                     WHERE unmatched = 0 GROUP BY title, artist \
                     ORDER BY n DESC, title, artist LIMIT ?1",
                )
                .db()?;
            let rows = q
                .query_map([i64::from(limit)], |r| {
                    Ok(PendingSong {
                        title: r.get(0)?,
                        artist: r.get(1)?,
                        plays: r.get::<_, i64>(2)? as u32,
                    })
                })
                .db()?;
            rows.collect::<rusqlite::Result<Vec<_>>>().db()
        })
    }

    pub(super) fn pending_plays_for_sync(
        &self,
        title: &str,
        artist: &str,
    ) -> Result<Vec<PendingPlay>> {
        self.read(|c| {
            let mut q = c
                .prepare_cached(
                    "SELECT id, started_at, title, artist, ms_played FROM history_import_pending \
                     WHERE title = ?1 AND artist = ?2 ORDER BY started_at",
                )
                .db()?;
            let rows = q
                .query_map([title, artist], |r| {
                    Ok(PendingPlay {
                        id: r.get(0)?,
                        started_at: r.get(1)?,
                        title: r.get(2)?,
                        artist: r.get(3)?,
                        ms_played: r.get::<_, Option<i64>>(4)?.map(|v| v as u64),
                    })
                })
                .db()?;
            rows.collect::<rusqlite::Result<Vec<_>>>().db()
        })
    }

    pub(super) fn link_pending_song_sync(
        &self,
        title: &str,
        artist: &str,
        events: &[PlayEvent],
    ) -> Result<()> {
        for e in events {
            self.record_play_sync(e)?;
        }
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "DELETE FROM history_import_pending WHERE title = ?1 AND artist = ?2",
                    [title, artist],
                )
                .db()?;
            Ok(())
        })
    }

    pub(super) fn mark_pending_unmatched_sync(&self, title: &str, artist: &str) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "UPDATE history_import_pending SET unmatched = 1 WHERE title = ?1 AND artist = ?2",
                    [title, artist],
                )
                .db()?;
            Ok(())
        })
    }

    pub(super) fn pending_counts_sync(&self) -> Result<PendingCounts> {
        self.read(|c| {
            let mut out = PendingCounts::default();
            let mut q = c
                .prepare_cached(
                    "SELECT unmatched, COUNT(DISTINCT title || char(31) || artist), COUNT(*) \
                     FROM history_import_pending GROUP BY unmatched",
                )
                .db()?;
            let rows = q
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, i64>(1)?,
                        r.get::<_, i64>(2)?,
                    ))
                })
                .db()?;
            for row in rows {
                let (unmatched, songs, plays) = row.db()?;
                if unmatched == 0 {
                    out.songs = songs as u32;
                    out.plays = plays as u32;
                } else {
                    out.unmatched_songs = songs as u32;
                    out.unmatched_plays = plays as u32;
                }
            }
            Ok(out)
        })
    }

    pub(super) fn import_songs_sync(&self, song_keys: &[String]) -> Result<Vec<ImportSong>> {
        self.read(|c| {
            let mut q = c
                .prepare_cached(
                    "SELECT song_key, title, artist, track_id, plays, status FROM import_songs \
                     WHERE song_key = ?1",
                )
                .db()?;
            let mut out = Vec::new();
            for k in song_keys {
                if let Some(s) = q.query_row([k], import_song_from_row).optional().db()? {
                    out.push(s);
                }
            }
            Ok(out)
        })
    }

    pub(super) fn save_import_file_sync(
        &self,
        name: &str,
        songs: &[ImportSong],
        plays: &[PlayEvent],
    ) -> Result<u32> {
        self.write(|ctx| {
            let mut added = 0;
            for e in plays {
                if Self::record_play_in(ctx, e)? {
                    added += 1;
                }
            }
            ctx.tx
                .execute(
                    "INSERT INTO import_files (name, plays, added_at) VALUES (?1, ?2, ?3)",
                    params![name, i64::from(added), ctx.now],
                )
                .db()?;
            let file_id = ctx.tx.last_insert_rowid();
            let mut up = ctx
                .tx
                .prepare_cached(
                    "INSERT INTO import_songs (song_key, title, artist, track_id, plays, status) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6) \
                     ON CONFLICT(song_key) DO UPDATE SET plays = plays + excluded.plays",
                )
                .db()?;
            let mut link = ctx
                .tx
                .prepare_cached(
                    "INSERT OR IGNORE INTO import_file_songs (file_id, song_key) VALUES (?1, ?2)",
                )
                .db()?;
            for s in songs {
                up.execute(params![
                    s.song_key,
                    s.title,
                    s.artist,
                    s.track_id.as_str(),
                    i64::from(s.plays),
                    status_code(s.status)
                ])
                .db()?;
                link.execute(params![file_id, s.song_key]).db()?;
            }
            Ok(added)
        })
    }

    pub(super) fn waiting_import_songs_sync(&self, limit: u32) -> Result<Vec<ImportSong>> {
        self.read(|c| {
            let mut q = c
                .prepare_cached(
                    "SELECT song_key, title, artist, track_id, plays, status FROM import_songs \
                     WHERE status = 0 ORDER BY plays DESC, song_key LIMIT ?1",
                )
                .db()?;
            let rows = q.query_map([i64::from(limit)], import_song_from_row).db()?;
            rows.collect::<rusqlite::Result<Vec<_>>>().db()
        })
    }

    pub(super) fn set_import_song_status_sync(
        &self,
        song_key: &str,
        status: ImportSongStatus,
    ) -> Result<()> {
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "UPDATE import_songs SET status = ?1 WHERE song_key = ?2",
                    params![status_code(status), song_key],
                )
                .db()?;
            Ok(())
        })
    }

    pub(super) fn import_files_sync(&self) -> Result<Vec<ImportFileProgress>> {
        self.read(|c| {
            let mut q = c
                .prepare_cached(
                    "SELECT f.name, f.plays, f.added_at, COUNT(s.song_key), \
                       COALESCE(SUM(s.status = 1), 0), COALESCE(SUM(s.status = 2), 0) \
                     FROM import_files f \
                     LEFT JOIN import_file_songs fs ON fs.file_id = f.id \
                     LEFT JOIN import_songs s ON s.song_key = fs.song_key \
                     GROUP BY f.id ORDER BY f.id DESC",
                )
                .db()?;
            let rows = q
                .query_map([], |r| {
                    Ok(ImportFileProgress {
                        name: r.get(0)?,
                        plays: r.get::<_, i64>(1)? as u32,
                        added_at: r.get(2)?,
                        songs: r.get::<_, i64>(3)? as u32,
                        songs_found: r.get::<_, i64>(4)? as u32,
                        songs_not_found: r.get::<_, i64>(5)? as u32,
                    })
                })
                .db()?;
            rows.collect::<rusqlite::Result<Vec<_>>>().db()
        })
    }

    pub(super) fn record_play_sync(&self, e: &PlayEvent) -> Result<()> {
        self.write(|ctx| Self::record_play_in(ctx, e).map(|_| ()))
    }

    /// One play inside a transaction the caller owns. True if it was new.
    pub(super) fn record_play_in(ctx: &Ctx, e: &PlayEvent) -> Result<bool> {
        if !row_exists(ctx.tx, "play_events", e.id.as_str())? {
            if !row_exists(ctx.tx, "tracks", e.track_id.as_str())? {
                return Err(not_found(format!("track {}", e.track_id)));
            }
            ctx.tx
                .execute(
                    "INSERT INTO play_events (id, track_id, device_id, started_at, seconds_played, \
                       track_duration_ms, completed, skipped, private, context_type, context_id, \
                       plugin_id, tz_offset_min) \
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
                    params![
                        e.id.as_str(),
                        e.track_id.as_str(),
                        e.device_id.as_str(),
                        e.started_at,
                        i64::from(e.seconds_played),
                        e.track_duration_ms.map(|v| v as i64),
                        i64::from(e.completed),
                        i64::from(e.skipped),
                        i64::from(e.private),
                        e.context_type.map(|c| to_s(&c)),
                        e.context_id,
                        e.plugin_id,
                        i64::from(e.tz_offset_min),
                    ],
                )
                .db()?;
            if !e.private {
                ctx.record_change(
                    "play_events",
                    json!({"id": e.id.as_str()}),
                    OutboxOp::Insert,
                )?;
            }
            return Ok(true);
        }
        Ok(false)
    }

    pub(super) fn first_play_at_sync(&self) -> Result<Option<UnixMs>> {
        self.read_only(|c| {
            let gone = deleted_play_ids(c)?;
            let mut stmt = c
                .prepare_cached(
                    "SELECT id, started_at FROM play_events WHERE private = 0 \
                     ORDER BY started_at, id",
                )
                .db()?;
            let mut rows = stmt.query([]).db()?;
            while let Some(row) = rows.next().db()? {
                let id: String = row.get(0).db()?;
                if !gone.contains(&id) {
                    return Ok(Some(row.get(1).db()?));
                }
            }
            Ok(None)
        })
    }

    pub(super) fn play_events_sync(
        &self,
        range: TimeRange,
        include_private: bool,
    ) -> Result<Vec<PlayEvent>> {
        self.read_only(|c| {
            // Plain bounds and a fixed `private = 0`: only then is the index used.
            let shared = if include_private { "" } else { "AND private = 0" };
            let mut stmt = c
                .prepare_cached(&format!(
                    "SELECT id, track_id, device_id, started_at, seconds_played, track_duration_ms, \
                       completed, skipped, private, context_type, context_id, plugin_id, tz_offset_min \
                     FROM play_events WHERE started_at >= ?1 AND started_at < ?2 {shared} \
                     ORDER BY started_at, id"
                ))
                .db()?;
            let list = stmt
                .query_map(params![range.from.unwrap_or(i64::MIN), range.to.unwrap_or(i64::MAX)], event_from_row)
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            let gone = deleted_play_ids(c)?;
            let list = if gone.is_empty() {
                list
            } else {
                list.into_iter().filter(|e| !gone.contains(&e.id.0)).collect()
            };
            Ok(list)
        })
    }

    pub(super) fn recently_played_sync(&self, limit: u32) -> Result<Vec<RecentItem>> {
        self.read_only(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT track_id, started_at, context_type, context_id, id FROM play_events \
                     WHERE private = 0 ORDER BY started_at DESC, id DESC",
                )
                .db()?;
            let mut rows = stmt.query([]).db()?;
            let gone = deleted_play_ids(c)?;
            let mut seen: HashSet<(ContextType, String)> = HashSet::new();
            let mut out = Vec::new();
            while out.len() < limit as usize {
                let Some(r) = rows.next().db()? else { break };
                let track_id: String = r.get(0).db()?;
                let started_at: i64 = r.get(1).db()?;
                let ctype: Option<ContextType> =
                    r.get::<_, Option<String>>(2).db()?.and_then(|s| from_s(&s));
                let cid: Option<String> = r.get(3).db()?;
                let event_id: String = r.get(4).db()?;
                if gone.contains(&event_id) {
                    continue;
                }
                let (ct, cid) = match (ctype, cid) {
                    (Some(ContextType::Liked), _) => (ContextType::Liked, String::new()),
                    // Plays of an album that was merged into another count for the one kept.
                    (Some(ContextType::Album), Some(id)) if !id.is_empty() => {
                        let kept = survivor(c, "albums", &id)?.unwrap_or(id);
                        (ContextType::Album, kept)
                    }
                    // Old mixes and sets made for one moment can't be opened again: the song stands
                    // for them.
                    (Some(ContextType::Mix), Some(id)) if !mix_exists(c, &id)? => {
                        (ContextType::Other, track_id.clone())
                    }
                    (Some(ct), Some(id)) if !id.is_empty() => (ct, id),
                    (Some(ct), _) => (ct, track_id.clone()),
                    (None, _) => (ContextType::Other, track_id.clone()),
                };
                if !seen.insert((ct, cid.clone())) {
                    continue;
                }
                let Some((title, subtitle, artwork_url)) = recent_display(c, ct, &cid)? else {
                    continue;
                };
                out.push(RecentItem {
                    context_type: ct,
                    context_id: cid,
                    title,
                    subtitle,
                    artwork_url,
                    last_played_at: started_at,
                });
            }
            Ok(out)
        })
    }

    pub(super) fn save_playback_state_sync(&self, s: &QueueState) -> Result<()> {
        // uid -> index in the unshuffled order (a map: queues can hold thousands of songs).
        let order: std::collections::HashMap<&str, usize> = s
            .original_order
            .iter()
            .enumerate()
            .map(|(i, u)| (u.as_str(), i))
            .collect();
        let items: Vec<Value> = s
            .items
            .iter()
            .map(|it| {
                let mut m = Map::new();
                m.insert("uid".into(), json!(it.uid));
                m.insert("track_id".into(), json!(it.track_id.as_str()));
                m.insert("origin".into(), json!(to_s(&it.origin)));
                if let Some(o) = order.get(it.uid.as_str()) {
                    m.insert("o".into(), json!(o));
                }
                Value::Object(m)
            })
            .collect();
        let history: Vec<&str> = s.history.iter().map(|h| h.as_str()).collect();
        let current = s.current().map(|c| c.track_id.0.clone());
        self.write(|ctx| {
            // The column is a foreign key; a queue may hold a song not stored here.
            let track_id = match current {
                Some(id) if row_exists(ctx.tx, "tracks", &id)? => Some(id),
                _ => None,
            };
            ctx.tx
                .execute(
                    "INSERT INTO playback_state (id, track_id, position_ms, queue_json, queue_index, \
                       history_json, shuffle, shuffle_seed, repeat_mode, context_type, context_id, \
                       updated_at, updated_by, deleted) \
                     VALUES ('current', ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, 0) \
                     ON CONFLICT(id) DO UPDATE SET track_id = excluded.track_id, \
                       position_ms = excluded.position_ms, queue_json = excluded.queue_json, \
                       queue_index = excluded.queue_index, history_json = excluded.history_json, \
                       shuffle = excluded.shuffle, shuffle_seed = excluded.shuffle_seed, \
                       repeat_mode = excluded.repeat_mode, context_type = excluded.context_type, \
                       context_id = excluded.context_id, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![
                        track_id,
                        s.position_ms as i64,
                        Value::Array(items).to_string(),
                        s.index as i64,
                        to_json(&history),
                        i64::from(s.shuffle),
                        s.shuffle_seed.map(|v| v as i64),
                        to_s(&s.repeat),
                        s.context.as_ref().map(|c| to_s(&c.context_type)),
                        s.context.as_ref().and_then(|c| c.context_id.clone()),
                        ctx.now,
                        ctx.device,
                    ],
                )
                .db()?;
            ctx.record_change("playback_state", json!({"id": "current"}), OutboxOp::Upsert)
        })
    }

    pub(super) fn playback_state_sync(&self) -> Result<Option<QueueState>> {
        self.read(|c| {
            type StateRow = (
                i64,
                String,
                i64,
                String,
                i64,
                Option<i64>,
                String,
                Option<String>,
                Option<String>,
                i64,
            );
            let row: Option<StateRow> = c
                .query_row(
                    "SELECT position_ms, queue_json, queue_index, history_json, shuffle, shuffle_seed, \
                       repeat_mode, context_type, context_id, updated_at \
                     FROM playback_state WHERE id = 'current' AND deleted = 0",
                    [],
                    |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get(4)?,
                            r.get(5)?,
                            r.get(6)?,
                            r.get(7)?,
                            r.get(8)?,
                            r.get(9)?,
                        ))
                    },
                )
                .optional()
                .db()?;
            let Some((pos, queue, index, history, shuffle, seed, repeat, ctype, cid, updated_at)) =
                row
            else {
                return Ok(None);
            };
            let mut items = Vec::new();
            let mut ordered: Vec<(u64, String)> = Vec::new();
            if let Ok(Value::Array(list)) = serde_json::from_str::<Value>(&queue) {
                for v in list {
                    let uid = v.get("uid").and_then(Value::as_str).unwrap_or_default().to_string();
                    let track_id = v
                        .get("track_id")
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_string();
                    let origin = queue_origin_default(
                        v.get("origin").and_then(Value::as_str).unwrap_or("context"),
                    );
                    if let Some(o) = v.get("o").and_then(Value::as_u64) {
                        ordered.push((o, uid.clone()));
                    }
                    items.push(QueueItem {
                        uid,
                        track_id: SereneId(track_id),
                        origin,
                    });
                }
            }
            ordered.sort();
            let history: Vec<String> = serde_json::from_str(&history).unwrap_or_default();
            let context = ctype.and_then(|t| from_s::<ContextType>(&t)).map(|context_type| {
                PlayContext {
                    context_type,
                    context_id: cid,
                    title: None,
                }
            });
            Ok(Some(QueueState {
                items,
                index: index.max(0) as usize,
                original_order: ordered.into_iter().map(|(_, uid)| uid).collect(),
                history: history.into_iter().map(SereneId).collect(),
                shuffle: shuffle != 0,
                shuffle_seed: seed.map(|v| v as u64),
                repeat: from_s(&repeat).unwrap_or_default(),
                context,
                position_ms: pos.max(0) as u64,
                updated_at,
            }))
        })
    }

    pub(super) fn setting_sync(&self, key: &str) -> Result<Option<Value>> {
        self.read(|c| {
            let v: Option<String> = c
                .query_row(
                    "SELECT value_json FROM settings WHERE key = ?1 AND deleted = 0",
                    [key],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            Ok(v.map(|s| serde_json::from_str(&s).unwrap_or(Value::Null)))
        })
    }

    pub(super) fn set_setting_sync(&self, key: &str, value: &Value) -> Result<()> {
        if key.is_empty() {
            return Err(SereneError::InvalidInput("empty setting key".into()));
        }
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO settings (key, value_json, updated_at, updated_by, deleted) \
                     VALUES (?1, ?2, ?3, ?4, 0) ON CONFLICT(key) DO UPDATE SET \
                       value_json = excluded.value_json, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![key, value.to_string(), ctx.now, ctx.device],
                )
                .db()?;
            ctx.record_change("settings", json!({"key": key}), OutboxOp::Upsert)
        })
    }

    pub(super) fn settings_sync(&self) -> Result<BTreeMap<String, Value>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached("SELECT key, value_json FROM settings WHERE deleted = 0")
                .db()?;
            let rows = stmt
                .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(rows
                .into_iter()
                .map(|(k, v)| (k, serde_json::from_str(&v).unwrap_or(Value::Null)))
                .collect())
        })
    }

    pub(super) fn device_setting_sync(&self, key: &str) -> Result<Option<Value>> {
        self.read(|c| {
            let v: Option<String> = c
                .query_row(
                    "SELECT value_json FROM device_settings WHERE key = ?1",
                    [key],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            Ok(v.map(|s| serde_json::from_str(&s).unwrap_or(Value::Null)))
        })
    }

    pub(super) fn set_device_setting_sync(&self, key: &str, value: &Value) -> Result<()> {
        if key.is_empty() {
            return Err(SereneError::InvalidInput("empty setting key".into()));
        }
        self.write(|ctx| {
            ctx.tx
                .execute(
                    "INSERT INTO device_settings (key, value_json) VALUES (?1, ?2) \
                     ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json",
                    params![key, value.to_string()],
                )
                .db()?;
            Ok(())
        })
    }

    pub(super) fn register_device_sync(&self, name: &str, platform: Platform) -> Result<Device> {
        self.write(|ctx| {
            let first: Option<i64> = ctx
                .tx
                .query_row(
                    "SELECT first_seen_at FROM devices WHERE id = ?1",
                    [ctx.device],
                    |r| r.get(0),
                )
                .optional()
                .db()?;
            let first = first.unwrap_or(ctx.now);
            ctx.tx
                .execute(
                    "INSERT INTO devices (id, name, platform, first_seen_at, last_seen_at, \
                       updated_at, updated_by, deleted) VALUES (?1, ?2, ?3, ?4, ?5, ?5, ?1, 0) \
                     ON CONFLICT(id) DO UPDATE SET name = excluded.name, platform = excluded.platform, \
                       last_seen_at = excluded.last_seen_at, updated_at = excluded.updated_at, \
                       updated_by = excluded.updated_by, deleted = 0",
                    params![ctx.device, name, platform.as_str(), first, ctx.now],
                )
                .db()?;
            ctx.record_change("devices", json!({"id": ctx.device}), OutboxOp::Upsert)?;
            Ok(Device {
                id: DeviceId(ctx.device.to_string()),
                name: name.to_string(),
                platform,
                first_seen_at: first,
                last_seen_at: ctx.now,
            })
        })
    }

    pub(super) fn devices_sync(&self) -> Result<Vec<Device>> {
        self.read(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT id, name, platform, first_seen_at, last_seen_at FROM devices \
                     WHERE deleted = 0 ORDER BY first_seen_at, id",
                )
                .db()?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, i64>(3)?,
                        r.get::<_, i64>(4)?,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            Ok(rows
                .into_iter()
                .filter_map(|(id, name, platform, first_seen_at, last_seen_at)| {
                    from_s::<Platform>(&platform).map(|platform| Device {
                        id: DeviceId(id),
                        name,
                        platform,
                        first_seen_at,
                        last_seen_at,
                    })
                })
                .collect())
        })
    }

    pub(super) fn save_mixes_sync(&self, mixes: &[Mix]) -> Result<()> {
        // Insert or update by id; mixes not in `mixes` are kept (same as the
        // fake: the mixes crate saves one kind at a time).
        self.write(|ctx| {
            for m in mixes {
                // `items_json` holds the whole mix body so it round-trips exactly.
                let body = json!({
                    "artwork_urls": m.artwork_urls,
                    "tracks": m.tracks,
                    "albums": m.albums,
                });
                ctx.tx
                    .execute(
                        "INSERT INTO mixes (id, kind, title, subtitle, items_json, generated_at) \
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6) \
                         ON CONFLICT(id) DO UPDATE SET kind = excluded.kind, title = excluded.title, \
                           subtitle = excluded.subtitle, items_json = excluded.items_json, \
                           generated_at = excluded.generated_at",
                        params![
                            m.id,
                            to_s(&m.kind),
                            m.title,
                            m.subtitle,
                            body.to_string(),
                            m.generated_at
                        ],
                    )
                    .db()?;
            }
            Ok(())
        })
    }

    pub(super) fn delete_mixes_sync(&self, ids: &[String]) -> Result<()> {
        self.write(|ctx| {
            for id in ids {
                ctx.tx
                    .execute("DELETE FROM mixes WHERE id = ?1", params![id])
                    .db()?;
            }
            Ok(())
        })
    }

    pub(super) fn mixes_sync(&self) -> Result<Vec<Mix>> {
        self.read_only(|c| {
            let mut stmt = c
                .prepare_cached(
                    "SELECT id, kind, title, subtitle, items_json, generated_at FROM mixes ORDER BY id",
                )
                .db()?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, String>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, Option<String>>(3)?,
                        r.get::<_, String>(4)?,
                        r.get::<_, i64>(5)?,
                    ))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            let mut out = Vec::with_capacity(rows.len());
            for (id, kind, title, subtitle, body, generated_at) in rows {
                let Some(kind) = from_s::<MixKind>(&kind) else {
                    continue;
                };
                let body: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
                let part = |k: &str| body.get(k).cloned().unwrap_or(Value::Array(vec![]));
                out.push(Mix {
                    id,
                    kind,
                    title,
                    subtitle,
                    artwork_urls: serde_json::from_value(part("artwork_urls")).unwrap_or_default(),
                    tracks: serde_json::from_value(part("tracks")).unwrap_or_default(),
                    albums: serde_json::from_value(part("albums")).unwrap_or_default(),
                    generated_at,
                });
            }
            Ok(out)
        })
    }
}

fn status_code(s: ImportSongStatus) -> i64 {
    match s {
        ImportSongStatus::Waiting => 0,
        ImportSongStatus::Found => 1,
        ImportSongStatus::NotFound => 2,
    }
}

fn import_song_from_row(r: &Row) -> rusqlite::Result<ImportSong> {
    Ok(ImportSong {
        song_key: r.get(0)?,
        title: r.get(1)?,
        artist: r.get(2)?,
        track_id: SereneId(r.get(3)?),
        plays: r.get::<_, i64>(4)? as u32,
        status: match r.get::<_, i64>(5)? {
            1 => ImportSongStatus::Found,
            2 => ImportSongStatus::NotFound,
            _ => ImportSongStatus::Waiting,
        },
    })
}
