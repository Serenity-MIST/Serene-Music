//! Library features built on settings and play history: skip in playlist,
//! ratings, smart playlists, listening age and genres, importing listening
//! history, and importing .m3u playlist files.
//!
//! Settings keys (synced unless noted):
//! - `playlist.skipped.<playlist id>`: JSON list of skipped track ids.
//! - `ratings.track`, `ratings.album`: JSON `{ id: stars }`.
//! - `smart.rules.<playlist id>`: JSON list of `{field, value}` rules.
//! - `playlist_folder` (device only): folder watched for .m3u files.
//! - `m3u.imported` (device only): `{ path: mtime_ms }` of imported files.

use crate::models::{EntityType, Playlist, Track};
use crate::state;
use futures::StreamExt;
use serde_json::{Value, json};
use serene_types as st;
use serene_types::traits::{LibraryStore, Services};
use std::collections::{BTreeMap, HashMap, HashSet};

const DAY_MS: i64 = 86_400_000;

fn sid(s: &str) -> st::SereneId {
    st::SereneId::from(s)
}

fn norm(s: &str) -> String {
    st::util::normalise(s)
}

fn local_year(ms: i64, tz_min: i32) -> i32 {
    use chrono::Datelike;
    chrono::DateTime::from_timestamp_millis(ms + i64::from(tz_min) * 60_000)
        .unwrap_or_default()
        .year()
}

fn year_of(date: &str) -> Option<i32> {
    date.get(..4)?
        .parse()
        .ok()
        .filter(|y| (1000..3000).contains(y))
}

// ===========================================================================
// Skip in this playlist (#17)
// ===========================================================================

fn skipped_key(playlist_id: &str) -> String {
    format!("playlist.skipped.{playlist_id}")
}

async fn read_skipped(lib: &dyn LibraryStore, playlist_id: &str) -> st::Result<Vec<String>> {
    Ok(lib
        .setting(&skipped_key(playlist_id))
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

/// Ids of the songs set to be skipped when this playlist plays. They stay
/// in the list. Used by: playlist page (greyed rows).
pub async fn skipped_in_playlist(playlist_id: String) -> anyhow::Result<Vec<String>> {
    let s = state::services()?;
    Ok(read_skipped(s.library.as_ref(), &playlist_id).await?)
}

/// Skip (or stop skipping) a song when this playlist plays.
/// Used by: playlist song menu "Skip in this playlist".
pub async fn set_skipped_in_playlist(
    playlist_id: String,
    track_id: String,
    skipped: bool,
) -> anyhow::Result<()> {
    let core = state::core()?;
    let lib = core.services.library.as_ref();
    let mut list = read_skipped(lib, &playlist_id).await?;
    let had = list.contains(&track_id);
    if skipped && !had {
        list.push(track_id);
    } else if !skipped && had {
        list.retain(|t| *t != track_id);
    } else {
        return Ok(());
    }
    lib.set_setting(&skipped_key(&playlist_id), &json!(list))
        .await?;
    core.changed();
    Ok(())
}

/// For the player: drop a playlist's skipped songs from the ids about to be
/// queued. The song at `start_index` is always kept (tapping it plays it).
/// Returns the ids and the new start index.
pub(crate) async fn without_skipped(
    services: &Services,
    playlist_id: &str,
    ids: Vec<String>,
    start_index: usize,
) -> (Vec<String>, usize) {
    let skipped: HashSet<String> = read_skipped(services.library.as_ref(), playlist_id)
        .await
        .unwrap_or_default()
        .into_iter()
        .collect();
    if skipped.is_empty() {
        return (ids, start_index);
    }
    let mut out = Vec::with_capacity(ids.len());
    let mut new_start = 0;
    for (i, id) in ids.into_iter().enumerate() {
        if i == start_index {
            new_start = out.len();
            out.push(id);
        } else if !skipped.contains(&id) {
            out.push(id);
        }
    }
    (out, new_start)
}

// ===========================================================================
// Ratings (#26)
// ===========================================================================

/// One rated song or album.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RatingEntry {
    pub id: String,
    pub stars: u8,
}

fn rating_key(t: &EntityType) -> anyhow::Result<&'static str> {
    match t {
        EntityType::Track => Ok("ratings.track"),
        EntityType::Album => Ok("ratings.album"),
        _ => anyhow::bail!("invalid input: only songs and albums can be rated"),
    }
}

async fn read_ratings(lib: &dyn LibraryStore, key: &str) -> st::Result<BTreeMap<String, u8>> {
    Ok(lib
        .setting(key)
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default())
}

/// The stars (1 to 5) given to a song or album, or None. Used by: song and album menus.
pub async fn rating(entity_type: EntityType, id: String) -> anyhow::Result<Option<u8>> {
    let s = state::services()?;
    let key = rating_key(&entity_type)?;
    Ok(read_ratings(s.library.as_ref(), key)
        .await?
        .get(&id)
        .copied())
}

