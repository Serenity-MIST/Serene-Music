//! Sources whose `resolveStream` just failed hard are left alone for a while,
//! so a dead source stops costing seconds on every song.
//!
//! A hard failure is a server error (5xx), a bot wall ("LOGIN_REQUIRED", "not
//! a bot"), a timeout or a network error. The first one cools the source for
//! 10 minutes; each further one in a row doubles that, up to an hour. One
//! good stream clears it. Kept in memory only (a restart gives every source a
//! fresh chance).
//!
//! No answer at all (a timeout, a network error) is as often the phone's own
//! lost signal as the source's fault, so that only cools for half a minute.

use serene_types::{PluginErrorCode, SereneError, UnixMs};
use std::collections::HashMap;
use std::sync::Mutex;

/// The first cool-down.
pub(crate) const BASE_MS: i64 = 10 * 60 * 1000;
/// The longest cool-down.
pub(crate) const MAX_MS: i64 = 60 * 60 * 1000;

/// The cool-down after no answer at all.
pub(crate) const NO_ANSWER_MS: i64 = 30 * 1000;

/// Did the source not answer at all (see [`NO_ANSWER_MS`])?
pub(crate) fn is_no_answer(e: &SereneError) -> bool {
    let text = e.to_string().to_ascii_lowercase();
    let answered = ["http ", "status 5", "login_required", "not a bot"]
        .iter()
        .any(|m| text.contains(m));
    !answered
        && matches!(
            e,
            SereneError::Network(_)
                | SereneError::Plugin {
                    code: PluginErrorCode::Timeout | PluginErrorCode::Network,
                    ..
                }
        )
}

/// Does this `resolveStream` error mean the source itself is in trouble (as
/// opposed to "this song isn't there")?
pub(crate) fn is_hard_error(e: &SereneError) -> bool {
    let text = e.to_string().to_ascii_lowercase();
    // An age limit is about this one song, though it reads like a bot wall.
    if text.contains("confirm your age") || text.contains("age-restricted") {
        return false;
    }
    let by_text = [
        "login_required",
        "not a bot",
        "sign in to confirm",
        "http 5",
        "status 5",
        "timed out",
        "timeout",
        "no youtube server worked",
    ]
    .iter()
    .any(|m| text.contains(m));
    match e {
        SereneError::Network(_) => true,
        SereneError::Plugin { code, .. } => {
            matches!(
                code,
                PluginErrorCode::Timeout
                    | PluginErrorCode::Network
                    | PluginErrorCode::RateLimited
                    | PluginErrorCode::Auth
            ) || by_text
        }
        _ => by_text,
    }
}

#[derive(Default)]
pub(crate) struct Cooldowns {
    /// source id to (cool until, failures in a row).
    map: Mutex<HashMap<String, (UnixMs, u32)>>,
}

impl Cooldowns {
    fn lock(&self) -> std::sync::MutexGuard<'_, HashMap<String, (UnixMs, u32)>> {
        self.map.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// A hard failure at `now`: cool the source and return for how long (ms).
    pub fn fail(&self, id: &str, now: UnixMs) -> i64 {
        let mut map = self.lock();
        let streak = map.get(id).map_or(0, |(_, n)| *n).saturating_add(1);
        let ms = BASE_MS
            .saturating_mul(1i64 << (streak - 1).min(10))
            .min(MAX_MS);
        map.insert(id.to_string(), (now + ms, streak));
        ms
    }

    /// No answer at `now`: cool the source for a moment, never less than it
    /// already was. Returns for how long (ms).
    pub fn no_answer(&self, id: &str, now: UnixMs) -> i64 {
        let mut map = self.lock();
        let e = map.entry(id.to_string()).or_insert((0, 0));
        e.0 = e.0.max(now + NO_ANSWER_MS);
        e.0 - now
    }

    /// A good stream: the source is trusted again.
    pub fn ok(&self, id: &str) {
        self.lock().remove(id);
    }

