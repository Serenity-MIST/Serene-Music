//! The one HTTP client every plugin's `host.fetch` uses, and the network
//! warm-up that opens a connection on it before the first real call.
//!
//! One client for the whole process means one connection pool: a connection
//! the warm-up opens to a source's first host is the one the plugin's first
//! `host.fetch` to that host reuses (no DNS lookup, no TCP and TLS set-up on
//! the tap path).

use crate::config::HostConfig;
use serene_types::PluginManifest;
use std::sync::OnceLock;
use std::time::{Duration, Instant};
use url::Url;

/// How long a warm-up request may take before it is given up.
pub const WARM_UP_TIMEOUT: Duration = Duration::from_secs(5);

static CLIENT: OnceLock<reqwest::Client> = OnceLock::new();

/// The shared client (cheap to clone: clones share the pool). Redirects are
/// never followed here: `host.fetch` re-checks the allow-list on every hop.
pub(crate) fn shared_client() -> Result<reqwest::Client, String> {
    if let Some(c) = CLIENT.get() {
        return Ok(c.clone());
    }
    let built = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .pool_max_idle_per_host(2)
        .build()
        .map_err(|e| format!("could not create the HTTP client: {e}"))?;
    Ok(CLIENT.get_or_init(|| built).clone())
}

/// What one warm-up did. Never an error: a failed warm-up is just `ok: false`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WarmUpReport {
    pub plugin_id: String,
    pub host: String,
    /// The host answered (any status counts: the connection is open).
    pub ok: bool,
    pub status: Option<u16>,
    pub ms: u64,
    /// Short cause when not `ok` (no URL).
    pub error: Option<String>,
}

/// The first host of the manifest's `domains` that is a plain host name
/// (a `*.example.com` entry names no single host to connect to).
pub(crate) fn warm_host(manifest: &PluginManifest) -> Option<&str> {
    manifest
        .domains
        .iter()
        .map(|d| d.trim())
        .find(|d| !d.is_empty() && !d.starts_with('*'))
}

/// Warm one plugin's network path: resolve the first host of its manifest
/// `domains` and open a pooled TLS connection to it with a `HEAD /` (5 s
/// limit) on the same client `host.fetch` uses. Does not run the plugin's JS,
/// never fails and never panics; `None` when there is no host to warm.
/// Logs one `start timing:` line.
pub async fn warm_up(manifest: &PluginManifest) -> Option<WarmUpReport> {
    warm_up_with(manifest, &HostConfig::default()).await
}

/// [`warm_up`] with a [`HostConfig`] (tests send the request to a local
/// server through `host_overrides`, as `host.fetch` does).
pub async fn warm_up_with(manifest: &PluginManifest, config: &HostConfig) -> Option<WarmUpReport> {
    let host = warm_host(manifest)?.to_string();
    let started = Instant::now();
    let outcome = send_head(&host, config).await;
    let ms = started.elapsed().as_millis() as u64;
    let (ok, status, error) = match outcome {
        Ok(s) => (true, Some(s), None),
        Err(e) => (false, None, Some(e)),
    };
    tracing::info!(
        "start timing: warm-up plugin={} host={host} ms={ms} ok={ok} status={} err={}",
        manifest.id,
        status.map_or("-".to_string(), |s| s.to_string()),
        error.as_deref().unwrap_or("-"),
    );
    Some(WarmUpReport {
        plugin_id: manifest.id.clone(),
        host,
        ok,
        status,
        ms,
        error,
    })
}

async fn send_head(host: &str, config: &HostConfig) -> Result<u16, String> {
    let client = shared_client()?;
    let url = Url::parse(&format!("https://{host}/")).map_err(|_| "bad host".to_string())?;
    let target = crate::fetch::apply_override(&config.host_overrides, &url)
        .ok_or_else(|| "bad host override".to_string())?;
    let resp = client
        .head(target)
        .header(reqwest::header::USER_AGENT, config.user_agent.as_str())
        .timeout(WARM_UP_TIMEOUT)
        .send()
        .await
        .map_err(|e| {
            if e.is_timeout() {
                "timed out".to_string()
            } else if e.is_connect() {
                "could not connect".to_string()
            } else {
                "request failed".to_string()
            }
        })?;
    Ok(resp.status().as_u16())
}
