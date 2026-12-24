//! The ready-made sets: the Play button, moments of the day, trips, the time
//! machine, forgotten favourites and energy.

use super::{Part, Pick, Pool, Song, Taste, arrange, is_weekend, pool, remember, spread, times};
use crate::moments_api::{MomentKind, SongSet, TimeMonth};
use crate::state::Core;
use anyhow::{Result, bail};
use chrono::{Datelike, Timelike};
use std::collections::{BTreeMap, HashMap, HashSet};

const NOTHING: &str = "There is nothing to pick from yet. Play or like a few songs first.";
/// A trip should end this close to its time.
const TRIP_SLACK_MS: i64 = 60_000;
/// "Not for a long time".
const FORGOTTEN_MS: i64 = 90 * super::DAY_MS;

pub(crate) const MONTHS: [&str; 12] = [
    "January",
    "February",
    "March",
    "April",
    "May",
    "June",
    "July",
    "August",
    "September",
    "October",
    "November",
    "December",
];

fn limit_or(limit: u32, usual: usize) -> usize {
    if limit == 0 {
        usual
    } else {
        limit.min(500) as usize
    }
}

/// Finish a set: note the reasons and add up the time.
fn finish(core: &Core, title: String, subtitle: String, picks: Vec<Pick>) -> SongSet {
    remember(core, &picks);
    let total_ms = picks
        .iter()
        .filter_map(|p| p.track.duration_ms)
        .map(|d| i64::try_from(d).unwrap_or(0))
        .sum();
    let (tracks, reasons) = picks
        .into_iter()
        .map(|p| (p.track.into(), p.reason))
        .unzip();
    SongSet {
        title,
        subtitle,
        tracks,
        reasons,
        total_ms,
    }
}

/// The reason that holds for any moment.
pub(crate) fn plain_reason(s: &Song) -> String {
    match s.plays.len() {
        0 if s.liked => "In your liked songs".into(),
        0 if s.in_playlist => "In one of your playlists".into(),
        0 => "In your library".into(),
        n => format!("Played {}", times(n)),
    }
}

/// Songs scored for a moment, with how many of them have really been played
/// then (the rest fill up the set).
fn for_moment(pool: &Pool, taste: &mut Taste, when: When) -> (Vec<Pick>, usize) {
    let mut fitting = 0;
    let mut out = Vec::new();
    for s in &pool.songs {
        if !taste.allows(&s.track) {
            continue;
        }
        let mut score = taste.liking(s);
        let reason = match when {
            When::Driving => {
                let n = s.count(|p| p.car);
                score += 3.0 * (n as f64).ln_1p();
                (n > 0).then(|| format!("Played {} in the car", times(n)))
            }
            When::Part(part, weekend) => {
                let n = s.count(|p| p.part() == part);
                let same_days =
                    s.count(|p| p.part() == part && weekend.is_none_or(|w| p.weekend() == w));
                // Counted by share too, or the most played songs of all
                // would win every moment.
                let share = n as f64 / s.plays.len().max(1) as f64;
                score += 1.5 * (n as f64).ln_1p() + 1.0 * (same_days as f64).ln_1p() + share;
                (n > 0).then(|| format!("Played {} {}", times(n), part.when()))
            }
        };
        if reason.is_some() {
            fitting += 1;
        }
        out.push(Pick {
            track: s.track.clone(),
            reason: reason.unwrap_or_else(|| plain_reason(s)),
            score,
        });
    }
    (out, fitting)
}

#[derive(Clone, Copy)]
enum When {
    Driving,
    /// The second part: weekend or weekday, when it matters.
    Part(Part, Option<bool>),
}

/// One honest line for a set where `fitting` of the songs were played then.
fn moment_line(when: When, fitting: usize, any_plays: bool) -> String {
    match when {
        _ if !any_plays => "From your liked songs and playlists".into(),
        When::Driving if fitting >= 5 => "What you play in the car".into(),
        When::Driving => "Songs you play most, until there are enough drives to learn from".into(),
        When::Part(part, weekend) if fitting >= 5 => {
            let days = match weekend {
                Some(true) => "weekend ",
                Some(false) => "weekday ",
                None => "",
            };
            let part = match part {
                Part::Day => "days".into(),
                p => format!("{}s", p.name()),
            };
            format!("What you play on {days}{part}")
        }
        When::Part(..) => "Songs you play most".into(),
    }
}

