//! Per-field merge of provider data by [`ProviderPriority`]. Pure functions:
//! they take the stored row plus every provider's raw item and return the
//! merged row (overrides are applied afterwards, in `overrides.rs`).
//!
//! Field names are the manifest `fields` strings:
//!
//! | Serene field | manifest field |
//! |---|---|
//! | track `title` / album `title` | `title` |
//! | track `duration_ms` | `duration` |
//! | track `isrc` | `isrc` |
//! | track/album/artist `mbid` | `mbid` |
//! | track `track_number`, `disc_number` | `trackNumber` |
//! | track `explicit` | `explicit` |
//! | track/album `release_date` | `releaseDate` |
//! | track `bpm` | `bpm` |
//! | track/album/artist `genres` | `genres` |
//! | track `credits` | `credits` |
//! | track/album/artist `artwork_url` | `artwork` |
//! | album `upc` | `upc` |
//! | album `label` | `label` |
//! | album `album_type`, `track_count` | `album` |
//! | artist `name`, `bio` | `artists` |
//!
//! Track `artists` / `artist_display` / `album_id`, album `artists`, and
//! artist `sort_name` are structural: they are fixed when the entry is
//! created and are not re-merged. Track `album_title` follows the album row.

use crate::normalise::{
    best_artwork, clean_genres, is_video_thumbnail, non_empty, normalise_isrc, normalise_mbid,
    normalise_upc, valid_date,
};
use serene_types::{
    Album, Artist, PluginId, ProviderAlbum, ProviderArtist, ProviderPriority, ProviderTrack, Track,
};

/// Synced setting key holding the default order: a JSON array of plugin ids
/// (the shape `0001_initial.sql` seeds). A whole [`ProviderPriority`] object
/// is also accepted when read.
pub const PRIORITY_SETTING: &str = "catalog.provider_priority";
/// Synced setting key holding the per-field orders: a JSON object of manifest
/// field name to an array of plugin ids (`{}` = none).
pub const PRIORITY_BY_FIELD_SETTING: &str = "catalog.provider_priority_by_field";

/// Default order when the setting is unset: the list `0001_initial.sql` seeds
/// (YouTube Music last; it only fills gaps).
pub const DEFAULT_PROVIDER_ORDER: [&str; 8] = [
    "serene.musicbrainz",
    "serene.deezer",
    "serene.itunes",
    "serene.lrclib",
    "serene.lastfm",
    "serene.listenbrainz",
    "serene.spotify",
    "serene.ytmusic",
];

/// Build a [`ProviderPriority`] from the two stored settings. `order` may be
/// the schema's array or a whole `ProviderPriority` object; a malformed part
/// falls back to the default for that part.
pub fn priority_from_settings(
    order: Option<&serde_json::Value>,
    by_field: Option<&serde_json::Value>,
) -> ProviderPriority {
    let mut prio = default_priority();
    match order {
        None | Some(serde_json::Value::Null) => {}
        Some(v) if v.is_array() => match serde_json::from_value::<Vec<PluginId>>(v.clone()) {
            Ok(list) => prio.default_order = list,
            Err(e) => tracing::warn!("ignoring malformed {PRIORITY_SETTING}: {e}"),
        },
        Some(v) if v.is_object() => match serde_json::from_value::<ProviderPriority>(v.clone()) {
            Ok(p) => prio = p,
            Err(e) => tracing::warn!("ignoring malformed {PRIORITY_SETTING}: {e}"),
        },
        Some(_) => tracing::warn!("ignoring malformed {PRIORITY_SETTING}"),
    }
    if let Some(v) = by_field.filter(|v| !v.is_null()) {
        match serde_json::from_value::<std::collections::BTreeMap<String, Vec<PluginId>>>(v.clone())
        {
            Ok(m) => prio.per_field.extend(m),
            Err(e) => tracing::warn!("ignoring malformed {PRIORITY_BY_FIELD_SETTING}: {e}"),
        }
    }
    prio
}

/// The priority used when `catalog.provider_priority` is not set.
pub fn default_priority() -> ProviderPriority {
    ProviderPriority {
        default_order: DEFAULT_PROVIDER_ORDER
            .iter()
            .map(|s| s.to_string())
            .collect(),
        per_field: Default::default(),
    }
}

/// Sorts providers for a field: the field's own order first, then the default
/// order, then any other plugin alphabetically (stable).
pub struct Ranker<'a> {
    pub prio: &'a ProviderPriority,
}

impl Ranker<'_> {
    pub(crate) fn key(&self, field: &str, plugin: &str) -> (u8, usize, String) {
        if let Some(list) = self.prio.per_field.get(field) {
            if let Some(p) = list.iter().position(|x| x == plugin) {
                return (0, p, String::new());
            }
        }
        if let Some(p) = self.prio.default_order.iter().position(|x| x == plugin) {
            return (1, p, String::new());
        }
        (2, 0, plugin.to_string())
    }

    /// First value for `field` from the best-ranked provider that has one.
    pub fn pick<X, T>(
        &self,
        field: &str,
        data: &[(PluginId, X)],
        get: impl Fn(&X) -> Option<T>,
    ) -> Option<T> {
        let mut order: Vec<&(PluginId, X)> = data.iter().collect();
        order.sort_by_key(|(p, _)| self.key(field, p));
        order.into_iter().find_map(|(_, x)| get(x))
    }
}

