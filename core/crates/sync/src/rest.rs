//! PostgREST: upload the outbox, pull changes.

use crate::auth::{net_error, status_error};
use crate::engine::SupabaseSync;
use crate::*;
use chrono::{DateTime, Duration, SecondsFormat, Utc};
use reqwest::{Method, RequestBuilder, StatusCode};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

/// Rows that failed this often stay in the outbox but are skipped.
pub(crate) const MAX_ATTEMPTS: u32 = 10;
const PAGE: usize = 1000;
const OVERLAP_SECS: i64 = 60;

/// Primary-key columns (after `user_id`) per table, as in the Supabase schema.
const KEY_COLS: &[(&str, &[&str])] = &[
    ("devices", &["id"]),
    ("artists", &["id"]),
    ("albums", &["id"]),
    ("tracks", &["id"]),
    (
        "provider_links",
        &["entity_type", "plugin_id", "provider_ref"],
    ),
    ("overrides", &["entity_type", "entity_id", "field"]),
    ("stream_picks", &["track_id"]),
    ("likes", &["track_id"]),
    ("saved_albums", &["album_id"]),
    ("followed_artists", &["artist_id"]),
    ("hidden", &["entity_type", "entity_id"]),
    ("folders", &["id"]),
    ("playlists", &["id"]),
    ("playlist_items", &["id"]),
    ("pins", &["entity_type", "entity_id"]),
    ("play_events", &["id"]),
    ("playback_state", &["id"]),
    ("repos", &["url"]),
    ("plugins", &["id"]),
    ("plugin_settings", &["plugin_id", "key"]),
    ("settings", &["key"]),
    ("snapshots", &["id"]),
];

pub(crate) fn key_cols(table: &str) -> &'static [&'static str] {
    KEY_COLS
        .iter()
        .find(|(t, _)| *t == table)
        .map(|(_, k)| *k)
        .unwrap_or(&["id"])
}

/// A request builder for one signed-in (or signed-out) session.
#[derive(Clone)]
pub(crate) struct Api {
    pub http: reqwest::Client,
    pub base: String,
    pub key: String,
    pub token: Option<String>,
}

impl Api {
    pub fn new(http: &reqwest::Client, cfg: &SupabaseConfig, token: Option<String>) -> Self {
        Api {
            http: http.clone(),
            base: cfg.url.clone(),
            key: cfg.anon_key.clone(),
            token,
        }
    }

    /// The publishable key goes only in `apikey`; the bearer is the user's token.
    pub fn request(&self, m: Method, path: &str) -> RequestBuilder {
        let mut rb = self
            .http
            .request(m, format!("{}{}", self.base, path))
            .header("apikey", &self.key);
        if let Some(t) = &self.token {
            rb = rb.bearer_auth(t);
        }
        rb
    }

    pub async fn send(rb: RequestBuilder) -> Result<(StatusCode, String)> {
        let resp = rb.send().await.map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        Ok((status, text))
    }

    /// POST rows with an upsert preference. `Ok(None)` = accepted,
    /// `Ok(Some(msg))` = the server rejected these rows (4xx, row problem).
    pub async fn post_rows(
        &self,
        table: &str,
        rows: &[Value],
        ignore_duplicates: bool,
    ) -> Result<Option<String>> {
        let mut conflict = String::from("user_id");
        for c in key_cols(table) {
            conflict.push(',');
            conflict.push_str(c);
        }
        let resolution = if ignore_duplicates {
            "resolution=ignore-duplicates,return=minimal"
        } else {
            "resolution=merge-duplicates,return=minimal"
        };
        let rb = self
            .request(Method::POST, &format!("/rest/v1/{table}"))
            .query(&[("on_conflict", conflict.as_str())])
            .header("Prefer", resolution)
            .json(rows);
        let (status, text) = Self::send(rb).await?;
        if status.is_success() {
            Ok(None)
        } else if status == StatusCode::UNAUTHORIZED || status.is_server_error() {
            Err(status_error(status, &text))
        } else if status.is_client_error() && status != StatusCode::TOO_MANY_REQUESTS {
            let e = status_error(status, &text);
            Ok(Some(e.to_string()))
        } else {
            Err(status_error(status, &text))
        }
    }

