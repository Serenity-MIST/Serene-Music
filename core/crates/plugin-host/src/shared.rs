use crate::config::HostConfig;
use crate::limiter::RateLimiter;
use crate::logs::LogBuffer;
use parking_lot::Mutex;
use serene_types::traits::PluginStore;
use serene_types::{HostEnv, PluginManifest};
use std::sync::Arc;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::time::{Duration, Instant};

/// The call deadline, readable from the QuickJS interrupt handler and from
/// `host.fetch`. Stored as nanoseconds since `epoch`; `u64::MAX` = none.
pub(crate) struct Deadline {
    epoch: Instant,
    nanos: AtomicU64,
}

impl Deadline {
    pub fn new() -> Self {
        Deadline {
            epoch: Instant::now(),
            nanos: AtomicU64::new(u64::MAX),
        }
    }

    pub fn set(&self, at: Option<Instant>) {
        let v = match at {
            Some(t) => t
                .saturating_duration_since(self.epoch)
                .as_nanos()
                .min(u64::MAX as u128 - 1) as u64,
            None => u64::MAX,
        };
        self.nanos.store(v, Ordering::SeqCst);
    }

    pub fn expired(&self) -> bool {
        let n = self.nanos.load(Ordering::Relaxed);
        n != u64::MAX && self.epoch.elapsed().as_nanos() >= n as u128
    }

    /// Time left, or `None` when no call is running.
    pub fn remaining(&self) -> Option<Duration> {
        let n = self.nanos.load(Ordering::SeqCst);
        if n == u64::MAX {
            return None;
        }
        Some(Duration::from_nanos(n).saturating_sub(self.epoch.elapsed()))
    }
}

/// Everything one plugin instance's host functions need. Shared between the
/// plugin's worker thread and the `QuickJsRuntime` front end.
pub(crate) struct Shared {
    pub manifest: PluginManifest,
    pub config: Arc<HostConfig>,
    pub env: HostEnv,
    pub store: Arc<dyn PluginStore>,
    /// Handle of the runtime that called `load`; runs `PluginStore` futures.
    pub handle: tokio::runtime::Handle,
    pub limiter: Arc<RateLimiter>,
    pub logs: Arc<LogBuffer>,
    /// Current `host.settings` as JSON.
    pub settings_json: Mutex<Arc<String>>,
    pub deadline: Deadline,
    /// True while the call running now is only in the way: its caller left
    /// and a song waits for its stream. Its requests end at once.
    pub in_the_way: tokio::sync::watch::Sender<bool>,
    /// Network time of the call running now (see [`CallStats`]).
    pub stats: CallStats,
    /// Hosts that just failed hard (5xx, bot wall, too busy, hanging). Lets a
    /// source plugin that walks a list of mirror servers skip the dead ones
    /// in milliseconds instead of waiting for each to fail again.
    pub host_failures: Mutex<std::collections::HashMap<String, HostDown>>,
    /// Cache writes on their way to the database: `(key, value and ttl)`,
    /// `None` = delete. The first one is being written.
    pub cache_writes: Mutex<std::collections::VecDeque<CacheWrite>>,
    /// Timeouts in a row, per host.
    pub host_timeouts: Mutex<std::collections::HashMap<String, u32>>,
}

pub(crate) type CacheWrite = (String, Option<(serde_json::Value, u32)>);

/// A host that is not asked again for `cool` after `at`.
pub(crate) struct HostDown {
    pub at: Instant,
    pub why: String,
    pub cool: Duration,
}

/// What one plugin call spent on the network, for the `start timing:` lines.
/// A plugin's calls run one at a time on its worker, so the worker resets it
/// before each call and reads it after.
#[derive(Default)]
pub(crate) struct CallStats {
    /// `host.fetch` requests sent (redirect hops and retries each count).
    pub fetches: AtomicU32,
    /// Time in the HTTP requests themselves (send to the end of the body).
    pub fetch_ms: AtomicU64,
    /// Time waiting for the rate limiter.
    pub limiter_ms: AtomicU64,
    /// Time asleep for 429/503 retries.
    pub retry_ms: AtomicU64,
    /// Time rebuilding the JS engine before the call (after a timeout).
    pub rebuild_ms: AtomicU64,
}

impl CallStats {
    pub fn reset(&self) {
        for a in [
            &self.fetch_ms,
            &self.limiter_ms,
            &self.retry_ms,
            &self.rebuild_ms,
        ] {
            a.store(0, Ordering::Relaxed);
        }
        self.fetches.store(0, Ordering::Relaxed);
    }

    pub fn add(a: &AtomicU64, d: Duration) {
        a.fetch_add(d.as_millis() as u64, Ordering::Relaxed);
    }
}
