-- Serene library database, migration 0002: remember "allow mobile data" on a download.
--
-- `DownloadItem.allow_mobile` (added to the contracts at the end of Wave 0)
-- records that the user allowed one manual download over mobile data, so the
-- choice survives a restart. `downloads` is never synced, so Supabase is unchanged.

ALTER TABLE downloads ADD COLUMN allow_mobile INTEGER NOT NULL DEFAULT 0 CHECK (allow_mobile IN (0, 1));