    /// GET rows as JSON objects.
    pub async fn get_rows(&self, table: &str, query: &[(&str, String)]) -> Result<Vec<Value>> {
        let rb = self
            .request(Method::GET, &format!("/rest/v1/{table}"))
            .query(query);
        let (status, text) = Self::send(rb).await?;
        if !status.is_success() {
            return Err(status_error(status, &text));
        }
        serde_json::from_str::<Vec<Value>>(&text)
            .map_err(|_| SereneError::Network("the server's rows were not JSON".into()))
    }
}

/// Does this secret row carry something shaped like an `EncryptedBlob`?
fn is_encrypted_shape(v: &Value) -> bool {
    let parsed;
    let v = match v {
        Value::String(s) => match serde_json::from_str::<Value>(s) {
            Ok(p) => {
                parsed = p;
                &parsed
            }
            Err(_) => return false,
        },
        other => other,
    };
    v.get("nonce").is_some_and(Value::is_string) && v.get("ct").is_some_and(Value::is_string)
}

fn truthy(v: Option<&Value>) -> bool {
    match v {
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0) != 0,
        _ => false,
    }
}

/// What one upload pass did.
#[derive(Debug, Default)]
pub(crate) struct UploadResult {
    pub uploaded: u32,
    /// Rows that failed in this pass (they stay in the outbox).
    pub failed: u32,
    pub tables: BTreeSet<String>,
}

/// What one table pull did.
#[derive(Debug, Default, Clone, Copy)]
pub(crate) struct TablePull {
    pub fetched: u32,
    pub applied: u32,
    pub skipped: u32,
}

struct Fetched {
    table: String,
    rows: Vec<Value>,
    newest: Option<String>,
}

struct Prepared {
    seq: i64,
    row: Value,
}

#[derive(PartialEq, Eq, PartialOrd, Ord)]
struct GroupKey {
    table: String,
    ignore_duplicates: bool,
    columns: Vec<String>,
}

fn strip_server_columns(row: &mut Value) {
    if let Some(o) = row.as_object_mut() {
        o.remove("user_id");
        o.remove("server_updated_at");
    }
}

fn parse_ts(s: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(s).ok().map(|d| d.to_utc())
}

