-- Serene sync schema for your own Supabase project (free plan).
--
-- Holds only what PLAN.md says syncs. Downloads, download rules, local
-- folders, caches, source health, device settings, mixes and the outbox stay
-- on each device and have no table here.
--
-- How sync works against these tables
-- * Every row belongs to one signed-in user (user_id = auth.uid()), and Row
--   Level Security lets each user see and write only their own rows.
-- * Clients upsert whole rows. Each synced row carries
--     updated_at  bigint   ms timestamp from the device that made the change
--     updated_by  text     that device's id (tie-breaker)
--     deleted     boolean  tombstone: deletes are kept so they reach the other device
--   The lww_guard trigger keeps the newest write: an upsert older than the
--   stored row is silently skipped, so devices can push in any order.
-- * Clients never hard-delete (there is no DELETE policy). They set deleted = true.
-- * server_updated_at is stamped by the server on every accepted write. A
--   device pulls "server_updated_at > last pull - 1 minute" (the overlap
--   covers transactions that committed late; re-applying a row is harmless).
-- * play_events are insert-only: no UPDATE policy, so they never conflict.
-- * Plugin API keys arrive already encrypted with the user's passphrase
--   (plugin_settings.is_secret); the server only stores ciphertext.
-- * Live updates: every table is in the supabase_realtime publication, and
--   Realtime applies the same RLS, so a device only hears about its own user's rows.
--
-- Mirrors core/crates/library/migrations/0001_initial.sql. Differences:
-- flags are boolean here (0/1 locally); a track's and album's artist list is
-- one artists_json column here instead of the local child tables.

begin;

------------------------------------------------------------------------------
-- Helpers
------------------------------------------------------------------------------

create schema if not exists serene_private;
revoke all on schema serene_private from public, anon, authenticated;

-- Last write wins, by (updated_at, updated_by). Also pins user_id and stamps server time.
create or replace function serene_private.lww_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    if (new.updated_at, new.updated_by) < (old.updated_at, old.updated_by) then
      return null;                          -- older write: keep the stored row
    end if;
    new.user_id := old.user_id;             -- rows can't move between users
  end if;
  new.server_updated_at := now();
  return new;
end;
$$;

-- play_events: stamp server time on insert only.
create or replace function serene_private.stamp_insert()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.server_updated_at := now();
  return new;
end;
$$;

------------------------------------------------------------------------------
-- Tables. Primary key is (user_id, the local key).
------------------------------------------------------------------------------

create table public.devices (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  name              text        not null,
  platform          text        not null check (platform in ('android', 'windows', 'cli')),
  first_seen_at     bigint      not null,
  last_seen_at      bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.artists (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  name              text        not null,
  sort_name         text,
  mbid              text,
  artwork_url       text,
  genres_json       jsonb,
  merged_into       text,
  created_at        bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.albums (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  title             text        not null,
  artist_display    text        not null,
  artists_json      jsonb       not null default '[]',  -- ["artist id", ...] in credited order
  album_type        text check (album_type in ('album', 'single', 'ep', 'compilation', 'live', 'soundtrack', 'other')),
  release_date      text,
  upc               text,
  mbid              text,
  label             text,
  artwork_url       text,
  track_count       integer,
  genres_json       jsonb,
  merged_into       text,
  created_at        bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.tracks (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  title             text        not null,
  artist_display    text        not null,
  artists_json      jsonb       not null default '[]',  -- [{"artist_id": "...", "role": "main"|"featured"}]
  album_id          text,
  album_display     text,
  duration_ms       integer check (duration_ms is null or duration_ms >= 0),
  isrc              text check (isrc is null or (length(isrc) = 12 and isrc = upper(isrc))),
  mbid              text,
  track_number      integer,
  disc_number       integer,
  explicit          boolean,
  release_date      text,
  bpm               integer,
  genres_json       jsonb,
  credits_json      jsonb,
  artwork_url       text,
  loudness_lufs     real,
  merged_into       text,
  created_at        bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.provider_links (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  entity_type       text        not null check (entity_type in ('track', 'album', 'artist')),
  plugin_id         text        not null,
  provider_ref      text        not null,
  entity_id         text        not null,
  match_method      text        not null check (match_method in ('isrc', 'mbid', 'upc', 'fuzzy', 'manual')),
  confidence        real        not null default 1.0 check (confidence between 0 and 1),
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, entity_type, plugin_id, provider_ref)
);

create table public.overrides (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  entity_type       text        not null check (entity_type in ('track', 'album', 'artist', 'playlist')),
  entity_id         text        not null,
  field             text        not null,
  value_json        jsonb       not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, entity_type, entity_id, field)
);

create table public.stream_picks (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  track_id          text        not null,
  plugin_id         text        not null,
  source_ref        text        not null,
  label             text,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, track_id)
);

create table public.likes (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  track_id          text        not null,
  liked_at          bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, track_id)
);

