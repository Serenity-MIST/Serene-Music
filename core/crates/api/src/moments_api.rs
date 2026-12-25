//! Music picked for the moment, from the listener's own history. No AI and no
//! network needed: play history, likes, genre tags, tempo and the sound of the
//! songs saved on the phone.

use crate::models::Track;
use crate::moments::{self, listen, memory, nightly, sets, steer as direction};
use crate::state;

/// A set of songs with the plain reason each one was picked.
#[derive(Debug, Clone, PartialEq)]
pub struct SongSet {
    pub title: String,
    /// One line under the title, e.g. "What you play on weekday mornings".
    pub subtitle: String,
    pub tracks: Vec<Track>,
    /// One per track, same order, e.g. "Played 14 times at night".
    pub reasons: Vec<String>,
    pub total_ms: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MomentKind {
    Morning,
    Day,
    Evening,
    Night,
    Driving,
}

/// A month that has plays, for the time machine.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TimeMonth {
    pub year: i32,
    pub month: u32,
    pub plays: u32,
}

#[derive(Debug, Clone, PartialEq)]
pub struct MemoryHit {
    pub track: Track,
    /// Why it matches, e.g. "Played Friday 18 Dec at 21:40 in the car".
    pub why: String,
}

/// How a song sounds, worked out on the phone from its saved file.
#[derive(Debug, Clone, PartialEq)]
pub struct SongSound {
    pub bpm: Option<f64>,
    /// 0 calm to 1 party.
    pub energy: f64,
    pub first_beat_ms: Option<i64>,
    /// Where the full sound comes in after the intro.
    pub intro_end_ms: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NightlyReport {
    pub at_ms: i64,
    pub saved: u32,
    pub checked: u32,
    pub repaired: u32,
    pub still_broken: Vec<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct DayScore {
    /// `YYYY-MM-DD`, local.
    pub day: String,
    pub starts: u32,
    /// Half of the starts were faster than this.
    pub typical_start_ms: i64,
    pub stops: u32,
    /// 0 to 100.
    pub score: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SteerKind {
    Calmer,
    Livelier,
    MoreLikeThis,
    SomethingElse,
    /// No more of the current artist today.
    NotThisArtist,
    OnlyNew,
}

/// The one Play button: the best set for right now. `driving` when connected
/// to a car. Two quick skips in it change direction (see `skip_next`).
pub async fn just_play(driving: bool, limit: u32) -> anyhow::Result<SongSet> {
    sets::just_play(&*state::core()?, driving, limit).await
}

pub async fn moment_mix(moment: MomentKind, limit: u32) -> anyhow::Result<SongSet> {
    sets::moment_mix(&*state::core()?, moment, limit).await
}

/// Months with plays, newest first.
pub async fn time_machine_months() -> anyhow::Result<Vec<TimeMonth>> {
    sets::months(&*state::core()?).await
}

pub async fn time_machine(year: i32, month: u32, limit: u32) -> anyhow::Result<SongSet> {
    sets::time_machine(&*state::core()?, year, month, limit).await
}

/// Songs played a lot once and not for a long time.
pub async fn forgotten_favourites(limit: u32) -> anyhow::Result<SongSet> {
    sets::forgotten(&*state::core()?, limit).await
}

/// A set that ends about when the trip does (within one minute when the
/// library allows it).
pub async fn trip_set(minutes: u32) -> anyhow::Result<SongSet> {
    sets::trip(&*state::core()?, minutes).await
}

/// `level` 0 calm to 1 party.
pub async fn energy_set(level: f64, limit: u32) -> anyhow::Result<SongSet> {
    sets::energy_set(&*state::core()?, level, limit).await
}

/// Replace the coming songs (not ones the person queued) to fit. Returns a
/// short line saying what changed.
pub async fn steer(kind: SteerKind) -> anyhow::Result<String> {
    direction::steer(&state::core()?, kind).await
}

/// Replace the coming songs (not ones the person queued) by energy level.
pub async fn steer_energy(level: f64) -> anyhow::Result<()> {
    direction::steer_energy(&state::core()?, level).await
}

/// "less like this": this song and close ones are suggested less.
pub async fn suggest_less(track_id: String) -> anyhow::Result<()> {
    direction::less_like(&*state::core()?, &track_id).await
}

/// Plain reason a suggested song was picked, if it was.
pub async fn why_suggested(track_id: String) -> anyhow::Result<Option<String>> {
    Ok(moments::why(&*state::core()?, &track_id))
}

/// Find a song by when it was played, where (car), how it felt or a lyric line:
/// "that slow one in the car last friday night".
pub async fn find_by_memory(text: String, limit: u32) -> anyhow::Result<Vec<MemoryHit>> {
    memory::find(&*state::core()?, &text, limit).await
}

/// Note where songs are played, so "in the car" can be found later.
pub async fn set_in_car(in_car: bool) -> anyhow::Result<()> {
    listen::set_in_car(&*state::core()?, in_car, serene_types::now_ms()).await
}

/// Where this song should start for this person, or None for 0:00. None when
/// "Start at the good part" is off.
pub async fn good_part_start(track_id: String) -> anyhow::Result<Option<i64>> {
    listen::good_part(&*state::core()?, &track_id).await
}

/// The person moved forward in the first part of a song (how starts are learned).
pub async fn note_seek(track_id: String, from_ms: i64, to_ms: i64) -> anyhow::Result<()> {
    listen::note_seek(&*state::core()?, &track_id, from_ms, to_ms).await
}

/// "Play the full song": always start this one at 0:00.
pub async fn always_play_full(track_id: String, on: bool) -> anyhow::Result<()> {
    listen::play_full(&*state::core()?, &track_id, on).await
}

/// True when this song always starts at 0:00 ("Always play this one in full").
pub async fn plays_full(track_id: String) -> anyhow::Result<bool> {
    Ok(listen::is_full(&*state::core()?, &track_id).await)
}

/// Known sound of a song (worked out already), or None.
pub async fn song_sound(track_id: String) -> anyhow::Result<Option<SongSound>> {
    Ok(nightly::sound_of(&*state::core()?, &track_id).await)
}

/// Work out the sound of up to `limit` saved songs that have none. Returns how
/// many were done. Slow: call it when charging or idle.
pub async fn analyse_saved_songs(limit: u32) -> anyhow::Result<u32> {
    nightly::listen_to_saved(&*state::core()?, limit).await
}

/// Night work on Wi-Fi: save likely songs for tomorrow, check playlist songs
/// and replace dead links, work out sounds. Follows the download rules.
pub async fn run_nightly() -> anyhow::Result<NightlyReport> {
    nightly::run(&state::core()?).await
}

pub async fn last_nightly() -> anyhow::Result<Option<NightlyReport>> {
    Ok(nightly::last(&*state::core()?).await)
}

/// One song start: time from tap or song change to sound.
pub async fn note_song_start(ms: i64) -> anyhow::Result<()> {
    listen::note_start(&*state::core()?, ms).await
}

/// The music stopped by itself (stall, no source).
pub async fn note_music_stop(why: String) -> anyhow::Result<()> {
    listen::note_stop(&*state::core()?, &why).await
}

/// Newest day first.
pub async fn playback_scores(days: u32) -> anyhow::Result<Vec<DayScore>> {
    listen::scores(&*state::core()?, days).await
}
