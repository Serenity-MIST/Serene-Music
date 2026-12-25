//! De-duplication of one search result across sources.
//!
//! Provider linking already joins most copies by ISRC, UPC and fuzzy match,
//! but two sources can still return the same song, album or artist under
//! different Serene ids. These helpers fold such copies into one entry, in
//! relevance order, before the result is cut to the limit.
//!
//! Rules (the same for every call):
//! - song: same normalised title (version tags such as "live" count; "Original
//!   Mix" and "Radio Edit" do not when both lengths agree) and the same
//!   normalised primary artist, with lengths within 3 seconds; a missing
//!   length on either side matches on title and artist alone. With both
//!   lengths known and agreeing, any shared artist (order and guest credits
//!   differ between sources) is enough;
//! - album: same normalised title and primary artist;
//! - artist: same normalised name, exactly ("Babalwa M" and "Babalwa
//!   Mavuso" stay apart).
//!
//! The first copy (the most relevant) keeps its place. A copy that is local
//! or in the library replaces an online one in that place and keeps its id.
//! The survivor takes any cover or length it lacks from the others.

use crate::normalise::{normalise, title_key};
use serene_types::*;
use std::collections::{HashMap, HashSet};

/// Songs whose lengths differ by at most this are the same recording.
const LENGTH_SLACK_MS: u64 = 3_000;

fn primary_artist(artists: &[ArtistCredit], display: &str) -> String {
    let name = artists
        .iter()
        .find(|c| !c.featured)
        .or_else(|| artists.first())
        .map(|c| c.name.as_str())
        .unwrap_or(display);
    normalise(name)
}

/// Every normalised artist name of a song: each credit, plus the names a
/// joined credit or display text holds ("A & B", "A, B", "A feat. B").
fn artist_set(artists: &[ArtistCredit], display: &str) -> HashSet<String> {
    let mut out = HashSet::new();
    let mut add = |name: &str| {
        let n = normalise(name);
        if !n.is_empty() {
            out.insert(n);
        }
    };
    let split = |s: &str| -> Vec<String> {
        s.split([',', '&', ';'])
            .flat_map(|p| p.split(" feat. ").flat_map(|q| q.split(" ft. ")))
            .map(str::to_string)
            .collect()
    };
    for c in artists {
        add(&c.name);
        for p in split(&c.name) {
            add(&p);
        }
    }
    for p in split(display) {
        add(&p);
    }
    out
}

/// Version tags that stay harmless when the lengths agree.
fn harmless_version(tag: &str) -> bool {
    matches!(
        tag,
        "original mix" | "original" | "radio edit" | "radio version"
    )
}

fn same_track(a: &Track, b: &Track) -> bool {
    let (ka, kb) = (title_key(&a.title, false), title_key(&b.title, false));
    if ka.base != kb.base {
        return false;
    }
    let both = a.duration_ms.zip(b.duration_ms);
    if both.is_some_and(|(x, y)| x.abs_diff(y) > LENGTH_SLACK_MS) {
        return false;
    }
    let lengths = both.is_some();
    // "Original Mix" and "Radio Edit" only count as the same recording when
    // both lengths are known and agree; "Live", "Remix" and the like never.
    let keep = |v: &Vec<String>| -> Vec<String> {
        v.iter()
            .filter(|t| !(lengths && harmless_version(t)))
            .cloned()
            .collect()
    };
    if keep(&ka.version) != keep(&kb.version) {
        return false;
    }
    if primary_artist(&a.artists, &a.artist_display)
        == primary_artist(&b.artists, &b.artist_display)
    {
        return true;
    }
    // Another source may list the artists in another order, or name a guest
    // first: any shared artist counts when both lengths are known and agree.
    lengths
        && !artist_set(&a.artists, &a.artist_display)
            .is_disjoint(&artist_set(&b.artists, &b.artist_display))
}

fn same_album(a: &Album, b: &Album) -> bool {
    let (ka, kb) = (title_key(&a.title, true), title_key(&b.title, true));
    ka.base == kb.base
        && ka.version == kb.version
        && !crate::linking::single_and_album(
            (a.album_type, a.track_count),
            (b.album_type, b.track_count),
        )
        && primary_artist(&a.artists, &a.artist_display)
            == primary_artist(&b.artists, &b.artist_display)
}

