//! One artist stored twice becomes one again.
//!
//! It happens when two devices save the same artist before they sync, and when
//! a catalogue has two ids for one person. Two rows of one name are joined when
//! nothing says that they are two people, which is also how a new item finds
//! its artist (`find_artist` in the catalog). When a catalogue gives them two
//! ids, their music has to show that it is one person; without that they stay
//! apart, because two people can have one name.
//!
//! A row always goes into an older one, so two devices that do this at the
//! same time cannot point two rows at each other.

use super::*;
use serene_catalog::normalise::{normalise, title_key};
use std::collections::{HashMap, HashSet};

/// Catalogues that give every artist one id (as in the catalog's ingest).
const ONE_ID_PER_ARTIST: [&str; 3] = ["serene.deezer", "serene.itunes", "serene.musicbrainz"];
/// Songs of one title are one recording when their lengths are this close.
const SAME_LENGTH_MS: i64 = 3000;
/// This many of the same people on their songs.
const SHARED_PEOPLE: usize = 2;
/// Album names that many artists use.
const ANYONES_ALBUM: [&str; 8] = [
    "greatest hits",
    "the best of",
    "best of",
    "essentials",
    "the collection",
    "singles",
    "unplugged",
    "untitled",
];
/// Not people.
const NOBODY: [&str; 4] = ["various artists", "various", "unknown artist", "unknown"];

/// What [`SqliteStore::join_artist_doubles`] did.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct ArtistJoins {
    pub joined: Vec<(SereneId, SereneId)>,
    /// Rows of a name that is there more than once, but with nothing to show
    /// that they are one person.
    pub kept_apart: usize,
}

struct Row {
    id: String,
    created_at: i64,
    mbid: Option<String>,
    /// (catalogue, id there)
    refs: HashSet<(String, String)>,
    tracks: HashSet<String>,
    albums: HashSet<String>,
    isrcs: HashSet<String>,
    songs: HashMap<String, Vec<i64>>,
    album_names: HashSet<String>,
    people: HashSet<String>,
}

#[derive(PartialEq)]
enum Doubt {
    None,
    /// A catalogue has two ids.
    TwoIds,
    /// MusicBrainz has two people; its ids are looked after by hand.
    TwoPeople,
}

fn doubt(a: &Row, b: &Row) -> Doubt {
    let differ = |plugin: &str| {
        let of = |r: &Row| -> HashSet<String> {
            let mine = r.refs.iter().filter(|(p, _)| p == plugin);
            mine.map(|(_, i)| i.clone()).collect()
        };
        let (x, y) = (of(a), of(b));
        !x.is_empty() && !y.is_empty() && x.is_disjoint(&y)
    };
    if a.mbid.is_some() && b.mbid.is_some() && a.mbid != b.mbid {
        Doubt::TwoPeople
    } else if ONE_ID_PER_ARTIST.iter().any(|p| differ(p)) {
        Doubt::TwoIds
    } else {
        Doubt::None
    }
}

/// Their music shows that they are one person.
fn proven(a: &Row, b: &Row, doubt: &Doubt) -> bool {
    let same_song = || {
        a.songs.iter().any(|(title, x)| {
            b.songs.get(title).is_some_and(|y| {
                x.iter()
                    .any(|m| y.iter().any(|n| (m - n).abs() <= SAME_LENGTH_MS))
            })
        })
    };
    if !a.tracks.is_disjoint(&b.tracks)
        || !a.albums.is_disjoint(&b.albums)
        || !a.isrcs.is_disjoint(&b.isrcs)
        || same_song()
    {
        return true;
    }
    *doubt != Doubt::TwoPeople
        && (!a.album_names.is_disjoint(&b.album_names)
            || a.people.intersection(&b.people).count() >= SHARED_PEOPLE)
}

fn strings(conn: &Connection, sql: &str, id: &str) -> Result<Vec<String>> {
    conn.prepare_cached(sql)
        .db()?
        .query_map([id], |r| r.get(0))
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()
}

