//! [`FakeLibraryStore`]: all four store traits on one in-memory state.
//!
//! Synced tables are kept as JSON rows (one map per table, tombstones
//! included) so the outbox, `apply_remote`, `export_all` and `import_all` work
//! exactly like the real store. A fake row is the model's serde JSON plus the
//! key columns and `updated_at` / `updated_by` / `deleted` (the real `library`
//! crate uses the SQL columns of `0001_initial.sql` instead; only the table
//! names, key columns and LWW columns are shared). Local-only tables are typed
//! maps. One `std::sync::Mutex` guards everything; it is never held across an
//! `.await`.

use super::data;
use super::util::{key_between, keys_between, matches_words, normalise};
use crate::traits::{DeviceStore, LibraryStore, PluginStore, SyncStore};
use crate::*;
use async_trait::async_trait;
use serde::Serialize;
use serde::de::DeserializeOwned;
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::sync::{Mutex, MutexGuard};

/// Synced tables in foreign-key order with their primary-key columns. Same
/// names as SQLite and Supabase.
pub const SYNCED_TABLES: &[(&str, &[&str])] = &[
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
];

fn key_columns(table: &str) -> Option<&'static [&'static str]> {
    SYNCED_TABLES
        .iter()
        .find(|(t, _)| *t == table)
        .map(|(_, k)| *k)
}

fn col_str(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        other => other.to_string(),
    }
}

/// The primary-key string of a synced row (key columns joined). `InvalidInput`
/// for an unknown table or a row missing a key column.
pub fn row_key(table: &str, row: &Value) -> Result<String> {
    let cols = key_columns(table)
        .ok_or_else(|| SereneError::InvalidInput(format!("unknown synced table {table}")))?;
    let mut parts = Vec::with_capacity(cols.len());
    for c in cols {
        let v = row
            .get(*c)
            .ok_or_else(|| SereneError::InvalidInput(format!("{table} row without {c}")))?;
        parts.push(col_str(v));
    }
    Ok(parts.join("\u{1f}"))
}

fn row_key_json(table: &str, row: &Value) -> Value {
    let mut m = serde_json::Map::new();
    for c in key_columns(table).unwrap_or(&[]) {
        m.insert(c.to_string(), row.get(*c).cloned().unwrap_or(Value::Null));
    }
    Value::Object(m)
}

fn to_row<T: Serialize>(v: &T) -> Value {
    serde_json::to_value(v).unwrap_or(Value::Null)
}

fn from_row<T: DeserializeOwned>(v: &Value) -> Option<T> {
    serde_json::from_value(v.clone()).ok()
}

fn set(row: &mut Value, k: &str, v: impl Into<Value>) {
    if let Some(o) = row.as_object_mut() {
        o.insert(k.to_string(), v.into());
    }
}

fn is_deleted(row: &Value) -> bool {
    row.get("deleted").and_then(Value::as_bool).unwrap_or(false)
}

fn lww(row: &Value) -> (i64, String) {
    (
        row.get("updated_at")
            .and_then(Value::as_i64)
            .unwrap_or(i64::MIN),
        row.get("updated_by")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string(),
    )
}

fn s(row: &Value, k: &str) -> String {
    row.get(k).and_then(Value::as_str).unwrap_or("").to_string()
}

fn i(row: &Value, k: &str) -> i64 {
    row.get(k).and_then(Value::as_i64).unwrap_or(0)
}

fn nf(what: impl std::fmt::Display) -> SereneError {
    SereneError::NotFound(what.to_string())
}

#[derive(Debug, Clone, Default)]
struct HealthRow {
    calls: u32,
    failures: u32,
    timeouts: u32,
    total_ms: u64,
    last_error: Option<String>,
    last_ok_at: Option<UnixMs>,
}

struct State {
    device_id: DeviceId,
    tables: BTreeMap<String, BTreeMap<String, Value>>,
    provider_data: HashMap<(String, String, String), (Value, UnixMs)>,
    device_settings: BTreeMap<String, Value>,
    plugin_files: BTreeMap<String, Vec<RepoFile>>,
    plugin_cache: HashMap<(String, String), (Value, UnixMs)>,
    health: BTreeMap<(String, String), HealthRow>,
    downloads: BTreeMap<String, DownloadItem>,
    download_rules: DownloadRules,
    mobile_usage: BTreeMap<String, u64>,
    play_days: BTreeMap<(String, String), u32>,
    local_folders: BTreeMap<String, LocalFolder>,
    local_files: BTreeMap<String, LocalFile>,
    mixes: BTreeMap<String, Mix>,
    outbox: Vec<OutboxEntry>,
    next_seq: i64,
    sync_state: BTreeMap<String, Value>,
    /// history_import_pending: id -> (play, unmatched).
    pending: BTreeMap<String, (PendingPlay, bool)>,
    /// import_songs by song key.
    import_songs: BTreeMap<String, ImportSong>,
    /// import_files, oldest first, with their song keys.
    import_files: Vec<(String, u32, UnixMs, Vec<String>)>,
}

impl State {
    fn table(&self, t: &str) -> Option<&BTreeMap<String, Value>> {
        self.tables.get(t)
    }

    fn live(&self, t: &str, key: &str) -> Option<&Value> {
        self.table(t)?.get(key).filter(|r| !is_deleted(r))
    }

