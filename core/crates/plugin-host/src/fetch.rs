//! `host.fetch`: HTTPS only, manifest domain allow-list re-checked on every
//! redirect hop, rate limit, retries on 429/503, per-request timeouts.

use crate::shared::{CallStats, HostDown, Shared};
use reqwest::header::{HeaderMap, HeaderName, HeaderValue};
use reqwest::{Method, StatusCode};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};
use url::Url;

/// A limiter wait at least this long is worth an info line.
const LIMITER_NOTE: Duration = Duration::from_millis(100);

/// The path of a URL for a log line: no query (that is where tokens live),
/// and cut short.
fn log_path(u: &Url) -> String {
    let p = u.path();
    match p.char_indices().nth(60) {
        Some((i, _)) => format!("{}...", &p[..i]),
        None => p.to_string(),
    }
}

const MAX_REDIRECTS: u32 = 5;
const MAX_RETRIES: u32 = 2;
/// How long a server that is too busy, or hangs, is left alone.
const BUSY_COOLDOWN: Duration = Duration::from_secs(60);
const DEFAULT_TIMEOUT_MS: f64 = 10_000.0;

pub(crate) struct HostErr {
    pub code: &'static str,
    pub message: String,
}

impl HostErr {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        HostErr {
            code,
            message: message.into(),
        }
    }
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct FetchInit {
    method: Option<String>,
    headers: Option<BTreeMap<String, Value>>,
    body: Option<Value>,
    timeout_ms: Option<f64>,
}

/// true if `host` is allowed by the manifest `domains` list: an exact host, or
/// `*.example.com` (any subdomain, never the bare `example.com`).
pub(crate) fn domain_allowed(host: &str, domains: &[String]) -> bool {
    let h = host.to_ascii_lowercase();
    domains.iter().any(|d| {
        let d = d.to_ascii_lowercase();
        if let Some(suffix) = d.strip_prefix('*') {
            // suffix is ".example.com"
            suffix.starts_with('.')
                && suffix.len() > 1
                && h.len() > suffix.len()
                && h.ends_with(suffix)
        } else {
            h == d
        }
    })
}

