//! [`FakeLyrics`]: real LRC parsing plus provider lookup through [`SourceManager`].

use super::data;
use crate::traits::{LyricsProvider as LyricsTrait, SourceManager};
use crate::*;
use async_trait::async_trait;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

/// Parse one time tag body (`mm:ss`, `mm:ss.x`, `mm:ss.xx`, `mm:ss.xxx`) to ms.
pub fn parse_lrc_time(tag: &str) -> Option<u64> {
    let (m, rest) = tag.split_once(':')?;
    let m = m.trim();
    if m.is_empty() || !m.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let m: u64 = m.parse().ok()?;
    let (sec, frac) = match rest.split_once('.') {
        Some((s, f)) => (s, Some(f)),
        None => (rest, None),
    };
    let sec = sec.trim();
    if sec.is_empty() || !sec.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let sec: u64 = sec.parse().ok()?;
    let frac_ms = match frac {
        None => 0,
        Some(f) => {
            let f = f.trim();
            if f.is_empty() || !f.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let v: u64 = f.parse().ok()?;
            match f.len() {
                1 => v * 100,
                2 => v * 10,
                3 => v,
                n => v / 10u64.pow(n as u32 - 3),
            }
        }
    };
    Some(m * 60_000 + sec * 1000 + frac_ms)
}

/// Parse LRC text as [`LyricsTrait::parse_lrc`] describes. `[offset:+500]`
/// shows every line 500 ms earlier (LRC convention); times never go below 0.
pub fn parse_lrc(text: &str) -> Vec<LrcLine> {
    let mut offset: i64 = 0;
    let mut out: Vec<(u64, String)> = Vec::new();
    for raw in text.lines() {
        let mut rest = raw.trim();
        let mut times = Vec::new();
        while let Some(body_end) = rest.strip_prefix('[').and_then(|r| r.find(']')) {
            let tag = &rest[1..=body_end];
            if let Some(t) = parse_lrc_time(tag) {
                times.push(t);
            } else if let Some(v) = tag.trim().to_ascii_lowercase().strip_prefix("offset:") {
                offset = v.trim().trim_start_matches('+').parse().unwrap_or(0);
            }
            rest = rest[body_end + 2..].trim_start();
        }
        let text = rest.trim().to_string();
        for t in times {
            out.push((t, text.clone()));
        }
    }
    let mut lines: Vec<LrcLine> = out
        .into_iter()
        .map(|(t, text)| LrcLine {
            start_ms: (t as i64 - offset).max(0) as u64,
            text,
        })
        .collect();
    lines.sort_by_key(|l| l.start_ms);
    lines
}

/// Index of the line showing at `position_ms`, as [`LyricsTrait::line_at`] describes.
pub fn line_at(lines: &[LrcLine], position_ms: u64) -> Option<usize> {
    lines
        .partition_point(|l| l.start_ms <= position_ms)
        .checked_sub(1)
}

/// Lyrics through [`SourceManager::plugins_providing`]`(GetLyrics)`, LRCLIB
/// first, synced preferred over plain, cached per track in memory (only
/// found lyrics are cached). Health is recorded for every call.
pub struct FakeLyrics {
    sources: Arc<dyn SourceManager>,
    cache: Mutex<HashMap<String, crate::lyrics::Lyrics>>,
}

impl FakeLyrics {
    /// Lyrics looked up through `sources`.
    pub fn new(sources: Arc<dyn SourceManager>) -> Self {
        FakeLyrics {
            sources,
            cache: Mutex::new(HashMap::new()),
        }
    }

    fn cached(&self, id: &SereneId) -> Option<crate::lyrics::Lyrics> {
        self.cache
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .get(id.as_str())
            .cloned()
    }
}

#[async_trait]
impl LyricsTrait for FakeLyrics {
    async fn lyrics(&self, track: &Track) -> Result<Option<crate::lyrics::Lyrics>> {
        if let Some(l) = self.cached(&track.id) {
            return Ok(Some(l));
        }
        let mut providers = self
            .sources
            .plugins_providing(PluginFunction::GetLyrics)
            .await?;
        providers.sort_by_key(|p| p.as_str() != data::PLUGIN_LRCLIB);
        let query = LyricsQuery {
            title: track.title.clone(),
            artist: track
                .artists
                .first()
                .map(|a| a.name.clone())
                .unwrap_or_else(|| track.artist_display.clone()),
            album: track.album_title.clone(),
            duration_ms: track.duration_ms,
            isrc: track.isrc.clone(),
        };
        let runtime = self.sources.runtime();
        let mut fallback: Option<crate::lyrics::Lyrics> = None;
        for p in providers {
            let started = std::time::Instant::now();
            let res = runtime.get_lyrics(&p, &query).await;
            self.sources
                .record_call(CallOutcome {
                    plugin_id: p.clone(),
                    function: PluginFunction::GetLyrics,
                    ok: res.is_ok(),
                    timed_out: matches!(
                        res,
                        Err(SereneError::Plugin {
                            code: PluginErrorCode::Timeout,
                            ..
                        })
                    ),
                    duration_ms: started.elapsed().as_millis() as u32,
                    error: res.as_ref().err().map(|e| e.to_string()),
                    at: now_ms(),
                })
                .await?;
            let Ok(Some(raw)) = res else { continue };
            let synced = raw.synced.as_deref().map(parse_lrc).unwrap_or_default();
            let l = crate::lyrics::Lyrics {
                track_id: track.id.clone(),
                synced,
                plain: raw.plain.clone(),
                instrumental: raw.instrumental.unwrap_or(false),
                language: raw.language.clone(),
                plugin_id: Some(p.clone()),
            };
            if l.is_synced() {
                fallback = Some(l);
                break;
            }
            if fallback.is_none() && (l.plain.is_some() || l.instrumental) {
                fallback = Some(l);
            }
        }
        if let Some(l) = &fallback {
            self.cache
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(track.id.0.clone(), l.clone());
        }
        Ok(fallback)
    }

    fn parse_lrc(&self, text: &str) -> Vec<LrcLine> {
        parse_lrc(text)
    }

    fn line_at(&self, lines: &[LrcLine], position_ms: u64) -> Option<usize> {
        line_at(lines, position_ms)
    }
}