pub(crate) async fn just_play(core: &Core, driving: bool, limit: u32) -> Result<SongSet> {
    let now = chrono::Local::now();
    let part = Part::of_hour(now.hour());
    let (title, when) = if driving {
        ("For the drive".to_string(), When::Driving)
    } else {
        // After midnight it is still the night of the day before.
        let day = if part == Part::Night && now.hour() < 5 {
            now.weekday().pred()
        } else {
            now.weekday()
        };
        (
            format!("Your {} {}", day_name(day), part.name()),
            When::Part(part, Some(is_weekend(day))),
        )
    };
    moment_set(core, title, when, limit).await
}

pub(crate) async fn moment_mix(core: &Core, moment: MomentKind, limit: u32) -> Result<SongSet> {
    let (title, when) = match moment {
        MomentKind::Morning => ("Morning", When::Part(Part::Morning, None)),
        MomentKind::Day => ("Daytime", When::Part(Part::Day, None)),
        MomentKind::Evening => ("Evening", When::Part(Part::Evening, None)),
        MomentKind::Night => ("Night", When::Part(Part::Night, None)),
        MomentKind::Driving => ("Driving", When::Driving),
    };
    moment_set(core, title.to_string(), when, limit).await
}

async fn moment_set(core: &Core, title: String, when: When, limit: u32) -> Result<SongSet> {
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    let (picks, fitting) = for_moment(&pool, &mut taste, when);
    if picks.is_empty() {
        bail!(NOTHING);
    }
    let any = pool.songs.iter().any(|s| !s.plays.is_empty());
    let line = moment_line(when, fitting, any);
    let picks = arrange(picks, limit_or(limit, 30), None);
    Ok(finish(core, title, line, picks))
}

pub(crate) fn day_name(d: chrono::Weekday) -> &'static str {
    use chrono::Weekday as W;
    match d {
        W::Mon => "Monday",
        W::Tue => "Tuesday",
        W::Wed => "Wednesday",
        W::Thu => "Thursday",
        W::Fri => "Friday",
        W::Sat => "Saturday",
        W::Sun => "Sunday",
    }
}

fn month_name(month: u32) -> &'static str {
    MONTHS
        .get((month as usize).wrapping_sub(1))
        .copied()
        .unwrap_or("that month")
}

// ===========================================================================
// Time machine and forgotten favourites
// ===========================================================================

pub(crate) async fn months(core: &Core) -> Result<Vec<TimeMonth>> {
    let pool = pool(core).await?;
    let taste = Taste::read(core).await?;
    let mut by: BTreeMap<(i32, u32), u32> = BTreeMap::new();
    for s in pool.songs.iter().filter(|s| taste.allows(&s.track)) {
        for p in &s.plays {
            *by.entry((p.local.year(), p.local.month())).or_default() += 1;
        }
    }
    Ok(by
        .into_iter()
        .rev()
        .map(|((year, month), plays)| TimeMonth { year, month, plays })
        .collect())
}

pub(crate) async fn time_machine(
    core: &Core,
    year: i32,
    month: u32,
    limit: u32,
) -> Result<SongSet> {
    if !(1..=12).contains(&month) {
        bail!("invalid input: month {month} is not between 1 and 12");
    }
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    let title = format!("{} {year}", month_name(month));
    let mut plays = 0;
    let mut picks = Vec::new();
    for s in &pool.songs {
        let n = s.count(|p| p.local.year() == year && p.local.month() == month);
        if n == 0 || !taste.allows(&s.track) {
            continue;
        }
        plays += n;
        picks.push(Pick {
            track: s.track.clone(),
            reason: format!("Played {} in {title}", times(n)),
            // That month decides; how much the song is liked now does not.
            score: (n as f64).ln_1p() * 2.0 - 3.0 * taste.less.weight(&s.track)
                + taste.dice.roll() * 0.8,
        });
    }
    if picks.is_empty() {
        bail!("There are no plays in {title}.");
    }
    let line = format!("What you played, {} that month", count(plays, "play"));
    let picks = arrange(picks, limit_or(limit, 30), None);
    Ok(finish(core, title, line, picks))
}

fn count(n: usize, what: &str) -> String {
    if n == 1 {
        format!("1 {what}")
    } else {
        format!("{n} {what}s")
    }
}

