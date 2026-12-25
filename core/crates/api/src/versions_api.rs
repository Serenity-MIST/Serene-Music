//! Other versions of a song (remixes, live, covers...) and song credits.

use crate::models::{Credit, TrackVersion, VersionKind};
use crate::state;
use serene_types as st;
use std::collections::HashSet;
use std::time::Duration;

/// How long one provider search may take before it is skipped.
const SEARCH_TIMEOUT: Duration = Duration::from_secs(15);

/// Words added to "<artist> <title>" (the empty one finds covers and plain copies).
const VARIANT_WORDS: &[&str] = &[
    "", "remix", "live", "slowed", "sped up", "cover", "acoustic",
];

/// Other versions of a song: remixes, live takes, slowed and sped-up edits,
/// covers and acoustic versions. The enabled source plugins are asked first
/// (title, artist, length, `versions: true`); only when they find nothing
/// are plain "<artist> <title> <word>" searches used. Every result is added
/// to the library (like search results) so it can be played. The song itself
/// and other copies of the same recording are left out. Offline or with no
/// source it returns an empty list. Grouped by kind. `limit` 0 = 20.
/// Used by: song menu "Other versions", Now playing.
pub async fn other_versions(track_id: String, limit: u32) -> anyhow::Result<Vec<TrackVersion>> {
    let s = state::services_with_plugins().await?;
    versions_for(&s, &track_id, limit).await
}

pub(crate) async fn versions_for(
    s: &serene_types::traits::Services,
    track_id: &str,
    limit: u32,
) -> anyhow::Result<Vec<TrackVersion>> {
    let limit = if limit == 0 { 20 } else { limit as usize };
    let id = st::SereneId::from(track_id);
    let Some(original) = s.catalog.track(&id).await? else {
        anyhow::bail!("not found: song {track_id}");
    };
    let base = base_title(&original.title);
    let artist = original
        .artists
        .first()
        .map(|a| a.name.clone())
        .unwrap_or_else(|| original.artist_display.clone());
    let direct = source_versions(s, &original, &artist, limit).await;
    let mut out = pick_versions(&original, direct);
    if out.is_empty() {
        out = search_versions(s, &original, &artist, &base).await;
    }
    out.sort_by_key(|v| kind_rank(v.1));
    out.truncate(limit);
    Ok(out
        .into_iter()
        .map(|(t, k)| TrackVersion {
            track: t.into(),
            version_kind: k,
        })
        .collect())
}

/// The query sent to source plugins for other versions of `original`.
pub(crate) fn versions_query(
    original: &st::Track,
    artist: &str,
    limit: usize,
) -> st::ProviderSearchQuery {
    st::ProviderSearchQuery {
        title: Some(original.title.clone()),
        artist: Some(artist.to_string()),
        duration_ms: original.duration_ms,
        versions: Some(true),
        types: vec![st::ProviderSearchType::Track],
        limit: Some(limit.clamp(1, 50) as u32),
        ..Default::default()
    }
}

/// Ask the enabled source plugins for other versions; results are added to
/// the library. A plugin that fails or times out is skipped.
async fn source_versions(
    s: &serene_types::traits::Services,
    original: &st::Track,
    artist: &str,
    limit: usize,
) -> Vec<st::Track> {
    let installed = s.plugin_store.plugins().await.unwrap_or_default();
    let ids: Vec<String> = installed
        .iter()
        .filter(|p| {
            p.enabled
                && p.manifest.is_kind(st::PluginKind::Source)
                && p.manifest.provides(st::PluginFunction::Search)
        })
        .map(|p| p.manifest.id.clone())
        .collect();
    if ids.is_empty() {
        return Vec::new();
    }
    let q = versions_query(original, artist, limit);
    let results =
        match tokio::time::timeout(SEARCH_TIMEOUT, s.sources.search_all(&q, Some(ids))).await {
            Ok(Ok(r)) => r,
            _ => return Vec::new(),
        };
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for (plugin, res) in results {
        let Ok(res) = res else { continue };
        for t in res.tracks {
            let item = st::ProviderTrackRef {
                plugin_id: plugin.clone(),
                track: t,
            };
            match s.catalog.ingest_track(&item).await {
                Ok(tr) => {
                    if seen.insert(tr.id.0.clone()) {
                        out.push(tr);
                    }
                }
                Err(e) => tracing::warn!(error = %e, "version skipped"),
            }
        }
    }
    out
}

