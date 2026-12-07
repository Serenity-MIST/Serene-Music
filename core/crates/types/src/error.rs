//! The one error type every module returns.

use serde::{Deserialize, Serialize};

/// Result with [`SereneError`].
pub type Result<T, E = SereneError> = std::result::Result<T, E>;

/// Error codes a plugin call can fail with. Same strings as `HostError.code`
/// in `serene-plugin.d.ts`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PluginErrorCode {
    /// `host.fetch` to a host not in the manifest's `domains`.
    BlockedDomain,
    /// The call or a fetch ran past its time limit.
    Timeout,
    /// Network failure (DNS, TLS, connection reset).
    Network,
    /// Still throttled after the host's retries.
    RateLimited,
    NotFound,
    /// Needs sign-in or an API key the user hasn't set.
    Auth,
    /// The plugin doesn't export this function (not in `provides`).
    Unsupported,
    /// The plugin returned something that doesn't match the SDK types.
    BadResponse,
    /// The script threw something without a known code, or failed to load.
    Script,
}

/// Every error in the core. Messages are plain English the app can show.
#[derive(Debug, Clone, PartialEq, thiserror::Error, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum SereneError {
    /// No such song, album, playlist, plugin, ...
    #[error("not found: {0}")]
    NotFound(String),
    /// The caller passed something invalid (bad URL, empty name, ...).
    #[error("invalid input: {0}")]
    InvalidInput(String),
    /// A plugin call failed.
    #[error("plugin {plugin_id} failed ({code:?}): {message}")]
    Plugin {
        plugin_id: String,
        code: PluginErrorCode,
        message: String,
    },
    /// No enabled source could give a stream for this song.
    #[error("no source could play this song: {0}")]
    NoStream(String),
    /// HTTP / network trouble outside plugins (repos, downloads, Supabase).
    #[error("network error: {0}")]
    Network(String),
    /// A downloaded plugin file's SHA-256 or size didn't match repo.json.
    #[error("hash mismatch for {0}")]
    HashMismatch(String),
    /// SQLite or file-system failure.
    #[error("storage error: {0}")]
    Storage(String),
    /// Supabase sign-in needed, session expired, or wrong email/password.
    #[error("not signed in: {0}")]
    Auth(String),
    /// Sync is not configured (no Supabase URL/key yet).
    #[error("sync is not set up")]
    SyncNotConfigured,
    /// Secrets are locked: the passphrase hasn't been entered on this device.
    #[error("secrets are locked")]
    Locked,
    /// Wrong passphrase or tampered ciphertext.
    #[error("could not decrypt: {0}")]
    Decrypt(String),
    /// The action is blocked by the device's rules (e.g. Wi-Fi only on mobile data).
    #[error("blocked by rule: {0}")]
    Blocked(String),
    /// The work was cancelled.
    #[error("cancelled")]
    Cancelled,
    /// Not built yet (fakes and stubs use this).
    #[error("not implemented yet: {0}")]
    Unimplemented(String),
    /// Anything else. Prefer a specific variant.
    #[error("{0}")]
    Other(String),
}

impl SereneError {
    /// Shortcut for a plugin error.
    pub fn plugin(
        plugin_id: impl Into<String>,
        code: PluginErrorCode,
        message: impl Into<String>,
    ) -> Self {
        SereneError::Plugin {
            plugin_id: plugin_id.into(),
            code,
            message: message.into(),
        }
    }
}

impl From<serde_json::Error> for SereneError {
    fn from(e: serde_json::Error) -> Self {
        SereneError::InvalidInput(format!("json: {e}"))
    }
}

impl From<std::io::Error> for SereneError {
    fn from(e: std::io::Error) -> Self {
        SereneError::Storage(e.to_string())
    }
}
