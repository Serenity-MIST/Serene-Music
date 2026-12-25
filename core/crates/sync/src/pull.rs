//! Downloading from the server: many pages at once, saved as they arrive.
//!
//! A new device has a whole library to fetch. The pages of all tables are
//! downloaded a few at a time and saved in an order that keeps foreign keys
//! happy: playlists first, then their songs, then the rest, and the play
//! history (usually the biggest) last. Every saved page is remembered, so a
//! download that breaks off carries on where it stopped.

use crate::engine::SupabaseSync;
use crate::rest::{Api, TablePull, key_cols, parse_ts, strip_server_columns};
use crate::*;
use chrono::{Duration, SecondsFormat};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::sync::atomic::Ordering::SeqCst;

pub(crate) const PAGE: usize = 1000;
/// Pages downloaded at the same time.
const PARALLEL: usize = 8;
const OVERLAP_SECS: i64 = 60;
/// How far a broken-off download of a table got.
pub(crate) const PART_PREFIX: &str = "pull.part.";
/// Most ids asked for in one request (they go in the address).
const IDS: usize = 80;

/// A download of one table that needs more than one page.
///
/// Its pages are in the order of the key, not of the change time: a row that
/// changes meanwhile then keeps its place and no other row slips past
/// between two pages. Whatever changed after `ceiling` comes next round.
#[derive(Debug, Clone, Serialize, Deserialize)]
struct Part {
    since: Option<String>,
    /// The newest change on the server when the download began.
    ceiling: String,
    /// Rows asked for and saved so far.
    next: usize,
    total: usize,
    /// Merged rows: they may point at a row of a later page, so they are
    /// saved with the last one.
    held: Vec<Value>,
    /// False once too many rows were refused: the cursor then stays.
    kept: bool,
}

struct Page {
    rows: Vec<Value>,
    /// The newest change time among them.
    newest: Option<String>,
    /// As many rows as a page holds: there may be more after it.
    full: bool,
}

enum Work {
    /// Everything there is, in one page.
    Whole(Page),
    Parts(Part),
}

/// Lower is saved first. Within one rank the store's own order holds.
fn rank(table: &str) -> u8 {
    match table {
        "settings" | "devices" | "folders" | "playlists" => 0,
        "artists" | "albums" | "tracks" | "likes" | "playlist_items" => 1,
        "play_events" => 3,
        _ => 2,
    }
}

fn page_of(table: &str, raw: Vec<Value>) -> Page {
    let mut newest: Option<(chrono::DateTime<chrono::Utc>, String)> = None;
    let mut rows = Vec::with_capacity(raw.len());
    let full = raw.len() >= PAGE;
    for mut r in raw {
        if let Some(ts) = r.get("server_updated_at").and_then(Value::as_str) {
            if let Some(d) = parse_ts(ts) {
                if newest.as_ref().is_none_or(|(n, _)| d > *n) {
                    newest = Some((d, ts.to_string()));
                }
            }
        }
        strip_server_columns(&mut r);
        if !crate::live::is_live(table, &r) {
            rows.push(r);
        }
    }
    Page {
        rows,
        newest: newest.map(|(_, raw)| raw),
        full,
    }
}

fn is_merged(row: &Value) -> bool {
    row.get("merged_into").is_some_and(|v| !v.is_null())
}

/// Clears the mark however the download ends.
struct Filling<'a>(&'a SupabaseSync);

impl Drop for Filling<'_> {
    fn drop(&mut self) {
        self.0.filling.store(false, SeqCst);
        self.0.hurried.lock().clear();
    }
}

impl SupabaseSync {
    fn page_query(table: &str, since: Option<&str>, offset: usize) -> Vec<(&'static str, String)> {
        let order: Vec<String> = key_cols(table).iter().map(|c| format!("{c}.asc")).collect();
        let mut q = vec![
            ("select", "*".into()),
            ("order", order.join(",")),
            ("limit", PAGE.to_string()),
            ("offset", offset.to_string()),
        ];
        if let Some(s) = since {
            q.push(("server_updated_at", format!("gt.{s}")));
        }
        q
    }

