//! Playlist cover pictures and the "first upload of everything".
//!
//! A custom cover is a file on the phone (`<data dir>/playlist_covers/<playlist id>.jpg`)
//! and `playlists.cover_url` holds that device path. A device path means
//! nothing on another phone, so on the wire the value is the object name in
//! the private `covers` bucket, `<user id>/<playlist id>.jpg` (as in the
//! Supabase schema). Going up: the picture is uploaded first and the row says
//! where it is. Coming down: the row's value turns back into this phone's
//! file path and the picture is fetched (retried every round until it is here).
//! Web addresses (`https://...`) are passed through untouched.

use crate::engine::SupabaseSync;
use crate::rest::Api;
use crate::*;
use reqwest::Method;
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};

/// Folder (inside the app data folder) that holds the cover files.
pub const COVERS_SUBDIR: &str = "playlist_covers";

/// Where this phone keeps the cover of playlist `id`.
pub fn local_cover_path(data_dir: &Path, playlist_id: &str) -> PathBuf {
    data_dir
        .join(COVERS_SUBDIR)
        .join(format!("{playlist_id}.jpg"))
}

/// A cover value that already is a web address.
fn is_web(url: &str) -> bool {
    let u = url.trim().to_ascii_lowercase();
    u.starts_with("http://") || u.starts_with("https://")
}

/// A painted cover (`cover://lantern`): the app draws it, nothing to upload.
fn is_painted(url: &str) -> bool {
    url.trim().to_ascii_lowercase().starts_with("cover://")
}

/// `<user>/<playlist id>.jpg`: the bucket object name, not a device path.
fn is_remote_ref(url: &str, playlist_id: &str) -> bool {
    !url.starts_with('/')
        && !url.contains('\\')
        && !url.contains(':')
        && url
            .split_once('/')
            .is_some_and(|(user, file)| !user.is_empty() && file == format!("{playlist_id}.jpg"))
}

