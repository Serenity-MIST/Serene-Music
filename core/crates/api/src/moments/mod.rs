//! Behind `moments_api`: the listener's own songs with how, when and where
//! they were played, and choosing sets from them. Nothing here is exposed to
//! Dart. All of it works offline.

pub(crate) mod listen;
pub(crate) mod memory;
pub(crate) mod nightly;
pub(crate) mod sets;
pub(crate) mod steer;

#[cfg(test)]
mod tests;

use crate::state::Core;
use chrono::{Datelike, NaiveDateTime, Timelike};
use serde_json::Value;
use serene_mixes::less::Less;
use serene_types as st;
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub(crate) const DAY_MS: i64 = 86_400_000;
/// How long the loaded history is used before it is read again.
const POOL_AGE: Duration = Duration::from_secs(300);
/// Reasons kept for "why was this suggested".
const REASONS_MAX: usize = 600;
/// Songs remembered as just handed out, so the next set differs.
const RECENT_MAX: usize = 90;

/// Device setting: artists not wanted today, `{ "<artist id>": until_ms }`.
const NOT_TODAY_KEY: &str = "moments.not_today";
/// Device setting: when the phone was in the car, `[[from_ms, to_ms | null]]`.
const CAR_KEY: &str = "moments.in_car";
/// Device setting: how saved songs sound, by song id (see [`stored_sounds`]).
const SOUNDS_KEY: &str = "moments.sounds";
/// A drive that was never ended (the app was closed) counts this long at most.
pub(crate) const LONGEST_DRIVE_MS: i64 = 12 * 3_600_000;

/// What the moments features keep in memory while the app runs.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Default)]
pub(crate) struct MomentsMemory {
    pool: Option<PoolSlot>,
    sounds: Option<Arc<HashMap<String, Heard>>>,
    reasons: HashMap<String, String>,
    reason_order: VecDeque<String>,
    recent: VecDeque<String>,
    calls: u64,
    /// Songs in a row skipped within 20 s of starting, in the Play button's set.
    quick_skips: u32,
}

#[derive(Clone)]
struct PoolSlot {
    made: Instant,
    cell: Arc<tokio::sync::OnceCell<Arc<Pool>>>,
}

// ===========================================================================
// The songs
// ===========================================================================

/// One play that was not skipped, in the local time it was heard.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, Copy)]
pub(crate) struct Play {
    pub(crate) at: i64,
    pub(crate) local: NaiveDateTime,
    pub(crate) car: bool,
}

impl Play {
    pub(crate) fn part(&self) -> Part {
        Part::of_hour(self.local.hour())
    }
    fn weekend(&self) -> bool {
        is_weekend(self.local.weekday())
    }
}

pub(crate) fn is_weekend(d: chrono::Weekday) -> bool {
    matches!(d, chrono::Weekday::Sat | chrono::Weekday::Sun)
}

/// Part of the day. The app shows the same hours.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Part {
    Morning,
    Day,
    Evening,
    Night,
}

impl Part {
    pub(crate) fn of_hour(h: u32) -> Part {
        match h {
            5..=10 => Part::Morning,
            11..=16 => Part::Day,
            17..=21 => Part::Evening,
            _ => Part::Night,
        }
    }
    /// "in the morning", "at night".
    pub(crate) fn when(self) -> &'static str {
        match self {
            Part::Morning => "in the morning",
            Part::Day => "in the daytime",
            Part::Evening => "in the evening",
            Part::Night => "at night",
        }
    }
    pub(crate) fn name(self) -> &'static str {
        match self {
            Part::Morning => "morning",
            Part::Day => "daytime",
            Part::Evening => "evening",
            Part::Night => "night",
        }
    }
}

/// A song of the listener's with how they play it.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone)]
pub(crate) struct Song {
    pub(crate) track: st::Track,
    pub(crate) liked: bool,
    pub(crate) in_playlist: bool,
    /// Oldest first, skips left out.
    pub(crate) plays: Vec<Play>,
    pub(crate) skips: u32,
    pub(crate) completed: u32,
}

impl Song {
    pub(crate) fn last(&self) -> Option<&Play> {
        self.plays.last()
    }
    pub(crate) fn count(&self, keep: impl Fn(&Play) -> bool) -> usize {
        self.plays.iter().filter(|p| keep(p)).count()
    }
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Default)]
pub(crate) struct Pool {
    pub(crate) songs: Vec<Song>,
}

