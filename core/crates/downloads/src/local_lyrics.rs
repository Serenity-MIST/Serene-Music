//! Lyrics that live next to a song file: a sibling `.lrc` (or `.txt`) and the
//! lyrics tag inside the file (ID3 USLT, Vorbis LYRICS, MP4 lyrics).

use lofty::file::TaggedFileExt;
use lofty::tag::ItemKey;
use std::path::{Path, PathBuf};

/// Lyrics found for a file. `synced` is LRC text; `plain` has no timings.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct LocalLyrics {
    pub synced: Option<String>,
    pub plain: Option<String>,
}

/// Does this text have `[mm:ss` time tags?
fn looks_like_lrc(text: &str) -> bool {
    text.lines().any(|l| {
        let b = l.trim_start().as_bytes();
        b.len() > 4
            && b[0] == b'['
            && b[1].is_ascii_digit()
            && l.contains(':')
            && l.trim_start()[1..].find(']').is_some_and(|e| {
                l.trim_start()[1..=e]
                    .split(':')
                    .next()
                    .is_some_and(|m| !m.is_empty() && m.bytes().all(|c| c.is_ascii_digit()))
            })
    })
}

fn classify(text: String) -> Option<LocalLyrics> {
    let t = text.trim();
    if t.is_empty() {
        return None;
    }
    Some(if looks_like_lrc(t) {
        LocalLyrics {
            synced: Some(t.to_string()),
            plain: None,
        }
    } else {
        LocalLyrics {
            synced: None,
            plain: Some(t.to_string()),
        }
    })
}

/// A device path or `file://` URL as a plain path.
fn plain_path(p: &str) -> Option<PathBuf> {
    if let Some(rest) = p.strip_prefix("file://") {
        let rest = rest.trim_start_matches('/');
        return Some(PathBuf::from(if rest.as_bytes().get(1) == Some(&b':') {
            rest.to_string()
        } else {
            format!("/{rest}")
        }));
    }
    if p.contains("://") {
        return None; // content:// and the like can't be read as files
    }
    Some(PathBuf::from(p))
}

/// The `.lrc` path that belongs to an audio file.
pub fn sidecar_path(audio: &Path) -> PathBuf {
    audio.with_extension("lrc")
}

/// Lyrics of a local or downloaded file: sibling `.lrc` first, then the
/// lyrics tag. None when there are none (or the path can't be read).
pub fn read_local_lyrics(audio_path: &str) -> Option<LocalLyrics> {
    let audio = plain_path(audio_path)?;
    for ext in ["lrc", "txt"] {
        if let Ok(text) = std::fs::read_to_string(audio.with_extension(ext)) {
            if let Some(l) = classify(text) {
                return Some(l);
            }
        }
    }
    let tagged = lofty::read_from_path(&audio).ok()?;
    for tag in tagged.tags() {
        if let Some(text) = tag.get_string(&ItemKey::Lyrics) {
            if let Some(l) = classify(text.to_string()) {
                return Some(l);
            }
        }
    }
    None
}

/// Save lyrics next to a downloaded file (`song.lrc`) so they show offline.
/// `text` is LRC when synced, plain lines otherwise. Returns false when it
/// could not be written (read-only folder, not a file path).
pub fn write_sidecar(audio_path: &str, text: &str) -> bool {
    let Some(audio) = plain_path(audio_path) else {
        return false;
    };
    std::fs::write(sidecar_path(&audio), text).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn dir(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("serene-lyr-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn sibling_lrc_is_read_as_synced_and_txt_as_plain() {
        let d = dir("a");
        let song = d.join("a.mp3");
        std::fs::write(&song, b"not audio").unwrap();
        std::fs::write(d.join("a.lrc"), "[00:01.00]Hello\n[00:02.00]World").unwrap();
        let l = read_local_lyrics(song.to_str().unwrap()).unwrap();
        assert!(l.synced.unwrap().contains("[00:01.00]Hello"));
        let song2 = d.join("b.mp3");
        std::fs::write(&song2, b"x").unwrap();
        std::fs::write(d.join("b.txt"), "just words\nmore words").unwrap();
        let l2 = read_local_lyrics(song2.to_str().unwrap()).unwrap();
        assert_eq!(l2.plain.as_deref(), Some("just words\nmore words"));
        assert!(l2.synced.is_none());
    }

    #[test]
    fn nothing_found_and_unreadable_paths_are_none() {
        let d = dir("b");
        let song = d.join("c.mp3");
        std::fs::write(&song, b"x").unwrap();
        assert!(read_local_lyrics(song.to_str().unwrap()).is_none());
        assert!(read_local_lyrics("content://media/1").is_none());
    }

    #[test]
    fn written_sidecar_is_read_back() {
        let d = dir("c");
        let song = d.join("d.m4a");
        std::fs::write(&song, b"x").unwrap();
        assert!(write_sidecar(song.to_str().unwrap(), "[00:05.00]Line"));
        let url = format!("file://{}", song.to_str().unwrap().replace('\\', "/"));
        let l = read_local_lyrics(&url).unwrap();
        assert!(l.synced.is_some());
    }
}
