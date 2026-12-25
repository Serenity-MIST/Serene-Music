//! [`LyricsService`]: provider lookup, synced preference and caching.

use crate::lrc;
use async_trait::async_trait;
use serene_types::traits::{LyricsProvider, PluginStore, SourceManager};
use serene_types::{
    CallOutcome, LrcLine, Lyrics, LyricsQuery, PluginErrorCode, PluginFunction, ProviderLyrics,
    Result, SereneError, Track, now_ms,
};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Instant;

/// The lyrics provider that is always asked first when installed.
pub const LRCLIB_ID: &str = "serene.lrclib";
/// Plugin id the persistent cache rows are stored under.
pub const CACHE_PLUGIN_ID: &str = "serene.lyrics";

const FOUND_TTL_SECS: u32 = 30 * 24 * 3600;
const MISSING_TTL_SECS: u32 = 24 * 3600;
/// Lyrics without timing, while a source that may have the timing failed.
const PARTIAL_TTL_SECS: u32 = 3600;

/// How far a lyrics version's length may differ from the track's.
const DURATION_TOLERANCE_MS: u64 = 5_000;
/// A synced result whose last line sits more than this far before the track's
/// end, and before a quarter of its length, is taken to be a shorter version's.
const MAX_TRAILING_GAP_MS: u64 = 120_000;

/// Do these synced lines plausibly belong to a track of `duration_ms`?
/// Unknown duration: always. Rejected when the last timestamp is beyond the
/// track length (plus tolerance), or the lines end so early (under a quarter
/// of the track and over two minutes short) that they are another version's.
pub(crate) fn synced_fits(lines: &[LrcLine], duration_ms: Option<u64>) -> bool {
    let Some(dur) = duration_ms.filter(|d| *d > 0) else {
        return true;
    };
    let Some(last) = lines.last().map(|l| l.start_ms) else {
        return true;
    };
    if last > dur + DURATION_TOLERANCE_MS {
        return false;
    }
    !(last * 4 < dur && dur - last > MAX_TRAILING_GAP_MS)
}

/// Cache key of a song's word timings (next to the lyrics under [`CACHE_PLUGIN_ID`]).
pub fn words_key(track_id: &str) -> String {
    format!("words:{track_id}")
}

/// Word timings as stored: `[{"start_ms", "text", "words": [{"start_ms", "text"}]}]`.
pub fn words_to_json(lines: &[lrc::LineWords]) -> serde_json::Value {
    serde_json::Value::Array(
        lines
            .iter()
            .map(|l| {
                serde_json::json!({
                    "start_ms": l.start_ms,
                    "text": l.text,
                    "words": l.words.iter().map(|w| serde_json::json!({"start_ms": w.start_ms, "text": w.text})).collect::<Vec<_>>(),
                })
            })
            .collect(),
    )
}

/// Read word timings written by [`words_to_json`].
pub fn words_from_json(v: &serde_json::Value) -> Vec<lrc::LineWords> {
    let num = |x: &serde_json::Value| x.get("start_ms").and_then(|n| n.as_u64()).unwrap_or(0);
    let text = |x: &serde_json::Value| {
        x.get("text")
            .and_then(|n| n.as_str())
            .unwrap_or("")
            .to_string()
    };
    v.as_array()
        .map(|a| {
            a.iter()
                .map(|l| lrc::LineWords {
                    start_ms: num(l),
                    text: text(l),
                    words: l
                        .get("words")
                        .and_then(|w| w.as_array())
                        .map(|w| {
                            w.iter()
                                .map(|x| lrc::LyricWord {
                                    start_ms: num(x),
                                    text: text(x),
                                })
                                .collect()
                        })
                        .unwrap_or_default(),
                })
                .collect()
        })
        .unwrap_or_default()
}

struct MemEntry {
    value: Option<Lyrics>,
    expires_at: i64,
}

/// Lyrics for a song through the lyrics plugins.
pub struct LyricsService {
    sources: Arc<dyn SourceManager>,
    store: Arc<dyn PluginStore>,
    mem: Mutex<HashMap<String, MemEntry>>,
}

