//! Offline search (FTS5) and artist lookup by name.

use super::*;

/// The FTS5 MATCH string for `text`: every normalised word as a quoted term
/// (a prefix term when `prefix`), ANDed. `None` if there are no words.
fn match_expr(text: &str, prefix: bool) -> Option<String> {
    let words: Vec<String> = normalise(text)
        .split(' ')
        .map(|w| w.replace('"', ""))
        .filter(|w| !w.is_empty())
        .map(|w| {
            if prefix {
                format!("\"{w}\"*")
            } else {
                format!("\"{w}\"")
            }
        })
        .collect();
    if words.is_empty() {
        None
    } else {
        Some(words.join(" AND "))
    }
}

fn tracks_matching(c: &Connection, q: &str, limit: i64) -> Result<Vec<Track>> {
    query_tracks(
        c,
        "JOIN (SELECT x.pk AS pk, f.rank AS best FROM tracks_fts f JOIN tracks x ON x.pk = f.rowid \
           WHERE f.tracks_fts MATCH ?1 AND x.deleted = 0 AND x.merged_into IS NULL \
           ORDER BY f.rank, x.id LIMIT ?2) hit ON hit.pk = t.pk \
         ORDER BY hit.best, t.id",
        params![q, limit],
    )
}

fn albums_matching(c: &Connection, q: &str, limit: i64) -> Result<Vec<Album>> {
    query_albums(
        c,
        "JOIN (SELECT x.pk AS pk, f.rank AS best FROM albums_fts f JOIN albums x ON x.pk = f.rowid \
           WHERE f.albums_fts MATCH ?1 AND x.deleted = 0 AND x.merged_into IS NULL \
           ORDER BY f.rank, x.id LIMIT ?2) hit ON hit.pk = al.pk \
         ORDER BY hit.best, al.id",
        params![q, limit],
    )
}

impl SqliteStore {
    /// Asked for each found song while it is being saved: on the connection
    /// that saves, whose pages are still in memory (another one reads them
    /// again after every write), and never in the way of the other reads.
    pub(super) fn search_tracks_sync(&self, text: &str, limit: u32) -> Result<Vec<Track>> {
        match match_expr(text, true) {
            Some(q) => self.read(|c| tracks_matching(c, &q, i64::from(limit))),
            None => Ok(Vec::new()),
        }
    }

    pub(super) fn search_albums_sync(&self, text: &str, limit: u32) -> Result<Vec<Album>> {
        match match_expr(text, true) {
            Some(q) => self.read(|c| albums_matching(c, &q, i64::from(limit))),
            None => Ok(Vec::new()),
        }
    }

    pub(super) fn search_sync(&self, text: &str, limit: u32) -> Result<LibrarySearchResults> {
        let Some(q) = match_expr(text, true) else {
            return Ok(LibrarySearchResults::default());
        };
        let limit = i64::from(limit);
        // Not behind the writes: a search runs while others are being saved.
        self.read_only(|c| {
            // The best ones are picked first: only their details are read.
            Ok(LibrarySearchResults {
                tracks: tracks_matching(c, &q, limit)?,
                albums: albums_matching(c, &q, limit)?,
                artists: query_artists(
                    c,
                    "JOIN (SELECT x.pk AS pk, f.rank AS best FROM artists_fts f JOIN artists x ON x.pk = f.rowid \
                       WHERE f.artists_fts MATCH ?1 AND x.deleted = 0 AND x.merged_into IS NULL \
                       ORDER BY f.rank, x.id LIMIT ?2) hit ON hit.pk = ar.pk \
                     ORDER BY hit.best, ar.id",
                    params![q, limit],
                )?,
                playlists: query_playlists(
                    c,
                    "JOIN playlists_fts ON playlists_fts.rowid = p.pk \
                     WHERE playlists_fts MATCH ?1 AND p.deleted = 0 \
                     ORDER BY playlists_fts.rank, p.id LIMIT ?2",
                    params![q, limit],
                )?,
            })
        })
    }

    pub(super) fn find_artist_by_name_sync(&self, name: &str) -> Result<Vec<Artist>> {
        let wanted = normalise(name);
        if wanted.is_empty() {
            return Ok(Vec::new());
        }
        self.read(|c| {
            let mut found = Vec::new();
            if let Some(q) = match_expr(name, false) {
                let candidates = query_artists(
                    c,
                    "JOIN artists_fts ON artists_fts.rowid = ar.pk \
                     WHERE artists_fts MATCH ?1 AND ar.deleted = 0 AND ar.merged_into IS NULL \
                     ORDER BY ar.pk",
                    [q],
                )?;
                found = candidates
                    .into_iter()
                    .filter(|a| normalise(&a.name) == wanted)
                    .collect();
            }
            if found.is_empty() {
                // The FTS tokeniser doesn't fold every letter that `normalise`
                // does (for example "o with stroke"), so fall back to a scan. A
                // name in plain letters is always found above, so only the
                // others are read: most new artists would read every artist here.
                let all = query_artists(
                    c,
                    "INDEXED BY artists_other_letters WHERE ar.name GLOB '*[^ -~]*' \
                     AND ar.deleted = 0 AND ar.merged_into IS NULL ORDER BY ar.pk",
                    [],
                )?;
                found = all
                    .into_iter()
                    .filter(|a| normalise(&a.name) == wanted)
                    .collect();
            }
            Ok(found)
        })
    }
}
