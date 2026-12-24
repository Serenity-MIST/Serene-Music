//! Optional AI, with the person's own keys (up to three). Off until a key is
//! added; playback never waits for it. Every song it names is looked up in the
//! sources, so an invented song is never shown.

use crate::ai::{ask, client, keys};
use crate::models::Track;
use crate::state;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AiProvider {
    Gemini,
    OpenAi,
    Claude,
    /// Any service that speaks OpenAI's chat format.
    Other,
}

/// What the settings show about a key. Never the key itself.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AiKeyInfo {
    pub id: String,
    pub provider: AiProvider,
    /// e.g. "Gemini", or the host for `Other`.
    pub label: String,
    pub model: String,
    pub base_url: Option<String>,
    /// Last four characters, e.g. "…x7Qa".
    pub hint: String,
    /// Saved to the account, encrypted with the passphrase.
    pub online: bool,
    /// The person said this key can cost money.
    pub paid: bool,
    pub used_today: u32,
    /// 0 = no limit.
    pub daily_limit: u32,
    /// Online key that can't be read until the passphrase is typed here.
    pub locked: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NewAiKey {
    pub provider: AiProvider,
    pub key: String,
    /// None = the usual model for the provider.
    pub model: Option<String>,
    /// Needed for `Other`; must be https.
    pub base_url: Option<String>,
    pub paid: bool,
    pub daily_limit: u32,
    pub online: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AskKind {
    /// `tracks` is a new set to play.
    Playlist,
    /// The coming songs were changed.
    Steered,
    /// `tracks` are likely matches for a half-remembered song, best first.
    Found,
    /// Only `message`.
    Answer,
    /// Free keys are used up: ask before using a paid key, then call again
    /// with `allow_paid`.
    NeedsPaidOk,
}

#[derive(Debug, Clone, PartialEq)]
pub struct AskResult {
    pub kind: AskKind,
    pub title: String,
    pub message: String,
    pub tracks: Vec<Track>,
    /// Songs the AI named that no source has.
    pub not_found: u32,
    /// Which AI answered, e.g. "Gemini". Empty when none was used.
    pub answered_by: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LyricNote {
    pub line: String,
    pub translation: String,
    /// Slang or meaning, when worth saying.
    pub note: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LyricsExplained {
    pub language: String,
    pub about: String,
    pub lines: Vec<LyricNote>,
    pub answered_by: String,
}

/// The phone's own 32-byte key (base64), kept by Android's key store. Keys that
/// stay on this phone are encrypted with it. Call once at start-up.
pub async fn ai_set_device_key(key_base64: String) -> anyhow::Result<()> {
    keys::set_device_key(&key_base64)?;
    let s = state::services()?;
    // Still unlocked from the last run, until "Lock now".
    if let Err(e) = crate::secrets_api::recall(&s).await {
        tracing::warn!(error = %e, "staying unlocked failed");
    }
    // Keys synced from another phone may be readable now.
    keys::keep_copies(&s).await
}

/// In the order they are tried.
pub async fn ai_keys() -> anyhow::Result<Vec<AiKeyInfo>> {
    Ok(keys::all(&state::services()?)
        .await?
        .iter()
        .map(keys::info)
        .collect())
}

/// Fails with a plain message when there are three already, or when `online`
/// and the passphrase is not set up or unlocked.
pub async fn ai_add_key(new_key: NewAiKey) -> anyhow::Result<AiKeyInfo> {
    keys::add(&state::services()?, new_key).await
}

pub async fn ai_update_key(id: String, paid: bool, daily_limit: u32) -> anyhow::Result<()> {
    keys::update(&state::services()?, &id, paid, daily_limit).await
}

/// Move a key between "only this phone" and "saved to my account".
pub async fn ai_set_online(id: String, online: bool) -> anyhow::Result<()> {
    keys::set_online(&state::services()?, &id, online).await
}

/// Removes it here and from the account.
pub async fn ai_remove_key(id: String) -> anyhow::Result<()> {
    keys::remove(&state::services()?, &id).await
}

pub async fn ai_reorder_keys(ids: Vec<String>) -> anyhow::Result<()> {
    keys::reorder(&state::services()?, ids).await
}

/// Ok with a short line when the key works; a plain error when not.
pub async fn ai_test_key(id: String) -> anyhow::Result<String> {
    client::test_key(&state::services()?, &id).await
}

/// The Ask Serene box: a playlist, a change to the coming songs, or a
/// half-remembered song. Works out which by itself.
pub async fn ask_serene(text: String, allow_paid: bool) -> anyhow::Result<AskResult> {
    ask::ask_serene(&text, allow_paid).await
}

pub async fn explain_lyrics(track_id: String) -> anyhow::Result<LyricsExplained> {
    ask::explain_lyrics(&track_id).await
}

/// A short line to speak before `next_id`, or None (off, no key, no signal).
/// Never uses a paid key.
pub async fn dj_line(
    current_id: Option<String>,
    next_id: String,
) -> anyhow::Result<Option<String>> {
    ask::dj_line(current_id.as_deref(), &next_id).await
}

/// The listening story of the last 7 days, or of `year`.
pub async fn music_story(year: Option<i32>, allow_paid: bool) -> anyhow::Result<AskResult> {
    ask::music_story(year, allow_paid).await
}
