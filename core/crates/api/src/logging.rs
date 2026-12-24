//! The core's log lines on Android: logcat (tag "serene", info and up, as
//! before) and a file `core-log.txt` in the app's external files folder
//! (`/storage/emulated/<user>/Android/data/<app id>/files/logs`), so every
//! build, release included, can share it (some phones, e.g. Honor, hide app
//! lines from logcat, and release builds are not debuggable for run-as).
//!
//! - Folder: the app may call `set_log_dir` before `init_core`; otherwise it
//!   is worked out from `data_dir`. If it can't be used, `<data_dir>/logs` is
//!   used and the log says so once.
//! - Level: `info` (`rquickjs=warn`). In non-prod builds (app id ends in
//!   `.test` or `.debug`) the file also gets `debug` for the relay, player
//!   hand-off, matcher and plugin host. Logcat stays info.
//! - Size: past 5 MB the file moves to `core-log.1.txt` (replacing the older
//!   one) and a fresh `core-log.txt` starts: 5 to 10 MB of newest lines.
//! - Secrets are redacted before a line is written to the file.
//! - A panic hook writes message, location and backtrace to the file first.
//!
//! Elsewhere (tests, CLI) `init` does nothing.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

/// The log file rotates when it reaches this size.
#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
pub(crate) const MAX_LOG_BYTES: u64 = 5 * 1024 * 1024;

#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
const LOG_NAME: &str = "core-log.txt";

// ---------------------------------------------------------------- settings

static LOG_DIR: Mutex<Option<String>> = Mutex::new(None);
static SECRETS: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// The folder the app wants the log in (call before `init`). Empty = unset.
pub(crate) fn set_log_dir(dir: &str) {
    if let Ok(mut g) = LOG_DIR.lock() {
        let d = dir.trim();
        *g = if d.is_empty() {
            None
        } else {
            Some(d.to_string())
        };
    }
}

/// Redact this exact value wherever it appears (e.g. a configured API key).
#[allow(dead_code)]
pub(crate) fn add_secret(value: &str) {
    let v = value.trim();
    if v.len() < 8 {
        return;
    }
    if let Ok(mut g) = SECRETS.lock() {
        if !g.iter().any(|s| s == v) {
            g.push(v.to_string());
        }
    }
}

// ----------------------------------------------------------------- folders

#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
fn components(path: &str) -> Vec<String> {
    path.replace('\\', "/")
        .split('/')
        .filter(|c| !c.is_empty())
        .map(str::to_string)
        .collect()
}

/// `/data/user/<N>/<pkg>/...` or `/data/data/<pkg>/...` becomes
/// `(/storage/emulated/<N or 0>/Android/data/<pkg>/files/logs, <pkg>)`.
#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
pub(crate) fn derive_log_dir(data_dir: &str) -> Option<(String, String)> {
    let c = components(data_dir);
    let (user, pkg) = match c.as_slice() {
        [d, u, n, pkg, ..]
            if d == "data" && u == "user" && n.chars().all(|x| x.is_ascii_digit()) =>
        {
            (n.clone(), pkg.clone())
        }
        [d, d2, pkg, ..] if d == "data" && d2 == "data" => ("0".to_string(), pkg.clone()),
        _ => return None,
    };
    Some((
        format!("/storage/emulated/{user}/Android/data/{pkg}/files/logs"),
        pkg,
    ))
}

/// The package folder name in `.../Android/data/<pkg>/...`.
#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
fn app_id_from_external(path: &str) -> Option<String> {
    let c = components(path);
    c.windows(3)
        .find(|w| w[0] == "Android" && w[1] == "data")
        .map(|w| w[2].clone())
}

/// Non-prod builds end in `.test` or `.debug`.
#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
pub(crate) fn is_non_prod(app_id: Option<&str>) -> bool {
    app_id.is_some_and(|a| a.ends_with(".test") || a.ends_with(".debug"))
}

