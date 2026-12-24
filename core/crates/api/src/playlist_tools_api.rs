//! Playlist helpers for the import list, the playlist page and the Add to
//! playlist sheet: "already imported" lookups, "update this playlist",
//! duplicate checks and covers made from a playlist's songs.
//!
//! Where an imported playlist came from is kept in the device settings
//! (`import.origin.<playlist id>`), with two lookup keys (`import.src.url|...`
//! and `import.src.id|<plugin>|<source id>`) pointing back at the playlist.
//! Device settings are local, so on another device the lookup falls back to
//! the synced `import_source_url` of the playlist.

use crate::state;
use futures::StreamExt;
use serde::{Deserialize, Serialize};
use serene_types as st;
use serene_types::traits::LibraryStore;
use std::collections::HashSet;

/// How many songs an update matches at the same time.
const UPDATE_CONCURRENCY: usize = 4;

fn sid(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

// --- shapes the app sees ---------------------------------------------------

/// A source playlist the import list wants to look up. Give the plugin and
/// the id the plugin uses for it, or the link, or both.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PlaylistSourceRef {
    pub plugin_id: String,
    pub source_id: Option<String>,
    pub url: Option<String>,
}

/// A Serene playlist that was imported from a source.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ImportedPlaylistInfo {
    pub playlist_id: String,
    pub name: String,
    pub song_count: u32,
    pub imported_at_ms: i64,
    pub last_updated_ms: i64,
}

/// What "Update" did.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct UpdateResult {
    /// Songs added to the playlist.
    pub added: u32,
    /// Source songs that were already in the playlist.
    pub skipped_existing: u32,
}

/// Where a playlist was imported from (for the playlist page).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlaylistOrigin {
    pub plugin_id: String,
    pub url: String,
    pub last_updated_ms: i64,
}

// --- stored origin ------------------------------------------------------------

#[derive(Debug, Clone, Serialize, Deserialize)]
struct StoredOrigin {
    plugin_id: String,
    #[serde(default)]
    source_id: Option<String>,
    url: String,
    imported_at_ms: i64,
    last_updated_ms: i64,
}

fn origin_key(playlist_id: &str) -> String {
    format!("import.origin.{playlist_id}")
}

fn url_index_key(url: &str) -> String {
    format!("import.src.url|{}", normalise_url(url))
}

fn id_index_key(plugin_id: &str, source_id: &str) -> String {
    format!("import.src.id|{plugin_id}|{source_id}")
}

/// A link in a comparable form: no scheme, `www.` or trailing slash, host in
/// lower case, and only the `list` query value kept (YouTube style links).
fn normalise_url(url: &str) -> String {
    let u = url.trim();
    if let Some(rest) = u.strip_prefix("spotify:") {
        return format!("spotify:{}", rest.to_lowercase());
    }
    let u = u.split_once("://").map(|x| x.1).unwrap_or(u);
    let (path, query) = match u.split_once('?') {
        Some((p, q)) => (p, q.split('#').next().unwrap_or("")),
        None => (u.split('#').next().unwrap_or(u), ""),
    };
    let path = path.split('#').next().unwrap_or(path).trim_end_matches('/');
    let (host, rest) = match path.split_once('/') {
        Some((h, r)) => (h, format!("/{r}")),
        None => (path, String::new()),
    };
    let host = host.to_lowercase();
    let host = host.strip_prefix("www.").unwrap_or(&host).to_string();
    let list = query
        .split('&')
        .find_map(|kv| kv.strip_prefix("list="))
        .map(|v| format!("?list={v}"))
        .unwrap_or_default();
    format!("{host}{rest}{list}")
}

