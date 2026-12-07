//! Turns raw core errors into one short plain sentence for the screen.

/// Turn a raw error (the text of a core error or a Dart `AnyhowException`,
/// possibly with "Stack backtrace:", file paths and `<unknown>` noise) into
/// one short plain sentence to show the user. Unknown errors keep their first
/// useful line, cleaned up and capitalised.
/// Used by: every screen that shows an error (snackbars, error panels).
#[flutter_rust_bridge::frb(sync)]
pub fn friendly_error(raw: String) -> String {
    friendly(&raw)
}

/// (words that must appear in the lower-cased text, plain sentence). First match wins.
const KNOWN: &[(&[&str], &str)] = &[
    (
        &["invalid login credentials"],
        "That email or password isn't right.",
    ),
    (
        &["invalid_credentials"],
        "That email or password isn't right.",
    ),
    (&["invalid_grant"], "That email or password isn't right."),
    (
        &["wrong email or password"],
        "That email or password isn't right.",
    ),
    (
        &["token has expired or is invalid"],
        "That code isn't right, or it has run out. Ask for a new one.",
    ),
    (
        &["otp_expired"],
        "That code isn't right, or it has run out. Ask for a new one.",
    ),
    (
        &["sign-in link is not valid"],
        "That sign-in link has run out. Ask for a new one.",
    ),
    (
        &["already registered"],
        "That email already has an account. Try signing in.",
    ),
    (
        &["already been registered"],
        "That email already has an account. Try signing in.",
    ),
    (
        &["signups not allowed"],
        "New accounts aren't allowed on this project.",
    ),
    (
        &["signup is disabled"],
        "New accounts aren't allowed on this project.",
    ),
    (
        &["too many requests"],
        "Too many tries. Wait a minute and try again.",
    ),
    (
        &["rate limit"],
        "Too many tries. Wait a minute and try again.",
    ),
    (
        &["sync is not set up"],
        "Sign in to sync your library.",
    ),
    (&["not signed in"], "Sign in to sync your library."),
    (&["sign in first"], "Sign in to sync your library."),
    (
        &["secrets are locked"],
        "Enter your passphrase to unlock your secrets.",
    ),
    (
        &["core is not started"],
        "Serene is still starting. Try again in a moment.",
    ),
    (
        &["the server answered 5"],
        "The server had a problem. Try again soon.",
    ),
    (
        &["no source could play"],
        "Can't find a way to play that song right now.",
    ),
    (&["not found"], "That item isn't available any more."),
    (&["cancelled"], "Cancelled."),
];

/// Words that mean the phone could not reach the server.
const OFFLINE: &[&str] = &[
    "network error",
    "timed out",
    "timeout",
    "dns error",
    "failed to lookup",
    "failed host lookup",
    "connection refused",
    "connection reset",
    "connection closed",
    "connection error",
    "error sending request",
    "network is unreachable",
    "no route to host",
    "socketexception",
    "os error 101",
    "os error 110",
    "os error 111",
];

/// Prefixes the core puts in front of a message.
const PREFIXES: &[&str] = &[
    "invalid input: ",
    "storage error: ",
    "not signed in: ",
    "blocked by rule: ",
    "could not decrypt: ",
    "network error: ",
    "not implemented yet: ",
    "exception: ",
    "error: ",
];

pub(crate) fn friendly(raw: &str) -> String {
    let lower = raw.to_lowercase();
    // Only look at the message, not at the backtrace under it.
    let head = lower.split("stack backtrace").next().unwrap_or(&lower);
    for (words, sentence) in KNOWN {
        if words.iter().all(|w| head.contains(w)) {
            return (*sentence).to_string();
        }
    }
    if OFFLINE.iter().any(|w| head.contains(w)) {
        return "Can't reach the internet right now.".to_string();
    }
    clean_first_line(raw)
}