impl Pool {
    pub(crate) fn get(&self, id: &st::SereneId) -> Option<&Song> {
        self.songs.iter().find(|s| s.track.id == *id)
    }
}

/// The songs, from memory when read in the last few minutes. Two callers at
/// once share one read; no lock is held while it runs.
pub(crate) async fn pool(core: &Core) -> anyhow::Result<Arc<Pool>> {
    let cell = {
        let mut m = core.moments.lock();
        match &m.pool {
            Some(p) if p.made.elapsed() < POOL_AGE => p.cell.clone(),
            _ => {
                let cell = Arc::new(tokio::sync::OnceCell::new());
                m.pool = Some(PoolSlot {
                    made: Instant::now(),
                    cell: cell.clone(),
                });
                cell
            }
        }
    };
    Ok(cell.get_or_try_init(|| load_pool(core)).await?.clone())
}

/// Read the history again next time.
pub(crate) fn forget_pool(core: &Core) {
    core.moments.lock().pool = None;
}

/// Many songs by the id asked for (a merged id gives the surviving song).
async fn tracks_by_id(
    lib: &dyn st::traits::LibraryStore,
    ids: &[st::SereneId],
) -> anyhow::Result<HashMap<st::SereneId, st::Track>> {
    let mut out = HashMap::with_capacity(ids.len());
    for chunk in ids.chunks(200) {
        let found = lib.tracks(chunk).await?;
        if found.len() == chunk.len() {
            out.extend(chunk.iter().cloned().zip(found));
        } else {
            // One is missing, so the answers can't be matched up by place.
            for id in chunk {
                if let Some(t) = lib.track(id).await? {
                    out.insert(id.clone(), t);
                }
            }
        }
        // A big history must not keep other work waiting.
        tokio::task::yield_now().await;
    }
    Ok(out)
}

async fn load_pool(core: &Core) -> anyhow::Result<Arc<Pool>> {
    let began = Instant::now();
    let lib = core.services.library.as_ref();
    let mut events = lib.play_events(st::TimeRange::all(), false).await?;
    events.retain(|e| !e.private);
    events.sort_by_key(|e| e.started_at);
    let drives = read_drives(core).await;
    let in_car = |at: i64| {
        drives.iter().any(|(from, to)| {
            at >= *from && at < to.unwrap_or(i64::MAX).min(from + LONGEST_DRIVE_MS)
        })
    };

    let mut songs: Vec<Song> = Vec::new();
    let mut at: HashMap<st::SereneId, usize> = HashMap::new();
    let mut place = |t: st::Track, songs: &mut Vec<Song>| -> usize {
        *at.entry(t.id.clone()).or_insert_with(|| {
            songs.push(Song {
                track: t,
                liked: false,
                in_playlist: false,
                plays: Vec::new(),
                skips: 0,
                completed: 0,
            });
            songs.len() - 1
        })
    };
    let liked = st::Page {
        limit: 100_000,
        offset: 0,
    };
    for l in lib.liked_tracks(liked).await? {
        let i = place(l.track, &mut songs);
        songs[i].liked = true;
    }
    for p in lib.playlists().await? {
        for item in lib.playlist_items(&p.id).await.unwrap_or_default() {
            let i = place(item.track, &mut songs);
            songs[i].in_playlist = true;
        }
    }
    let mut seen = HashSet::new();
    let ids: Vec<st::SereneId> = events
        .iter()
        .filter(|e| seen.insert(e.track_id.clone()))
        .map(|e| e.track_id.clone())
        .collect();
    let tracks = tracks_by_id(lib, &ids).await?;
    for e in &events {
        let Some(t) = tracks.get(&e.track_id) else {
            continue;
        };
        let i = place(t.clone(), &mut songs);
        let song = &mut songs[i];
        if e.skipped {
            song.skips += 1;
            continue;
        }
        song.completed += u32::from(e.completed);
        let Some(utc) = chrono::DateTime::from_timestamp_millis(
            e.started_at
                .saturating_add(i64::from(e.tz_offset_min) * 60_000),
        ) else {
            continue;
        };
        song.plays.push(Play {
            at: e.started_at,
            local: utc.naive_utc(),
            car: in_car(e.started_at),
        });
    }
    tracing::info!(
        songs = songs.len(),
        plays = events.len(),
        ms = began.elapsed().as_millis() as u64,
        "moments: history read"
    );
    Ok(Arc::new(Pool { songs }))
}

