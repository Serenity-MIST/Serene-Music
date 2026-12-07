//! GoTrue (Supabase Auth) over REST, and the stored session.

use crate::*;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

/// Refresh when the access token has less than this left.
const REFRESH_MARGIN_MS: i64 = 60_000;

/// Where GoTrue sends the person after they tap the link in an email
/// (`serene://auth`, URL-encoded). Must be on the Supabase redirect allow-list.
const MAIL_REDIRECT_QUERY: &str = "redirect_to=serene%3A%2F%2Fauth";

/// What `sync.session` holds. Never leaves the core.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct StoredSession {
    pub access_token: String,
    pub refresh_token: String,
    /// Unix ms.
    pub expires_at: i64,
    pub user_id: String,
    pub email: Option<String>,
    pub is_anonymous: bool,
}

impl StoredSession {
    pub fn public(&self) -> AuthSession {
        AuthSession {
            user_id: self.user_id.clone(),
            email: self.email.clone(),
            is_anonymous: self.is_anonymous,
            expires_at: self.expires_at,
        }
    }

    pub fn needs_refresh(&self) -> bool {
        self.expires_at - now_ms() < REFRESH_MARGIN_MS
    }
}

/// Parse a GoTrue token response.
pub(crate) fn parse_auth_response(v: &Value) -> Result<StoredSession> {
    let access = v.get("access_token").and_then(Value::as_str);
    let refresh = v.get("refresh_token").and_then(Value::as_str);
    let (Some(access), Some(refresh)) = (access, refresh) else {
        return Err(SereneError::Auth(
            "the server gave no session; if sign-ups need an email confirmation, confirm it first"
                .into(),
        ));
    };
    let user = v.get("user").cloned().unwrap_or(Value::Null);
    let user_id = user
        .get("id")
        .and_then(Value::as_str)
        .ok_or_else(|| SereneError::Auth("the server gave no user".into()))?
        .to_string();
    let expires_at = match (
        v.get("expires_at").and_then(Value::as_i64),
        v.get("expires_in").and_then(Value::as_i64),
    ) {
        (Some(at), _) => at * 1000,
        (None, Some(secs)) => now_ms() + secs * 1000,
        _ => now_ms() + 3_600_000,
    };
    let email = user
        .get("email")
        .and_then(Value::as_str)
        .filter(|e| !e.is_empty())
        .map(str::to_string);
    let is_anonymous = user
        .get("is_anonymous")
        .and_then(Value::as_bool)
        .unwrap_or(email.is_none());
    Ok(StoredSession {
        access_token: access.to_string(),
        refresh_token: refresh.to_string(),
        expires_at,
        user_id,
        email,
        is_anonymous,
    })
}

/// Turn a failed HTTP answer into a plain error.
pub(crate) fn status_error(status: reqwest::StatusCode, body: &str) -> SereneError {
    let msg = serde_json::from_str::<Value>(body)
        .ok()
        .and_then(|v| {
            ["msg", "error_description", "message", "error"]
                .iter()
                .find_map(|k| v.get(*k).and_then(Value::as_str).map(str::to_string))
        })
        .unwrap_or_else(|| body.chars().take(200).collect());
    match status.as_u16() {
        400 | 401 | 403 | 422 => SereneError::Auth(if msg.is_empty() {
            format!("the server refused the request ({status})")
        } else {
            msg
        }),
        429 => SereneError::Network("too many requests, try again in a minute".into()),
        _ => SereneError::Network(format!("the server answered {status}: {msg}")),
    }
}

pub(crate) fn net_error(e: reqwest::Error) -> SereneError {
    SereneError::Network(e.without_url().to_string())
}

