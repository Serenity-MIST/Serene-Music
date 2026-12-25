use serene_types::{HealthStatus, SourceHealth};

/// Status from a 7-day summary. Under 3 calls: `Unknown`; success rate under
/// 50%: `Down`; under 90% or average over 3000 ms: `Slow`; else `Working`.
pub fn health_status(h: &SourceHealth) -> HealthStatus {
    if h.calls < 3 {
        HealthStatus::Unknown
    } else if h.success_rate < 0.5 {
        HealthStatus::Down
    } else if h.success_rate < 0.9 || h.avg_ms > 3000 {
        HealthStatus::Slow
    } else {
        HealthStatus::Working
    }
}

/// Fallback rank: Working, then Unknown (an untested source deserves a go
/// before one known to be slow), then Slow, then Down.
pub(crate) fn status_rank(s: HealthStatus) -> u8 {
    match s {
        HealthStatus::Working => 0,
        HealthStatus::Unknown => 1,
        HealthStatus::Slow => 2,
        HealthStatus::Down => 3,
    }
}

/// How many of the newest stream attempts decide whether a source can play.
pub(crate) const STREAM_WINDOW: usize = 5;
/// Stream attempts older than this are forgotten (a source gets a fresh look).
pub(crate) const STREAM_MAX_AGE_MS: i64 = 24 * 60 * 60 * 1000;

/// Is this a "the plugin doesn't have this function" error? Those are the
/// core's own mistake, never the source's: they count as neither a call nor a failure.
/// So is a call that never got its turn behind the plugin's other calls.
pub(crate) fn is_unsupported(error: Option<&str>) -> bool {
    error.is_some_and(|e| e.contains("(Unsupported)") || e.ends_with("for its turn"))
}

/// Playing matters most: judge the status again from the newest stream
/// attempts (`true` = a stream came back), newest last. Three or more attempts
/// with none working is `Down` however good searches look; mostly failing is
/// at best `Slow`. Fewer than three attempts change nothing.
pub fn stream_adjusted(status: HealthStatus, recent: &[bool]) -> HealthStatus {
    let n = recent.len().min(STREAM_WINDOW);
    if n < 3 {
        return status;
    }
    let ok = recent[recent.len() - n..].iter().filter(|b| **b).count();
    if ok == 0 {
        HealthStatus::Down
    } else if ok * 2 < n && status_rank(status) < status_rank(HealthStatus::Slow) {
        HealthStatus::Slow
    } else {
        status
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_failing_streams_are_never_working() {
        let f = [false; 4];
        assert_eq!(
            stream_adjusted(HealthStatus::Working, &f),
            HealthStatus::Down
        );
        assert_eq!(
            stream_adjusted(HealthStatus::Unknown, &f),
            HealthStatus::Down
        );
    }

    #[test]
    fn few_or_mostly_good_streams_leave_status_alone() {
        assert_eq!(
            stream_adjusted(HealthStatus::Working, &[false, false]),
            HealthStatus::Working
        );
        assert_eq!(
            stream_adjusted(HealthStatus::Working, &[false, true, true, true]),
            HealthStatus::Working
        );
        assert_eq!(
            stream_adjusted(HealthStatus::Working, &[false, false, false, true]),
            HealthStatus::Slow
        );
    }

    #[test]
    fn only_recent_attempts_count() {
        let v = [
            false, false, false, false, false, true, true, true, true, true,
        ];
        assert_eq!(
            stream_adjusted(HealthStatus::Working, &v),
            HealthStatus::Working
        );
    }

    #[test]
    fn unsupported_is_spotted() {
        assert!(is_unsupported(Some(
            "plugin serene.dlp failed (Unsupported): does not provide getAlbum"
        )));
        assert!(!is_unsupported(Some("plugin x failed (Auth): no key")));
        assert!(!is_unsupported(None));
    }
}