/// The playlist's own id inside a link, when it has an obvious one:
/// `.../playlist/<id>`, `spotify:playlist:<id>`, `?list=<id>`.
pub(crate) fn source_id_from_url(url: &str) -> Option<String> {
    let u = url.trim();
    if let Some(rest) = u.strip_prefix("spotify:") {
        return rest
            .rsplit(':')
            .next()
            .filter(|s| !s.is_empty())
            .map(String::from);
    }
    let (path, query) = match u.split_once('?') {
        Some((p, q)) => (p, q),
        None => (u, ""),
    };
    if let Some(v) = query.split('&').find_map(|kv| kv.strip_prefix("list=")) {
        let v = v.split('#').next().unwrap_or(v);
        if !v.is_empty() {
            return Some(v.to_string());
        }
    }
    let segs: Vec<&str> = path
        .split_once("://")
        .map(|x| x.1)
        .unwrap_or(path)
        .split('/')
        .skip(1)
        .filter(|s| !s.is_empty())
        .collect();
    for (i, s) in segs.iter().enumerate() {
        if matches!(*s, "playlist" | "playlists" | "browse" | "album" | "sets") {
            if let Some(next) = segs.get(i + 1) {
                return Some(next.split('#').next().unwrap_or(next).to_string());
            }
        }
    }
    None
}

async fn load_origin(lib: &dyn LibraryStore, playlist_id: &str) -> Option<StoredOrigin> {
    let v = lib
        .device_setting(&origin_key(playlist_id))
        .await
        .ok()
        .flatten()?;
    serde_json::from_value(v).ok()
}

async fn save_origin(
    lib: &dyn LibraryStore,
    playlist_id: &str,
    o: &StoredOrigin,
) -> st::Result<()> {
    let value = serde_json::to_value(o).map_err(|e| st::SereneError::Other(e.to_string()))?;
    lib.set_device_setting(&origin_key(playlist_id), &value)
        .await?;
    let pid = serde_json::Value::String(playlist_id.to_string());
    lib.set_device_setting(&url_index_key(&o.url), &pid).await?;
    if let Some(sid) = o.source_id.as_deref().filter(|s| !s.is_empty()) {
        lib.set_device_setting(&id_index_key(&o.plugin_id, sid), &pid)
            .await?;
    }
    Ok(())
}

/// Called after an import: remember where the new playlist came from.
/// Best effort; the import itself already succeeded.
pub(crate) async fn record_import_origin(
    services: &st::traits::Services,
    asked_url: &str,
    report: &st::ImportReport,
) {
    let Some(pid) = report.playlist_id.as_ref() else {
        return;
    };
    let url = if report.source_url.trim().is_empty() {
        asked_url.trim().to_string()
    } else {
        report.source_url.trim().to_string()
    };
    let importers = importers_for(services, &url).await;
    let plugin_id = importers.into_iter().next().unwrap_or_default();
    let now = st::now_ms();
    let origin = StoredOrigin {
        plugin_id,
        source_id: source_id_from_url(&url).or_else(|| source_id_from_url(asked_url)),
        url,
        imported_at_ms: now,
        last_updated_ms: now,
    };
    let _ = save_origin(services.library.as_ref(), &pid.0, &origin).await;
    // The link the user pasted can differ from the one the plugin reports.
    if normalise_url(asked_url) != normalise_url(&origin.url) {
        let _ = services
            .library
            .set_device_setting(
                &url_index_key(asked_url),
                &serde_json::Value::String(pid.0.clone()),
            )
            .await;
    }
}

/// Installed importers that accept `url`, in the matcher's order.
async fn importers_for(services: &st::traits::Services, url: &str) -> Vec<String> {
    let manifests = services.sources.runtime().loaded();
    let providers = services
        .sources
        .plugins_providing(st::PluginFunction::ImportPlaylist)
        .await
        .unwrap_or_default();
    providers
        .into_iter()
        .filter(|id| {
            manifests
                .iter()
                .any(|m| &m.id == id && serene_matcher::importer_accepts(m, url))
        })
        .collect()
}

// --- #6 already imported -----------------------------------------------------