/// Rate a song or album 1 to 5 stars; None clears the rating.
/// Used by: song and album menus.
pub async fn set_rating(
    entity_type: EntityType,
    id: String,
    stars: Option<u8>,
) -> anyhow::Result<()> {
    let core = state::core()?;
    let key = rating_key(&entity_type)?;
    if let Some(n) = stars
        && !(1..=5).contains(&n)
    {
        anyhow::bail!("invalid input: a rating is 1 to 5 stars");
    }
    let lib = core.services.library.as_ref();
    let _one = state::LIST_EDIT.lock().await;
    let mut map = read_ratings(lib, key).await?;
    match stars {
        Some(n) => map.insert(id, n),
        None => map.remove(&id),
    };
    lib.set_setting(key, &json!(map)).await?;
    core.changed();
    Ok(())
}

/// Every rating of one kind (songs or albums). Used by: smart rules, rated lists.
pub async fn ratings(entity_type: EntityType) -> anyhow::Result<Vec<RatingEntry>> {
    let s = state::services()?;
    let key = rating_key(&entity_type)?;
    Ok(read_ratings(s.library.as_ref(), key)
        .await?
        .into_iter()
        .map(|(id, stars)| RatingEntry { id, stars })
        .collect())
}

// ===========================================================================
// Smart playlists (#19)
// ===========================================================================

/// What a smart rule looks at.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SmartRuleField {
    /// Liked songs (value ignored).
    Liked,
    /// Played in the last N days.
    PlayedWithinDays,
    /// Not played in the last N days.
    NotPlayedWithinDays,
    /// Added to the library in the last N days.
    AddedWithinDays,
    /// Shorter than N seconds.
    DurationUnderS,
    /// Longer than N seconds.
    DurationOverS,
    /// Has this genre (any case).
    Genre,
    /// Artist name contains this text.
    Artist,
    /// Rated N stars or more.
    RatingAtLeast,
}

impl SmartRuleField {
    fn name(self) -> &'static str {
        match self {
            Self::Liked => "liked",
            Self::PlayedWithinDays => "played_within_days",
            Self::NotPlayedWithinDays => "not_played_within_days",
            Self::AddedWithinDays => "added_within_days",
            Self::DurationUnderS => "duration_under_s",
            Self::DurationOverS => "duration_over_s",
            Self::Genre => "genre",
            Self::Artist => "artist",
            Self::RatingAtLeast => "rating_at_least",
        }
    }
    fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "liked" => Self::Liked,
            "played_within_days" => Self::PlayedWithinDays,
            "not_played_within_days" => Self::NotPlayedWithinDays,
            "added_within_days" => Self::AddedWithinDays,
            "duration_under_s" => Self::DurationUnderS,
            "duration_over_s" => Self::DurationOverS,
            "genre" => Self::Genre,
            "artist" => Self::Artist,
            "rating_at_least" => Self::RatingAtLeast,
            _ => return None,
        })
    }
    fn numeric(self) -> bool {
        !matches!(self, Self::Liked | Self::Genre | Self::Artist)
    }
}

/// One condition of a smart playlist. All rules must match.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SmartRule {
    pub field: SmartRuleField,
    pub value: String,
}

fn rules_key(playlist_id: &str) -> String {
    format!("smart.rules.{playlist_id}")
}

fn check_rules(rules: &[SmartRule]) -> anyhow::Result<()> {
    if rules.is_empty() {
        anyhow::bail!("invalid input: a smart playlist needs at least one rule");
    }
    for r in rules {
        let v = r.value.trim();
        if r.field.numeric() && v.parse::<u32>().is_err() {
            anyhow::bail!("invalid input: \"{v}\" is not a whole number");
        }
        if matches!(r.field, SmartRuleField::Genre | SmartRuleField::Artist) && v.is_empty() {
            anyhow::bail!("invalid input: a rule needs a value");
        }
        if r.field == SmartRuleField::RatingAtLeast && !(1..=5).contains(&v.parse::<u32>()?) {
            anyhow::bail!("invalid input: a rating is 1 to 5 stars");
        }
    }
    Ok(())
}

async fn save_rules(
    lib: &dyn LibraryStore,
    playlist_id: &str,
    rules: &[SmartRule],
) -> st::Result<()> {
    let v: Vec<Value> = rules
        .iter()
        .map(|r| json!({"field": r.field.name(), "value": r.value.trim()}))
        .collect();
    lib.set_setting(&rules_key(playlist_id), &Value::Array(v))
        .await
}

async fn load_rules(
    lib: &dyn LibraryStore,
    playlist_id: &str,
) -> st::Result<Option<Vec<SmartRule>>> {
    let Some(Value::Array(items)) = lib.setting(&rules_key(playlist_id)).await? else {
        return Ok(None);
    };
    Ok(Some(
        items
            .iter()
            .filter_map(|i| {
                Some(SmartRule {
                    field: SmartRuleField::parse(i.get("field")?.as_str()?)?,
                    value: i.get("value")?.as_str()?.to_string(),
                })
            })
            .collect(),
    ))
}

/// Make a smart playlist: a playlist whose songs are worked out from the
/// rules every time it is opened (see `smart_playlist_tracks`).
/// Used by: Library "New smart playlist".
pub async fn create_smart_playlist(
    name: String,
    rules: Vec<SmartRule>,
) -> anyhow::Result<Playlist> {
    let core = state::core()?;
    let name = name.trim();
    if name.is_empty() {
        anyhow::bail!("invalid input: a playlist needs a name");
    }
    check_rules(&rules)?;
    let lib = core.services.library.as_ref();
    let p = lib.create_playlist(name, None).await?;
    save_rules(lib, &p.id.0, &rules).await?;
    core.changed();
    Ok(p.into())
}