    fn live_rows<'a>(&'a self, t: &str) -> Vec<&'a Value> {
        self.table(t)
            .map(|m| m.values().filter(|r| !is_deleted(r)).collect())
            .unwrap_or_default()
    }

    /// Store a row as a local change: LWW columns, then an outbox entry.
    fn write(&mut self, table: &str, mut row: Value, op: OutboxOp) -> Value {
        let key = row_key(table, &row).expect("fake store writes valid rows");
        if table != "play_events" {
            let prev = self
                .table(table)
                .and_then(|m| m.get(&key))
                .map(lww)
                .map(|(at, _)| at)
                .unwrap_or(i64::MIN);
            let at = now_ms().max(prev.saturating_add(1));
            set(&mut row, "updated_at", at);
            set(&mut row, "updated_by", self.device_id.0.clone());
            set(&mut row, "deleted", op == OutboxOp::Delete);
        }
        self.tables
            .entry(table.to_string())
            .or_default()
            .insert(key, row.clone());
        let seq = self.next_seq;
        self.next_seq += 1;
        self.outbox.push(OutboxEntry {
            seq,
            table_name: table.to_string(),
            row_key: row_key_json(table, &row),
            op,
            payload: row.clone(),
            created_at: now_ms(),
            attempts: 0,
            last_error: None,
        });
        row
    }

    /// Store a row as already synced (seeding): no outbox entry.
    fn seed(&mut self, table: &str, mut row: Value, at: UnixMs) {
        if table != "play_events" {
            set(&mut row, "updated_at", at);
            set(&mut row, "updated_by", self.device_id.0.clone());
            set(&mut row, "deleted", false);
        }
        let key = row_key(table, &row).expect("seed rows are valid");
        self.tables
            .entry(table.to_string())
            .or_default()
            .insert(key, row);
    }

    fn tombstone(&mut self, table: &str, key: &str) -> bool {
        match self.live(table, key).cloned() {
            Some(row) => {
                self.write(table, row, OutboxOp::Delete);
                true
            }
            None => false,
        }
    }

    // --- typed reads -----------------------------------------------------

    fn resolve_merged(&self, table: &str, id: &str) -> Option<Value> {
        let mut id = id.to_string();
        for _ in 0..16 {
            let row = self.live(table, &id)?;
            match row.get("merged_into").and_then(Value::as_str) {
                Some(next) if !next.is_empty() => id = next.to_string(),
                _ => return Some(row.clone()),
            }
        }
        None
    }

    fn track(&self, id: &str) -> Option<Track> {
        self.resolve_merged("tracks", id).and_then(|r| from_row(&r))
    }
    fn album(&self, id: &str) -> Option<Album> {
        self.resolve_merged("albums", id).and_then(|r| from_row(&r))
    }
    fn artist(&self, id: &str) -> Option<Artist> {
        self.resolve_merged("artists", id)
            .and_then(|r| from_row(&r))
    }

    fn unmerged<T: DeserializeOwned>(&self, table: &str) -> Vec<T> {
        self.live_rows(table)
            .into_iter()
            .filter(|r| {
                r.get("merged_into")
                    .and_then(Value::as_str)
                    .is_none_or(str::is_empty)
            })
            .filter_map(from_row)
            .collect()
    }

    fn all_tracks(&self) -> Vec<Track> {
        self.unmerged("tracks")
    }
    fn all_albums(&self) -> Vec<Album> {
        self.unmerged("albums")
    }
    fn all_artists(&self) -> Vec<Artist> {
        self.unmerged("artists")
    }

    fn play_events(&self) -> Vec<PlayEvent> {
        let mut v: Vec<PlayEvent> = self
            .live_rows("play_events")
            .into_iter()
            .filter_map(from_row)
            .collect();
        v.sort_by_key(|e| e.started_at);
        v
    }

    fn play_counts(&self) -> HashMap<String, u32> {
        let mut m = HashMap::new();
        for e in self.play_events().into_iter().filter(|e| !e.private) {
            *m.entry(e.track_id.0).or_insert(0) += 1;
        }
        m
    }

    fn last_play_in_context(&self, ct: ContextType, id: Option<&str>) -> Option<UnixMs> {
        self.play_events()
            .into_iter()
            .filter(|e| {
                !e.private
                    && e.context_type == Some(ct)
                    && (id.is_none() || e.context_id.as_deref() == id)
            })
            .map(|e| e.started_at)
            .max()
    }

    fn playlist_rows(&self) -> Vec<Value> {
        self.live_rows("playlists").into_iter().cloned().collect()
    }

    fn item_rows(&self, playlist_id: &str) -> Vec<Value> {
        let mut v: Vec<Value> = self
            .live_rows("playlist_items")
            .into_iter()
            .filter(|r| s(r, "playlist_id") == playlist_id)
            .cloned()
            .collect();
        v.sort_by(|a, b| {
            s(a, "position")
                .cmp(&s(b, "position"))
                .then(s(a, "id").cmp(&s(b, "id")))
        });
        v
    }

    fn playlist(&self, id: &str) -> Option<Playlist> {
        let row = self.live("playlists", id)?;
        let mut p: Playlist = from_row(row)?;
        let tracks: Vec<Track> = self
            .item_rows(id)
            .iter()
            .filter_map(|r| self.track(&s(r, "track_id")))
            .collect();
        p.track_count = tracks.len() as u32;
        p.total_duration_ms = tracks.iter().filter_map(|t| t.duration_ms).sum();
        Some(p)
    }

    fn folder(&self, id: &str) -> Option<Folder> {
        self.live("folders", id).and_then(from_row)
    }

    fn folders(&self) -> Vec<Folder> {
        let mut v: Vec<Folder> = self
            .live_rows("folders")
            .into_iter()
            .filter_map(from_row)
            .collect();
        v.sort_by(|a, b| a.position.cmp(&b.position).then(a.id.cmp(&b.id)));
        v
    }

    fn is_liked(&self, id: &str) -> bool {
        self.live("likes", id).is_some()
    }

    fn hidden_key(et: EntityType, id: &str) -> String {
        format!("{}\u{1f}{}", et.as_str(), id)
    }

    fn is_track_hidden(&self, id: &str) -> bool {
        if self
            .live("hidden", &Self::hidden_key(EntityType::Track, id))
            .is_some()
        {
            return true;
        }
        self.track(id).is_some_and(|t| {
            t.artists.iter().any(|a| {
                self.live(
                    "hidden",
                    &Self::hidden_key(EntityType::Artist, a.artist_id.as_str()),
                )
                .is_some()
            })
        })
    }

    /// Siblings' (id, position) sorted, for an ordered list.
    fn insert_key(
        sorted: &[(String, String)],
        at: &InsertAt,
    ) -> Result<(Option<String>, Option<String>)> {
        let find = |id: &SereneId| {
            sorted
                .iter()
                .position(|(i, _)| i == id.as_str())
                .ok_or_else(|| nf(format!("item {id}")))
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

    fn folder_children_keys(
        &self,
        parent: Option<&str>,
        exclude: Option<&str>,
    ) -> Vec<(String, String)> {
        let mut v: Vec<(String, String)> = self
            .folders()
            .into_iter()
            .filter(|f| {
                f.parent_id.as_ref().map(|p| p.as_str()) == parent && Some(f.id.as_str()) != exclude
            })
            .map(|f| (f.id.0, f.position))
            .collect();
        v.sort_by(|a, b| a.1.cmp(&b.1));
        v
    }

    fn playlist_keys_in(
        &self,
        folder: Option<&str>,
        exclude: Option<&str>,
    ) -> Vec<(String, String)> {
        let mut v: Vec<(String, String)> = self
            .playlist_rows()
            .iter()
            .filter(|r| {
                r.get("folder_id").and_then(Value::as_str) == folder
                    && Some(s(r, "id").as_str()) != exclude
            })
            .map(|r| (s(r, "id"), s(r, "position")))
            .collect();
        v.sort_by(|a, b| a.1.cmp(&b.1));
        v
    }

    fn mobile_month_now() -> String {
        chrono::Utc::now().format("%Y-%m").to_string()
    }
}

/// In-memory [`LibraryStore`] + [`PluginStore`] + [`DeviceStore`] +
/// [`SyncStore`]. Writes to synced tables add outbox entries; deletes write
/// tombstones; `apply_remote` uses last-write-wins on `(updated_at, updated_by)`.
pub struct FakeLibraryStore {
    inner: Mutex<State>,
}

impl FakeLibraryStore {
    /// An empty store for `device_id`.
    pub fn new(device_id: DeviceId) -> Self {
        FakeLibraryStore {
            inner: Mutex::new(State {
                device_id,
                tables: BTreeMap::new(),
                provider_data: HashMap::new(),
                device_settings: BTreeMap::new(),
                plugin_files: BTreeMap::new(),
                plugin_cache: HashMap::new(),
                health: BTreeMap::new(),
                downloads: BTreeMap::new(),
                download_rules: DownloadRules::default(),
                mobile_usage: BTreeMap::new(),
                play_days: BTreeMap::new(),
                local_folders: BTreeMap::new(),
                local_files: BTreeMap::new(),
                mixes: BTreeMap::new(),
                outbox: Vec::new(),
                next_seq: 1,
                sync_state: BTreeMap::new(),
                pending: BTreeMap::new(),
                import_songs: BTreeMap::new(),
                import_files: Vec::new(),
            }),
        }
    }

    /// The sample library and plugins on device "Phone" (see [`data`]).
    pub fn with_sample_data() -> Self {
        let s = Self::new(DeviceId(data::DEVICE_PHONE.into()));
        s.seed_plugins();
        s.seed_library();
        s
    }

    fn st(&self) -> MutexGuard<'_, State> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Seed the sample repo and installed plugins (as already synced: no outbox).
    pub fn seed_plugins(&self) {
        let mut st = self.st();
        let t = data::BASE_TIME;
        st.seed(
            "repos",
            to_row(&RepoInfo {
                url: data::SAMPLE_REPO_URL.into(),
                name: Some("Serene sample repo".into()),
                enabled: true,
                added_at: t,
                last_fetched_at: None,
            }),
            t,
        );
        let index = data::sample_repo_index();
        for m in data::sample_manifests() {
            let rank = if m.is_kind(PluginKind::Source) {
                Some(0)
            } else {
                None
            };
            let p = InstalledPlugin {
                manifest: m.clone(),
                repo_url: Some(data::SAMPLE_REPO_URL.into()),
                enabled: true,
                source_rank: rank,
                installed_at: t,
                updated_at: t,
            };
            let mut row = to_row(&p);
            set(&mut row, "id", m.id.clone());
            set(&mut row, "version", m.version.clone());
            st.seed("plugins", row, t);
            if let Some(e) = index.plugins.iter().find(|e| e.id == m.id) {
                st.plugin_files.insert(m.id.clone(), e.files.clone());
            }
        }
    }

    /// Seed the sample catalog, library, devices and play history (as already
    /// synced: no outbox entries).
    pub fn seed_library(&self) {
        let mut st = self.st();
        let t = data::BASE_TIME;
        for d in data::sample_devices() {
            st.seed("devices", to_row(&d), t);
        }
        for a in data::sample_artists() {
            st.seed("artists", to_row(&a), t);
        }
        for a in data::sample_albums() {
            st.seed("albums", to_row(&a), t);
        }
        for tr in data::sample_tracks() {
            let (id, isrc) = (tr.id.0.clone(), tr.isrc.clone());
            st.seed("tracks", to_row(&tr), t);
            // Links as the catalog would have made them.
            let n = data::TRACKS.iter().position(|x| *x == id).unwrap_or(0);
            for (plugin, prefix, method, conf) in [
                (data::PLUGIN_DEEZER, "dz", MatchMethod::Isrc, 1.0f32),
                (data::PLUGIN_MUSICBRAINZ, "mb", MatchMethod::Mbid, 1.0),
                (data::PLUGIN_TEST_SOURCE, "src", MatchMethod::Fuzzy, 0.95),
            ] {
                let link = ProviderLink {
                    entity_type: EntityType::Track,
                    plugin_id: plugin.into(),
                    provider_ref: format!("{prefix}-t{n}"),
                    entity_id: SereneId(id.clone()),
                    match_method: if isrc.is_some() {
                        method
                    } else {
                        MatchMethod::Fuzzy
                    },
                    confidence: conf,
                };
                st.seed("provider_links", to_row(&link), t);
            }
        }
        for f in data::sample_folders() {
            st.seed("folders", to_row(&f), t);
        }
        for p in data::sample_playlists() {
            let at = p.updated_at;
            let mut row = to_row(&p);
            set(&mut row, "import_report_json", Value::Null);
            st.seed("playlists", row, at);
        }
        for (id, pl, tr, pos, added) in data::sample_playlist_items() {
            st.seed("playlist_items", json!({"id": id, "playlist_id": pl, "track_id": tr, "position": pos, "added_at": added}), added);
        }
        for (n, tr) in data::LIKED_TRACKS.iter().enumerate() {
            let at = t + (10 - n as i64) * data::DAY_MS;
            st.seed("likes", json!({"track_id": tr, "liked_at": at}), at);
        }
        for (n, al) in data::SAVED_ALBUMS.iter().enumerate() {
            let at = t + (3 + n as i64) * data::DAY_MS;
            st.seed("saved_albums", json!({"album_id": al, "saved_at": at}), at);
        }
        for (n, ar) in data::FOLLOWED_ARTISTS.iter().enumerate() {
            let at = t + (2 + n as i64) * data::DAY_MS;
            st.seed(
                "followed_artists",
                json!({"artist_id": ar, "followed_at": at}),
                at,
            );
        }
        let pin_keys = keys_between(None, None, 2);
        st.seed(
            "pins",
            json!({"entity_type": "liked", "entity_id": "", "position": pin_keys[0]}),
            t,
        );
        st.seed("pins", json!({"entity_type": "playlist", "entity_id": data::PLAYLIST_LATE_NIGHT, "position": pin_keys[1]}), t);
        for e in data::sample_play_events() {
            st.seed("play_events", to_row(&e), t);
        }
        st.seed(
            "settings",
            json!({"key": "audio.crossfade_seconds", "value": 4}),
            t,
        );
    }

    /// Number of rows (tombstones included) in a synced table. For tests.
    pub fn row_count(&self, table: &str) -> usize {
        self.st().table(table).map(|m| m.len()).unwrap_or(0)
    }

    /// A synced row by key string (see [`row_key`]), tombstones included. For tests.
    pub fn raw_row(&self, table: &str, key: &str) -> Option<Value> {
        self.st().table(table).and_then(|m| m.get(key).cloned())
    }

    /// Outbox length without `.await` (for fakes that need it synchronously).
    pub fn outbox_len_now(&self) -> u32 {
        self.st().outbox.len() as u32
    }

    fn library_entry_name(e: &LibraryEntry) -> String {
        match e {
            LibraryEntry::Liked { .. } => "Liked Songs".into(),
            LibraryEntry::Playlist { playlist } => playlist.name.clone(),
            LibraryEntry::Folder { folder, .. } => folder.name.clone(),
            LibraryEntry::Album { album, .. } => album.title.clone(),
            LibraryEntry::Artist { artist, .. } => artist.name.clone(),
        }
    }
}

#[async_trait]
impl LibraryStore for FakeLibraryStore {
    fn device_id(&self) -> DeviceId {
        self.st().device_id.clone()
    }

    async fn upsert_track(&self, track: &Track) -> Result<()> {
        let mut st = self.st();
        for a in &track.artists {
            if st.live("artists", a.artist_id.as_str()).is_none() {
                return Err(SereneError::InvalidInput(format!(
                    "artist {} must exist before the track",
                    a.artist_id
                )));
            }
        }
        let mut t = track.clone();
        if let Some(old) = st.live("tracks", track.id.as_str()) {
            t.created_at = i(old, "created_at");
        } else if t.created_at == 0 {
            t.created_at = now_ms();
        }
        let merged = st
            .live("tracks", track.id.as_str())
            .and_then(|r| r.get("merged_into").cloned())
            .unwrap_or(Value::Null);
        let mut row = to_row(&t);
        set(&mut row, "merged_into", merged);
        st.write("tracks", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn upsert_album(&self, album: &Album) -> Result<()> {
        let mut st = self.st();
        let mut a = album.clone();
        if let Some(old) = st.live("albums", album.id.as_str()) {
            a.created_at = i(old, "created_at");
        } else if a.created_at == 0 {
            a.created_at = now_ms();
        }
        let merged = st
            .live("albums", album.id.as_str())
            .and_then(|r| r.get("merged_into").cloned())
            .unwrap_or(Value::Null);
        let mut row = to_row(&a);
        set(&mut row, "merged_into", merged);
        st.write("albums", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn upsert_artist(&self, artist: &Artist) -> Result<()> {
        let mut st = self.st();
        let mut a = artist.clone();
        if let Some(old) = st.live("artists", artist.id.as_str()) {
            a.created_at = i(old, "created_at");
        } else if a.created_at == 0 {
            a.created_at = now_ms();
        }
        let merged = st
            .live("artists", artist.id.as_str())
            .and_then(|r| r.get("merged_into").cloned())
            .unwrap_or(Value::Null);
        let mut row = to_row(&a);
        set(&mut row, "merged_into", merged);
        st.write("artists", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn track(&self, id: &SereneId) -> Result<Option<Track>> {
        Ok(self.st().track(id.as_str()))
    }

    async fn tracks(&self, ids: &[SereneId]) -> Result<Vec<Track>> {
        let st = self.st();
        Ok(ids.iter().filter_map(|id| st.track(id.as_str())).collect())
    }

    async fn album(&self, id: &SereneId) -> Result<Option<Album>> {
        Ok(self.st().album(id.as_str()))
    }

    async fn artist(&self, id: &SereneId) -> Result<Option<Artist>> {
        Ok(self.st().artist(id.as_str()))
    }

    async fn album_tracks(&self, album_id: &SereneId) -> Result<Vec<Track>> {
        let st = self.st();
        let target = st
            .album(album_id.as_str())
            .map(|a| a.id)
            .unwrap_or_else(|| album_id.clone());
        let mut v: Vec<Track> = st
            .all_tracks()
            .into_iter()
            .filter(|t| t.album_id.as_ref() == Some(&target))
            .collect();
        v.sort_by_key(|t| {
            (
                t.disc_number.unwrap_or(1),
                t.track_number.unwrap_or(u32::MAX),
                t.title.clone(),
            )
        });
        Ok(v)
    }

    async fn artist_albums(&self, artist_id: &SereneId) -> Result<Vec<Album>> {
        let st = self.st();
        let mut v: Vec<Album> = st
            .all_albums()
            .into_iter()
            .filter(|a| a.artists.iter().any(|c| &c.artist_id == artist_id))
            .collect();
        v.sort_by(|a, b| {
            b.release_date
                .cmp(&a.release_date)
                .then(a.title.cmp(&b.title))
        });
        Ok(v)
    }

    async fn artist_tracks(&self, artist_id: &SereneId, limit: u32) -> Result<Vec<Track>> {
        let st = self.st();
        let counts = st.play_counts();
        let mut v: Vec<Track> = st
            .all_tracks()
            .into_iter()
            .filter(|t| t.artists.iter().any(|c| &c.artist_id == artist_id))
            .collect();
        v.sort_by(|a, b| {
            let ca = counts.get(a.id.as_str()).copied().unwrap_or(0);
            let cb = counts.get(b.id.as_str()).copied().unwrap_or(0);
            cb.cmp(&ca).then(a.title.cmp(&b.title))
        });
        v.truncate(limit as usize);
        Ok(v)
    }

    async fn find_track_by_isrc(&self, isrc: &str) -> Result<Vec<Track>> {
        let want = isrc.to_uppercase().replace('-', "");
        Ok(self
            .st()
            .all_tracks()
            .into_iter()
            .filter(|t| t.isrc.as_deref() == Some(want.as_str()))
            .collect())
    }

    async fn find_track_by_mbid(&self, mbid: &str) -> Result<Option<Track>> {
        Ok(self
            .st()
            .all_tracks()
            .into_iter()
            .find(|t| t.mbid.as_deref() == Some(mbid)))
    }

    async fn find_album_by_upc(&self, upc: &str) -> Result<Option<Album>> {
        Ok(self
            .st()
            .all_albums()
            .into_iter()
            .find(|a| a.upc.as_deref() == Some(upc)))
    }

    async fn find_album_by_mbid(&self, mbid: &str) -> Result<Option<Album>> {
        Ok(self
            .st()
            .all_albums()
            .into_iter()
            .find(|a| a.mbid.as_deref() == Some(mbid)))
    }

    async fn find_artist_by_mbid(&self, mbid: &str) -> Result<Option<Artist>> {
        Ok(self
            .st()
            .all_artists()
            .into_iter()
            .find(|a| a.mbid.as_deref() == Some(mbid)))
    }

    async fn find_artist_by_name(&self, name: &str) -> Result<Vec<Artist>> {
        let n = normalise(name);
        Ok(self
            .st()
            .all_artists()
            .into_iter()
            .filter(|a| normalise(&a.name) == n)
            .collect())
    }

    async fn merge_entities(
        &self,
        entity_type: EntityType,
        from: &SereneId,
        into: &SereneId,
    ) -> Result<()> {
        let mut st = self.st();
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
        let mut from_row = st
            .live(table, from.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("{table} {from}")))?;
        st.live(table, into.as_str())
            .ok_or_else(|| nf(format!("{table} {into}")))?;
        set(&mut from_row, "merged_into", into.0.clone());
        st.write(table, from_row, OutboxOp::Upsert);
        // Provider links follow.
        let links: Vec<Value> = st
            .live_rows("provider_links")
            .into_iter()
            .filter(|r| {
                s(r, "entity_type") == entity_type.as_str() && s(r, "entity_id") == from.as_str()
            })
            .cloned()
            .collect();
        for mut l in links {
            set(&mut l, "entity_id", into.0.clone());
            st.write("provider_links", l, OutboxOp::Upsert);
        }
        let move_flag = |st: &mut State, table: &str, col: &str, at_col: &str| {
            if let Some(row) = st.live(table, from.as_str()).cloned() {
                if st.live(table, into.as_str()).is_none() {
                    st.write(table, json!({col: into.0, at_col: row.get(at_col).cloned().unwrap_or(Value::Null)}), OutboxOp::Upsert);
                }
                st.tombstone(table, from.as_str());
            }
        };
        match entity_type {
            EntityType::Track => {
                move_flag(&mut st, "likes", "track_id", "liked_at");
                let items: Vec<Value> = st
                    .live_rows("playlist_items")
                    .into_iter()
                    .filter(|r| s(r, "track_id") == from.as_str())
                    .cloned()
                    .collect();
                for mut it in items {
                    set(&mut it, "track_id", into.0.clone());
                    st.write("playlist_items", it, OutboxOp::Upsert);
                }
                if let Some(mut pick) = st.live("stream_picks", from.as_str()).cloned() {
                    if st.live("stream_picks", into.as_str()).is_none() {
                        set(&mut pick, "track_id", into.0.clone());
                        st.write("stream_picks", pick, OutboxOp::Upsert);
                    }
                    st.tombstone("stream_picks", from.as_str());
                }
            }
            EntityType::Album => {
                move_flag(&mut st, "saved_albums", "album_id", "saved_at");
                let rows: Vec<Value> = st
                    .live_rows("tracks")
                    .into_iter()
                    .filter(|r| r.get("album_id").and_then(Value::as_str) == Some(from.as_str()))
                    .cloned()
                    .collect();
                for mut r in rows {
                    set(&mut r, "album_id", into.0.clone());
                    st.write("tracks", r, OutboxOp::Upsert);
                }
            }
            EntityType::Artist => {
                move_flag(&mut st, "followed_artists", "artist_id", "followed_at");
                let into_name = st.artist(into.as_str()).map(|a| a.name).unwrap_or_default();
                for table in ["tracks", "albums"] {
                    let rows: Vec<Value> = st.live_rows(table).into_iter().cloned().collect();
                    for mut r in rows {
                        let mut changed = false;
                        if let Some(arr) = r.get_mut("artists").and_then(Value::as_array_mut) {
                            for c in arr.iter_mut() {
                                if c.get("artist_id").and_then(Value::as_str) == Some(from.as_str())
                                {
                                    set(c, "artist_id", into.0.clone());
                                    set(c, "name", into_name.clone());
                                    changed = true;
                                }
                            }
                        }
                        if changed {
                            st.write(table, r, OutboxOp::Upsert);
                        }
                    }
                }
            }
            _ => {}
        }
        Ok(())
    }

    async fn link_provider(&self, link: &ProviderLink) -> Result<()> {
        self.st()
            .write("provider_links", to_row(link), OutboxOp::Upsert);
        Ok(())
    }

    async fn provider_links(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<ProviderLink>> {
        Ok(self
            .st()
            .live_rows("provider_links")
            .into_iter()
            .filter(|r| {
                s(r, "entity_type") == entity_type.as_str() && s(r, "entity_id") == id.as_str()
            })
            .filter_map(from_row)
            .collect())
    }

    async fn find_by_provider(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<SereneId>> {
        let st = self.st();
        let key = format!(
            "{}\u{1f}{}\u{1f}{}",
            entity_type.as_str(),
            plugin_id,
            provider_ref
        );
        Ok(st
            .live("provider_links", &key)
            .map(|r| SereneId(s(r, "entity_id"))))
    }

    async fn put_provider_data(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
        data: &Value,
    ) -> Result<()> {
        self.st().provider_data.insert(
            (
                entity_type.as_str().into(),
                plugin_id.into(),
                provider_ref.into(),
            ),
            (data.clone(), now_ms()),
        );
        Ok(())
    }

    async fn provider_data(
        &self,
        entity_type: EntityType,
        plugin_id: &str,
        provider_ref: &str,
    ) -> Result<Option<(Value, UnixMs)>> {
        Ok(self
            .st()
            .provider_data
            .get(&(
                entity_type.as_str().into(),
                plugin_id.into(),
                provider_ref.into(),
            ))
            .cloned())
    }

    async fn set_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
        value: &Value,
    ) -> Result<()> {
        if field.is_empty() {
            return Err(SereneError::InvalidInput("empty field name".into()));
        }
        let o = MetadataOverride {
            entity_type,
            entity_id: id.clone(),
            field: field.into(),
            value: value.clone(),
            updated_at: now_ms(),
        };
        self.st().write("overrides", to_row(&o), OutboxOp::Upsert);
        Ok(())
    }

    async fn clear_override(
        &self,
        entity_type: EntityType,
        id: &SereneId,
        field: &str,
    ) -> Result<()> {
        let key = format!("{}\u{1f}{}\u{1f}{}", entity_type.as_str(), id, field);
        self.st().tombstone("overrides", &key);
        Ok(())
    }

    async fn overrides(
        &self,
        entity_type: EntityType,
        id: &SereneId,
    ) -> Result<Vec<MetadataOverride>> {
        Ok(self
            .st()
            .live_rows("overrides")
            .into_iter()
            .filter(|r| {
                s(r, "entity_type") == entity_type.as_str() && s(r, "entity_id") == id.as_str()
            })
            .filter_map(from_row)
            .collect())
    }

    async fn like_track(&self, id: &SereneId) -> Result<()> {
        let mut st = self.st();
        st.track(id.as_str())
            .ok_or_else(|| nf(format!("track {id}")))?;
        if !st.is_liked(id.as_str()) {
            st.write(
                "likes",
                json!({"track_id": id.0, "liked_at": now_ms()}),
                OutboxOp::Upsert,
            );
        }
        Ok(())
    }

    async fn unlike_track(&self, id: &SereneId) -> Result<()> {
        self.st().tombstone("likes", id.as_str());
        Ok(())
    }

    async fn is_liked(&self, id: &SereneId) -> Result<bool> {
        Ok(self.st().is_liked(id.as_str()))
    }

    async fn liked_tracks(&self, page: Page) -> Result<Vec<LikedTrack>> {
        let st = self.st();
        let mut rows: Vec<(String, UnixMs)> = st
            .live_rows("likes")
            .into_iter()
            .map(|r| (s(r, "track_id"), i(r, "liked_at")))
            .collect();
        rows.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
        Ok(rows
            .into_iter()
            .filter_map(|(id, at)| {
                st.track(&id).map(|track| LikedTrack {
                    track,
                    liked_at: at,
                })
            })
            .skip(page.offset as usize)
            .take(page.limit as usize)
            .collect())
    }

    async fn liked_count(&self) -> Result<u32> {
        Ok(self.st().live_rows("likes").len() as u32)
    }

    async fn save_album(&self, id: &SereneId) -> Result<()> {
        let mut st = self.st();
        st.album(id.as_str())
            .ok_or_else(|| nf(format!("album {id}")))?;
        if st.live("saved_albums", id.as_str()).is_none() {
            st.write(
                "saved_albums",
                json!({"album_id": id.0, "saved_at": now_ms()}),
                OutboxOp::Upsert,
            );
        }
        Ok(())
    }

    async fn unsave_album(&self, id: &SereneId) -> Result<()> {
        self.st().tombstone("saved_albums", id.as_str());
        Ok(())
    }

    async fn is_album_saved(&self, id: &SereneId) -> Result<bool> {
        Ok(self.st().live("saved_albums", id.as_str()).is_some())
    }

    async fn follow_artist(&self, id: &SereneId) -> Result<()> {
        let mut st = self.st();
        st.artist(id.as_str())
            .ok_or_else(|| nf(format!("artist {id}")))?;
        if st.live("followed_artists", id.as_str()).is_none() {
            st.write(
                "followed_artists",
                json!({"artist_id": id.0, "followed_at": now_ms()}),
                OutboxOp::Upsert,
            );
        }
        Ok(())
    }

    async fn unfollow_artist(&self, id: &SereneId) -> Result<()> {
        self.st().tombstone("followed_artists", id.as_str());
        Ok(())
    }

    async fn is_following(&self, id: &SereneId) -> Result<bool> {
        Ok(self.st().live("followed_artists", id.as_str()).is_some())
    }

    async fn followed_artists(&self) -> Result<Vec<Artist>> {
        let st = self.st();
        let mut rows: Vec<(String, UnixMs)> = st
            .live_rows("followed_artists")
            .into_iter()
            .map(|r| (s(r, "artist_id"), i(r, "followed_at")))
            .collect();
        rows.sort_by_key(|r| std::cmp::Reverse(r.1));
        Ok(rows
            .into_iter()
            .filter_map(|(id, _)| st.artist(&id))
            .collect())
    }

    async fn hide(&self, entity_type: EntityType, id: &SereneId) -> Result<()> {
        let mut st = self.st();
        match entity_type {
            EntityType::Track => {
                st.track(id.as_str())
                    .ok_or_else(|| nf(format!("track {id}")))?;
            }
            EntityType::Artist => {
                st.artist(id.as_str())
                    .ok_or_else(|| nf(format!("artist {id}")))?;
            }
            other => {
                return Err(SereneError::InvalidInput(format!(
                    "cannot hide {}",
                    other.as_str()
                )));
            }
        }
        st.write(
            "hidden",
            json!({"entity_type": entity_type.as_str(), "entity_id": id.0, "hidden_at": now_ms()}),
            OutboxOp::Upsert,
        );
        Ok(())
    }

    async fn unhide(&self, entity_type: EntityType, id: &SereneId) -> Result<()> {
        self.st()
            .tombstone("hidden", &State::hidden_key(entity_type, id.as_str()));
        Ok(())
    }

    async fn hidden(&self) -> Result<Vec<HiddenItem>> {
        let st = self.st();
        let mut v: Vec<HiddenItem> = st
            .live_rows("hidden")
            .into_iter()
            .map(|r| {
                let et = if s(r, "entity_type") == "artist" {
                    EntityType::Artist
                } else {
                    EntityType::Track
                };
                let id = s(r, "entity_id");
                let display = match et {
                    EntityType::Artist => st.artist(&id).map(|a| a.name),
                    _ => st
                        .track(&id)
                        .map(|t| format!("{} · {}", t.title, t.artist_display)),
                }
                .unwrap_or_else(|| id.clone());
                HiddenItem {
                    entity_type: et,
                    entity_id: SereneId(id),
                    display,
                    hidden_at: i(r, "hidden_at"),
                }
            })
            .collect();
        v.sort_by_key(|h| std::cmp::Reverse(h.hidden_at));
        Ok(v)
    }

    async fn is_track_hidden(&self, id: &SereneId) -> Result<bool> {
        Ok(self.st().is_track_hidden(id.as_str()))
    }

    async fn create_playlist(&self, name: &str, folder_id: Option<&SereneId>) -> Result<Playlist> {
        if name.trim().is_empty() {
            return Err(SereneError::InvalidInput("playlist name is empty".into()));
        }
        let mut st = self.st();
        if let Some(f) = folder_id {
            st.folder(f.as_str())
                .ok_or_else(|| nf(format!("folder {f}")))?;
        }
        let siblings = st.playlist_keys_in(folder_id.map(|f| f.as_str()), None);
        let position = key_between(siblings.last().map(|x| x.1.as_str()), None);
        let now = now_ms();
        let p = Playlist {
            id: SereneId::new(),
            folder_id: folder_id.cloned(),
            name: name.trim().into(),
            description: None,
            cover_url: None,
            position,
            track_count: 0,
            total_duration_ms: 0,
            import_source_url: None,
            created_at: now,
            updated_at: now,
        };
        let mut row = to_row(&p);
        set(&mut row, "import_report_json", Value::Null);
        st.write("playlists", row, OutboxOp::Upsert);
        Ok(st.playlist(p.id.as_str()).unwrap_or(p))
    }

    async fn update_playlist(&self, id: &SereneId, patch: &PlaylistPatch) -> Result<Playlist> {
        let mut st = self.st();
        let mut row = st
            .live("playlists", id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("playlist {id}")))?;
        if let Some(name) = &patch.name {
            if name.trim().is_empty() {
                return Err(SereneError::InvalidInput("playlist name is empty".into()));
            }
            set(&mut row, "name", name.trim());
        }
        if let Some(d) = &patch.description {
            set(&mut row, "description", to_row(d));
        }
        if let Some(c) = &patch.cover_url {
            set(&mut row, "cover_url", to_row(c));
        }
        if let Some(f) = &patch.folder_id {
            if let Some(fid) = f {
                st.folder(fid.as_str())
                    .ok_or_else(|| nf(format!("folder {fid}")))?;
            }
            let siblings = st.playlist_keys_in(f.as_ref().map(|x| x.as_str()), Some(id.as_str()));
            set(&mut row, "folder_id", to_row(f));
            set(
                &mut row,
                "position",
                key_between(siblings.last().map(|x| x.1.as_str()), None),
            );
        }
        st.write("playlists", row, OutboxOp::Upsert);
        st.playlist(id.as_str())
            .ok_or_else(|| nf(format!("playlist {id}")))
    }

    async fn delete_playlist(&self, id: &SereneId) -> Result<()> {
        let mut st = self.st();
        if !st.tombstone("playlists", id.as_str()) {
            return Err(nf(format!("playlist {id}")));
        }
        for it in st.item_rows(id.as_str()) {
            st.tombstone("playlist_items", &s(&it, "id"));
        }
        st.tombstone("pins", &format!("playlist\u{1f}{id}"));
        Ok(())
    }

    async fn playlist(&self, id: &SereneId) -> Result<Option<Playlist>> {
        Ok(self.st().playlist(id.as_str()))
    }

    async fn playlists(&self) -> Result<Vec<Playlist>> {
        let st = self.st();
        let folder_pos: HashMap<String, String> = st
            .folders()
            .into_iter()
            .map(|f| (f.id.0, f.position))
            .collect();
        let mut v: Vec<Playlist> = st
            .playlist_rows()
            .iter()
            .filter_map(|r| st.playlist(&s(r, "id")))
            .collect();
        v.sort_by(|a, b| {
            let fa = a
                .folder_id
                .as_ref()
                .map(|f| folder_pos.get(f.as_str()).cloned().unwrap_or_default());
            let fb = b
                .folder_id
                .as_ref()
                .map(|f| folder_pos.get(f.as_str()).cloned().unwrap_or_default());
            fa.cmp(&fb)
                .then(a.position.cmp(&b.position))
                .then(a.id.cmp(&b.id))
        });
        Ok(v)
    }

    async fn playlist_items(&self, id: &SereneId) -> Result<Vec<PlaylistItem>> {
        let st = self.st();
        st.live("playlists", id.as_str())
            .ok_or_else(|| nf(format!("playlist {id}")))?;
        Ok(st
            .item_rows(id.as_str())
            .iter()
            .filter_map(|r| {
                st.track(&s(r, "track_id")).map(|track| PlaylistItem {
                    id: SereneId(s(r, "id")),
                    playlist_id: id.clone(),
                    track,
                    position: s(r, "position"),
                    added_at: i(r, "added_at"),
                })
            })
            .collect())
    }

    async fn add_to_playlist(
        &self,
        id: &SereneId,
        track_ids: &[SereneId],
        at: InsertAt,
    ) -> Result<Vec<PlaylistItem>> {
        let mut st = self.st();
        let prow = st
            .live("playlists", id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("playlist {id}")))?;
        let mut tracks = Vec::new();
        for t in track_ids {
            tracks.push(
                st.track(t.as_str())
                    .ok_or_else(|| nf(format!("track {t}")))?,
            );
        }
        let sorted: Vec<(String, String)> = st
            .item_rows(id.as_str())
            .iter()
            .map(|r| (s(r, "id"), s(r, "position")))
            .collect();
        let (lo, hi) = State::insert_key(&sorted, &at)?;
        let keys = keys_between(lo.as_deref(), hi.as_deref(), tracks.len());
        let now = now_ms();
        let mut out = Vec::new();
        for (track, position) in tracks.into_iter().zip(keys) {
            let item_id = SereneId::new();
            st.write(
                "playlist_items",
                json!({"id": item_id.0, "playlist_id": id.0, "track_id": track.id.0, "position": position, "added_at": now}),
                OutboxOp::Upsert,
            );
            out.push(PlaylistItem {
                id: item_id,
                playlist_id: id.clone(),
                track,
                position,
                added_at: now,
            });
        }
        st.write("playlists", prow, OutboxOp::Upsert); // bump updated_at
        Ok(out)
    }

    async fn remove_playlist_items(&self, item_ids: &[SereneId]) -> Result<()> {
        let mut st = self.st();
        let mut touched = HashSet::new();
        for id in item_ids {
            if let Some(r) = st.live("playlist_items", id.as_str()).cloned() {
                touched.insert(s(&r, "playlist_id"));
                st.tombstone("playlist_items", id.as_str());
            }
        }
        for p in touched {
            if let Some(row) = st.live("playlists", &p).cloned() {
                st.write("playlists", row, OutboxOp::Upsert);
            }
        }
        Ok(())
    }

    async fn move_playlist_item(&self, item_id: &SereneId, at: InsertAt) -> Result<()> {
        let mut st = self.st();
        let mut row = st
            .live("playlist_items", item_id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("playlist item {item_id}")))?;
        let sorted: Vec<(String, String)> = st
            .item_rows(&s(&row, "playlist_id"))
            .iter()
            .filter(|r| s(r, "id") != item_id.as_str())
            .map(|r| (s(r, "id"), s(r, "position")))
            .collect();
        let (lo, hi) = State::insert_key(&sorted, &at)?;
        set(
            &mut row,
            "position",
            key_between(lo.as_deref(), hi.as_deref()),
        );
        st.write("playlist_items", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn set_import_report(&self, id: &SereneId, report: &ImportReport) -> Result<()> {
        let mut st = self.st();
        let mut row = st
            .live("playlists", id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("playlist {id}")))?;
        set(&mut row, "import_source_url", report.source_url.clone());
        set(&mut row, "import_report_json", to_row(report));
        st.write("playlists", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn create_folder(&self, name: &str, parent_id: Option<&SereneId>) -> Result<Folder> {
        if name.trim().is_empty() {
            return Err(SereneError::InvalidInput("folder name is empty".into()));
        }
        let mut st = self.st();
        if let Some(p) = parent_id {
            st.folder(p.as_str())
                .ok_or_else(|| nf(format!("folder {p}")))?;
        }
        let sib = st.folder_children_keys(parent_id.map(|p| p.as_str()), None);
        let now = now_ms();
        let f = Folder {
            id: SereneId::new(),
            parent_id: parent_id.cloned(),
            name: name.trim().into(),
            position: key_between(sib.last().map(|x| x.1.as_str()), None),
            created_at: now,
            updated_at: now,
        };
        let row = st.write("folders", to_row(&f), OutboxOp::Upsert);
        Ok(from_row(&row).unwrap_or(f))
    }

    async fn rename_folder(&self, id: &SereneId, name: &str) -> Result<()> {
        if name.trim().is_empty() {
            return Err(SereneError::InvalidInput("folder name is empty".into()));
        }
        let mut st = self.st();
        let mut row = st
            .live("folders", id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("folder {id}")))?;
        set(&mut row, "name", name.trim());
        st.write("folders", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn move_folder(
        &self,
        id: &SereneId,
        parent_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()> {
        let mut st = self.st();
        let mut row = st
            .live("folders", id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("folder {id}")))?;
        if let Some(p) = parent_id {
            // Refuse cycles: walk up from the new parent.
            let mut cur = Some(p.clone());
            let mut steps = 0;
            while let Some(c) = cur {
                if &c == id {
                    return Err(SereneError::InvalidInput(
                        "a folder cannot go inside itself".into(),
                    ));
                }
                let f = st
                    .folder(c.as_str())
                    .ok_or_else(|| nf(format!("folder {c}")))?;
                cur = f.parent_id;
                steps += 1;
                if steps > 64 {
                    break;
                }
            }
        }
        let sib = st.folder_children_keys(parent_id.map(|p| p.as_str()), Some(id.as_str()));
        let (lo, hi) = State::insert_key(&sib, &at)?;
        set(&mut row, "parent_id", to_row(&parent_id.cloned()));
        set(
            &mut row,
            "position",
            key_between(lo.as_deref(), hi.as_deref()),
        );
        st.write("folders", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn delete_folder(&self, id: &SereneId) -> Result<()> {
        let mut st = self.st();
        let f = st
            .folder(id.as_str())
            .ok_or_else(|| nf(format!("folder {id}")))?;
        let parent = f.parent_id.clone();
        let parent_json = to_row(&parent);
        for child in st
            .folders()
            .into_iter()
            .filter(|c| c.parent_id.as_ref() == Some(id))
        {
            let sib =
                st.folder_children_keys(parent.as_ref().map(|p| p.as_str()), Some(id.as_str()));
            let mut row = to_row(&child);
            set(&mut row, "parent_id", parent_json.clone());
            set(
                &mut row,
                "position",
                key_between(sib.last().map(|x| x.1.as_str()), None),
            );
            st.write("folders", row, OutboxOp::Upsert);
        }
        let pls: Vec<Value> = st
            .playlist_rows()
            .into_iter()
            .filter(|r| r.get("folder_id").and_then(Value::as_str) == Some(id.as_str()))
            .collect();
        for mut r in pls {
            let sib = st.playlist_keys_in(parent.as_ref().map(|p| p.as_str()), None);
            set(&mut r, "folder_id", parent_json.clone());
            set(
                &mut r,
                "position",
                key_between(sib.last().map(|x| x.1.as_str()), None),
            );
            st.write("playlists", r, OutboxOp::Upsert);
        }
        st.tombstone("folders", id.as_str());
        st.tombstone("pins", &format!("folder\u{1f}{id}"));
        Ok(())
    }

    async fn folders(&self) -> Result<Vec<Folder>> {
        Ok(self.st().folders())
    }

    async fn move_playlist(
        &self,
        id: &SereneId,
        folder_id: Option<&SereneId>,
        at: InsertAt,
    ) -> Result<()> {
        let mut st = self.st();
        let mut row = st
            .live("playlists", id.as_str())
            .cloned()
            .ok_or_else(|| nf(format!("playlist {id}")))?;
        if let Some(f) = folder_id {
            st.folder(f.as_str())
                .ok_or_else(|| nf(format!("folder {f}")))?;
        }
        let sib = st.playlist_keys_in(folder_id.map(|f| f.as_str()), Some(id.as_str()));
        let (lo, hi) = State::insert_key(&sib, &at)?;
        set(&mut row, "folder_id", to_row(&folder_id.cloned()));
        set(
            &mut row,
            "position",
            key_between(lo.as_deref(), hi.as_deref()),
        );
        st.write("playlists", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn pin(&self, entity_type: EntityType, entity_id: &str) -> Result<()> {
        let mut st = self.st();
        let exists = match entity_type {
            EntityType::Liked => true,
            EntityType::Playlist => st.live("playlists", entity_id).is_some(),
            EntityType::Album => st.album(entity_id).is_some(),
            EntityType::Artist => st.artist(entity_id).is_some(),
            EntityType::Folder => st.folder(entity_id).is_some(),
            EntityType::Track => {
                return Err(SereneError::InvalidInput("songs cannot be pinned".into()));
            }
        };
        if !exists {
            return Err(nf(format!("{} {entity_id}", entity_type.as_str())));
        }
        let eid = if entity_type == EntityType::Liked {
            ""
        } else {
            entity_id
        };
        if st
            .live("pins", &format!("{}\u{1f}{eid}", entity_type.as_str()))
            .is_some()
        {
            return Ok(());
        }
        let mut pins: Vec<String> = st
            .live_rows("pins")
            .into_iter()
            .map(|r| s(r, "position"))
            .collect();
        pins.sort();
        let position = key_between(pins.last().map(String::as_str), None);
        st.write(
            "pins",
            json!({"entity_type": entity_type.as_str(), "entity_id": eid, "position": position}),
            OutboxOp::Upsert,
        );
        Ok(())
    }

    async fn unpin(&self, entity_type: EntityType, entity_id: &str) -> Result<()> {
        let eid = if entity_type == EntityType::Liked {
            ""
        } else {
            entity_id
        };
        self.st()
            .tombstone("pins", &format!("{}\u{1f}{eid}", entity_type.as_str()));
        Ok(())
    }

    async fn pins(&self) -> Result<Vec<Pin>> {
        let mut v: Vec<Pin> = self
            .st()
            .live_rows("pins")
            .into_iter()
            .filter_map(from_row)
            .collect();
        v.sort_by(|a, b| a.position.cmp(&b.position));
        Ok(v)
    }

    async fn library(&self, sort: LibrarySort, filter: LibraryFilter) -> Result<LibraryView> {
        let st = self.st();
        let liked_count = st.live_rows("likes").len() as u32;
        let downloaded: HashSet<String> = st
            .downloads
            .values()
            .filter(|d| d.status == DownloadStatus::Done)
            .map(|d| d.track_id.0.clone())
            .collect();
        let all_downloaded =
            |ids: &[String]| !ids.is_empty() && ids.iter().all(|t| downloaded.contains(t));

        // (entry, recency, creator)
        let mut entries: Vec<(LibraryEntry, EntityType, String, UnixMs, String)> = Vec::new();
        let liked_recent = st
            .live_rows("likes")
            .iter()
            .map(|r| i(r, "liked_at"))
            .max()
            .unwrap_or(0);
        let liked_ids: Vec<String> = st
            .live_rows("likes")
            .iter()
            .map(|r| s(r, "track_id"))
            .collect();
        let liked_ok = match filter {
            LibraryFilter::All | LibraryFilter::Playlists => true,
            LibraryFilter::Downloaded => all_downloaded(&liked_ids),
            _ => false,
        };
        if liked_ok {
            let rec = liked_recent.max(
                st.last_play_in_context(ContextType::Liked, None)
                    .unwrap_or(0),
            );
            entries.push((
                LibraryEntry::Liked { count: liked_count },
                EntityType::Liked,
                String::new(),
                rec,
                "You".into(),
            ));
        }
        let folders = st.folders();
        for p in st
            .playlist_rows()
            .iter()
            .filter_map(|r| st.playlist(&s(r, "id")))
        {
            let ids: Vec<String> = st
                .item_rows(p.id.as_str())
                .iter()
                .map(|r| s(r, "track_id"))
                .collect();
            let ok = match filter {
                LibraryFilter::All | LibraryFilter::Playlists => p.folder_id.is_none(),
                LibraryFilter::Downloaded => all_downloaded(&ids),
                _ => false,
            };
            if ok {
                let rec = p.updated_at.max(
                    st.last_play_in_context(ContextType::Playlist, Some(p.id.as_str()))
                        .unwrap_or(0),
                );
                let id = p.id.0.clone();
                entries.push((
                    LibraryEntry::Playlist { playlist: p },
                    EntityType::Playlist,
                    id,
                    rec,
                    "You".into(),
                ));
            }
        }
        if matches!(filter, LibraryFilter::All | LibraryFilter::Playlists) {
            for f in folders.iter().filter(|f| f.parent_id.is_none()) {
                let pls: Vec<Playlist> = st
                    .playlist_rows()
                    .iter()
                    .filter(|r| r.get("folder_id").and_then(Value::as_str) == Some(f.id.as_str()))
                    .filter_map(|r| st.playlist(&s(r, "id")))
                    .collect();
                let rec = pls
                    .iter()
                    .map(|p| {
                        p.updated_at.max(
                            st.last_play_in_context(ContextType::Playlist, Some(p.id.as_str()))
                                .unwrap_or(0),
                        )
                    })
                    .max()
                    .unwrap_or(0)
                    .max(f.updated_at);
                entries.push((
                    LibraryEntry::Folder {
                        folder: f.clone(),
                        playlist_count: pls.len() as u32,
                    },
                    EntityType::Folder,
                    f.id.0.clone(),
                    rec,
                    "You".into(),
                ));
            }
        }
        for r in st.live_rows("saved_albums") {
            let Some(album) = st.album(&s(r, "album_id")) else {
                continue;
            };
            let ids: Vec<String> = st
                .all_tracks()
                .into_iter()
                .filter(|t| t.album_id.as_ref() == Some(&album.id))
                .map(|t| t.id.0)
                .collect();
            let ok = match filter {
                LibraryFilter::All | LibraryFilter::Albums => true,
                LibraryFilter::Downloaded => all_downloaded(&ids),
                _ => false,
            };
            if ok {
                let saved_at = i(r, "saved_at");
                let rec = saved_at.max(
                    st.last_play_in_context(ContextType::Album, Some(album.id.as_str()))
                        .unwrap_or(0),
                );
                let (id, creator) = (album.id.0.clone(), album.artist_display.clone());
                entries.push((
                    LibraryEntry::Album { album, saved_at },
                    EntityType::Album,
                    id,
                    rec,
                    creator,
                ));
            }
        }
        if matches!(filter, LibraryFilter::All | LibraryFilter::Artists) {
            for r in st.live_rows("followed_artists") {
                let Some(artist) = st.artist(&s(r, "artist_id")) else {
                    continue;
                };
                let followed_at = i(r, "followed_at");
                let rec = followed_at.max(
                    st.last_play_in_context(ContextType::Artist, Some(artist.id.as_str()))
                        .unwrap_or(0),
                );
                let (id, creator) = (artist.id.0.clone(), artist.name.clone());
                entries.push((
                    LibraryEntry::Artist {
                        artist,
                        followed_at,
                    },
                    EntityType::Artist,
                    id,
                    rec,
                    creator,
                ));
            }
        }
        match sort {
            LibrarySort::Recent => entries.sort_by_key(|e| std::cmp::Reverse(e.3)),
            LibrarySort::Alphabetical => {
                entries.sort_by_key(|e| normalise(&Self::library_entry_name(&e.0)))
            }
            LibrarySort::Creator => entries
                .sort_by_key(|e| (normalise(&e.4), normalise(&Self::library_entry_name(&e.0)))),
        }
        let mut pins: Vec<Pin> = st
            .live_rows("pins")
            .into_iter()
            .filter_map(from_row)
            .collect();
        pins.sort_by(|a, b| a.position.cmp(&b.position));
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
                .find(|e| e.1 == p.entity_type && e.2 == eid)
                .map(|e| e.0.clone());
            let entry = found.or_else(|| match p.entity_type {
                // Pinned playlists inside folders still show when the filter allows playlists.
                EntityType::Playlist
                    if matches!(filter, LibraryFilter::All | LibraryFilter::Playlists) =>
                {
                    st.playlist(&eid)
                        .map(|playlist| LibraryEntry::Playlist { playlist })
                }
                _ => None,
            });
            if let Some(e) = entry {
                view.pinned.push(e);
            }
        }
        view.items = entries
            .into_iter()
            .filter(|e| !pinned_keys.contains(&(e.1, e.2.clone())))
            .map(|e| e.0)
            .collect();
        Ok(view)
    }

    async fn search(&self, text: &str, limit: u32) -> Result<LibrarySearchResults> {
        let st = self.st();
        let lim = limit as usize;
        let q = normalise(text);
        let rank = |title: &str| {
            if normalise(title).starts_with(&q) {
                0
            } else {
                1
            }
        };
        let mut tracks: Vec<Track> = st
            .all_tracks()
            .into_iter()
            .filter(|t| {
                matches_words(
                    &format!(
                        "{} {} {}",
                        t.title,
                        t.artist_display,
                        t.album_title.clone().unwrap_or_default()
                    ),
                    text,
                )
            })
            .collect();
        tracks.sort_by_key(|t| (rank(&t.title), normalise(&t.title)));
        tracks.truncate(lim);
        let mut albums: Vec<Album> = st
            .all_albums()
            .into_iter()
            .filter(|a| matches_words(&format!("{} {}", a.title, a.artist_display), text))
            .collect();
        albums.sort_by_key(|a| (rank(&a.title), normalise(&a.title)));
        albums.truncate(lim);
        let mut artists: Vec<Artist> = st
            .all_artists()
            .into_iter()
            .filter(|a| matches_words(&a.name, text))
            .collect();
        artists.sort_by_key(|a| (rank(&a.name), normalise(&a.name)));
        artists.truncate(lim);
        let mut playlists: Vec<Playlist> = st
            .playlist_rows()
            .iter()
            .filter_map(|r| st.playlist(&s(r, "id")))
            .filter(|p| {
                matches_words(
                    &format!("{} {}", p.name, p.description.clone().unwrap_or_default()),
                    text,
                )
            })
            .collect();
        playlists.sort_by_key(|p| (rank(&p.name), normalise(&p.name)));
        playlists.truncate(lim);
        Ok(LibrarySearchResults {
            tracks,
            albums,
            artists,
            playlists,
        })
    }

    async fn set_stream_pick(
        &self,
        track_id: &SereneId,
        plugin_id: &str,
        source_ref: &str,
        label: Option<&str>,
    ) -> Result<()> {
        let mut st = self.st();
        st.track(track_id.as_str())
            .ok_or_else(|| nf(format!("track {track_id}")))?;
        st.write(
            "stream_picks",
            json!({"track_id": track_id.0, "plugin_id": plugin_id, "source_ref": source_ref, "label": label}),
            OutboxOp::Upsert,
        );
        Ok(())
    }

    async fn stream_pick(
        &self,
        track_id: &SereneId,
    ) -> Result<Option<(PluginId, String, Option<String>)>> {
        Ok(self.st().live("stream_picks", track_id.as_str()).map(|r| {
            (
                s(r, "plugin_id"),
                s(r, "source_ref"),
                r.get("label").and_then(Value::as_str).map(str::to_string),
            )
        }))
    }

    async fn clear_stream_pick(&self, track_id: &SereneId) -> Result<()> {
        self.st().tombstone("stream_picks", track_id.as_str());
        Ok(())
    }

    async fn record_play(&self, event: &PlayEvent) -> Result<()> {
        let mut st = self.st();
        if st.live("play_events", event.id.as_str()).is_some() {
            return Ok(());
        }
        let row = to_row(event);
        if event.private {
            let key = event.id.0.clone();
            st.tables
                .entry("play_events".into())
                .or_default()
                .insert(key, row);
        } else {
            st.write("play_events", row, OutboxOp::Insert);
        }
        Ok(())
    }

    async fn add_pending_plays(&self, plays: &[PendingPlay]) -> Result<u32> {
        let mut st = self.st();
        let mut added = 0;
        for p in plays {
            if st.pending.contains_key(&p.id) || st.live("play_events", &p.id).is_some() {
                continue;
            }
            st.pending.insert(p.id.clone(), (p.clone(), false));
            added += 1;
        }
        Ok(added)
    }

    async fn pending_songs(&self, limit: u32) -> Result<Vec<PendingSong>> {
        let st = self.st();
        let mut counts: BTreeMap<(String, String), u32> = BTreeMap::new();
        for (p, unmatched) in st.pending.values() {
            if !unmatched {
                *counts
                    .entry((p.title.clone(), p.artist.clone()))
                    .or_default() += 1;
            }
        }
        let mut v: Vec<PendingSong> = counts
            .into_iter()
            .map(|((title, artist), plays)| PendingSong {
                title,
                artist,
                plays,
            })
            .collect();
        v.sort_by(|a, b| {
            b.plays
                .cmp(&a.plays)
                .then(a.title.cmp(&b.title))
                .then(a.artist.cmp(&b.artist))
        });
        v.truncate(limit as usize);
        Ok(v)
    }

    async fn pending_plays_for(&self, title: &str, artist: &str) -> Result<Vec<PendingPlay>> {
        let mut v: Vec<PendingPlay> = self
            .st()
            .pending
            .values()
            .filter(|(p, _)| p.title == title && p.artist == artist)
            .map(|(p, _)| p.clone())
            .collect();
        v.sort_by_key(|p| p.started_at);
        Ok(v)
    }

    async fn link_pending_song(
        &self,
        title: &str,
        artist: &str,
        events: &[PlayEvent],
    ) -> Result<()> {
        for e in events {
            self.record_play(e).await?;
        }
        self.st()
            .pending
            .retain(|_, (p, _)| !(p.title == title && p.artist == artist));
        Ok(())
    }

    async fn mark_pending_unmatched(&self, title: &str, artist: &str) -> Result<()> {
        for (p, unmatched) in self.st().pending.values_mut() {
            if p.title == title && p.artist == artist {
                *unmatched = true;
            }
        }
        Ok(())
    }

    async fn pending_counts(&self) -> Result<PendingCounts> {
        let st = self.st();
        let mut out = PendingCounts::default();
        let mut songs = std::collections::HashSet::new();
        let mut bad = std::collections::HashSet::new();
        for (p, unmatched) in st.pending.values() {
            let key = (p.title.as_str(), p.artist.as_str());
            if *unmatched {
                out.unmatched_plays += 1;
                bad.insert(key);
            } else {
                out.plays += 1;
                songs.insert(key);
            }
        }
        out.songs = songs.len() as u32;
        out.unmatched_songs = bad.len() as u32;
        Ok(out)
    }

    async fn import_songs(&self, song_keys: &[String]) -> Result<Vec<ImportSong>> {
        let st = self.st();
        Ok(song_keys
            .iter()
            .filter_map(|k| st.import_songs.get(k).cloned())
            .collect())
    }

    async fn save_import_file(
        &self,
        name: &str,
        songs: &[ImportSong],
        plays: &[PlayEvent],
    ) -> Result<u32> {
        let mut added = 0;
        for e in plays {
            if self.st().live("tracks", e.track_id.as_str()).is_none() {
                return Err(SereneError::NotFound(format!("track {}", e.track_id)));
            }
            let new = self.st().live("play_events", e.id.as_str()).is_none();
            if new {
                self.record_play(e).await?;
                added += 1;
            }
        }
        let mut st = self.st();
        let mut keys = Vec::new();
        for s in songs {
            st.import_songs
                .entry(s.song_key.clone())
                .and_modify(|k| k.plays += s.plays)
                .or_insert_with(|| s.clone());
            keys.push(s.song_key.clone());
        }
        st.import_files
            .push((name.to_string(), added, now_ms(), keys));
        Ok(added)
    }

    async fn waiting_import_songs(&self, limit: u32) -> Result<Vec<ImportSong>> {
        let mut v: Vec<ImportSong> = self
            .st()
            .import_songs
            .values()
            .filter(|s| s.status == ImportSongStatus::Waiting)
            .cloned()
            .collect();
        v.sort_by(|a, b| b.plays.cmp(&a.plays).then(a.song_key.cmp(&b.song_key)));
        v.truncate(limit as usize);
        Ok(v)
    }

    async fn set_import_song_status(&self, song_key: &str, status: ImportSongStatus) -> Result<()> {
        if let Some(s) = self.st().import_songs.get_mut(song_key) {
            s.status = status;
        }
        Ok(())
    }

    async fn import_files(&self) -> Result<Vec<ImportFileProgress>> {
        let st = self.st();
        Ok(st
            .import_files
            .iter()
            .rev()
            .map(|(name, plays, at, keys)| {
                let of = |want: ImportSongStatus| {
                    keys.iter()
                        .filter(|k| st.import_songs.get(*k).is_some_and(|s| s.status == want))
                        .count() as u32
                };
                ImportFileProgress {
                    name: name.clone(),
                    plays: *plays,
                    songs: keys.len() as u32,
                    songs_found: of(ImportSongStatus::Found),
                    songs_not_found: of(ImportSongStatus::NotFound),
                    added_at: *at,
                }
            })
            .collect())
    }

    async fn play_events(&self, range: TimeRange, include_private: bool) -> Result<Vec<PlayEvent>> {
        Ok(self
            .st()
            .play_events()
            .into_iter()
            .filter(|e| range.contains(e.started_at) && (include_private || !e.private))
            .collect())
    }

    async fn first_play_at(&self) -> Result<Option<UnixMs>> {
        Ok(self
            .st()
            .play_events()
            .into_iter()
            .filter(|e| !e.private)
            .map(|e| e.started_at)
            .min())
    }

    async fn recently_played(&self, limit: u32) -> Result<Vec<RecentItem>> {
        let st = self.st();
        let mut seen = HashSet::new();
        let mut out = Vec::new();
        let mut events = st.play_events();
        events.reverse();
        for e in events.into_iter().filter(|e| !e.private) {
            let (ct, cid) = match (e.context_type, e.context_id.clone()) {
                (Some(ContextType::Liked), _) => (ContextType::Liked, String::new()),
                (Some(ct), Some(id)) if !id.is_empty() => (ct, id),
                (Some(ct), _) => (ct, e.track_id.0.clone()),
                (None, _) => (ContextType::Other, e.track_id.0.clone()),
            };
            if !seen.insert((ct, cid.clone())) {
                continue;
            }
            let track = st.track(e.track_id.as_str());
            let (title, subtitle, artwork_url) = match ct {
                ContextType::Album => match st.album(&cid) {
                    Some(a) => (a.title, Some(a.artist_display), a.artwork_url),
                    None => continue,
                },
                ContextType::Playlist => match st.playlist(&cid) {
                    Some(p) => (p.name, Some("Playlist".into()), p.cover_url),
                    None => continue,
                },
                ContextType::Artist => match st.artist(&cid) {
                    Some(a) => (a.name, Some("Artist".into()), a.artwork_url),
                    None => continue,
                },
                ContextType::Liked => (
                    "Liked Songs".into(),
                    Some(format!("{} songs", st.live_rows("likes").len())),
                    None,
                ),
                ContextType::Mix if st.mixes.contains_key(&cid) => {
                    let m = &st.mixes[&cid];
                    (
                        m.title.clone(),
                        m.subtitle.clone(),
                        m.artwork_urls.first().cloned(),
                    )
                }
                _ => match &track {
                    Some(t) if cid == t.id.0 => (
                        t.title.clone(),
                        Some(t.artist_display.clone()),
                        t.artwork_url.clone(),
                    ),
                    _ => (cid.clone(), None, None),
                },
            };
            out.push(RecentItem {
                context_type: ct,
                context_id: cid,
                title,
                subtitle,
                artwork_url,
                last_played_at: e.started_at,
            });
            if out.len() >= limit as usize {
                break;
            }
        }
        Ok(out)
    }

    async fn save_playback_state(&self, state: &QueueState) -> Result<()> {
        let mut row = to_row(state);
        set(&mut row, "id", "current");
        set(
            &mut row,
            "track_id",
            to_row(&state.current().map(|c| c.track_id.clone())),
        );
        self.st().write("playback_state", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn playback_state(&self) -> Result<Option<QueueState>> {
        Ok(self
            .st()
            .live("playback_state", "current")
            .and_then(from_row))
    }

    async fn setting(&self, key: &str) -> Result<Option<Value>> {
        Ok(self
            .st()
            .live("settings", key)
            .and_then(|r| r.get("value").cloned()))
    }

    async fn set_setting(&self, key: &str, value: &Value) -> Result<()> {
        if key.is_empty() {
            return Err(SereneError::InvalidInput("empty setting key".into()));
        }
        self.st().write(
            "settings",
            json!({"key": key, "value": value}),
            OutboxOp::Upsert,
        );
        Ok(())
    }

    async fn settings(&self) -> Result<BTreeMap<String, Value>> {
        Ok(self
            .st()
            .live_rows("settings")
            .into_iter()
            .map(|r| (s(r, "key"), r.get("value").cloned().unwrap_or(Value::Null)))
            .collect())
    }

    async fn device_setting(&self, key: &str) -> Result<Option<Value>> {
        Ok(self.st().device_settings.get(key).cloned())
    }

    async fn set_device_setting(&self, key: &str, value: &Value) -> Result<()> {
        self.st().device_settings.insert(key.into(), value.clone());
        Ok(())
    }

    async fn register_device(&self, name: &str, platform: Platform) -> Result<Device> {
        let mut st = self.st();
        let id = st.device_id.clone();
        let now = now_ms();
        let first = st
            .live("devices", id.as_str())
            .map(|r| i(r, "first_seen_at"))
            .unwrap_or(now);
        let d = Device {
            id,
            name: name.into(),
            platform,
            first_seen_at: first,
            last_seen_at: now,
        };
        st.write("devices", to_row(&d), OutboxOp::Upsert);
        Ok(d)
    }

    async fn devices(&self) -> Result<Vec<Device>> {
        Ok(self
            .st()
            .live_rows("devices")
            .into_iter()
            .filter_map(from_row)
            .collect())
    }

    async fn save_mixes(&self, mixes: &[Mix]) -> Result<()> {
        let mut st = self.st();
        for m in mixes {
            st.mixes.insert(m.id.clone(), m.clone());
        }
        Ok(())
    }

    async fn mixes(&self) -> Result<Vec<Mix>> {
        Ok(self.st().mixes.values().cloned().collect())
    }

    async fn delete_mixes(&self, ids: &[String]) -> Result<()> {
        let mut st = self.st();
        for id in ids {
            st.mixes.remove(id);
        }
        Ok(())
    }
}

#[async_trait]
impl PluginStore for FakeLibraryStore {
    async fn add_repo(&self, url: &str, name: Option<&str>) -> Result<RepoInfo> {
        if url.trim().is_empty() {
            return Err(SereneError::InvalidInput("empty repo url".into()));
        }
        let mut st = self.st();
        let old: Option<RepoInfo> = st.live("repos", url).and_then(from_row);
        let info = RepoInfo {
            url: url.into(),
            name: name
                .map(str::to_string)
                .or(old.as_ref().and_then(|o| o.name.clone())),
            enabled: true,
            added_at: old.as_ref().map(|o| o.added_at).unwrap_or_else(now_ms),
            last_fetched_at: Some(now_ms()),
        };
        st.write("repos", to_row(&info), OutboxOp::Upsert);
        Ok(info)
    }

    async fn remove_repo(&self, url: &str) -> Result<()> {
        if !self.st().tombstone("repos", url) {
            return Err(nf(format!("repo {url}")));
        }
        Ok(())
    }

    async fn repos(&self) -> Result<Vec<RepoInfo>> {
        Ok(self
            .st()
            .live_rows("repos")
            .into_iter()
            .filter_map(from_row)
            .collect())
    }

    async fn save_plugin(&self, plugin: &InstalledPlugin, files: &[RepoFile]) -> Result<()> {
        let mut st = self.st();
        let mut row = to_row(plugin);
        set(&mut row, "id", plugin.manifest.id.clone());
        set(&mut row, "version", plugin.manifest.version.clone());
        st.write("plugins", row, OutboxOp::Upsert);
        st.plugin_files
            .insert(plugin.manifest.id.clone(), files.to_vec());
        Ok(())
    }

    async fn remove_plugin(&self, plugin_id: &str) -> Result<()> {
        let mut st = self.st();
        if !st.tombstone("plugins", plugin_id) {
            return Err(nf(format!("plugin {plugin_id}")));
        }
        let keys: Vec<String> = st
            .live_rows("plugin_settings")
            .into_iter()
            .filter(|r| s(r, "plugin_id") == plugin_id)
            .map(|r| format!("{plugin_id}\u{1f}{}", s(r, "key")))
            .collect();
        for k in keys {
            st.tombstone("plugin_settings", &k);
        }
        st.plugin_files.remove(plugin_id);
        st.plugin_cache.retain(|(p, _), _| p != plugin_id);
        Ok(())
    }

    async fn plugin(&self, plugin_id: &str) -> Result<Option<InstalledPlugin>> {
        Ok(self.st().live("plugins", plugin_id).and_then(from_row))
    }

    async fn plugins(&self) -> Result<Vec<InstalledPlugin>> {
        Ok(self
            .st()
            .live_rows("plugins")
            .into_iter()
            .filter_map(from_row)
            .collect())
    }

    async fn plugin_files(&self, plugin_id: &str) -> Result<Vec<RepoFile>> {
        Ok(self
            .st()
            .plugin_files
            .get(plugin_id)
            .cloned()
            .unwrap_or_default())
    }

    async fn set_plugin_enabled(&self, plugin_id: &str, enabled: bool) -> Result<()> {
        let mut st = self.st();
        let mut row = st
            .live("plugins", plugin_id)
            .cloned()
            .ok_or_else(|| nf(format!("plugin {plugin_id}")))?;
        set(&mut row, "enabled", enabled);
        st.write("plugins", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn set_source_rank(&self, plugin_id: &str, rank: Option<i32>) -> Result<()> {
        let mut st = self.st();
        let mut row = st
            .live("plugins", plugin_id)
            .cloned()
            .ok_or_else(|| nf(format!("plugin {plugin_id}")))?;
        set(&mut row, "source_rank", to_row(&rank));
        st.write("plugins", row, OutboxOp::Upsert);
        Ok(())
    }

    async fn plugin_settings(&self, plugin_id: &str) -> Result<BTreeMap<String, (Value, bool)>> {
        Ok(self
            .st()
            .live_rows("plugin_settings")
            .into_iter()
            .filter(|r| s(r, "plugin_id") == plugin_id)
            .map(|r| {
                (
                    s(r, "key"),
                    (
                        r.get("value_json").cloned().unwrap_or(Value::Null),
                        r.get("is_secret").and_then(Value::as_bool).unwrap_or(false),
                    ),
                )
            })
            .collect())
    }

    async fn set_plugin_setting(
        &self,
        plugin_id: &str,
        key: &str,
        value: &Value,
        is_secret: bool,
    ) -> Result<()> {
        let mut st = self.st();
        st.live("plugins", plugin_id)
            .ok_or_else(|| nf(format!("plugin {plugin_id}")))?;
        st.write(
            "plugin_settings",
            json!({"plugin_id": plugin_id, "key": key, "value_json": value, "is_secret": is_secret}),
            OutboxOp::Upsert,
        );
        Ok(())
    }

    async fn cache_get(&self, plugin_id: &str, key: &str) -> Result<Option<Value>> {
        let now = now_ms();
        Ok(self
            .st()
            .plugin_cache
            .get(&(plugin_id.to_string(), key.to_string()))
            .filter(|(_, exp)| *exp > now)
            .map(|(v, _)| v.clone()))
    }

    async fn cache_set(
        &self,
        plugin_id: &str,
        key: &str,
        value: &Value,
        ttl_seconds: u32,
    ) -> Result<()> {
        let exp = now_ms() + ttl_seconds as i64 * 1000;
        self.st()
            .plugin_cache
            .insert((plugin_id.into(), key.into()), (value.clone(), exp));
        Ok(())
    }

    async fn cache_delete(&self, plugin_id: &str, key: &str) -> Result<()> {
        self.st()
            .plugin_cache
            .remove(&(plugin_id.to_string(), key.to_string()));
        Ok(())
    }

    async fn cache_purge_expired(&self) -> Result<u32> {
        let now = now_ms();
        let mut st = self.st();
        let before = st.plugin_cache.len();
        st.plugin_cache.retain(|_, (_, exp)| *exp > now);
        Ok((before - st.plugin_cache.len()) as u32)
    }

    async fn record_health(&self, o: &CallOutcome) -> Result<()> {
        let day = chrono::DateTime::from_timestamp_millis(o.at)
            .unwrap_or_default()
            .format("%Y-%m-%d")
            .to_string();
        let mut st = self.st();
        let row = st.health.entry((o.plugin_id.clone(), day)).or_default();
        row.calls += 1;
        row.total_ms += o.duration_ms as u64;
        if o.ok {
            row.last_ok_at = Some(row.last_ok_at.unwrap_or(0).max(o.at));
        } else {
            row.failures += 1;
            row.last_error = o.error.clone().or(Some("failed".into()));
        }
        if o.timed_out {
            row.timeouts += 1;
        }
        Ok(())
    }

    async fn health(&self, days: u32) -> Result<Vec<SourceHealth>> {
        let from = (super::util::today_utc() - chrono::Duration::days(days.max(1) as i64 - 1))
            .format("%Y-%m-%d")
            .to_string();
        let st = self.st();
        let mut sums: BTreeMap<String, (HealthRow, String)> = BTreeMap::new();
        for ((plugin, day), r) in st.health.iter().filter(|((_, d), _)| *d >= from) {
            let (acc, last_day) = sums.entry(plugin.clone()).or_default();
            acc.calls += r.calls;
            acc.failures += r.failures;
            acc.timeouts += r.timeouts;
            acc.total_ms += r.total_ms;
            acc.last_ok_at = acc.last_ok_at.max(r.last_ok_at);
            if r.last_error.is_some() && *day >= *last_day {
                acc.last_error = r.last_error.clone();
                *last_day = day.clone();
            }
        }
        Ok(sums
            .into_iter()
            .map(|(plugin_id, (r, _))| SourceHealth {
                plugin_id,
                status: HealthStatus::Unknown,
                calls: r.calls,
                failures: r.failures,
                timeouts: r.timeouts,
                success_rate: if r.calls == 0 {
                    0.0
                } else {
                    (r.calls - r.failures) as f32 / r.calls as f32
                },
                avg_ms: if r.calls == 0 {
                    0
                } else {
                    (r.total_ms / r.calls as u64) as u32
                },
                last_error: r.last_error,
                last_ok_at: r.last_ok_at,
            })
            .collect())
    }
}

#[async_trait]
impl DeviceStore for FakeLibraryStore {
    async fn download(&self, track_id: &SereneId) -> Result<Option<DownloadItem>> {
        Ok(self.st().downloads.get(track_id.as_str()).cloned())
    }

    async fn downloads(&self, status: Option<DownloadStatus>) -> Result<Vec<DownloadItem>> {
        let mut v: Vec<DownloadItem> = self
            .st()
            .downloads
            .values()
            .filter(|d| status.is_none_or(|s| d.status == s))
            .cloned()
            .collect();
        v.sort_by_key(|d| d.requested_at);
        Ok(v)
    }

    async fn upsert_download(&self, item: &DownloadItem) -> Result<()> {
        self.st()
            .downloads
            .insert(item.track_id.0.clone(), item.clone());
        Ok(())
    }

    async fn delete_download(&self, track_id: &SereneId) -> Result<()> {
        self.st().downloads.remove(track_id.as_str());
        Ok(())
    }

    async fn touch_download(&self, track_id: &SereneId, at: UnixMs) -> Result<()> {
        let mut st = self.st();
        let d = st
            .downloads
            .get_mut(track_id.as_str())
            .ok_or_else(|| nf(format!("download {track_id}")))?;
        d.last_played_at = Some(at);
        Ok(())
    }

    async fn download_rules(&self) -> Result<DownloadRules> {
        Ok(self.st().download_rules.clone())
    }

    async fn set_download_rules(&self, rules: &DownloadRules) -> Result<()> {
        self.st().download_rules = rules.clone();
        Ok(())
    }

    async fn add_mobile_usage(&self, month: &str, bytes: u64) -> Result<()> {
        *self.st().mobile_usage.entry(month.into()).or_insert(0) += bytes;
        Ok(())
    }

    async fn mobile_usage(&self, month: &str) -> Result<u64> {
        Ok(self.st().mobile_usage.get(month).copied().unwrap_or(0))
    }

    async fn add_play_day(&self, track_id: &SereneId, day: &str) -> Result<()> {
        *self
            .st()
            .play_days
            .entry((track_id.as_str().to_string(), day.to_string()))
            .or_insert(0) += 1;
        Ok(())
    }

    async fn play_days(&self, track_id: &SereneId, since_day: &str) -> Result<Vec<u32>> {
        Ok(self
            .st()
            .play_days
            .iter()
            .filter(|((t, d), _)| t == track_id.as_str() && d.as_str() >= since_day)
            .map(|(_, n)| *n)
            .collect())
    }

    async fn prune_play_days(&self, before_day: &str) -> Result<()> {
        self.st()
            .play_days
            .retain(|(_, d), _| d.as_str() >= before_day);
        Ok(())
    }

    async fn add_local_folder(&self, path: &str) -> Result<LocalFolder> {
        if path.trim().is_empty() {
            return Err(SereneError::InvalidInput("empty folder path".into()));
        }
        let mut st = self.st();
        let f = st
            .local_folders
            .entry(path.into())
            .or_insert_with(|| LocalFolder {
                path: path.into(),
                added_at: now_ms(),
                last_scan_at: None,
                file_count: 0,
            })
            .clone();
        let count = st
            .local_files
            .values()
            .filter(|lf| lf.folder_path == path)
            .count() as u32;
        Ok(LocalFolder {
            file_count: count,
            ..f
        })
    }

    async fn remove_local_folder(&self, path: &str) -> Result<()> {
        let mut st = self.st();
        if st.local_folders.remove(path).is_none() {
            return Err(nf(format!("folder {path}")));
        }
        st.local_files.retain(|_, f| f.folder_path != path);
        Ok(())
    }

    async fn local_folders(&self) -> Result<Vec<LocalFolder>> {
        let st = self.st();
        Ok(st
            .local_folders
            .values()
            .map(|f| LocalFolder {
                file_count: st
                    .local_files
                    .values()
                    .filter(|lf| lf.folder_path == f.path)
                    .count() as u32,
                ..f.clone()
            })
            .collect())
    }

    async fn set_folder_scanned(&self, path: &str, at: UnixMs) -> Result<()> {
        let mut st = self.st();
        let f = st
            .local_folders
            .get_mut(path)
            .ok_or_else(|| nf(format!("folder {path}")))?;
        f.last_scan_at = Some(at);
        Ok(())
    }

    async fn upsert_local_file(&self, file: &LocalFile) -> Result<()> {
        self.st()
            .local_files
            .insert(file.path.clone(), file.clone());
        Ok(())
    }

    async fn remove_local_file(&self, path: &str) -> Result<()> {
        self.st().local_files.remove(path);
        Ok(())
    }

    async fn local_files(&self, folder_path: Option<&str>) -> Result<Vec<LocalFile>> {
        Ok(self
            .st()
            .local_files
            .values()
            .filter(|f| folder_path.is_none_or(|p| f.folder_path == p))
            .cloned()
            .collect())
    }

    async fn local_file_for_track(&self, track_id: &SereneId) -> Result<Option<LocalFile>> {
        Ok(self
            .st()
            .local_files
            .values()
            .find(|f| f.track_id.as_ref() == Some(track_id))
            .cloned())
    }
}

#[async_trait]
impl SyncStore for FakeLibraryStore {
    async fn outbox(&self, limit: u32) -> Result<Vec<OutboxEntry>> {
        Ok(self
            .st()
            .outbox
            .iter()
            .take(limit as usize)
            .cloned()
            .collect())
    }

    async fn outbox_len(&self) -> Result<u32> {
        Ok(self.st().outbox.len() as u32)
    }

    async fn ack_outbox(&self, seqs: &[i64]) -> Result<()> {
        let set: HashSet<i64> = seqs.iter().copied().collect();
        self.st().outbox.retain(|e| !set.contains(&e.seq));
        Ok(())
    }

    async fn fail_outbox(&self, seq: i64, error: &str) -> Result<()> {
        let mut st = self.st();
        let e = st
            .outbox
            .iter_mut()
            .find(|e| e.seq == seq)
            .ok_or_else(|| nf(format!("outbox entry {seq}")))?;
        e.attempts += 1;
        e.last_error = Some(error.into());
        Ok(())
    }

    async fn sync_state(&self, key: &str) -> Result<Option<Value>> {
        Ok(self.st().sync_state.get(key).cloned())
    }

    async fn set_sync_state(&self, key: &str, value: &Value) -> Result<()> {
        self.st().sync_state.insert(key.into(), value.clone());
        Ok(())
    }

    async fn apply_remote(&self, table: &str, rows: &[Value]) -> Result<(u32, u32)> {
        key_columns(table)
            .ok_or_else(|| SereneError::InvalidInput(format!("unknown synced table {table}")))?;
        let mut st = self.st();
        let (mut applied, mut skipped) = (0u32, 0u32);
        for row in rows {
            if !row.is_object() {
                return Err(SereneError::InvalidInput(format!(
                    "{table} row is not an object"
                )));
            }
            let mut row = row.clone();
            if let Some(o) = row.as_object_mut() {
                o.remove("user_id");
            }
            let key = row_key(table, &row)?;
            let existing = st.table(table).and_then(|m| m.get(&key)).cloned();
            if table == "play_events" {
                if existing.is_some() {
                    skipped += 1;
                } else {
                    st.tables.entry(table.into()).or_default().insert(key, row);
                    applied += 1;
                }
                continue;
            }
            if row.get("updated_at").and_then(Value::as_i64).is_none() {
                return Err(SereneError::InvalidInput(format!(
                    "{table} row without updated_at"
                )));
            }
            if row.get("deleted").is_none() {
                set(&mut row, "deleted", false);
            } else if let Some(n) = row.get("deleted").and_then(Value::as_i64) {
                set(&mut row, "deleted", n != 0);
            }
            let newer = existing.as_ref().is_none_or(|e| lww(&row) > lww(e));
            if newer {
                st.tables.entry(table.into()).or_default().insert(key, row);
                applied += 1;
            } else {
                skipped += 1;
            }
        }
        Ok((applied, skipped))
    }

    async fn export_all(&self) -> Result<BackupData> {
        let st = self.st();
        let mut tables = BTreeMap::new();
        for (t, _) in SYNCED_TABLES {
            let rows: Vec<Value> = st
                .table(t)
                .map(|m| {
                    m.values()
                        .filter(|r| {
                            !(*t == "play_events"
                                && r.get("private").and_then(Value::as_bool).unwrap_or(false))
                        })
                        .cloned()
                        .collect()
                })
                .unwrap_or_default();
            tables.insert(t.to_string(), rows);
        }
        Ok(BackupData {
            version: 1,
            created_at: now_ms(),
            device_id: st.device_id.0.clone(),
            tables,
        })
    }

    async fn import_all(&self, data: &BackupData) -> Result<RestoreReport> {
        if data.version != 1 {
            return Err(SereneError::InvalidInput(format!(
                "unsupported backup version {}",
                data.version
            )));
        }
        let mut report = RestoreReport::default();
        for t in self.synced_tables() {
            if let Some(rows) = data.tables.get(&t) {
                let (applied, _) = self.apply_remote(&t, rows).await?;
                report.tables.push((t, applied));
            }
        }
        report.finished_at = now_ms();
        Ok(report)
    }

    fn synced_tables(&self) -> Vec<String> {
        SYNCED_TABLES.iter().map(|(t, _)| t.to_string()).collect()
    }
}

/// Current month as "YYYY-MM" (UTC), as used by mobile data usage.
pub fn current_month() -> String {
    State::mobile_month_now()
}
