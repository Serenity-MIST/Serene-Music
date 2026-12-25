//! Feature batch 1 (core side): typo-tolerant library search, credits by
//! person, word-timed and local lyrics, a downloads summary, and genre and
//! mood mixes.
//!
//! Search covers what the library knows: liked and played songs, songs in
//! playlists and local files. Credits work on the same set.

use crate::convert;
use crate::frb_generated::StreamSink;
use crate::models::{Lyrics, Track};
use crate::state;
use futures::StreamExt;
use serene_types as st;
use serene_types::traits::LibraryStore;
use std::collections::{HashMap, HashSet};
use std::time::{Duration, Instant};

fn sid(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

// ===========================================================================
// 8: library search that forgives typos and also reads lyrics and file names
// ===========================================================================

/// Where a library search hit matched.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SearchMatchField {
    Title,
    Artist,
    Album,
    /// The words are in the song's lyrics (only songs whose lyrics were read before).
    Lyrics,
    /// The words are in the local file's name.
    File,
}

/// One library search result.
#[derive(Debug, Clone, PartialEq)]
pub struct LibraryHit {
    pub track: Track,
    pub matched_in: SearchMatchField,
    /// 0.0..=1.0, higher is closer (1.0 = the words are in the text as typed).
    pub score: f32,
}

/// Lower case, letters and digits only, words separated by one space.
pub(crate) fn norm(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut gap = true;
    for c in s.chars() {
        if c.is_alphanumeric() {
            out.extend(c.to_lowercase());
            gap = false;
        } else if !gap {
            out.push(' ');
            gap = true;
        }
    }
    out.trim().to_string()
}

/// Edit distance between `a` and `b` (insert, delete, change, or swap two
/// neighbouring letters, each counting 1), or None when it is above `max`.
pub(crate) fn distance_within(a: &str, b: &str, max: usize) -> Option<usize> {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    if a.len().abs_diff(b.len()) > max {
        return None;
    }
    let (n, m) = (a.len(), b.len());
    let mut d = vec![vec![0usize; m + 1]; n + 1];
    for (i, row) in d.iter_mut().enumerate() {
        row[0] = i;
    }
    for (j, c) in d[0].iter_mut().enumerate() {
        *c = j;
    }
    for i in 1..=n {
        for j in 1..=m {
            let cost = usize::from(a[i - 1] != b[j - 1]);
            let mut v = (d[i - 1][j - 1] + cost)
                .min(d[i - 1][j] + 1)
                .min(d[i][j - 1] + 1);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                v = v.min(d[i - 2][j - 2] + 1);
            }
            d[i][j] = v;
        }
    }
    let dist = d[n][m];
    (dist <= max).then_some(dist)
}

/// How many typos a word of this length may have.
fn tolerance(len: usize) -> usize {
    match len {
        0..=3 => 0,
        4..=5 => 1,
        _ => 2,
    }
}

/// Is `q` an abbreviation of `w`: same first letter, the rest in order, and
/// shorter ("hrs" for "hours")? Only for words of 3 or more letters.
fn abbreviates(q: &str, w: &str) -> bool {
    let (qn, wn) = (q.chars().count(), w.chars().count());
    if qn < 3 || wn <= qn || q.chars().next() != w.chars().next() {
        return false;
    }
    let mut it = w.chars();
    q.chars().all(|c| it.any(|x| x == c))
}

/// Score of one query word against the words of a text: 1.0 when the text
/// has it (or a word starting with it), less per typo, None when nothing is close.
fn word_score(q: &str, words: &[&str]) -> Option<f32> {
    let mut best: Option<f32> = None;
    let tol = tolerance(q.chars().count());
    for w in words {
        let s = if w.starts_with(q) || (q.chars().count() >= 3 && w.contains(q)) {
            Some(1.0)
        } else {
            distance_within(q, w, tol)
                .map(|d| 1.0 - 0.2 * d as f32)
                .or_else(|| abbreviates(q, w).then_some(0.6))
        };
        if let Some(s) = s {
            best = Some(best.map_or(s, |b| b.max(s)));
        }
    }
    best
}

