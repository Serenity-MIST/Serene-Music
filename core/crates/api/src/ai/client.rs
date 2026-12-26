//! One question to an AI, and which key answers it.

use super::keys::{self, Usable};
use crate::ai_api::AiProvider;
use anyhow::Result;
use serde_json::{Value, json};
use serene_types::traits::Services;
use std::sync::OnceLock;
use std::time::Duration;

/// Longest answer read, so a broken service can't fill the memory.
const MAX_ANSWER: usize = 1 << 20;

pub(crate) fn usual_model(p: AiProvider) -> Option<&'static str> {
    match p {
        AiProvider::Gemini => Some("gemini-flash-latest"),
        AiProvider::OpenAi => Some("gpt-5-mini"),
        AiProvider::Claude => Some("claude-haiku-5-5"),
        AiProvider::Other => None,
    }
}

/// Asked when the usual model is too busy: a lighter one with more room.
/// Only for the model Serene picked itself, never one the person chose.
fn backup_model(provider: &str, model: &str) -> Option<&'static str> {
    (provider == "gemini" && Some(model) == usual_model(AiProvider::Gemini))
        .then_some("gemini-flash-lite-latest")
}

/// Waits before asking a busy service again.
#[cfg(not(test))]
const BUSY_WAITS: [Duration; 2] = [Duration::from_millis(1500), Duration::from_secs(4)];
#[cfg(test)]
const BUSY_WAITS: [Duration; 2] = [Duration::from_millis(5), Duration::from_millis(5)];

/// Less time than this is not worth another try.
#[cfg(not(test))]
const MIN_TRY: Duration = Duration::from_secs(3);
#[cfg(test)]
const MIN_TRY: Duration = Duration::from_millis(200);

#[cfg(test)]
pub(crate) static TEST_BASE: parking_lot::RwLock<Option<String>> = parking_lot::RwLock::new(None);

fn base(usual: &str) -> String {
    #[cfg(test)]
    if let Some(b) = TEST_BASE
        .read()
        .clone()
        .filter(|_| !usual.contains("127.0.0.1:9"))
    {
        return b;
    }
    usual.to_string()
}

fn http() -> Result<&'static reqwest::Client> {
    static C: OnceLock<reqwest::Client> = OnceLock::new();
    if let Some(c) = C.get() {
        return Ok(c);
    }
    // No redirects: the key must only ever go to the address it was added for.
    let c = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(8))
        .build()?;
    Ok(C.get_or_init(|| c))
}

/// Why a key gave no answer. The text is for the person; it never holds the
/// key or the question.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum Fail {
    /// Used up for now.
    Limit,
    /// The company does not accept the key.
    BadKey,
    /// The model's name is unknown to the company.
    BadModel,
    /// Gemini only: this model can't be told to think less.
    NoQuickMode,
    /// The company says it is overloaded or broken (HTTP 5xx).
    Busy(u16),
    /// The company's side is down.
    Down,
    /// No answer within the time this try had.
    Slow,
    /// No connection from here.
    Offline,
    /// It answered, but with nothing usable.
    Odd,
}

impl Fail {
    pub(crate) fn text(&self, who: &str) -> String {
        match self {
            Fail::Limit => format!("{who} has reached its limit for now. Try again later."),
            Fail::BadKey => format!("{who} doesn't accept this key. Check it and add it again."),
            Fail::BadModel => {
                format!("{who} doesn't know that model. Add the key again with another model.")
            }
            Fail::NoQuickMode => format!("{who} gave an answer Serene couldn't read. Try again."),
            Fail::Busy(_) => format!(
                "{who} is overloaded right now. That's on their side, not your key. Try again in a few minutes."
            ),
            Fail::Down | Fail::Slow => {
                format!("{who} isn't answering right now. Try again in a while.")
            }
            Fail::Offline => "There's no internet right now.".into(),
            Fail::Odd => format!("{who} gave an answer Serene couldn't read. Try again."),
        }
    }
}