create table public.saved_albums (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  album_id          text        not null,
  saved_at          bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, album_id)
);

create table public.followed_artists (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  artist_id         text        not null,
  followed_at       bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, artist_id)
);

create table public.hidden (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  entity_type       text        not null check (entity_type in ('track', 'artist')),
  entity_id         text        not null,
  hidden_at         bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, entity_type, entity_id)
);

create table public.folders (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  parent_id         text,
  name              text        not null,
  position          text        not null,
  created_at        bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id),
  check (parent_id is null or parent_id <> id)
);

create table public.playlists (
  user_id            uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                 text        not null,
  folder_id          text,
  name               text        not null,
  description        text,
  cover_url          text,       -- path in the private 'covers' bucket: <user_id>/<playlist id>.jpg
  position           text        not null,
  import_source_url  text,
  import_report_json jsonb,
  created_at         bigint      not null,
  updated_at         bigint      not null,
  updated_by         text        not null,
  deleted            boolean     not null default false,
  server_updated_at  timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.playlist_items (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  playlist_id       text        not null,
  track_id          text        not null,
  position          text        not null,
  added_at          bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.pins (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  entity_type       text        not null check (entity_type in ('playlist', 'album', 'artist', 'folder', 'liked')),
  entity_id         text        not null,
  position          text        not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, entity_type, entity_id)
);

-- Append-only listening history.
create table public.play_events (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  track_id          text        not null,
  device_id         text        not null,
  started_at        bigint      not null,
  seconds_played    integer     not null check (seconds_played >= 0),
  track_duration_ms integer,
  completed         boolean     not null default false,
  skipped           boolean     not null default false,
  private           boolean     not null default false,
  context_type      text check (context_type in ('album', 'playlist', 'artist', 'liked', 'mix', 'radio', 'search', 'local', 'other')),
  context_id        text,
  plugin_id         text,
  tz_offset_min     integer     not null default 0,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

-- Where you left off. One row per user.
create table public.playback_state (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null check (id = 'current'),
  track_id          text,
  position_ms       integer     not null default 0,
  queue_json        jsonb       not null default '[]',
  queue_index       integer     not null default 0,
  history_json      jsonb       not null default '[]',
  shuffle           boolean     not null default false,
  shuffle_seed      bigint,
  repeat_mode       text        not null default 'off' check (repeat_mode in ('off', 'all', 'one')),
  context_type      text,
  context_id        text,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.repos (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  url               text        not null,
  name              text,
  enabled           boolean     not null default true,
  added_at          bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, url)
);

create table public.plugins (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  repo_url          text,
  version           text        not null,
  kinds_json        jsonb       not null,
  manifest_json     jsonb       not null,
  enabled           boolean     not null default true,
  source_rank       integer,
  installed_at      bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

create table public.plugin_settings (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  plugin_id         text        not null,
  key               text        not null,
  -- For secrets: ciphertext made on the device with the user's passphrase.
  value_json        jsonb       not null,
  is_secret         boolean     not null default false,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, plugin_id, key)
);

create table public.settings (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  key               text        not null,
  value_json        jsonb       not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, key)
);

-- Backup snapshots: the files live in the private 'snapshots' bucket.
create table public.snapshots (
  user_id           uuid        not null default auth.uid() references auth.users (id) on delete cascade,
  id                text        not null,
  kind              text        not null check (kind in ('weekly', 'manual', 'before_restore')),
  storage_path      text        not null,  -- <user_id>/<id>.json.gz
  size_bytes        bigint      not null,
  device_id         text        not null,
  schema_version    integer     not null,  -- local PRAGMA user_version when taken
  created_at        bigint      not null,
  updated_at        bigint      not null,
  updated_by        text        not null,
  deleted           boolean     not null default false,
  server_updated_at timestamptz not null default now(),
  primary key (user_id, id)
);

------------------------------------------------------------------------------
-- Triggers, RLS, pull indexes, realtime: the same for every synced table.
------------------------------------------------------------------------------

do $$
declare
  t text;
  lww_tables text[] := array[
    'devices', 'artists', 'albums', 'tracks', 'provider_links', 'overrides', 'stream_picks',
    'likes', 'saved_albums', 'followed_artists', 'hidden', 'folders', 'playlists',
    'playlist_items', 'pins', 'playback_state', 'repos', 'plugins', 'plugin_settings',
    'settings', 'snapshots'
  ];
begin
  foreach t in array lww_tables loop
    execute format('create trigger lww_guard before insert or update on public.%I for each row execute function serene_private.lww_guard()', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy %I on public.%I for select to authenticated using (user_id = (select auth.uid()))', t || '_select_own', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (user_id = (select auth.uid()))', t || '_insert_own', t);
    execute format('create policy %I on public.%I for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()))', t || '_update_own', t);
    -- No delete policy: clients write tombstones instead.
    execute format('create index %I on public.%I (user_id, server_updated_at)', t || '_pull', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update on public.%I to authenticated', t);
    execute format('alter publication supabase_realtime add table public.%I', t);
  end loop;

  -- play_events: insert and read only.
  create trigger stamp_insert before insert on public.play_events for each row execute function serene_private.stamp_insert();
  alter table public.play_events enable row level security;
  create policy play_events_select_own on public.play_events for select to authenticated using (user_id = (select auth.uid()));
  create policy play_events_insert_own on public.play_events for insert to authenticated with check (user_id = (select auth.uid()));
  create index play_events_pull on public.play_events (user_id, server_updated_at);
  create index play_events_time on public.play_events (user_id, started_at);
  revoke all on public.play_events from anon;
  revoke update, delete, truncate on public.play_events from authenticated;
  grant select, insert on public.play_events to authenticated;
  alter publication supabase_realtime add table public.play_events;
end;
$$;

-- Clients upsert play events with ON CONFLICT DO NOTHING (retries are safe).
-- Because there is no UPDATE grant, an upsert that tried to change one would fail.

------------------------------------------------------------------------------
-- Storage: playlist covers and backup snapshots, private per user.
-- Files go under a folder named after the user's id: <user_id>/...
------------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit)
values
  ('covers', 'covers', false, 5242880),        -- 5 MB per cover
  ('snapshots', 'snapshots', false, 52428800)  -- 50 MB per snapshot
on conflict (id) do nothing;

create policy serene_storage_select_own on storage.objects for select to authenticated
  using (bucket_id in ('covers', 'snapshots') and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy serene_storage_insert_own on storage.objects for insert to authenticated
  with check (bucket_id in ('covers', 'snapshots') and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy serene_storage_update_own on storage.objects for update to authenticated
  using (bucket_id in ('covers', 'snapshots') and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id in ('covers', 'snapshots') and (storage.foldername(name))[1] = (select auth.uid())::text);
-- Deleting files is allowed (old snapshots rotate out, replaced covers).
create policy serene_storage_delete_own on storage.objects for delete to authenticated
  using (bucket_id in ('covers', 'snapshots') and (storage.foldername(name))[1] = (select auth.uid())::text);

commit;