fn value_to_string(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

/// Run one `host.fetch`; returns the JSON string handed back to the prelude.
pub(crate) async fn run(
    sh: &Shared,
    client: &reqwest::Client,
    url: &str,
    init_json: &str,
) -> String {
    let out = match serde_json::from_str::<FetchInit>(init_json) {
        Ok(init) => {
            let mut in_the_way = sh.in_the_way.subscribe();
            tokio::select! {
                r = fetch(sh, client, url, init) => r,
                _ = in_the_way.wait_for(|v| *v) => {
                    Err(HostErr::new("timeout", "nobody waits for this answer any more"))
                }
            }
        }
        Err(e) => Err(HostErr::new(
            "bad_request",
            format!("invalid fetch options: {e}"),
        )),
    };
    match out {
        Ok(v) => v.to_string(),
        Err(e) => json!({"error": {"code": e.code, "message": e.message}}).to_string(),
    }
}

async fn fetch(
    sh: &Shared,
    client: &reqwest::Client,
    url: &str,
    init: FetchInit,
) -> Result<Value, HostErr> {
    let mut method = match init.method.as_deref() {
        None => Method::GET,
        Some(m) => Method::from_bytes(m.to_ascii_uppercase().as_bytes())
            .map_err(|_| HostErr::new("bad_request", format!("bad method: {m}")))?,
    };
    let mut headers = HeaderMap::new();
    headers.insert(
        reqwest::header::USER_AGENT,
        HeaderValue::from_str(&sh.config.user_agent)
            .unwrap_or_else(|_| HeaderValue::from_static("SereneMusic")),
    );
    headers.insert(reqwest::header::ACCEPT, HeaderValue::from_static("*/*"));
    for (k, v) in init.headers.iter().flatten() {
        let name = HeaderName::from_bytes(k.to_ascii_lowercase().as_bytes())
            .map_err(|_| HostErr::new("bad_request", format!("bad header name: {k}")))?;
        let value = HeaderValue::from_str(&value_to_string(v))
            .map_err(|_| HostErr::new("bad_request", format!("bad value for header {k}")))?;
        headers.insert(name, value);
    }
    let mut body: Option<String> = match init.body {
        None | Some(Value::Null) => None,
        Some(v) => Some(value_to_string(&v)),
    };
    let req_timeout_ms = init
        .timeout_ms
        .filter(|t| t.is_finite())
        .unwrap_or(DEFAULT_TIMEOUT_MS)
        .clamp(1.0, 600_000.0);
    let req_timeout = Duration::from_millis(req_timeout_ms as u64);

    let mut current = url.to_string();
    let mut redirects = 0u32;
    let mut retries = 0u32;
    // With another server to ask, one short wait is enough.
    let max_retries = if has_other_hosts(sh) { 1 } else { MAX_RETRIES };

    loop {
        let parsed = Url::parse(&current)
            .map_err(|_| HostErr::new("bad_request", format!("Not a valid URL: {current}")))?;
        if parsed.scheme() != "https" {
            return Err(HostErr::new(
                "blocked_domain",
                format!("Only https is allowed: {current}"),
            ));
        }
        let host = parsed
            .host_str()
            .ok_or_else(|| HostErr::new("blocked_domain", format!("No host in URL: {current}")))?
            .to_string();
        if !domain_allowed(&host, &sh.manifest.domains) {
            return Err(HostErr::new(
                "blocked_domain",
                format!("{host} is not in this plugin's domains"),
            ));
        }

        if let Some(err) = recent_failure(sh, &host) {
            tracing::info!(
                "start timing: host.fetch fast-fail plugin={} host={host} (failed recently)",
                sh.manifest.id
            );
            return Err(err);
        }

        let limited = sh.limiter.acquire().await;
        if !limited.is_zero() {
            CallStats::add(&sh.stats.limiter_ms, limited);
            if limited >= LIMITER_NOTE {
                tracing::info!(
                    "start timing: rate limiter wait plugin={} host={host} ms={}",
                    sh.manifest.id,
                    limited.as_millis()
                );
            }
        }

        let remaining = sh.deadline.remaining();
        if remaining == Some(Duration::ZERO) {
            return Err(HostErr::new("timeout", "the call ran out of time"));
        }
        let timeout = remaining.map_or(req_timeout, |r| r.min(req_timeout));

        let target = rewrite(sh, &parsed)?;
        let mut rb = client
            .request(method.clone(), target)
            .headers(headers.clone())
            .timeout(timeout);
        if let Some(b) = &body {
            rb = rb.body(b.clone());
        }
        let sent = Instant::now();
        let resp = match rb.send().await {
            Ok(r) => r,
            Err(e) => {
                let spent = sent.elapsed();
                sh.stats.fetches.fetch_add(1, Ordering::Relaxed);
                CallStats::add(&sh.stats.fetch_ms, spent);
                let err = map_err(e, &host, timeout);
                // Cut short by the end of the call, it says little about the host.
                if err.code == "timeout" && timeout >= req_timeout {
                    note_host_timeout(sh, &host);
                }
                tracing::debug!(
                    "start timing: host.fetch plugin={} host={host} path={} err={} ms={} limiter_ms={}",
                    sh.manifest.id,
                    log_path(&parsed),
                    err.code,
                    spent.as_millis(),
                    limited.as_millis()
                );
                return Err(err);
            }
        };
        let status = resp.status();
        let send_ms = sent.elapsed().as_millis();

        if matches!(status.as_u16(), 301 | 302 | 303 | 307 | 308) {
            if let Some(loc) = resp
                .headers()
                .get(reqwest::header::LOCATION)
                .and_then(|v| v.to_str().ok())
            {
                redirects += 1;
                if redirects > MAX_REDIRECTS {
                    return Err(HostErr::new("network", "Too many redirects"));
                }
                // The location is resolved against the ORIGINAL url, so the
                // allow-list check at the top of the loop sees what the
                // plugin would reach, not a test override.
                let next = parsed.join(loc).map_err(|_| {
                    HostErr::new("bad_request", format!("Bad redirect location: {loc}"))
                })?;
                if next.host_str() != parsed.host_str() {
                    headers.remove(reqwest::header::AUTHORIZATION);
                    headers.remove(reqwest::header::COOKIE);
                }
                if status == StatusCode::SEE_OTHER
                    || (matches!(status.as_u16(), 301 | 302) && method == Method::POST)
                {
                    if method != Method::HEAD {
                        method = Method::GET;
                    }
                    body = None;
                }
                current = next.to_string();
                continue;
            }
        }

        if (status == StatusCode::TOO_MANY_REQUESTS || status == StatusCode::SERVICE_UNAVAILABLE)
            && retries < max_retries
        {
            retries += 1;
            let asked = resp
                .headers()
                .get(reqwest::header::RETRY_AFTER)
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.trim().parse::<f64>().ok())
                .filter(|s| s.is_finite() && *s > 0.0)
                .map(Duration::from_secs_f64)
                .unwrap_or_else(|| Duration::from_millis(1500 * retries as u64));
            let wait = asked.min(sh.config.max_retry_wait.min(Duration::from_secs(5)));
            drop(resp);
            sh.stats.fetches.fetch_add(1, Ordering::Relaxed);
            CallStats::add(&sh.stats.fetch_ms, sent.elapsed());
            CallStats::add(&sh.stats.retry_ms, wait);
            tracing::info!(
                "start timing: fetch retry plugin={} host={host} path={} status={} wait_ms={} try={retries}",
                sh.manifest.id,
                log_path(&parsed),
                status.as_u16(),
                wait.as_millis()
            );
            tokio::time::sleep(wait).await;
            continue;
        }

        let mut out_headers: BTreeMap<String, String> = BTreeMap::new();
        for (k, v) in resp.headers() {
            let v = String::from_utf8_lossy(v.as_bytes()).into_owned();
            out_headers
                .entry(k.as_str().to_ascii_lowercase())
                .and_modify(|e| {
                    e.push_str(", ");
                    e.push_str(&v);
                })
                .or_insert(v);
        }
        let text = resp.text().await;
        let spent = sent.elapsed();
        sh.stats.fetches.fetch_add(1, Ordering::Relaxed);
        CallStats::add(&sh.stats.fetch_ms, spent);
        let text = text.map_err(|e| map_err(e, &host, timeout))?;
        if status == StatusCode::TOO_MANY_REQUESTS && has_other_hosts(sh) {
            mark_down(sh, &host, "too many requests", BUSY_COOLDOWN);
        }
        note_host_result(sh, &host, status, &text);
        tracing::debug!(
            "start timing: host.fetch plugin={} host={host} path={} status={} ms={} send_ms={send_ms} limiter_ms={} bytes={}",
            sh.manifest.id,
            log_path(&parsed),
            status.as_u16(),
            spent.as_millis(),
            limited.as_millis(),
            text.len()
        );
        return Ok(json!({
            "status": status.as_u16(),
            "ok": status.is_success(),
            "url": current,
            "headers": out_headers,
            "text": text,
        }));
    }
}