/// Artwork by provider rank, but real cover art from any provider beats a
/// video frame from a better-ranked one.
fn pick_art<X>(
    r: &Ranker<'_>,
    data: &[(PluginId, X)],
    get: impl Fn(&X) -> Option<String>,
) -> Option<String> {
    r.pick("artwork", data, |p| {
        get(p).filter(|u| !is_video_thumbnail(u))
    })
    .or_else(|| r.pick("artwork", data, &get))
}

fn some_u64(v: Option<u64>) -> Option<u64> {
    v.filter(|d| *d > 0)
}

fn list<T: Clone>(v: &[T]) -> Option<Vec<T>> {
    (!v.is_empty()).then(|| v.to_vec())
}

/// Merge a track. `data` is every provider's item for it. With no data the
/// row comes back unchanged. Local-file songs are fill-only: providers only
/// fill gaps and never replace what the file's tags say.
pub fn merge_track(
    base: &Track,
    data: &[(PluginId, ProviderTrack)],
    prio: &ProviderPriority,
) -> Track {
    if data.is_empty() {
        return base.clone();
    }
    let r = Ranker { prio };
    let title = r.pick("title", data, |p| non_empty(&p.title));
    let duration = r.pick("duration", data, |p| some_u64(p.duration_ms));
    let isrc = r.pick("isrc", data, |p| p.isrc.as_deref().and_then(normalise_isrc));
    let mbid = r.pick("mbid", data, |p| p.mbid.as_deref().and_then(normalise_mbid));
    // The disc and track number come from the same provider, so a disc from
    // one edition never pairs with a track number from another.
    // The catalog editions (Deezer, iTunes, MusicBrainz) are the album's
    // authority on order: a source's own playlist index only counts when no
    // catalog edition numbered the song.
    let number_of = |p: &ProviderTrack| {
        p.track_number
            .filter(|n| *n > 0)
            .map(|n| (p.disc_number.filter(|d| *d > 0), n))
    };
    let catalog: Vec<(PluginId, ProviderTrack)> = data
        .iter()
        .filter(|(p, _)| crate::remote::CATALOG_ALBUM_PROVIDERS.contains(&p.as_str()))
        .cloned()
        .collect();
    let numbers = r
        .pick("trackNumber", &catalog, number_of)
        .or_else(|| r.pick("trackNumber", data, number_of));
    let (disc_number, track_number) = match numbers {
        Some((d, n)) => (d, Some(n)),
        None => (None, None),
    };
    let explicit = r.pick("explicit", data, |p| p.explicit);
    let release_date = r.pick("releaseDate", data, |p| {
        p.release_date.as_deref().and_then(valid_date)
    });
    let bpm = r.pick("bpm", data, |p| p.bpm.filter(|b| *b > 0));
    let genres = r
        .pick("genres", data, |p| list(&clean_genres(&p.genres)))
        .unwrap_or_default();
    let credits = r
        .pick("credits", data, |p| list(&p.credits))
        .unwrap_or_default();
    let artwork = pick_art(&r, data, |p| {
        best_artwork(&p.artwork).or_else(|| p.album.as_ref().and_then(|a| best_artwork(&a.artwork)))
    });
    let mut t = base.clone();
    if base.is_local {
        t.title = if base.title.trim().is_empty() {
            title.unwrap_or_default()
        } else {
            base.title.clone()
        };
        t.duration_ms = base.duration_ms.or(duration);
        t.isrc = base.isrc.clone().or(isrc);
        t.mbid = base.mbid.clone().or(mbid);
        t.track_number = base.track_number.or(track_number);
        t.disc_number = base.disc_number.or(disc_number);
        t.explicit = base.explicit.or(explicit);
        t.release_date = base.release_date.clone().or(release_date);
        t.bpm = base.bpm.or(bpm);
        if base.genres.is_empty() {
            t.genres = genres;
        }
        if base.credits.is_empty() {
            t.credits = credits;
        }
        t.artwork_url = base.artwork_url.clone().or(artwork);
    } else {
        t.title = title.unwrap_or_else(|| base.title.clone());
        t.duration_ms = duration;
        t.isrc = isrc;
        t.mbid = mbid;
        // No provider gave a number: keep the one already stored.
        t.track_number = track_number.or(base.track_number);
        t.disc_number = if track_number.is_some() {
            disc_number
        } else {
            base.disc_number
        };
        t.explicit = explicit;
        t.release_date = release_date;
        t.bpm = bpm;
        t.genres = genres;
        t.credits = credits;
        // Never drop a cover we already have just because no provider sent one.
        t.artwork_url = artwork.or_else(|| base.artwork_url.clone());
    }
    t
}