    /// Ms of cool-down left at `now`, or 0.
    pub fn left(&self, id: &str, now: UnixMs) -> i64 {
        self.lock()
            .get(id)
            .map_or(0, |(until, _)| (*until - now).max(0))
    }

    /// Sources cooling at `now`, sorted.
    pub fn cooling(&self, now: UnixMs) -> Vec<String> {
        let mut v: Vec<String> = self
            .lock()
            .iter()
            .filter(|(_, (until, _))| *until > now)
            .map(|(id, _)| id.clone())
            .collect();
        v.sort();
        v
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cools_for_ten_minutes_then_doubles_up_to_an_hour_and_resets() {
        let c = Cooldowns::default();
        assert_eq!(c.left("a", 0), 0);
        assert_eq!(c.fail("a", 0), 10 * 60 * 1000);
        assert_eq!(c.left("a", 60_000), 9 * 60 * 1000);
        assert_eq!(c.cooling(1), vec!["a".to_string()]);
        // Over: free again (a failure after that doubles).
        assert_eq!(c.left("a", 11 * 60 * 1000), 0);
        assert!(c.cooling(11 * 60 * 1000).is_empty());
        assert_eq!(c.fail("a", 11 * 60 * 1000), 20 * 60 * 1000);
        assert_eq!(c.fail("a", 0), 40 * 60 * 1000);
        assert_eq!(c.fail("a", 0), 60 * 60 * 1000, "capped at an hour");
        assert_eq!(c.fail("a", 0), 60 * 60 * 1000);
        // Other sources are not touched; one good stream resets.
        assert_eq!(c.left("b", 0), 0);
        c.ok("a");
        assert_eq!(c.left("a", 0), 0);
        assert_eq!(c.fail("a", 0), 10 * 60 * 1000, "starts over");
    }

    #[test]
    fn lost_signal_only_blocks_a_source_for_a_moment() {
        let plugin = |code, msg: &str| SereneError::plugin("serene.x", code, msg);
        assert!(is_no_answer(&SereneError::Network("dns".into())));
        assert!(is_no_answer(&plugin(PluginErrorCode::Timeout, "slow")));
        assert!(!is_no_answer(&plugin(PluginErrorCode::Network, "HTTP 503")));
        assert!(!is_no_answer(&plugin(PluginErrorCode::RateLimited, "x")));
        let c = Cooldowns::default();
        for now in [0, 40_000, 80_000] {
            assert_eq!(c.no_answer("a", now), 30_000, "never grows");
        }
        // A real block stays, and its ladder is not moved.
        assert_eq!(c.fail("a", 80_000), BASE_MS);
        assert_eq!(c.no_answer("a", 80_000), BASE_MS);
    }

    #[test]
    fn hard_errors_are_told_from_missing_songs() {
        let plugin = |code, msg: &str| SereneError::plugin("serene.x", code, msg);
        assert!(is_hard_error(&plugin(PluginErrorCode::Timeout, "slow")));
        assert!(is_hard_error(&plugin(PluginErrorCode::Network, "down")));
        assert!(is_hard_error(&plugin(
            PluginErrorCode::BadResponse,
            "HTTP 500"
        )));
        assert!(is_hard_error(&plugin(
            PluginErrorCode::BadResponse,
            "LOGIN_REQUIRED: Sign in to confirm you're not a bot"
        )));
        assert!(is_hard_error(&SereneError::Network("x".into())));
        assert!(!is_hard_error(&plugin(PluginErrorCode::NotFound, "gone")));
        assert!(!is_hard_error(&plugin(
            PluginErrorCode::Auth,
            "LOGIN_REQUIRED: Sign in to confirm your age"
        )));
        assert!(!is_hard_error(&plugin(
            PluginErrorCode::BadResponse,
            "no audio formats"
        )));
        assert!(!is_hard_error(&SereneError::NotFound("x".into())));
    }
}
