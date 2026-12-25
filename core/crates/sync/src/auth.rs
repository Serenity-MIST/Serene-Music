//! GoTrue (Supabase Auth) over REST, and the stored session.

use crate::*;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

/// Refresh when the access token has less than this left.
const REFRESH_MARGIN_MS: i64 = 60_000;

/// Where GoTrue sends the person after they tap the link in an email
/// (`serene://auth`, URL-encoded). Must be on the Supabase redirect allow-list.
const MAIL_REDIRECT_QUERY: &str = "redirect_to=serene%3A%2F%2Fauth";

/// What `private/session.json` holds. Never leaves the core.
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
        // By this phone's own clock, which may be hours off.
        (_, Some(secs)) => now_ms() + secs * 1000,
        (Some(at), None) => at * 1000,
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
    // The innermost cause says what really happened ("no address found",
    // "network is unreachable"); the outer text alone is the same for all.
    let e = e.without_url();
    let mut cause: Option<&dyn std::error::Error> = std::error::Error::source(&e);
    while let Some(deeper) = cause.and_then(|c| c.source()) {
        cause = Some(deeper);
    }
    SereneError::Network(match cause {
        Some(c) => format!("{e} ({c})"),
        None => e.to_string(),
    })
}

/// Does this answer to a renewal say that the sign-in itself is over?
fn refresh_is_dead(status: u16, body: &str) -> bool {
    let b = body.to_lowercase();
    matches!(status, 400 | 401 | 403)
        && [
            "refresh_token_not_found",
            "refresh_token_already_used",
            "session_not_found",
            "session_expired",
            "user_not_found",
            "user_banned",
            "invalid refresh token",
            "refresh token not found",
        ]
        .iter()
        .any(|m| b.contains(m))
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

/// How a sign-up ended (see [`crate::SupabaseSync::create_account`]).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SignUpResult {
    /// The server gave a session straight away (email confirmation is off).
    SignedIn(AuthSession),
    /// The account exists but the person must tap the link in the email first.
    ConfirmEmailSent,
    /// Refused; the text is one friendly sentence for the screen.
    Failed(String),
}

const MSG_EXISTS: &str = "That email already has an account. Sign in instead.";
const MSG_EMAIL: &str = "That email address doesn't look right.";
const MSG_RATE: &str = "Too many tries. Wait a minute and try again.";
const MSG_UNCONFIRMED: &str = "Confirm your email first. Check your inbox.";
const MSG_OFF: &str = "New accounts are turned off for this server.";
const MSG_SIGN_IN_AGAIN: &str = "Your sign-in has ended. Sign in again to keep syncing.";
const MSG_CREDS: &str = "Wrong email or password.";

/// "Use a longer password: at least N characters." (N from the server's
/// message when it names one; 6 otherwise).
fn weak_password_text(msg: &str) -> String {
    let n = msg
        .to_lowercase()
        .split_once("at least ")
        .and_then(|(_, rest)| {
            let digits: String = rest.chars().take_while(char::is_ascii_digit).collect();
            digits.parse::<u32>().ok()
        })
        .unwrap_or(6);
    format!("Use a longer password: at least {n} characters.")
}

