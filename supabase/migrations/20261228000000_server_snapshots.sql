-- Weekly backup made by the server itself. Everything that syncs is already
-- here, so a device only asks for the copy instead of collecting and uploading
-- all of it again. The listening history is not copied: it is never changed or
-- deleted here, so it cannot be lost by a mistake that syncs.
--
-- Safe to run again. Nothing that is already stored is changed or deleted.

begin;

create table if not exists serene_private.snapshot_data (
  user_id uuid not null references auth.users (id) on delete cascade,
  snapshot_id text not null,
  table_name text not null,
  body jsonb not null,
  primary key (user_id, snapshot_id, table_name)
);
alter table serene_private.snapshot_data enable row level security;
revoke all on serene_private.snapshot_data from public, anon, authenticated;

-- Makes the weekly copy when the newest backup is a week old. Returns its row in
-- "snapshots", or null when none was due.
create or replace function public.serene_snapshot_if_due(p_device text)
returns jsonb
language plpgsql security definer set search_path = '' set statement_timeout = '60s'
as $$
declare
  v_user uuid := auth.uid();
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_id text := gen_random_uuid()::text;
  v_size bigint;
  v_row public.snapshots;
  t text;
begin
  if v_user is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if p_device is null or length(p_device) not between 1 and 100 then
    raise exception 'bad device' using errcode = '22023';
  end if;
  -- Two devices that ask at the same moment get one copy.
  perform pg_advisory_xact_lock(7310113, hashtext(v_user::text));
  if exists (select 1 from public.snapshots
             where user_id = v_user and not deleted and created_at > v_now - 604800000) then
    return null;
  end if;

  foreach t in array array[
    'artists', 'albums', 'tracks', 'provider_links', 'overrides', 'stream_picks', 'likes',
    'saved_albums', 'followed_artists', 'hidden', 'folders', 'playlists', 'playlist_items',
    'pins', 'repos', 'plugins', 'plugin_settings', 'settings'
  ] loop
    execute format(
      'insert into serene_private.snapshot_data (user_id, snapshot_id, table_name, body)
       select $1, $2, %L, coalesce(jsonb_agg(to_jsonb(r) - ''user_id'' - ''server_updated_at''), ''[]''::jsonb)
       from public.%I r where r.user_id = $1', t, t)
      using v_user, v_id;
  end loop;

  select sum(pg_column_size(body)) into v_size
  from serene_private.snapshot_data where user_id = v_user and snapshot_id = v_id;
  insert into public.snapshots
    (user_id, id, kind, storage_path, size_bytes, device_id, schema_version, created_at, updated_at, updated_by)
  values (v_user, v_id, 'weekly', 'server/' || v_id, v_size, p_device, 1, v_now, v_now, p_device)
  returning * into v_row;
  return to_jsonb(v_row) - 'user_id';
end;
$$;

-- One table of a copy the server made; null when there is no such copy.
create or replace function public.serene_snapshot_read(p_id text, p_table text)
returns jsonb
language sql stable security definer set search_path = '' set statement_timeout = '60s'
as $$
  select body from serene_private.snapshot_data
  where user_id = auth.uid() and snapshot_id = p_id and table_name = p_table;
$$;

-- The app keeps the newest 8 weekly backups by marking older ones deleted.
create or replace function serene_private.drop_snapshot_data()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from serene_private.snapshot_data where user_id = new.user_id and snapshot_id = new.id;
  return null;
end;
$$;
create or replace trigger drop_data after update on public.snapshots
  for each row when (new.deleted and not old.deleted)
  execute function serene_private.drop_snapshot_data();

revoke all on function public.serene_snapshot_if_due(text) from public, anon;
revoke all on function public.serene_snapshot_read(text, text) from public, anon;
revoke all on function serene_private.drop_snapshot_data() from public, anon, authenticated;
grant execute on function public.serene_snapshot_if_due(text) to authenticated;
grant execute on function public.serene_snapshot_read(text, text) to authenticated;

commit;
