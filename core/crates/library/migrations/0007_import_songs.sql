-- Serene library database, migration 0007: imported songs and files.
--
-- An imported listening history counts at once: each different song gets a
-- name-only track that its plays point at, so stats include them straight
-- away. import_songs remembers each song (so repeats and later files reuse
-- it) and whether it has been found; when found, its track is merged into
-- the real one. import_files and import_file_songs give each file's progress.
-- These tables belong to this device and are never synced (the tracks and
-- plays themselves sync as usual). history_import_pending (0006) is emptied
-- into these by the core.

CREATE TABLE import_songs (
  song_key TEXT    PRIMARY KEY,      -- normalised "title|artist"
  title    TEXT    NOT NULL,
  artist   TEXT    NOT NULL,
  track_id TEXT    NOT NULL,
  plays    INTEGER NOT NULL DEFAULT 0,
  status   INTEGER NOT NULL DEFAULT 0 CHECK (status IN (0, 1, 2))  -- waiting, found, not found
) STRICT;
CREATE INDEX import_songs_waiting ON import_songs(status, plays);

CREATE TABLE import_files (
  id       INTEGER PRIMARY KEY,
  name     TEXT    NOT NULL,
  plays    INTEGER NOT NULL,
  added_at INTEGER NOT NULL
) STRICT;

CREATE TABLE import_file_songs (
  file_id  INTEGER NOT NULL REFERENCES import_files(id),
  song_key TEXT    NOT NULL,
  PRIMARY KEY (file_id, song_key)
) STRICT;