/// Match `q` (normalised, words) against title, artist and album. The field
/// that matches the most words is reported.
pub(crate) fn match_track(t: &st::Track, q: &str) -> Option<(SearchMatchField, f32)> {
    let qw: Vec<&str> = q.split(' ').filter(|w| !w.is_empty()).collect();
    if qw.is_empty() {
        return None;
    }
    let title = norm(&t.title);
    let artist = norm(&t.artist_display);
    let album = norm(t.album_title.as_deref().unwrap_or(""));
    let fields = [
        (SearchMatchField::Title, title),
        (SearchMatchField::Artist, artist),
        (SearchMatchField::Album, album),
    ];
    let words: Vec<(SearchMatchField, Vec<&str>)> = fields
        .iter()
        .map(|(f, s)| (*f, s.split(' ').filter(|w| !w.is_empty()).collect()))
        .collect();
    let mut total = 0.0f32;
    let mut per_field: HashMap<u8, f32> = HashMap::new();
    for w in &qw {
        let mut best: Option<(SearchMatchField, f32)> = None;
        for (f, ws) in &words {
            if let Some(s) = word_score(w, ws) {
                if best.is_none_or(|(_, b)| s > b) {
                    best = Some((*f, s));
                }
            }
        }
        let (f, s) = best?; // every word of the query must be found somewhere
        total += s;
        *per_field.entry(f as u8).or_default() += s;
    }
    let field = [
        SearchMatchField::Title,
        SearchMatchField::Artist,
        SearchMatchField::Album,
    ]
    .into_iter()
    .max_by(|a, b| {
        per_field
            .get(&(*a as u8))
            .unwrap_or(&0.0)
            .total_cmp(per_field.get(&(*b as u8)).unwrap_or(&0.0))
    })?;
    Some((field, total / qw.len() as f32))
}

/// Songs the library knows: liked, played, in playlists and local files.
/// Returns the songs and the file path of each local song.
pub(crate) async fn wide_pool(
    s: &st::traits::Services,
) -> anyhow::Result<(Vec<st::Track>, HashMap<st::SereneId, String>)> {
    let mut seen: HashSet<st::SereneId> = HashSet::new();
    let mut out: Vec<st::Track> = Vec::new();
    let pool = serene_mixes::library_pool(s.library.as_ref()).await?;
    for p in pool {
        if seen.insert(p.track.id.clone()) {
            out.push(p.track);
        }
    }
    let mut ids: Vec<st::SereneId> = Vec::new();
    for pl in s.library.playlists().await.unwrap_or_default() {
        for item in s.library.playlist_items(&pl.id).await.unwrap_or_default() {
            if seen.insert(item.track.id.clone()) {
                out.push(item.track);
            }
        }
    }
    let mut files: HashMap<st::SereneId, String> = HashMap::new();
    for f in s.device_store.local_files(None).await.unwrap_or_default() {
        if let Some(id) = f.track_id {
            if seen.insert(id.clone()) {
                ids.push(id.clone());
            }
            files.insert(id, f.path);
        }
    }
    for chunk in ids.chunks(500) {
        out.extend(s.library.tracks(chunk).await.unwrap_or_default());
    }
    Ok((out, files))
}

fn lyrics_text(v: &serde_json::Value) -> String {
    let mut text = String::new();
    if let Some(p) = v.get("plain").and_then(|p| p.as_str()) {
        text.push_str(p);
    }
    if let Some(a) = v.get("synced").and_then(|a| a.as_array()) {
        for l in a {
            if let Some(t) = l.get("text").and_then(|t| t.as_str()) {
                text.push(' ');
                text.push_str(t);
            }
        }
    }
    norm(&text)
}