/// Pull the tokens out of a magic link (`#fragment` or `?query`).
/// Returns (access, refresh, expires_in, expires_at in seconds).
pub(crate) fn parse_link_tokens(link: &str) -> Result<(String, String, Option<i64>, Option<i64>)> {
    let bad = || SereneError::Auth("that sign-in link is not valid or has expired".into());
    let link = link.trim();
    let part = link
        .split_once('#')
        .map(|(_, f)| f)
        .or_else(|| link.split_once('?').map(|(_, q)| q))
        .ok_or_else(bad)?;
    let mut access = None;
    let mut refresh = None;
    let mut expires_in = None;
    let mut expires_at = None;
    let mut error = false;
    for pair in part.split('&') {
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        match k {
            "access_token" => access = Some(v.to_string()),
            "refresh_token" => refresh = Some(v.to_string()),
            "expires_in" => expires_in = v.parse().ok(),
            "expires_at" => expires_at = v.parse().ok(),
            "error" | "error_code" => error = true,
            _ => {}
        }
    }
    match (access, refresh, error) {
        (Some(a), Some(r), false) if !a.is_empty() && !r.is_empty() => {
            Ok((a, r, expires_in, expires_at))
        }
        _ => Err(bad()),
    }
}

fn platform() -> Platform {
    if cfg!(target_os = "android") {
        Platform::Android
    } else if cfg!(windows) {
        Platform::Windows
    } else {
        Platform::Cli
    }
}

impl crate::engine::SupabaseSync {
    pub(crate) async fn read_session(&self) -> Result<Option<StoredSession>> {
        match self.library.device_setting(SETTING_SESSION).await? {
            None | Some(Value::Null) => Ok(None),
            Some(v) => Ok(serde_json::from_value(v).ok()),
        }
    }

    async fn write_session(&self, s: Option<&StoredSession>) -> Result<()> {
        let v = match s {
            Some(s) => serde_json::to_value(s)?,
            None => Value::Null,
        };
        self.library.set_device_setting(SETTING_SESSION, &v).await
    }

    /// POST to an auth endpoint with the publishable key only (or a bearer).
    async fn auth_post(
        &self,
        cfg: &SupabaseConfig,
        path: &str,
        body: Value,
        bearer: Option<&str>,
    ) -> Result<(reqwest::StatusCode, String)> {
        let mut rb = self
            .http
            .post(format!("{}{}", cfg.url, path))
            .header("apikey", &cfg.anon_key)
            .json(&body);
        if let Some(t) = bearer {
            rb = rb.bearer_auth(t);
        }
        let resp = rb.send().await.map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        Ok((status, text))
    }