// ===========================================================================
// Settings kept as JSON (missing or broken ones count as empty)
// ===========================================================================

pub(crate) async fn read_json<T: serde::de::DeserializeOwned + Default>(
    core: &Core,
    key: &str,
) -> T {
    match core.services.library.device_setting(key).await {
        Ok(Some(v)) => serde_json::from_value(v).unwrap_or_else(|e| {
            tracing::warn!(key, error = %e, "moments: a stored list can't be read, starting again");
            T::default()
        }),
        Ok(None) => T::default(),
        Err(e) => {
            tracing::warn!(key, error = %e, "moments: could not read a setting");
            T::default()
        }
    }
}

pub(crate) async fn write_json(
    core: &Core,
    key: &str,
    value: &impl serde::Serialize,
) -> anyhow::Result<()> {
    let v = serde_json::to_value(value)?;
    core.services.library.set_device_setting(key, &v).await?;
    Ok(())
}

/// Is a switch on? `false` and "false" are off, anything missing is `default`.
pub(crate) async fn switch(core: &Core, key: &str, default: bool) -> bool {
    match core.services.library.device_setting(key).await {
        Ok(Some(Value::Bool(b))) => b,
        Ok(Some(Value::String(s))) => match s.trim() {
            "true" => true,
            "false" => false,
            _ => default,
        },
        _ => default,
    }
}

type Drive = (i64, Option<i64>);

async fn read_drives(core: &Core) -> Vec<Drive> {
    read_json(core, CAR_KEY).await
}

/// How a song sounds as stored, or why it can't be worked out.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, Default, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(default)]
pub(crate) struct Heard {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub(crate) bpm: Option<f64>,
    #[serde(rename = "e")]
    pub(crate) energy: f64,
    #[serde(rename = "b", skip_serializing_if = "Option::is_none")]
    pub(crate) first_beat_ms: Option<i64>,
    #[serde(rename = "i", skip_serializing_if = "Option::is_none")]
    pub(crate) intro_end_ms: Option<i64>,
    /// The file that could not be listened to: not tried again until the song
    /// has another file.
    #[serde(rename = "x", skip_serializing_if = "Option::is_none")]
    pub(crate) failed: Option<String>,
    /// Its loudness was listened for too (older entries were not).
    #[serde(rename = "l", skip_serializing_if = "std::ops::Not::not")]
    pub(crate) loud: bool,
}

pub(crate) async fn stored_sounds(core: &Core) -> Arc<HashMap<String, Heard>> {
    if let Some(s) = core.moments.lock().sounds.clone() {
        return s;
    }
    let s: Arc<HashMap<String, Heard>> = Arc::new(read_json(core, SOUNDS_KEY).await);
    core.moments.lock().sounds = Some(s.clone());
    s
}

pub(crate) async fn save_sounds(core: &Core, all: HashMap<String, Heard>) -> anyhow::Result<()> {
    write_json(core, SOUNDS_KEY, &all).await?;
    core.moments.lock().sounds = Some(Arc::new(all));
    Ok(())
}

// ===========================================================================
// Choosing
// ===========================================================================

/// A small random number maker (splitmix64): sets should differ, not be secret.
pub(crate) struct Dice(u64);

impl Dice {
    pub(crate) fn roll(&mut self) -> f64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        ((z ^ (z >> 31)) >> 11) as f64 / (1u64 << 53) as f64
    }
}

/// Everything that applies to any set made right now.
pub(crate) struct Taste {
    pub(crate) now: i64,
    pub(crate) less: Less,
    away: HashSet<String>,
    hidden: HashSet<String>,
    hidden_artists: HashSet<String>,
    not_today: HashSet<String>,
    recent: HashSet<String>,
    sounds: Arc<HashMap<String, Heard>>,
    pub(crate) dice: Dice,
}