fn load(
    conn: &Connection,
    id: String,
    name: &str,
    created_at: i64,
    mbid: Option<String>,
) -> Result<Row> {
    let mut row = Row {
        created_at,
        mbid: mbid
            .map(|m| m.trim().to_lowercase())
            .filter(|m| !m.is_empty()),
        refs: HashSet::new(),
        tracks: HashSet::new(),
        albums: HashSet::new(),
        isrcs: HashSet::new(),
        songs: HashMap::new(),
        album_names: HashSet::new(),
        people: HashSet::new(),
        id,
    };
    let mut stmt = conn
        .prepare_cached(
            "SELECT plugin_id, provider_ref FROM provider_links \
             WHERE entity_type = 'artist' AND entity_id = ?1 AND deleted = 0",
        )
        .db()?;
    row.refs = stmt
        .query_map([&row.id], |r| Ok((r.get(0)?, r.get(1)?)))
        .db()?
        .collect::<rusqlite::Result<HashSet<_>>>()
        .db()?;
    let mut stmt = conn
        .prepare_cached(
            "SELECT DISTINCT t.id, t.title, t.duration_ms, t.isrc FROM track_artists ta \
             JOIN tracks t ON t.id = ta.track_id \
             WHERE ta.artist_id = ?1 AND t.deleted = 0 AND t.merged_into IS NULL",
        )
        .db()?;
    let found = stmt
        .query_map([&row.id], |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<i64>>(2)?,
                r.get::<_, Option<String>>(3)?,
            ))
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    for (id, title, ms, isrc) in found {
        let k = title_key(&title, false);
        if let Some(ms) = ms.filter(|_| !k.base.is_empty()) {
            let key = format!("{}|{}", k.base, k.version.join(","));
            row.songs.entry(key).or_default().push(ms);
        }
        row.isrcs.extend(isrc);
        row.tracks.insert(id);
    }
    let mut stmt = conn
        .prepare_cached(
            "SELECT DISTINCT al.id, al.title FROM album_artists aa \
             JOIN albums al ON al.id = aa.album_id \
             WHERE aa.artist_id = ?1 AND al.deleted = 0 AND al.merged_into IS NULL",
        )
        .db()?;
    let found = stmt
        .query_map([&row.id], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
        })
        .db()?
        .collect::<rusqlite::Result<Vec<_>>>()
        .db()?;
    for (id, title) in found {
        row.albums.insert(id);
        let base = title_key(&title, true).base;
        if base.chars().count() >= 5 && base != name && !ANYONES_ALBUM.contains(&base.as_str()) {
            row.album_names.insert(base);
        }
    }
    let with = strings(
        conn,
        "SELECT DISTINCT o.name FROM track_artists ta \
         JOIN tracks t ON t.id = ta.track_id AND t.deleted = 0 AND t.merged_into IS NULL \
         JOIN track_artists oa ON oa.track_id = ta.track_id AND oa.artist_id != ta.artist_id \
         JOIN artists o ON o.id = oa.artist_id WHERE ta.artist_id = ?1",
        &row.id,
    )?;
    row.people = with
        .iter()
        .map(|n| normalise(n))
        .filter(|n| !n.is_empty() && n != name && !NOBODY.contains(&n.as_str()))
        .collect();
    Ok(row)
}

/// (newer, older) for the next two rows of `group` that are one person.
fn next_pair(group: &[Row]) -> Option<(usize, usize)> {
    let mut plain: Option<(usize, usize, usize)> = None;
    for (newer, b) in group.iter().enumerate() {
        for (older, a) in group[..newer].iter().enumerate() {
            let d = doubt(a, b);
            if proven(a, b, &d) {
                return Some((newer, older));
            }
            // Nothing against it. With two people of the name to choose from,
            // the one with more songs, as for a new song.
            let songs = a.tracks.len().max(b.tracks.len());
            if d == Doubt::None && plain.is_none_or(|(_, _, most)| songs > most) {
                plain = Some((newer, older, songs));
            }
        }
    }
    plain.map(|(newer, older, _)| (newer, older))
}

impl Row {
    /// What the other one had is now here too.
    fn take(&mut self, other: Row) {
        self.mbid = self.mbid.take().or(other.mbid);
        self.refs.extend(other.refs);
        self.tracks.extend(other.tracks);
        self.albums.extend(other.albums);
        self.isrcs.extend(other.isrcs);
        for (title, ms) in other.songs {
            self.songs.entry(title).or_default().extend(ms);
        }
        self.album_names.extend(other.album_names);
        self.people.extend(other.people);
    }
}

