//! "That slow one in the car last friday night": plain English time words
//! are read, the rest is looked for in titles, artists, albums and lyrics
//! already on the phone.

use super::sets::{MONTHS, day_name};
use super::{Play, Song, Taste, pool, times};
use crate::features_api::SearchMatchField;
use crate::features_api::{match_track, norm};
use crate::moments_api::MemoryHit;
use crate::state::Core;
use anyhow::{Result, bail};
use chrono::{Datelike, Days, Duration, Months, NaiveDate, Timelike, Weekday};
use serene_types as st;

/// Songs whose stored lyrics are read for one question.
const LYRICS_MAX: usize = 2_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Hours {
    Morning,
    Afternoon,
    Evening,
    Night,
}

impl Hours {
    /// People are loose about these, so the edges overlap.
    fn holds(self, h: u32) -> bool {
        match self {
            Hours::Morning => (4..12).contains(&h),
            Hours::Afternoon => (12..18).contains(&h),
            Hours::Evening => (17..23).contains(&h),
            Hours::Night => !(5..19).contains(&h),
        }
    }
}

/// What the words asked for.
#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, PartialEq, Default)]
pub(crate) struct Asked {
    /// First and last day, both included.
    days: Option<(NaiveDate, NaiveDate)>,
    weekday: Option<Weekday>,
    hours: Option<Hours>,
    car: bool,
    /// Some(true) lively, Some(false) calm.
    lively: Option<bool>,
    /// Words to look for, small words left out.
    words: String,
    /// The same with the small words, as typed (for a lyric line).
    line: String,
}

impl Asked {
    fn has_time(&self) -> bool {
        self.days.is_some() || self.weekday.is_some() || self.hours.is_some() || self.car
    }

    fn holds(&self, p: &Play) -> bool {
        // "Friday night" runs on into Saturday's small hours.
        let day = if self.hours == Some(Hours::Night) && p.local.hour() < 5 {
            p.local.date() - Duration::days(1)
        } else {
            p.local.date()
        };
        self.days.is_none_or(|(a, b)| day >= a && day <= b)
            && self.weekday.is_none_or(|w| day.weekday() == w)
            && self.hours.is_none_or(|h| h.holds(p.local.hour()))
            && (!self.car || p.car)
    }
}

const SMALL_WORDS: &[&str] = &[
    "a",
    "about",
    "again",
    "an",
    "and",
    "artist",
    "at",
    "by",
    "called",
    "during",
    "find",
    "for",
    "from",
    "goes",
    "had",
    "heard",
    "i",
    "in",
    "is",
    "it",
    "its",
    "last",
    "like",
    "listened",
    "listening",
    "me",
    "music",
    "my",
    "of",
    "on",
    "one",
    "played",
    "playing",
    "play",
    "remember",
    "some",
    "something",
    "song",
    "songs",
    "that",
    "the",
    "this",
    "to",
    "track",
    "tune",
    "was",
    "we",
    "went",
    "were",
    "what",
    "when",
    "where",
    "which",
    "while",
    "with",
];

fn weekday(w: &str) -> Option<Weekday> {
    const DAYS: [Weekday; 7] = [
        Weekday::Mon,
        Weekday::Tue,
        Weekday::Wed,
        Weekday::Thu,
        Weekday::Fri,
        Weekday::Sat,
        Weekday::Sun,
    ];
    DAYS.into_iter()
        .find(|d| day_name(*d).eq_ignore_ascii_case(w))
}

fn month(w: &str) -> Option<u32> {
    MONTHS
        .iter()
        .position(|m| m.eq_ignore_ascii_case(w))
        .map(|i| i as u32 + 1)
}

fn month_days(year: i32, month: u32) -> Option<(NaiveDate, NaiveDate)> {
    let first = NaiveDate::from_ymd_opt(year, month, 1)?;
    let last = first.checked_add_months(Months::new(1))?.pred_opt()?;
    Some((first, last))
}