/// Search the library. Typos are forgiven (one in short words, two in longer
/// ones), every word of the query must be found, and songs also match by
/// lyrics already read and by local file name. `limit` 0 means 30.
/// Used by: Search "In your library".
pub async fn search_library(query: String, limit: u32) -> anyhow::Result<Vec<LibraryHit>> {
    let limit = if limit == 0 { 30 } else { limit as usize };
    let q = norm(&query);
    if q.is_empty() {
        return Ok(Vec::new());
    }
    let s = state::services()?;
    let (pool, files) = wide_pool(&s).await?;
    let mut hits: Vec<(st::Track, SearchMatchField, f32)> = Vec::new();
    let mut taken: HashSet<st::SereneId> = HashSet::new();
    // The store's own search first (finds songs outside the pool too).
    let mut all = s
        .library
        .search(&query, (limit * 2).clamp(1, 100) as u32)
        .await
        .map(|r| r.tracks)
        .unwrap_or_default();
    all.extend(pool.iter().cloned());
    for t in &all {
        if taken.contains(&t.id) {
            continue;
        }
        if let Some((f, sc)) = match_track(t, &q) {
            taken.insert(t.id.clone());
            hits.push((t.clone(), f, sc));
        }
    }
    // File names of local songs.
    for t in &pool {
        if taken.contains(&t.id) {
            continue;
        }
        if let Some(path) = files.get(&t.id) {
            let name = norm(path.rsplit(['/', '\\']).next().unwrap_or(path));
            if name.contains(&q) {
                taken.insert(t.id.clone());
                hits.push((t.clone(), SearchMatchField::File, 0.9));
            }
        }
    }
    // Lyrics that were read before (needs a few letters, exact words).
    if q.chars().count() >= 4 {
        for t in pool.iter().take(2000) {
            if taken.contains(&t.id) {
                continue;
            }
            if let Ok(Some(v)) = s
                .plugin_store
                .cache_get(serene_lyrics::CACHE_PLUGIN_ID, t.id.as_str())
                .await
            {
                if lyrics_text(&v).contains(&q) {
                    taken.insert(t.id.clone());
                    hits.push((t.clone(), SearchMatchField::Lyrics, 0.7));
                }
            }
        }
    }
    hits.sort_by(|a, b| b.2.total_cmp(&a.2));
    hits.truncate(limit);
    Ok(hits
        .into_iter()
        .map(|(t, matched_in, score)| LibraryHit {
            track: t.into(),
            matched_in,
            score,
        })
        .collect())
}

// ===========================================================================
// 10 and 31: songs by writer, producer or other credit
// ===========================================================================

fn role_group(role: &str) -> String {
    let r = role.trim().to_lowercase();
    match r.as_str() {
        "composer" | "lyricist" | "writer" | "songwriter" | "author" => "writer".into(),
        _ => r,
    }
}

/// Does `t` credit `who` (a `person_id` or a plain name) in `role`?
pub(crate) fn credits_person(t: &st::Track, who: &str, role: Option<&str>) -> bool {
    let want = role.map(role_group).filter(|r| !r.is_empty());
    let who_norm = norm(who);
    t.credits.iter().any(|c| {
        let ids = [
            convert::person_id(&c.name, c.mbid.as_deref()),
            convert::person_id(&c.name, None),
        ];
        let by_id = ids.iter().any(|i| i == who.trim());
        let by_name = !who_norm.is_empty() && norm(&c.name) == who_norm;
        (by_id || by_name) && want.as_ref().is_none_or(|r| &role_group(&c.role) == r)
    })
}

/// Songs in the library credited to a person: `name_or_person_id` is a
/// `Credit.person_id` or a name; `role` (writer, producer, ...) narrows it
/// (composer, lyricist and writer count as one). Used by: credits sheet
/// "Other songs by this writer / producer".
pub async fn tracks_by_credit(
    name_or_person_id: String,
    role: Option<String>,
) -> anyhow::Result<Vec<Track>> {
    let s = state::services()?;
    let (pool, _) = wide_pool(&s).await?;
    let mut found: Vec<st::Track> = pool
        .into_iter()
        .filter(|t| credits_person(t, &name_or_person_id, role.as_deref()))
        .collect();
    found.sort_by(|a, b| a.title.cmp(&b.title));
    Ok(convert::vec(found))
}

