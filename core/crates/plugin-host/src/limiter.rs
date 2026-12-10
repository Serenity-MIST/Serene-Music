use parking_lot::Mutex;
use serene_types::RateLimit;
use std::collections::VecDeque;
use std::time::{Duration, Instant};

/// Sliding-window limiter: at most `requests` starts per `window`. Callers
/// wait for a slot; they never fail. It starts full: the first `requests`
/// calls take a slot at once.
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

    /// Wait for a slot; returns how long this call waited (zero when a slot
    /// was free, as it is for the first `requests` calls of a fresh limiter).
    pub async fn acquire(&self) -> Duration {
        let began = Instant::now();
        let mut slept = false;
        let Some(window) = self.window else {
            return Duration::ZERO;
        };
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
                    return if slept {
                        began.elapsed()
                    } else {
                        Duration::ZERO
                    };
                }
                let first = *stamps.front().expect("non-empty");
                window.saturating_sub(now.duration_since(first))
            };
            slept = true;
            tokio::time::sleep(wait + Duration::from_millis(2)).await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(requests: u32, per_seconds: f64) -> RateLimit {
        RateLimit {
            requests,
            per_seconds,
        }
    }

    /// The limiter starts full: the first `requests` calls never wait.
    #[tokio::test]
    async fn the_first_calls_do_not_wait() {
        let l = RateLimiter::new(spec(5, 1.0));
        let began = Instant::now();
        for _ in 0..5 {
            assert_eq!(l.acquire().await, Duration::ZERO);
        }
        assert!(began.elapsed() < Duration::from_millis(100));
    }

    /// Only the call after a full burst waits, for about the rest of the window.
    #[tokio::test]
    async fn the_call_after_a_full_burst_waits() {
        let l = RateLimiter::new(spec(2, 0.3));
        l.acquire().await;
        l.acquire().await;
        let waited = l.acquire().await;
        assert!(waited >= Duration::from_millis(200), "{waited:?}");
    }
}