/// The filter for the log file.
#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
pub(crate) fn file_filter(app_id: Option<&str>) -> String {
    let mut f = String::from("info,rquickjs=warn");
    if is_non_prod(app_id) {
        f.push_str(
            ",serene_downloads::relay=debug,serene_api::player=debug,\
             serene_matcher=debug,serene_plugin_host=debug",
        );
    }
    f
}

/// Open the log: the wanted folder first, then `<data_dir>/logs`. Returns the
/// file, the app id (if known) and a note when the fallback was used.
#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
pub(crate) fn open_log(
    wanted: Option<&str>,
    data_dir: &str,
    cap: u64,
) -> Option<(LogFile, Option<String>, Option<String>)> {
    let derived = derive_log_dir(data_dir);
    let primary = wanted
        .map(str::to_string)
        .or_else(|| derived.as_ref().map(|d| d.0.clone()));
    let app_id = wanted
        .and_then(app_id_from_external)
        .or_else(|| derived.map(|d| d.1));
    let mut note = None;
    if let Some(dir) = &primary {
        match try_open(Path::new(dir), cap) {
            Ok(f) => return Some((f, app_id, None)),
            Err(e) => {
                note = Some(format!(
                    "log folder {dir} not usable ({e}); using data_dir/logs"
                ))
            }
        }
    }
    let fallback = Path::new(data_dir).join("logs");
    try_open(&fallback, cap).ok().map(|f| (f, app_id, note))
}

#[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
fn try_open(dir: &Path, cap: u64) -> std::io::Result<LogFile> {
    std::fs::create_dir_all(dir)?;
    LogFile::open_with_cap(&dir.join(LOG_NAME), cap)
}

// -------------------------------------------------------------------- file

struct Inner {
    file: Option<std::fs::File>,
    size: u64,
    path: PathBuf,
    cap: u64,
}

impl Inner {
    fn rotated_path(&self) -> PathBuf {
        let stem = self
            .path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("core-log");
        let ext = self
            .path
            .extension()
            .and_then(|s| s.to_str())
            .unwrap_or("txt");
        self.path.with_file_name(format!("{stem}.1.{ext}"))
    }

    fn open_new(&mut self) -> std::io::Result<()> {
        let f = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(&self.path)?;
        self.size = f.metadata().map(|m| m.len()).unwrap_or(0);
        self.file = Some(f);
        Ok(())
    }

    /// Move the full file to `.1` (replacing an older one) and start again.
    fn rotate(&mut self) {
        self.file = None; // close first (Windows can't rename an open file)
        let old = self.rotated_path();
        let _ = std::fs::remove_file(&old);
        let _ = std::fs::rename(&self.path, &old);
        if self.open_new().is_err() {
            let _ = std::fs::remove_file(&self.path);
            let _ = self.open_new();
        }
    }
}

/// The log file, kept open: written a line at a time, nothing buffered, so
/// nothing is lost if the app dies. Every line is redacted first.
pub(crate) struct LogFile {
    inner: Mutex<Inner>,
}

impl LogFile {
    #[cfg(test)]
    pub(crate) fn open(path: &Path) -> std::io::Result<Self> {
        Self::open_with_cap(path, MAX_LOG_BYTES)
    }

    #[cfg_attr(not(any(target_os = "android", test)), allow(dead_code))]
    pub(crate) fn open_with_cap(path: &Path, cap: u64) -> std::io::Result<Self> {
        let mut inner = Inner {
            file: None,
            size: 0,
            path: path.to_path_buf(),
            cap,
        };
        inner.open_new()?;
        if inner.size >= cap {
            inner.rotate();
        }
        Ok(LogFile {
            inner: Mutex::new(inner),
        })
    }