// ===========================================================================
// 38, 44 and 39: word timings, local lyrics, lyrics saved with downloads
// ===========================================================================

/// One word of a lyric line with its start time.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LyricWord {
    pub start_ms: i64,
    pub text: String,
}

/// A lyric line with its word timings (`words` is empty when the lyrics only
/// have line timings).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LyricLineWords {
    pub start_ms: i64,
    pub text: String,
    pub words: Vec<LyricWord>,
}

fn to_line_words(v: Vec<serene_lyrics::LineWords>) -> Vec<LyricLineWords> {
    v.into_iter()
        .map(|l| LyricLineWords {
            start_ms: convert::i(l.start_ms),
            text: l.text,
            words: l
                .words
                .into_iter()
                .map(|w| LyricWord {
                    start_ms: convert::i(w.start_ms),
                    text: w.text,
                })
                .collect(),
        })
        .collect()
}

/// The audio file of a song on this device: a finished download or a local file.
async fn device_file(s: &st::traits::Services, id: &st::SereneId) -> Option<String> {
    if let Ok(Some(d)) = s.device_store.download(id).await {
        if d.status == st::DownloadStatus::Done {
            if let Some(p) = d.file_path {
                return Some(p);
            }
        }
    }
    s.device_store
        .local_file_for_track(id)
        .await
        .ok()
        .flatten()
        .map(|f| f.path)
}

fn lyrics_from_local(
    track: &st::Track,
    l: &serene_downloads::local_lyrics::LocalLyrics,
) -> st::Lyrics {
    st::Lyrics {
        track_id: track.id.clone(),
        synced: l
            .synced
            .as_deref()
            .map(serene_lyrics::parse_lrc)
            .unwrap_or_default(),
        plain: l.plain.clone(),
        instrumental: false,
        language: None,
        plugin_id: Some("local".into()),
    }
}

/// Lyrics for a song, local ones first: a sibling `.lrc`, then the lyrics tag
/// inside the file (local files and downloads), then the lyrics sources. Use
/// this instead of `lyrics_for_track` to get them. Used by: Now Playing lyrics.
pub async fn lyrics_with_local(track_id: String) -> anyhow::Result<Option<Lyrics>> {
    let s = state::services()?;
    let id = sid(&track_id);
    let Some(track) = s.catalog.track(&id).await? else {
        anyhow::bail!("{}", st::SereneError::NotFound(format!("song {track_id}")));
    };
    if let Some(path) = device_file(&s, &id).await {
        if let Some(l) = serene_downloads::local_lyrics::read_local_lyrics(&path) {
            return Ok(Some(lyrics_from_local(&track, &l).into()));
        }
    }
    // Asked just after the start, "none" would only mean "no source yet".
    state::wait_plugins_ready(&*state::core()?).await;
    Ok(s.lyrics.lyrics(&track).await?.map(Into::into))
}

/// Word timings of a song's lyrics (enhanced LRC `<mm:ss.xx>word`). Empty
/// when the lyrics have none; then highlight whole lines. Reads the local
/// `.lrc` first, then what the lyrics source gave. Used by: Now Playing lyrics.
pub async fn lyric_words(track_id: String) -> anyhow::Result<Vec<LyricLineWords>> {
    let s = state::services()?;
    let id = sid(&track_id);
    if let Some(path) = device_file(&s, &id).await {
        if let Some(l) = serene_downloads::local_lyrics::read_local_lyrics(&path) {
            if let Some(text) = l.synced {
                let w = serene_lyrics::parse_lrc_words(&text);
                if w.iter().any(|x| !x.words.is_empty()) {
                    return Ok(to_line_words(w));
                }
            }
        }
    }
    if let Some(track) = s.catalog.track(&id).await? {
        state::wait_plugins_ready(&*state::core()?).await;
        let _ = s.lyrics.lyrics(&track).await; // makes sure they are fetched and cached
    }
    let cached = s
        .plugin_store
        .cache_get(
            serene_lyrics::CACHE_PLUGIN_ID,
            &serene_lyrics::words_key(&track_id),
        )
        .await?;
    Ok(cached
        .map(|v| to_line_words(serene_lyrics::words_from_json(&v)))
        .unwrap_or_default())
}

