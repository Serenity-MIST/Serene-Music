-- Serene library database, migration 0006: imported plays waiting to be linked.
--
-- A listening-history import (Spotify, Google Takeout) saves every play here
-- by song name at once, so even a 50 MB history is in within seconds. A
-- background job then links each different song to a real track, moves its
-- plays into play_events and deletes them here. Songs it can't find stay with
-- unmatched = 1. This table belongs to this device and is never synced, so it
-- has no outbox entry and Supabase is unchanged.

CREATE TABLE history_import_pending (
  id         TEXT    PRIMARY KEY,   -- the play's id once it is in play_events
  started_at INTEGER NOT NULL,
  title      TEXT    NOT NULL,
  artist     TEXT    NOT NULL,
  ms_played  INTEGER,
  unmatched  INTEGER NOT NULL DEFAULT 0 CHECK (unmatched IN (0, 1))
) STRICT;
CREATE INDEX history_import_pending_song ON history_import_pending(title, artist, unmatched);
