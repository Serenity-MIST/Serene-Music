//! Matching imported songs and importing whole playlists.

use crate::StreamMatcher;
use crate::normalise::{clean_title, normalise_isrc};
use crate::score::{MIN_AUTO_SCORE, UNCERTAIN_BELOW, score};
use futures::StreamExt;
use regex::Regex;
use serene_types::*;
use std::sync::atomic::{AtomicU32, Ordering};
use tracing::{debug, warn};

/// An imported song in the shapes the scorer takes.
fn as_track(item: &ImportedTrack) -> Track {
    Track {
        title: item.title.clone(),
        artists: item
            .artists
            .iter()
            .map(|a| ArtistCredit {
                artist_id: SereneId::from_string(""),
                name: a.clone(),
                featured: false,
            })
            .collect(),
        artist_display: item.artists.join(", "),
        album_title: item.album.clone(),
        duration_ms: item.duration_ms,
        isrc: item.isrc.clone(),
        ..Default::default()
    }
}

fn as_provider(t: &Track) -> ProviderTrack {
    ProviderTrack {
        id: t.id.0.clone(),
        title: t.title.clone(),
        artists: t
            .artists
            .iter()
            .map(|a| ProviderArtistRef {
                id: None,
                name: a.name.clone(),
                mbid: None,
            })
            .collect(),
        duration_ms: t.duration_ms,
        isrc: t.isrc.clone(),
        ..Default::default()
    }
}

/// Does this importer manifest accept `url`? Patterns are JS regexes
/// (`importUrlPatterns`); one that doesn't compile is skipped. With no
/// patterns the link's host must be one of the plugin's `domains`.
pub fn importer_accepts(m: &PluginManifest, url: &str) -> bool {
    if m.import_url_patterns.is_empty() {
        let host = url
            .split_once("://")
            .map(|x| x.1)
            .and_then(|r| r.split(['/', '?', '#']).next())
            .unwrap_or("");
        return !host.is_empty()
            && m.domains.iter().any(|d| match d.strip_prefix("*.") {
                Some(base) => host.ends_with(&format!(".{base}")),
                None => d == host,
            });
    }
    m.import_url_patterns.iter().any(|p| match Regex::new(p) {
        Ok(r) => r.is_match(url),
        Err(e) => {
            warn!(plugin = %m.id, pattern = %p, error = %e, "bad importUrlPattern, skipped");
            false
        }
    })
}

/// MusicBrainz is rate limited, so imports try it last.
const MUSICBRAINZ_ID: &str = "serene.musicbrainz";

/// Songs matched at the same time during a playlist import.
const IMPORT_CONCURRENCY: usize = 4;

/// Most MusicBrainz searches one playlist import may make. MusicBrainz allows
/// about one request a second, so this keeps the worst case near half a
/// minute however long the playlist is. Songs left over are listed as "no
/// match found" and can be matched one at a time later.
const IMPORT_MUSICBRAINZ_BUDGET: u32 = 25;

/// What a source that fails to answer a search means.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Failures {
    /// The same as "no match".
    Ignore,
    /// An error, whatever the other sources said.
    AnyIsAnError,
    /// An error when no source answered at all.
    AllAreAnError,
}

/// Take one from the budget; false when nothing is left.
fn take_one(left: &AtomicU32) -> bool {
    let mut n = left.load(Ordering::Relaxed);
    while n > 0 {
        match left.compare_exchange_weak(n, n - 1, Ordering::Relaxed, Ordering::Relaxed) {
            Ok(_) => return true,
            Err(now) => n = now,
        }
    }
    false
}

impl StreamMatcher {
    pub(crate) async fn do_match_imported(
        &self,
        item: &ImportedTrack,
    ) -> Result<Option<(Track, f32)>> {
        self.match_imported_budgeted(item, None, Failures::Ignore)
            .await
    }