    /// Append `<stamp> <text>` (one line per line of `text`, redacted).
    pub(crate) fn line(&self, stamp: &str, text: &str) {
        let mut buf = String::new();
        for l in text.lines() {
            buf.push_str(stamp);
            buf.push(' ');
            buf.push_str(&redact(l));
            buf.push('\n');
        }
        if buf.is_empty() {
            return;
        }
        // A poisoned lock (panic while logging) must not stop a panic report.
        let mut g = match self.inner.lock() {
            Ok(g) => g,
            Err(p) => p.into_inner(),
        };
        if g.size >= g.cap {
            g.rotate();
        }
        if let Some(f) = g.file.as_mut() {
            if f.write_all(buf.as_bytes()).is_ok() {
                let _ = f.flush();
                g.size += buf.len() as u64;
            }
        }
    }
}

// ------------------------------------------------------------------ panics

pub(crate) fn panic_text(message: &str, location: Option<&str>, backtrace: &str) -> String {
    format!(
        "PANIC: {message} at {}\n{backtrace}",
        location.unwrap_or("unknown location")
    )
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn stamp_now() -> String {
    chrono::Local::now()
        .format("%Y-%m-%d %H:%M:%S%.3f")
        .to_string()
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
static FILE: OnceLock<LogFile> = OnceLock::new();

/// Write panics to the log file, then call the previous hook.
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn install_panic_hook() {
    let prev = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        if let Some(file) = FILE.get() {
            let payload = info.payload();
            let msg = payload
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| payload.downcast_ref::<String>().cloned())
                .unwrap_or_else(|| "(non-text panic)".to_string());
            let loc = info
                .location()
                .map(|l| format!("{}:{}:{}", l.file(), l.line(), l.column()));
            let bt = std::backtrace::Backtrace::force_capture().to_string();
            file.line(&stamp_now(), &panic_text(&msg, loc.as_deref(), &bt));
        }
        prev(info);
    }));
}

// --------------------------------------------------------------- redaction

const REDACTED: &str = "[redacted]";

const KEYS: &[&str] = &[
    "access_token",
    "refresh_token",
    "authorization",
    "set-cookie",
    "signature",
    "api_key",
    "api-key",
    "apikey",
    "cookie",
    "token",
    "key",
    "sig",
];

fn is_word(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
}

/// `Authorization:`, `Cookie:` and `Set-Cookie:` header values (rest of line).
fn redact_headers(line: &str) -> String {
    let lower = line.to_ascii_lowercase();
    let b = lower.as_bytes();
    for key in ["authorization:", "set-cookie:", "cookie:"] {
        let mut from = 0;
        while let Some(p) = lower[from..].find(key) {
            let i = from + p;
            if i == 0 || !is_word(b[i - 1]) {
                let end = i + key.len();
                return format!("{} {REDACTED}", &line[..end]);
            }
            from = i + key.len();
        }
    }
    line.to_string()
}

/// `Bearer <token>`.
fn redact_bearer(line: &str) -> String {
    let lower = line.to_ascii_lowercase();
    let b = line.as_bytes();
    let mut out = String::new();
    let mut last = 0;
    let mut from = 0;
    while let Some(p) = lower[from..].find("bearer ") {
        let i = from + p;
        from = i + 7;
        if i > 0 && is_word(b[i - 1]) {
            continue;
        }
        let s = i + 7;
        let mut e = s;
        while e < b.len() && !b[e].is_ascii_whitespace() && b[e] != b'"' && b[e] != b'\'' {
            e += 1;
        }
        if e > s && &line[s..e] != REDACTED {
            out.push_str(&line[last..s]);
            out.push_str(REDACTED);
            last = e;
            from = e;
        }
    }
    out.push_str(&line[last..]);
    out
}