impl LyricsService {
    /// `sources` is the only way plugins are called; `store` holds the
    /// persistent cache (plugin id `serene.lyrics`, key = track id).
    pub fn new(sources: Arc<dyn SourceManager>, store: Arc<dyn PluginStore>) -> Self {
        LyricsService {
            sources,
            store,
            mem: Mutex::new(HashMap::new()),
        }
    }

    fn mem_get(&self, key: &str) -> Option<Option<Lyrics>> {
        let mut m = self.mem.lock().unwrap_or_else(|e| e.into_inner());
        match m.get(key) {
            Some(e) if e.expires_at > now_ms() => Some(e.value.clone()),
            Some(_) => {
                m.remove(key);
                None
            }
            None => None,
        }
    }

    fn mem_put(&self, key: &str, value: Option<Lyrics>, ttl_secs: u32) {
        self.mem.lock().unwrap_or_else(|e| e.into_inner()).insert(
            key.to_string(),
            MemEntry {
                value,
                expires_at: now_ms() + i64::from(ttl_secs) * 1000,
            },
        );
    }

    /// Persistent cache read. Outer None = miss; Some(None) = cached "none found".
    async fn store_get(&self, key: &str) -> Option<Option<Lyrics>> {
        let v = match self.store.cache_get(CACHE_PLUGIN_ID, key).await {
            Ok(Some(v)) => v,
            Ok(None) => return None,
            Err(e) => {
                tracing::warn!("lyrics cache read failed: {e}");
                return None;
            }
        };
        if v.get("none").and_then(|n| n.as_bool()) == Some(true) {
            return Some(None);
        }
        match serde_json::from_value::<Lyrics>(v) {
            Ok(l) => Some(Some(l)),
            Err(e) => {
                tracing::warn!("lyrics cache entry unreadable: {e}");
                None
            }
        }
    }

    async fn remember(&self, key: &str, value: Option<Lyrics>, ttl_secs: u32) {
        let json = match &value {
            Some(l) => serde_json::to_value(l),
            None => Ok(serde_json::json!({ "none": true })),
        };
        self.mem_put(key, value, ttl_secs);
        match json {
            Ok(j) => {
                if let Err(e) = self
                    .store
                    .cache_set(CACHE_PLUGIN_ID, key, &j, ttl_secs)
                    .await
                {
                    tracing::warn!("lyrics cache write failed: {e}");
                }
            }
            Err(e) => tracing::warn!("lyrics not serialisable: {e}"),
        }
    }

    /// Keep the word timings of a synced result next to the lyrics.
    async fn remember_words(&self, key: &str, lines: &[lrc::LineWords]) {
        let j = words_to_json(lines);
        if let Err(e) = self
            .store
            .cache_set(CACHE_PLUGIN_ID, &words_key(key), &j, FOUND_TTL_SECS)
            .await
        {
            tracing::warn!("lyrics word timings not saved: {e}");
        }
    }

    async fn report(&self, plugin_id: &str, started: Instant, err: Option<&SereneError>) {
        let outcome = CallOutcome {
            plugin_id: plugin_id.to_string(),
            function: PluginFunction::GetLyrics,
            ok: err.is_none(),
            timed_out: matches!(
                err,
                Some(SereneError::Plugin {
                    code: PluginErrorCode::Timeout,
                    ..
                })
            ),
            duration_ms: u32::try_from(started.elapsed().as_millis()).unwrap_or(u32::MAX),
            error: err.map(|e| e.to_string()),
            at: now_ms(),
        };
        if let Err(e) = self.sources.record_call(outcome).await {
            tracing::warn!("could not record lyrics call for {plugin_id}: {e}");
        }
    }
}