/// Does this answer say the host is down or refusing us (server error, or a
/// bot wall that every request will hit for a while)?
pub(crate) fn is_host_failure(status: u16, body: &str) -> bool {
    // Trouble with this one video says nothing about the host.
    let one_video = ["video unavailable", "private video", "confirm your age"];
    if body.len() <= 4096 {
        let b = body.to_ascii_lowercase();
        if one_video.iter().any(|w| b.contains(w)) {
            return false;
        }
    }
    if status >= 500 {
        return true;
    }
    // Bot walls come back as 4xx, 5xx or even 200 with an error body. Only
    // look at short bodies so a song title never trips it.
    if body.len() > 4096 || (status < 400 && body.len() > 600) {
        return false;
    }
    let b = body.to_ascii_lowercase();
    b.contains("login_required") || b.contains("not a bot") || b.contains("sign in to confirm")
}

/// A source plugin's host that failed hard in the last
/// `host_failure_cooldown`: the error to hand back without a request.
fn recent_failure(sh: &Shared, host: &str) -> Option<HostErr> {
    let cool = sh.config.host_failure_cooldown;
    if cool.is_zero() || !sh.manifest.is_kind(serene_types::PluginKind::Source) {
        return None;
    }
    let mut map = sh.host_failures.lock();
    let HostDown { at, why, cool } = map.get(host)?;
    match cool.checked_sub(at.elapsed()) {
        Some(left) if !left.is_zero() => Some(HostErr::new(
            "network",
            format!(
                "{host} failed recently ({why}), skipping it for {} s",
                left.as_secs().max(1)
            ),
        )),
        _ => {
            map.remove(host);
            None
        }
    }
}

/// Can this source plugin ask another server instead?
fn has_other_hosts(sh: &Shared) -> bool {
    sh.manifest.is_kind(serene_types::PluginKind::Source) && sh.manifest.domains.len() > 1
}

/// Leave `host` alone for `cool` (never longer than the configured time).
fn mark_down(sh: &Shared, host: &str, why: &str, cool: Duration) {
    let cool = cool.min(sh.config.host_failure_cooldown);
    if cool.is_zero() || !sh.manifest.is_kind(serene_types::PluginKind::Source) {
        return;
    }
    tracing::info!(
        "start timing: host.fetch host marked down plugin={} host={host} why={why}",
        sh.manifest.id
    );
    sh.host_failures.lock().insert(
        host.to_string(),
        HostDown {
            at: Instant::now(),
            why: why.to_string(),
            cool,
        },
    );
}