fn plan(conn: &Connection) -> Result<ArtistJoins> {
    let mut by_name: HashMap<String, Vec<(String, i64, Option<String>)>> = HashMap::new();
    let mut stmt = conn
        .prepare_cached(
            "SELECT id, name, created_at, mbid FROM artists \
             WHERE deleted = 0 AND merged_into IS NULL",
        )
        .db()?;
    let mut rows = stmt.query([]).db()?;
    while let Some(r) = rows.next().db()? {
        let name = normalise(&r.get::<_, String>(1).db()?);
        if !name.is_empty() {
            let row = (r.get(0).db()?, r.get(2).db()?, r.get(3).db()?);
            by_name.entry(name).or_default().push(row);
        }
    }
    let mut out = ArtistJoins::default();
    for (name, found) in by_name.into_iter().filter(|(_, v)| v.len() > 1) {
        let mut group = found
            .into_iter()
            .map(|(id, at, mbid)| load(conn, id, &name, at, mbid))
            .collect::<Result<Vec<_>>>()?;
        group.sort_by(|a, b| (a.created_at, &a.id).cmp(&(b.created_at, &b.id)));
        while let Some((newer, older)) = next_pair(&group) {
            let from = group.remove(newer);
            let pair = (from.id.clone(), group[older].id.clone());
            out.joined.push((SereneId(pair.0), SereneId(pair.1)));
            group[older].take(from);
        }
        out.kept_apart += group.len() - 1;
    }
    Ok(out)
}

impl SqliteStore {
    /// Join every artist that is stored more than once. Cheap when there is
    /// none: only names are read then. Doing it again finds nothing.
    pub fn join_artist_doubles(&self) -> Result<ArtistJoins> {
        let todo = self.read_long(plan)?;
        if todo.joined.is_empty() {
            return Ok(todo);
        }
        self.write(|ctx| {
            for (from, into) in &todo.joined {
                // Known to be them now: not a guess by name that a later song
                // may undo (`linked_by_name_only` in the catalog).
                ctx.tx
                    .execute(
                        "UPDATE provider_links SET match_method = 'manual', confidence = 1.0 \
                         WHERE entity_type = 'artist' AND entity_id = ?1 AND deleted = 0",
                        [from.as_str()],
                    )
                    .db()?;
                Self::merge_entities_in(ctx, EntityType::Artist, "artists", from, into)?;
                tracing::info!(%from, %into, "artist stored twice: joined");
            }
            Ok(())
        })?;
        Ok(todo)
    }
}

#[cfg(test)]
mod tests {
    use super::ArtistJoins;
    use crate::SqliteStore;
    use crate::tests_common::{artist, store, track};
    use serene_types::traits::{LibraryStore, SyncStore};
    use serene_types::*;

    async fn put(s: &SqliteStore, id: &str, name: &str, at: i64) -> Artist {
        let a = Artist {
            created_at: at,
            ..artist(id, name)
        };
        s.upsert_artist(&a).await.unwrap();
        a
    }

    async fn song(s: &SqliteStore, id: &str, title: &str, by: &[&Artist], ms: u64) {
        let mut t = track(id, title, by[0]);
        t.duration_ms = Some(ms);
        t.artists = by
            .iter()
            .map(|a| ArtistCredit {
                artist_id: a.id.clone(),
                name: a.name.clone(),
                featured: false,
            })
            .collect();
        s.upsert_track(&t).await.unwrap();
    }

    async fn link(s: &SqliteStore, plugin: &str, r: &str, a: &Artist, confidence: f32) {
        s.link_provider(&ProviderLink {
            entity_type: EntityType::Artist,
            plugin_id: plugin.into(),
            provider_ref: r.into(),
            entity_id: a.id.clone(),
            match_method: MatchMethod::Fuzzy,
            confidence,
        })
        .await
        .unwrap();
    }

    fn pairs(j: &ArtistJoins) -> Vec<(&str, &str)> {
        j.joined
            .iter()
            .map(|(f, i)| (f.as_str(), i.as_str()))
            .collect()
    }

    #[tokio::test]
    async fn saved_on_two_devices_is_one_artist_and_goes_to_the_other_device() {
        let s = store();
        let pc = put(&s, "pc", "Nova Lights", 20).await;
        let phone = put(&s, "phone", "NOVA lights", 10).await;
        song(&s, "t1", "First Light", &[&pc], 200_000).await;
        song(&s, "t2", "Harbour", &[&phone], 180_000).await;
        link(&s, "serene.deezer", "1", &pc, 1.0).await;
        assert_eq!(pairs(&s.join_artist_doubles().unwrap()), [("pc", "phone")]);
        assert_eq!(s.artist(&pc.id).await.unwrap().unwrap().id, phone.id);
        assert_eq!(s.artist_tracks(&phone.id, 10).await.unwrap().len(), 2);
        let found = s.find_by_provider(EntityType::Artist, "serene.deezer", "1");
        assert_eq!(found.await.unwrap(), Some(phone.id));
        let sent = s.outbox(100).await.unwrap();
        assert!(
            sent.iter()
                .any(|o| o.table_name == "artists" && o.payload["merged_into"] == "phone")
        );
        // Again: nothing left to do.
        assert_eq!(s.join_artist_doubles().unwrap(), ArtistJoins::default());
    }