/// Fold copies together. `same` says two entries are one thing, `prefer`
/// says the newcomer should take the place of the kept entry, `fill` copies
/// what the kept entry lacks from the other. Returns the survivors in order
/// and, for each dropped id, the id that now stands for it.
fn fold<T, I: Clone + Eq + std::hash::Hash>(
    items: Vec<T>,
    id: impl Fn(&T) -> I,
    same: impl Fn(&T, &T) -> bool,
    prefer: impl Fn(&T, &T) -> bool,
    fill: impl Fn(&mut T, &T),
) -> (Vec<T>, HashMap<I, I>) {
    let mut out: Vec<T> = Vec::with_capacity(items.len());
    let mut renamed: HashMap<I, I> = HashMap::new();
    for item in items {
        match out.iter().position(|kept| same(kept, &item)) {
            None => out.push(item),
            Some(i) => {
                let (dropped, kept_id) = if prefer(&out[i], &item) {
                    let old = std::mem::replace(&mut out[i], item);
                    let kept_id = id(&out[i]);
                    fill(&mut out[i], &old);
                    (id(&old), kept_id)
                } else {
                    fill(&mut out[i], &item);
                    (id(&item), id(&out[i]))
                };
                if dropped != kept_id {
                    renamed.insert(dropped, kept_id);
                }
            }
        }
    }
    (out, renamed)
}

/// Songs: see the module rules. `local` holds ids found in the library.
pub fn dedupe_tracks(
    items: Vec<Track>,
    local: &HashSet<SereneId>,
) -> (Vec<Track>, HashMap<SereneId, SereneId>) {
    let is_local = |t: &Track| t.is_local || local.contains(&t.id);
    fold(
        items,
        |t| t.id.clone(),
        same_track,
        |kept, new| is_local(new) && !is_local(kept),
        |keep, other| {
            if keep.artwork_url.is_none() {
                keep.artwork_url = other.artwork_url.clone();
            }
            if keep.duration_ms.is_none() {
                keep.duration_ms = other.duration_ms;
            }
            if keep.album_id.is_none() {
                keep.album_id = other.album_id.clone();
                keep.album_title = other.album_title.clone();
            }
            if keep.isrc.is_none() {
                keep.isrc = other.isrc.clone();
            }
        },
    )
}

/// Songs on one album whose lengths differ by at most this are the same.
const ALBUM_LENGTH_SLACK_MS: u64 = 2_000;