/// One friendly sentence for a failed GoTrue answer, from its `error_code`,
/// `msg` / `error_description` and the HTTP status.
pub(crate) fn friendly_auth_text(status: u16, body: &str) -> String {
    let v: Value = serde_json::from_str(body).unwrap_or(Value::Null);
    let text = |k: &str| {
        v.get(k)
            .and_then(Value::as_str)
            .map(str::to_string)
            .unwrap_or_default()
    };
    let code = {
        let c = text("error_code");
        if c.is_empty() { text("code") } else { c }.to_lowercase()
    };
    let msg = ["msg", "error_description", "message", "error"]
        .iter()
        .map(|k| text(k))
        .find(|s| !s.is_empty())
        .unwrap_or_default();
    let lower = msg.to_lowercase();
    if code == "user_already_exists"
        || lower.contains("already registered")
        || lower.contains("already been registered")
    {
        MSG_EXISTS.into()
    } else if code == "weak_password" || lower.contains("password should be at least") {
        weak_password_text(&msg)
    } else if matches!(code.as_str(), "validation_failed" | "email_address_invalid")
        || lower.contains("invalid format")
        || lower.contains("unable to validate email")
    {
        MSG_EMAIL.into()
    } else if status == 429
        || code == "over_email_send_rate_limit"
        || code == "over_request_rate_limit"
        || lower.contains("rate limit")
    {
        MSG_RATE.into()
    } else if code == "email_not_confirmed" || lower.contains("email not confirmed") {
        MSG_UNCONFIRMED.into()
    } else if code == "signup_disabled" || lower.contains("signups not allowed") {
        MSG_OFF.into()
    } else if code == "invalid_credentials" || lower.contains("invalid login credentials") {
        MSG_CREDS.into()
    } else if status >= 500 {
        "The server had a problem. Try again soon.".into()
    } else {
        "Couldn't create the account. Try again.".into()
    }
}

