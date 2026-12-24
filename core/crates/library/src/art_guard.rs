//! An artist picture comes from an artist lookup, never from an album cover
//! or a video thumbnail. These guards run inside the writes that could break
//! that (artist, album and song upserts, and sync pulls), so whatever order
//! rows arrive in, a cover never stays as an artist picture. Migration 0005
//! repairs rows written before the guards existed.

use crate::db::SqlResultExt;
use rusqlite::{Connection, params};
use serene_types::Result;
use std::collections::HashSet;

/// Video thumbnail URLs (YouTube-style sources) are never artist photos.
const THUMBNAIL_TEST: &str = "(artwork_url LIKE '%ytimg.com/vi/%' \
    OR artwork_url LIKE '%ytimg.com/vi_webp/%' \
    OR artwork_url LIKE '%youtube.com/vi/%')";

/// Clear this artist's picture when it is a thumbnail or the cover of one of
/// its own albums or songs.
pub(crate) fn clear_for_artist(conn: &Connection, artist_id: &str) -> Result<()> {
    let sql = format!(
        "UPDATE artists SET artwork_url = NULL WHERE id = ?1 AND artwork_url IS NOT NULL \
         AND ({THUMBNAIL_TEST} \
           OR artwork_url IN (SELECT al.artwork_url FROM album_artists aa \
                JOIN albums al ON al.id = aa.album_id \
                WHERE aa.artist_id = ?1 AND al.artwork_url IS NOT NULL) \
           OR artwork_url IN (SELECT t.artwork_url FROM track_artists ta \
                JOIN tracks t ON t.id = ta.track_id \
                WHERE ta.artist_id = ?1 AND t.artwork_url IS NOT NULL))"
    );
    conn.execute(&sql, params![artist_id]).db()?;
    Ok(())
}

/// A cover was just stored: no artist may use that same picture.
pub(crate) fn clear_for_cover(conn: &Connection, cover: Option<&str>) -> Result<()> {
    if let Some(url) = cover.filter(|u| !u.is_empty()) {
        conn.execute(
            "UPDATE artists SET artwork_url = NULL WHERE artwork_url = ?1",
            params![url],
        )
        .db()?;
    }
    Ok(())
}

/// [`clear_for_cover`] for many covers at once: one look at the artists
/// instead of one per cover.
pub(crate) fn clear_for_covers(conn: &Connection, covers: &HashSet<&str>) -> Result<()> {
    if covers.is_empty() {
        return Ok(());
    }
    let mut stmt = conn
        .prepare("SELECT DISTINCT artwork_url FROM artists WHERE artwork_url IS NOT NULL")
        .db()?;
    let pictures: Vec<String> = stmt
        .query_map([], |r| r.get(0))
        .db()?
        .collect::<std::result::Result<_, _>>()
        .db()?;
    for url in pictures.iter().filter(|u| covers.contains(u.as_str())) {
        clear_for_cover(conn, Some(url))?;
    }
    Ok(())
}

/// True when `url` is a video thumbnail or the cover of any album or song, so
/// it must not be shown as an artist picture (read-side check).
pub(crate) fn is_cover_art(conn: &Connection, url: &str) -> Result<bool> {
    let thumb: bool = conn
        .query_row(
            "SELECT ?1 LIKE '%ytimg.com/vi/%' OR ?1 LIKE '%ytimg.com/vi_webp/%' \
                 OR ?1 LIKE '%youtube.com/vi/%'",
            params![url],
            |r| r.get(0),
        )
        .db()?;
    if thumb {
        return Ok(true);
    }
    conn.query_row(
        "SELECT EXISTS (SELECT 1 FROM albums WHERE artwork_url = ?1) \
             OR EXISTS (SELECT 1 FROM tracks WHERE artwork_url = ?1)",
        params![url],
        |r| r.get(0),
    )
    .db()
}