/// A title key's base for the near-double check: words lose a trailing "s"
/// ("Grooves" and "Groove" agree).
fn stemmed(base: &str) -> String {
    base.split(' ')
        .map(|w| {
            if w.chars().count() > 3 && w.ends_with('s') && !w.ends_with("ss") {
                &w[..w.len() - 1]
            } else {
                w
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// Same words up to a small typo: exact for short titles, one edit for
/// 6..12 characters, two for longer ones. Version tags must match exactly and
/// the numbers in the title must agree.
fn loose_title_match(a: &str, b: &str) -> bool {
    let (ka, kb) = (title_key(a, false), title_key(b, false));
    if ka.version != kb.version || ka.base.is_empty() || kb.base.is_empty() {
        return false;
    }
    let digits = |s: &str| -> Vec<String> {
        s.split(|c: char| !c.is_ascii_digit())
            .filter(|p| !p.is_empty())
            .map(str::to_string)
            .collect()
    };
    if digits(&ka.base) != digits(&kb.base) {
        return false;
    }
    let (sa, sb) = (stemmed(&ka.base), stemmed(&kb.base));
    if sa == sb {
        return true;
    }
    let len = sa.chars().count().min(sb.chars().count());
    let allowed = match len {
        0..=5 => 0,
        6..=11 => 1,
        _ => 2,
    };
    strsim::levenshtein(&sa, &sb) <= allowed
}

/// Two entries of one album that are really one song: lengths within 2 s,
/// titles alike up to case, punctuation, "&"/"and", a plural "s" and a small
/// typo (version tags such as Remix or Live must match exactly) and at least
/// one artist in common (credits differ between sources).
pub fn album_near_double(a: &Track, b: &Track) -> bool {
    let (Some(x), Some(y)) = (a.duration_ms, b.duration_ms) else {
        return false;
    };
    if x.abs_diff(y) > ALBUM_LENGTH_SLACK_MS || !loose_title_match(&a.title, &b.title) {
        return false;
    }
    !artist_set(&a.artists, &a.artist_display)
        .is_disjoint(&artist_set(&b.artists, &b.artist_display))
}

/// How many artists a song credits (a joined "A & B" credit counts both).
fn credit_size(t: &Track) -> usize {
    artist_set(&t.artists, &t.artist_display).len()
}

/// Fold the near-doubles of one album's songs (given in album order). `blocked`
/// says two songs must stay apart (both from one source edition with their own
/// track numbers). The song with the fuller artist credit survives, in the
/// earlier place and with the earlier track number. Returns the survivors in
/// order and, for each dropped id, the id that now stands for it.
pub fn dedupe_album_tracks(
    items: Vec<Track>,
    blocked: &HashSet<(SereneId, SereneId)>,
) -> (Vec<Track>, HashMap<SereneId, SereneId>) {
    let pos = |t: &Track| {
        (
            t.disc_number.unwrap_or(1),
            t.track_number.unwrap_or(u32::MAX),
        )
    };
    fold(
        items,
        |t| t.id.clone(),
        |kept, new| {
            album_near_double(kept, new)
                && !blocked.contains(&(kept.id.clone(), new.id.clone()))
                && !blocked.contains(&(new.id.clone(), kept.id.clone()))
        },
        |kept, new| credit_size(new) > credit_size(kept),
        |keep, other| {
            if pos(other) < pos(keep) {
                keep.track_number = other.track_number;
                keep.disc_number = other.disc_number;
            }
            if keep.artwork_url.is_none() {
                keep.artwork_url = other.artwork_url.clone();
            }
            if keep.isrc.is_none() {
                keep.isrc = other.isrc.clone();
            }
        },
    )
}

/// Albums: see the module rules.
pub fn dedupe_albums(
    items: Vec<Album>,
    local: &HashSet<SereneId>,
) -> (Vec<Album>, HashMap<SereneId, SereneId>) {
    fold(
        items,
        |a| a.id.clone(),
        same_album,
        |kept, new| local.contains(&new.id) && !local.contains(&kept.id),
        |keep, other| {
            if keep.artwork_url.is_none() {
                keep.artwork_url = other.artwork_url.clone();
            }
            // A fuller song count is the better edition.
            if other.track_count > keep.track_count {
                keep.track_count = other.track_count;
            }
            if keep.release_date.is_none() {
                keep.release_date = other.release_date.clone();
            }
        },
    )
}

/// Artists: exact match on the normalised name.
pub fn dedupe_artists(
    items: Vec<Artist>,
    local: &HashSet<SereneId>,
) -> (Vec<Artist>, HashMap<SereneId, SereneId>) {
    fold(
        items,
        |a| a.id.clone(),
        |a, b| {
            let n = normalise(&a.name);
            !n.is_empty() && n == normalise(&b.name)
        },
        |kept, new| local.contains(&new.id) && !local.contains(&kept.id),
        |keep, other| {
            if keep.artwork_url.is_none() {
                keep.artwork_url = other.artwork_url.clone();
            }
            if keep.bio.is_none() {
                keep.bio = other.bio.clone();
            }
            if keep.genres.is_empty() {
                keep.genres = other.genres.clone();
            }
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn credit(name: &str) -> ArtistCredit {
        ArtistCredit {
            artist_id: format!("artist-{name}").into(),
            name: name.into(),
            featured: false,
        }
    }

    fn track(id: &str, title: &str, artist: &str, ms: Option<u64>) -> Track {
        Track {
            id: id.into(),
            title: title.into(),
            artists: vec![credit(artist)],
            artist_display: artist.into(),
            duration_ms: ms,
            ..Default::default()
        }
    }

    fn album(id: &str, title: &str, artist: &str) -> Album {
        Album {
            id: id.into(),
            title: title.into(),
            artists: vec![credit(artist)],
            artist_display: artist.into(),
            ..Default::default()
        }
    }

    fn artist(id: &str, name: &str) -> Artist {
        Artist {
            id: id.into(),
            name: name.into(),
            ..Default::default()
        }
    }

    #[test]
    fn same_song_within_three_seconds_is_one() {
        let items = vec![
            track("a", "Amukelani", "Kelvin Momo", Some(300_000)),
            track("b", "AMUKELANI", "kelvin  momo", Some(302_900)),
            track("c", "Amukelani", "Kelvin Momo", Some(310_000)),
        ];
        let (out, renamed) = dedupe_tracks(items, &HashSet::new());
        let ids: Vec<&str> = out.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["a", "c"]);
        assert_eq!(
            renamed.get(&SereneId::from("b")),
            Some(&SereneId::from("a"))
        );
    }

    #[test]
    fn missing_length_matches_on_title_and_artist() {
        let items = vec![
            track("a", "Pisces", "Babalwa M", None),
            track("b", "Pisces", "Babalwa M", Some(200_000)),
        ];
        assert_eq!(dedupe_tracks(items, &HashSet::new()).0.len(), 1);
    }

    fn multi(id: &str, title: &str, names: &[(&str, bool)], display: &str, ms: u64) -> Track {
        Track {
            id: id.into(),
            title: title.into(),
            artists: names
                .iter()
                .map(|(n, f)| ArtistCredit {
                    artist_id: format!("artist-{n}").into(),
                    name: (*n).into(),
                    featured: *f,
                })
                .collect(),
            artist_display: display.into(),
            duration_ms: Some(ms),
            ..Default::default()
        }
    }

    #[test]
    fn kuwe_listed_with_the_artists_the_other_way_round_is_one_song() {
        let a = multi(
            "a",
            "Kuwe",
            &[("Kelvin Momo", false), ("Babalwa M", false)],
            "Kelvin Momo, Babalwa M",
            394_000,
        );
        let b = multi(
            "b",
            "Kuwe",
            &[("Babalwa M", false), ("Kelvin Momo", false)],
            "Babalwa M, Kelvin Momo",
            394_800,
        );
        // One source joins both names into a single credit.
        let c = multi(
            "c",
            "Kuwe (feat. Babalwa M)",
            &[("Kelvin Momo & Babalwa M", false)],
            "Kelvin Momo & Babalwa M",
            395_000,
        );
        // One marks the guest as featured, so its primary artist differs.
        let d = multi(
            "d",
            "Kuwe",
            &[("Babalwa M", true), ("Kelvin Momo", false)],
            "Kelvin Momo",
            394_000,
        );
        let (out, renamed) = dedupe_tracks(vec![a, b, c, d], &HashSet::new());
        assert_eq!(out.len(), 1, "{out:?}");
        assert_eq!(renamed.len(), 3);
    }

    #[test]
    fn original_mix_and_radio_edit_match_only_when_lengths_agree() {
        let plain = track("a", "Kuwe", "Kelvin Momo", Some(394_000));
        let orig = track("b", "Kuwe - Original Mix", "Kelvin Momo", Some(394_500));
        let radio = track("c", "Kuwe (Radio Edit)", "Kelvin Momo", Some(394_200));
        assert_eq!(
            dedupe_tracks(vec![plain.clone(), orig, radio], &HashSet::new())
                .0
                .len(),
            1
        );
        // No length known: the tag keeps them apart.
        let unknown = track("d", "Kuwe (Radio Edit)", "Kelvin Momo", None);
        assert_eq!(
            dedupe_tracks(vec![plain, unknown], &HashSet::new()).0.len(),
            2
        );
    }

    #[test]
    fn shared_artist_but_other_title_length_or_version_stays_apart() {
        let a = multi(
            "a",
            "Kuwe",
            &[("Kelvin Momo", false), ("Babalwa M", false)],
            "x",
            394_000,
        );
        let other_title = multi("b", "Kuwe Two", &[("Babalwa M", false)], "x", 394_000);
        let other_len = multi("c", "Kuwe", &[("Babalwa M", false)], "x", 400_000);
        let remix = multi("d", "Kuwe (Remix)", &[("Babalwa M", false)], "x", 394_000);
        let live = multi("e", "Kuwe (Live)", &[("Babalwa M", false)], "x", 394_000);
        assert_eq!(
            dedupe_tracks(
                vec![a, other_title, other_len, remix, live],
                &HashSet::new()
            )
            .0
            .len(),
            5
        );
    }
    fn numbered(mut t: Track, n: u32) -> Track {
        t.track_number = Some(n);
        t
    }

    #[test]
    fn album_near_doubles_fold_and_keep_the_fuller_credit_in_the_earlier_place() {
        let km = |id, title: &str, n| numbered(track(id, title, "Kelvin Momo", Some(547_000)), n);
        let sowet = km("a", "Sowet Groove", 11);
        let soweto = numbered(
            multi(
                "b",
                "Soweto Grooves",
                &[
                    ("Kelvin Momo", false),
                    ("Sipho Magudulela", false),
                    ("Jay Sax", false),
                ],
                "Kelvin Momo, Sipho Magudulela & Jay Sax",
                547_000,
            ),
            12,
        );
        let east_a = numbered(
            multi(
                "c",
                "East & South",
                &[("Kelvin Momo & Mick Man", false)],
                "Kelvin Momo & Mick Man",
                428_000,
            ),
            13,
        );
        let east_b = numbered(
            track("d", "East and South", "Kelvin Momo", Some(428_900)),
            14,
        );
        let (out, renamed) =
            dedupe_album_tracks(vec![sowet, soweto, east_a, east_b], &HashSet::new());
        let ids: Vec<&str> = out.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["b", "c"]);
        // The fuller credit stays, with the earlier track number.
        assert_eq!(out[0].track_number, Some(11));
        assert_eq!(out[1].track_number, Some(13));
        assert_eq!(
            renamed.get(&SereneId::from("a")),
            Some(&SereneId::from("b"))
        );
        assert_eq!(
            renamed.get(&SereneId::from("d")),
            Some(&SereneId::from("c"))
        );
    }

    #[test]
    fn album_songs_that_differ_stay_apart() {
        let items = vec![
            track("a", "Sowet Groove", "Kelvin Momo", Some(547_000)),
            // Same length, other title.
            track("b", "Amukelani", "Kelvin Momo", Some(547_000)),
            // A remix and a live take are other recordings.
            track("c", "Sowet Groove (Remix)", "Kelvin Momo", Some(547_000)),
            track("d", "Sowet Groove - Live", "Kelvin Momo", Some(547_000)),
            // Same title, lengths too far apart.
            track("e", "Sowet Groove", "Kelvin Momo", Some(550_500)),
            // Numbered parts differ.
            track("f", "Part 1", "Kelvin Momo", Some(300_000)),
            track("g", "Part 2", "Kelvin Momo", Some(300_000)),
            // Another artist altogether.
            track("h", "Sowet Groove", "Someone Else", Some(547_000)),
        ];
        let (out, _) = dedupe_album_tracks(items, &HashSet::new());
        assert_eq!(out.len(), 8);
    }

    #[test]
    fn blocked_pairs_stay_apart() {
        let a = numbered(track("a", "Sowet Groove", "Kelvin Momo", Some(547_000)), 11);
        let b = numbered(
            track("b", "Soweto Grooves", "Kelvin Momo", Some(547_000)),
            12,
        );
        let blocked: HashSet<(SereneId, SereneId)> =
            [(SereneId::from("a"), SereneId::from("b"))].into();
        assert_eq!(
            dedupe_album_tracks(vec![a.clone(), b.clone()], &blocked)
                .0
                .len(),
            2
        );
        assert_eq!(dedupe_album_tracks(vec![a, b], &HashSet::new()).0.len(), 1);
    }

    #[test]
    fn a_live_version_is_a_different_song() {
        let items = vec![
            track("a", "Pisces", "Babalwa M", Some(200_000)),
            track("b", "Pisces (Live)", "Babalwa M", Some(200_000)),
            track("c", "Pisces", "Someone Else", Some(200_000)),
        ];
        assert_eq!(dedupe_tracks(items, &HashSet::new()).0.len(), 3);
    }

    #[test]
    fn a_library_copy_wins_over_an_online_one_and_keeps_its_id() {
        let mut online = track("online", "Pisces", "Babalwa M", Some(200_000));
        online.artwork_url = Some("https://art/big.jpg".into());
        let saved = track("saved", "Pisces", "Babalwa M", Some(200_500));
        let local: HashSet<SereneId> = [SereneId::from("saved")].into();
        let (out, renamed) = dedupe_tracks(vec![online, saved], &local);
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].id.as_str(), "saved");
        // It takes the cover the online copy had.
        assert_eq!(out[0].artwork_url.as_deref(), Some("https://art/big.jpg"));
        assert_eq!(
            renamed.get(&SereneId::from("online")),
            Some(&SereneId::from("saved"))
        );
    }

    #[test]
    fn albums_merge_on_title_and_artist_and_keep_the_cover_and_fuller_count() {
        let mut a = album("a", "Acquiesce", "Babalwa M");
        a.track_count = Some(4);
        let mut b = album("b", "Acquiesce (Deluxe Edition)", "Babalwa M");
        b.track_count = Some(12);
        b.artwork_url = Some("https://art/acq.jpg".into());
        let mut c = album("c", "acquiesce", "Babalwa M");
        c.track_count = Some(12);
        let (out, _) = dedupe_albums(vec![a, b, c], &HashSet::new());
        // The deluxe edition is a different release; the plain one merges.
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].track_count, Some(12));
        assert_eq!(out[0].artwork_url, None);
    }

    #[test]
    fn artists_merge_on_exact_name_only() {
        let items = vec![
            artist("a", "Babalwa M"),
            artist("b", "BABALWA  M"),
            artist("c", "Babalwa Mavuso"),
            artist("d", "Babalwa"),
        ];
        let (out, renamed) = dedupe_artists(items, &HashSet::new());
        let ids: Vec<&str> = out.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(ids, vec!["a", "c", "d"]);
        assert_eq!(renamed.len(), 1);
    }
}