/// Write the session file atomically (`.tmp`, then rename).
fn write_session_file(path: &std::path::Path, s: &StoredSession) -> Result<()> {
    let io = |e: std::io::Error| SereneError::Storage(e.to_string());
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(io)?;
    }
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec(s)?).map_err(io)?;
    std::fs::rename(&tmp, path).map_err(|e| {
        let _ = std::fs::remove_file(&tmp);
        io(e)
    })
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
    /// `<data_dir>/private/session.json`, or None when no data folder is set.
    fn session_path(&self) -> Option<std::path::PathBuf> {
        self.data_dir
            .lock()
            .as_ref()
            .map(|d| d.join(crate::SESSION_FILE_REL))
    }

    /// The stored session. It lives only in `session.json` (Android keeps
    /// that folder out of backups). An older install may still have it in the
    /// library DB: it moves to the file once and is removed from the DB.
    pub(crate) async fn read_session(&self) -> Result<Option<StoredSession>> {
        let Some(path) = self.session_path() else {
            // No data folder (tests only): keep it in memory, never in the DB.
            return Ok(self.mem_session.lock().clone());
        };
        match std::fs::read(&path) {
            Ok(bytes) => return Ok(serde_json::from_slice(&bytes).ok()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
            Err(e) => return Err(SereneError::Storage(e.to_string())),
        }
        // Upgrade: move the old DB value into the file.
        match self.library.device_setting(SETTING_SESSION).await? {
            None | Some(Value::Null) => Ok(None),
            Some(v) => {
                let session: Option<StoredSession> = serde_json::from_value(v).ok();
                if let Some(s) = &session {
                    write_session_file(&path, s)?;
                }
                self.clear_db_session().await?;
                Ok(session)
            }
        }
    }

    /// The DB must never hold the session (it is backed up).
    async fn clear_db_session(&self) -> Result<()> {
        if matches!(
            self.library.device_setting(SETTING_SESSION).await?,
            None | Some(Value::Null)
        ) {
            return Ok(());
        }
        self.library
            .set_device_setting(SETTING_SESSION, &Value::Null)
            .await
    }

    pub(crate) async fn write_session(&self, s: Option<&StoredSession>) -> Result<()> {
        let Some(path) = self.session_path() else {
            *self.mem_session.lock() = s.cloned();
            return Ok(());
        };
        match s {
            Some(s) => write_session_file(&path, s)?,
            None => match std::fs::remove_file(&path) {
                Ok(()) => {}
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => return Err(SereneError::Storage(e.to_string())),
            },
        }
        self.clear_db_session().await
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
        let user = v.get("user").cloned().unwrap_or(Value::Null);
        self.finish_login(&session, &user).await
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
        self.finish_login(&session, &user).await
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
    async fn finish_login(&self, session: &StoredSession, user: &Value) -> Result<AuthSession> {
        self.store_new_session(session).await?;
        self.adopt_remote_name(user).await;
        // How long the pass lasts, never who signed in.
        tracing::info!(
            lasts_s = (session.expires_at - now_ms()) / 1000,
            "signed in on this device"
        );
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
                self.forget_part(&t).await?;
            }
            // What was changed while another account was signed in never went
            // to this one: it gets everything again.
            self.send_everything_again(&s.user_id).await?;
            if last.is_some_and(|l| !l.is_null()) {
                self.forget_profile().await;
            }
            self.library
                .set_device_setting(SETTING_LAST_USER, &json!(s.user_id))
                .await?;
        }
        self.write_session(Some(s)).await?;
        self.refresh_basic_status().await;
        Ok(())
    }

    /// The name and picture belong to the account that was signed in before.
    async fn forget_profile(&self) {
        for key in [
            PROFILE_NAME_KEY,
            PROFILE_NAME_DIRTY_KEY,
            PROFILE_AVATAR_KEY,
            PROFILE_AVATAR_DIRTY_KEY,
            AVATAR_ETAG_KEY,
        ] {
            let _ = self.library.set_device_setting(key, &Value::Null).await;
        }
        let dir = self.data_dir.lock().clone();
        if let Some(dir) = dir {
            remove_local_avatars(&dir);
        }
    }

    pub(crate) async fn do_sign_in(&self, email: &str, password: &str) -> Result<AuthSession> {
        self.login(
            "/auth/v1/token?grant_type=password",
            json!({"email": email, "password": password}),
        )
        .await
    }

    /// Create an account with email and password. Never throws for a refusal:
    /// the result says what happened (only "sync is not set up" is an error).
    /// With email confirmation on, the server answers 200 with a user but no
    /// session: that is `ConfirmEmailSent`.
    pub async fn create_account(&self, email: &str, password: &str) -> Result<SignUpResult> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let path = format!("/auth/v1/signup?{MAIL_REDIRECT_QUERY}");
        let body = json!({"email": email, "password": password});
        let (status, text) = match self.auth_post(&cfg, &path, body, None).await {
            Ok(x) => x,
            Err(_) => {
                return Ok(SignUpResult::Failed(
                    "Can't reach the internet right now.".into(),
                ));
            }
        };
        if !status.is_success() {
            return Ok(SignUpResult::Failed(friendly_auth_text(
                status.as_u16(),
                &text,
            )));
        }
        let Ok(v) = serde_json::from_str::<Value>(&text) else {
            return Ok(SignUpResult::Failed(
                "The server gave an answer Serene didn't understand.".into(),
            ));
        };
        if v.get("access_token").is_some() {
            return match parse_auth_response(&v) {
                Ok(session) => {
                    let user = v.get("user").cloned().unwrap_or(Value::Null);
                    let signed_in = self.finish_login(&session, &user).await?;
                    Ok(SignUpResult::SignedIn(signed_in))
                }
                Err(_) => Ok(SignUpResult::Failed(
                    "The server gave an answer Serene didn't understand.".into(),
                )),
            };
        }
        // No session: the user is at the top level (or under "user").
        let user = v.get("user").filter(|u| u.is_object()).unwrap_or(&v);
        if user.get("id").and_then(Value::as_str).is_none() {
            return Ok(SignUpResult::Failed(
                "The server gave an answer Serene didn't understand.".into(),
            ));
        }
        // GoTrue's fake success for an address that already has an account.
        if user
            .get("identities")
            .and_then(Value::as_array)
            .is_some_and(Vec::is_empty)
        {
            return Ok(SignUpResult::Failed(MSG_EXISTS.into()));
        }
        Ok(SignUpResult::ConfirmEmailSent)
    }

    /// Send the sign-up confirmation email again (GoTrue `/resend`).
    pub async fn resend_confirmation(&self, email: &str) -> Result<()> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let path = format!("/auth/v1/resend?{MAIL_REDIRECT_QUERY}");
        let (status, text) = self
            .auth_post(&cfg, &path, json!({"type": "signup", "email": email}), None)
            .await?;
        if status.is_success() {
            Ok(())
        } else {
            Err(SereneError::Auth(friendly_auth_text(
                status.as_u16(),
                &text,
            )))
        }
    }

    pub(crate) async fn do_sign_up(&self, email: &str, password: &str) -> Result<AuthSession> {
        match self.create_account(email, password).await? {
            SignUpResult::SignedIn(s) => Ok(s),
            SignUpResult::ConfirmEmailSent => Err(SereneError::Auth(
                "Check your email to confirm your account, then sign in.".into(),
            )),
            SignUpResult::Failed(m) => Err(SereneError::Auth(m)),
        }
    }

    pub(crate) async fn do_sign_in_anonymously(&self) -> Result<AuthSession> {
        self.login("/auth/v1/signup", json!({"data": {}})).await
    }

    /// Sign out here and on every other device of the account. Fails, with
    /// nothing changed, when the server can't be told.
    pub async fn sign_out_everywhere(&self) -> Result<()> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        if let Some(s) = self.fresh_session().await? {
            let (status, text) = self
                .auth_post(
                    &cfg,
                    "/auth/v1/logout?scope=global",
                    json!({}),
                    Some(&s.access_token),
                )
                .await?;
            if !status.is_success() {
                return Err(status_error(status, &text));
            }
            tracing::info!("signed out on every device");
        }
        self.do_sign_out().await
    }

    pub(crate) async fn do_sign_out(&self) -> Result<()> {
        if let Some(t) = self.task.lock().take() {
            t.abort();
        }
        if let (Some(cfg), Some(s)) = (self.read_config().await?, self.read_session().await?) {
            // Only this device: without a scope Supabase ends the account's
            // sessions on every device. Best effort: the local one goes either way.
            let r = self
                .auth_post(
                    &cfg,
                    "/auth/v1/logout?scope=local",
                    json!({}),
                    Some(&s.access_token),
                )
                .await;
            tracing::info!(told_server = r.is_ok(), "signed out on this device");
        }
        let had = {
            // A renewal under way would write its session after this.
            let _g = self.session_lock.lock().await;
            let had = self.read_session().await?.is_some();
            self.write_session(None).await?;
            had
        };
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
        if self.dead_refresh.lock().as_deref() == Some(s.refresh_token.as_str()) {
            return Err(SereneError::Auth(MSG_SIGN_IN_AGAIN.into()));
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
            let e = status_error(status, &text);
            tracing::warn!(status = status.as_u16(), error = %e, "the sign-in could not be renewed");
            // Turned down for good: asking again changes nothing.
            if refresh_is_dead(status.as_u16(), &text) {
                *self.dead_refresh.lock() = Some(s.refresh_token);
                return Err(SereneError::Auth(MSG_SIGN_IN_AGAIN.into()));
            }
            return Err(e);
        }
        let v: Value = serde_json::from_str(&text)
            .map_err(|_| SereneError::Network("the server's answer was not JSON".into()))?;
        let fresh = parse_auth_response(&v)?;
        self.write_session(Some(&fresh)).await?;
        tracing::info!("the sign-in was renewed");
        Ok(Some(fresh))
    }
}

