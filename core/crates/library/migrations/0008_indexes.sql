-- Serene library database, migration 0008: indexes for big libraries.
--
-- Every write looks for an older waiting change of the same row; without an
-- index that reads the whole waiting list. The others are for looking an
-- artist up by picture, the last play of a playlist, album or artist, and the
-- songs that were merged into one.

CREATE INDEX sync_outbox_row ON sync_outbox(table_name, row_key_json);
CREATE INDEX artists_artwork ON artists(artwork_url) WHERE artwork_url IS NOT NULL;
CREATE INDEX play_events_context ON play_events(context_type, context_id, started_at) WHERE private = 0;
CREATE INDEX tracks_merged ON tracks(merged_into) WHERE merged_into IS NOT NULL;
