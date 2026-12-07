//! Checks on repo.json and plugin paths. Everything fails with `InvalidInput`.

use serene_types::{RepoIndex, Result, SereneError};
use std::collections::HashSet;

fn bad(msg: impl Into<String>) -> SereneError {
    SereneError::InvalidInput(msg.into())
}

/// A relative path with `/` separators: no empty/`.`/`..` segments, no
/// backslash, no leading `/`, no drive colon, no control characters.
pub fn is_safe_rel_path(p: &str) -> bool {
    !p.is_empty()
        && !p.starts_with('/')
        && !p.contains('\\')
        && !p.contains(':')
        && !p.chars().any(|c| c.is_control())
        && p.split('/').all(|s| !s.is_empty() && s != "." && s != "..")
}

/// A plugin id usable as a folder name: letters, digits, `.`, `-`, `_`;
/// must not start with `.`.
pub fn is_safe_plugin_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 100
        && !id.starts_with('.')
        && id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
}

pub fn is_sha256_hex(s: &str) -> bool {
    s.len() == 64 && s.chars().all(|c| matches!(c, '0'..='9' | 'a'..='f'))
}

pub fn is_semver(v: &str) -> bool {
    semver::Version::parse(v).is_ok()
}

/// True when `candidate` is a higher semver than `current` (unparsable: false).
pub fn is_newer(candidate: &str, current: &str) -> bool {
    match (
        semver::Version::parse(candidate),
        semver::Version::parse(current),
    ) {
        (Ok(a), Ok(b)) => a > b,
        _ => false,
    }
}

pub fn validate_index(index: &RepoIndex, max_file_bytes: u64) -> Result<()> {
    if index.schema_version != 1 {
        return Err(bad(format!(
            "repo schemaVersion {} is not supported",
            index.schema_version
        )));
    }
    if index.name.trim().is_empty() {
        return Err(bad("repo has no name"));
    }
    let mut ids = HashSet::new();
    for e in &index.plugins {
        if !is_safe_plugin_id(&e.id) {
            return Err(bad(format!("bad plugin id {:?}", e.id)));
        }
        if !ids.insert(e.id.as_str()) {
            return Err(bad(format!("plugin {} is listed twice", e.id)));
        }
        if !is_semver(&e.version) {
            return Err(bad(format!("{} has a bad version {:?}", e.id, e.version)));
        }
        if !is_safe_rel_path(&e.path) {
            return Err(bad(format!("{} has a bad path {:?}", e.id, e.path)));
        }
        if e.files.is_empty() {
            return Err(bad(format!("{} lists no files", e.id)));
        }
        let mut paths = HashSet::new();
        for f in &e.files {
            if !is_safe_rel_path(&f.path) {
                return Err(bad(format!("{} has a bad file path {:?}", e.id, f.path)));
            }
            if !paths.insert(f.path.as_str()) {
                return Err(bad(format!("{} lists {} twice", e.id, f.path)));
            }
            if !is_sha256_hex(&f.sha256) {
                return Err(bad(format!("{}/{} has a bad sha256", e.id, f.path)));
            }
            if f.size > max_file_bytes {
                return Err(bad(format!("{}/{} is too large", e.id, f.path)));
            }
        }
    }
    Ok(())
}