// ---- profile: display name and picture ----

/// Device setting: the display name (text), or missing/null.
pub const PROFILE_NAME_KEY: &str = "profile.display_name";
/// Device setting: path of the local picture file (text), or missing/null.
pub const PROFILE_AVATAR_KEY: &str = "profile.avatar_path";
/// Device setting: which version of the account's picture this phone has.
const AVATAR_ETAG_KEY: &str = "profile.avatar_etag";
/// Device setting: true while the local name hasn't reached the account.
pub const PROFILE_NAME_DIRTY_KEY: &str = "profile.name_dirty";
/// Device setting: true while the local picture hasn't reached the account.
pub const PROFILE_AVATAR_DIRTY_KEY: &str = "profile.avatar_dirty";

/// What the account holds as its picture.
enum Avatar {
    /// The bytes and their version.
    New(Vec<u8>, Option<String>),
    /// The version this phone has.
    Same,
    Missing,
}

fn metadata_name(user: &Value) -> Option<String> {
    user.get("user_metadata")
        .and_then(|m| m.get("display_name"))
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
}

impl crate::engine::SupabaseSync {
    /// The account's name wins when it has one: keep it on this device.
    /// `user` is the `user` object from a login answer.
    pub(crate) async fn adopt_remote_name(&self, user: &Value) {
        if let Some(name) = metadata_name(user) {
            let _ = self
                .library
                .set_device_setting(PROFILE_NAME_KEY, &json!(name))
                .await;
            let _ = self
                .library
                .set_device_setting(PROFILE_NAME_DIRTY_KEY, &json!(false))
                .await;
        }
    }

