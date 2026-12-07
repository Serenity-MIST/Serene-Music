//! Sharing: public web links for a song, album, artist or imported playlist.

use crate::models::EntityType;
use crate::state;
use serene_types as st;

/// One public web link to share, e.g. "Deezer" -> https://www.deezer.com/track/3135556.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShareLink {
    /// The plugin the link came from ("serene.deezer"); "" for an imported playlist's source.
    pub plugin_id: String,
    /// What to show on the button: "Deezer", "Apple Music", ...
    pub label: String,
    pub url: String,
}

/// Public web links for an item, built from the sources it is linked to.
/// Songs, albums and artists use their provider links; a playlist uses the
/// link it was imported from. Best-known services come first; an item with
/// no known links gives an empty list (the app then shares "Title by Artist").
/// Used by: Share sheet.
pub async fn share_links(
    entity_type: EntityType,
    entity_id: String,
) -> anyhow::Result<Vec<ShareLink>> {
    let s = state::services()?;
    let sid = st::SereneId::from(entity_id.as_str());
    let et: st::EntityType = entity_type.into();
    match et {
        st::EntityType::Track | st::EntityType::Album | st::EntityType::Artist => {
            let links = s.library.provider_links(et, &sid).await?;
            let pairs: Vec<(String, String)> = links
                .into_iter()
                .map(|l| (l.plugin_id.to_string(), l.provider_ref))
                .collect();
            Ok(build_links(et, &pairs))
        }
        st::EntityType::Playlist => {
            let pl = s.library.playlist(&sid).await?;
            Ok(pl
                .and_then(|p| p.import_source_url)
                .map(|u| source_link(&u))
                .into_iter()
                .flatten()
                .collect())
        }
        _ => Ok(Vec::new()),
    }
}

/// The link a playlist was imported from, labelled by its site. Only https
/// links are shared.
fn source_link(url: &str) -> Option<ShareLink> {
    let url = url.trim();
    if !url.starts_with("https://") {
        return None;
    }
    let host = url
        .trim_start_matches("https://")
        .split('/')
        .next()
        .unwrap_or("")
        .to_lowercase();
    let label = if host.ends_with("spotify.com") {
        "Spotify"
    } else if host.starts_with("music.youtube.com") {
        "YouTube Music"
    } else if host.ends_with("youtube.com") || host.ends_with("youtu.be") {
        "YouTube"
    } else if host.ends_with("deezer.com") {
        "Deezer"
    } else if host.ends_with("apple.com") {
        "Apple Music"
    } else {
        "Original link"
    };
    Some(ShareLink {
        plugin_id: String::new(),
        label: label.into(),
        url: url.into(),
    })
}

/// Which service a plugin id belongs to, in the order links are listed.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
enum Service {
    Spotify,
    Apple,
    Deezer,
    YouTubeMusic,
    MusicBrainz,
}

fn service_of(plugin_id: &str) -> Option<Service> {
    let p = plugin_id.to_lowercase();
    if p.contains("spotify") {
        Some(Service::Spotify)
    } else if p.contains("itunes") || p.contains("apple") {
        Some(Service::Apple)
    } else if p.contains("deezer") {
        Some(Service::Deezer)
    } else if p.contains("youtube") || p.contains("ytmusic") {
        Some(Service::YouTubeMusic)
    } else if p.contains("musicbrainz") {
        Some(Service::MusicBrainz)
    } else {
        None
    }
}

fn is_digits(s: &str) -> bool {
    !s.is_empty() && s.len() <= 20 && s.bytes().all(|b| b.is_ascii_digit())
}

fn is_uuid(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => b.is_ascii_hexdigit(),
        })
}

fn is_spotify_id(s: &str) -> bool {
    s.len() == 22 && s.bytes().all(|b| b.is_ascii_alphanumeric())
}