    /// Look at one table: its rows when they fit in a page, else what there
    /// is to download. `from_start` re-reads everything (restore).
    async fn look(&self, api: &Api, table: &str, from_start: bool) -> Result<Work> {
        let state = |k: String| async move { self.sync_store.sync_state(&k).await };
        let cursor = if from_start {
            None
        } else {
            state(format!("{PULL_CURSOR_PREFIX}{table}")).await?
        };
        let since = cursor
            .as_ref()
            .and_then(Value::as_str)
            .and_then(parse_ts)
            .map(|d| {
                (d - Duration::seconds(OVERLAP_SECS)).to_rfc3339_opts(SecondsFormat::Micros, true)
            });
        if !from_start {
            let part = state(format!("{PART_PREFIX}{table}")).await?;
            if let Some(p) = part.and_then(|v| serde_json::from_value::<Part>(v).ok()) {
                if p.since == since {
                    tracing::info!(
                        table,
                        done = p.next,
                        of = p.total,
                        "carrying on with a download"
                    );
                    return Ok(Work::Parts(p));
                }
            }
        }
        let q = Self::page_query(table, since.as_deref(), 0);
        let (rows, total) = api.get_rows_counted(table, &q).await?;
        if rows.len() < PAGE || total == Some(rows.len()) {
            return Ok(Work::Whole(page_of(table, rows)));
        }
        // Asked before the first page is read (again), so nothing that
        // changes from now on is missed.
        let newest = api
            .get_rows(
                table,
                &[
                    ("select", "server_updated_at".into()),
                    ("order", "server_updated_at.desc".into()),
                    ("limit", "1".into()),
                ],
            )
            .await?;
        let ceiling = newest
            .first()
            .and_then(|r| r["server_updated_at"].as_str())
            .ok_or_else(|| SereneError::Network("the server's rows have no time".into()))?;
        let total = match total {
            Some(n) => n,
            // The server doesn't count: find the end page by page.
            None => {
                let mut n = PAGE;
                loop {
                    let q = Self::page_query(table, since.as_deref(), n);
                    let got = api.get_rows(table, &q).await?.len();
                    n += got;
                    if got < PAGE {
                        break n;
                    }
                }
            }
        };
        Ok(Work::Parts(Part {
            since,
            ceiling: ceiling.to_string(),
            next: 0,
            total,
            held: Vec::new(),
            kept: true,
        }))
    }

    /// Save downloaded rows. Rows the store refuses are parked (see
    /// `park_rows`). False when there were too many to keep, so the cursor
    /// must stay and they come again.
    async fn save_rows(&self, table: &str, rows: &[Value], out: &mut TablePull) -> Result<bool> {
        out.fetched += rows.len() as u32;
        let mut kept = true;
        if !rows.is_empty() {
            let rows = self.localise_if_playlists(table, rows).await;
            let r = self.apply_bisect(table, &rows).await;
            // A parked row that just arrived again and went in is no longer parked.
            self.unpark_saved(table, &rows, &r.bad).await?;
            out.applied += r.applied;
            out.skipped += r.skipped;
            if !r.bad.is_empty() {
                out.parked += r.bad.len() as u32;
                if r.overflow {
                    kept = false;
                    tracing::warn!(
                        table,
                        "many rows could not be saved; they will be fetched again"
                    );
                } else {
                    let bad: Vec<Value> = r.bad.iter().map(|i| rows[*i].clone()).collect();
                    kept = self.park_rows(table, bad).await?;
                }
            }
        }
        self.note_progress();
        Ok(kept)
    }

    async fn set_cursor(&self, table: &str, to: &str) -> Result<()> {
        self.sync_store
            .set_sync_state(&format!("{PULL_CURSOR_PREFIX}{table}"), &json!(to))
            .await
    }

    /// Forget how far a download got (another account signed in).
    pub(crate) async fn forget_part(&self, table: &str) -> Result<()> {
        self.sync_store
            .set_sync_state(&format!("{PART_PREFIX}{table}"), &Value::Null)
            .await
    }