#[cfg(test)]
mod tests {
    use crate::SqliteStore;
    use crate::db::SqlResultExt;
    use crate::tests_common::{artist, store, track};
    use serde_json::json;
    use serene_types::traits::{LibraryStore, SyncStore};
    use serene_types::*;

    const COVER: &str = "https://img.example/pisces.jpg";
    const PHOTO: &str = "https://img.example/babalwa.jpg";
    const THUMB: &str = "https://i.ytimg.com/vi/abc123/hqdefault.jpg";

    fn credit(a: &Artist) -> Vec<ArtistCredit> {
        vec![ArtistCredit {
            artist_id: a.id.clone(),
            name: a.name.clone(),
            featured: false,
        }]
    }

    fn album(id: &str, a: &Artist, art: Option<&str>) -> Album {
        Album {
            id: SereneId::from(id),
            title: "Pisces".into(),
            artist_display: a.name.clone(),
            artists: credit(a),
            artwork_url: art.map(str::to_string),
            ..Default::default()
        }
    }

    async fn art_of(s: &SqliteStore, id: &str) -> Option<String> {
        s.artist(&SereneId::from(id))
            .await
            .unwrap()
            .unwrap()
            .artwork_url
    }

    fn with_art(id: &str, art: &str) -> Artist {
        Artist {
            artwork_url: Some(art.into()),
            ..artist(id, "Babalwa M")
        }
    }

    #[tokio::test]
    async fn a_credit_created_artist_has_no_art() {
        let s = store();
        let a = artist("a1", "Babalwa M");
        s.upsert_artist(&a).await.unwrap();
        let mut t = track("t1", "Song", &a);
        t.artwork_url = Some(COVER.into());
        s.upsert_track(&t).await.unwrap();
        assert_eq!(art_of(&s, "a1").await, None);
    }

    #[tokio::test]
    async fn an_album_cover_never_stays_as_artist_art_in_any_order() {
        let s = store();
        // Album first, then the artist picture equal to its cover.
        let a = artist("a1", "Babalwa M");
        s.upsert_artist(&a).await.unwrap();
        s.upsert_album(&album("al1", &a, Some(COVER)))
            .await
            .unwrap();
        s.upsert_artist(&with_art("a1", COVER)).await.unwrap();
        assert_eq!(art_of(&s, "a1").await, None);
        // Artist picture first, then the album with that cover arrives.
        let b = artist("a2", "Other");
        s.upsert_artist(&with_art("a2", "https://img.example/x.jpg"))
            .await
            .unwrap();
        s.upsert_album(&album("al2", &b, Some("https://img.example/x.jpg")))
            .await
            .unwrap();
        assert_eq!(art_of(&s, "a2").await, None);
        // A song cover too.
        let c = artist("a3", "Third");
        s.upsert_artist(&with_art("a3", "https://img.example/y.jpg"))
            .await
            .unwrap();
        let mut t = track("t3", "Song", &c);
        t.artwork_url = Some("https://img.example/y.jpg".into());
        s.upsert_track(&t).await.unwrap();
        assert_eq!(art_of(&s, "a3").await, None);
        // A video thumbnail, and a genuine photo that is kept.
        s.upsert_artist(&with_art("a4", THUMB)).await.unwrap();
        assert_eq!(art_of(&s, "a4").await, None);
        s.upsert_artist(&with_art("a5", PHOTO)).await.unwrap();
        assert_eq!(art_of(&s, "a5").await.as_deref(), Some(PHOTO));
    }

    #[tokio::test]
    async fn a_synced_artist_row_with_a_cover_is_cleared() {
        let s = store();
        let a = artist("a1", "Babalwa M");
        s.upsert_artist(&a).await.unwrap();
        s.upsert_album(&album("al1", &a, Some(COVER)))
            .await
            .unwrap();
        let row = json!({"id": "a9", "name": "Babalwa M", "artwork_url": COVER,
            "created_at": 5, "updated_at": 100, "updated_by": "dev", "deleted": false});
        // Not an own work of a9, so the album pull is what clears it.
        s.apply_remote("artists", &[row]).await.unwrap();
        let alb = json!({"id": "al9", "title": "P2", "artist_display": "x", "artwork_url": COVER,
            "created_at": 5, "updated_at": 100, "updated_by": "dev", "deleted": false});
        s.apply_remote("albums", &[alb]).await.unwrap();
        assert_eq!(art_of(&s, "a9").await, None);
    }