fn fail_for(status: u16, body: &str) -> Fail {
    let b = body.to_lowercase();
    match status {
        401 | 403 => Fail::BadKey,
        // Google answers 400 for a wrong key.
        400 if b.contains("api key") || b.contains("api_key") => Fail::BadKey,
        // Out of credit is "used up", whatever the code.
        402 | 429 => Fail::Limit,
        400 if b.contains("credit balance") => Fail::Limit,
        404 => Fail::BadModel,
        400 if b.contains("model") => Fail::BadModel,
        500..=599 => Fail::Busy(status),
        _ => Fail::Odd,
    }
}

/// The model's name goes into Google's address, so only plain characters.
fn safe_model(m: &str) -> bool {
    !m.is_empty()
        && m.chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '.' | '_'))
}

/// Ask one key. `json_only`: the answer should be a JSON object.
async fn ask_one(
    k: &Usable,
    system: &str,
    user: &str,
    json_only: bool,
    timeout: Duration,
    model: &str,
) -> Result<String, Fail> {
    let end = tokio::time::Instant::now() + timeout;
    // Gemini's long thinking made picking songs slow. A model that has no
    // such switch says so, and is asked the plain way.
    if k.rec.provider == "gemini" {
        match send(k, system, user, json_only, timeout, model, true).await {
            Err(Fail::NoQuickMode) => {}
            r => return r,
        }
    }
    let left = end.saturating_duration_since(tokio::time::Instant::now());
    send(k, system, user, json_only, left, model, false).await
}

async fn send(
    k: &Usable,
    system: &str,
    user: &str,
    json_only: bool,
    timeout: Duration,
    model: &str,
    quick: bool,
) -> Result<String, Fail> {
    let secret = k.secret.as_deref().ok_or(Fail::BadKey)?;
    let http = http().map_err(|_| Fail::Odd)?;
    let req = match k.rec.provider.as_str() {
        "gemini" => {
            let model = model.strip_prefix("models/").unwrap_or(model);
            if !safe_model(model) {
                return Err(Fail::BadModel);
            }
            let mut body = json!({
                "systemInstruction": { "parts": [{ "text": system }] },
                "contents": [{ "role": "user", "parts": [{ "text": user }] }],
            });
            if json_only {
                body["generationConfig"]["responseMimeType"] = json!("application/json");
            }
            if quick {
                body["generationConfig"]["thinkingConfig"] = json!({ "thinkingLevel": "low" });
            }
            http.post(format!(
                "{}/v1beta/models/{model}:generateContent",
                base("https://generativelanguage.googleapis.com")
            ))
            .header("x-goog-api-key", secret)
            .json(&body)
        }
        "claude" => http
            .post(format!("{}/v1/messages", base("https://api.anthropic.com")))
            .header("x-api-key", secret)
            .header("anthropic-version", "2023-06-01")
            .json(&json!({
                "model": model,
                "max_tokens": 8000,
                "system": system,
                "messages": [{ "role": "user", "content": user }],
            })),
        other => {
            let root = if other == "openai" {
                base("https://api.openai.com/v1")
            } else {
                base(k.rec.base_url.as_deref().ok_or(Fail::Odd)?)
            };
            http.post(format!("{root}/chat/completions"))
                .bearer_auth(secret)
                .json(&json!({
                    "model": model,
                    "messages": [
                        { "role": "system", "content": system },
                        { "role": "user", "content": user },
                    ],
                }))
        }
    };
    let net = |e: reqwest::Error| {
        if e.is_connect() {
            Fail::Offline
        } else if e.is_timeout() {
            Fail::Slow
        } else {
            Fail::Down
        }
    };
    let mut resp = req.timeout(timeout).send().await.map_err(net)?;
    let status = resp.status().as_u16();
    let mut raw: Vec<u8> = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(net)? {
        if raw.len() + chunk.len() > MAX_ANSWER {
            return Err(Fail::Odd);
        }
        raw.extend_from_slice(&chunk);
    }
    if status != 200 {
        let said = String::from_utf8_lossy(&raw).to_lowercase();
        if quick && status == 400 && said.contains("thinking") {
            return Err(Fail::NoQuickMode);
        }
        return Err(fail_for(status, &String::from_utf8_lossy(&raw)));
    }
    let v: Value = serde_json::from_slice(&raw).map_err(|_| Fail::Odd)?;
    let parts = |list: &Value, only_text: bool| -> String {
        list.as_array()
            .into_iter()
            .flatten()
            .filter(|p| !only_text || p["type"] == "text")
            // Gemini marks its thinking; that is not the answer.
            .filter(|p| p["thought"] != true)
            .filter_map(|p| p["text"].as_str())
            .collect()
    };
    let text = match k.rec.provider.as_str() {
        "gemini" => parts(&v["candidates"][0]["content"]["parts"], false),
        "claude" => parts(&v["content"], true),
        _ => v["choices"][0]["message"]["content"]
            .as_str()
            .unwrap_or_default()
            .to_string(),
    };
    if text.trim().is_empty() {
        return Err(Fail::Odd);
    }
    Ok(text)
}

