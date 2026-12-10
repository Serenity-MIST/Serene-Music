//! One-off repair for albums stored twice (two rows for one album).
//!
//! The save-time linking in the catalog now links a second source or edition
//! to the existing row; this repair merges the doubles that were written
//! before that. It reuses [`SqliteStore::merge_entities_in`], so the double
//! gets `merged_into` = kept (and the change goes to the outbox, so sync
//! spreads it), and its songs, saves, provider links, pin and edits move to
//! the kept row.
//!
//! It runs once per device (a device setting is the flag, written in the same
//! transaction as the merges) when the database is opened.

use super::*;
use serene_catalog::linking::{
    AlbumFacts, albums_share_artist, credit_names, edition_only_difference,
};
use serene_catalog::normalise::{normalise_upc, title_key};
use std::collections::{HashMap, HashSet};

/// Device setting set once the repair has run on this device.
pub(crate) const REPAIR_FLAG: &str = "repair.album_doubles.v1";

/// Two held song lists count as one list when this share (of the shorter
/// list) is the same songs.
const SAME_LIST_SHARE: f32 = 0.75;
/// Declared song counts closer than this (smaller / larger) can be one album.
const SAME_COUNT_RATIO: f32 = 0.6;

struct Row {
    album: Album,
    facts: AlbumFacts,
    /// Normalised "title + version" of every song the row holds.
    songs: HashSet<String>,
    saved: bool,
    /// Latest play of the album as a context (what Home's list is ordered by).
    last_played: i64,
}

fn is_single(a: &Album) -> bool {
    a.album_type == Some(AlbumType::Single)
}

/// Whether two rows are one album: the same title (or the same title with an
/// edition label), a shared artist, and song lists that agree.
fn same_album(a: &Row, b: &Row) -> bool {
    if let (Some(x), Some(y)) = (
        a.album.upc.as_deref().and_then(normalise_upc),
        b.album.upc.as_deref().and_then(normalise_upc),
    ) {
        if x == y {
            return true;
        }
    }
    let (ta, tb) = (&a.facts.title, &b.facts.title);
    let exact = !ta.base.is_empty() && ta.base == tb.base && ta.version == tb.version;
    let edition = edition_only_difference(ta, tb);
    if !exact && !edition {
        return false;
    }
    if !albums_share_artist(&a.facts, &b.facts) {
        return false;
    }
    // A single next to a full album is a different release, even when the
    // title song is on both.
    if is_single(&a.album) != is_single(&b.album) {
        return false;
    }
    let (la, lb) = (a.songs.len(), b.songs.len());
    if la == 0 || lb == 0 {
        // A row with no songs loses nothing by merging, but with nothing to
        // compare an edition label cannot be judged: only equal titles, and
        // years that do not contradict each other.
        let years_ok = match (a.facts.year, b.facts.year) {
            (Some(x), Some(y)) => (x - y).abs() <= 1,
            _ => true,
        };
        return exact && years_ok;
    }
    let both = a.songs.intersection(&b.songs).count();
    if edition {
        // A real deluxe edition has songs the standard one lacks: only
        // near-identical lists (and equal counts) are the same album.
        return la == lb
            && both * 10 >= la * 9
            && a.facts
                .track_count
                .zip(b.facts.track_count)
                .is_none_or(|(x, y)| x == y);
    }
    if (both as f32) < SAME_LIST_SHARE * la.min(lb) as f32 {
        return false;
    }
    match (a.facts.track_count, b.facts.track_count) {
        (Some(x), Some(y)) => x.min(y) as f32 >= SAME_COUNT_RATIO * x.max(y) as f32,
        _ => true,
    }
}