/// `key=value` (and `"key":"value"` JSON) for the secret keys.
fn redact_kv(line: &str) -> String {
    let lower = line.to_ascii_lowercase();
    let (b, lb) = (line.as_bytes(), lower.as_bytes());
    let len = b.len();
    let mut out = String::with_capacity(len);
    let (mut i, mut last) = (0, 0);
    while i < len {
        if b[i].is_ascii_alphabetic() && (i == 0 || !is_word(b[i - 1])) {
            if let Some(key) = KEYS.iter().find(|k| lb[i..].starts_with(k.as_bytes())) {
                let mut j = i + key.len();
                if j < len && is_word(b[j]) {
                    i += 1;
                    continue;
                }
                let quoted_key = j < len && (b[j] == b'"' || b[j] == b'\'');
                if quoted_key {
                    j += 1;
                }
                while j < len && b[j] == b' ' {
                    j += 1;
                }
                if j < len && (b[j] == b'=' || (quoted_key && b[j] == b':')) {
                    j += 1;
                    while j < len && b[j] == b' ' {
                        j += 1;
                    }
                    let (vs, ve) = if j < len && (b[j] == b'"' || b[j] == b'\'') {
                        let q = b[j];
                        let s = j + 1;
                        let mut e = s;
                        while e < len && b[e] != q {
                            if b[e] == b'\\' {
                                e += 1;
                            }
                            e += 1;
                        }
                        (s, e.min(len))
                    } else {
                        let s = j;
                        let mut e = s;
                        while e < len
                            && !matches!(
                                b[e],
                                b' ' | b'\t' | b',' | b'&' | b';' | b'}' | b')' | b'"' | b'\''
                            )
                        {
                            e += 1;
                        }
                        (s, e)
                    };
                    if ve > vs && &line[vs..ve] != REDACTED {
                        out.push_str(&line[last..vs]);
                        out.push_str(REDACTED);
                        last = ve;
                        i = ve;
                        continue;
                    }
                }
            }
        }
        i += 1;
    }
    out.push_str(&line[last..]);
    out
}

/// `eyJ...` with three dot-separated base64url parts.
fn redact_jwt(line: &str) -> String {
    let b = line.as_bytes();
    let mut out = String::new();
    let (mut i, mut last) = (0, 0);
    while i + 3 <= b.len() {
        if &b[i..i + 3] == b"eyJ" && (i == 0 || !b[i - 1].is_ascii_alphanumeric()) {
            let mut e = i;
            while e < b.len()
                && (b[e].is_ascii_alphanumeric() || matches!(b[e], b'_' | b'-' | b'.'))
            {
                e += 1;
            }
            let parts: Vec<&str> = line[i..e].split('.').collect();
            if parts.len() == 3 && parts.iter().all(|p| !p.is_empty()) {
                out.push_str(&line[last..i]);
                out.push_str(REDACTED);
                last = e;
                i = e;
                continue;
            }
        }
        i += 1;
    }
    out.push_str(&line[last..]);
    out
}

/// Keep `scheme://host/path`, drop `?...`.
fn redact_url_query(line: &str) -> String {
    let b = line.as_bytes();
    let mut out = String::new();
    let (mut from, mut last) = (0, 0);
    while let Some(p) = line[from..].find("://") {
        let start = from + p + 3;
        let mut end = start;
        while end < b.len()
            && !b[end].is_ascii_whitespace()
            && !matches!(b[end], b'"' | b'\'' | b'>' | b'<' | b')')
        {
            end += 1;
        }
        if let Some(q) = line[start..end].find('?') {
            out.push_str(&line[last..start + q]);
            last = end;
        }
        from = end.max(start);
    }
    out.push_str(&line[last..]);
    out
}

fn redact_emails(line: &str) -> String {
    let b = line.as_bytes();
    let local = |c: u8| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'_' | b'%' | b'+' | b'-');
    let domain = |c: u8| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'-');
    let mut out = String::new();
    let mut last = 0;
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'@' {
            let mut s = i;
            while s > last && local(b[s - 1]) {
                s -= 1;
            }
            let mut e = i + 1;
            while e < b.len() && domain(b[e]) {
                e += 1;
            }
            while e > i + 1 && matches!(b[e - 1], b'.' | b'-') {
                e -= 1;
            }
            let dom = &line[i + 1..e];
            if s < i && dom.contains('.') && !dom.starts_with('.') {
                out.push_str(&line[last..s]);
                out.push_str(REDACTED);
                last = e;
                i = e;
                continue;
            }
        }
        i += 1;
    }
    out.push_str(&line[last..]);
    out
}

