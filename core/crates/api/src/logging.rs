//! The core's log lines (info and up) on Android: to logcat (tag "serene")
//! and to `<data_dir>/core-log.txt`, because some phones (Honor, Huawei)
//! hide app lines from logcat. Read the file with
//! `adb exec-out run-as <app id> cat files/core-log.txt`. It is cut back
//! when it passes 1 MB. Elsewhere (tests, CLI) nothing is set up here.

/// The log file, opened once and kept open: one line per write, flushed on
/// each line so nothing is lost if the app dies.
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) struct LogFile {
    out: std::sync::Mutex<std::io::BufWriter<std::fs::File>>,
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
impl LogFile {
    /// Open `path` for appending (created if missing).
    pub(crate) fn open(path: &std::path::Path) -> std::io::Result<Self> {
        let f = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(path)?;
        Ok(LogFile {
            out: std::sync::Mutex::new(std::io::BufWriter::new(f)),
        })
    }

    /// Append `<stamp> <text>` and flush.
    pub(crate) fn line(&self, stamp: &str, text: &str) {
        use std::io::Write;
        if let Ok(mut w) = self.out.lock() {
            let _ = writeln!(w, "{stamp} {text}");
            let _ = w.flush();
        }
    }
}

#[cfg(target_os = "android")]
mod android {
    use std::ffi::CString;
    use std::io::{self, Write};
    use std::os::raw::c_char;
    use std::sync::OnceLock;

    #[link(name = "log")]
    unsafe extern "C" {
        fn __android_log_write(prio: i32, tag: *const c_char, text: *const c_char) -> i32;
    }

    pub(super) static FILE: OnceLock<super::LogFile> = OnceLock::new();

    /// One formatted log line per write.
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
                if let Some(file) = FILE.get() {
                    let stamp = chrono::Local::now().format("%H:%M:%S%.3f").to_string();
                    file.line(&stamp, text);
                }
            }
            Ok(buf.len())
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }
}

/// The log is cut back when it passes this size.
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
const MAX_LOG_BYTES: u64 = 1_000_000;

/// Delete the log if it is over `max` bytes. Called only from `init`, before
/// the file is opened for appending; the app side appends line by line and
/// never trims.
#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn trim_if_large(path: &std::path::Path, max: u64) {
    if std::fs::metadata(path).is_ok_and(|m| m.len() > max) {
        let _ = std::fs::remove_file(path);
    }
}

/// Send the core's logs to logcat and a file in `data_dir` (Android only; once).
pub(crate) fn init(data_dir: &str) {
    #[cfg(target_os = "android")]
    {
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| {
            let path = std::path::Path::new(data_dir).join("core-log.txt");
            trim_if_large(&path, MAX_LOG_BYTES);
            if let Ok(file) = LogFile::open(&path) {
                let _ = android::FILE.set(file);
            }
            let filter = tracing_subscriber::EnvFilter::new("info,rquickjs=warn");
            let _ = tracing_subscriber::fmt()
                .with_env_filter(filter)
                .with_ansi(false)
                .without_time()
                .with_target(false)
                .with_writer(|| android::Logcat)
                .try_init();
        });
    }
    #[cfg(not(target_os = "android"))]
    let _ = data_dir;
}

#[cfg(test)]
mod tests {
    use super::{LogFile, trim_if_large};

    #[test]
    fn trim_only_removes_a_file_over_the_limit_and_appends_after() {
        let dir = std::env::temp_dir().join(format!("serene-trim-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("core-log.txt");
        std::fs::write(
            &path,
            "app line
",
        )
        .unwrap();
        trim_if_large(&path, 100);
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "app line
"
        );
        std::fs::write(&path, "x".repeat(200)).unwrap();
        trim_if_large(&path, 100);
        assert!(!path.exists());
        // A line the app wrote first is kept when the core opens afterwards.
        std::fs::write(
            &path,
            "app line
",
        )
        .unwrap();
        let log = LogFile::open(&path).unwrap();
        log.line("1", "core");
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "app line
1 core
"
        );
        drop(log);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn lines_are_on_disk_at_once_in_the_same_format() {
        let dir = std::env::temp_dir().join(format!("serene-log-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("core-log.txt");
        let _ = std::fs::remove_file(&path);
        let log = LogFile::open(&path).unwrap();
        log.line("12:00:00.001", "core started ms=5");
        // Flushed per line: readable while the file is still open.
        assert_eq!(
            std::fs::read_to_string(&path).unwrap(),
            "12:00:00.001 core started ms=5\n"
        );
        log.line("12:00:00.002", "plugins ready");
        // A second open appends rather than truncating.
        let again = LogFile::open(&path).unwrap();
        again.line("12:00:01.000", "next run");
        let text = std::fs::read_to_string(&path).unwrap();
        assert_eq!(text.lines().count(), 3);
        assert!(text.ends_with("12:00:01.000 next run\n"));
        drop((log, again));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