fn load_rows(conn: &Connection) -> Result<Vec<Row>> {
    let albums = query_albums(
        conn,
        "WHERE al.deleted = 0 AND al.merged_into IS NULL ORDER BY al.pk",
        params![],
    )?;
    // Only titles seen more than once can have a double.
    let mut by_base: HashMap<String, usize> = HashMap::new();
    for a in &albums {
        *by_base.entry(title_key(&a.title, true).base).or_default() += 1;
    }
    let mut rows = Vec::new();
    for album in albums {
        let facts = AlbumFacts::of_album(&album);
        if facts.title.base.is_empty() || by_base[&facts.title.base] < 2 {
            continue;
        }
        let mut facts = facts;
        let mut songs = HashSet::new();
        {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT title, artist_display FROM tracks \
                     WHERE album_id = ?1 AND deleted = 0 AND merged_into IS NULL",
                )
                .db()?;
            let found = stmt
                .query_map([album.id.as_str()], |r| {
                    Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                })
                .db()?
                .collect::<rusqlite::Result<Vec<_>>>()
                .db()?;
            for (title, credit) in found {
                let k = title_key(&title, false);
                songs.insert(format!("{}|{}", k.base, k.version.join(",")));
                for n in credit_names(&credit) {
                    if !facts.names.contains(&n) {
                        facts.names.push(n);
                    }
                }
            }
        }
        let saved: bool = conn
            .query_row(
                "SELECT EXISTS(SELECT 1 FROM saved_albums WHERE album_id = ?1 AND deleted = 0)",
                [album.id.as_str()],
                |r| r.get(0),
            )
            .db()?;
        let last_played: i64 = conn
            .query_row(
                "SELECT COALESCE(MAX(started_at), 0) FROM play_events \
                 WHERE context_type = 'album' AND context_id = ?1 AND private = 0",
                [album.id.as_str()],
                |r| r.get(0),
            )
            .db()?;
        rows.push(Row {
            album,
            facts,
            songs,
            saved,
            last_played,
        });
    }
    Ok(rows)
}

/// Pairs (double, kept) to merge. The kept row of a group is the one Home's
/// list already shows first (played most recently), then the one with more
/// songs, then a saved one, then the older one. Every other row is compared
/// with the kept row itself, never through a chain.
fn plan(conn: &Connection) -> Result<Vec<(SereneId, SereneId)>> {
    let mut rows = load_rows(conn)?;
    rows.sort_by(|a, b| {
        b.last_played
            .cmp(&a.last_played)
            .then(b.songs.len().cmp(&a.songs.len()))
            .then(b.saved.cmp(&a.saved))
            .then(a.album.created_at.cmp(&b.album.created_at))
            .then(a.album.id.as_str().cmp(b.album.id.as_str()))
    });
    let mut out = Vec::new();
    while !rows.is_empty() {
        let kept = rows.remove(0);
        let (same, rest): (Vec<Row>, Vec<Row>) =
            rows.into_iter().partition(|r| same_album(&kept, r));
        for d in same {
            out.push((d.album.id.clone(), kept.album.id.clone()));
        }
        rows = rest;
    }
    Ok(out)
}

impl SqliteStore {
    /// Merge every double now, in one transaction (the repair that runs once
    /// per device at open, callable again by hand). Returns (double, kept) for
    /// each merge. Running it again finds nothing to do.
    pub fn merge_album_doubles(&self) -> Result<Vec<(SereneId, SereneId)>> {
        self.write(|ctx| Self::merge_album_doubles_in(ctx, false))
    }

    fn merge_album_doubles_in(ctx: &Ctx, set_flag: bool) -> Result<Vec<(SereneId, SereneId)>> {
        let pairs = plan(ctx.tx)?;
        for (from, into) in &pairs {
            Self::merge_entities_in(ctx, EntityType::Album, "albums", from, into)?;
            tracing::info!(%from, %into, "album doubles: merged");
        }
        if set_flag {
            ctx.tx
                .execute(
                    "INSERT INTO device_settings (key, value_json) VALUES (?1, 'true') \
                     ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json",
                    params![REPAIR_FLAG],
                )
                .db()?;
        }
        Ok(pairs)
    }