/// Merge an album from every provider's item for it.
pub fn merge_album(
    base: &Album,
    data: &[(PluginId, ProviderAlbum)],
    prio: &ProviderPriority,
) -> Album {
    if data.is_empty() {
        return base.clone();
    }
    let r = Ranker { prio };
    let mut a = base.clone();
    a.title = r
        .pick("title", data, |p| non_empty(&p.title))
        .unwrap_or_else(|| base.title.clone());
    a.album_type = r.pick("album", data, |p| p.album_type);
    // Providers can disagree (a single or EP edition with the same title):
    // the fullest edition wins, never the highest-ranked provider's count.
    a.track_count = data
        .iter()
        .filter_map(|(_, p)| p.track_count.filter(|n| *n > 0))
        .max()
        .or(base.track_count);
    a.release_date = r.pick("releaseDate", data, |p| {
        p.release_date.as_deref().and_then(valid_date)
    });
    a.upc = r.pick("upc", data, |p| p.upc.as_deref().and_then(normalise_upc));
    a.mbid = r.pick("mbid", data, |p| p.mbid.as_deref().and_then(normalise_mbid));
    a.label = r.pick("label", data, |p| p.label.as_deref().and_then(non_empty));
    a.artwork_url =
        pick_art(&r, data, |p| best_artwork(&p.artwork)).or_else(|| base.artwork_url.clone());
    a.genres = r
        .pick("genres", data, |p| list(&clean_genres(&p.genres)))
        .unwrap_or_default();
    a
}

/// Merge an artist from every provider's item for it.
pub fn merge_artist(
    base: &Artist,
    data: &[(PluginId, ProviderArtist)],
    prio: &ProviderPriority,
) -> Artist {
    if data.is_empty() {
        return base.clone();
    }
    let r = Ranker { prio };
    let mut a = base.clone();
    a.name = r
        .pick("artists", data, |p| non_empty(&p.name))
        .unwrap_or_else(|| base.name.clone());
    a.bio = r.pick("artists", data, |p| p.bio.as_deref().and_then(non_empty));
    a.mbid = r.pick("mbid", data, |p| p.mbid.as_deref().and_then(normalise_mbid));
    // An artist picture comes from an artist lookup only: a video frame (a
    // source's thumbnail) is never one, not even as the last resort.
    a.artwork_url = r
        .pick("artwork", data, |p| {
            best_artwork(&p.artwork).filter(|u| !is_video_thumbnail(u))
        })
        .or_else(|| base.artwork_url.clone().filter(|u| !is_video_thumbnail(u)));
    a.genres = r
        .pick("genres", data, |p| list(&clean_genres(&p.genres)))
        .unwrap_or_default();
    a
}

#[cfg(test)]
mod tests {
    use super::*;
    use serene_types::{Artwork, Credit};

    fn art(url: &str, w: u32) -> Vec<Artwork> {
        vec![Artwork {
            url: url.into(),
            width: Some(w),
            height: Some(w),
        }]
    }

    fn data() -> Vec<(PluginId, ProviderTrack)> {
        vec![
            (
                "a".into(),
                ProviderTrack {
                    id: "1".into(),
                    title: "Title A".into(),
                    artwork: art("art-a", 600),
                    genres: vec!["pop".into()],
                    ..Default::default()
                },
            ),
            (
                "b".into(),
                ProviderTrack {
                    id: "2".into(),
                    title: "Title B".into(),
                    artwork: art("art-b", 1200),
                    credits: vec![Credit {
                        name: "W".into(),
                        role: "writer".into(),
                        ..Default::default()
                    }],
                    ..Default::default()
                },
            ),
        ]
    }

    #[test]
    fn default_order_then_per_field() {
        let prio = ProviderPriority {
            default_order: vec!["a".into(), "b".into()],
            per_field: [("artwork".to_string(), vec!["b".to_string()])].into(),
        };
        let t = merge_track(&Track::default(), &data(), &prio);
        assert_eq!(t.title, "Title A");
        assert_eq!(t.artwork_url.as_deref(), Some("art-b"));
        assert_eq!(t.credits.len(), 1);
        assert_eq!(t.genres, vec!["pop"]);
    }

    #[test]
    fn unlisted_plugins_come_last_alphabetically() {
        let prio = ProviderPriority {
            default_order: vec!["b".into()],
            per_field: Default::default(),
        };
        let t = merge_track(&Track::default(), &data(), &prio);
        assert_eq!(t.title, "Title B");
        let none = ProviderPriority::default();
        assert_eq!(
            merge_track(&Track::default(), &data(), &none).title,
            "Title A"
        );
    }

    #[test]
    fn local_tracks_are_fill_only() {
        let base = Track {
            title: "From Tags".into(),
            is_local: true,
            ..Default::default()
        };
        let t = merge_track(&base, &data(), &default_priority());
        assert_eq!(t.title, "From Tags");
        assert!(t.artwork_url.is_some());
    }
}
