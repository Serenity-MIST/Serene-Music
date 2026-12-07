use std::time::Duration;

/// Tunables and test seams for [`crate::Sources`]. `Default` is the secure
/// production setting.
#[derive(Debug, Clone)]
pub struct SourcesConfig {
    /// Allow `http://` repo links and redirects. **Tests only**; default false.
    pub allow_http: bool,
    /// Time limit for each repo.json or plugin file download. Default 20 s.
    pub fetch_timeout: Duration,
    /// Largest file (repo.json or one plugin file) accepted, in bytes. Default 8 MiB.
    pub max_file_bytes: u64,
    /// Extra time given on top of a plugin's own `timeoutMs` before the
    /// manager abandons a call itself (the runtime enforces the real limit).
    /// Default 5 s.
    pub call_grace: Duration,
}

impl Default for SourcesConfig {
    fn default() -> Self {
        SourcesConfig {
            allow_http: false,
            fetch_timeout: Duration::from_secs(20),
            max_file_bytes: 8 * 1024 * 1024,
            call_grace: Duration::from_secs(5),
        }
    }
}