/// Read the question. `today` is the local date.
pub(crate) fn read(text: &str, today: NaiveDate) -> Asked {
    let all = norm(text);
    let w: Vec<&str> = all.split(' ').filter(|x| !x.is_empty()).collect();
    let mut a = Asked::default();
    let mut rest: Vec<&str> = Vec::new();
    let back = |n: u64| today.checked_sub_days(Days::new(n)).unwrap_or(today);
    let year = |x: Option<&&str>| {
        x.filter(|x| x.len() == 4)
            .and_then(|x| x.parse::<i32>().ok())
            .filter(|y| (1990..=today.year()).contains(y))
    };
    let mut i = 0;
    while i < w.len() {
        let (this, next) = (w[i], w.get(i + 1).copied().unwrap_or(""));
        // How many words were understood here.
        let mut used = 1;
        match (this, next) {
            ("today", _) => a.days = Some((today, today)),
            ("tonight", _) => {
                a.days = Some((today, today));
                a.hours = Some(Hours::Night);
            }
            ("yesterday", _) => a.days = Some((back(1), back(1))),
            ("last", "night") => {
                a.days = Some((back(1), back(1)));
                a.hours = Some(Hours::Night);
                used = 2;
            }
            ("last", "week") => {
                let monday = back(u64::from(today.weekday().num_days_from_monday()) + 7);
                a.days = Some((monday, monday + Duration::days(6)));
                used = 2;
            }
            ("last", "month") => {
                let before = today - Duration::days(i64::from(today.day()));
                a.days = month_days(before.year(), before.month());
                used = 2;
            }
            ("last", "year") => {
                a.days = NaiveDate::from_ymd_opt(today.year() - 1, 1, 1)
                    .zip(NaiveDate::from_ymd_opt(today.year() - 1, 12, 31));
                used = 2;
            }
            ("last", d) if weekday(d).is_some() => {
                // The most recent one that is over: never today.
                let day = (1..=7).map(back).find(|x| weekday(d) == Some(x.weekday()));
                a.days = day.map(|x| (x, x));
                used = 2;
            }
            ("this", "week") => {
                let monday = back(u64::from(today.weekday().num_days_from_monday()));
                a.days = Some((monday, today));
                used = 2;
            }
            ("this", "month") => {
                a.days = Some((today.with_day(1).unwrap_or(today), today));
                used = 2;
            }
            ("this", "morning" | "afternoon" | "evening") => a.days = Some((today, today)),
            ("in" | "on", "the") if matches!(w.get(i + 2), Some(&("car" | "drive"))) => {
                a.car = true;
                used = 3;
            }
            ("while" | "when", "driving") => {
                a.car = true;
                used = 2;
            }
            ("in", _) if year(w.get(i + 1)).is_some() => {
                let y = year(w.get(i + 1)).unwrap_or(today.year());
                a.days = NaiveDate::from_ymd_opt(y, 1, 1).zip(NaiveDate::from_ymd_opt(y, 12, 31));
                used = 2;
            }
            ("morning" | "mornings", _) => a.hours = Some(Hours::Morning),
            ("afternoon" | "afternoons", _) => a.hours = Some(Hours::Afternoon),
            ("evening" | "evenings", _) => a.hours = Some(Hours::Evening),
            ("night" | "nights", _) => a.hours = Some(Hours::Night),
            ("slow" | "calm" | "sad" | "quiet" | "soft" | "chill" | "mellow", _) => {
                a.lively = Some(false)
            }
            ("fast" | "party" | "loud" | "upbeat" | "lively" | "dance", _) => a.lively = Some(true),
            (d, _) if weekday(d.strip_suffix('s').unwrap_or(d)).is_some() => {
                a.weekday = weekday(d.strip_suffix('s').unwrap_or(d));
            }
            (m, _) if month(m).is_some() => {
                let m_no = month(m).unwrap_or(1);
                let named = year(w.get(i + 1));
                // "may" and "march" are also just words: they need a hint.
                let hinted = i > 0 && matches!(w[i - 1], "in" | "last" | "since" | "during");
                if named.is_none() && !hinted && matches!(m, "may" | "march") {
                    rest.push(this);
                } else {
                    // Without a year: the latest that has begun, and with
                    // "last" not the one going on now.
                    let y = named.unwrap_or_else(|| {
                        let now_on = m_no == today.month() && i > 0 && w[i - 1] == "last";
                        today.year() - i32::from(m_no > today.month() || now_on)
                    });
                    a.days = month_days(y, m_no);
                    used = if named.is_some() { 2 } else { 1 };
                }
            }
            _ => rest.push(this),
        }
        i += used;
    }
    a.line = rest.join(" ");
    let words: Vec<&str> = rest
        .iter()
        .copied()
        .filter(|x| !SMALL_WORDS.contains(x))
        .collect();
    a.words = words.join(" ");
    // Only small words and nothing else ("the one"): then they are the title.
    if a.words.is_empty() && !a.has_time() && a.lively.is_none() {
        a.words = a.line.clone();
    }
    a
}

