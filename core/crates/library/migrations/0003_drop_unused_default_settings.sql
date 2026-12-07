-- Serene library database, migration 0003: drop default settings nothing reads.
--
-- Migration 0001 seeded synced settings for audio and privacy. The app keeps
-- those in the device setting `audio.settings` (quality, data saver,
-- normalisation, mono, balance; download quality lives in the download rules)
-- and in the player (`private_session`), so these rows were never read.
-- Only rows still at their seeded default are removed; a value someone
-- changed on a device is left alone. Defaults are never synced, so there is
-- no outbox entry. `catalog.provider_priority*` stay: the catalog reads them.

DELETE FROM settings
 WHERE updated_by = 'default'
   AND updated_at = 0
   AND key IN (
     'audio.quality_wifi',
     'audio.quality_mobile',
     'audio.quality_download',
     'audio.data_saver',
     'audio.normalize',
     'audio.mono',
     'audio.balance',
     'privacy.private_session'
   );