fn clean_first_line(raw: &str) -> String {
    let mut line = String::new();
    for l in raw.lines() {
        let t = l.trim();
        let lower = t.to_lowercase();
        if lower.starts_with("stack backtrace") {
            break;
        }
        if t.is_empty() || is_noise(t) {
            continue;
        }
        line = t.to_string();
        break;
    }
    let mut s = line.replace("<unknown>", "");
    // "AnyhowException(message)" -> "message"
    if let Some(rest) = s.strip_prefix("AnyhowException(") {
        s = rest.trim_end_matches(')').to_string();
    }
    s = s.trim().to_string();
    loop {
        let lower = s.to_lowercase();
        match PREFIXES.iter().find(|p| lower.starts_with(**p)) {
            Some(p) => s = s[p.len()..].trim_start().to_string(),
            None => break,
        }
    }
    let s = s.trim().trim_end_matches(')').trim();
    if s.is_empty() {
        return "Something went wrong. Try again.".to_string();
    }
    let mut chars = s.chars();
    let first = chars.next().unwrap();
    let mut out: String = first.to_uppercase().chain(chars).collect();
    if !out.ends_with(['.', '!', '?']) {
        out.push('.');
    }
    out
}

/// A line that is only a backtrace frame, a file path or "<unknown>".
fn is_noise(t: &str) -> bool {
    let lower = t.to_lowercase();
    if lower == "<unknown>" || lower.starts_with("at ") {
        return true;
    }
    // "  12: core::result::..." frames
    if let Some((n, _)) = t.split_once(':') {
        if !n.is_empty() && n.chars().all(|c| c.is_ascii_digit()) {
            return true;
        }
    }
    // a bare file path with a line number
    let looks_like_path = (t.contains(".rs:") || t.contains(".dart:"))
        && (t.contains('/') || t.contains('\\'))
        && !t.contains(' ');
    looks_like_path
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn known_problems_get_plain_sentences() {
        assert_eq!(friendly("sync is not set up"), "Sign in to sync your library.");
        assert_eq!(
            friendly("AnyhowException(not signed in: sign in first\n\nStack backtrace:\n   0: serene::x)"),
            "Sign in to sync your library."
        );
        assert_eq!(
            friendly("network error: error sending request for url (https://x.supabase.co/auth/v1/token)"),
            "Can't reach the internet right now."
        );
        assert_eq!(
            friendly("network error: operation timed out"),
            "Can't reach the internet right now."
        );
        assert_eq!(
            friendly("not signed in: Invalid login credentials"),
            "That email or password isn't right."
        );
        assert_eq!(
            friendly("not found: album 123"),
            "That item isn't available any more."
        );
        assert_eq!(
            friendly("network error: too many requests, try again in a minute"),
            "Too many tries. Wait a minute and try again."
        );
        assert_eq!(
            friendly("network error: the server answered 503 Service Unavailable: down"),
            "The server had a problem. Try again soon."
        );
        assert_eq!(
            friendly("not signed in: Token has expired or is invalid"),
            "That code isn't right, or it has run out. Ask for a new one."
        );
    }

    #[test]
    fn unknown_errors_keep_the_first_clean_line() {
        let raw = "AnyhowException(invalid input: a playlist needs a name)\n\nStack backtrace:\n   0: <unknown>\n   1: <unknown>\n             at C:\\a\\b\\lib.rs:10";
        assert_eq!(friendly(raw), "A playlist needs a name.");
        assert_eq!(
            friendly("storage error: disk is full"),
            "Disk is full."
        );
        assert_eq!(friendly("<unknown>"), "Something went wrong. Try again.");
        assert_eq!(friendly(""), "Something went wrong. Try again.");
        assert_eq!(
            friendly("  \n  0: <unknown>\nthe thing broke  "),
            "The thing broke."
        );
        assert_eq!(friendly("Done already!"), "Done already!");
    }

    #[test]
    fn works_as_the_public_function() {
        assert_eq!(
            friendly_error("sync is not set up".into()),
            "Sign in to sync your library."
        );
    }
}