/// LRC text for lyrics, so a download keeps them next to the file.
pub(crate) fn lyrics_to_sidecar(l: &st::Lyrics) -> Option<String> {
    if l.is_synced() {
        let mut out = String::new();
        for line in &l.synced {
            let cs = line.start_ms / 10;
            out.push_str(&format!(
                "[{:02}:{:02}.{:02}]{}\n",
                cs / 6000,
                (cs / 100) % 60,
                cs % 100,
                line.text
            ));
        }
        return Some(out);
    }
    l.plain.clone().filter(|p| !p.trim().is_empty())
}

/// Downloads whose lyrics were looked at in this run (file, when it was saved):
/// they have them, or nobody does.
static LYRICS_SEEN: std::sync::Mutex<std::collections::BTreeSet<(String, i64)>> =
    std::sync::Mutex::new(std::collections::BTreeSet::new());

/// Fetch and keep the lyrics of finished downloads that have none beside the
/// file yet (at most `max` looked up per call, each with a time limit). One
/// call works at a time; another returns at once.
pub(crate) async fn save_lyrics_for_downloads(s: &st::traits::Services, max: usize) {
    static RUNNING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
    let Ok(_one) = RUNNING.try_lock() else {
        return;
    };
    let seen = || LYRICS_SEEN.lock().unwrap_or_else(|e| e.into_inner());
    let done = match s
        .device_store
        .downloads(Some(st::DownloadStatus::Done))
        .await
    {
        Ok(d) => d,
        Err(_) => return,
    };
    let (mut asked, mut lost) = (0, 0);
    for d in done {
        // No use going on without a connection.
        if asked >= max || lost >= 3 {
            break;
        }
        let Some(path) = d.file_path.clone() else {
            continue;
        };
        let key = (path.clone(), d.completed_at.unwrap_or(0));
        if seen().contains(&key) {
            continue;
        }
        if serene_downloads::local_lyrics::read_local_lyrics(&path).is_some() {
            seen().insert(key);
            continue;
        }
        let Ok(Some(track)) = s.catalog.track(&d.track_id).await else {
            continue;
        };
        asked += 1;
        let got = tokio::time::timeout(Duration::from_secs(10), s.lyrics.lyrics(&track)).await;
        let Ok(Ok(found)) = got else {
            lost += 1;
            continue;
        };
        if let Some(text) = found.as_ref().and_then(lyrics_to_sidecar) {
            serene_downloads::local_lyrics::write_sidecar(&path, &text);
        }
        seen().insert(key);
    }
}

// ===========================================================================
// 79: one summary for a grouped downloads notification
// ===========================================================================

/// All downloads at a glance.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadsSummary {
    /// Songs being downloaded or waiting their turn.
    pub active: u32,
    /// Songs finished.
    pub done: u32,
    /// Songs in the list (finished, active and failed).
    pub total: u32,
    /// Bytes saved so far across them (finished files plus the active ones' progress).
    pub bytes: i64,
    /// Bytes still to come for the active ones, when sizes are known.
    pub bytes_left: i64,
    /// Songs that failed.
    pub failed: u32,
}