    #[tokio::test]
    async fn two_ids_without_proof_stay_two_people() {
        let s = store();
        let a = put(&s, "a", "Nova", 1).await;
        let b = put(&s, "b", "Nova", 2).await;
        song(&s, "t1", "First Light", &[&a], 200_000).await;
        song(&s, "t2", "Harbour", &[&b], 200_000).await;
        // The same title, another song.
        song(&s, "t3", "Intro", &[&a], 60_000).await;
        song(&s, "t4", "Intro", &[&b], 95_000).await;
        link(&s, "serene.deezer", "1", &a, 1.0).await;
        link(&s, "serene.deezer", "2", &b, 1.0).await;
        let j = s.join_artist_doubles().unwrap();
        assert_eq!((j.joined.len(), j.kept_apart), (0, 1));
    }

    #[tokio::test]
    async fn two_ids_are_one_person_when_their_music_says_so() {
        // The same recording on both.
        let s = store();
        let (a, b) = (put(&s, "a", "Nova", 1).await, put(&s, "b", "Nova", 2).await);
        song(&s, "t1", "Harbour", &[&a], 200_000).await;
        song(&s, "t2", "Harbour", &[&b], 201_000).await;
        link(&s, "serene.deezer", "1", &a, 1.0).await;
        link(&s, "serene.deezer", "2", &b, 0.85).await;
        assert_eq!(pairs(&s.join_artist_doubles().unwrap()), [("b", "a")]);
        // Sure now, so the next song from that id does not split them again.
        let links = s.provider_links(EntityType::Artist, &a.id).await.unwrap();
        assert_eq!(links.len(), 2);
        assert!(links.iter().all(|l| l.confidence == 1.0));

        // Different songs, made with the same people.
        let s = store();
        let (a, b) = (put(&s, "a", "Nova", 1).await, put(&s, "b", "Nova", 2).await);
        let (x, y) = (put(&s, "x", "Ada", 1).await, put(&s, "y", "Bo", 1).await);
        song(&s, "t1", "One", &[&a, &x], 200_000).await;
        song(&s, "t2", "Two", &[&a, &y], 200_000).await;
        song(&s, "t3", "Three", &[&b, &x, &y], 200_000).await;
        link(&s, "serene.deezer", "1", &a, 1.0).await;
        link(&s, "serene.deezer", "2", &b, 1.0).await;
        assert_eq!(pairs(&s.join_artist_doubles().unwrap()), [("b", "a")]);
    }

    #[tokio::test]
    async fn a_song_that_named_both_names_them_once() {
        let s = store();
        let (a, b) = (put(&s, "a", "Nova", 1).await, put(&s, "b", "Nova", 2).await);
        song(&s, "t1", "Harbour", &[&a, &b], 200_000).await;
        link(&s, "serene.deezer", "1", &a, 1.0).await;
        link(&s, "serene.deezer", "2", &b, 1.0).await;
        s.join_artist_doubles().unwrap();
        let t = s.track(&SereneId::from("t1")).await.unwrap().unwrap();
        assert_eq!(t.artists.len(), 1);
        assert_eq!(t.artists[0].artist_id, a.id);
    }

    #[tokio::test]
    async fn a_name_without_an_id_goes_to_the_one_with_more_songs() {
        let s = store();
        let a = put(&s, "a", "Nova", 1).await;
        let b = put(&s, "b", "Nova", 2).await;
        let c = put(&s, "c", "Nova", 3).await;
        song(&s, "t1", "One", &[&a], 100_000).await;
        song(&s, "t2", "Two", &[&b], 100_000).await;
        song(&s, "t3", "Three", &[&b], 100_000).await;
        song(&s, "t4", "Four", &[&c], 100_000).await;
        link(&s, "serene.deezer", "1", &a, 1.0).await;
        link(&s, "serene.deezer", "2", &b, 1.0).await;
        let j = s.join_artist_doubles().unwrap();
        assert_eq!((pairs(&j), j.kept_apart), (vec![("c", "b")], 1));
    }
}
