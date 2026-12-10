-- Serene library database, migration 0005: no cover art as an artist picture.
--
-- A source could hand an album cover or a video thumbnail over as an
-- "artist photo", and the artist then showed that cover. An artist picture
-- must come from an artist lookup only. This clears every artist picture that
-- is also the cover of any album or song, or is a video thumbnail
-- (i.ytimg.com/vi/...), so the letter stand-in shows until a real picture is
-- fetched (the artist page asks the providers again when the picture is empty).
-- It touches only the local artwork_url column; it is not synced, and every
-- device runs the same repair on its own copy.

UPDATE artists
   SET artwork_url = NULL
 WHERE artwork_url IS NOT NULL
   AND (   artwork_url LIKE '%ytimg.com/vi/%'
        OR artwork_url LIKE '%ytimg.com/vi_webp/%'
        OR artwork_url LIKE '%youtube.com/vi/%'
        OR artwork_url IN (SELECT artwork_url FROM albums WHERE artwork_url IS NOT NULL)
        OR artwork_url IN (SELECT artwork_url FROM tracks WHERE artwork_url IS NOT NULL));
