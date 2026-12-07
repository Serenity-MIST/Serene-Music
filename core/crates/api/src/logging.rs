//! The core's log lines (info and up) on Android: to logcat (tag "serene")
//! and to `<data_dir>/core-log.txt`, because some phones (Honor, Huawei)
//! hide app lines from logcat. Read the file with
//! `adb exec-out run-as <app id> cat files/core-log.txt`. It is cut back
//! when it passes 1 MB. Elsewhere (tests, CLI) nothing is set up here.

#[cfg(target_os = "android")]
mod android {
    use std::ffi::CString;
    use std::io::{self, Write};
    use std::os::raw::c_char;
    use std::path::PathBuf;
    use std::sync::OnceLock;

    #[link(name = "log")]
    unsafe extern "C" {
        fn __android_log_write(prio: i32, tag: *const c_char, text: *const c_char) -> i32;
    }

    pub(super) static FILE: OnceLock<PathBuf> = OnceLock::new();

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
                if let Some(path) = FILE.get() {
                    let stamp = chrono::Local::now().format("%H:%M:%S%.3f");
                    if let Ok(mut f) = std::fs::OpenOptions::new()
                        .create(true)
                        .append(true)
                        .open(path)
                    {
                        let _ = writeln!(f, "{stamp} {text}");
                    }
                }
            }
            Ok(buf.len())
        }

        fn flush(&mut self) -> io::Result<()> {
            Ok(())
        }
    }
}

/// Send the core's logs to logcat and a file in `data_dir` (Android only; once).
pub(crate) fn init(data_dir: &str) {
    #[cfg(target_os = "android")]
    {
        static ONCE: std::sync::Once = std::sync::Once::new();
        ONCE.call_once(|| {
            let path = std::path::Path::new(data_dir).join("core-log.txt");
            if std::fs::metadata(&path).is_ok_and(|m| m.len() > 1_000_000) {
                let _ = std::fs::remove_file(&path);
            }
            let _ = android::FILE.set(path);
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