/// The rules of a smart playlist, or None for an ordinary playlist.
/// Used by: playlist page, smart playlist editor.
pub async fn smart_playlist_rules(playlist_id: String) -> anyhow::Result<Option<Vec<SmartRule>>> {
    let s = state::services()?;
    Ok(load_rules(s.library.as_ref(), &playlist_id).await?)
}

/// Change the rules of a smart playlist. Used by: smart playlist editor.
pub async fn update_smart_playlist(
    playlist_id: String,
    rules: Vec<SmartRule>,
) -> anyhow::Result<()> {
    let core = state::core()?;
    check_rules(&rules)?;
    let lib = core.services.library.as_ref();
    if load_rules(lib, &playlist_id).await?.is_none() {
        anyhow::bail!("invalid input: this is not a smart playlist");
    }
    save_rules(lib, &playlist_id, &rules).await?;
    core.changed();
    Ok(())
}

/// The songs a smart playlist holds right now (up to 500, newest in the
/// library first). Songs are chosen from your liked songs, everything you
/// have played and everything in your ordinary playlists; hidden songs are
/// left out. Used by: smart playlist page, play button.
pub async fn smart_playlist_tracks(playlist_id: String) -> anyhow::Result<Vec<Track>> {
    let s = state::services()?;
    let lib = s.library.as_ref();
    let rules = load_rules(lib, &playlist_id)
        .await?
        .ok_or_else(|| anyhow::anyhow!("invalid input: this is not a smart playlist"))?;
    Ok(run_rules(&s, &rules, st::now_ms())
        .await?
        .into_iter()
        .map(Into::into)
        .collect())
}

async fn run_rules(s: &Services, rules: &[SmartRule], now: i64) -> st::Result<Vec<st::Track>> {
    let lib = s.library.as_ref();
    let events = lib.play_events(st::TimeRange::all(), false).await?;
    let mut last_played: HashMap<String, i64> = HashMap::new();
    for e in events.iter().filter(|e| !e.private) {
        let x = last_played.entry(e.track_id.0.clone()).or_insert(0);
        *x = (*x).max(e.started_at);
    }
    let liked: Vec<st::LikedTrack> = lib
        .liked_tracks(st::Page {
            limit: 10_000,
            offset: 0,
        })
        .await?;
    let liked_ids: HashSet<String> = liked.iter().map(|l| l.track.id.0.clone()).collect();

    // Everything we may pick from.
    let mut pool: BTreeMap<String, st::Track> = BTreeMap::new();
    for l in liked {
        pool.insert(l.track.id.0.clone(), l.track);
    }
    for id in last_played.keys() {
        if !pool.contains_key(id)
            && let Some(t) = lib.track(&sid(id)).await?
        {
            pool.insert(t.id.0.clone(), t);
        }
    }
    for p in lib.playlists().await? {
        if p.track_count == 0 || load_rules(lib, &p.id.0).await?.is_some() {
            continue;
        }
        for item in lib.playlist_items(&p.id).await? {
            pool.entry(item.track.id.0.clone()).or_insert(item.track);
        }
    }

    let ratings = if rules
        .iter()
        .any(|r| r.field == SmartRuleField::RatingAtLeast)
    {
        read_ratings(lib, "ratings.track").await?
    } else {
        BTreeMap::new()
    };
    let num = |r: &SmartRule| r.value.trim().parse::<i64>().unwrap_or(0);
    let mut out: Vec<st::Track> = Vec::new();
    'tracks: for (id, t) in pool {
        let played = last_played.get(&id).copied();
        for r in rules {
            let ok = match r.field {
                SmartRuleField::Liked => liked_ids.contains(&id),
                SmartRuleField::PlayedWithinDays => {
                    played.is_some_and(|at| at >= now - num(r) * DAY_MS)
                }
                SmartRuleField::NotPlayedWithinDays => {
                    played.is_none_or(|at| at < now - num(r) * DAY_MS)
                }
                SmartRuleField::AddedWithinDays => t.created_at >= now - num(r) * DAY_MS,
                SmartRuleField::DurationUnderS => {
                    t.duration_ms.is_some_and(|d| (d as i64) < num(r) * 1000)
                }
                SmartRuleField::DurationOverS => {
                    t.duration_ms.is_some_and(|d| (d as i64) > num(r) * 1000)
                }
                SmartRuleField::Genre => {
                    let want = norm(&r.value);
                    t.genres.iter().any(|g| norm(g) == want)
                }
                SmartRuleField::Artist => {
                    let want = norm(&r.value);
                    norm(&t.artist_display).contains(&want)
                        || t.artists.iter().any(|a| norm(&a.name).contains(&want))
                }
                SmartRuleField::RatingAtLeast => {
                    ratings.get(&id).is_some_and(|n| i64::from(*n) >= num(r))
                }
            };
            if !ok {
                continue 'tracks;
            }
        }
        if !lib.is_track_hidden(&t.id).await? {
            out.push(t);
        }
    }
    out.sort_by(|a, b| {
        b.created_at
            .cmp(&a.created_at)
            .then(a.title.cmp(&b.title))
            .then(a.id.cmp(&b.id))
    });
    out.truncate(500);
    Ok(out)
}