pub(crate) async fn forgotten(core: &Core, limit: u32) -> Result<SongSet> {
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    let mut picks = Vec::new();
    // "A lot" is five plays, or three when that finds next to nothing.
    for least in [5, 3] {
        picks.clear();
        for s in &pool.songs {
            let Some(last) = s.last() else { continue };
            if s.plays.len() < least
                || taste.now - last.at < FORGOTTEN_MS
                || !taste.allows(&s.track)
            {
                continue;
            }
            let score = taste.liking(s);
            picks.push(Pick {
                track: s.track.clone(),
                reason: format!(
                    "Played {}, last in {} {}",
                    times(s.plays.len()),
                    month_name(last.local.month()),
                    last.local.year()
                ),
                score,
            });
        }
        if picks.len() >= 5 {
            break;
        }
    }
    if picks.is_empty() {
        bail!(
            "No forgotten favourites yet. A song you played a lot shows up here once you haven't played it for three months."
        );
    }
    let picks = arrange(picks, limit_or(limit, 30), None);
    Ok(finish(
        core,
        "Forgotten favourites".into(),
        "Played a lot once, not in the last three months".into(),
        picks,
    ))
}

// ===========================================================================
// A set that ends when the trip does
// ===========================================================================

fn ms_of(p: &Pick) -> i64 {
    p.track
        .duration_ms
        .and_then(|d| i64::try_from(d).ok())
        .unwrap_or(0)
}

/// Fill `target` ms from `picks`, best first, then change the last few songs
/// so the total lands as close as it can.
pub(crate) fn fit_trip(mut picks: Vec<Pick>, target: i64) -> Vec<Pick> {
    // A song longer than the whole trip can't be in it; neither can one with
    // no known length.
    picks.retain(|p| ms_of(p) > 0 && ms_of(p) <= target + TRIP_SLACK_MS);
    picks.sort_by(|a, b| b.score.total_cmp(&a.score));
    let mut used: HashSet<usize> = HashSet::new();
    let mut chosen: Vec<usize> = Vec::new();
    let mut total = 0;
    // First with a cap per artist, then without, so one artist fills the
    // trip only when there is no one else.
    for cap in [4usize, usize::MAX] {
        let mut per: HashMap<String, usize> = HashMap::new();
        for i in &chosen {
            *per.entry(super::artist_key(&picks[*i].track)).or_default() += 1;
        }
        for (i, p) in picks.iter().enumerate() {
            let n = per.entry(super::artist_key(&p.track)).or_default();
            if used.contains(&i) || *n >= cap || total + ms_of(p) > target {
                continue;
            }
            *n += 1;
            used.insert(i);
            chosen.push(i);
            total += ms_of(p);
        }
    }
    // Take away up to three of the least wanted songs and put one or two
    // others back that fill the hole best.
    let free: Vec<usize> = (0..picks.len()).filter(|i| !used.contains(i)).collect();
    let mut best = ((target - total).abs(), 0usize, Vec::<usize>::new());
    for drop in 0..=3.min(chosen.len()) {
        let dropped = &chosen[chosen.len() - drop..];
        let hole = target - (total - dropped.iter().map(|i| ms_of(&picks[*i])).sum::<i64>());
        let mut spare: Vec<(i64, usize)> = free
            .iter()
            .chain(dropped)
            .take(600)
            .map(|i| (ms_of(&picks[*i]), *i))
            .collect();
        spare.sort_unstable();
        for (d, i) in &spare {
            if (hole - d).abs() < best.0 {
                best = ((hole - d).abs(), drop, vec![*i]);
            }
        }
        // Two songs: walk in from both ends of the sorted lengths.
        let (mut a, mut b) = (0, spare.len().saturating_sub(1));
        while a < b {
            let left = hole - spare[a].0 - spare[b].0;
            if left.abs() < best.0 {
                best = (left.abs(), drop, vec![spare[a].1, spare[b].1]);
            }
            if left > 0 {
                a += 1;
            } else {
                b -= 1;
            }
        }
        // Close enough: keep the songs the person likes most.
        if best.0 <= TRIP_SLACK_MS / 4 {
            break;
        }
    }
    let keep = chosen.len() - best.1.min(chosen.len());
    // A better fit was only found when songs were put back.
    if !best.2.is_empty() {
        chosen.truncate(keep);
        chosen.extend(best.2);
    }
    let mut slots: Vec<Option<Pick>> = picks.into_iter().map(Some).collect();
    chosen
        .into_iter()
        .filter_map(|i| slots.get_mut(i).and_then(Option::take))
        .collect()
}

