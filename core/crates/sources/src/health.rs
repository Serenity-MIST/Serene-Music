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