/// The first stored lyric line that has all the words.
fn lyric_line(v: &serde_json::Value, asked: &Asked) -> Option<String> {
    let synced = v
        .get("synced")
        .and_then(|a| a.as_array())
        .into_iter()
        .flatten()
        .filter_map(|l| l.get("text").and_then(|t| t.as_str()));
    let plain = v
        .get("plain")
        .and_then(|p| p.as_str())
        .unwrap_or("")
        .lines();
    let words: Vec<&str> = asked.words.split(' ').collect();
    synced
        .chain(plain)
        .find(|l| {
            let n = norm(l);
            let whole = asked.line.chars().count() >= 4 && n.contains(&asked.line);
            whole
                || (words.len() >= 2 && {
                    let have: Vec<&str> = n.split(' ').collect();
                    words.iter().all(|w| have.contains(w))
                })
        })
        .map(|l| {
            let l = l.trim();
            match l.char_indices().nth(80) {
                Some((i, _)) => format!("{}…", l[..i].trim_end()),
                None => l.to_string(),
            }
        })
}

/// "Played Friday 18 Dec at 21:40 in the car".
fn played_line(p: &Play, more: usize, this_year: i32) -> String {
    let d = p.local;
    let month = MONTHS
        .get(d.month0() as usize)
        .and_then(|m| m.get(..3))
        .unwrap_or("");
    let year = if d.year() == this_year {
        String::new()
    } else {
        format!(" {}", d.year())
    };
    let car = if p.car { " in the car" } else { "" };
    let more = if more > 0 {
        format!(", and {} more then", times(more))
    } else {
        String::new()
    };
    format!(
        "Played {} {} {month}{year} at {:02}:{:02}{car}{more}",
        day_name(d.weekday()),
        d.day(),
        d.hour(),
        d.minute()
    )
}

struct Found {
    song: Song,
    /// How well the words fit, and where.
    words: Option<(f64, String)>,
    /// Plays at the time asked for, the latest of them.
    then: Option<(usize, Play)>,
    mood: bool,
}