fn fingerprint(bytes: &[u8]) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for b in bytes {
        h ^= u64::from(*b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{}:{h:x}", bytes.len())
}

fn object_path(user_id: &str, playlist_id: &str) -> String {
    format!("{user_id}/{playlist_id}.jpg")
}

impl SupabaseSync {
    /// Tell the engine where the app keeps its files, which switches cover
    /// sync on. Call once at start-up (before the first sign-in).
    pub fn set_data_dir(&self, dir: PathBuf) {
        *self.data_dir.lock() = Some(dir);
    }

    fn cover_dir(&self) -> Option<PathBuf> {
        self.data_dir.lock().clone()
    }

    /// Make one outgoing `playlists` row portable: upload a local cover file
    /// and replace the device path by the bucket object name. Trouble with
    /// the connection or the login is returned (the row stays queued); a
    /// picture that can never be uploaded just leaves the cover out.
    pub(crate) async fn prepare_playlist_cover(
        &self,
        api: &Api,
        user_id: &str,
        row: &mut Value,
    ) -> Result<()> {
        let Some(obj) = row.as_object_mut() else {
            return Ok(());
        };
        let Some(cover) = obj
            .get("cover_url")
            .and_then(Value::as_str)
            .map(str::to_string)
        else {
            return Ok(());
        };
        let id = obj
            .get("id")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        if cover.trim().is_empty()
            || is_web(&cover)
            || is_painted(&cover)
            || is_remote_ref(&cover, &id)
        {
            return Ok(());
        }
        // A device path. Without the file there is nothing to send: leave the
        // server's value alone.
        let bytes = match std::fs::read(&cover) {
            Ok(b) if !b.is_empty() => b,
            _ => {
                tracing::warn!(playlist = %id, "cover file is missing; its row goes up without it");
                obj.remove("cover_url");
                return Ok(());
            }
        };
        let print = fingerprint(&bytes);
        let state_key = format!("cover.up.{id}");
        let sent = self.sync_store.sync_state(&state_key).await?;
        if sent.as_ref().and_then(Value::as_str) != Some(print.as_str()) {
            let ext = detect_image_ext(&bytes).unwrap_or("jpg");
            let rb = api
                .request(
                    Method::POST,
                    &format!("/storage/v1/object/covers/{}", object_path(user_id, &id)),
                )
                .header("x-upsert", "true")
                .header("content-type", crate::auth::image_mime(ext))
                .body(bytes);
            let (status, text) = Api::send(rb).await?;
            if status.is_success() {
                self.covers_up
                    .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                self.sync_store
                    .set_sync_state(&state_key, &json!(print))
                    .await?;
            } else if status.is_client_error()
                && status != reqwest::StatusCode::UNAUTHORIZED
                && status != reqwest::StatusCode::TOO_MANY_REQUESTS
            {
                tracing::warn!(playlist = %id, %status, "cover was refused by the server; sending the row without it");
                if let Some(o) = row.as_object_mut() {
                    o.remove("cover_url");
                }
                return Ok(());
            } else {
                return Err(crate::auth::status_error(status, &text));
            }
        }
        if let Some(o) = row.as_object_mut() {
            o.insert("cover_url".into(), json!(object_path(user_id, &id)));
        }
        Ok(())
    }

    /// Turn the cover of incoming `playlists` rows into this phone's file
    /// path. A row that is newer than ours also drops the old file so the
    /// new picture is fetched.
    pub(crate) async fn localise_pulled_covers(&self, rows: &[Value]) -> Vec<Value> {
        let Some(dir) = self.cover_dir() else {
            return rows.to_vec();
        };
        let local: HashMap<String, i64> = self
            .library
            .playlists()
            .await
            .map(|v| v.into_iter().map(|p| (p.id.0, p.updated_at)).collect())
            .unwrap_or_default();
        rows.iter()
            .map(|r| {
                let mut r = r.clone();
                let id = r
                    .get("id")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string();
                let remote = r
                    .get("cover_url")
                    .and_then(Value::as_str)
                    .is_some_and(|c| !id.is_empty() && is_remote_ref(c, &id));
                if remote {
                    let file = local_cover_path(&dir, &id);
                    let incoming = r.get("updated_at").and_then(Value::as_i64).unwrap_or(0);
                    if local.get(&id).is_none_or(|have| incoming > *have) {
                        let _ = std::fs::remove_file(&file);
                    }
                    r["cover_url"] = json!(file.to_string_lossy());
                }
                r
            })
            .collect()
    }

    /// Download the covers of playlists whose picture is not on this phone
    /// yet, four at a time. Returns how many arrived. Missing on the server
    /// is not an error and is not asked again until the playlist changes.
    pub(crate) async fn download_missing_covers(&self, api: &Api, user_id: &str) -> Result<u32> {
        use futures::StreamExt;
        let Some(dir) = self.cover_dir() else {
            return Ok(0);
        };
        let mut todo: Vec<(String, i64, PathBuf)> = Vec::new();
        for p in self.library.playlists().await? {
            let Some(cover) = p.cover_url.as_deref() else {
                continue;
            };
            let file = local_cover_path(&dir, &p.id.0);
            if cover != file.to_string_lossy() || file.is_file() {
                continue;
            }
            let memo = self
                .sync_store
                .sync_state(&format!("cover.missing.{}", p.id.0))
                .await?;
            if memo.as_ref().and_then(Value::as_i64) == Some(p.updated_at) {
                continue;
            }
            todo.push((p.id.0.clone(), p.updated_at, file));
        }
        let results: Vec<Result<bool>> = futures::stream::iter(todo)
            .map(|(id, updated_at, file)| async move {
                self.download_cover(api, user_id, &id, updated_at, &file)
                    .await
            })
            .buffer_unordered(crate::rest::COVER_PARALLEL)
            .collect()
            .await;
        let mut got = 0;
        let mut first_err = None;
        for r in results {
            match r {
                Ok(true) => got += 1,
                Ok(false) => {}
                Err(e) => {
                    first_err.get_or_insert(e);
                }
            }
        }
        if got > 0 {
            self.covers_down
                .fetch_add(got, std::sync::atomic::Ordering::Relaxed);
            self.emit(SyncEvent::RemoteChanges {
                tables: vec!["playlists".into()],
                rows: got,
            });
        }
        match first_err {
            Some(e) => Err(e),
            None => Ok(got),
        }
    }

    /// One cover: `Ok(true)` = saved, `Ok(false)` = not on the server.
    async fn download_cover(
        &self,
        api: &Api,
        user_id: &str,
        id: &str,
        updated_at: i64,
        file: &Path,
    ) -> Result<bool> {
        let rb = api.request(
            Method::GET,
            &format!(
                "/storage/v1/object/authenticated/covers/{}",
                object_path(user_id, id)
            ),
        );
        let resp = rb.send().await.map_err(crate::auth::net_error)?;
        let code = resp.status();
        if code.as_u16() == 404 || code.as_u16() == 400 {
            self.sync_store
                .set_sync_state(&format!("cover.missing.{id}"), &json!(updated_at))
                .await?;
            return Ok(false);
        }
        if !code.is_success() {
            let text = resp.text().await.unwrap_or_default();
            return Err(crate::auth::status_error(code, &text));
        }
        let bytes = resp.bytes().await.map_err(crate::auth::net_error)?;
        if bytes.is_empty() {
            return Ok(false);
        }
        if let Some(parent) = file.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let tmp = file.with_extension("part");
        std::fs::write(&tmp, &bytes)?;
        std::fs::rename(&tmp, file)?;
        // What is here now came from the server: no need to send it back.
        self.sync_store
            .set_sync_state(&format!("cover.up.{id}"), &json!(fingerprint(&bytes)))
            .await?;
        Ok(true)
    }

    /// Fetch missing covers; trouble is logged and retried next round.
    pub(crate) async fn pull_covers(&self, api: &Api, user_id: &str) {
        if let Err(e) = self.download_missing_covers(api, user_id).await {
            tracing::warn!(error = %e, "playlist covers will retry later");
        }
    }

    /// The first time this account is used on this phone, send everything the
    /// phone already holds (made before signing in, imports included, or
    /// stuck in the queue). Safe to repeat: the server keeps the newest copy
    /// of each row and rows are matched by key, so there are no duplicates.
    ///
    /// Progress is kept per table (`full_push.v1.<user>.t.<table>`), so a
    /// failure continues from the next unfinished table. The queue entries
    /// the push covered are removed at the end, so nothing is sent twice.
    /// Marked done only when the whole pass reached the server. Returns how
    /// many rows went up.
    pub(crate) async fn ensure_full_push(&self, api: &Api, user_id: &str) -> Result<u32> {
        use crate::rest::{COVER_PARALLEL, key_cols, row_key_string};
        use futures::StreamExt;
        let flag = format!("full_push.v1.{user_id}");
        let set = |v: &Value| !v.is_null();
        if self
            .sync_store
            .sync_state(&flag)
            .await?
            .is_some_and(|v| set(&v))
        {
            return Ok(0);
        }
        // Everything queued now is in the export that follows.
        let cap = self
            .sync_store
            .outbox(u32::MAX)
            .await?
            .iter()
            .map(|e| e.seq)
            .max()
            .unwrap_or(0);
        let data = self.sync_store.export_all().await?;
        let mut sent = 0u32;
        // table -> highest queue number its push covers
        let mut caps: HashMap<String, i64> = HashMap::new();
        // (table, key) of rows that were not sent: their queue entries stay
        let mut left_out: HashSet<(String, String)> = HashSet::new();
        for table in self.sync_store.synced_tables() {
            let marker_key = format!("{flag}.t.{table}");
            if let Some(m) = self.sync_store.sync_state(&marker_key).await?.filter(set) {
                caps.insert(
                    table.clone(),
                    m.get("cap").and_then(Value::as_i64).unwrap_or(0),
                );
                for k in m
                    .get("left_out")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                {
                    left_out.insert((table.clone(), k.to_string()));
                }
                continue;
            }
            let mut table_left: Vec<String> = Vec::new();
            let mut prepared: Vec<Value> = Vec::new();
            for r in data.tables.get(&table).into_iter().flatten() {
                if table == "plugin_settings" && crate::rest::is_plain_secret(r) {
                    table_left.push(row_key_string(&table, r));
                    continue;
                }
                prepared.push(r.clone());
            }
            if table == "playlists" {
                let done: Vec<Result<Value>> = futures::stream::iter(prepared)
                    .map(|mut row| async move {
                        self.prepare_playlist_cover(api, user_id, &mut row).await?;
                        Ok(row)
                    })
                    .buffer_unordered(COVER_PARALLEL)
                    .collect()
                    .await;
                prepared = done.into_iter().collect::<Result<Vec<_>>>()?;
            }
            // One request needs one set of columns.
            let mut groups: BTreeMap<Vec<String>, Vec<Value>> = BTreeMap::new();
            for mut row in prepared {
                if let Some(o) = row.as_object_mut() {
                    o.remove("server_updated_at");
                    o.insert("user_id".into(), json!(user_id));
                }
                let mut cols: Vec<String> = row
                    .as_object()
                    .map(|o| o.keys().cloned().collect())
                    .unwrap_or_default();
                cols.sort();
                groups.entry(cols).or_default().push(row);
            }
            for (_, group) in groups {
                for chunk in group.chunks(500) {
                    let ignore = table == "play_events";
                    let verdicts = api.post_rows_isolating(&table, chunk, ignore).await?;
                    self.note_progress();
                    for (row, v) in chunk.iter().zip(verdicts) {
                        match v {
                            None => sent += 1,
                            Some(msg) => {
                                tracing::warn!(table = %table, error = %msg, "first upload: the server refused a row");
                                table_left.push(row_key_string(&table, row));
                            }
                        }
                    }
                }
            }
            self.sync_store
                .set_sync_state(&marker_key, &json!({"cap": cap, "left_out": table_left}))
                .await?;
            caps.insert(table.clone(), cap);
            for k in table_left {
                left_out.insert((table.clone(), k));
            }
        }
        // The queue entries this push covered are done; later ones stay.
        let covered: Vec<i64> = self
            .sync_store
            .outbox(u32::MAX)
            .await?
            .iter()
            .filter(|e| {
                caps.get(&e.table_name).is_some_and(|c| e.seq <= *c)
                    && !left_out.contains(&(e.table_name.clone(), {
                        let mut key = serde_json::Map::new();
                        for c in key_cols(&e.table_name) {
                            if let Some(v) = e.row_key.get(*c) {
                                key.insert((*c).to_string(), v.clone());
                            }
                        }
                        row_key_string(&e.table_name, &Value::Object(key))
                    }))
            })
            .map(|e| e.seq)
            .collect();
        self.sync_store.ack_outbox(&covered).await?;
        self.sync_store
            .set_sync_state(&flag, &json!(now_ms()))
            .await?;
        tracing::info!(rows = sent, "first upload of everything finished");
        Ok(sent)
    }

    /// The next round uploads everything this phone holds to `user_id` again.
    pub(crate) async fn send_everything_again(&self, user_id: &str) -> Result<()> {
        let flag = format!("full_push.v1.{user_id}");
        for table in self.sync_store.synced_tables() {
            let marker = format!("{flag}.t.{table}");
            self.sync_store
                .set_sync_state(&marker, &Value::Null)
                .await?;
        }
        self.sync_store.set_sync_state(&flag, &Value::Null).await
    }
}