impl Taste {
    pub(crate) async fn read(core: &Core) -> anyhow::Result<Taste> {
        let lib = core.services.library.as_ref();
        let now = st::now_ms();
        let mut hidden = HashSet::new();
        let mut hidden_artists = HashSet::new();
        for h in lib.hidden().await? {
            if h.entity_type == st::EntityType::Artist {
                hidden_artists.insert(h.entity_id.0);
            } else {
                hidden.insert(h.entity_id.0);
            }
        }
        let away = serene_mixes::snooze::read_snoozes(lib)
            .await?
            .into_iter()
            .filter(|(_, until)| *until > now)
            .map(|(id, _)| id)
            .collect();
        let less = serene_mixes::less::read_less(lib).await?;
        let not_today = not_today(core).await;
        let sounds = stored_sounds(core).await;
        let (recent, calls) = {
            let mut m = core.moments.lock();
            m.calls = m.calls.wrapping_add(1);
            (m.recent.iter().cloned().collect(), m.calls)
        };
        let nanos = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_nanos() as u64);
        Ok(Taste {
            now,
            less,
            away,
            hidden,
            hidden_artists,
            not_today,
            recent,
            sounds,
            dice: Dice(nanos ^ calls.wrapping_mul(0x9e37_79b9)),
        })
    }

    pub(crate) fn is_hidden(&self, t: &st::Track) -> bool {
        self.hidden.contains(t.id.as_str())
            || t.artists
                .iter()
                .any(|c| self.hidden_artists.contains(c.artist_id.as_str()))
    }

    /// May this song be in a set at all (not hidden, snoozed or by an artist
    /// who had enough today)?
    pub(crate) fn allows(&self, t: &st::Track) -> bool {
        !self.is_hidden(t) && !self.away.contains(t.id.as_str()) && !by_any(t, &self.not_today)
    }

    /// 0 calm to 1 party: heard from the file, else guessed from the tags.
    pub(crate) fn energy(&self, t: &st::Track) -> Option<f64> {
        self.heard(t)
            .map(|h| h.energy)
            .or_else(|| serene_mixes::energy_from_tags(t))
    }

    pub(crate) fn heard(&self, t: &st::Track) -> Option<&Heard> {
        self.sounds
            .get(t.id.as_str())
            .filter(|h| h.failed.is_none())
    }

    /// Taken off a song's score. One asked for less comes after all others,
    /// however often it was played.
    pub(crate) fn less_wanted(&self, t: &st::Track) -> f64 {
        let own = if self.less.has(t) { 50.0 } else { 0.0 };
        own + 3.0 * self.less.weight(t)
    }

    /// How much this person likes the song, whatever the moment. Every set
    /// adds what fits it on top.
    pub(crate) fn liking(&mut self, s: &Song) -> f64 {
        let plays = s.plays.len() as f64;
        let mut score = plays.ln_1p();
        if s.liked {
            score += 1.0;
        } else if s.in_playlist {
            score += 0.4;
        }
        // Often skipped songs drop, often finished ones rise a little.
        let starts = plays + f64::from(s.skips);
        if starts > 0.0 {
            score -= 2.0 * f64::from(s.skips) / starts;
            score += 0.4 * f64::from(s.completed) / starts;
        }
        // Heard a moment ago: not again so soon.
        if let Some(last) = s.last() {
            let hours = (self.now - last.at) as f64 / 3_600_000.0;
            if hours < 3.0 {
                score -= 2.5;
            } else if hours < 24.0 {
                score -= 0.7;
            }
        }
        if self.recent.contains(s.track.id.as_str()) {
            score -= 0.8;
        }
        score -= self.less_wanted(&s.track);
        score + self.dice.roll() * 1.2
    }
}

pub(crate) fn main_artist(t: &st::Track) -> Option<&st::ArtistCredit> {
    t.artists.iter().find(|c| !c.featured).or(t.artists.first())
}

/// What "the same artist" means when songs are put in order.
pub(crate) fn artist_key(t: &st::Track) -> String {
    main_artist(t).map_or_else(
        || t.artist_display.to_lowercase(),
        |c| c.artist_id.to_string(),
    )
}

fn by_any(t: &st::Track, artists: &HashSet<String>) -> bool {
    t.artists
        .iter()
        .any(|c| artists.contains(c.artist_id.as_str()))
}

pub(crate) async fn not_today(core: &Core) -> HashSet<String> {
    let now = st::now_ms();
    let all: BTreeMap<String, i64> = read_json(core, NOT_TODAY_KEY).await;
    all.into_iter()
        .filter(|(_, until)| *until > now)
        .map(|(id, _)| id)
        .collect()
}

/// No more of these artists until the day ends here.
pub(crate) async fn set_not_today(core: &Core, artist_id: &str) -> anyhow::Result<()> {
    let now = st::now_ms();
    let mut all: BTreeMap<String, i64> = read_json(core, NOT_TODAY_KEY).await;
    all.retain(|_, until| *until > now);
    all.insert(artist_id.to_string(), next_midnight(chrono::Local::now()));
    write_json(core, NOT_TODAY_KEY, &all).await
}