/// Fallback: plain multi-word searches across everything.
async fn search_versions(
    s: &serene_types::traits::Services,
    original: &st::Track,
    artist: &str,
    base: &str,
) -> Vec<(st::Track, VersionKind)> {
    let searches = VARIANT_WORDS.iter().map(|word| {
        let q = format!("{artist} {base} {word}").trim().to_string();
        let catalog = s.catalog.clone();
        async move {
            let r = tokio::time::timeout(
                SEARCH_TIMEOUT,
                catalog.search(&q, &[st::SearchKind::Track], 12),
            )
            .await;
            match r {
                Ok(Ok(found)) => found.tracks,
                Ok(Err(e)) => {
                    tracing::warn!(error = %e, query = %q, "version search failed");
                    Vec::new()
                }
                Err(_) => Vec::new(),
            }
        }
    });
    let batches = futures::future::join_all(searches).await;
    let mut found: Vec<st::Track> = batches.into_iter().flatten().collect();
    let mut seen = HashSet::new();
    found.retain(|t| seen.insert(t.id.0.clone()));
    pick_versions(original, found)
}

/// From search results, the ones that are another version of `original`, with
/// their kind. Pure, so it is unit-tested.
pub(crate) fn pick_versions(
    original: &st::Track,
    found: Vec<st::Track>,
) -> Vec<(st::Track, VersionKind)> {
    let base = base_title(&original.title);
    let full = normalise(&original.title);
    let main = main_artist(original);
    found
        .into_iter()
        .filter_map(|t| {
            if t.id == original.id {
                return None;
            }
            let their_base = base_title(&t.title);
            if base.is_empty() || !format!(" {their_base} ").contains(&format!(" {base} ")) {
                return None;
            }
            let same_artist = main_artist(&t) == main;
            let same_isrc = matches!((&t.isrc, &original.isrc), (Some(a), Some(b)) if a == b);
            let mut kind = kind_from_title(&t.title);
            if kind == VersionKind::Other {
                // Same recording: same artist, same title (or same ISRC).
                if same_isrc || (same_artist && normalise(&t.title) == full) {
                    return None;
                }
                // Only the name of another song holds this one ("Someone" or
                // "One Dance" for "One").
                if their_base != base {
                    return None;
                }
                if !same_artist {
                    kind = VersionKind::Cover;
                }
            }
            Some((t, kind))
        })
        .collect()
}

fn main_artist(t: &st::Track) -> String {
    let name = t
        .artists
        .first()
        .map(|a| a.name.as_str())
        .unwrap_or(t.artist_display.as_str());
    normalise(name)
}

/// What kind of version a title says it is. Words count when they sit in
/// brackets or after " - " ("Song (Live)", "Song - Acoustic"); the strong
/// ones (remix, slowed, sped up) also count anywhere in the title.
pub(crate) fn kind_from_title(title: &str) -> VersionKind {
    let extra = format!(" {} ", normalise(&extras(title)));
    let whole = format!(" {} ", normalise(title));
    let has = |t: &str, w: &str| t.contains(&format!(" {w} "));
    let strong = |w: &str| has(&whole, w);
    let weak = |w: &str| has(&extra, w);
    if strong("remix") || strong("rmx") || strong("bootleg") || weak("remixed") || weak("flip") {
        VersionKind::Remix
    } else if strong("slowed") {
        VersionKind::Slowed
    } else if strong("sped up") || strong("speed up") || strong("nightcore") {
        VersionKind::SpedUp
    } else if weak("live") || weak("concert") {
        VersionKind::Live
    } else if weak("acoustic") || weak("unplugged") {
        VersionKind::Acoustic
    } else if weak("cover") {
        VersionKind::Cover
    } else {
        VersionKind::Other
    }
}