    /// Run the repair once on this device. Never fails the caller: a failed
    /// run is rolled back whole and tried again at the next start.
    // Held for a later version: not run at open, so unused outside tests.
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) fn repair_album_doubles_once(&self) {
        let done: Result<bool> = self.read(|c| {
            c.query_row(
                "SELECT EXISTS(SELECT 1 FROM device_settings WHERE key = ?1)",
                params![REPAIR_FLAG],
                |r| r.get(0),
            )
            .db()
        });
        match done {
            Ok(true) => {}
            Ok(false) => match self.write(|ctx| Self::merge_album_doubles_in(ctx, true)) {
                Ok(pairs) => tracing::info!(merged = pairs.len(), "album doubles: repair done"),
                Err(e) => tracing::warn!("album doubles: repair skipped: {e}"),
            },
            Err(e) => tracing::warn!("album doubles: repair skipped: {e}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use crate::SqliteStore;
    use crate::db::SqlResultExt;
    use crate::tests_common::{artist, store, track};
    use serene_types::traits::LibraryStore;
    use serene_types::*;

    fn sid(s: &str) -> SereneId {
        SereneId::from(s)
    }

    fn credit(a: &Artist) -> ArtistCredit {
        ArtistCredit {
            artist_id: a.id.clone(),
            name: a.name.clone(),
            featured: false,
        }
    }

    async fn put_artist(s: &SqliteStore, id: &str, name: &str) -> Artist {
        let a = artist(id, name);
        s.upsert_artist(&a).await.unwrap();
        a
    }

    async fn put_album(
        s: &SqliteStore,
        id: &str,
        title: &str,
        credits: &[&Artist],
        count: Option<u32>,
    ) {
        s.upsert_album(&Album {
            id: sid(id),
            title: title.into(),
            artist_display: credits
                .iter()
                .map(|a| a.name.clone())
                .collect::<Vec<_>>()
                .join(" & "),
            artists: credits.iter().map(|a| credit(a)).collect(),
            track_count: count,
            created_at: 1,
            ..Default::default()
        })
        .await
        .unwrap();
    }

    async fn put_song(s: &SqliteStore, id: &str, title: &str, a: &Artist, album: &str) {
        let mut t = track(id, title, a);
        t.album_id = Some(sid(album));
        s.upsert_track(&t).await.unwrap();
    }

    fn play(id: &str, track: &str, at: i64, album: &str) -> PlayEvent {
        PlayEvent {
            id: sid(id),
            track_id: sid(track),
            device_id: DeviceId("dev".into()),
            started_at: at,
            seconds_played: 60,
            track_duration_ms: Some(200_000),
            completed: true,
            skipped: false,
            private: false,
            context_type: Some(ContextType::Album),
            context_id: Some(album.to_string()),
            plugin_id: Some("serene.test".into()),
            tz_offset_min: 0,
        }
    }

    fn merged_into(s: &SqliteStore, id: &str) -> Option<String> {
        s.read(|c| {
            c.query_row("SELECT merged_into FROM albums WHERE id = ?1", [id], |r| {
                r.get(0)
            })
            .db()
        })
        .unwrap()
    }

    fn live_albums(s: &SqliteStore) -> i64 {
        s.read(|c| {
            c.query_row(
                "SELECT count(*) FROM albums WHERE deleted = 0 AND merged_into IS NULL",
                [],
                |r| r.get(0),
            )
            .db()
        })
        .unwrap()
    }

    fn forget_repair_flag(s: &SqliteStore) {
        s.write(|ctx| {
            ctx.tx
                .execute(
                    "DELETE FROM device_settings WHERE key = ?1",
                    [super::REPAIR_FLAG],
                )
                .db()?;
            Ok(())
        })
        .unwrap();
    }

    /// Kept: "Kelvin Momo" with three songs. Double: the same album credited
    /// "Kelvin Momo & Babalwa M", holding two of the songs as rows of its own.
    async fn doubled(s: &SqliteStore) -> (Artist, Artist) {
        let kelvin = put_artist(s, "ar-k", "Kelvin Momo").await;
        let babalwa = put_artist(s, "ar-b", "Babalwa M").await;
        put_album(s, "al-keep", "Amukelani", &[&kelvin], None).await;
        put_album(s, "al-dup", "Amukelani", &[&babalwa, &kelvin], None).await;
        for (i, t) in ["Song One", "Song Two", "Song Three"].iter().enumerate() {
            put_song(s, &format!("k{i}"), t, &kelvin, "al-keep").await;
        }
        put_song(s, "d0", "Song One", &kelvin, "al-dup").await;
        put_song(s, "d1", "Song Two", &kelvin, "al-dup").await;
        (kelvin, babalwa)
    }

    #[tokio::test]
    async fn the_repair_merges_a_double_and_keeps_everything_on_the_kept_row() {
        let s = store();
        doubled(&s).await;
        // The kept row is the one played most recently as an album.
        s.record_play(&play("p-keep", "k0", 2_000, "al-keep"))
            .await
            .unwrap();
        s.record_play(&play("p-dup", "d0", 1_000, "al-dup"))
            .await
            .unwrap();
        s.like_track(&sid("d0")).await.unwrap();
        s.save_album(&sid("al-dup")).await.unwrap();
        s.pin(EntityType::Album, "al-dup").await.unwrap();
        s.link_provider(&ProviderLink {
            entity_type: EntityType::Album,
            plugin_id: "serene.deezer".into(),
            provider_ref: "dz1".into(),
            entity_id: sid("al-dup"),
            match_method: MatchMethod::Fuzzy,
            confidence: 0.9,
        })
        .await
        .unwrap();
        let pl = s.create_playlist("P", None).await.unwrap();
        s.add_to_playlist(&pl.id, &[sid("d1")], InsertAt::End)
            .await
            .unwrap();

        let pairs = s.merge_album_doubles().unwrap();
        assert_eq!(pairs, vec![(sid("al-dup"), sid("al-keep"))]);

        // the double is marked merged (a tombstone that sync spreads)
        assert_eq!(merged_into(&s, "al-dup").as_deref(), Some("al-keep"));
        assert_eq!(live_albums(&s), 1);
        let outbox: i64 = s
            .read(|c| {
                c.query_row(
                    "SELECT count(*) FROM sync_outbox WHERE table_name = 'albums' \
                     AND row_key_json LIKE '%al-dup%'",
                    [],
                    |r| r.get(0),
                )
                .db()
            })
            .unwrap();
        assert_eq!(outbox, 1);
        // songs
        let held = s.album_tracks(&sid("al-keep")).await.unwrap();
        assert_eq!(held.len(), 5);
        // likes and saves
        assert!(s.is_liked(&sid("d0")).await.unwrap());
        assert!(s.is_album_saved(&sid("al-keep")).await.unwrap());
        // provider link
        assert_eq!(
            s.find_by_provider(EntityType::Album, "serene.deezer", "dz1")
                .await
                .unwrap(),
            Some(sid("al-keep"))
        );
        // the playlist entry still points at a song of the kept album
        let items = s.playlist_items(&pl.id).await.unwrap();
        assert_eq!(items[0].track.id, sid("d1"));
        assert_eq!(items[0].track.album_id, Some(sid("al-keep")));
        // pin
        let pins = s.pins().await.unwrap();
        assert_eq!(pins.len(), 1);
        assert_eq!(pins[0].entity_id, "al-keep");
        // plays are untouched and count for the kept album, once
        assert_eq!(
            s.play_events(TimeRange::default(), false)
                .await
                .unwrap()
                .len(),
            2
        );
        let recent = s.recently_played(10).await.unwrap();
        assert_eq!(recent.len(), 1);
        assert_eq!(recent[0].context_id, "al-keep");
    }

    #[tokio::test]
    async fn a_real_deluxe_edition_with_a_different_tracklist_stays_apart() {
        let s = store();
        let kelvin = put_artist(&s, "ar-k", "Kelvin Momo").await;
        put_album(&s, "al-std", "Amukelani", &[&kelvin], Some(3)).await;
        put_album(&s, "al-dlx", "Amukelani (Deluxe)", &[&kelvin], Some(5)).await;
        for (i, t) in ["One", "Two", "Three"].iter().enumerate() {
            put_song(&s, &format!("s{i}"), t, &kelvin, "al-std").await;
            put_song(&s, &format!("x{i}"), t, &kelvin, "al-dlx").await;
        }
        put_song(&s, "x3", "Four", &kelvin, "al-dlx").await;
        put_song(&s, "x4", "Five", &kelvin, "al-dlx").await;
        // same title, same artist, but a different set of songs: not one album
        put_album(&s, "al-other", "Amukelani", &[&kelvin], Some(3)).await;
        for (i, t) in ["Red", "Green", "Blue"].iter().enumerate() {
            put_song(&s, &format!("o{i}"), t, &kelvin, "al-other").await;
        }
        assert!(s.merge_album_doubles().unwrap().is_empty());
        assert_eq!(live_albums(&s), 3);
    }

    #[tokio::test]
    async fn a_deluxe_label_with_the_same_songs_is_one_album() {
        let s = store();
        let kelvin = put_artist(&s, "ar-k", "Kelvin Momo").await;
        put_album(&s, "al-a", "Amukelani", &[&kelvin], Some(2)).await;
        put_album(
            &s,
            "al-b",
            "Amukelani (Deluxe Edition)",
            &[&kelvin],
            Some(2),
        )
        .await;
        for (i, t) in ["One", "Two"].iter().enumerate() {
            put_song(&s, &format!("a{i}"), t, &kelvin, "al-a").await;
            put_song(&s, &format!("b{i}"), t, &kelvin, "al-b").await;
        }
        assert_eq!(s.merge_album_doubles().unwrap().len(), 1);
        assert_eq!(live_albums(&s), 1);
    }

    #[tokio::test]
    async fn a_single_is_not_merged_into_its_album() {
        let s = store();
        let kelvin = put_artist(&s, "ar-k", "Kelvin Momo").await;
        put_album(&s, "al-album", "Amukelani", &[&kelvin], None).await;
        s.upsert_album(&Album {
            id: sid("al-single"),
            title: "Amukelani - Single".into(),
            artist_display: "Kelvin Momo".into(),
            artists: vec![credit(&kelvin)],
            album_type: Some(AlbumType::Single),
            created_at: 1,
            ..Default::default()
        })
        .await
        .unwrap();
        put_song(&s, "a0", "Amukelani", &kelvin, "al-album").await;
        put_song(&s, "a1", "Other", &kelvin, "al-album").await;
        put_song(&s, "s0", "Amukelani", &kelvin, "al-single").await;
        assert!(s.merge_album_doubles().unwrap().is_empty());
    }

    #[tokio::test]
    async fn different_artists_are_never_merged() {
        let s = store();
        let a = put_artist(&s, "ar-a", "Artist A").await;
        let b = put_artist(&s, "ar-b", "Artist B").await;
        put_album(&s, "al-a", "Greatest Hits", &[&a], None).await;
        put_album(&s, "al-b", "Greatest Hits", &[&b], None).await;
        put_song(&s, "a0", "Same Song", &a, "al-a").await;
        put_song(&s, "b0", "Same Song", &b, "al-b").await;
        assert!(s.merge_album_doubles().unwrap().is_empty());
    }

    #[tokio::test]
    async fn the_repair_is_idempotent_and_runs_once_per_device() {
        let s = store();
        // the repair is not run at open any more: run it on the empty
        // database to set the flag, as the open used to
        s.repair_album_doubles_once();
        doubled(&s).await;
        assert_eq!(live_albums(&s), 2, "the flag stops a second run at open");
        s.repair_album_doubles_once();
        assert_eq!(live_albums(&s), 2);

        forget_repair_flag(&s);
        s.repair_album_doubles_once();
        assert_eq!(live_albums(&s), 1);
        // a new double after the flag is set is left alone until asked
        put_album(
            &s,
            "al-late",
            "Amukelani",
            &[&artist("ar-k", "Kelvin Momo")],
            None,
        )
        .await;
        s.repair_album_doubles_once();
        assert_eq!(live_albums(&s), 2);
        // and merging by hand twice does the work once
        assert!(!s.merge_album_doubles().unwrap().is_empty());
        assert!(s.merge_album_doubles().unwrap().is_empty());
        assert_eq!(live_albums(&s), 1);
    }
}