pub(crate) fn next_midnight(now: chrono::DateTime<chrono::Local>) -> i64 {
    now.date_naive()
        .succ_opt()
        .and_then(|d| d.and_hms_opt(0, 0, 0))
        // Clocks that change at midnight have no 00:00: a day later will do.
        .and_then(|d| d.and_local_timezone(chrono::Local).earliest())
        .map_or(now.timestamp_millis() + DAY_MS, |d| d.timestamp_millis())
}

/// One chosen song and the plain reason for it.
#[derive(Debug, Clone)]
pub(crate) struct Pick {
    pub(crate) track: st::Track,
    pub(crate) reason: String,
    pub(crate) score: f64,
}

/// The best `limit` picks, not too many by one artist, in an order where the
/// same artist never plays twice in a row unless there is no other way.
/// `after` is the artist playing before the set.
pub(crate) fn arrange(mut picks: Vec<Pick>, limit: usize, after: Option<&str>) -> Vec<Pick> {
    picks.sort_by(|a, b| b.score.total_cmp(&a.score));
    let cap = limit.div_ceil(5).max(2);
    let mut per: HashMap<String, usize> = HashMap::new();
    let (mut chosen, mut spare) = (Vec::new(), Vec::new());
    for p in picks {
        let n = per.entry(artist_key(&p.track)).or_default();
        if *n < cap && chosen.len() < limit {
            *n += 1;
            chosen.push(p);
        } else {
            spare.push(p);
        }
    }
    let room = limit.saturating_sub(chosen.len());
    chosen.extend(spare.into_iter().take(room));
    spread(chosen, after)
}

/// Order songs best first without the same artist twice in a row.
pub(crate) fn spread(mut left: Vec<Pick>, after: Option<&str>) -> Vec<Pick> {
    let mut per: HashMap<String, usize> = HashMap::new();
    for p in &left {
        *per.entry(artist_key(&p.track)).or_default() += 1;
    }
    let mut last = after.map(str::to_string);
    let mut out = Vec::with_capacity(left.len());
    while !left.is_empty() {
        let ok = |p: &Pick| last.as_deref() != Some(artist_key(&p.track).as_str());
        // An artist with more than half of what is left has to go now, or
        // the end would be all theirs.
        let must = left.iter().position(|p| {
            ok(p)
                && per
                    .get(&artist_key(&p.track))
                    .is_some_and(|n| n * 2 > left.len())
        });
        let i = must.or_else(|| left.iter().position(ok)).unwrap_or(0);
        let p = left.remove(i);
        let key = artist_key(&p.track);
        if let Some(n) = per.get_mut(&key) {
            *n -= 1;
        }
        last = Some(key);
        out.push(p);
    }
    out
}

/// Remember why these songs were handed out, and that they were.
pub(crate) fn remember(core: &Core, picks: &[Pick]) {
    let mut m = core.moments.lock();
    for p in picks {
        let id = p.track.id.to_string();
        if m.reasons.insert(id.clone(), p.reason.clone()).is_none() {
            m.reason_order.push_back(id.clone());
        }
        m.recent.push_back(id);
    }
    while m.recent.len() > RECENT_MAX {
        m.recent.pop_front();
    }
    while m.reason_order.len() > REASONS_MAX {
        if let Some(old) = m.reason_order.pop_front() {
            m.reasons.remove(&old);
        }
    }
}

pub(crate) fn why(core: &Core, track_id: &str) -> Option<String> {
    core.moments.lock().reasons.get(track_id).cloned()
}

/// Songs radio came up with, without artists who had enough today, and with
/// "less like this" songs left out when there are others.
pub(crate) async fn tidy_radio(core: &Core, mut tracks: Vec<st::Track>) -> Vec<st::Track> {
    let not_today = not_today(core).await;
    tracks.retain(|t| !by_any(t, &not_today));
    match serene_mixes::less::read_less(core.services.library.as_ref()).await {
        Ok(less) if tracks.iter().any(|t| !less.has(t)) => tracks.retain(|t| !less.has(t)),
        Ok(_) => {}
        Err(e) => tracing::debug!(error = %e, "moments: could not read the less-like-this list"),
    }
    tracks
}

/// "3 times", "once".
pub(crate) fn times(n: usize) -> String {
    match n {
        1 => "once".into(),
        2 => "twice".into(),
        n => format!("{n} times"),
    }
}