async fn find_imported(
    lib: &dyn LibraryStore,
    plugin_id: &str,
    source_id: Option<&str>,
    url: Option<&str>,
) -> Option<ImportedPlaylistInfo> {
    let mut candidates: Vec<String> = Vec::new();
    let read = |key: String| async move {
        lib.device_setting(&key)
            .await
            .ok()
            .flatten()
            .and_then(|v| v.as_str().map(String::from))
    };
    if let Some(sid) = source_id.filter(|s| !s.is_empty()) {
        candidates.extend(read(id_index_key(plugin_id, sid)).await);
    }
    if let Some(url) = url.filter(|u| !u.trim().is_empty()) {
        candidates.extend(read(url_index_key(url)).await);
    }
    for pid in candidates {
        if let Some(info) = info_for(lib, &pid).await {
            return Some(info);
        }
    }
    // Another device imported it: the synced source link is on the playlist.
    let url = url.filter(|u| !u.trim().is_empty())?;
    let want = normalise_url(url);
    let all = lib.playlists().await.ok()?;
    let hit = all.iter().find(|p| {
        p.import_source_url
            .as_deref()
            .is_some_and(|u| normalise_url(u) == want)
    })?;
    info_for(lib, &hit.id.0).await
}

async fn info_for(lib: &dyn LibraryStore, playlist_id: &str) -> Option<ImportedPlaylistInfo> {
    let p = lib.playlist(&sid(playlist_id)).await.ok().flatten()?;
    let origin = load_origin(lib, playlist_id).await;
    Some(ImportedPlaylistInfo {
        playlist_id: p.id.0,
        name: p.name,
        song_count: p.track_count,
        imported_at_ms: origin
            .as_ref()
            .map(|o| o.imported_at_ms)
            .unwrap_or(p.created_at),
        last_updated_ms: origin
            .as_ref()
            .map(|o| o.last_updated_ms)
            .unwrap_or(p.updated_at),
    })
}

/// The Serene playlist already imported from this source playlist, if any.
/// Give the plugin id plus the source playlist id, or the link, or both.
/// Used by: import list (tick and "Imported").
pub async fn imported_playlist_for(
    plugin_id: String,
    source_id: Option<String>,
    url: Option<String>,
) -> anyhow::Result<Option<ImportedPlaylistInfo>> {
    let s = state::services()?;
    Ok(find_imported(
        s.library.as_ref(),
        &plugin_id,
        source_id.as_deref(),
        url.as_deref(),
    )
    .await)
}

/// [`imported_playlist_for`] for a whole list at once; the answers come back
/// in the same order. Used by: import list.
pub async fn imported_playlists_for(
    sources: Vec<PlaylistSourceRef>,
) -> anyhow::Result<Vec<Option<ImportedPlaylistInfo>>> {
    let s = state::services()?;
    let mut out = Vec::with_capacity(sources.len());
    for r in &sources {
        out.push(
            find_imported(
                s.library.as_ref(),
                &r.plugin_id,
                r.source_id.as_deref(),
                r.url.as_deref(),
            )
            .await,
        );
    }
    Ok(out)
}

/// Where an imported playlist came from and when it was last updated;
/// None for playlists you made yourself. Used by: playlist page.
pub async fn playlist_origin(playlist_id: String) -> anyhow::Result<Option<PlaylistOrigin>> {
    let s = state::services()?;
    let lib = s.library.as_ref();
    if let Some(o) = load_origin(lib, &playlist_id).await {
        return Ok(Some(PlaylistOrigin {
            plugin_id: o.plugin_id,
            url: o.url,
            last_updated_ms: o.last_updated_ms,
        }));
    }
    // Imported on another device: only the synced link is known.
    let p = lib.playlist(&sid(&playlist_id)).await?;
    Ok(p.and_then(|p| {
        p.import_source_url.map(|url| PlaylistOrigin {
            plugin_id: String::new(),
            url,
            last_updated_ms: p.updated_at,
        })
    }))
}