    pub(crate) async fn do_match_for_import(
        &self,
        item: &ImportedTrack,
        slow_left: &AtomicU32,
    ) -> Result<Option<(Track, f32)>> {
        self.match_imported_budgeted(item, Some(slow_left), Failures::AllAreAnError)
            .await
    }

    /// `slow_left`: shared count of MusicBrainz searches left for a whole
    /// import (`None` = unlimited, for a single song).
    async fn match_imported_budgeted(
        &self,
        item: &ImportedTrack,
        slow_left: Option<&AtomicU32>,
        failures: Failures,
    ) -> Result<Option<(Track, f32)>> {
        let wanted = as_track(item);
        let best_of = |pool: Vec<Track>| {
            pool.into_iter()
                .map(|t| {
                    let s = score(&wanted, &as_provider(&t));
                    (t, s)
                })
                .filter(|(_, s)| *s >= MIN_AUTO_SCORE)
                .max_by(|a, b| a.1.total_cmp(&b.1))
        };

        // 1. ISRC.
        if let Some(isrc) = item.isrc.as_deref().and_then(normalise_isrc) {
            let found = self.library.find_track_by_isrc(&isrc).await?;
            if let Some(hit) = best_of(found) {
                return Ok(Some(hit));
            }
        }
        // 2. Catalog search: "artist title", then the cleaned title alone.
        let artist = item.artists.first().cloned().unwrap_or_default();
        let queries = [
            format!("{artist} {}", item.title).trim().to_string(),
            clean_title(&item.title),
        ];
        let queries: Vec<&String> = queries
            .iter()
            .enumerate()
            .filter(|(i, q)| !(q.is_empty() || (*i == 1 && **q == queries[0])))
            .map(|(_, q)| q)
            .collect();
        // 2a. Fast path: search providers except MusicBrainz (it is rate
        // limited to one request per ~1.1 s, which sets the pace of a whole
        // import). Only the winning song is linked into the library.
        let fast = self.fast_search_plugins().await;
        if !fast.is_empty() {
            for q in &queries {
                if let Some(hit) = self.match_on(q, &wanted, &fast, failures).await? {
                    return Ok(Some(hit));
                }
            }
        }
        // 2b. Slow path: MusicBrainz only (the fast providers were already
        // asked above), and only while the import's budget lasts.
        if self.has_musicbrainz().await {
            let slow = [MUSICBRAINZ_ID.to_string()];
            for q in &queries {
                if let Some(left) = slow_left {
                    if !take_one(left) {
                        debug!(query = %q, "musicbrainz budget used up, skipping");
                        break;
                    }
                }
                if let Some(hit) = self.fast_match(q, &wanted, &slow).await? {
                    return Ok(Some(hit));
                }
            }
        }
        Ok(None)
    }

    /// Fast search sources first, MusicBrainz last.
    pub(crate) async fn do_import_sources(&self) -> Result<Vec<PluginId>> {
        let mut out = self.fast_search_plugins().await;
        if self.has_musicbrainz().await {
            out.push(MUSICBRAINZ_ID.to_string());
        }
        Ok(out)
    }

    /// One song, one source: "artist title", then the cleaned title. A source
    /// that fails to answer is an `Err`, so the caller can try it later.
    pub(crate) async fn do_match_imported_on(
        &self,
        item: &ImportedTrack,
        plugin: &PluginId,
    ) -> Result<Option<(Track, f32)>> {
        let wanted = as_track(item);
        let artist = item.artists.first().cloned().unwrap_or_default();
        let first = format!("{artist} {}", item.title).trim().to_string();
        let second = clean_title(&item.title);
        let only = [plugin.clone()];
        for (i, q) in [&first, &second].into_iter().enumerate() {
            if q.is_empty() || (i == 1 && *q == first) {
                continue;
            }
            if let Some(hit) = self
                .match_on(q, &wanted, &only, Failures::AnyIsAnError)
                .await?
            {
                return Ok(Some(hit));
            }
        }
        Ok(None)
    }