    async fn profile_auth(&self) -> Result<(SupabaseConfig, StoredSession)> {
        let cfg = self
            .read_config()
            .await?
            .ok_or(SereneError::SyncNotConfigured)?;
        let s = self
            .fresh_session()
            .await?
            .ok_or_else(|| SereneError::Auth("sign in first".into()))?;
        Ok((cfg, s))
    }

    /// Send the display name to the account (`PUT /auth/v1/user`).
    /// `None` clears it.
    pub async fn push_display_name(&self, name: Option<&str>) -> Result<()> {
        self.put_metadata(json!({"display_name": name})).await
    }

    /// `PUT /auth/v1/user` with `{"data": data}` (merged into user_metadata).
    async fn put_metadata(&self, data: Value) -> Result<()> {
        let (cfg, s) = self.profile_auth().await?;
        let resp = self
            .http
            .put(format!("{}/auth/v1/user", cfg.url))
            .header("apikey", &cfg.anon_key)
            .bearer_auth(&s.access_token)
            .json(&json!({"data": data}))
            .send()
            .await
            .map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        if status.is_success() {
            Ok(())
        } else {
            Err(status_error(status, &text))
        }
    }

    fn avatar_url(
        cfg: &SupabaseConfig,
        s: &StoredSession,
        authenticated: bool,
        ext: &str,
    ) -> String {
        let mid = if authenticated { "authenticated/" } else { "" };
        format!(
            "{}/storage/v1/object/{mid}covers/{}/avatar.{ext}",
            cfg.url, s.user_id
        )
    }

    /// Upload the picture to `covers/<user id>/avatar.<ext>` (replaces the
    /// old one) and record where it is in the account's metadata.
    pub async fn upload_avatar(&self, bytes: Vec<u8>, ext: &str) -> Result<()> {
        let (cfg, s) = self.profile_auth().await?;
        let resp = self
            .http
            .post(Self::avatar_url(&cfg, &s, false, ext))
            .header("apikey", &cfg.anon_key)
            .header("x-upsert", "true")
            .header("content-type", image_mime(ext))
            .bearer_auth(&s.access_token)
            .body(bytes)
            .send()
            .await
            .map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        if status.is_success() {
            let path = format!("covers/{}/avatar.{ext}", s.user_id);
            self.put_metadata(json!({"avatar": path, "avatar_ext": ext}))
                .await
        } else {
            Err(status_error(status, &text))
        }
    }

    /// Delete one picture object (missing is fine). Leaves the metadata alone.
    async fn delete_avatar_object(&self, ext: &str) -> Result<()> {
        let (cfg, s) = self.profile_auth().await?;
        let resp = self
            .http
            .delete(Self::avatar_url(&cfg, &s, false, ext))
            .header("apikey", &cfg.anon_key)
            .bearer_auth(&s.access_token)
            .send()
            .await
            .map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        if status.is_success() || status.as_u16() == 404 {
            Ok(())
        } else {
            Err(status_error(status, &text))
        }
    }

    /// Remove the picture (the object `avatar.<ext>`) from the account and
    /// clear it from the metadata.
    pub async fn delete_remote_avatar(&self, ext: &str) -> Result<()> {
        self.delete_avatar_object(ext).await?;
        self.put_metadata(json!({"avatar": Value::Null, "avatar_ext": Value::Null}))
            .await
    }

    /// The account's picture (`avatar.<ext>`), or None when it has none.
    pub async fn download_avatar(&self, ext: &str) -> Result<Option<Vec<u8>>> {
        Ok(match self.fetch_avatar(ext, None).await? {
            Avatar::New(bytes, _) => Some(bytes),
            Avatar::Same | Avatar::Missing => None,
        })
    }