/// Read the songs behind a link with an installed importer (`first` is asked
/// before the others). Returns the importer that answered.
pub(crate) async fn read_source(
    s: &st::traits::Services,
    url: &str,
    first: Option<String>,
) -> anyhow::Result<(String, st::ImportedPlaylist)> {
    let mut importers = importers_for(s, url).await;
    if let Some(first) = first
        && let Some(i) = importers.iter().position(|p| *p == first)
    {
        let p = importers.remove(i);
        importers.insert(0, p);
    }
    if importers.is_empty() {
        anyhow::bail!("invalid input: no installed importer can read this link");
    }
    let rt = s.sources.runtime();
    let mut fetched = None;
    let mut last_err = None;
    for id in &importers {
        let started = std::time::Instant::now();
        let res = rt.import_playlist(id, url).await;
        let timed_out = matches!(
            &res,
            Err(st::SereneError::Plugin {
                code: st::PluginErrorCode::Timeout,
                ..
            })
        );
        let _ = s
            .sources
            .record_call(st::CallOutcome {
                plugin_id: id.clone(),
                function: st::PluginFunction::ImportPlaylist,
                ok: res.is_ok(),
                timed_out,
                duration_ms: started.elapsed().as_millis().min(u32::MAX as u128) as u32,
                error: res.as_ref().err().map(|e| e.to_string()),
                at: st::now_ms(),
            })
            .await;
        match res {
            Ok(p) => {
                fetched = Some((id.clone(), p));
                break;
            }
            Err(e) => last_err = Some(e),
        }
    }
    fetched.ok_or_else(|| {
        last_err
            .map(anyhow::Error::from)
            .unwrap_or_else(|| anyhow::anyhow!("the source playlist could not be read"))
    })
}

/// Fetch the source playlist again and add only the songs that are not in
/// the Serene playlist yet (matched the same way the import matches).
/// Used by: import list "Update", playlist page "Update".
pub async fn update_imported_playlist(playlist_id: String) -> anyhow::Result<UpdateResult> {
    let core = state::core()?;
    let s = core.services.clone();
    let lib = s.library.as_ref();
    let pid = sid(&playlist_id);
    let playlist = lib
        .playlist(&pid)
        .await?
        .ok_or_else(|| anyhow::anyhow!("not found: playlist {playlist_id}"))?;
    let stored = load_origin(lib, &playlist_id).await;
    let url = stored
        .as_ref()
        .map(|o| o.url.clone())
        .or(playlist.import_source_url.clone())
        .filter(|u| !u.trim().is_empty())
        .ok_or_else(|| anyhow::anyhow!("invalid input: this playlist was not imported"))?;

    // The plugin that imported it first, then any other importer for the link.
    let first = stored.as_ref().map(|o| o.plugin_id.clone());
    let (used_plugin, source) = read_source(&s, &url, first).await?;

    let mut have: HashSet<String> = lib
        .playlist_items(&pid)
        .await?
        .into_iter()
        .map(|i| i.track.id.0)
        .collect();
    let mut songs: Vec<st::ImportedTrack> = source.tracks.clone();
    songs.sort_by_key(|t| t.position);
    let matcher = s.matcher.clone();
    let mut results = futures::stream::iter(songs)
        .map(|it| {
            let matcher = matcher.clone();
            async move { matcher.match_imported(&it).await }
        })
        .buffered(UPDATE_CONCURRENCY);
    let mut result = UpdateResult::default();
    let mut to_add: Vec<st::SereneId> = Vec::new();
    while let Some(res) = results.next().await {
        match res {
            Ok(Some((t, _))) => {
                if have.insert(t.id.0.clone()) {
                    to_add.push(t.id);
                } else {
                    result.skipped_existing += 1;
                }
            }
            Ok(None) => {}
            Err(st::SereneError::Cancelled) => anyhow::bail!("cancelled"),
            Err(_) => {}
        }
    }
    drop(results);
    if !to_add.is_empty() {
        lib.add_to_playlist(&pid, &to_add, st::InsertAt::End)
            .await?;
        result.added = to_add.len() as u32;
    }
    let now = st::now_ms();
    let origin = StoredOrigin {
        plugin_id: used_plugin,
        source_id: stored
            .as_ref()
            .and_then(|o| o.source_id.clone())
            .or_else(|| source_id_from_url(&url)),
        url: stored.as_ref().map(|o| o.url.clone()).unwrap_or(url),
        imported_at_ms: stored
            .as_ref()
            .map(|o| o.imported_at_ms)
            .unwrap_or(playlist.created_at),
        last_updated_ms: now,
    };
    let _ = save_origin(lib, &playlist_id, &origin).await;
    core.changed();
    Ok(result)
}

