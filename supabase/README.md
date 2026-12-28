# Supabase (sync and restore)

Serene syncs through **your own** free Supabase project. Nothing about it is written into this repo: the app asks for the project URL and the public anon key in settings, or reads them from a QR code shown by your other device.

## What's here

| File | What it does |
|---|---|
| `migrations/20261206000000_serene_initial.sql` | Every synced table, last-write-wins trigger, Row Level Security, Realtime, private Storage buckets for covers and snapshots |
| `migrations/20261227000000_shared_logs.sql` | Send log: locked logs, readable only with their code, deleted after 3 days. Run it once in the SQL Editor; running it again does no harm |
| `migrations/20261228000000_server_snapshots.sql` | Weekly backup made by the server, so a device no longer collects and uploads everything. Run it once in the SQL Editor; running it again does no harm. Without it the device makes the backup, as before |

Only what PLAN.md says syncs has a table here. These stay on each device and have no table: downloads, download rules, data usage, local folders and files, caches, source health, device settings, made-for-you mixes, and the sync outbox.

## Setting up your project (once)

1. Create a project at supabase.com (free plan).
2. Open **SQL Editor**, paste the whole migration file and run it. It runs in one transaction, so it either all applies or nothing does.
3. **Authentication → Providers:** keep Email enabled.
4. Create your account once, with the app's sign-up or **Authentication → Users → Add user**.
5. Then turn sign-ups off: **Authentication → Sign In / Providers → Allow new users to sign up → off**. RLS already keeps other accounts out of your rows; this also stops anyone from making one.
6. In the app: Settings → Sync → paste the **Project URL** and **anon public key** (Project Settings → API). Never the `service_role` key.

## How it keeps data safe and consistent

- **Row Level Security on every table:** a signed-in user can read and write only rows with their own `user_id`. The anon role has no access at all.
- **No deletes from the app.** There is no DELETE policy. A deleted playlist or unliked song becomes a tombstone (`deleted = true`), so the other device learns about it and it doesn't come back.
- **Last write wins per row.** The `lww_guard` trigger compares `(updated_at, updated_by)` and quietly ignores an older write. Devices can upload in any order, even after being offline for days.
- **Play events are append-only.** Insert and read only, so listening history never conflicts.
- **API keys are encrypted on the device** with your passphrase before upload (`plugin_settings.is_secret`). The server stores ciphertext only.
- **Storage is private.** Covers and snapshots live under a folder named after your user id, and only you can read or write it.

## Status

**Not yet run against a real Postgres.** No Postgres was available offline when this was written. The first time you apply it, these quick checks confirm it works:

```sql
-- 1. All 22 tables have RLS on (expect 22 rows, all true)
select relname, relrowsecurity from pg_class
where relnamespace = 'public'::regnamespace and relkind = 'r' order by relname;

-- 2. Realtime is on for them (expect 22)
select count(*) from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public';
```

Then, signed in from the app or the CLI (step A11): like a song on one device and check that it appears on the other within seconds. Unlike it on the other and check that it stays unliked on both.