// ===========================================================================
// Listening age and genres (#56, #58)
// ===========================================================================

/// Share of a year's plays from songs of one decade.
#[derive(Debug, Clone, PartialEq)]
pub struct DecadeShare {
    /// First year of the decade, e.g. 1990.
    pub decade: i32,
    /// 0.0 to 1.0; the shares add up to 1.
    pub share: f32,
}

/// What decade your listening lives in.
#[derive(Debug, Clone, PartialEq)]
pub struct ListeningAge {
    pub peak_decade: i32,
    pub median_release_year: i32,
    /// Oldest decade first.
    pub share_by_decade: Vec<DecadeShare>,
}

/// A genre and how many plays it got.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GenreCount {
    pub genre: String,
    pub plays: u32,
}

/// The song of every play in `year` (one entry per play).
async fn plays_in_year(s: &Services, year: i32) -> st::Result<Vec<st::Track>> {
    let lib = s.library.as_ref();
    let mut cache: HashMap<String, Option<st::Track>> = HashMap::new();
    let mut out = Vec::new();
    for e in lib.play_events(st::TimeRange::all(), false).await? {
        if e.private || local_year(e.started_at, e.tz_offset_min) != year {
            continue;
        }
        if !cache.contains_key(&e.track_id.0) {
            let t = lib.track(&e.track_id).await?;
            cache.insert(e.track_id.0.clone(), t);
        }
        if let Some(Some(t)) = cache.get(&e.track_id.0) {
            out.push(t.clone());
        }
    }
    Ok(out)
}

/// The decade your listening in `year` comes from, worked out from the
/// release years of the songs you played. None when there is no usable
/// history. Used by: Recap, Stats.
pub async fn listening_age(year: i32) -> anyhow::Result<Option<ListeningAge>> {
    let s = state::services()?;
    let mut years: Vec<i32> = Vec::new();
    let mut albums: HashMap<String, Option<i32>> = HashMap::new();
    for t in plays_in_year(&s, year).await? {
        let mut y = t.release_date.as_deref().and_then(year_of);
        if y.is_none()
            && let Some(aid) = &t.album_id
        {
            if !albums.contains_key(&aid.0) {
                let a = s.library.album(aid).await?;
                albums.insert(
                    aid.0.clone(),
                    a.and_then(|a| a.release_date.as_deref().and_then(year_of)),
                );
            }
            y = albums.get(&aid.0).copied().flatten();
        }
        years.extend(y);
    }
    if years.is_empty() {
        return Ok(None);
    }
    years.sort_unstable();
    let total = years.len() as f32;
    let mut by_decade: BTreeMap<i32, u32> = BTreeMap::new();
    for y in &years {
        *by_decade.entry(y.div_euclid(10) * 10).or_default() += 1;
    }
    let peak = by_decade
        .iter()
        .max_by_key(|(d, n)| (**n, std::cmp::Reverse(**d)))
        .map(|(d, _)| *d)
        .unwrap_or_default();
    Ok(Some(ListeningAge {
        peak_decade: peak,
        median_release_year: years[years.len() / 2],
        share_by_decade: by_decade
            .into_iter()
            .map(|(decade, n)| DecadeShare {
                decade,
                share: n as f32 / total,
            })
            .collect(),
    }))
}

async fn genre_counts(s: &Services, year: i32) -> st::Result<Vec<GenreCount>> {
    let mut counts: HashMap<String, (String, u32)> = HashMap::new();
    let mut albums: HashMap<String, Vec<String>> = HashMap::new();
    for t in plays_in_year(s, year).await? {
        let mut genres = t.genres.clone();
        if genres.is_empty()
            && let Some(aid) = &t.album_id
        {
            if !albums.contains_key(&aid.0) {
                let g = s
                    .library
                    .album(aid)
                    .await?
                    .map(|a| a.genres)
                    .unwrap_or_default();
                albums.insert(aid.0.clone(), g);
            }
            genres = albums[&aid.0].clone();
        }
        let mut seen = HashSet::new();
        for g in genres {
            let key = norm(&g);
            if key.is_empty() || !seen.insert(key.clone()) {
                continue;
            }
            counts.entry(key).or_insert((g.trim().to_string(), 0)).1 += 1;
        }
    }
    let mut v: Vec<GenreCount> = counts
        .into_values()
        .map(|(genre, plays)| GenreCount { genre, plays })
        .collect();
    v.sort_by(|a, b| b.plays.cmp(&a.plays).then(a.genre.cmp(&b.genre)));
    Ok(v)
}

/// How many different genres you played in `year`. Used by: Recap, Stats.
pub async fn genres_explored(year: i32) -> anyhow::Result<u32> {
    let s = state::services()?;
    Ok(genre_counts(&s, year).await?.len() as u32)
}

/// Your most played genres in `year` (`limit` 0 = 5). Used by: Recap, Stats.
pub async fn year_top_genres(year: i32, limit: u32) -> anyhow::Result<Vec<GenreCount>> {
    let s = state::services()?;
    let mut v = genre_counts(&s, year).await?;
    v.truncate(if limit == 0 { 5 } else { limit as usize });
    Ok(v)
}

// ===========================================================================
// Import listening history (#68)
// ===========================================================================