    /// Pull every synced table. Returns per-table counts.
    pub(crate) async fn pull_all(
        &self,
        api: &Api,
        from_start: bool,
    ) -> Result<Vec<(String, TablePull)>> {
        let tables = self.sync_store.synced_tables();
        self.pull_tables(api, tables, from_start).await
    }

    /// Pull just these tables. An error keeps what was saved before it.
    pub(crate) async fn pull_tables(
        &self,
        api: &Api,
        mut tables: Vec<String>,
        from_start: bool,
    ) -> Result<Vec<(String, TablePull)>> {
        use futures::StreamExt;
        tables.sort_by_key(|t| rank(t));
        let looked: Vec<Result<Work>> = futures::stream::iter(tables.clone())
            .map(|t| async move { self.look(api, &t, from_start).await })
            .buffered(PARALLEL)
            .collect()
            .await;
        let mut failed = None;
        let mut work = Vec::new();
        for (t, w) in tables.iter().zip(looked) {
            match w {
                Ok(w) => work.push((t.as_str(), w)),
                Err(e) => {
                    failed = Some(e);
                    break;
                }
            }
        }

        // Every page still to fetch, in the order they are saved.
        let mut jobs: Vec<(String, Option<String>, usize)> = Vec::new();
        let (mut done, mut total) = (0usize, 0usize);
        for (t, w) in &work {
            if let Work::Parts(p) = w {
                done += p.next.min(p.total);
                total += p.total;
                for offset in (p.next..p.total).step_by(PAGE) {
                    jobs.push((t.to_string(), p.since.clone(), offset));
                }
            }
        }
        let filling = (total > 0).then(|| {
            self.filling.store(true, SeqCst);
            Filling(self)
        });
        let mut pages = futures::stream::iter(jobs)
            .map(|(t, since, offset)| async move {
                let q = Self::page_query(&t, since.as_deref(), offset);
                Ok::<_, SereneError>(page_of(&t, api.get_rows(&t, &q).await?))
            })
            .buffered(PARALLEL);

        let mut out = Vec::new();
        for (t, w) in work {
            let mut pull = TablePull::default();
            // Rows parked by earlier rounds get another try first.
            let (applied, skipped) = self.retry_parked(t).await?;
            pull.applied += applied;
            pull.skipped += skipped;
            match w {
                Work::Whole(page) => {
                    let kept = self.save_rows(t, &page.rows, &mut pull).await?;
                    if let (true, Some(newest)) = (kept, page.newest) {
                        self.set_cursor(t, &newest).await?;
                    }
                }
                Work::Parts(mut p) => {
                    while p.next < p.total {
                        let mut page = pages
                            .next()
                            .await
                            .ok_or_else(|| SereneError::Other("a page is missing".into()))??;
                        let last = p.next + PAGE >= p.total;
                        // Rows added meanwhile push others past the counted end.
                        let mut offset = p.next + PAGE;
                        while last && page.full {
                            let q = Self::page_query(t, p.since.as_deref(), offset);
                            let more = page_of(t, api.get_rows(t, &q).await?);
                            page.rows.extend(more.rows);
                            page.full = more.full;
                            offset += PAGE;
                        }
                        let (mut later, mut rows) = page
                            .rows
                            .into_iter()
                            .partition::<Vec<_>, _>(|r| !last && is_merged(r));
                        if last {
                            rows.append(&mut p.held);
                        }
                        p.held.append(&mut later);
                        p.kept &= self.save_rows(t, &rows, &mut pull).await?;
                        done += PAGE.min(p.total - p.next);
                        p.next += PAGE;
                        self.sync_store
                            .set_sync_state(&format!("{PART_PREFIX}{t}"), &json!(p))
                            .await?;
                        self.emit(SyncEvent::Progress {
                            label: match t {
                                "play_events" => "Getting your play history".into(),
                                _ => "Getting your library".into(),
                            },
                            fraction: done as f32 / total as f32,
                        });
                        // A playlist fills up on screen while it comes in.
                        if t == "playlist_items" && !last {
                            self.tell_changed(t, pull.applied);
                        }
                    }
                    if p.kept {
                        self.set_cursor(t, &p.ceiling).await?;
                    }
                    self.forget_part(t).await?;
                }
            }
            if t == "playlist_items" {
                self.filling.store(false, SeqCst);
            }
            self.tell_changed(t, pull.applied);
            out.push((t.to_string(), pull));
        }
        drop(filling);
        match failed {
            Some(e) => Err(e),
            None => Ok(out),
        }
    }