/// Ask one key, and again when the company is only overloaded: twice more
/// after a short wait, then its lighter model. A try that hangs goes straight
/// to the next model. All within `timeout`. `once`: another free key is ready,
/// so this one gets a single try.
async fn ask_patiently(
    k: &Usable,
    system: &str,
    user: &str,
    json_only: bool,
    timeout: Duration,
    once: bool,
) -> Result<String, Fail> {
    let end = tokio::time::Instant::now() + timeout;
    let usual = k.rec.model.as_str();
    let backup = backup_model(&k.rec.provider, usual);
    let mut tries: Vec<(Duration, &str)> = vec![(Duration::ZERO, usual)];
    if !once {
        tries.extend(BUSY_WAITS.map(|w| (w, usual)));
        tries.extend(backup.map(|m| (Duration::ZERO, m)));
    }
    let last_try = tries.len() - 1;
    let mut last = Fail::Down;
    let mut hung = false;
    for (n, (wait, model)) in tries.into_iter().enumerate() {
        // The usual model hung: asking it again would only hang again.
        if hung && backup.is_some() && n < last_try {
            continue;
        }
        let left = end
            .saturating_duration_since(tokio::time::Instant::now())
            .saturating_sub(wait);
        // Every try but the last leaves room for the one after it.
        let need = if n < last_try { MIN_TRY * 2 } else { MIN_TRY };
        if n > 0 && left < need {
            continue;
        }
        // How long one try may take. A long answer is normal, so a first try
        // gets two thirds of the time (30 s of 45, 60 of 90) and only then
        // gives way to the lighter, quicker model; with no lighter model to
        // give way to it gets everything. Once the service has said it is
        // overloaded a silent try is most likely stuck, so it gets half of
        // what is left. The last try always gets all of it.
        let cap = match n {
            0 if once || backup.is_some() => left * 2 / 3,
            0 => left,
            _ if n < last_try => left / 2,
            _ => left,
        };
        tokio::time::sleep(wait).await;
        match ask_one(k, system, user, json_only, cap, model).await {
            Err(Fail::Busy(status)) => {
                tracing::warn!(provider = %k.rec.provider, model, status, attempt = n + 1, "the AI service is overloaded");
                last = Fail::Busy(status);
            }
            Err(Fail::Slow) => {
                tracing::warn!(provider = %k.rec.provider, model, ms = cap.as_millis() as u64, attempt = n + 1, "the AI service did not answer in time");
                hung = true;
                // "Overloaded" says more than "no answer", so it is kept.
                if last == Fail::Down {
                    last = Fail::Slow;
                }
            }
            // The lighter model failing another way doesn't hide the real reason.
            Err(_) if model != usual => break,
            r => return r,
        }
    }
    Err(last)
}

pub(crate) struct Answer {
    pub text: String,
    pub by: String,
}

pub(crate) enum Asked {
    Got(Answer),
    /// No key that may be used without asking: a free one ran out and only
    /// paid ones are left.
    NeedsPaidOk,
    NoKeys,
    Failed(String),
}

/// What a question may cost.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Pay {
    /// Work Serene does by itself: free keys only.
    Never,
    /// The person asked: a paid key is fine unless it would take over from a
    /// free one, which is asked first.
    AskFirst,
    Yes,
}