/// What an import of listening history did.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ImportHistoryResult {
    /// Plays added to your history.
    pub added: u32,
    /// Plays left out: under 30 seconds, not music, or already there.
    pub skipped: u32,
    /// Plays of songs that could not be found.
    pub unmatched: u32,
}

struct HistoryRow {
    at: i64,
    title: String,
    artist: String,
    /// None = unknown (counted as a full listen).
    ms_played: Option<u64>,
}

pub(crate) fn parse_time(s: &str) -> Option<i64> {
    use chrono::{DateTime, NaiveDateTime};
    if let Ok(d) = DateTime::parse_from_rfc3339(s) {
        return Some(d.timestamp_millis());
    }
    for f in ["%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M"] {
        if let Ok(d) = NaiveDateTime::parse_from_str(s, f) {
            return Some(d.and_utc().timestamp_millis());
        }
    }
    None
}

/// Rows from one file's JSON; `skipped` counts entries that are not music.
fn parse_history(text: &str, skipped: &mut u32) -> st::Result<Vec<HistoryRow>> {
    let bad = || st::SereneError::InvalidInput("that is not a history file".into());
    let v: Value = serde_json::from_str(text).map_err(|_| bad())?;
    let Value::Array(items) = v else {
        return Err(bad());
    };
    let mut rows = Vec::new();
    for it in &items {
        let text = |k: &str| it.get(k).and_then(Value::as_str).map(str::trim);
        let non_empty = |k: &str| text(k).filter(|s| !s.is_empty());
        let (title, artist, at, ms_played) = if it.get("ts").is_some() {
            // Spotify, extended (Streaming_History_Audio_*.json).
            (
                non_empty("master_metadata_track_name").map(String::from),
                non_empty("master_metadata_album_artist_name").map(String::from),
                text("ts").and_then(parse_time),
                it.get("ms_played").and_then(Value::as_u64),
            )
        } else if it.get("trackName").is_some() {
            // Spotify, basic (StreamingHistory*.json).
            (
                non_empty("trackName").map(String::from),
                non_empty("artistName").map(String::from),
                text("endTime").and_then(parse_time),
                it.get("msPlayed").and_then(Value::as_u64),
            )
        } else if it.get("header").is_some() {
            // Google Takeout (watch-history.json): YouTube Music entries only.
            if text("header") != Some("YouTube Music") {
                *skipped += 1;
                continue;
            }
            let artist = it
                .get("subtitles")
                .and_then(|s| s.get(0))
                .and_then(|s| s.get("name"))
                .and_then(Value::as_str)
                .map(|n| n.trim().trim_end_matches(" - Topic").trim().to_string());
            let title = non_empty("title")
                .map(|t| t.strip_prefix("Watched ").unwrap_or(t).trim().to_string());
            (title, artist, text("time").and_then(parse_time), None)
        } else {
            (None, None, None, None)
        };
        match (title, artist, at) {
            (Some(title), Some(artist), Some(at)) if !title.is_empty() && !artist.is_empty() => {
                rows.push(HistoryRow {
                    at,
                    title,
                    artist,
                    ms_played,
                })
            }
            _ => *skipped += 1, // podcasts, videos, broken rows
        }
    }
    Ok(rows)
}

/// A stable UUID-shaped id for an imported play, so importing the same
/// file twice adds nothing the second time.
pub(crate) fn import_event_id(at: i64, title: &str, artist: &str) -> String {
    fn fnv(seed: u64, s: &str) -> u64 {
        let mut h = 0xcbf29ce484222325u64 ^ seed;
        for b in s.bytes() {
            h ^= u64::from(b);
            h = h.wrapping_mul(0x100000001b3);
        }
        h
    }
    let key = format!("{at}|{}|{}", norm(title), norm(artist));
    let (a, b) = (fnv(1, &key), fnv(2, &key));
    format!(
        "{:08x}-{:04x}-8{:03x}-a{:03x}-{:012x}",
        (a >> 32) as u32,
        (a >> 16) as u16,
        a as u16 & 0xfff,
        (b >> 48) as u16 & 0xfff,
        b & 0xffff_ffff_ffff
    )
}

/// A Spotify or YouTube Music history file, by its name (in whatever folder).
pub(crate) fn is_history_name(path: &str) -> bool {
    let n = path
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(path)
        .to_lowercase();
    n.ends_with(".json")
        && (n.starts_with("streaminghistory")
            || n.starts_with("streaming_history_audio")
            || n == "watch-history.json")
}

pub(crate) fn history_files(path: &str) -> anyhow::Result<Vec<std::path::PathBuf>> {
    let p = std::path::Path::new(path);
    if p.is_file() {
        return Ok(vec![p.to_path_buf()]);
    }
    if !p.is_dir() {
        anyhow::bail!("not found: {path}");
    }
    // Look in subfolders too: a Spotify download unzips to
    // `my_spotify_data/Spotify Extended Streaming History/...`.
    fn walk(dir: &std::path::Path, depth: u32, out: &mut Vec<std::path::PathBuf>) {
        let Ok(entries) = std::fs::read_dir(dir) else {
            return;
        };
        for f in entries.filter_map(|e| e.ok().map(|e| e.path())) {
            if f.is_dir() {
                if depth < 4 {
                    walk(&f, depth + 1, out);
                }
                continue;
            }
            if is_history_name(&f.to_string_lossy()) {
                out.push(f);
            }
        }
    }
    let mut v = Vec::new();
    walk(p, 0, &mut v);
    v.sort();
    Ok(v)
}