impl SupabaseSync {
    /// Drain the outbox. Network trouble, 401 and 5xx abort with `Err` and keep
    /// every row; 4xx rejections are isolated row by row.
    pub(crate) async fn upload_outbox(&self, api: &Api, user_id: &str) -> Result<UploadResult> {
        let mut res = UploadResult::default();
        let mut skip: HashSet<i64> = HashSet::new();
        loop {
            let entries = self.sync_store.outbox(500).await?;
            let eligible: Vec<OutboxEntry> = entries
                .into_iter()
                .filter(|e| e.attempts < MAX_ATTEMPTS && !skip.contains(&e.seq))
                .collect();
            if eligible.is_empty() {
                break;
            }
            let mut groups: BTreeMap<GroupKey, Vec<Prepared>> = BTreeMap::new();
            for e in eligible {
                let Some(obj) = e.payload.as_object() else {
                    self.sync_store
                        .fail_outbox(e.seq, "payload is not an object")
                        .await?;
                    skip.insert(e.seq);
                    res.failed += 1;
                    continue;
                };
                if e.table_name == "plugin_settings"
                    && truthy(obj.get("is_secret"))
                    && !obj
                        .get("value_json")
                        .or_else(|| obj.get("value"))
                        .is_some_and(is_encrypted_shape)
                {
                    self.sync_store
                        .fail_outbox(e.seq, "secret not encrypted")
                        .await?;
                    skip.insert(e.seq);
                    res.failed += 1;
                    continue;
                }
                let mut row = e.payload.clone();
                strip_server_columns(&mut row);
                if let Some(o) = row.as_object_mut() {
                    o.insert("user_id".into(), json!(user_id));
                }
                let mut columns: Vec<String> = row
                    .as_object()
                    .map(|o| o.keys().cloned().collect())
                    .unwrap_or_default();
                columns.sort();
                let key = GroupKey {
                    table: e.table_name.clone(),
                    ignore_duplicates: e.op == OutboxOp::Insert,
                    columns,
                };
                groups
                    .entry(key)
                    .or_default()
                    .push(Prepared { seq: e.seq, row });
            }

            let mut progressed = false;
            for (gk, items) in groups {
                // Two changes to one row in one request would clash: keep the last.
                let (rows, seqs_by_row) = dedupe(&gk.table, items);
                let all_seqs: Vec<i64> = seqs_by_row.iter().flatten().copied().collect();
                match api
                    .post_rows(&gk.table, &rows, gk.ignore_duplicates)
                    .await?
                {
                    None => {
                        self.sync_store.ack_outbox(&all_seqs).await?;
                        res.uploaded += rows.len() as u32;
                        res.tables.insert(gk.table.clone());
                        progressed = true;
                    }
                    Some(msg) if rows.len() == 1 => {
                        for s in &all_seqs {
                            self.sync_store.fail_outbox(*s, &msg).await?;
                            skip.insert(*s);
                        }
                        res.failed += 1;
                    }
                    Some(_) => {
                        // Find the bad rows one at a time.
                        for (row, seqs) in rows.iter().zip(seqs_by_row.iter()) {
                            match api
                                .post_rows(
                                    &gk.table,
                                    std::slice::from_ref(row),
                                    gk.ignore_duplicates,
                                )
                                .await?
                            {
                                None => {
                                    self.sync_store.ack_outbox(seqs).await?;
                                    res.uploaded += 1;
                                    res.tables.insert(gk.table.clone());
                                    progressed = true;
                                }
                                Some(msg) => {
                                    for s in seqs {
                                        self.sync_store.fail_outbox(*s, &msg).await?;
                                        skip.insert(*s);
                                    }
                                    res.failed += 1;
                                }
                            }
                        }
                    }
                }
            }
            let remaining = self.sync_store.outbox_len().await?;
            self.set_pending(remaining);
            self.emit(SyncEvent::Uploaded {
                rows: res.uploaded,
                remaining,
            });
            if !progressed {
                break;
            }
        }
        let remaining = self.sync_store.outbox_len().await?;
        self.set_pending(remaining);
        Ok(res)
    }

    /// Download one table's changed rows (no local writes).
    /// `ignore_cursor` re-reads everything (restore).
    async fn fetch_table(&self, api: &Api, table: &str, ignore_cursor: bool) -> Result<Fetched> {
        let state_key = format!("{PULL_CURSOR_PREFIX}{table}");
        let cursor: Option<String> = if ignore_cursor {
            None
        } else {
            self.sync_store
                .sync_state(&state_key)
                .await?
                .and_then(|v| v.as_str().map(str::to_string))
        };
        let since = cursor.as_deref().and_then(parse_ts).map(|d| {
            (d - Duration::seconds(OVERLAP_SECS)).to_rfc3339_opts(SecondsFormat::Micros, true)
        });
        let mut order = String::from("server_updated_at.asc");
        for c in key_cols(table) {
            order.push(',');
            order.push_str(c);
            order.push_str(".asc");
        }
        let mut newest: Option<(DateTime<Utc>, String)> = cursor
            .as_deref()
            .and_then(|c| parse_ts(c).map(|d| (d, c.to_string())));
        let mut all = Vec::new();
        let mut offset = 0usize;
        loop {
            let mut q: Vec<(&str, String)> = vec![
                ("select", "*".into()),
                ("order", order.clone()),
                ("limit", PAGE.to_string()),
                ("offset", offset.to_string()),
            ];
            if let Some(s) = &since {
                q.push(("server_updated_at", format!("gt.{s}")));
            }
            let rows = api.get_rows(table, &q).await?;
            let n = rows.len();
            for mut r in rows {
                if let Some(ts) = r.get("server_updated_at").and_then(Value::as_str) {
                    if let Some(d) = parse_ts(ts) {
                        if newest.as_ref().is_none_or(|(n, _)| d > *n) {
                            newest = Some((d, ts.to_string()));
                        }
                    }
                }
                strip_server_columns(&mut r);
                all.push(r);
            }
            if n < PAGE {
                break;
            }
            offset += n;
        }
        Ok(Fetched {
            table: table.to_string(),
            rows: all,
            newest: newest.map(|(_, raw)| raw),
        })
    }