    async fn has_musicbrainz(&self) -> bool {
        self.sources
            .plugins_providing(PluginFunction::Search)
            .await
            .map(|ids| ids.iter().any(|id| id == MUSICBRAINZ_ID))
            .unwrap_or(false)
    }

    /// Enabled search plugins other than MusicBrainz.
    async fn fast_search_plugins(&self) -> Vec<PluginId> {
        match self.sources.plugins_providing(PluginFunction::Search).await {
            Ok(ids) => ids.into_iter().filter(|id| id != MUSICBRAINZ_ID).collect(),
            Err(e) => {
                debug!(error = %e, "could not list search plugins");
                Vec::new()
            }
        }
    }

    /// Search only `plugins`, score the provider tracks and link the best
    /// one that passes `MIN_AUTO_SCORE`. `Ok(None)` means "try the slow path".
    async fn fast_match(
        &self,
        q: &str,
        wanted: &Track,
        plugins: &[PluginId],
    ) -> Result<Option<(Track, f32)>> {
        self.match_on(q, wanted, plugins, Failures::Ignore).await
    }

    async fn match_on(
        &self,
        q: &str,
        wanted: &Track,
        plugins: &[PluginId],
        failures: Failures,
    ) -> Result<Option<(Track, f32)>> {
        let query = ProviderSearchQuery {
            text: Some(q.to_string()),
            types: vec![ProviderSearchType::Track],
            limit: Some(10),
            ..Default::default()
        };
        let results = match self
            .sources
            .search_all(&query, Some(plugins.to_vec()))
            .await
        {
            Ok(r) => r,
            Err(SereneError::Cancelled) => return Err(SereneError::Cancelled),
            Err(e) if failures != Failures::Ignore => return Err(e),
            Err(e) => {
                debug!(query = %q, error = %e, "fast search failed");
                return Ok(None);
            }
        };
        let mut best: Option<(PluginId, ProviderTrack, f32)> = None;
        let (mut answered, mut last_failure) = (false, None);
        for (plugin, res) in results {
            let r = match res {
                Ok(r) => r,
                Err(e) if failures == Failures::AnyIsAnError => return Err(e),
                Err(e) => {
                    last_failure = Some(e);
                    continue;
                }
            };
            answered = true;
            for pt in r.tracks {
                let s = score(wanted, &pt);
                if s >= MIN_AUTO_SCORE && best.as_ref().is_none_or(|b| s > b.2) {
                    best = Some((plugin.clone(), pt, s));
                }
            }
        }
        if failures == Failures::AllAreAnError
            && !answered
            && let Some(e) = last_failure
        {
            return Err(e);
        }
        let Some((plugin_id, track, s)) = best else {
            return Ok(None);
        };
        let linked = match self
            .catalog
            .ingest_track(&ProviderTrackRef { plugin_id, track })
            .await
        {
            Ok(t) => t,
            Err(SereneError::Cancelled) => return Err(SereneError::Cancelled),
            Err(e) => {
                debug!(query = %q, error = %e, "linking fast match failed");
                return Ok(None);
            }
        };
        if self
            .library
            .is_track_hidden(&linked.id)
            .await
            .unwrap_or(false)
        {
            return Ok(None);
        }
        Ok(Some((linked, s)))
    }