    /// The account's picture, unless it is still the version `have`.
    async fn fetch_avatar(&self, ext: &str, have: Option<&str>) -> Result<Avatar> {
        let (cfg, s) = self.profile_auth().await?;
        let mut rb = self
            .http
            .get(Self::avatar_url(&cfg, &s, true, ext))
            .header("apikey", &cfg.anon_key)
            .bearer_auth(&s.access_token);
        if let Some(etag) = have {
            rb = rb.header("if-none-match", etag);
        }
        let resp = rb.send().await.map_err(net_error)?;
        let status = resp.status();
        if status.as_u16() == 304 {
            return Ok(Avatar::Same);
        }
        if status.as_u16() == 404 || status.as_u16() == 400 {
            return Ok(Avatar::Missing);
        }
        if !status.is_success() {
            let text = resp.text().await.unwrap_or_default();
            return Err(status_error(status, &text));
        }
        let etag = resp
            .headers()
            .get("etag")
            .and_then(|v| v.to_str().ok())
            .map(str::to_string);
        if etag.is_some() && etag.as_deref() == have {
            return Ok(Avatar::Same);
        }
        let bytes = resp.bytes().await.map_err(net_error)?;
        Ok(if bytes.is_empty() {
            Avatar::Missing
        } else {
            Avatar::New(bytes.to_vec(), etag)
        })
    }

    async fn flag(&self, key: &str) -> bool {
        matches!(
            self.library.device_setting(key).await,
            Ok(Some(Value::Bool(true)))
        )
    }

    /// Bring the name and picture in line with the account. With
    /// `prefer_remote` (just signed in) the account wins whenever it has a
    /// value and the phone's value is pushed only when the account has none.
    /// Otherwise a change made here and not yet sent (a failed upload) is
    /// sent first. Network failures are returned; callers only log them and
    /// the next sync retries. `dir` is the app folder that holds `avatar.<ext>`.
    pub async fn sync_profile(&self, dir: &std::path::Path, prefer_remote: bool) -> Result<bool> {
        let mut changed = false;
        let (cfg, s) = self.profile_auth().await?;
        // Name.
        let resp = self
            .http
            .get(format!("{}/auth/v1/user", cfg.url))
            .header("apikey", &cfg.anon_key)
            .bearer_auth(&s.access_token)
            .send()
            .await
            .map_err(net_error)?;
        let status = resp.status();
        let text = resp.text().await.map_err(net_error)?;
        if !status.is_success() {
            return Err(status_error(status, &text));
        }
        let user: Value = serde_json::from_str(&text).unwrap_or(Value::Null);
        let remote = metadata_name(&user);
        let local = self
            .library
            .device_setting(PROFILE_NAME_KEY)
            .await?
            .and_then(|v| v.as_str().map(str::to_string))
            .filter(|n| !n.is_empty());
        let name_dirty = !prefer_remote && self.flag(PROFILE_NAME_DIRTY_KEY).await;
        match (&remote, &local) {
            (Some(r), _) if !name_dirty => {
                changed |= local.as_deref() != Some(r.as_str());
                self.library
                    .set_device_setting(PROFILE_NAME_KEY, &json!(r))
                    .await?;
                self.library
                    .set_device_setting(PROFILE_NAME_DIRTY_KEY, &json!(false))
                    .await?;
            }
            (r, l) if l.is_some() || name_dirty => {
                if r.as_deref() != l.as_deref() {
                    self.push_display_name(l.as_deref()).await?;
                }
                self.library
                    .set_device_setting(PROFILE_NAME_DIRTY_KEY, &json!(false))
                    .await?;
            }
            _ => {}
        }
        // Picture. The account says which extension it holds (older accounts: jpg).
        let remote_ext = user
            .get("user_metadata")
            .and_then(|m| m.get("avatar_ext"))
            .and_then(Value::as_str)
            .map(str::to_string);
        let account_ext = remote_ext.clone().unwrap_or_else(|| "jpg".into());
        let local = find_local_avatar(dir);
        let avatar_dirty = !prefer_remote && self.flag(PROFILE_AVATAR_DIRTY_KEY).await;
        if avatar_dirty {
            match &local {
                Some((file, file_ext)) => {
                    self.push_local_avatar(file, file_ext, remote_ext.as_deref())
                        .await?
                }
                None => self.delete_remote_avatar(&account_ext).await?,
            }
            return self.avatar_is_in_step(changed).await;
        }
        let have = match &local {
            Some(_) => self.library.device_setting(AVATAR_ETAG_KEY).await?,
            None => None,
        };
        let have = have.as_ref().and_then(Value::as_str);
        let theirs = self.fetch_avatar(&account_ext, have).await?;
        if let Avatar::New(bytes, etag) = theirs {
            let ext = detect_image_ext(&bytes).unwrap_or(match account_ext.as_str() {
                "png" => "png",
                "webp" => "webp",
                _ => "jpg",
            });
            remove_local_avatars(dir);
            let file = dir.join(format!("avatar.{ext}"));
            std::fs::write(&file, &bytes).map_err(|e| SereneError::Storage(e.to_string()))?;
            changed = true;
            self.library
                .set_device_setting(PROFILE_AVATAR_KEY, &json!(file.to_string_lossy()))
                .await?;
            self.library
                .set_device_setting(AVATAR_ETAG_KEY, &json!(etag))
                .await?;
        } else if let (Avatar::Missing, Some((file, file_ext))) = (&theirs, &local) {
            self.push_local_avatar(file, file_ext, remote_ext.as_deref())
                .await?;
        }
        self.avatar_is_in_step(changed).await
    }