    fn tell_changed(&self, table: &str, rows: u32) {
        if rows > 0 {
            self.emit(SyncEvent::RemoteChanges {
                tables: vec![table.to_string()],
                rows,
            });
        }
    }

    /// A playlist was opened while the library is still coming in: fetch its
    /// songs now, ahead of everything else. Does nothing at other times, and
    /// once per playlist. The normal download brings the same rows again,
    /// which changes nothing.
    pub async fn hurry_playlist(&self, id: &str) -> Result<()> {
        if !self.filling.load(SeqCst) || !self.hurried.lock().insert(id.to_string()) {
            return Ok(());
        }
        let r = self.fetch_playlist(id).await;
        if r.is_err() {
            self.hurried.lock().remove(id);
        }
        r
    }

    async fn fetch_playlist(&self, id: &str) -> Result<()> {
        let began = std::time::Instant::now();
        let (api, _) = self.connect().await?;
        let mut items = Vec::new();
        loop {
            let mut q = Self::page_query("playlist_items", None, items.len());
            q.push(("playlist_id", format!("eq.{id}")));
            let rows = api.get_rows("playlist_items", &q).await?;
            let n = rows.len();
            items.extend(rows);
            if n < PAGE {
                break;
            }
        }
        let text = |r: &Value, c: &str| r[c].as_str().map(str::to_string);
        let songs = self
            .rows_by_id(
                &api,
                "tracks",
                items.iter().filter_map(|r| text(r, "track_id")),
            )
            .await?;
        let albums = self
            .rows_by_id(
                &api,
                "albums",
                songs.iter().filter_map(|r| text(r, "album_id")),
            )
            .await?;
        let artists = songs.iter().chain(&albums).flat_map(|r| {
            let list = r["artists_json"].as_array().cloned().unwrap_or_default();
            list.into_iter().filter_map(|a| {
                let id = a.as_str().or_else(|| a["artist_id"].as_str());
                id.map(str::to_string)
            })
        });
        let artists = self.rows_by_id(&api, "artists", artists).await?;
        let n = items.len();
        for (table, rows) in [
            ("artists", artists),
            ("albums", albums),
            ("tracks", songs),
            ("playlist_items", items),
        ] {
            let rows = page_of(table, rows).rows;
            // A row that can't go in yet comes with the normal download.
            let r = self.apply_bisect(table, &rows).await;
            self.tell_changed(table, r.applied);
        }
        tracing::info!(
            songs = n,
            ms = began.elapsed().as_millis() as u64,
            "an opened playlist was fetched first"
        );
        Ok(())
    }

    async fn rows_by_id(
        &self,
        api: &Api,
        table: &str,
        ids: impl Iterator<Item = String>,
    ) -> Result<Vec<Value>> {
        use futures::{StreamExt, TryStreamExt};
        let ids: Vec<String> = ids
            .collect::<std::collections::BTreeSet<_>>()
            .into_iter()
            .collect();
        let some: Vec<Vec<String>> = ids.chunks(IDS).map(<[String]>::to_vec).collect();
        let got: Vec<Vec<Value>> = futures::stream::iter(some)
            .map(|some| async move {
                let quoted: Vec<String> = some.iter().map(|i| format!("\"{i}\"")).collect();
                let mut q = Self::page_query(table, None, 0);
                q.push(("id", format!("in.({})", quoted.join(","))));
                api.get_rows(table, &q).await
            })
            .buffered(PARALLEL)
            .try_collect()
            .await?;
        Ok(got.into_iter().flatten().collect())
    }
}
