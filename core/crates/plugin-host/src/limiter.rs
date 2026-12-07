use parking_lot::Mutex;
use serene_types::RateLimit;
use std::collections::VecDeque;
use std::time::{Duration, Instant};

/// Sliding-window limiter: at most `requests` starts per `window`. Callers
/// wait for a slot; they never fail.
pub(crate) struct RateLimiter {
    spec: RateLimit,
    requests: usize,
    window: Option<Duration>,
    stamps: Mutex<VecDeque<Instant>>,
}

impl RateLimiter {
    pub fn new(spec: RateLimit) -> Self {
        let window = (spec.per_seconds.is_finite() && spec.per_seconds > 0.0)
            .then(|| Duration::from_secs_f64(spec.per_seconds));
        RateLimiter {
            spec,
            requests: (spec.requests as usize).max(1),
            window,
            stamps: Mutex::new(VecDeque::new()),
        }
    }

    pub fn spec(&self) -> RateLimit {
        self.spec
    }

    pub async fn acquire(&self) {
        let Some(window) = self.window else { return };
        loop {
            let wait = {
                let now = Instant::now();
                let mut stamps = self.stamps.lock();
                while let Some(first) = stamps.front() {
                    if now.duration_since(*first) >= window {
                        stamps.pop_front();
                    } else {
                        break;
                    }
                }
                if stamps.len() < self.requests {
                    stamps.push_back(now);
                    return;
                }
                let first = *stamps.front().expect("non-empty");
                window.saturating_sub(now.duration_since(first))
            };
            tokio::time::sleep(wait + Duration::from_millis(2)).await;
        }
    }
}