pub(crate) async fn trip(core: &Core, minutes: u32) -> Result<SongSet> {
    if minutes == 0 {
        bail!("invalid input: a trip needs at least one minute");
    }
    // A day of music is the most that makes sense.
    let minutes = minutes.min(24 * 60);
    let target = i64::from(minutes) * 60_000;
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    let (picks, _) = for_moment(&pool, &mut taste, When::Driving);
    if picks.is_empty() {
        bail!(NOTHING);
    }
    let mut picks = spread(fit_trip(picks, target), None);
    if picks.is_empty() {
        bail!("None of your songs is short enough for a trip of {minutes} minutes.");
    }
    for p in &mut picks {
        p.score = 0.0;
    }
    let total: i64 = picks.iter().map(ms_of).sum();
    let mins = (total + 30_000) / 60_000;
    let line = if (target - total).abs() <= TRIP_SLACK_MS {
        "The last song ends about when you arrive".to_string()
    } else if total < target {
        format!("All that fits from your songs: {mins} of {minutes} minutes")
    } else {
        format!("The closest your songs come: {mins} minutes")
    };
    let title = if minutes < 60 {
        format!("{minutes} minute trip")
    } else if minutes % 60 == 0 {
        format!("{} hour trip", minutes / 60)
    } else {
        format!("{} h {} min trip", minutes / 60, minutes % 60)
    };
    Ok(finish(core, title, line, picks))
}

// ===========================================================================
// Energy
// ===========================================================================

pub(crate) fn clamp_level(level: f64) -> f64 {
    if level.is_nan() {
        0.5
    } else {
        level.clamp(0.0, 1.0)
    }
}

fn energy_word(e: f64) -> &'static str {
    if e < 0.38 {
        "calm"
    } else if e < 0.62 {
        "in between"
    } else {
        "lively"
    }
}

/// Why a song counts as calm or lively.
pub(crate) fn energy_reason(taste: &Taste, s: &Song, e: f64) -> String {
    let word = energy_word(e);
    if let Some(h) = taste.heard(&s.track) {
        return match h.bpm {
            Some(b) => format!("Sounds {word}, {b:.0} beats a minute"),
            None => format!("Sounds {word}"),
        };
    }
    match (s.track.genres.first(), s.track.bpm.filter(|b| *b > 0)) {
        (Some(g), Some(b)) => format!("Tagged {g}, {b} beats a minute"),
        (Some(g), None) => format!("Tagged {g}"),
        (None, Some(b)) => format!("{b} beats a minute"),
        (None, None) => plain_reason(s),
    }
}

/// Songs near an energy level, closest first; wider when there are few.
pub(crate) fn near_level(
    pool: &Pool,
    taste: &mut Taste,
    level: f64,
    enough: usize,
    keep: impl Fn(&Song, f64) -> bool,
) -> Vec<Pick> {
    let known: Vec<(&Song, f64)> = pool
        .songs
        .iter()
        .filter(|s| taste.allows(&s.track))
        .filter_map(|s| taste.energy(&s.track).map(|e| (s, e)))
        .filter(|(s, e)| keep(s, *e))
        .collect();
    let mut out = Vec::new();
    for width in [0.18, 0.3, 0.45] {
        out = known
            .iter()
            .filter(|(_, e)| (e - level).abs() <= width)
            .map(|(s, e)| Pick {
                track: s.track.clone(),
                reason: energy_reason(taste, s, *e),
                score: taste.liking(s) - 8.0 * (e - level).abs(),
            })
            .collect();
        if out.len() >= enough {
            break;
        }
    }
    out
}

pub(crate) async fn energy_set(core: &Core, level: f64, limit: u32) -> Result<SongSet> {
    let level = clamp_level(level);
    let limit = limit_or(limit, 30);
    let pool = pool(core).await?;
    let mut taste = Taste::read(core).await?;
    if !pool.songs.iter().any(|s| taste.allows(&s.track)) {
        bail!(NOTHING);
    }
    let picks = near_level(&pool, &mut taste, level, limit.min(20), |_, _| true);
    if picks.is_empty() {
        bail!(
            "None of your songs is known to be {} yet. Songs saved on the phone are listened to at night.",
            energy_word(level)
        );
    }
    let title = match energy_word(level) {
        "calm" => "Calm",
        "lively" => "Lively",
        _ => "In between",
    };
    let picks = arrange(picks, limit, None);
    Ok(finish(
        core,
        title.into(),
        "Your songs, by how they sound".into(),
        picks,
    ))
}