pub(crate) fn song_key(title: &str, artist: &str) -> String {
    format!("{}|{}", norm(title), norm(artist))
}

pub(crate) fn imported_track(
    position: u32,
    title: String,
    artist: Option<String>,
) -> st::ImportedTrack {
    st::ImportedTrack {
        position,
        title,
        artists: artist.into_iter().collect(),
        album: None,
        duration_ms: None,
        raw_title: None,
        source_id: None,
        source_url: None,
        isrc: None,
        mbid: None,
        upc: None,
    }
}

/// Add your past plays from a Spotify download (`StreamingHistory*.json`,
/// `Streaming_History_Audio_*.json`) or a Google Takeout `watch-history.json`
/// (YouTube Music entries). `path` is a file, or a folder holding them.
/// Songs are matched by title and artist; plays under 30 seconds are left
/// out; importing the same file again adds nothing. Used by: Settings > Import.
pub async fn import_listening_history(path: String) -> anyhow::Result<ImportHistoryResult> {
    let core = state::core()?;
    let s = core.services.clone();
    let mut result = ImportHistoryResult::default();
    let mut rows = Vec::new();
    for f in history_files(&path)? {
        let text = tokio::fs::read_to_string(&f).await?;
        let mut skipped = 0;
        rows.extend(parse_history(&text, &mut skipped)?);
        result.skipped += skipped;
    }

    // Match each different song once.
    let mut unique: Vec<(String, String, String)> = Vec::new();
    let mut seen = HashSet::new();
    for r in &rows {
        let key = song_key(&r.title, &r.artist);
        if seen.insert(key.clone()) {
            unique.push((key, r.title.clone(), r.artist.clone()));
        }
    }
    let matcher = s.matcher.clone();
    let matched: HashMap<String, Option<st::Track>> = futures::stream::iter(unique)
        .map(|(key, title, artist)| {
            let matcher = matcher.clone();
            async move {
                let item = imported_track(0, title, Some(artist));
                let hit = matcher.match_imported(&item).await.ok().flatten();
                (key, hit.map(|h| h.0))
            }
        })
        .buffered(4)
        .collect::<Vec<_>>()
        .await
        .into_iter()
        .collect();

    let lib = s.library.as_ref();
    let mut have: HashSet<String> = lib
        .play_events(st::TimeRange::all(), true)
        .await?
        .into_iter()
        .map(|e| e.id.0)
        .collect();
    let device = lib.device_id();
    for r in rows {
        if r.ms_played.is_some_and(|ms| ms < 30_000) {
            result.skipped += 1;
            continue;
        }
        let Some(Some(track)) = matched.get(&song_key(&r.title, &r.artist)) else {
            result.unmatched += 1;
            continue;
        };
        let id = import_event_id(r.at, &r.title, &r.artist);
        if !have.insert(id.clone()) {
            result.skipped += 1;
            continue;
        }
        let secs = r
            .ms_played
            .or(track.duration_ms)
            .map(|ms| (ms / 1000) as u32)
            .unwrap_or(180);
        lib.record_play(&st::PlayEvent {
            id: sid(&id),
            track_id: track.id.clone(),
            device_id: device.clone(),
            started_at: r.at,
            seconds_played: secs,
            track_duration_ms: track.duration_ms,
            completed: track
                .duration_ms
                .is_none_or(|d| r.ms_played.is_none_or(|ms| ms * 10 >= d * 9)),
            skipped: false,
            private: false,
            context_type: None,
            context_id: None,
            plugin_id: None,
            tz_offset_min: 0,
        })
        .await?;
        result.added += 1;
    }
    if result.added > 0 {
        core.sync_soon();
        crate::changes_api::plays_edited(&core);
    }
    Ok(result)
}

// ===========================================================================
// Playlist files (#69)
// ===========================================================================

struct M3uEntry {
    path_or_url: String,
    /// From `#EXTINF:123,Artist - Title`.
    title: Option<String>,
    artist: Option<String>,
}

fn parse_m3u(text: &str) -> Vec<M3uEntry> {
    let mut out = Vec::new();
    let (mut title, mut artist) = (None, None);
    for line in text.trim_start_matches('\u{feff}').lines() {
        let line = line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(info) = line.strip_prefix("#EXTINF:") {
            let name = info.split_once(',').map(|x| x.1.trim()).unwrap_or("");
            match name.split_once(" - ") {
                Some((a, t)) => {
                    artist = Some(a.trim().to_string());
                    title = Some(t.trim().to_string());
                }
                None => {
                    artist = None;
                    title = (!name.is_empty()).then(|| name.to_string());
                }
            }
        } else if !line.starts_with('#') {
            out.push(M3uEntry {
                path_or_url: line.to_string(),
                title: title.take(),
                artist: artist.take(),
            });
        }
    }
    out
}

fn path_key(p: &str) -> String {
    p.replace('\\', "/").to_lowercase()
}

