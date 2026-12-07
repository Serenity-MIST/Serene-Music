-- Serene library database, migration 0001: the first schema.
--
-- One SQLite file per device. The `library` crate applies migrations in
-- order inside a transaction and records the number in PRAGMA user_version,
-- so an upgrade never skips or repeats one. Never edit a migration after it
-- has shipped; add a new numbered file instead.
--
-- Connection settings (set by the crate on every open, not here):
--   PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;
--
-- Conventions
-- * Serene IDs are TEXT (UUIDv7 made by the core) so rows from two devices
--   never collide. Tables that feed full-text search also have an
--   `pk INTEGER PRIMARY KEY`, because FTS5 needs a rowid that VACUUM can't change.
-- * Times are INTEGER unix milliseconds (UTC).
-- * SYNCED tables carry the last-write-wins columns:
--     updated_at  INTEGER  when the row last changed (ms)
--     updated_by  TEXT     device id that changed it (tie-breaker)
--     deleted     INTEGER  1 = tombstone; kept so the delete reaches other devices
--   Every local change writes the row AND a sync_outbox entry in one transaction.
-- * LOCAL tables (marked "never synced") stay on this device.
-- * Lists that people reorder use a fractional `position` TEXT key
--   (e.g. "a0", "a0V", "a1"): moving one item rewrites one row, so two devices
--   reordering different items merge cleanly.

------------------------------------------------------------------------------
-- Catalog: one Serene ID per song, album and artist (SYNCED)
-- Display fields hold the merged "best value" by provider priority, with the
-- user's overrides already applied, so lists and search read one row.
------------------------------------------------------------------------------