    #[tokio::test]
    async fn the_repair_clears_covers_and_keeps_real_photos() {
        let s = store();
        let a = artist("a1", "Babalwa M");
        s.upsert_artist(&a).await.unwrap();
        s.upsert_album(&album("al1", &a, Some(COVER)))
            .await
            .unwrap();
        let mut t = track("t1", "Song", &a);
        t.artwork_url = Some("https://img.example/song.jpg".into());
        s.upsert_track(&t).await.unwrap();
        // Rows as older versions wrote them (straight into the table).
        s.write(|ctx| {
            for (id, art) in [
                ("a1", COVER),
                ("b1", "https://img.example/song.jpg"),
                ("c1", THUMB),
                ("d1", PHOTO),
            ] {
                ctx.tx
                    .execute(
                        "INSERT INTO artists (id, name, artwork_url, created_at, updated_at, \
                           updated_by, deleted) VALUES (?1, ?1, ?2, 1, 1, 'dev', 0) \
                         ON CONFLICT(id) DO UPDATE SET artwork_url = excluded.artwork_url",
                        rusqlite::params![id, art],
                    )
                    .db()?;
            }
            Ok(())
        })
        .unwrap();
        s.write(|ctx| {
            ctx.tx
                .execute_batch(include_str!(
                    "../migrations/0005_clear_artist_cover_art.sql"
                ))
                .db()
        })
        .unwrap();
        assert_eq!(art_of(&s, "a1").await, None);
        assert_eq!(art_of(&s, "b1").await, None);
        assert_eq!(art_of(&s, "c1").await, None);
        assert_eq!(art_of(&s, "d1").await.as_deref(), Some(PHOTO));
    }

    #[tokio::test]
    async fn recently_played_shows_no_album_cover_for_an_artist() {
        let s = store();
        let a = artist("a1", "Babalwa M");
        s.upsert_artist(&a).await.unwrap();
        let mut t = track("t1", "Song", &a);
        t.artwork_url = Some("https://img.example/song.jpg".into());
        s.upsert_track(&t).await.unwrap();
        // A bad row an older version wrote (unrelated album cover).
        s.write(|ctx| {
            ctx.tx
                .execute(
                    "UPDATE artists SET artwork_url = ?1 WHERE id = 'a1'",
                    [THUMB],
                )
                .db()?;
            Ok(())
        })
        .unwrap();
        let play = |id: &str| PlayEvent {
            id: SereneId::from(id),
            track_id: SereneId::from("t1"),
            device_id: DeviceId("dev".into()),
            started_at: 10,
            seconds_played: 60,
            track_duration_ms: Some(200_000),
            completed: true,
            skipped: false,
            private: false,
            context_type: Some(ContextType::Artist),
            context_id: Some("a1".into()),
            plugin_id: Some("serene.test".into()),
            tz_offset_min: 0,
        };
        s.record_play(&play("e1")).await.unwrap();
        let r = s.recently_played(5).await.unwrap();
        assert_eq!(r.len(), 1);
        assert_eq!(r[0].artwork_url, None);
        // A genuine photo is shown.
        s.write(|ctx| {
            ctx.tx
                .execute(
                    "UPDATE artists SET artwork_url = ?1 WHERE id = 'a1'",
                    [PHOTO],
                )
                .db()?;
            Ok(())
        })
        .unwrap();
        let r = s.recently_played(5).await.unwrap();
        assert_eq!(r[0].artwork_url.as_deref(), Some(PHOTO));
    }
}
