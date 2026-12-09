-- Serene library database, migration 0004: plays per day for the recently played cache.
--
-- Smart downloads keep recently played songs for a while ("cache") and turn
-- one into a normal smart download when it is played often enough over the
-- last 14 days. This table counts qualifying plays per song per local day
-- ("YYYY-MM-DD"). It belongs to this device and is never synced, so it has
-- no outbox entry and Supabase is unchanged. Rows older than 14 days are pruned.

CREATE TABLE download_play_days (
  track_id TEXT NOT NULL,
  day      TEXT NOT NULL,
  plays    INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (track_id, day)
) STRICT;
