//! PostgREST: upload the outbox, pull changes.

use crate::auth::{net_error, status_error};
use crate::engine::SupabaseSync;
use crate::*;
use chrono::{DateTime, Utc};
use reqwest::{Method, RequestBuilder, StatusCode};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

/// Rows that failed this often stay in the outbox but are skipped.
pub(crate) const MAX_ATTEMPTS: u32 = 10;
/// Cover pictures moved at the same time.
pub(crate) const COVER_PARALLEL: usize = 4;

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
        let filled: Vec<Value>;
        let rows = if table == "plugins" {
            filled = rows
                .iter()
                .cloned()
                .map(fill_plugin_server_columns)
                .collect();
            &filled[..]
        } else {
            rows
        };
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

    /// POST rows; when the server refuses the batch, split it in halves until
    /// the bad rows are alone. One entry per row: `None` = accepted,
    /// `Some(msg)` = refused. Network trouble, 401 and 5xx abort with `Err`.
    pub async fn post_rows_isolating(
        &self,
        table: &str,
        rows: &[Value],
        ignore_duplicates: bool,
    ) -> Result<Vec<Option<String>>> {
        let mut out: Vec<Option<String>> = vec![None; rows.len()];
        let mut stack = vec![(0usize, rows.len())];
        while let Some((lo, hi)) = stack.pop() {
            if lo >= hi {
                continue;
            }
            match self
                .post_rows(table, &rows[lo..hi], ignore_duplicates)
                .await?
            {
                None => {}
                Some(msg) if hi - lo == 1 => out[lo] = Some(msg),
                Some(_) => {
                    let mid = lo + (hi - lo) / 2;
                    stack.push((mid, hi));
                    stack.push((lo, mid));
                }
            }
        }
        Ok(out)
    }

    /// GET rows as JSON objects.
    pub async fn get_rows(&self, table: &str, query: &[(&str, String)]) -> Result<Vec<Value>> {
        let rb = self
            .request(Method::GET, &format!("/rest/v1/{table}"))
            .query(query);
        let (status, text) = Self::send(rb).await?;
        rows_of(status, &text)
    }

    /// [`Api::get_rows`], plus how many rows match in all (`None` when the
    /// server doesn't say).
    pub async fn get_rows_counted(
        &self,
        table: &str,
        query: &[(&str, String)],
    ) -> Result<(Vec<Value>, Option<usize>)> {
        let resp = self
            .request(Method::GET, &format!("/rest/v1/{table}"))
            .query(query)
            .header("Prefer", "count=exact")
            .send()
            .await
            .map_err(net_error)?;
        // `Content-Range: 0-999/34063`
        let total = resp
            .headers()
            .get("content-range")
            .and_then(|v| v.to_str().ok()?.rsplit('/').next()?.parse().ok());
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        Ok((rows_of(status, &text)?, total))
    }
}

