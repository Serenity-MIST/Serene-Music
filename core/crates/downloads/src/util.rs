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

/// Makes sure a finished file is really on the disk before the library calls it
/// saved: if the power goes, the song is whole or fetched again, never an empty
/// file marked as done. Some disks can't do this; the song is kept all the same.
pub(crate) async fn settle_on_disk(path: &Path) {
    // Windows only does this for a file that may be written to.
    let done = async {
        let file = tokio::fs::OpenOptions::new().write(true).open(path).await?;
        file.sync_all().await
    };
    if let Err(e) = done.await {
        tracing::warn!("could not make sure a song is on the disk: {e}");
    }
}

/// The rest of `text` after `prefix`, whatever its capitals: servers and players
/// write "bytes" as they like.
pub(crate) fn after_prefix<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    let head = text.get(..prefix.len())?;
    head.eq_ignore_ascii_case(prefix)
        .then(|| &text[prefix.len()..])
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

/// The other way round; plain bytes for an unknown one.
pub(crate) fn content_type_for_ext(ext: &str) -> &'static str {
    match ext {
        "mp3" => "audio/mpeg",
        "m4a" => "audio/mp4",
        "aac" => "audio/aac",
        "flac" => "audio/flac",
        "ogg" => "audio/ogg",
        "opus" => "audio/opus",
        "wav" => "audio/wav",
        "webm" => "audio/webm",
        _ => "application/octet-stream",
    }
}

/// The real container of an audio file, from its first bytes. `None` when the
/// bytes are not a format we know (or the file can't be read).
pub(crate) fn sniff_ext(path: &Path) -> Option<&'static str> {
    use std::io::Read;
    let mut buf = [0u8; 64];
    let mut f = std::fs::File::open(path).ok()?;
    let mut n = 0;
    while n < buf.len() {
        match f.read(&mut buf[n..]) {
            Ok(0) => break,
            Ok(k) => n += k,
            Err(_) => return None,
        }
    }
    sniff_bytes(&buf[..n])
}

/// [`sniff_ext`] on the first bytes themselves.
pub(crate) fn sniff_bytes(b: &[u8]) -> Option<&'static str> {
    if b.starts_with(b"ID3") {
        return Some("mp3");
    }
    if b.starts_with(b"fLaC") {
        return Some("flac");
    }
    if b.starts_with(&[0x1A, 0x45, 0xDF, 0xA3]) {
        return Some("webm");
    }
    if b.starts_with(b"OggS") {
        return Some(if b.windows(8).any(|w| w == b"OpusHead") {
            "opus"
        } else {
            "ogg"
        });
    }
    if b.len() >= 12 && &b[..4] == b"RIFF" && &b[8..12] == b"WAVE" {
        return Some("wav");
    }
    if b.len() >= 8 && &b[4..8] == b"ftyp" {
        return Some("m4a");
    }
    if b.len() >= 2 && b[0] == 0xFF && (b[1] & 0xE0) == 0xE0 {
        // Layer bits 00 are ADTS (AAC); anything else is MPEG audio.
        return Some(if (b[1] >> 1) & 0x03 == 0 {
            "aac"
        } else {
            "mp3"
        });
    }
    None
}

/// What a file is when it is plainly not audio (a web page, JSON, a playlist),
/// read from its first bytes. `None` for anything else, including unknown binary.
pub(crate) fn not_audio_kind(path: &Path) -> Option<&'static str> {
    use std::io::Read;
    let mut buf = [0u8; 128];
    let n = std::fs::File::open(path).ok()?.read(&mut buf).ok()?;
    not_audio_bytes(&buf[..n])
}

pub(crate) fn not_audio_bytes(b: &[u8]) -> Option<&'static str> {
    let b = b.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(b);
    let start = b.iter().position(|c| !c.is_ascii_whitespace())?;
    let lower: Vec<u8> = b[start..]
        .iter()
        .take(16)
        .map(u8::to_ascii_lowercase)
        .collect();
    if lower.starts_with(b"<!doctype") || lower.starts_with(b"<html") {
        Some("a web page")
    } else if lower.starts_with(b"<") {
        Some("an XML or web file")
    } else if lower.starts_with(b"{") || lower.starts_with(b"[{") || lower.starts_with(b"[\"") {
        Some("a JSON file")
    } else if lower.starts_with(b"#extm3u") {
        Some("a playlist")
    } else {
        None
    }
}