CREATE TABLE artists (
  pk            INTEGER PRIMARY KEY,
  id            TEXT    NOT NULL UNIQUE,
  name          TEXT    NOT NULL,
  sort_name     TEXT,
  mbid          TEXT,
  artwork_url   TEXT,
  genres_json   TEXT,                       -- JSON array of strings
  -- When two devices created the same artist, the loser points at the winner.
  merged_into   TEXT REFERENCES artists(id),
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;
CREATE INDEX artists_mbid ON artists(mbid) WHERE mbid IS NOT NULL;

CREATE TABLE albums (
  pk              INTEGER PRIMARY KEY,
  id              TEXT    NOT NULL UNIQUE,
  title           TEXT    NOT NULL,
  artist_display  TEXT    NOT NULL,         -- "Daft Punk" / "A, B & C"
  album_type      TEXT CHECK (album_type IN ('album','single','ep','compilation','live','soundtrack','other')),
  release_date    TEXT,                     -- YYYY, YYYY-MM or YYYY-MM-DD
  upc             TEXT,
  mbid            TEXT,                     -- release-group MBID
  label           TEXT,
  artwork_url     TEXT,
  track_count     INTEGER,
  genres_json     TEXT,
  merged_into     TEXT REFERENCES albums(id),
  created_at      INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;
CREATE INDEX albums_upc  ON albums(upc)  WHERE upc  IS NOT NULL;
CREATE INDEX albums_mbid ON albums(mbid) WHERE mbid IS NOT NULL;

CREATE TABLE album_artists (
  album_id   TEXT    NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
  position   INTEGER NOT NULL,
  artist_id  TEXT    NOT NULL REFERENCES artists(id),
  PRIMARY KEY (album_id, position)
) STRICT;
CREATE INDEX album_artists_artist ON album_artists(artist_id);

CREATE TABLE tracks (
  pk              INTEGER PRIMARY KEY,
  id              TEXT    NOT NULL UNIQUE,
  title           TEXT    NOT NULL,
  artist_display  TEXT    NOT NULL,
  album_id        TEXT REFERENCES albums(id),
  album_display   TEXT,
  duration_ms     INTEGER CHECK (duration_ms IS NULL OR duration_ms >= 0),
  isrc            TEXT CHECK (isrc IS NULL OR (length(isrc) = 12 AND isrc = upper(isrc))),
  mbid            TEXT,                     -- recording MBID
  track_number    INTEGER,
  disc_number     INTEGER,
  explicit        INTEGER CHECK (explicit IS NULL OR explicit IN (0, 1)),
  release_date    TEXT,
  bpm             INTEGER,
  genres_json     TEXT,
  credits_json    TEXT,                     -- [{name, role, detail}]
  artwork_url     TEXT,
  loudness_lufs   REAL,                     -- for volume normalisation, when known
  merged_into     TEXT REFERENCES tracks(id),
  created_at      INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;
CREATE INDEX tracks_isrc  ON tracks(isrc)  WHERE isrc IS NOT NULL;
CREATE INDEX tracks_mbid  ON tracks(mbid)  WHERE mbid IS NOT NULL;
CREATE INDEX tracks_album ON tracks(album_id, disc_number, track_number);

CREATE TABLE track_artists (
  track_id   TEXT    NOT NULL REFERENCES tracks(id) ON DELETE CASCADE,
  position   INTEGER NOT NULL,
  artist_id  TEXT    NOT NULL REFERENCES artists(id),
  role       TEXT    NOT NULL DEFAULT 'main' CHECK (role IN ('main', 'featured')),
  PRIMARY KEY (track_id, position)
) STRICT;
CREATE INDEX track_artists_artist ON track_artists(artist_id);

-- Which provider item each Serene entity was linked to, and how (SYNCED, so
-- the other device doesn't redo the matching).
CREATE TABLE provider_links (
  entity_type   TEXT    NOT NULL CHECK (entity_type IN ('track', 'album', 'artist')),
  plugin_id     TEXT    NOT NULL,
  provider_ref  TEXT    NOT NULL,           -- the plugin's own id for the item
  entity_id     TEXT    NOT NULL,           -- Serene ID
  match_method  TEXT    NOT NULL CHECK (match_method IN ('isrc', 'mbid', 'upc', 'fuzzy', 'manual')),
  confidence    REAL    NOT NULL DEFAULT 1.0 CHECK (confidence BETWEEN 0 AND 1),
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  PRIMARY KEY (entity_type, plugin_id, provider_ref)
) STRICT;
CREATE INDEX provider_links_entity ON provider_links(entity_type, entity_id);

-- Raw provider payloads behind the merged values (never synced; refetchable).
CREATE TABLE provider_data (
  entity_type   TEXT    NOT NULL CHECK (entity_type IN ('track', 'album', 'artist')),
  plugin_id     TEXT    NOT NULL,
  provider_ref  TEXT    NOT NULL,
  data_json     TEXT    NOT NULL,
  fetched_at    INTEGER NOT NULL,
  PRIMARY KEY (entity_type, plugin_id, provider_ref)
) STRICT;

-- The user's own metadata edits; always win over providers (SYNCED).
CREATE TABLE overrides (
  entity_type   TEXT    NOT NULL CHECK (entity_type IN ('track', 'album', 'artist', 'playlist')),
  entity_id     TEXT    NOT NULL,
  field         TEXT    NOT NULL,           -- 'title', 'artwork_url', 'release_date', ...
  value_json    TEXT    NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  PRIMARY KEY (entity_type, entity_id, field)
) STRICT;

-- The source the user chose for a song ("switch source per song") (SYNCED).
CREATE TABLE stream_picks (
  track_id      TEXT    PRIMARY KEY REFERENCES tracks(id),
  plugin_id     TEXT    NOT NULL,
  source_ref    TEXT    NOT NULL,           -- the source plugin's track id
  label         TEXT,                       -- what the user saw, e.g. "Live at ... (4:12)"
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

------------------------------------------------------------------------------
-- Library (SYNCED)
------------------------------------------------------------------------------

CREATE TABLE likes (
  track_id      TEXT    PRIMARY KEY REFERENCES tracks(id),
  liked_at      INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;
CREATE INDEX likes_recent ON likes(liked_at DESC) WHERE deleted = 0;

CREATE TABLE saved_albums (
  album_id      TEXT    PRIMARY KEY REFERENCES albums(id),
  saved_at      INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

CREATE TABLE followed_artists (
  artist_id     TEXT    PRIMARY KEY REFERENCES artists(id),
  followed_at   INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

-- "Hide this song" / "Don't play this artist". Skipped by queue, radio and mixes.
CREATE TABLE hidden (
  entity_type   TEXT    NOT NULL CHECK (entity_type IN ('track', 'artist')),
  entity_id     TEXT    NOT NULL,
  hidden_at     INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  PRIMARY KEY (entity_type, entity_id)
) STRICT;

CREATE TABLE folders (
  id            TEXT    PRIMARY KEY,
  parent_id     TEXT    REFERENCES folders(id),
  name          TEXT    NOT NULL,
  position      TEXT    NOT NULL,           -- fractional index within the parent
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  CHECK (parent_id IS NULL OR parent_id <> id)
) STRICT;

CREATE TABLE playlists (
  pk            INTEGER PRIMARY KEY,
  id            TEXT    NOT NULL UNIQUE,
  folder_id     TEXT    REFERENCES folders(id),
  name          TEXT    NOT NULL,
  description   TEXT,
  cover_url     TEXT,                       -- custom cover (Supabase Storage URL) or NULL = mosaic
  position      TEXT    NOT NULL,           -- fractional index within the folder
  -- Set when imported from another app; the import report is kept with it.
  import_source_url  TEXT,
  import_report_json TEXT,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;
CREATE INDEX playlists_folder ON playlists(folder_id, position);

CREATE TABLE playlist_items (
  id            TEXT    PRIMARY KEY,        -- an item, so the same song can appear twice
  playlist_id   TEXT    NOT NULL REFERENCES playlists(id),
  track_id      TEXT    NOT NULL REFERENCES tracks(id),
  position      TEXT    NOT NULL,           -- fractional index
  added_at      INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;
CREATE INDEX playlist_items_order ON playlist_items(playlist_id, position) WHERE deleted = 0;
CREATE INDEX playlist_items_track ON playlist_items(track_id);

-- Pinned items at the top of the library (playlists, albums, artists, folders, Liked Songs).
CREATE TABLE pins (
  entity_type   TEXT    NOT NULL CHECK (entity_type IN ('playlist', 'album', 'artist', 'folder', 'liked')),
  entity_id     TEXT    NOT NULL,           -- '' for 'liked'
  position      TEXT    NOT NULL,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  PRIMARY KEY (entity_type, entity_id)
) STRICT;

------------------------------------------------------------------------------
-- Devices (SYNCED): names for the per-device split in stats.
------------------------------------------------------------------------------

CREATE TABLE devices (
  id              TEXT    PRIMARY KEY,      -- made once per install, kept in device_settings
  name            TEXT    NOT NULL,         -- "Phone", "PC"
  platform        TEXT    NOT NULL CHECK (platform IN ('android', 'windows', 'cli')),
  first_seen_at   INTEGER NOT NULL,
  last_seen_at    INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

------------------------------------------------------------------------------
-- Listening (SYNCED, append-only: play events never conflict)
------------------------------------------------------------------------------

CREATE TABLE play_events (
  id              TEXT    PRIMARY KEY,      -- UUIDv7, made on the device that played
  track_id        TEXT    NOT NULL REFERENCES tracks(id),
  device_id       TEXT    NOT NULL,
  started_at      INTEGER NOT NULL,
  seconds_played  INTEGER NOT NULL CHECK (seconds_played >= 0),
  track_duration_ms INTEGER,
  completed       INTEGER NOT NULL DEFAULT 0 CHECK (completed IN (0, 1)),
  skipped         INTEGER NOT NULL DEFAULT 0 CHECK (skipped IN (0, 1)),
  -- Private session: kept for "where you left off" but excluded from
  -- history, stats and mixes.
  private         INTEGER NOT NULL DEFAULT 0 CHECK (private IN (0, 1)),
  context_type    TEXT CHECK (context_type IN ('album', 'playlist', 'artist', 'liked', 'mix', 'radio', 'search', 'local', 'other')),
  context_id      TEXT,
  plugin_id       TEXT,                     -- which source played it ('local' for local files)
  -- Seconds-from-UTC on the device when played, so the heatmap and streaks use local time.
  tz_offset_min   INTEGER NOT NULL DEFAULT 0
) STRICT;
CREATE INDEX play_events_time  ON play_events(started_at) WHERE private = 0;
CREATE INDEX play_events_track ON play_events(track_id, started_at) WHERE private = 0;

-- Where you left off (SYNCED; one row per user, last write wins).
CREATE TABLE playback_state (
  id            TEXT    PRIMARY KEY CHECK (id = 'current'),
  track_id      TEXT    REFERENCES tracks(id),
  position_ms   INTEGER NOT NULL DEFAULT 0,
  queue_json    TEXT    NOT NULL DEFAULT '[]', -- [{track_id, origin: 'context'|'user'}]
  queue_index   INTEGER NOT NULL DEFAULT 0,
  history_json  TEXT    NOT NULL DEFAULT '[]',
  shuffle       INTEGER NOT NULL DEFAULT 0 CHECK (shuffle IN (0, 1)),
  shuffle_seed  INTEGER,
  repeat_mode   TEXT    NOT NULL DEFAULT 'off' CHECK (repeat_mode IN ('off', 'all', 'one')),
  context_type  TEXT,
  context_id    TEXT,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT    NOT NULL,
  deleted       INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

------------------------------------------------------------------------------
-- Sources and plugins (SYNCED: repos, installed plugins, versions, settings)
------------------------------------------------------------------------------

CREATE TABLE repos (
  url             TEXT    PRIMARY KEY,
  name            TEXT,
  enabled         INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
  added_at        INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

CREATE TABLE plugins (
  id              TEXT    PRIMARY KEY,      -- manifest id
  repo_url        TEXT    REFERENCES repos(url),
  version         TEXT    NOT NULL,
  kinds_json      TEXT    NOT NULL,         -- ["metadata","importer"]
  manifest_json   TEXT    NOT NULL,
  enabled         INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
  -- Order for fallback between sources (lower first). Metadata priority is in settings.
  source_rank     INTEGER,
  installed_at    INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

CREATE TABLE plugin_settings (
  plugin_id       TEXT    NOT NULL REFERENCES plugins(id),
  key             TEXT    NOT NULL,
  -- For secrets this is ciphertext (base64), encrypted with the user's
  -- passphrase by the `secrets` crate; the server never sees the key.
  value_json      TEXT    NOT NULL,
  is_secret       INTEGER NOT NULL DEFAULT 0 CHECK (is_secret IN (0, 1)),
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
  PRIMARY KEY (plugin_id, key)
) STRICT;

-- Plugin files on this device (never synced; reinstalled from the repo).
CREATE TABLE plugin_files (
  plugin_id       TEXT    NOT NULL,
  path            TEXT    NOT NULL,
  sha256          TEXT    NOT NULL CHECK (length(sha256) = 64),
  size            INTEGER NOT NULL,
  PRIMARY KEY (plugin_id, path)
) STRICT;

-- host.cache, kept on disk (never synced).
CREATE TABLE plugin_cache (
  plugin_id       TEXT    NOT NULL,
  key             TEXT    NOT NULL,
  value_json      TEXT    NOT NULL,
  expires_at      INTEGER NOT NULL,
  PRIMARY KEY (plugin_id, key)
) STRICT;
CREATE INDEX plugin_cache_expiry ON plugin_cache(expires_at);

-- Source health per plugin per day (never synced; each device measures its own network).
CREATE TABLE source_health (
  plugin_id       TEXT    NOT NULL,
  day             TEXT    NOT NULL,         -- YYYY-MM-DD
  calls           INTEGER NOT NULL DEFAULT 0,
  failures        INTEGER NOT NULL DEFAULT 0,
  timeouts        INTEGER NOT NULL DEFAULT 0,
  total_ms        INTEGER NOT NULL DEFAULT 0,
  last_error      TEXT,
  last_ok_at      INTEGER,
  PRIMARY KEY (plugin_id, day)
) STRICT;

------------------------------------------------------------------------------
-- Settings
------------------------------------------------------------------------------

-- SYNCED app settings (audio, provider priority, appearance, ...).
CREATE TABLE settings (
  key             TEXT    PRIMARY KEY,
  value_json      TEXT    NOT NULL,
  updated_at      INTEGER NOT NULL,
  updated_by      TEXT    NOT NULL,
  deleted         INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))
) STRICT;

-- This device only (never synced): device id, storage location, cache size,
-- Discord presence on/off, alarms, Supabase connection, ...
CREATE TABLE device_settings (
  key             TEXT    PRIMARY KEY,
  value_json      TEXT    NOT NULL
) STRICT;

------------------------------------------------------------------------------
-- Downloads and local files (never synced: they belong to each device)
------------------------------------------------------------------------------

CREATE TABLE downloads (
  track_id        TEXT    PRIMARY KEY REFERENCES tracks(id),
  origin          TEXT    NOT NULL CHECK (origin IN ('manual', 'smart')),
  -- Why a smart download is kept: 'recent_playlist:<id>', 'recent_album:<id>', 'liked', 'mix:<id>'
  smart_reason    TEXT,
  status          TEXT    NOT NULL CHECK (status IN ('queued', 'waiting_wifi', 'downloading', 'paused', 'done', 'failed')),
  plugin_id       TEXT,
  source_ref      TEXT,
  file_path       TEXT,
  format          TEXT,
  bitrate_kbps    INTEGER,
  bytes_total     INTEGER,
  bytes_done      INTEGER NOT NULL DEFAULT 0,
  attempts        INTEGER NOT NULL DEFAULT 0,
  last_error      TEXT,
  requested_at    INTEGER NOT NULL,
  completed_at    INTEGER,
  last_played_at  INTEGER,                  -- oldest smart downloads are removed first
  CHECK (origin = 'manual' OR smart_reason IS NOT NULL)
) STRICT;
CREATE INDEX downloads_status ON downloads(status);
CREATE INDEX downloads_eviction ON downloads(origin, last_played_at) WHERE status = 'done';

-- Smart download rules for this device. One row.
CREATE TABLE download_rules (
  id                       INTEGER PRIMARY KEY CHECK (id = 1),
  enabled                  INTEGER NOT NULL DEFAULT 0 CHECK (enabled IN (0, 1)),
  network                  TEXT    NOT NULL DEFAULT 'wifi' CHECK (network IN ('wifi', 'any')),
  monthly_mobile_cap_mb    INTEGER CHECK (monthly_mobile_cap_mb IS NULL OR monthly_mobile_cap_mb >= 0),
  include_recent_playlists INTEGER NOT NULL DEFAULT 1 CHECK (include_recent_playlists IN (0, 1)),
  include_recent_albums    INTEGER NOT NULL DEFAULT 1 CHECK (include_recent_albums IN (0, 1)),
  include_liked            INTEGER NOT NULL DEFAULT 0 CHECK (include_liked IN (0, 1)),
  include_daily_mixes      INTEGER NOT NULL DEFAULT 0 CHECK (include_daily_mixes IN (0, 1)),
  recent_days              INTEGER NOT NULL DEFAULT 14 CHECK (recent_days IN (7, 14, 30)),
  storage_limit_mb         INTEGER NOT NULL DEFAULT 4096 CHECK (storage_limit_mb > 0),
  only_while_charging      INTEGER NOT NULL DEFAULT 0 CHECK (only_while_charging IN (0, 1)),
  quality                  TEXT    NOT NULL DEFAULT 'high' CHECK (quality IN ('low', 'normal', 'high', 'lossless'))
) STRICT;
INSERT INTO download_rules (id) VALUES (1);

-- Mobile data used by downloads, per calendar month, for the cap.
CREATE TABLE download_data_usage (
  month           TEXT    PRIMARY KEY,      -- YYYY-MM
  mobile_bytes    INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE local_folders (
  path            TEXT    PRIMARY KEY,
  added_at        INTEGER NOT NULL,
  last_scan_at    INTEGER
) STRICT;

CREATE TABLE local_files (
  path            TEXT    PRIMARY KEY,
  folder_path     TEXT    NOT NULL REFERENCES local_folders(path) ON DELETE CASCADE,
  track_id        TEXT    REFERENCES tracks(id),
  size            INTEGER NOT NULL,
  mtime           INTEGER NOT NULL,
  tags_json       TEXT                      -- tags read from the file
) STRICT;
CREATE INDEX local_files_track ON local_files(track_id);

------------------------------------------------------------------------------
-- Made for you (built on this device; never synced, rebuilt from history)
------------------------------------------------------------------------------

CREATE TABLE mixes (
  id              TEXT    PRIMARY KEY,      -- 'daily:1', 'top-songs:2026', 'on-repeat', 'release-radar'
  kind            TEXT    NOT NULL CHECK (kind IN ('daily', 'top_songs', 'on_repeat', 'release_radar', 'radio')),
  title           TEXT    NOT NULL,
  subtitle        TEXT,
  items_json      TEXT    NOT NULL,         -- [track_id, ...]
  generated_at    INTEGER NOT NULL
) STRICT;

------------------------------------------------------------------------------
-- Sync bookkeeping (never synced)
------------------------------------------------------------------------------

-- Changes waiting to upload. Written in the same transaction as the change.
CREATE TABLE sync_outbox (
  seq             INTEGER PRIMARY KEY AUTOINCREMENT,
  table_name      TEXT    NOT NULL,
  row_key_json    TEXT    NOT NULL,         -- primary key values, e.g. {"track_id":"..."}
  op              TEXT    NOT NULL CHECK (op IN ('upsert', 'delete', 'insert')),
  payload_json    TEXT    NOT NULL,         -- the full row as it should look on the server
  created_at      INTEGER NOT NULL,
  attempts        INTEGER NOT NULL DEFAULT 0,
  last_error      TEXT
) STRICT;

-- Last pulled server time per table, device id, last snapshot, ...
CREATE TABLE sync_state (
  key             TEXT    PRIMARY KEY,
  value_json      TEXT    NOT NULL
) STRICT;

------------------------------------------------------------------------------
-- Full-text search (offline library search)
-- Prefix indexes make search-as-you-type fast; remove_diacritics lets
-- "beyonce" find "Beyoncé". Triggers keep the indexes in step.
------------------------------------------------------------------------------

CREATE VIRTUAL TABLE tracks_fts USING fts5(
  title, artist_display, album_display,
  content = 'tracks', content_rowid = 'pk',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3'
);
CREATE TRIGGER tracks_fts_ai AFTER INSERT ON tracks BEGIN
  INSERT INTO tracks_fts(rowid, title, artist_display, album_display) VALUES (new.pk, new.title, new.artist_display, new.album_display);
END;
CREATE TRIGGER tracks_fts_ad AFTER DELETE ON tracks BEGIN
  INSERT INTO tracks_fts(tracks_fts, rowid, title, artist_display, album_display) VALUES ('delete', old.pk, old.title, old.artist_display, old.album_display);
END;
CREATE TRIGGER tracks_fts_au AFTER UPDATE OF title, artist_display, album_display ON tracks BEGIN
  INSERT INTO tracks_fts(tracks_fts, rowid, title, artist_display, album_display) VALUES ('delete', old.pk, old.title, old.artist_display, old.album_display);
  INSERT INTO tracks_fts(rowid, title, artist_display, album_display) VALUES (new.pk, new.title, new.artist_display, new.album_display);
END;

CREATE VIRTUAL TABLE albums_fts USING fts5(
  title, artist_display,
  content = 'albums', content_rowid = 'pk',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3'
);
CREATE TRIGGER albums_fts_ai AFTER INSERT ON albums BEGIN
  INSERT INTO albums_fts(rowid, title, artist_display) VALUES (new.pk, new.title, new.artist_display);
END;
CREATE TRIGGER albums_fts_ad AFTER DELETE ON albums BEGIN
  INSERT INTO albums_fts(albums_fts, rowid, title, artist_display) VALUES ('delete', old.pk, old.title, old.artist_display);
END;
CREATE TRIGGER albums_fts_au AFTER UPDATE OF title, artist_display ON albums BEGIN
  INSERT INTO albums_fts(albums_fts, rowid, title, artist_display) VALUES ('delete', old.pk, old.title, old.artist_display);
  INSERT INTO albums_fts(rowid, title, artist_display) VALUES (new.pk, new.title, new.artist_display);
END;

CREATE VIRTUAL TABLE artists_fts USING fts5(
  name,
  content = 'artists', content_rowid = 'pk',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3'
);
CREATE TRIGGER artists_fts_ai AFTER INSERT ON artists BEGIN
  INSERT INTO artists_fts(rowid, name) VALUES (new.pk, new.name);
END;
CREATE TRIGGER artists_fts_ad AFTER DELETE ON artists BEGIN
  INSERT INTO artists_fts(artists_fts, rowid, name) VALUES ('delete', old.pk, old.name);
END;
CREATE TRIGGER artists_fts_au AFTER UPDATE OF name ON artists BEGIN
  INSERT INTO artists_fts(artists_fts, rowid, name) VALUES ('delete', old.pk, old.name);
  INSERT INTO artists_fts(rowid, name) VALUES (new.pk, new.name);
END;

CREATE VIRTUAL TABLE playlists_fts USING fts5(
  name, description,
  content = 'playlists', content_rowid = 'pk',
  tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3'
);
CREATE TRIGGER playlists_fts_ai AFTER INSERT ON playlists BEGIN
  INSERT INTO playlists_fts(rowid, name, description) VALUES (new.pk, new.name, new.description);
END;
CREATE TRIGGER playlists_fts_ad AFTER DELETE ON playlists BEGIN
  INSERT INTO playlists_fts(playlists_fts, rowid, name, description) VALUES ('delete', old.pk, old.name, old.description);
END;
CREATE TRIGGER playlists_fts_au AFTER UPDATE OF name, description ON playlists BEGIN
  INSERT INTO playlists_fts(playlists_fts, rowid, name, description) VALUES ('delete', old.pk, old.name, old.description);
  INSERT INTO playlists_fts(rowid, name, description) VALUES (new.pk, new.name, new.description);
END;

------------------------------------------------------------------------------
-- Defaults. updated_at = 0 and updated_by = 'default', so any real change on
-- any device wins the merge.
------------------------------------------------------------------------------

INSERT INTO settings (key, value_json, updated_at, updated_by) VALUES
  -- Which provider's value wins per field. YouTube Music is always last: it only fills gaps.
  ('catalog.provider_priority', '["serene.musicbrainz","serene.deezer","serene.itunes","serene.lrclib","serene.lastfm","serene.listenbrainz","serene.spotify","serene.ytmusic"]', 0, 'default'),
  -- Per-field exceptions to the order above (empty = use it for every field).
  ('catalog.provider_priority_by_field', '{}', 0, 'default'),
  ('audio.quality_wifi', '"high"', 0, 'default'),
  ('audio.quality_mobile', '"normal"', 0, 'default'),
  ('audio.quality_download', '"high"', 0, 'default'),
  ('audio.data_saver', 'false', 0, 'default'),
  ('audio.normalize', 'true', 0, 'default'),
  ('audio.mono', 'false', 0, 'default'),
  ('audio.balance', '0', 0, 'default'),
  ('privacy.private_session', 'false', 0, 'default');