// --- #7 duplicates ---------------------------------------------------------------

/// Which of `track_ids` are already in the playlist (each id once, in the
/// order given). Used by: Add to playlist sheet "Already in ..." warning.
pub async fn songs_already_in_playlist(
    playlist_id: String,
    track_ids: Vec<String>,
) -> anyhow::Result<Vec<String>> {
    let s = state::services()?;
    let have: HashSet<String> = s
        .library
        .playlist_items(&sid(&playlist_id))
        .await?
        .into_iter()
        .map(|i| i.track.id.0)
        .collect();
    let mut seen = HashSet::new();
    Ok(track_ids
        .into_iter()
        .filter(|t| have.contains(t) && seen.insert(t.clone()))
        .collect())
}

/// Ids of the playlists that contain this song.
/// Used by: Add to playlist sheet (marks playlists that have it).
pub async fn playlists_containing(track_id: String) -> anyhow::Result<Vec<String>> {
    let s = state::services()?;
    let mut out = Vec::new();
    for p in s.library.playlists().await? {
        if p.track_count == 0 {
            continue;
        }
        let items = s.library.playlist_items(&p.id).await?;
        if items.iter().any(|i| i.track.id.0 == track_id) {
            out.push(p.id.0);
        }
    }
    Ok(out)
}

// --- #9 covers ---------------------------------------------------------------------

/// Up to 4 different cover pictures taken from a playlist's songs, first
/// songs first. Empty ones and video frames are skipped. Draw a 2x2 grid
/// from them (or the first one alone when only one exists) when the
/// playlist has no cover of its own. Used by: library list, playlist page,
/// add-to-playlist sheet.
pub async fn playlist_cover_urls(playlist_id: String) -> anyhow::Result<Vec<String>> {
    let s = state::services()?;
    let items = s.library.playlist_items(&sid(&playlist_id)).await?;
    let mut out: Vec<String> = Vec::new();
    for item in items {
        let Some(url) = item
            .track
            .artwork_url
            .as_deref()
            .map(str::trim)
            .filter(|u| !u.is_empty())
        else {
            continue;
        };
        if serene_catalog::normalise::is_video_thumbnail(url) || out.iter().any(|u| u == url) {
            continue;
        }
        out.push(url.to_string());
        if out.len() == 4 {
            break;
        }
    }
    Ok(out)
}

#[cfg(test)]
mod unit {
    use super::*;

    #[test]
    fn ids_and_urls() {
        assert_eq!(
            source_id_from_url("https://open.spotify.com/playlist/37i9d?si=abc").as_deref(),
            Some("37i9d")
        );
        assert_eq!(
            source_id_from_url("spotify:playlist:37i9d").as_deref(),
            Some("37i9d")
        );
        assert_eq!(
            source_id_from_url("https://www.youtube.com/playlist?list=PL123&x=1").as_deref(),
            Some("PL123")
        );
        assert_eq!(source_id_from_url("https://example.com/"), None);
        assert_eq!(
            normalise_url("https://WWW.Open.Spotify.com/playlist/37i9d/?si=abc#x"),
            normalise_url("http://open.spotify.com/playlist/37i9d")
        );
        assert_ne!(
            normalise_url("https://youtube.com/playlist?list=A"),
            normalise_url("https://youtube.com/playlist?list=B")
        );
    }
}