/// The query sent to providers. Artist is the first credited artist (what
/// LRCLIB matches best), falling back to the display string.
fn build_query(track: &Track) -> LyricsQuery {
    let artist = track
        .artists
        .first()
        .map(|a| a.name.trim())
        .filter(|n| !n.is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| track.artist_display.clone());
    LyricsQuery {
        title: track.title.clone(),
        artist,
        album: track.album_title.clone(),
        duration_ms: track.duration_ms,
        isrc: track.isrc.clone(),
    }
}

/// Turn a provider answer into [`Lyrics`], or None when it holds nothing usable.
fn to_lyrics(track: &Track, plugin_id: &str, raw: ProviderLyrics) -> Option<Lyrics> {
    let mut synced: Vec<LrcLine> = raw
        .synced
        .as_deref()
        .map(lrc::parse_lrc)
        .unwrap_or_default();
    if !synced_fits(&synced, track.duration_ms) {
        tracing::debug!("lyrics from {plugin_id} do not fit the track length; dropping synced");
        synced.clear();
    }
    let plain = raw.plain.filter(|p| !p.trim().is_empty());
    let instrumental = raw.instrumental.unwrap_or(false);
    if synced.is_empty() && plain.is_none() && !instrumental {
        return None;
    }
    Some(Lyrics {
        track_id: track.id.clone(),
        synced,
        plain,
        instrumental,
        language: raw.language,
        plugin_id: Some(plugin_id.to_string()),
    })
}

/// How long to keep what was found: lyrics without timing are looked up again
/// soon when a source that may have the timing failed.
fn keep_for(l: &Lyrics, any_error: bool) -> u32 {
    if any_error && !l.is_synced() {
        PARTIAL_TTL_SECS
    } else {
        FOUND_TTL_SECS
    }
}

/// LRCLIB first (if present), the rest in the given order.
fn order_providers(mut providers: Vec<String>) -> Vec<String> {
    // Stable: keeps the other providers' relative order.
    providers.sort_by_key(|p| p != LRCLIB_ID);
    providers
}

#[async_trait]
impl LyricsProvider for LyricsService {
    async fn lyrics(&self, track: &Track) -> Result<Option<Lyrics>> {
        let key = track.id.as_str().to_string();
        // Cached synced lyrics are re-checked against the track length, so a
        // mismatched result stored earlier is refetched instead of served.
        let usable = |h: &Option<Lyrics>| {
            h.as_ref()
                .is_none_or(|l| synced_fits(&l.synced, track.duration_ms))
        };
        if let Some(hit) = self.mem_get(&key).filter(|h| usable(h)) {
            return Ok(hit);
        }
        if let Some(hit) = self.store_get(&key).await.filter(|h| usable(h)) {
            // The store knows when it ends; only synced lyrics stay in memory long.
            let ttl = match &hit {
                Some(l) if l.is_synced() => FOUND_TTL_SECS,
                Some(_) => PARTIAL_TTL_SECS,
                None => MISSING_TTL_SECS,
            };
            self.mem_put(&key, hit.clone(), ttl);
            return Ok(hit);
        }

        let providers = order_providers(
            self.sources
                .plugins_providing(PluginFunction::GetLyrics)
                .await?,
        );
        let query = build_query(track);
        let runtime = self.sources.runtime();
        let mut best: Option<Lyrics> = None;
        let mut best_words: Option<Vec<lrc::LineWords>> = None;
        let mut any_error = false;
        let mut asked = 0usize;
        for id in providers {
            asked += 1;
            let started = Instant::now();
            let res = runtime.get_lyrics(&id, &query).await;
            self.report(&id, started, res.as_ref().err()).await;
            let raw = match res {
                Ok(Some(raw)) => raw,
                Ok(None) => continue,
                Err(e) => {
                    tracing::debug!("lyrics provider {id} failed: {e}");
                    any_error = true;
                    continue;
                }
            };
            let words = raw
                .synced
                .as_deref()
                .map(lrc::parse_lrc_words)
                .filter(|w| w.iter().any(|l| !l.words.is_empty()));
            let Some(found) = to_lyrics(track, &id, raw) else {
                continue;
            };
            if found.is_synced() {
                best = Some(found);
                best_words = words;
                break;
            }
            if best.is_none() {
                best = Some(found);
            }
        }

        match &best {
            Some(l) => {
                let ttl = keep_for(l, any_error);
                self.remember(&key, best.clone(), ttl).await;
                if let Some(w) = &best_words {
                    self.remember_words(&key, w).await;
                }
            }
            // Only remember "none found" when every provider answered; an
            // outage must not hide lyrics for a day.
            None if asked > 0 && !any_error => self.remember(&key, None, MISSING_TTL_SECS).await,
            None => {}
        }
        Ok(best)
    }