pub(crate) async fn find(core: &Core, text: &str, limit: u32) -> Result<Vec<MemoryHit>> {
    let today = chrono::Local::now().date_naive();
    let asked = read(text, today);
    if asked.words.is_empty() && !asked.has_time() && asked.lively.is_none() {
        bail!("Say when you played it, how it sounds, or a few words from it.");
    }
    let limit = if limit == 0 {
        10
    } else {
        limit.min(100) as usize
    };
    let pool = pool(core).await?;
    let taste = Taste::read(core).await?;
    let mut found: Vec<Found> = Vec::new();
    let mut lyrics_read = 0;
    for s in pool.songs.iter().filter(|s| !taste.is_hidden(&s.track)) {
        let mut words = None;
        if !asked.words.is_empty() {
            words = match_track(&s.track, &asked.words).map(|(field, fit)| {
                let what = match field {
                    SearchMatchField::Artist => format!("By {}", s.track.artist_display),
                    SearchMatchField::Album => format!(
                        "On the album {}",
                        s.track.album_title.as_deref().unwrap_or("you named")
                    ),
                    _ => "The title fits".to_string(),
                };
                (f64::from(fit), what)
            });
            if words.is_none() && lyrics_read < LYRICS_MAX && asked.line.chars().count() >= 4 {
                lyrics_read += 1;
                if let Ok(Some(v)) = core
                    .services
                    .plugin_store
                    .cache_get(serene_lyrics::CACHE_PLUGIN_ID, s.track.id.as_str())
                    .await
                {
                    words = lyric_line(&v, &asked).map(|l| (0.9, format!("The lyrics say “{l}”")));
                }
            }
        }
        let mut then = None;
        if asked.has_time() {
            let n = s.count(|p| asked.holds(p));
            then = s
                .plays
                .iter()
                .rev()
                .find(|p| asked.holds(p))
                .map(|p| (n, *p));
        }
        let mood = asked.lively.is_some_and(|up| {
            taste
                .energy(&s.track)
                .is_some_and(|e| if up { e >= 0.55 } else { e <= 0.45 })
        });
        if words.is_some() || then.is_some() || mood {
            found.push(Found {
                song: s.clone(),
                words,
                then,
                mood,
            });
        }
    }
    // Songs in the library that were never played, liked or put in a list.
    if !asked.words.is_empty() && !asked.has_time() {
        let known: std::collections::HashSet<st::SereneId> =
            found.iter().map(|f| f.song.track.id.clone()).collect();
        let more = core.services.library.search(&asked.words, 20).await;
        for t in more.map(|r| r.tracks).unwrap_or_default() {
            if !known.contains(&t.id) && !taste.is_hidden(&t) {
                found.push(Found {
                    song: Song {
                        track: t,
                        liked: false,
                        in_playlist: false,
                        plays: Vec::new(),
                        skips: 0,
                        completed: 0,
                    },
                    words: Some((0.5, "The words fit".into())),
                    then: None,
                    mood: false,
                });
            }
        }
    }

    // Everything asked for, else let go of the least certain part: first how
    // it felt, then words nobody can find, then the time.
    let (w, t, m) = (
        !asked.words.is_empty(),
        asked.has_time(),
        asked.lively.is_some(),
    );
    let tries = [
        (w, t, m),
        (w, t, false),
        (false, t, m),
        (false, t, false),
        (w, false, false),
    ];
    let fits = |f: &Found, (w, t, m): (bool, bool, bool)| {
        (w || t || m) && (!w || f.words.is_some()) && (!t || f.then.is_some()) && (!m || f.mood)
    };
    let Some(rule) = tries
        .into_iter()
        .find(|r| found.iter().any(|f| fits(f, *r)))
    else {
        return Ok(Vec::new());
    };
    let mut hits: Vec<(f64, Found)> = found
        .into_iter()
        .filter(|f| fits(f, rule))
        .map(|f| {
            let mut score = f.words.as_ref().map_or(0.0, |(s, _)| s * 5.0);
            score += f
                .then
                .as_ref()
                .map_or(0.0, |(n, _)| 1.0 + (*n as f64).ln_1p());
            score += if f.mood { 1.0 } else { 0.0 };
            score += (f.song.plays.len() as f64).ln_1p() * 0.2;
            (score, f)
        })
        .collect();
    hits.sort_by(|a, b| {
        b.0.total_cmp(&a.0).then_with(|| {
            let at = |f: &Found| f.then.as_ref().map_or(0, |(_, p)| p.at);
            at(&b.1).cmp(&at(&a.1))
        })
    });
    hits.truncate(limit);
    Ok(hits
        .into_iter()
        .map(|(_, f)| {
            let mut why: Vec<String> = Vec::new();
            if let Some((_, what)) = f.words {
                why.push(what);
            }
            if let Some((n, p)) = &f.then {
                why.push(played_line(p, n - 1, today.year()));
            } else if let Some(p) = f.song.last() {
                why.push(format!(
                    "Last {}",
                    lower_first(&played_line(p, 0, today.year()))
                ));
            }
            if f.mood {
                if let Some(e) = taste.energy(&f.song.track) {
                    let r = super::sets::energy_reason(&taste, &f.song, e);
                    why.push(lower_first(&r));
                }
            }
            MemoryHit {
                track: f.song.track.into(),
                why: why.join(", "),
            }
        })
        .collect())
}