/// A server that hangs twice in a row is skipped for a minute, instead of
/// costing every next call its whole timeout.
fn note_host_timeout(sh: &Shared, host: &str) {
    let n = {
        let mut map = sh.host_timeouts.lock();
        let n = map.entry(host.to_string()).or_default();
        *n += 1;
        *n
    };
    if n >= 2 {
        sh.host_timeouts.lock().remove(host);
        mark_down(sh, host, "no answer twice", BUSY_COOLDOWN);
    }
}

/// Remember a hard failure of `host`, or forget it after a good answer.
fn note_host_result(sh: &Shared, host: &str, status: StatusCode, body: &str) {
    if sh.config.host_failure_cooldown.is_zero()
        || !sh.manifest.is_kind(serene_types::PluginKind::Source)
    {
        return;
    }
    sh.host_timeouts.lock().remove(host);
    let mut map = sh.host_failures.lock();
    if is_host_failure(status.as_u16(), body) {
        let why = if status.as_u16() >= 500 {
            format!("HTTP {}", status.as_u16())
        } else {
            "bot wall".to_string()
        };
        tracing::info!(
            "start timing: host.fetch host marked down plugin={} host={host} why={why}",
            sh.manifest.id
        );
        let cool = sh.config.host_failure_cooldown;
        map.insert(
            host.to_string(),
            HostDown {
                at: Instant::now(),
                why,
                cool,
            },
        );
    } else if status.is_success() {
        map.remove(host);
    }
}

fn map_err(e: reqwest::Error, host: &str, timeout: Duration) -> HostErr {
    if e.is_timeout() {
        HostErr::new(
            "timeout",
            format!("Request timed out after {} ms: {host}", timeout.as_millis()),
        )
    } else {
        // Don't leak the (possibly rewritten) URL; keep the cause short.
        HostErr::new(
            "network",
            format!("Network error talking to {host}: {}", e.without_url()),
        )
    }
}

/// Apply `HostConfig::host_overrides` (test seam) after the allow-list check.
fn rewrite(sh: &Shared, u: &Url) -> Result<Url, HostErr> {
    apply_override(&sh.config.host_overrides, u).ok_or_else(|| {
        let host = u.host_str().unwrap_or_default().to_ascii_lowercase();
        HostErr::new("network", format!("bad host override for {host}"))
    })
}

/// `u` sent to its override base when one is set for its host; `None` when
/// the override is not a valid URL. (Also used by the warm-up.)
pub(crate) fn apply_override(overrides: &BTreeMap<String, String>, u: &Url) -> Option<Url> {
    if overrides.is_empty() {
        return Some(u.clone());
    }
    let host = u.host_str().unwrap_or_default().to_ascii_lowercase();
    match overrides
        .iter()
        .find(|(k, _)| k.to_ascii_lowercase() == host)
    {
        None => Some(u.clone()),
        Some((_, base)) => {
            let mut t = Url::parse(base).ok()?;
            t.set_path(u.path());
            t.set_query(u.query());
            Some(t)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{domain_allowed, is_host_failure};

    #[test]
    fn host_failures_are_server_errors_and_bot_walls() {
        assert!(is_host_failure(500, ""));
        assert!(is_host_failure(502, "<html>"));
        assert!(is_host_failure(403, "{\"error\":\"LOGIN_REQUIRED\"}"));
        assert!(is_host_failure(200, "Sign in to confirm you're not a bot"));
        assert!(!is_host_failure(404, "no such video"));
        assert!(!is_host_failure(200, "ok"));
    }

    fn d(v: &[&str]) -> Vec<String> {
        v.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn exact_and_wildcard() {
        let doms = d(&["api.deezer.com", "*.dzcdn.net"]);
        assert!(domain_allowed("api.deezer.com", &doms));
        assert!(domain_allowed("API.Deezer.com", &doms));
        assert!(!domain_allowed("deezer.com", &doms));
        assert!(!domain_allowed("api.deezer.com.evil.example", &doms));
        assert!(domain_allowed("cdn-e.dzcdn.net", &doms));
        assert!(!domain_allowed("dzcdn.net", &doms));
        assert!(!domain_allowed("evildzcdn.net", &doms));
    }
}