/// Remove secrets from one log line.
pub(crate) fn redact(line: &str) -> String {
    let mut s = redact_headers(line);
    s = redact_bearer(&s);
    s = redact_kv(&s);
    s = redact_jwt(&s);
    s = redact_url_query(&s);
    s = redact_emails(&s);
    if let Ok(g) = SECRETS.lock() {
        for secret in g.iter() {
            if s.contains(secret.as_str()) {
                s = s.replace(secret.as_str(), REDACTED);
            }
        }
    }
    s
}

// ----------------------------------------------------------------- android

#[cfg(target_os = "android")]
mod android {
    use std::ffi::CString;
    use std::io::{self, Write};
    use std::os::raw::c_char;

    #[link(name = "log")]
    unsafe extern "C" {
        fn __android_log_write(prio: i32, tag: *const c_char, text: *const c_char) -> i32;
    }

    /// One formatted log line per write, to logcat (unchanged).
    pub(super) struct Logcat;

    impl Write for Logcat {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            let text = String::from_utf8_lossy(buf);
            let text = text.trim_end();
            if !text.is_empty() {
                if let (Ok(tag), Ok(msg)) =
                    (CString::new("serene"), CString::new(text.replace('\0', "")))
                {
                    // SAFETY: both pointers are valid NUL-terminated strings
                    // that outlive the call. 4 = ANDROID_LOG_INFO.
                    unsafe {
                        __android_log_write(4, tag.as_ptr(), msg.as_ptr());
                    }
                }
            }
            Ok(buf.len())
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }

    /// One formatted log line per write, to the log file.
    pub(super) struct ToFile;

    impl Write for ToFile {
        fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
            let text = String::from_utf8_lossy(buf);
            let text = text.trim_end();
            if !text.is_empty() {
                if let Some(file) = super::FILE.get() {
                    file.line(&super::stamp_now(), text);
                }
            }
            Ok(buf.len())
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }
}