/// Make a playlist from a local .m3u / .m3u8 file. Entries are matched to
/// your scanned local files by path (then by file name), else by the
/// `#EXTINF` artist and title. Songs that can't be found are left out.
/// Used by: Library "Import playlist file".
pub async fn import_m3u(path: String) -> anyhow::Result<Playlist> {
    let core = state::core()?;
    // Songs that are not on the phone are searched for.
    state::wait_plugins_ready(&core).await;
    let s = core.services.clone();
    let file = std::path::Path::new(&path);
    if !file.is_file() {
        anyhow::bail!("not found: {path}");
    }
    let bytes = tokio::fs::read(file).await?;
    let text = String::from_utf8_lossy(&bytes).into_owned();
    let entries = parse_m3u(&text);
    let dir = file.parent().map(|p| p.to_path_buf()).unwrap_or_default();

    let mut by_path: HashMap<String, st::SereneId> = HashMap::new();
    let mut by_name: HashMap<String, st::SereneId> = HashMap::new();
    for f in s.device_store.local_files(None).await? {
        if let Some(id) = f.track_id {
            let key = path_key(&f.path);
            if let Some(name) = key.rsplit('/').next() {
                by_name
                    .entry(name.to_string())
                    .or_insert_with(|| id.clone());
            }
            by_path.insert(key, id);
        }
    }

    let mut ids: Vec<st::SereneId> = Vec::new();
    for e in entries {
        let mut found = None;
        if !e.path_or_url.contains("://") {
            let raw = std::path::Path::new(&e.path_or_url);
            let full = if raw.is_absolute() {
                raw.to_path_buf()
            } else {
                dir.join(raw)
            };
            found = by_path.get(&path_key(&full.to_string_lossy())).cloned();
            if found.is_none()
                && let Some(n) = path_key(&e.path_or_url).rsplit('/').next()
            {
                found = by_name.get(n).cloned();
            }
        }
        if found.is_none()
            && let Some(title) = e.title.clone()
        {
            let item = imported_track(ids.len() as u32, title, e.artist.clone());
            found = s
                .matcher
                .match_imported(&item)
                .await
                .ok()
                .flatten()
                .map(|h| h.0.id);
        }
        ids.extend(found);
    }

    let name = file
        .file_stem()
        .map(|n| n.to_string_lossy().trim().to_string())
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| "Imported playlist".into());
    let lib = s.library.as_ref();
    let playlist = lib.create_playlist(&name, None).await?;
    if !ids.is_empty() {
        if let Err(e) = lib
            .add_to_playlist(&playlist.id, &ids, st::InsertAt::End)
            .await
        {
            // No empty playlist left behind.
            let _ = lib.delete_playlist(&playlist.id).await;
            return Err(e.into());
        }
    }
    core.changed();
    let fresh = lib.playlist(&playlist.id).await?.unwrap_or(playlist);
    Ok(fresh.into())
}

/// Watch a folder for playlist files: `Some(path)` remembers the folder
/// (an empty string forgets it) and `None` uses the remembered one. Every
/// .m3u / .m3u8 in it that has not been imported yet (or changed since) is
/// imported. Returns the new playlists. Call it with `None` at start-up.
/// Used by: Settings > Local files, app start.
pub async fn watch_playlist_folder(path: Option<String>) -> anyhow::Result<Vec<Playlist>> {
    let s = state::services()?;
    let lib = s.library.as_ref();
    if let Some(p) = &path {
        lib.set_device_setting("playlist_folder", &json!(p.trim()))
            .await?;
    }
    let folder = match lib.device_setting("playlist_folder").await? {
        Some(Value::String(f)) if !f.trim().is_empty() => f,
        _ => return Ok(vec![]),
    };
    let dir = std::path::Path::new(&folder);
    if !dir.is_dir() {
        return Ok(vec![]);
    }
    let mut ledger: BTreeMap<String, i64> = lib
        .device_setting("m3u.imported")
        .await?
        .and_then(|v| serde_json::from_value(v).ok())
        .unwrap_or_default();
    let mut files: Vec<std::path::PathBuf> = std::fs::read_dir(dir)?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|f| {
            f.extension()
                .and_then(|e| e.to_str())
                .is_some_and(|e| matches!(e.to_ascii_lowercase().as_str(), "m3u" | "m3u8"))
        })
        .collect();
    files.sort();
    let mut made = Vec::new();
    for f in files {
        let mtime = std::fs::metadata(&f)
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
            .map(|d| d.as_millis() as i64)
            .unwrap_or(0);
        let key = f.to_string_lossy().into_owned();
        if ledger.get(&key) == Some(&mtime) {
            continue;
        }
        // Remember it first, so a broken file is not retried at every start.
        ledger.insert(key.clone(), mtime);
        if let Ok(p) = import_m3u(key).await {
            made.push(p);
        }
    }
    lib.set_device_setting("m3u.imported", &json!(ledger))
        .await?;
    Ok(made)
}

// ===========================================================================
// Browse local music by folder (#25)
// ===========================================================================

/// A scanned local song with where it lives.
#[derive(Debug, Clone, PartialEq)]
pub struct LocalTrack {
    pub track: Track,
    /// Full path of the file.
    pub path: String,
    /// The folder the file sits in.
    pub folder_path: String,
}

/// A folder in the local music tree.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LocalFolderNode {
    pub path: String,
    /// Last part of the path.
    pub name: String,
    /// Songs in this folder and everything below it.
    pub track_count: u32,
}