    async fn login(&self, path: &str, body: Value) -> Result<AuthSession> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let (status, text) = self.auth_post(&cfg, path, body, None).await?;
        if !status.is_success() {
            return Err(status_error(status, &text));
        }
        let v: Value = serde_json::from_str(&text)
            .map_err(|_| SereneError::Network("the server's answer was not JSON".into()))?;
        let session = parse_auth_response(&v)?;
        self.finish_login(&session).await
    }

    /// Send the "reset your password" email (GoTrue `/recover`).
    pub async fn send_password_reset(&self, email: &str) -> Result<()> {
        self.auth_mail(
            "/auth/v1/recover",
            Some(MAIL_REDIRECT_QUERY),
            json!({"email": email}),
        )
        .await
    }

    /// Send a sign-in email holding a magic link and a 6-digit code. Creates
    /// the account if the address is new (GoTrue `/otp`).
    pub async fn send_sign_in_link(&self, email: &str) -> Result<()> {
        self.auth_mail(
            "/auth/v1/otp",
            Some(MAIL_REDIRECT_QUERY),
            json!({"email": email, "create_user": true}),
        )
        .await
    }

    /// Sign in with the 6-digit code from the email (GoTrue `/verify`).
    pub async fn verify_sign_in_code(&self, email: &str, code: &str) -> Result<AuthSession> {
        self.login(
            "/auth/v1/verify",
            json!({"type": "email", "email": email, "token": code.trim()}),
        )
        .await
    }

    /// Finish a magic-link sign-in from the link the app was opened with,
    /// e.g. `serene://auth#access_token=...&refresh_token=...&expires_in=3600`.
    pub async fn complete_sign_in_link(&self, link: &str) -> Result<AuthSession> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let (access, refresh, expires_in, expires_at) = parse_link_tokens(link)?;
        let resp = self
            .http
            .get(format!("{}/auth/v1/user", cfg.url))
            .header("apikey", &cfg.anon_key)
            .bearer_auth(&access)
            .send()
            .await
            .map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        if !status.is_success() {
            return Err(status_error(status, &text));
        }
        let user: Value = serde_json::from_str(&text)
            .map_err(|_| SereneError::Network("the server's answer was not JSON".into()))?;
        let mut body = json!({
            "access_token": access,
            "refresh_token": refresh,
            "user": user,
        });
        if let Some(at) = expires_at {
            body["expires_at"] = json!(at);
        }
        if let Some(n) = expires_in {
            body["expires_in"] = json!(n);
        }
        let session = parse_auth_response(&body)?;
        self.finish_login(&session).await
    }

    /// POST to an auth endpoint that only sends an email; no session comes back.
    async fn auth_mail(&self, path: &str, query: Option<&str>, body: Value) -> Result<()> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let full = match query {
            Some(q) => format!("{path}?{q}"),
            None => path.to_string(),
        };
        let (status, text) = self.auth_post(&cfg, &full, body, None).await?;
        if status.is_success() {
            Ok(())
        } else {
            Err(status_error(status, &text))
        }
    }

    /// Store a fresh session, tell listeners and register this device.
    async fn finish_login(&self, session: &StoredSession) -> Result<AuthSession> {
        self.store_new_session(session).await?;
        let public = session.public();
        self.emit(SyncEvent::SignedIn {
            session: public.clone(),
        });
        // Make this device known to the account (best effort).
        if self
            .library
            .register_device(&self.device_name, platform())
            .await
            .is_ok()
        {
            self.notify_local_change();
        }
        Ok(public)
    }

    /// Save a session; when the account changed, forget the pull cursors.
    async fn store_new_session(&self, s: &StoredSession) -> Result<()> {
        let last = self.library.device_setting(SETTING_LAST_USER).await?;
        let same = last.as_ref().and_then(Value::as_str) == Some(s.user_id.as_str());
        if !same {
            for t in self.sync_store.synced_tables() {
                self.sync_store
                    .set_sync_state(&format!("{PULL_CURSOR_PREFIX}{t}"), &Value::Null)
                    .await?;
            }
            self.library
                .set_device_setting(SETTING_LAST_USER, &json!(s.user_id))
                .await?;
        }
        self.write_session(Some(s)).await?;
        self.refresh_basic_status().await;
        Ok(())
    }

    pub(crate) async fn do_sign_in(&self, email: &str, password: &str) -> Result<AuthSession> {
        self.login(
            "/auth/v1/token?grant_type=password",
            json!({"email": email, "password": password}),
        )
        .await
    }

    pub(crate) async fn do_sign_up(&self, email: &str, password: &str) -> Result<AuthSession> {
        self.login(
            "/auth/v1/signup",
            json!({"email": email, "password": password}),
        )
        .await
    }

    pub(crate) async fn do_sign_in_anonymously(&self) -> Result<AuthSession> {
        self.login("/auth/v1/signup", json!({"data": {}})).await
    }

    pub(crate) async fn do_sign_out(&self) -> Result<()> {
        if let Some(t) = self.task.lock().take() {
            t.abort();
        }
        if let (Some(cfg), Some(s)) = (self.read_config().await?, self.read_session().await?) {
            // Best effort: the local session goes either way.
            let _ = self
                .auth_post(&cfg, "/auth/v1/logout", json!({}), Some(&s.access_token))
                .await;
        }
        let had = self.read_session().await?.is_some();
        self.write_session(None).await?;
        self.refresh_basic_status().await;
        if had {
            self.emit(SyncEvent::SignedOut);
        }
        Ok(())
    }

    /// The session, refreshed when near expiry. None when signed out.
    pub(crate) async fn fresh_session(&self) -> Result<Option<StoredSession>> {
        let _g = self.session_lock.lock().await;
        let Some(s) = self.read_session().await? else {
            return Ok(None);
        };
        if !s.needs_refresh() {
            return Ok(Some(s));
        }
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let (status, text) = self
            .auth_post(
                &cfg,
                "/auth/v1/token?grant_type=refresh_token",
                json!({"refresh_token": s.refresh_token}),
                None,
            )
            .await?;
        if !status.is_success() {
            return Err(status_error(status, &text));
        }
        let v: Value = serde_json::from_str(&text)
            .map_err(|_| SereneError::Network("the server's answer was not JSON".into()))?;
        let fresh = parse_auth_response(&v)?;
        self.write_session(Some(&fresh)).await?;
        Ok(Some(fresh))
    }
}