/// True when two extensions mean the same container (`ogg`/`opus`, `m4a`/`mp4`).
pub(crate) fn same_container(a: &str, b: &str) -> bool {
    let norm = |e: &str| match e.to_ascii_lowercase().as_str() {
        "opus" | "ogg" | "oga" => "ogg".to_string(),
        "m4a" | "mp4" | "m4b" => "m4a".to_string(),
        "mp3" | "mpga" => "mp3".to_string(),
        o => o.to_string(),
    };
    norm(a) == norm(b)
}

/// Stream format of a file extension (for the row's `format`).
pub(crate) fn format_for_ext(ext: &str) -> Option<StreamFormat> {
    Some(match ext {
        "mp3" => StreamFormat::Mp3,
        "aac" => StreamFormat::Aac,
        "m4a" => StreamFormat::M4a,
        "opus" => StreamFormat::Opus,
        "ogg" => StreamFormat::Ogg,
        "flac" => StreamFormat::Flac,
        "wav" => StreamFormat::Wav,
        "webm" => StreamFormat::Webm,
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

#[cfg(test)]
mod tests {
    use super::*;

    fn sniff(b: &[u8]) -> Option<&'static str> {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("x.bin");
        std::fs::write(&p, b).unwrap();
        sniff_ext(&p)
    }

    #[test]
    fn sniff_ext_knows_each_magic() {
        assert_eq!(sniff(b"ID3\x04\x00\x00\x00\x00\x00\x00rest"), Some("mp3"));
        assert_eq!(sniff(&[0xFF, 0xFB, 0x90, 0x00, 0, 0, 0, 0]), Some("mp3"));
        assert_eq!(sniff(&[0xFF, 0xF1, 0x50, 0x80, 0, 0, 0, 0]), Some("aac"));
        assert_eq!(sniff(b"\x00\x00\x00\x20ftypM4A \x00\x00"), Some("m4a"));
        let mut opus = b"OggS\x00\x02".to_vec();
        opus.extend([0u8; 22]);
        opus.extend(b"\x01\x13OpusHead\x01\x02");
        assert_eq!(sniff(&opus), Some("opus"));
        assert_eq!(
            sniff(b"OggS\x00\x02\x00\x00\x00\x00\x00\x00\x00\x00\x01vorbis"),
            Some("ogg")
        );
        assert_eq!(sniff(b"fLaC\x00\x00\x00\x22"), Some("flac"));
        assert_eq!(sniff(b"RIFF\x24\x00\x00\x00WAVEfmt "), Some("wav"));
        assert_eq!(
            sniff(&[0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x86, 0x81]),
            Some("webm")
        );
        assert_eq!(sniff(&[0, 1, 2, 3, 4, 5, 6, 7]), None);
        assert_eq!(sniff(b""), None);
        assert_eq!(sniff_ext(Path::new("/no/such/file")), None);
    }

    #[test]
    fn text_is_not_audio_but_unknown_binary_is_left_alone() {
        assert_eq!(
            not_audio_bytes(b"  <!DOCTYPE html><html>"),
            Some("a web page")
        );
        assert_eq!(not_audio_bytes(b"{\"error\":\"x\"}"), Some("a JSON file"));
        assert_eq!(not_audio_bytes(b"#EXTM3U\n#EXT-X"), Some("a playlist"));
        assert_eq!(not_audio_bytes(&[0, 1, 2, 3]), None);
        assert_eq!(not_audio_bytes(b""), None);
        assert_eq!(not_audio_bytes(&[0xFF, 0xFB, 0x90]), None);
    }

    #[test]
    fn ogg_and_opus_are_the_same_container() {
        assert!(same_container("ogg", "opus"));
        assert!(same_container("M4A", "mp4"));
        assert!(!same_container("m4a", "webm"));
    }

    #[test]
    fn a_unit_is_known_whatever_its_capitals() {
        assert_eq!(after_prefix("bytes 5-9/10", "bytes "), Some("5-9/10"));
        assert_eq!(after_prefix("Bytes=5-", "bytes="), Some("5-"));
        assert_eq!(after_prefix("byt", "bytes="), None);
        assert_eq!(after_prefix("ééé", "bytes"), None);
        assert_eq!(after_prefix("items=5-", "bytes="), None);
    }

    #[tokio::test]
    async fn settling_keeps_the_song_and_a_missing_one_is_no_trouble() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("song.part");
        std::fs::write(&path, b"music").unwrap();
        settle_on_disk(&path).await;
        assert_eq!(std::fs::read(&path).unwrap(), b"music");
        settle_on_disk(&dir.path().join("none")).await;
    }
}