    async fn avatar_is_in_step(&self, changed: bool) -> Result<bool> {
        self.library
            .set_device_setting(PROFILE_AVATAR_DIRTY_KEY, &json!(false))
            .await?;
        Ok(changed)
    }

    /// Upload the local picture; when the account held another extension,
    /// remove that old object afterwards.
    async fn push_local_avatar(
        &self,
        file: &std::path::Path,
        file_ext: &str,
        account_ext: Option<&str>,
    ) -> Result<()> {
        let bytes = std::fs::read(file).map_err(|e| SereneError::Storage(e.to_string()))?;
        let ext = detect_image_ext(&bytes).unwrap_or(match file_ext {
            "png" => "png",
            "webp" => "webp",
            _ => "jpg",
        });
        self.upload_avatar(bytes, ext).await?;
        if let Some(old) = account_ext.filter(|o| *o != ext) {
            // Best effort: a leftover object is harmless.
            let _ = self.delete_avatar_object(old).await;
        }
        Ok(())
    }
}

/// The picture format from a file's first bytes: PNG, JPEG or WebP. None
/// for anything else. Returns the file extension to use.
pub fn detect_image_ext(bytes: &[u8]) -> Option<&'static str> {
    if bytes.starts_with(&[0x89, 0x50, 0x4E, 0x47]) {
        Some("png")
    } else if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        Some("jpg")
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        Some("webp")
    } else {
        None
    }
}

/// The `Content-Type` for a picture extension.
pub(crate) fn image_mime(ext: &str) -> &'static str {
    match ext {
        "png" => "image/png",
        "webp" => "image/webp",
        _ => "image/jpeg",
    }
}

const AVATAR_EXTS: [&str; 3] = ["png", "jpg", "webp"];

/// The picture file in `dir` (`avatar.png`, `avatar.jpg` or `avatar.webp`)
/// and its extension.
pub fn find_local_avatar(dir: &std::path::Path) -> Option<(std::path::PathBuf, String)> {
    AVATAR_EXTS.iter().find_map(|e| {
        let f = dir.join(format!("avatar.{e}"));
        f.is_file().then(|| (f, (*e).to_string()))
    })
}

/// Remove every `avatar.*` picture in `dir`.
pub fn remove_local_avatars(dir: &std::path::Path) {
    for e in AVATAR_EXTS {
        let _ = std::fs::remove_file(dir.join(format!("avatar.{e}")));
    }
}