/// Bracketed parts and the part after " - ", joined by spaces.
fn extras(title: &str) -> String {
    let mut depth = 0u32;
    let mut out = String::new();
    let mut plain = String::new();
    for c in title.chars() {
        match c {
            '(' | '[' | '{' => {
                depth += 1;
                out.push(' ');
            }
            ')' | ']' | '}' => depth = depth.saturating_sub(1),
            _ if depth > 0 => out.push(c),
            _ => plain.push(c),
        }
    }
    if let Some((_, rest)) = plain.split_once(" - ") {
        out.push(' ');
        out.push_str(rest);
    }
    out
}

fn kind_rank(k: VersionKind) -> u8 {
    match k {
        VersionKind::Remix => 0,
        VersionKind::Live => 1,
        VersionKind::Acoustic => 2,
        VersionKind::Slowed => 3,
        VersionKind::SpedUp => 4,
        VersionKind::Cover => 5,
        VersionKind::Other => 6,
    }
}

/// Lower case letters and digits, single spaces.
fn normalise(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut space = true;
    for c in s.chars() {
        if c.is_alphanumeric() {
            out.extend(c.to_lowercase());
            space = false;
        } else if !space {
            out.push(' ');
            space = true;
        }
    }
    out.trim().to_string()
}

/// The title without brackets and " - suffix" parts: "Song (Remix)" -> "song".
fn base_title(title: &str) -> String {
    let mut depth = 0u32;
    let mut kept = String::new();
    for c in title.chars() {
        match c {
            '(' | '[' | '{' => depth += 1,
            ')' | ']' | '}' => depth = depth.saturating_sub(1),
            _ if depth == 0 => kept.push(c),
            _ => {}
        }
    }
    let head = kept.split(" - ").next().unwrap_or(&kept);
    let n = normalise(head);
    if n.is_empty() { normalise(title) } else { n }
}

/// Credits of a song (writers, producers, performers...). Reads what's
/// stored; if there are none yet, asks the metadata providers once. If they
/// know nothing either, the song's artists are returned as performers.
/// Used by: song credits sheet.
pub async fn track_credits(track_id: String) -> anyhow::Result<Vec<Credit>> {
    let s = state::services()?;
    let id = st::SereneId::from(track_id.as_str());
    let Some(mut track) = s.catalog.track(&id).await? else {
        anyhow::bail!("not found: song {track_id}");
    };
    if track.credits.is_empty() {
        match tokio::time::timeout(SEARCH_TIMEOUT, s.catalog.enrich_track(&id)).await {
            Ok(Ok(t)) => track = t,
            Ok(Err(e)) => tracing::warn!(error = %e, "could not look up credits"),
            Err(_) => tracing::warn!("looking up credits timed out"),
        }
    }
    Ok(credits_of(track))
}