/// Ask the keys in the person's order until one answers.
pub(crate) async fn ask(
    s: &Services,
    system: &str,
    user: &str,
    json_only: bool,
    pay: Pay,
    timeout: Duration,
) -> Result<Asked> {
    let all = keys::all(s).await?;
    if all.is_empty() {
        return Ok(Asked::NoKeys);
    }
    // Moving on from a free key to a paid one is asked first; a paid key the
    // person put first is used as they ordered it.
    let mut free_before = false;
    let mut paid_waiting = false;
    let mut why: Option<String> = None;
    let ready = |k: &Usable| {
        k.secret.is_some() && (k.rec.daily_limit == 0 || k.used_today < k.rec.daily_limit)
    };
    // The first key that was only overloaded or slow and got a single try.
    let mut hurried: Option<&Usable> = None;
    for (i, k) in all.iter().enumerate() {
        free_before |= !k.rec.paid;
        if k.rec.paid && (pay == Pay::Never || (pay == Pay::AskFirst && free_before)) {
            paid_waiting |= ready(k);
            continue;
        }
        if k.secret.is_none() {
            why.get_or_insert_with(|| {
                format!(
                    "{} is locked. Type your passphrase in Settings > Security.",
                    k.rec.label
                )
            });
            continue;
        }
        if k.rec.daily_limit > 0 && k.used_today >= k.rec.daily_limit {
            why.get_or_insert_with(|| format!("{} reached the daily limit you set.", k.rec.label));
            continue;
        }
        keys::count(s, &k.rec.id).await?;
        let began = std::time::Instant::now();
        let once = all[i + 1..].iter().any(|n| !n.rec.paid && ready(n));
        match ask_patiently(k, system, user, json_only, timeout, once).await {
            Ok(text) => {
                tracing::info!(provider = %k.rec.provider, ms = began.elapsed().as_millis() as u64, "AI answered");
                return Ok(Asked::Got(Answer {
                    text,
                    by: k.rec.label.clone(),
                }));
            }
            Err(f) => {
                tracing::warn!(provider = %k.rec.provider, ms = began.elapsed().as_millis() as u64, reason = ?f, "AI gave no answer");
                if once && matches!(f, Fail::Busy(_) | Fail::Slow) {
                    hurried.get_or_insert(k);
                }
                // No connection may be this one service: the next key is still
                // asked, and what a reached service said counts for more.
                if f != Fail::Offline || why.is_none() {
                    why = Some(f.text(&k.rec.label));
                }
            }
        }
    }
    // No other key answered: the overloaded one is asked again after all, with
    // the waits and the lighter model it was not given before.
    if let Some(k) = hurried
        && (k.rec.daily_limit == 0 || k.used_today + 1 < k.rec.daily_limit)
    {
        keys::count(s, &k.rec.id).await?;
        match ask_patiently(k, system, user, json_only, timeout, false).await {
            Ok(text) => {
                tracing::info!(provider = %k.rec.provider, "AI answered when asked again");
                return Ok(Asked::Got(Answer {
                    text,
                    by: k.rec.label.clone(),
                }));
            }
            Err(f) => {
                tracing::warn!(provider = %k.rec.provider, reason = ?f, "AI gave no answer again");
                why = Some(f.text(&k.rec.label));
            }
        }
    }
    if pay == Pay::AskFirst && paid_waiting {
        return Ok(Asked::NeedsPaidOk);
    }
    Ok(Asked::Failed(why.unwrap_or_else(|| {
        "No AI key can be used right now.".into()
    })))
}

/// Try one key with a tiny question.
pub(crate) async fn test_key(s: &Services, id: &str) -> Result<String> {
    let all = keys::all(s).await?;
    let Some(k) = all.iter().find(|k| k.rec.id == id) else {
        anyhow::bail!("That key isn't here any more.");
    };
    if k.secret.is_none() {
        anyhow::bail!("This key is locked. Type your passphrase in Settings > Security.");
    }
    keys::count(s, id).await?;
    match ask_patiently(
        k,
        "Answer with one word.",
        "Say OK.",
        false,
        Duration::from_secs(30),
        false,
    )
    .await
    {
        Ok(_) => Ok(format!("{} works.", k.rec.label)),
        Err(f) => anyhow::bail!("{}", f.text(&k.rec.label)),
    }
}

/// The JSON object in an answer: some models wrap it in words or a code block.
pub(crate) fn json_in(text: &str) -> Option<Value> {
    let from = text.find('{')?;
    let to = text.rfind('}')?;
    serde_json::from_str(text.get(from..=to)?).ok()
}
