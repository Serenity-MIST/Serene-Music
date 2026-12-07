use crate::config::HostConfig;
use crate::limiter::RateLimiter;
use crate::logs::LogBuffer;
use parking_lot::Mutex;
use serene_types::traits::PluginStore;
use serene_types::{HostEnv, PluginManifest};
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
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
}