pub(crate) fn credits_of(track: st::Track) -> Vec<Credit> {
    if !track.credits.is_empty() {
        return crate::convert::vec(track.credits);
    }
    track
        .artists
        .into_iter()
        .map(|a| Credit {
            person_id: crate::convert::person_id(&a.name, None),
            name: a.name,
            role: if a.featured { "featured" } else { "performer" }.into(),
            detail: None,
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn track(id: &str, title: &str, artist: &str) -> st::Track {
        st::Track {
            id: st::SereneId::from(id),
            title: title.into(),
            artist_display: artist.into(),
            artists: vec![st::ArtistCredit {
                artist_id: st::SereneId::from(format!("a-{artist}").as_str()),
                name: artist.into(),
                featured: false,
            }],
            ..Default::default()
        }
    }

    #[test]
    fn kinds_come_from_the_title() {
        use VersionKind::*;
        let k = kind_from_title;
        assert_eq!(k("Song (Night Remix)"), Remix);
        assert_eq!(k("Song - Live at Wembley"), Live);
        assert_eq!(k("Song [Live]"), Live);
        assert_eq!(k("Song (slowed + reverb)"), Slowed);
        assert_eq!(k("Song (Sped Up)"), SpedUp);
        assert_eq!(k("Song nightcore"), SpedUp);
        assert_eq!(k("Song (Acoustic Version)"), Acoustic);
        assert_eq!(k("Song (cover)"), Cover);
        assert_eq!(k("Song"), Other);
        // a title word on its own is not a version
        assert_eq!(k("Live Forever"), Other);
        assert_eq!(k("Slow Dancing"), Other);
    }

    #[test]
    fn base_title_drops_brackets_and_suffixes() {
        assert_eq!(base_title("Song (Remix)"), "song");
        assert_eq!(base_title("Song - Radio Edit"), "song");
        assert_eq!(base_title("Don't Stop [Live]"), "don t stop");
        assert_eq!(base_title("(Intro)"), "intro");
    }

    #[test]
    fn picks_only_other_versions() {
        let orig = track("o", "Neon Rain", "Nova");
        let found = vec![
            track("o", "Neon Rain", "Nova"),                 // itself
            track("1", "Neon Rain (Club Remix)", "DJ Wave"), // remix
            track("2", "Neon Rain - Live", "Nova"),          // live
            track("3", "Neon Rain", "Nova"),                 // same recording, other copy
            track("4", "Neon Rain", "Someone Else"),         // cover by title+artist
            track("5", "Totally Different Song", "Nova"),    // unrelated
            track("6", "Neon Rain (2011 Remaster)", "Nova"), // other
        ];
        let got = pick_versions(&orig, found);
        let kinds: Vec<(String, VersionKind)> =
            got.iter().map(|(t, k)| (t.id.0.clone(), *k)).collect();
        assert_eq!(
            kinds,
            vec![
                ("1".to_string(), VersionKind::Remix),
                ("2".to_string(), VersionKind::Live),
                ("4".to_string(), VersionKind::Cover),
                ("6".to_string(), VersionKind::Other),
            ]
        );
    }

    #[test]
    fn a_short_title_is_not_found_inside_other_words() {
        let orig = track("o", "One", "Nova");
        let found = vec![
            track("1", "Someone", "Nova"),
            track("2", "Someone (Live)", "Nova"),
            track("3", "One Dance", "Nova"),
            track("4", "One (Live)", "Nova"),
            track("5", "One", "Another"),
        ];
        let got: Vec<String> = pick_versions(&orig, found)
            .into_iter()
            .map(|(t, _)| t.id.0)
            .collect();
        assert_eq!(got, ["4", "5"]);
    }

    #[test]
    fn same_isrc_is_the_same_recording() {
        let mut orig = track("o", "Neon Rain", "Nova");
        orig.isrc = Some("GBAAA2600001".into());
        let mut dup = track("d", "Neon Rain (Album Version)", "Nova");
        dup.isrc = Some("GBAAA2600001".into());
        assert!(pick_versions(&orig, vec![dup]).is_empty());
    }

    #[test]
    fn credits_fall_back_to_artists() {
        let mut t = track("o", "Neon Rain", "Nova");
        t.artists.push(st::ArtistCredit {
            artist_id: st::SereneId::from("a2"),
            name: "Guest".into(),
            featured: true,
        });
        let rows = credits_of(t.clone());
        assert_eq!(rows.len(), 2);
        assert_eq!(rows[0].role, "performer");
        assert_eq!(rows[1].role, "featured");
        t.credits = vec![st::Credit {
            name: "Writer".into(),
            role: "writer".into(),
            ..Default::default()
        }];
        let rows = credits_of(t);
        assert_eq!(rows.len(), 1);
        assert_eq!(rows[0].role, "writer");
    }
}

#[cfg(test)]
mod query_tests {
    use super::*;

    #[test]
    fn versions_query_carries_title_artist_length_and_flag() {
        let t = st::Track {
            title: "Neon Rain".into(),
            duration_ms: Some(201_000),
            ..Default::default()
        };
        let q = versions_query(&t, "Nova", 20);
        assert_eq!(q.versions, Some(true));
        assert_eq!(q.title.as_deref(), Some("Neon Rain"));
        assert_eq!(q.artist.as_deref(), Some("Nova"));
        assert_eq!(q.duration_ms, Some(201_000));
        assert_eq!(q.types, vec![st::ProviderSearchType::Track]);
        let json = serde_json::to_value(&q).unwrap();
        assert_eq!(json["versions"], true);
    }
}