    /// Apply downloaded rows and move the table's cursor.
    async fn apply_fetched(&self, f: Fetched) -> Result<TablePull> {
        let mut out = TablePull {
            fetched: f.rows.len() as u32,
            ..Default::default()
        };
        if !f.rows.is_empty() {
            let (a, s) = self.apply_rows(&f.table, &f.rows).await?;
            out.applied = a;
            out.skipped = s;
        }
        if let Some(raw) = f.newest {
            self.sync_store
                .set_sync_state(&format!("{PULL_CURSOR_PREFIX}{}", f.table), &json!(raw))
                .await?;
        }
        Ok(out)
    }

    /// Apply a batch; if the batch is refused, apply row by row and skip bad ones.
    pub(crate) async fn apply_rows(&self, table: &str, rows: &[Value]) -> Result<(u32, u32)> {
        match self.sync_store.apply_remote(table, rows).await {
            Ok(r) => Ok(r),
            Err(batch_err) => {
                tracing::warn!(table, error = %batch_err, "batch apply failed, trying row by row");
                let (mut a, mut s) = (0, 0);
                let mut bad = 0;
                for r in rows {
                    match self
                        .sync_store
                        .apply_remote(table, std::slice::from_ref(r))
                        .await
                    {
                        Ok((x, y)) => {
                            a += x;
                            s += y;
                        }
                        Err(e) => {
                            bad += 1;
                            tracing::warn!(table, error = %e, "skipped a remote row");
                        }
                    }
                }
                if bad == rows.len() {
                    return Err(batch_err);
                }
                Ok((a, s))
            }
        }
    }

    /// Pull every synced table. Downloads run a few at a time; rows are
    /// applied in table order (foreign keys). Returns per-table counts.
    pub(crate) async fn pull_all(
        &self,
        api: &Api,
        ignore_cursor: bool,
    ) -> Result<Vec<(String, TablePull)>> {
        use futures::StreamExt;
        let tables = self.sync_store.synced_tables();
        let total = tables.len().max(1) as f32;
        let mut fetched: Vec<Result<Fetched>> = futures::stream::iter(tables.iter().cloned())
            .map(|t| async move { self.fetch_table(api, &t, ignore_cursor).await })
            .buffered(6)
            .collect()
            .await;
        let mut out = Vec::new();
        let mut changed: Vec<String> = Vec::new();
        let mut rows = 0;
        for (i, f) in fetched.drain(..).enumerate() {
            let f = f?;
            let t = f.table.clone();
            let p = self.apply_fetched(f).await?;
            if p.applied > 0 {
                changed.push(t.clone());
                rows += p.applied;
            }
            if ignore_cursor {
                self.emit(SyncEvent::Progress {
                    label: format!("Downloading {t}"),
                    fraction: (i + 1) as f32 / total,
                });
            }
            out.push((t, p));
        }
        if rows > 0 {
            self.emit(SyncEvent::RemoteChanges {
                tables: changed,
                rows,
            });
        }
        Ok(out)
    }
}

/// Keep the last row per primary key; return rows and, per row, every outbox seq it covers.
fn dedupe(table: &str, items: Vec<Prepared>) -> (Vec<Value>, Vec<Vec<i64>>) {
    let cols = key_cols(table);
    let mut index: HashMap<String, usize> = HashMap::new();
    let mut rows: Vec<Value> = Vec::new();
    let mut seqs: Vec<Vec<i64>> = Vec::new();
    for it in items {
        let key = cols
            .iter()
            .map(|c| it.row.get(*c).map(Value::to_string).unwrap_or_default())
            .collect::<Vec<_>>()
            .join("\u{1f}");
        match index.get(&key) {
            Some(&i) => {
                rows[i] = it.row;
                seqs[i].push(it.seq);
            }
            None => {
                index.insert(key, rows.len());
                rows.push(it.row);
                seqs.push(vec![it.seq]);
            }
        }
    }
    (rows, seqs)
}
