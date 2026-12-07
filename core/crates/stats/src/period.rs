//! Turning a [`StatsPeriod`] into a query window and an exact per-event test.

use chrono::{DateTime, Datelike, Duration, NaiveDate, Utc};
use serene_types::{PlayEvent, StatsPeriod, TimeRange, UnixMs};

/// Largest UTC offset magnitude we widen the query window by (14 h).
const WIDEN_MS: i64 = 14 * 3_600_000;
const MIN_MS: i64 = 60_000;

/// The local calendar date of a unix-ms time at `tz_offset_min`.
pub fn local_date(at_ms: UnixMs, tz_offset_min: i32) -> NaiveDate {
    local_ms_date(local_ms(at_ms, tz_offset_min))
}

/// Unix-ms shifted by the offset: "local milliseconds" since 1970.
pub fn local_ms(at_ms: UnixMs, tz_offset_min: i32) -> i64 {
    at_ms.saturating_add(i64::from(tz_offset_min) * MIN_MS)
}

fn local_ms_date(local: i64) -> NaiveDate {
    DateTime::<Utc>::from_timestamp_millis(local)
        .unwrap_or_default()
        .date_naive()
}

fn day_start_ms(d: NaiveDate) -> i64 {
    d.and_hms_opt(0, 0, 0)
        .map(|t| t.and_utc().timestamp_millis())
        .unwrap_or(0)
}

/// UTC `[start, end)` date bounds of a calendar period around `now`.
/// `None` when the period is not a calendar one or the year is out of range.
fn utc_bounds(period: StatsPeriod, now: UnixMs) -> Option<Option<(NaiveDate, NaiveDate)>> {
    let today = local_ms_date(now);
    match period {
        StatsPeriod::Today => Some(Some((today, today + Duration::days(1)))),
        StatsPeriod::ThisWeek => {
            let mon = today - Duration::days(i64::from(today.weekday().num_days_from_monday()));
            Some(Some((mon, mon + Duration::days(7))))
        }
        StatsPeriod::ThisMonth => {
            let a = NaiveDate::from_ymd_opt(today.year(), today.month(), 1)?;
            let b = if today.month() == 12 {
                NaiveDate::from_ymd_opt(today.year() + 1, 1, 1)
            } else {
                NaiveDate::from_ymd_opt(today.year(), today.month() + 1, 1)
            }?;
            Some(Some((a, b)))
        }
        StatsPeriod::ThisYear => year_bounds(today.year()).map(Some),
        StatsPeriod::Year { year } => Some(year_bounds(year)),
        StatsPeriod::AllTime | StatsPeriod::Custom { .. } => None,
    }
}

fn year_bounds(year: i32) -> Option<(NaiveDate, NaiveDate)> {
    Some((
        NaiveDate::from_ymd_opt(year, 1, 1)?,
        NaiveDate::from_ymd_opt(year.checked_add(1)?, 1, 1)?,
    ))
}

/// The range to ask the store for. Calendar periods are the UTC window widened
/// by 14 h each side (so every time zone is covered); the exact test is
/// [`matches`]. `None` means "nothing can match" (year out of range).
pub fn query_range(period: StatsPeriod, now: UnixMs) -> Option<TimeRange> {
    match period {
        StatsPeriod::AllTime => Some(TimeRange::all()),
        StatsPeriod::Custom { from, to } => Some(TimeRange {
            from: Some(from),
            to: Some(to),
        }),
        _ => {
            let (a, b) = utc_bounds(period, now)??;
            Some(TimeRange {
                from: Some(day_start_ms(a) - WIDEN_MS),
                to: Some(day_start_ms(b) + WIDEN_MS),
            })
        }
    }
}

/// Exact test: does this event belong to `period`, by its own local date?
pub fn matches(period: StatsPeriod, e: &PlayEvent, now: UnixMs) -> bool {
    let d = local_date(e.started_at, e.tz_offset_min);
    let today = || local_date(now, e.tz_offset_min);
    match period {
        StatsPeriod::Today => d == today(),
        StatsPeriod::ThisWeek => d.iso_week() == today().iso_week(),
        StatsPeriod::ThisMonth => {
            let t = today();
            d.year() == t.year() && d.month() == t.month()
        }
        StatsPeriod::ThisYear => d.year() == today().year(),
        StatsPeriod::Year { year } => d.year() == year,
        StatsPeriod::AllTime => true,
        StatsPeriod::Custom { from, to } => e.started_at >= from && e.started_at < to,
    }
}
