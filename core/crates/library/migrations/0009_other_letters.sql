-- Serene library database, migration 0009: artists with other letters.
--
-- The word index does not fold every letter ("ø"), so a name it does not find
-- is looked for among the names that are not in plain letters. Without this
-- index that reads every artist, for each new artist in a search.

CREATE INDEX artists_other_letters ON artists(name) WHERE name GLOB '*[^ -~]*';