/// Send the core's logs to logcat and the log file (Android only; once).
pub(crate) fn init(data_dir: &str) {
    #[cfg(target_os = "android")]
    {
        use tracing_subscriber::{EnvFilter, Layer, layer::SubscriberExt, util::SubscriberInitExt};
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| {
            let wanted = LOG_DIR.lock().ok().and_then(|g| g.clone());
            let opened = open_log(wanted.as_deref(), data_dir, MAX_LOG_BYTES);
            let mut app_id = None;
            let mut note = None;
            if let Some((file, id, n)) = opened {
                app_id = id;
                note = n;
                let _ = FILE.set(file);
                install_panic_hook();
            }
            let logcat = tracing_subscriber::fmt::layer()
                .with_ansi(false)
                .without_time()
                .with_target(false)
                .with_writer(|| android::Logcat)
                .with_filter(EnvFilter::new("info,rquickjs=warn"));
            let file_layer = FILE.get().map(|_| {
                tracing_subscriber::fmt::layer()
                    .with_ansi(false)
                    .without_time()
                    .with_target(true)
                    .with_writer(|| android::ToFile)
                    .with_filter(EnvFilter::new(file_filter(app_id.as_deref())))
            });
            let _ = tracing_subscriber::registry()
                .with(logcat)
                .with(file_layer)
                .try_init();
            if let Some(n) = note {
                tracing::warn!("{n}");
            }
        });
    }
    #[cfg(not(target_os = "android"))]
    let _ = data_dir;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("serene-log-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn lines_are_on_disk_at_once_and_append() {
        let dir = tmp("basic");
        let path = dir.join("core-log.txt");
        let log = LogFile::open(&path).unwrap();
        log.line("12:00:00.001", "core started ms=5");
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "12:00:00.001 core started ms=5\n"
        );
        let again = LogFile::open(&path).unwrap();
        again.line("12:00:01.000", "next run");
        assert_eq!(std::fs::read_to_string(&path).unwrap().lines().count(), 2);
        drop((log, again));
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn rotates_at_the_cap_and_replaces_the_old_one() {
        let dir = tmp("rot");
        let path = dir.join("core-log.txt");
        let log = LogFile::open_with_cap(&path, 100).unwrap();
        for n in 0..40 {
            log.line("t", &format!("line number {n:03}"));
        }
        let rotated = dir.join("core-log.1.txt");
        assert!(rotated.exists());
        let cur = std::fs::read_to_string(&path).unwrap();
        let old = std::fs::read_to_string(&rotated).unwrap();
        assert!(cur.contains("line number 039"));
        assert!(old.len() >= 100 && cur.len() < 200 && old.len() < 200);
        assert!(!old.contains("line number 000"), "older .1 was replaced");
        drop(log);
        // A file already past the cap at open is rotated at once.
        let log = LogFile::open_with_cap(&path, 10).unwrap();
        assert_eq!(std::fs::read_to_string(&path).unwrap(), "");
        drop(log);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn folder_is_derived_from_the_data_dir() {
        assert_eq!(
            derive_log_dir("/data/user/10/music.serene.app.test/files"),
            Some((
                "/storage/emulated/10/Android/data/music.serene.app.test/files/logs".into(),
                "music.serene.app.test".into()
            ))
        );
        assert_eq!(
            derive_log_dir("/data/data/music.serene.app/files/x"),
            Some((
                "/storage/emulated/0/Android/data/music.serene.app/files/logs".into(),
                "music.serene.app".into()
            ))
        );
        assert_eq!(derive_log_dir("C:\\Users\\me\\data"), None);
        assert_eq!(
            app_id_from_external(
                "/storage/emulated/0/Android/data/music.serene.app.debug/files/logs"
            )
            .as_deref(),
            Some("music.serene.app.debug")
        );
    }

    #[test]
    fn unusable_folder_falls_back_and_says_so() {
        let dir = tmp("fallback");
        // A plain file where the folder should be, so it can't be created.
        let blocker = dir.join("blocker");
        std::fs::write(&blocker, "x").unwrap();
        let wanted = blocker.join("logs");
        let data = dir.join("data");
        std::fs::create_dir_all(&data).unwrap();
        let (file, _, note) =
            open_log(wanted.to_str(), data.to_str().unwrap(), MAX_LOG_BYTES).unwrap();
        assert!(note.unwrap().contains("not usable"));
        file.line("t", "hello");
        assert!(data.join("logs").join("core-log.txt").exists());
        // A usable folder gives no note.
        let ok = dir.join("ext").join("logs");
        let (_, _, note) = open_log(ok.to_str(), data.to_str().unwrap(), MAX_LOG_BYTES).unwrap();
        assert!(note.is_none() && ok.join("core-log.txt").exists());
        drop(file);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn debug_only_in_non_prod() {
        assert_eq!(file_filter(Some("music.serene.app")), "info,rquickjs=warn");
        assert_eq!(file_filter(None), "info,rquickjs=warn");
        for id in ["music.serene.app.test", "music.serene.app.debug"] {
            let f = file_filter(Some(id));
            for t in [
                "serene_downloads::relay=debug",
                "serene_api::player=debug",
                "serene_matcher=debug",
                "serene_plugin_host=debug",
            ] {
                assert!(f.contains(t), "{f}");
            }
            assert!(f.starts_with("info,rquickjs=warn"));
        }
    }

    const JWT: &str = "eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoiYW5vbiJ9.c2lnbmF0dXJlX3ZhbHVl";

    #[test]
    fn redacts_jwts() {
        let out = redact(&format!("sync using {JWT} now"));
        assert_eq!(out, "sync using [redacted] now");
        assert_eq!(redact("not eyJ.a jwt"), "not eyJ.a jwt");
    }

    #[test]
    fn redacts_headers_and_bearer() {
        assert_eq!(
            redact("send Authorization: Bearer abc123 ok"),
            "send Authorization: [redacted]"
        );
        assert_eq!(redact("Cookie: sid=1; a=2"), "Cookie: [redacted]");
        assert_eq!(
            redact("resp Set-Cookie: sid=9; Path=/"),
            "resp Set-Cookie: [redacted]"
        );
        assert_eq!(
            redact("got Bearer zzz999 back"),
            "got Bearer [redacted] back"
        );
    }

    #[test]
    fn redacts_key_values() {
        assert_eq!(redact("apikey=abc123 next"), "apikey=[redacted] next");
        assert_eq!(
            redact("a access_token=t1&refresh_token=t2&x=1"),
            "a access_token=[redacted]&refresh_token=[redacted]&x=1"
        );
        assert_eq!(
            redact("token=\"quoted value\" k=v"),
            "token=\"[redacted]\" k=v"
        );
        assert_eq!(
            redact("{\"key\":\"abc\",\"sig\": \"d\\\"e\",\"n\":1}"),
            "{\"key\":\"[redacted]\",\"sig\": \"[redacted]\",\"n\":1}"
        );
        assert_eq!(redact("signature=AAA"), "signature=[redacted]");
        // similar words are left alone
        assert_eq!(
            redact("monkey=1 tokens=2 keyboard=3"),
            "monkey=1 tokens=2 keyboard=3"
        );
    }

    #[test]
    fn drops_url_queries() {
        assert_eq!(
            redact("fetch https://example.com/a/b?x=1&y=2 done"),
            "fetch https://example.com/a/b done"
        );
        assert_eq!(
            redact("url=\"http://h.test/p?q=1\" ok"),
            "url=\"http://h.test/p\" ok"
        );
        assert_eq!(
            redact("GET https://example.com/a/b ok"),
            "GET https://example.com/a/b ok"
        );
    }

    #[test]
    fn redacts_emails() {
        assert_eq!(
            redact("user jane.doe+x@mail.example.com signed in"),
            "user [redacted] signed in"
        );
        assert_eq!(redact("at sign @ alone and a@b"), "at sign @ alone and a@b");
    }

    #[test]
    fn redacts_the_configured_key() {
        add_secret("not-a-jwt-fake-secret-value");
        assert_eq!(
            redact("using not-a-jwt-fake-secret-value here"),
            "using [redacted] here"
        );
    }

    #[test]
    fn ordinary_lines_pass_unchanged() {
        for l in [
            "core started ms=42",
            "saved queue restored ms=3",
            "plugin host ready: 4 plugins, keyboard layout en-GB",
            "download 12 of 40 done, track=Some Song (Remix) path=/files/a.mp3",
            "INFO serene_downloads::relay: connected host=example.com port=443",
        ] {
            assert_eq!(redact(l), l);
        }
    }

    #[test]
    fn log_lines_are_redacted_on_write_and_multi_line_text_is_split() {
        let dir = tmp("redact");
        let path = dir.join("core-log.txt");
        let log = LogFile::open(&path).unwrap();
        log.line("T", "mail a@b.com\nsecond token=zz");
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "T mail [redacted]\nT second token=[redacted]\n"
        );
        drop(log);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn panic_text_has_message_location_and_backtrace() {
        let t = panic_text("boom", Some("src/x.rs:1:2"), "  0: frame");
        assert!(t.starts_with("PANIC: boom at src/x.rs:1:2\n"));
        assert!(t.ends_with("  0: frame"));
        assert!(panic_text("m", None, "").contains("unknown location"));
    }
}