fn is_yt_token(s: &str) -> bool {
    (8..=64).contains(&s.len())
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// The public URL for one item on one service, or None if the id doesn't
/// look right (a bad id never becomes a link).
fn url_for(service: Service, et: st::EntityType, r: &str) -> Option<(&'static str, String)> {
    use st::EntityType as E;
    match service {
        Service::Spotify => {
            if !is_spotify_id(r) {
                return None;
            }
            let kind = match et {
                E::Track => "track",
                E::Album => "album",
                E::Artist => "artist",
                _ => return None,
            };
            Some(("Spotify", format!("https://open.spotify.com/{kind}/{r}")))
        }
        Service::Apple => {
            if !is_digits(r) {
                return None;
            }
            let kind = match et {
                E::Track => "song",
                E::Album => "album",
                E::Artist => "artist",
                _ => return None,
            };
            Some(("Apple Music", format!("https://music.apple.com/{kind}/{r}")))
        }
        Service::Deezer => {
            if !is_digits(r) {
                return None;
            }
            let kind = match et {
                E::Track => "track",
                E::Album => "album",
                E::Artist => "artist",
                _ => return None,
            };
            Some(("Deezer", format!("https://www.deezer.com/{kind}/{r}")))
        }
        Service::YouTubeMusic => {
            if !is_yt_token(r) {
                return None;
            }
            let url = match et {
                E::Track if r.len() == 11 => format!("https://music.youtube.com/watch?v={r}"),
                E::Album if r.starts_with("MPREb_") => {
                    format!("https://music.youtube.com/browse/{r}")
                }
                E::Album if r.starts_with("OLAK5uy_") => {
                    format!("https://music.youtube.com/playlist?list={r}")
                }
                E::Artist if r.starts_with("UC") => {
                    format!("https://music.youtube.com/channel/{r}")
                }
                _ => return None,
            };
            Some(("YouTube Music", url))
        }
        Service::MusicBrainz => {
            if !is_uuid(r) {
                return None;
            }
            // MusicBrainz songs are recordings, albums are release groups.
            let kind = match et {
                E::Track => "recording",
                E::Album => "release-group",
                E::Artist => "artist",
                _ => return None,
            };
            Some(("MusicBrainz", format!("https://musicbrainz.org/{kind}/{r}")))
        }
    }
}

/// Build the links from `(plugin_id, provider_ref)` pairs: one per service,
/// best-known service first.
fn build_links(et: st::EntityType, pairs: &[(String, String)]) -> Vec<ShareLink> {
    let mut found: Vec<(Service, ShareLink)> = Vec::new();
    for (plugin_id, r) in pairs {
        let Some(service) = service_of(plugin_id) else {
            continue;
        };
        if found.iter().any(|(s, _)| *s == service) {
            continue;
        }
        if let Some((label, url)) = url_for(service, et, r.trim()) {
            found.push((
                service,
                ShareLink {
                    plugin_id: plugin_id.clone(),
                    label: label.into(),
                    url,
                },
            ));
        }
    }
    found.sort_by_key(|(s, _)| *s);
    found.into_iter().map(|(_, l)| l).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use st::EntityType as E;

    fn p(id: &str, r: &str) -> (String, String) {
        (id.to_string(), r.to_string())
    }

    #[test]
    fn track_links_in_order() {
        let links = build_links(
            E::Track,
            &[
                p("serene.musicbrainz", "5b1e8a3c-0c4d-4a79-9b52-7e1d6f2a9c11"),
                p("serene.deezer", "3135556"),
                p("serene.itunes", "1440857781"),
            ],
        );
        let labels: Vec<&str> = links.iter().map(|l| l.label.as_str()).collect();
        assert_eq!(labels, ["Apple Music", "Deezer", "MusicBrainz"]);
        assert_eq!(links[0].url, "https://music.apple.com/song/1440857781");
        assert_eq!(links[1].url, "https://www.deezer.com/track/3135556");
        assert_eq!(
            links[2].url,
            "https://musicbrainz.org/recording/5b1e8a3c-0c4d-4a79-9b52-7e1d6f2a9c11"
        );
    }

    #[test]
    fn album_and_artist_urls() {
        let mbid = "5b1e8a3c-0c4d-4a79-9b52-7e1d6f2a9c11";
        let a = build_links(
            E::Album,
            &[p("serene.musicbrainz", mbid), p("serene.deezer", "302127")],
        );
        assert_eq!(a[0].url, "https://www.deezer.com/album/302127");
        assert_eq!(
            a[1].url,
            format!("https://musicbrainz.org/release-group/{mbid}")
        );
        let r = build_links(E::Artist, &[p("serene.itunes", "909253")]);
        assert_eq!(r[0].url, "https://music.apple.com/artist/909253");
    }

    #[test]
    fn spotify_and_youtube_refs() {
        let sp = build_links(E::Track, &[p("serene.spotify", "4cOdK2wGLETKBW3PvgPWqT")]);
        assert_eq!(
            sp[0].url,
            "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT"
        );
        let yt = build_links(E::Track, &[p("serene.youtube", "dQw4w9WgXcQ")]);
        assert_eq!(yt[0].url, "https://music.youtube.com/watch?v=dQw4w9WgXcQ");
        let ya = build_links(E::Album, &[p("serene.youtube", "MPREb_abcdEFGH123")]);
        assert_eq!(
            ya[0].url,
            "https://music.youtube.com/browse/MPREb_abcdEFGH123"
        );
        let yr = build_links(
            E::Artist,
            &[p("serene.youtube", "UCabcdefghijklmnopqrstuv")],
        );
        assert_eq!(
            yr[0].url,
            "https://music.youtube.com/channel/UCabcdefghijklmnopqrstuv"
        );
    }

    #[test]
    fn bad_ids_and_unknown_plugins_make_no_link() {
        assert!(build_links(E::Track, &[p("serene.deezer", "abc/../x")]).is_empty());
        assert!(build_links(E::Track, &[p("serene.deezer", "")]).is_empty());
        assert!(build_links(E::Track, &[p("serene.musicbrainz", "not-a-uuid")]).is_empty());
        assert!(build_links(E::Track, &[p("someone.else", "123")]).is_empty());
        assert!(build_links(E::Track, &[p("serene.spotify", "short")]).is_empty());
        assert!(build_links(E::Playlist, &[p("serene.deezer", "123")]).is_empty());
    }

    #[test]
    fn one_link_per_service() {
        let links = build_links(
            E::Track,
            &[p("serene.deezer", "1"), p("serene.deezer", "2")],
        );
        assert_eq!(links.len(), 1);
        assert!(links[0].url.ends_with("/1"));
    }

    #[test]
    fn playlist_source_link() {
        let l = source_link(" https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M ").unwrap();
        assert_eq!(l.label, "Spotify");
        assert_eq!(
            l.url,
            "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M"
        );
        assert_eq!(
            source_link("https://www.youtube.com/playlist?list=PLx")
                .unwrap()
                .label,
            "YouTube"
        );
        assert_eq!(
            source_link("https://music.youtube.com/playlist?list=PLx")
                .unwrap()
                .label,
            "YouTube Music"
        );
        assert!(source_link("spotify:playlist:abc").is_none());
        assert!(source_link("http://example.com/x").is_none());
    }
}