fn parent_dir(path: &str) -> String {
    std::path::Path::new(path)
        .parent()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// Local songs sorted by path: all of them with `None`, otherwise only the
/// files inside that folder, subfolders included. Used by: Local music, folder view.
pub async fn local_tracks(folder_path: Option<String>) -> anyhow::Result<Vec<LocalTrack>> {
    let s = state::services()?;
    let mut files = s.device_store.local_files(None).await?;
    if let Some(folder) = folder_path.as_deref().filter(|f| !f.trim().is_empty()) {
        let prefix = format!("{}/", path_key(folder).trim_end_matches('/'));
        files.retain(|f| path_key(&f.path).starts_with(&prefix));
    }
    files.sort_by(|a, b| a.path.cmp(&b.path));
    let mut out = Vec::with_capacity(files.len());
    for f in files {
        let Some(id) = f.track_id.clone() else {
            continue;
        };
        if let Some(t) = s.library.track(&id).await? {
            out.push(LocalTrack {
                track: t.into(),
                folder_path: parent_dir(&f.path),
                path: f.path,
            });
        }
    }
    Ok(out)
}

/// Every folder that holds local songs, with the folders above them up to
/// the scanned folder, sorted by path. `track_count` includes subfolders.
/// Used by: Local music, folder list.
pub async fn local_folders_tree() -> anyhow::Result<Vec<LocalFolderNode>> {
    let s = state::services()?;
    let mut counts: BTreeMap<String, u32> = BTreeMap::new();
    for f in s.device_store.local_files(None).await? {
        if f.track_id.is_none() {
            continue;
        }
        let root = path_key(&f.folder_path);
        let mut dir = parent_dir(&f.path);
        loop {
            *counts.entry(dir.clone()).or_default() += 1;
            let key = path_key(&dir);
            let up = parent_dir(&dir);
            // Stop at the scanned folder (or if the path can't go higher).
            if key == root || up.is_empty() || up == dir || !key.starts_with(&root) {
                break;
            }
            dir = up;
        }
    }
    Ok(counts
        .into_iter()
        .map(|(path, track_count)| LocalFolderNode {
            name: std::path::Path::new(&path)
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_else(|| path.clone()),
            path,
            track_count,
        })
        .collect())
}

#[cfg(test)]
mod unit {
    use super::*;

    #[test]
    fn spotify_and_takeout_rows() {
        let mut skipped = 0;
        let rows = parse_history(
            r#"[{"endTime":"2023-05-01 12:30","artistName":"A","trackName":"T","msPlayed":200000},
                {"endTime":"2023-05-01 12:31","artistName":"","trackName":"","msPlayed":1}]"#,
            &mut skipped,
        )
        .unwrap();
        assert_eq!((rows.len(), skipped), (1, 1));
        let rows = parse_history(
            r#"[{"ts":"2023-05-01T12:30:00Z","master_metadata_track_name":"T","master_metadata_album_artist_name":"A","ms_played":9},
                {"ts":"2023-05-01T12:30:00Z","master_metadata_track_name":null,"ms_played":9}]"#,
            &mut skipped,
        )
        .unwrap();
        assert_eq!((rows.len(), skipped), (1, 2));
        let rows = parse_history(
            r#"[{"header":"YouTube Music","title":"Watched Song","subtitles":[{"name":"Band - Topic"}],"time":"2023-05-01T12:30:00.123Z"},
                {"header":"YouTube","title":"Watched Cats","time":"2023-05-01T12:30:00Z"}]"#,
            &mut skipped,
        )
        .unwrap();
        assert_eq!((rows.len(), skipped), (1, 3));
        assert_eq!(
            (rows[0].title.as_str(), rows[0].artist.as_str()),
            ("Song", "Band")
        );
        assert_eq!(
            import_event_id(1, "A b", "C"),
            import_event_id(1, "a  B", "c")
        );
        assert_ne!(import_event_id(1, "A", "C"), import_event_id(2, "A", "C"));
    }

    #[test]
    fn history_files_look_in_subfolders() {
        let root = std::env::temp_dir().join(format!("serene-hist-{}", std::process::id()));
        let inner = root.join("Spotify Extended Streaming History");
        std::fs::create_dir_all(&inner).unwrap();
        for n in [
            "Streaming_History_Audio_2020.json",
            "Streaming_History_Audio_2026.json",
            "Streaming_History_Video_2026.json",
            "ReadMeFirst_ExtendedStreamingHistory.pdf",
        ] {
            std::fs::write(inner.join(n), "[]").unwrap();
        }
        let found: Vec<String> = history_files(root.to_str().unwrap())
            .unwrap()
            .iter()
            .map(|f| f.file_name().unwrap().to_string_lossy().into_owned())
            .collect();
        std::fs::remove_dir_all(&root).unwrap();
        assert_eq!(
            found,
            [
                "Streaming_History_Audio_2020.json",
                "Streaming_History_Audio_2026.json"
            ]
        );
    }

    #[test]
    fn m3u_lines() {
        let e = parse_m3u("\u{feff}#EXTM3U\n#EXTINF:200,Band - Song\nmusic/a.mp3\nhttp://x/y\n");
        assert_eq!(e.len(), 2);
        assert_eq!(e[0].artist.as_deref(), Some("Band"));
        assert_eq!(e[0].title.as_deref(), Some("Song"));
        assert!(e[1].title.is_none());
    }
}