fn rows_of(status: StatusCode, text: &str) -> Result<Vec<Value>> {
    if !status.is_success() {
        return Err(status_error(status, text));
    }
    serde_json::from_str::<Vec<Value>>(text)
        .map_err(|_| SereneError::Network("the server's rows were not JSON".into()))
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

/// A secret plugin setting that is not encrypted (never uploaded).
pub(crate) fn is_plain_secret(row: &Value) -> bool {
    truthy(row.get("is_secret"))
        && !row
            .get("value_json")
            .or_else(|| row.get("value"))
            .is_some_and(is_encrypted_shape)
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
    /// Rows the store refused: parked for a retry (or left to be fetched again).
    pub parked: u32,
}

/// Most refused rows kept per table for a later retry.
const PARK_CAP: usize = 200;
/// A parked row that failed this many retries is given up on.
const PARK_TRIES: u64 = 5;
const RETRY_PREFIX: &str = "pull.retry.";

/// What applying a batch by halving did.
pub(crate) struct Bisected {
    pub applied: u32,
    pub skipped: u32,
    /// Indexes (into the batch) of rows the store refused.
    pub bad: Vec<usize>,
    first_err: Option<SereneError>,
    /// More than `PARK_CAP` rows were refused; the rest was not tried.
    pub overflow: bool,
}

/// The primary key of a wire row as one string (for matching rows).
pub(crate) fn row_key_string(table: &str, row: &Value) -> String {
    key_cols(table)
        .iter()
        .map(|c| row.get(*c).map(Value::to_string).unwrap_or_default())
        .collect::<Vec<_>>()
        .join("\u{1f}")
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

pub(crate) fn strip_server_columns(row: &mut Value) {
    if let Some(o) = row.as_object_mut() {
        o.remove("user_id");
        o.remove("server_updated_at");
    }
}

pub(crate) fn parse_ts(s: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(s).ok().map(|d| d.to_utc())
}

impl SupabaseSync {
    /// Drain the outbox. Network trouble, 401 and 5xx abort with `Err` and keep
    /// every row; 4xx rejections are isolated by halving the batch.
    pub(crate) async fn upload_outbox(
        &self,
        api: &Api,
        user_id: &str,
        revived: &HashSet<i64>,
    ) -> Result<UploadResult> {
        use futures::StreamExt;
        struct Staged {
            seq: i64,
            table: String,
            ignore_duplicates: bool,
            row: Value,
        }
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
            let mut staged: Vec<Staged> = Vec::new();
            for e in eligible {
                let Some(obj) = e.payload.as_object() else {
                    self.fail_change(e.seq, "payload is not an object").await?;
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
                    self.fail_change(e.seq, "secret not encrypted").await?;
                    skip.insert(e.seq);
                    res.failed += 1;
                    continue;
                }
                let mut row = e.payload.clone();
                strip_server_columns(&mut row);
                if let Some(o) = row.as_object_mut() {
                    o.insert("user_id".into(), json!(user_id));
                }
                staged.push(Staged {
                    seq: e.seq,
                    table: e.table_name.clone(),
                    ignore_duplicates: e.op == OutboxOp::Insert,
                    row,
                });
            }
            // Cover pictures go up four at a time.
            let covers: Vec<(usize, Value)> = staged
                .iter()
                .enumerate()
                .filter(|(_, s)| s.table == "playlists")
                .map(|(i, s)| (i, s.row.clone()))
                .collect();
            let prepared: Vec<Result<(usize, Value)>> = futures::stream::iter(covers)
                .map(|(i, mut row)| async move {
                    self.prepare_playlist_cover(api, user_id, &mut row).await?;
                    Ok((i, row))
                })
                .buffer_unordered(COVER_PARALLEL)
                .collect()
                .await;
            for p in prepared {
                let (i, row) = p?;
                staged[i].row = row;
            }
            let mut groups: BTreeMap<GroupKey, Vec<Prepared>> = BTreeMap::new();
            for s in staged {
                let mut columns: Vec<String> = s
                    .row
                    .as_object()
                    .map(|o| o.keys().cloned().collect())
                    .unwrap_or_default();
                columns.sort();
                let key = GroupKey {
                    table: s.table,
                    ignore_duplicates: s.ignore_duplicates,
                    columns,
                };
                groups.entry(key).or_default().push(Prepared {
                    seq: s.seq,
                    row: s.row,
                });
            }

            let mut progressed = false;
            for (gk, items) in groups {
                // Two changes to one row in one request would clash: keep the last.
                let (rows, seqs_by_row) = dedupe(&gk.table, items);
                let verdicts = api
                    .post_rows_isolating(&gk.table, &rows, gk.ignore_duplicates)
                    .await?;
                self.note_progress();
                for (verdict, seqs) in verdicts.iter().zip(seqs_by_row.iter()) {
                    match verdict {
                        None => {
                            self.sync_store.ack_outbox(seqs).await?;
                            res.uploaded += 1;
                            res.tables.insert(gk.table.clone());
                            progressed = true;
                        }
                        Some(msg) => {
                            for s in seqs {
                                self.fail_change(*s, msg).await?;
                                skip.insert(*s);
                            }
                            // A retry of a given-up change that fails again stays quiet.
                            if !seqs.iter().all(|s| revived.contains(s)) {
                                res.failed += 1;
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

    /// Count a refusal. An entry that is gone was replaced by a newer change
    /// while it was on its way, which is no reason to end the round.
    async fn fail_change(&self, seq: i64, why: &str) -> Result<()> {
        match self.sync_store.fail_outbox(seq, why).await {
            Err(SereneError::NotFound(_)) => Ok(()),
            r => r,
        }
    }

    pub(crate) async fn localise_if_playlists(&self, table: &str, rows: &[Value]) -> Vec<Value> {
        if table == "playlists" {
            self.localise_pulled_covers(rows).await
        } else {
            rows.to_vec()
        }
    }

    /// Apply a batch in one transaction; if it is refused, halve it until the
    /// bad rows are alone so the good ones go in with a few transactions.
    pub(crate) async fn apply_bisect(&self, table: &str, rows: &[Value]) -> Bisected {
        let mut r = Bisected {
            applied: 0,
            skipped: 0,
            bad: Vec::new(),
            first_err: None,
            overflow: false,
        };
        let mut stack = vec![(0usize, rows.len())];
        while let Some((lo, hi)) = stack.pop() {
            if lo >= hi {
                continue;
            }
            match self.sync_store.apply_remote(table, &rows[lo..hi]).await {
                Ok((a, s)) => {
                    r.applied += a;
                    r.skipped += s;
                }
                Err(e) if hi - lo == 1 => {
                    tracing::warn!(table, error = %e, "a remote row could not be saved");
                    r.first_err.get_or_insert(e);
                    r.bad.push(lo);
                    if r.bad.len() > PARK_CAP {
                        r.overflow = true;
                        break;
                    }
                }
                Err(e) => {
                    r.first_err.get_or_insert(e);
                    let mid = lo + (hi - lo) / 2;
                    stack.push((mid, hi));
                    stack.push((lo, mid));
                }
            }
        }
        r.bad.sort_unstable();
        r
    }

    /// Rows parked for `table`: `[{"row": .., "tries": n}]`.
    async fn parked_rows(&self, table: &str) -> Result<Vec<(Value, u64)>> {
        let v = self
            .sync_store
            .sync_state(&format!("{RETRY_PREFIX}{table}"))
            .await?;
        Ok(v.and_then(|v| v.as_array().cloned())
            .unwrap_or_default()
            .into_iter()
            .filter_map(|e| {
                let row = e.get("row")?.clone();
                let tries = e.get("tries").and_then(Value::as_u64).unwrap_or(1);
                Some((row, tries))
            })
            .collect())
    }

    async fn save_parked(&self, table: &str, rows: &[(Value, u64)]) -> Result<()> {
        let v = if rows.is_empty() {
            Value::Null
        } else {
            Value::Array(
                rows.iter()
                    .map(|(r, t)| json!({"row": r, "tries": t}))
                    .collect(),
            )
        };
        self.sync_store
            .set_sync_state(&format!("{RETRY_PREFIX}{table}"), &v)
            .await
    }

    /// Forget parked rows whose key is among `rows` and was saved this time.
    pub(crate) async fn unpark_saved(
        &self,
        table: &str,
        rows: &[Value],
        bad: &[usize],
    ) -> Result<()> {
        let parked = self.parked_rows(table).await?;
        if parked.is_empty() {
            return Ok(());
        }
        let saved: HashSet<String> = rows
            .iter()
            .enumerate()
            .filter(|(i, _)| !bad.contains(i))
            .map(|(_, r)| row_key_string(table, r))
            .collect();
        let keep: Vec<(Value, u64)> = parked
            .iter()
            .filter(|(r, _)| !saved.contains(&row_key_string(table, r)))
            .cloned()
            .collect();
        if keep.len() != parked.len() {
            self.save_parked(table, &keep).await?;
        }
        Ok(())
    }

    /// Keep rows the store refused so they can be tried again next pull.
    /// False when some found no room: they must be fetched again.
    pub(crate) async fn park_rows(&self, table: &str, bad: Vec<Value>) -> Result<bool> {
        let mut all = self.parked_rows(table).await?;
        for row in bad {
            let key = row_key_string(table, &row);
            match all
                .iter_mut()
                .find(|(r, _)| row_key_string(table, r) == key)
            {
                Some(slot) => slot.0 = row,
                None => all.push((row, 1)),
            }
        }
        let room = all.len() <= PARK_CAP;
        if !room {
            tracing::warn!(table, "too many parked rows; the rest is fetched again");
            all.truncate(PARK_CAP);
        }
        self.save_parked(table, &all).await?;
        Ok(room)
    }

    /// Try the parked rows again. Rows that fail `PARK_TRIES` times are dropped.
    pub(crate) async fn retry_parked(&self, table: &str) -> Result<(u32, u32)> {
        let parked = self.parked_rows(table).await?;
        if parked.is_empty() {
            return Ok((0, 0));
        }
        let rows: Vec<Value> = parked.iter().map(|(r, _)| r.clone()).collect();
        let rows = self.localise_if_playlists(table, &rows).await;
        let r = self.apply_bisect(table, &rows).await;
        let mut keep: Vec<(Value, u64)> = Vec::new();
        for i in r.bad {
            let tries = parked[i].1 + 1;
            if tries >= PARK_TRIES {
                tracing::warn!(
                    table,
                    "giving up on a row that cannot be saved on this phone"
                );
            } else {
                keep.push((rows[i].clone(), tries));
            }
        }
        self.save_parked(table, &keep).await?;
        Ok((r.applied, r.skipped))
    }

    /// How many rows are parked across all tables.
    pub(crate) async fn parked_total(&self) -> u32 {
        let mut n = 0;
        for t in self.sync_store.synced_tables() {
            n += self.parked_rows(&t).await.map(|v| v.len()).unwrap_or(0) as u32;
        }
        n
    }

    /// Apply a batch (live rows); `Err` when none of it could be saved.
    pub(crate) async fn apply_rows(&self, table: &str, rows: &[Value]) -> Result<(u32, u32)> {
        let rows = self.localise_if_playlists(table, rows).await;
        let r = self.apply_bisect(table, &rows).await;
        if !rows.is_empty() && r.bad.len() == rows.len() {
            if let Some(e) = r.first_err {
                return Err(e);
            }
        }
        Ok((r.applied, r.skipped))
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

/// The server keeps only links for sources, never the manifest. Its
/// `manifest_json` and `kinds_json` columns are NOT NULL, so a plugins row
/// goes up with empty values there (`{}` and `[]`), whatever the row held.
fn fill_plugin_server_columns(mut row: Value) -> Value {
    if let Some(o) = row.as_object_mut() {
        o.insert("manifest_json".into(), json!({}));
        o.insert("kinds_json".into(), json!([]));
    }
    row
}