pub(crate) fn summarise(items: &[st::DownloadItem]) -> DownloadsSummary {
    let mut s = DownloadsSummary {
        active: 0,
        done: 0,
        total: items.len() as u32,
        bytes: 0,
        bytes_left: 0,
        failed: 0,
    };
    for d in items {
        s.bytes += d.bytes_done as i64;
        match d.status {
            st::DownloadStatus::Done => s.done += 1,
            st::DownloadStatus::Failed => s.failed += 1,
            st::DownloadStatus::Paused => {}
            _ => {
                s.active += 1;
                if let Some(t) = d.bytes_total {
                    s.bytes_left += t.saturating_sub(d.bytes_done) as i64;
                }
            }
        }
    }
    s
}

/// The downloads summary now. Used by: the downloads notification, Downloads screen.
pub async fn downloads_progress() -> anyhow::Result<DownloadsSummary> {
    let items = state::services()?.device_store.downloads(None).await?;
    Ok(summarise(&items))
}

/// The summary again whenever downloads change (at most twice a second).
/// Subscribe once. Used by: the downloads notification.
pub fn downloads_progress_stream(sink: StreamSink<DownloadsSummary>) -> anyhow::Result<()> {
    let s = state::services()?;
    let mut events = s.downloads.events();
    state::runtime().spawn(async move {
        let mut last = Instant::now() - Duration::from_secs(1);
        let mut pending = false;
        loop {
            let next = tokio::time::timeout(Duration::from_millis(500), events.next()).await;
            match next {
                Ok(Some(_)) => pending = true,
                Ok(None) => break,
                Err(_) => {}
            }
            if pending && last.elapsed() >= Duration::from_millis(500) {
                pending = false;
                last = Instant::now();
                if let Ok(items) = s.device_store.downloads(None).await {
                    if sink.add(summarise(&items)).is_err() {
                        break;
                    }
                }
            }
        }
    });
    Ok(())
}

// ===========================================================================
// 5 and 4: genre mix and mood picker
// ===========================================================================

/// What the mood picker offers.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MoodKind {
    Calm,
    Focus,
    Energy,
    Sad,
    Party,
}

impl From<MoodKind> for serene_mixes::Mood {
    fn from(m: MoodKind) -> Self {
        match m {
            MoodKind::Calm => serene_mixes::Mood::Calm,
            MoodKind::Focus => serene_mixes::Mood::Focus,
            MoodKind::Energy => serene_mixes::Mood::Energy,
            MoodKind::Sad => serene_mixes::Mood::Sad,
            MoodKind::Party => serene_mixes::Mood::Party,
        }
    }
}

/// A mix from one genre out of the songs you liked or played ("rock" also
/// finds "Indie Rock"). `limit` 0 means 30. Used by: genre chips, "Mix from this genre".
pub async fn genre_mix(genre: String, limit: u32) -> anyhow::Result<Vec<Track>> {
    let s = state::services()?;
    Ok(convert::vec(
        serene_mixes::genre_mix(s.library.as_ref() as &dyn LibraryStore, &genre, limit).await?,
    ))
}