    pub(crate) async fn do_import_playlist(
        &self,
        url: &str,
        progress: Option<Box<dyn Fn(ImportProgress) + Send + Sync>>,
    ) -> Result<ImportReport> {
        let url = url.trim();
        if url.is_empty() {
            return Err(SereneError::InvalidInput("the link is empty".into()));
        }
        let rt = self.sources.runtime();
        let manifests = rt.loaded();
        let importers: Vec<PluginId> = self
            .sources
            .plugins_providing(PluginFunction::ImportPlaylist)
            .await?
            .into_iter()
            .filter(|id| {
                manifests
                    .iter()
                    .any(|m| &m.id == id && importer_accepts(m, url))
            })
            .collect();
        if importers.is_empty() {
            return Err(SereneError::InvalidInput(
                "no installed importer can read this link".into(),
            ));
        }

        let mut last_err = None;
        let mut imported = None;
        for id in &importers {
            let started = std::time::Instant::now();
            let res = rt.import_playlist(id, url).await;
            let timed_out = matches!(
                &res,
                Err(SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                })
            );
            let _ = self
                .sources
                .record_call(CallOutcome {
                    plugin_id: id.clone(),
                    function: PluginFunction::ImportPlaylist,
                    ok: res.is_ok(),
                    timed_out,
                    duration_ms: started.elapsed().as_millis().min(u32::MAX as u128) as u32,
                    error: res.as_ref().err().map(|e| e.to_string()),
                    at: (self.clock)(),
                })
                .await;
            match res {
                Ok(p) => {
                    imported = Some(p);
                    break;
                }
                Err(e) => {
                    warn!(plugin = %id, error = %e, "import failed, trying next importer");
                    last_err = Some(e);
                }
            }
        }
        let Some(imported) = imported else {
            return Err(last_err.unwrap_or_else(|| SereneError::Other("import failed".into())));
        };

        let total = imported.tracks.len() as u32;
        let name = if imported.title.trim().is_empty() {
            "Imported playlist"
        } else {
            imported.title.trim()
        };
        let playlist = self.library.create_playlist(name, None).await?;
        if imported.description.is_some() {
            let patch = PlaylistPatch {
                description: Some(imported.description.clone()),
                ..Default::default()
            };
            self.library.update_playlist(&playlist.id, &patch).await?;
        }

        let mut report = ImportReport {
            playlist_id: Some(playlist.id.clone()),
            source_url: if imported.source_url.is_empty() {
                url.to_string()
            } else {
                imported.source_url.clone()
            },
            title: name.to_string(),
            total,
            warnings: imported.warnings.clone(),
            complete: imported.complete,
            ..Default::default()
        };
        let mut songs: Vec<&ImportedTrack> = imported.tracks.iter().collect();
        songs.sort_by_key(|t| t.position);
        let mut ids: Vec<SereneId> = Vec::new();
        // Match a few songs at once; `buffered` keeps playlist order, so the
        // report and progress stay in order. Dropping the stream on an error
        // cancels the matches still running.
        let mb_budget = AtomicU32::new(IMPORT_MUSICBRAINZ_BUDGET);
        let mb_budget = &mb_budget;
        let mut results = futures::stream::iter(songs.into_iter().cloned())
            .map(|it: ImportedTrack| async move {
                let res = self
                    .match_imported_budgeted(&it, Some(mb_budget), Failures::Ignore)
                    .await;
                (it, res)
            })
            .buffered(IMPORT_CONCURRENCY);
        let mut done = 0u32;
        while let Some((it, res)) = results.next().await {
            done += 1;
            let miss = |reason: String| ImportMiss {
                position: it.position,
                title: it.raw_title.clone().unwrap_or_else(|| it.title.clone()),
                artists: it.artists.clone(),
                reason,
            };
            match res {
                Ok(Some((t, conf))) => {
                    if conf < UNCERTAIN_BELOW {
                        report.uncertain.push(miss(format!(
                            "matched \"{}\" by {} with low confidence ({:.0}%)",
                            t.title,
                            t.artist_display,
                            conf * 100.0
                        )));
                    }
                    ids.push(t.id);
                }
                Ok(None) => report.not_found.push(miss("no match found".into())),
                Err(SereneError::Cancelled) => return Err(SereneError::Cancelled),
                Err(e) => report.not_found.push(miss(format!("search failed: {e}"))),
            }
            if let Some(cb) = &progress {
                cb(ImportProgress {
                    done,
                    total,
                    current_title: Some(it.title.clone()),
                });
            }
        }
        report.matched = ids.len() as u32;
        if !ids.is_empty() {
            self.library
                .add_to_playlist(&playlist.id, &ids, InsertAt::End)
                .await?;
        }
        self.library
            .set_import_report(&playlist.id, &report)
            .await?;
        Ok(report)
    }
}
