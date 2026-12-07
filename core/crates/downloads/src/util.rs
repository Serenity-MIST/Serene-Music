//! Small shared helpers.

use serene_types::{StreamFormat, UnixMs};
use std::path::Path;

/// `file://` URL of a path (`file:///C:/...` on Windows). Relative paths are
/// made absolute first.
pub(crate) fn file_url(path: &Path) -> String {
    let abs = std::path::absolute(path).unwrap_or_else(|_| path.to_path_buf());
    match reqwest::Url::from_file_path(&abs) {
        Ok(u) => u.to_string(),
        Err(()) => format!(
            "file://{}",
            abs.to_string_lossy()
                .replace(std::path::MAIN_SEPARATOR, "/")
        ),
    }
}

/// "YYYY-MM" of now, UTC.
pub(crate) fn current_month() -> String {
    chrono::Utc::now().format("%Y-%m").to_string()
}

/// File extension for a stream format.
pub(crate) fn ext_for_format(f: StreamFormat) -> Option<&'static str> {
    Some(match f {
        StreamFormat::Mp3 => "mp3",
        StreamFormat::Aac => "aac",
        StreamFormat::M4a => "m4a",
        StreamFormat::Opus => "opus",
        StreamFormat::Ogg => "ogg",
        StreamFormat::Flac => "flac",
        StreamFormat::Wav => "wav",
        StreamFormat::Webm => "webm",
        // Playlists, not audio files.
        StreamFormat::Hls | StreamFormat::Dash => return None,
    })
}

/// File extension from a content-type header value.
pub(crate) fn ext_for_content_type(ct: &str) -> Option<&'static str> {
    let ct = ct
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    Some(match ct.as_str() {
        "audio/mpeg" | "audio/mp3" => "mp3",
        "audio/mp4" | "audio/x-m4a" | "audio/m4a" => "m4a",
        "audio/aac" | "audio/aacp" => "aac",
        "audio/flac" | "audio/x-flac" => "flac",
        "audio/ogg" | "application/ogg" => "ogg",
        "audio/opus" => "opus",
        "audio/wav" | "audio/x-wav" | "audio/wave" => "wav",
        "audio/webm" | "video/webm" => "webm",
        _ => return None,
    })
}

/// Modified time of a file in unix ms.
pub(crate) fn mtime_ms(meta: &std::fs::Metadata) -> UnixMs {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// Lower-case, strip accents we care about, collapse punctuation (name matching).
pub(crate) fn normalise(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars().flat_map(|c| c.to_lowercase()) {
        out.push(if c.is_alphanumeric() { c } else { ' ' });
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}