    fn parse_lrc(&self, text: &str) -> Vec<LrcLine> {
        lrc::parse_lrc(text)
    }

    fn line_at(&self, lines: &[LrcLine], position_ms: u64) -> Option<usize> {
        lrc::line_at(lines, position_ms)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lines(last_ms: u64) -> Vec<LrcLine> {
        vec![
            LrcLine {
                start_ms: 1000,
                text: "a".into(),
            },
            LrcLine {
                start_ms: last_ms,
                text: "b".into(),
            },
        ]
    }

    #[test]
    fn synced_fits_rules() {
        assert!(synced_fits(&lines(120_000), None));
        assert!(!synced_fits(&lines(120_000), Some(666_000))); // 2:00 vs 11:06
        assert!(!synced_fits(&lines(300_000), Some(200_000))); // beyond the end
        assert!(synced_fits(&lines(203_000), Some(200_000))); // within tolerance
        assert!(synced_fits(&lines(180_000), Some(200_000))); // normal outro
        assert!(synced_fits(&lines(76_000), Some(222_000))); // short song, long outro
    }

    #[test]
    fn untimed_lyrics_found_while_a_source_failed_are_kept_shortly() {
        let mut l = Lyrics {
            plain: Some("a".into()),
            ..Default::default()
        };
        assert_eq!(keep_for(&l, true), PARTIAL_TTL_SECS);
        assert_eq!(keep_for(&l, false), FOUND_TTL_SECS);
        l.synced = lines(76_000);
        assert_eq!(keep_for(&l, true), FOUND_TTL_SECS);
    }

    #[test]
    fn lrclib_forced_first_rest_stable() {
        let v = order_providers(vec!["a".into(), "b".into(), LRCLIB_ID.into(), "c".into()]);
        assert_eq!(v, vec![LRCLIB_ID, "a", "b", "c"]);
        assert_eq!(order_providers(vec!["x".into()]), vec!["x"]);
    }

    #[test]
    fn unparsable_synced_falls_back_to_plain() {
        let t = Track::default();
        let l = to_lyrics(
            &t,
            "p",
            ProviderLyrics {
                synced: Some("no tags here".into()),
                plain: Some("hello".into()),
                ..Default::default()
            },
        )
        .unwrap();
        assert!(!l.is_synced());
        assert_eq!(l.plain.as_deref(), Some("hello"));
        assert!(
            to_lyrics(
                &t,
                "p",
                ProviderLyrics {
                    synced: Some("junk".into()),
                    plain: Some("  ".into()),
                    ..Default::default()
                }
            )
            .is_none()
        );
    }

    #[test]
    fn query_uses_first_artist_then_display() {
        let mut t = Track {
            title: "T".into(),
            artist_display: "A & B".into(),
            ..Default::default()
        };
        assert_eq!(build_query(&t).artist, "A & B");
        t.artists = vec![serene_types::ArtistCredit {
            name: "A".into(),
            ..Default::default()
        }];
        assert_eq!(build_query(&t).artist, "A");
    }
}

#[cfg(test)]
mod word_tests {
    use super::*;

    #[test]
    fn word_timings_round_trip_through_json() {
        let l = lrc::parse_lrc_words("[00:01.00]<00:01.00>Hi <00:01.40>you");
        assert_eq!(words_from_json(&words_to_json(&l)), l);
        assert_eq!(words_key("t1"), "words:t1");
    }
}