fn lower_first(s: &str) -> String {
    let mut c = s.chars();
    c.next()
        .map(|f| f.to_lowercase().chain(c).collect())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn day(y: i32, m: u32, d: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(y, m, d).unwrap()
    }

    /// Thursday 24 December 2026.
    fn ask(text: &str) -> Asked {
        read(text, day(2026, 12, 24))
    }

    #[test]
    fn time_words_become_days() {
        let one = |d: NaiveDate| Some((d, d));
        for (text, days) in [
            ("today", one(day(2026, 12, 24))),
            ("yesterday", one(day(2026, 12, 23))),
            ("last night", one(day(2026, 12, 23))),
            ("last friday", one(day(2026, 12, 18))),
            ("last thursday", one(day(2026, 12, 17))),
            ("last week", Some((day(2026, 12, 14), day(2026, 12, 20)))),
            ("last month", Some((day(2026, 11, 1), day(2026, 11, 30)))),
            (
                "in february 2024",
                Some((day(2024, 2, 1), day(2024, 2, 29))),
            ),
            ("in june", Some((day(2026, 6, 1), day(2026, 6, 30)))),
            ("last december", Some((day(2025, 12, 1), day(2025, 12, 31)))),
            ("in 2023", Some((day(2023, 1, 1), day(2023, 12, 31)))),
            ("last year", Some((day(2025, 1, 1), day(2025, 12, 31)))),
        ] {
            assert_eq!(ask(text).days, days, "{text}");
            assert_eq!(ask(text).words, "", "{text}");
        }
    }

    #[test]
    fn a_whole_sentence_is_taken_apart() {
        let a = ask("That slow one in the car last Friday night");
        assert_eq!(a.days, Some((day(2026, 12, 18), day(2026, 12, 18))));
        assert_eq!(a.hours, Some(Hours::Night));
        assert!(a.car);
        assert_eq!(a.lively, Some(false));
        assert_eq!(a.words, "");
        let b = ask("the loud song by nova lights yesterday evening");
        assert_eq!(b.words, "nova lights");
        assert_eq!(b.lively, Some(true));
        assert_eq!(b.hours, Some(Hours::Evening));
        // Months that are also words, and titles made of small words.
        assert_eq!(ask("maybe may").words, "maybe may");
        assert_eq!(ask("the one").words, "the one");
        assert!(ask("in may").days.is_some());
    }

    #[test]
    fn friday_night_runs_into_saturday() {
        let a = ask("last friday night");
        let play = |d: NaiveDate, h| Play {
            at: 0,
            local: d.and_hms_opt(h, 30, 0).unwrap(),
            car: false,
        };
        assert!(a.holds(&play(day(2026, 12, 18), 23)));
        assert!(a.holds(&play(day(2026, 12, 19), 1)));
        assert!(!a.holds(&play(day(2026, 12, 18), 1)));
        assert!(!a.holds(&play(day(2026, 12, 18), 12)));
        assert!(!a.holds(&play(day(2026, 12, 19), 23)));
    }
}
