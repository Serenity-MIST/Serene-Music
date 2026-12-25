use std::collections::BTreeMap;
use std::time::Duration;

/// Knobs for [`crate::QuickJsRuntime`]. `Default` is the production setting;
/// every field either keeps the sandbox as strict as it is, or only shortens
/// waits, so tests can use them without weakening the rules.
#[derive(Debug, Clone)]
pub struct HostConfig {
    /// Test seam. Maps an allowed host (e.g. `"lrclib.net"`) to a base URL
    /// (e.g. `"http://127.0.0.1:4010"`). The https/domain checks run on the
    /// ORIGINAL url, then the request is sent to the override instead (scheme,
    /// host and port are replaced; path and query are kept). Empty by default.
    pub host_overrides: BTreeMap<String, String>,
    /// Longest a 429/503 `Retry-After` wait may be. Default 5 s (the contract).
    /// Tests may lower it; it must not be raised above 5 s.
    pub max_retry_wait: Duration,
    /// QuickJS heap limit per plugin. Default 64 MiB.
    pub memory_limit_bytes: usize,
    /// QuickJS stack limit per plugin. Default 1 MiB.
    pub max_stack_bytes: usize,
    /// Default `User-Agent` for `host.fetch` (plugins may set their own).
    pub user_agent: String,
    /// How many `host.log` lines to keep per plugin. Default 500.
    pub log_capacity: usize,
    /// How long a source plugin's `host.fetch` fails fast for a host that just
    /// answered with a server error (5xx) or a bot wall ("LOGIN_REQUIRED",
    /// "not a bot"). Cleared by the next good answer from that host. Default
    /// 3 minutes; `Duration::ZERO` turns it off.
    pub host_failure_cooldown: Duration,
    /// How long a call may wait for its turn behind the plugin's other calls
    /// before it is given up with a `Timeout` error. The wait is not part of
    /// the call's own time limit, which starts when the call does. Default 60 s.
    pub max_queue_wait: Duration,
}

impl Default for HostConfig {
    fn default() -> Self {
        HostConfig {
            host_overrides: BTreeMap::new(),
            max_retry_wait: Duration::from_secs(5),
            memory_limit_bytes: 64 * 1024 * 1024,
            max_stack_bytes: 1024 * 1024,
            user_agent: "SereneMusic/0.1".to_string(),
            log_capacity: 500,
            host_failure_cooldown: Duration::from_secs(180),
            max_queue_wait: Duration::from_secs(60),
        }
    }
}