/// A mix for a mood, from your songs, chosen by genre tags and tempo (songs
/// without either are left out). `limit` 0 means 30. Used by: mood picker.
pub async fn mood_mix(mood: MoodKind, limit: u32) -> anyhow::Result<Vec<Track>> {
    let s = state::services()?;
    Ok(convert::vec(
        serene_mixes::mood_mix(s.library.as_ref() as &dyn LibraryStore, mood.into(), limit).await?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn t(title: &str, artist: &str, album: &str) -> st::Track {
        st::Track {
            id: sid("t"),
            title: title.into(),
            artist_display: artist.into(),
            album_title: Some(album.into()),
            ..Default::default()
        }
    }

    #[test]
    fn distance_is_bounded() {
        assert_eq!(distance_within("kitten", "sitten", 2), Some(1));
        assert_eq!(distance_within("abc", "abc", 0), Some(0));
        assert_eq!(distance_within("blinding", "blnidng", 2), Some(2));
        assert_eq!(distance_within("abcdef", "uvwxyz", 2), None);
        assert_eq!(distance_within("a", "abcd", 2), None);
    }

    #[test]
    fn typos_are_forgiven_but_not_everything() {
        let tr = t("Blinding Lights", "The Weeknd", "After Hours");
        let m = match_track(&tr, "blindng lihgts").unwrap();
        assert_eq!(m.0, SearchMatchField::Title);
        assert!(m.1 < 1.0 && m.1 > 0.5);
        assert_eq!(
            match_track(&tr, "weekend").unwrap().0,
            SearchMatchField::Artist
        );
        assert_eq!(
            match_track(&tr, "after hrs").unwrap().0,
            SearchMatchField::Album
        );
        assert_eq!(match_track(&tr, "blinding lights").unwrap().1, 1.0);
        assert!(match_track(&tr, "completely different").is_none());
        // every word must be found
        assert!(match_track(&tr, "blinding zebra").is_none());
        // short words get no typo allowance
        assert!(match_track(&t("Cat", "Dog", "Bird"), "cot").is_none());
    }

    #[test]
    fn credits_match_by_person_id_or_name_and_role_group() {
        let mut tr = t("S", "A", "B");
        tr.credits = vec![
            st::Credit {
                name: "Max  Martin".into(),
                role: "composer".into(),
                detail: None,
                mbid: Some("ABC-1".into()),
            },
            st::Credit {
                name: "Rick Rubin".into(),
                role: "producer".into(),
                detail: None,
                mbid: None,
            },
        ];
        assert!(credits_person(&tr, "mbid:abc-1", None));
        assert!(credits_person(&tr, "name:max martin", Some("writer")));
        assert!(credits_person(&tr, "Max Martin", Some("lyricist")));
        assert!(!credits_person(&tr, "Max Martin", Some("producer")));
        assert!(credits_person(&tr, "name:rick rubin", Some("Producer")));
        assert!(!credits_person(&tr, "nobody", None));
        assert_eq!(convert::person_id("Rick  Rubin", None), "name:rick rubin");
    }

    #[test]
    fn download_summary_counts_states_and_bytes() {
        let item = |status, done: u64, total: Option<u64>| st::DownloadItem {
            track_id: sid("x"),
            origin: st::DownloadOrigin::Manual,
            allow_mobile: false,
            smart_reason: None,
            status,
            plugin_id: None,
            source_ref: None,
            file_path: None,
            format: None,
            bitrate_kbps: None,
            bytes_total: total,
            bytes_done: done,
            attempts: 0,
            last_error: None,
            requested_at: 0,
            completed_at: None,
            last_played_at: None,
        };
        let s = summarise(&[
            item(st::DownloadStatus::Done, 100, Some(100)),
            item(st::DownloadStatus::Downloading, 30, Some(100)),
            item(st::DownloadStatus::Queued, 0, None),
            item(st::DownloadStatus::Failed, 0, None),
        ]);
        assert_eq!((s.active, s.done, s.total, s.failed), (2, 1, 4, 1));
        assert_eq!((s.bytes, s.bytes_left), (130, 70));
    }

    /// A big library like the user's: 1,500 songs, one in a hundred is
    /// "Blinding Lights", and some lyrics hold the words "blinding lights".
    fn big_library() -> (Vec<st::Track>, Vec<serde_json::Value>) {
        let words = [
            "night", "drive", "ocean", "river", "golden", "hour", "velvet", "weather", "neon",
            "tides", "paper", "moon", "harbour", "echo", "summer", "rain",
        ];
        let pick = |i: usize, k: usize| words[(i * 7 + k * 3) % words.len()];
        let tracks: Vec<st::Track> = (0..1500)
            .map(|i| {
                let title = if i % 100 == 7 {
                    format!("Blinding Lights {i}")
                } else {
                    format!("{} {} {}", pick(i, 0), pick(i, 1), i)
                };
                let mut tr = t(
                    &title,
                    &format!("Artist {} {}", pick(i % 1700, 2), i % 1700),
                    &format!("Album {} {}", pick(i, 3), i),
                );
                tr.id = sid(&format!("t{i}"));
                tr
            })
            .collect();
        let lyrics: Vec<serde_json::Value> = (0..1500)
            .map(|i| {
                let lines: Vec<serde_json::Value> = (0..40)
                    .map(|l| {
                        let text = if i % 250 == 3 && l == 12 {
                            "I said ooh, I'm blinding lights tonight".to_string()
                        } else {
                            format!(
                                "{} {} {} and the {} goes on {}",
                                pick(i, l),
                                pick(l, i),
                                pick(i + l, 1),
                                pick(l, 2),
                                l
                            )
                        };
                        serde_json::json!({ "start_ms": l * 4000, "text": text })
                    })
                    .collect();
                serde_json::json!({ "plain": null, "synced": lines })
            })
            .collect();
        (tracks, lyrics)
    }

    /// What `search_library` does for one query: match every song by title,
    /// artist and album, then read the lyrics of the ones that did not match.
    fn search_pass(
        tracks: &[st::Track],
        lyrics: &[serde_json::Value],
        query: &str,
    ) -> (usize, usize) {
        let q = norm(query);
        let mut hits = 0;
        let mut unmatched: Vec<usize> = Vec::new();
        for (i, tr) in tracks.iter().enumerate() {
            if match_track(tr, &q).is_some() {
                hits += 1;
            } else {
                unmatched.push(i);
            }
        }
        let lyric_hits = unmatched
            .into_iter()
            .filter(|i| lyrics_text(&lyrics[*i]).contains(&q))
            .count();
        (hits, lyric_hits)
    }

    #[test]
    fn typo_query_on_a_big_library_finds_the_song() {
        let (tracks, lyrics) = big_library();
        // "blindng" is "blinding" with a letter missing: all 15 copies match by title.
        let (hits, lyric_hits) = search_pass(&tracks, &lyrics, "blindng lights");
        assert_eq!(hits, 15);
        // Lyrics need the words as written, so a typo finds none there...
        assert_eq!(lyric_hits, 0);
        // ...and the right spelling finds the 6 songs whose lyrics have the phrase.
        let (_, lyric_hits) = search_pass(&tracks, &lyrics, "blinding lights");
        assert_eq!(lyric_hits, 6);
    }

    /// Timing of one typo query over a big library (about 100 ms in a release
    /// build). Ignored in debug builds, where timings mean nothing; run with
    /// `cargo test -p serene-api --lib features_api --release`.
    #[test]
    #[cfg_attr(
        debug_assertions,
        ignore = "timing is only meaningful in release builds"
    )]
    fn typo_query_on_a_big_library_is_fast() {
        let (tracks, lyrics) = big_library();
        let started = std::time::Instant::now();
        let (hits, lyric_hits) = search_pass(&tracks, &lyrics, "blindng lights");
        let ms = started.elapsed().as_millis();
        println!(
            "search_library work for 1500 songs: {ms} ms ({hits} title hits, {lyric_hits} lyric hits)"
        );
        assert!(ms < 1500, "typo search took {ms} ms");
    }

    #[test]
    fn lyrics_sidecar_keeps_timings() {
        let l = st::Lyrics {
            synced: vec![
                st::LrcLine {
                    start_ms: 1_500,
                    text: "a".into(),
                },
                st::LrcLine {
                    start_ms: 65_230,
                    text: "b".into(),
                },
            ],
            ..Default::default()
        };
        assert_eq!(lyrics_to_sidecar(&l).unwrap(), "[00:01.50]a\n[01:05.23]b\n");
        let p = st::Lyrics {
            plain: Some("hi".into()),
            ..Default::default()
        };
        assert_eq!(lyrics_to_sidecar(&p).unwrap(), "hi");
        assert!(lyrics_to_sidecar(&st::Lyrics::default()).is_none());
    }
}
