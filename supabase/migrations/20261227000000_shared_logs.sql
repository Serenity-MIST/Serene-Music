-- Send log: a log is locked on the device with a code, kept here for 3 days, and
-- read back with that code. This side only ever holds the locked text and a
-- name made from the code; neither gives the code away.
--
-- Safe to run again.

begin;

create schema if not exists serene_private;
revoke all on schema serene_private from public, anon, authenticated;

-- Not in "public", so nobody can list it: the two functions below are the only way in.
create table if not exists serene_private.shared_logs (
  id text primary key check (id ~ '^[0-9a-f]{32}$'),
  body text not null,
  size integer not null,
  created_at timestamptz not null default now()
);
create index if not exists shared_logs_age on serene_private.shared_logs (created_at);
alter table serene_private.shared_logs enable row level security;
revoke all on serene_private.shared_logs from public, anon, authenticated;

create or replace function public.serene_send_log(p_id text, p_body text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_size integer := octet_length(p_body);
begin
  if p_id is null or p_id !~ '^[0-9a-f]{32}$' then
    raise exception 'bad id' using errcode = '22023';
  end if;
  if v_size is null or v_size = 0 or v_size > 6000000 then
    raise exception 'log too big' using errcode = '22023';
  end if;
  -- One at a time, so the limit below holds.
  perform pg_advisory_xact_lock(7310112);
  delete from serene_private.shared_logs where created_at < now() - interval '3 days';
  -- Anyone with the app can call this: never let it fill the free 500 MB.
  if (select coalesce(sum(size), 0) from serene_private.shared_logs) + v_size > 60000000 then
    raise exception 'log box full' using errcode = '53400';
  end if;
  insert into serene_private.shared_logs (id, body, size) values (p_id, p_body, v_size);
end;
$$;

create or replace function public.serene_read_log(p_id text)
returns text
language sql stable security definer set search_path = ''
as $$
  select body from serene_private.shared_logs
  where id = p_id and created_at >= now() - interval '3 days';
$$;

revoke all on function public.serene_send_log(text, text) from public;
revoke all on function public.serene_read_log(text) from public;
grant execute on function public.serene_send_log(text, text) to anon, authenticated;
grant execute on function public.serene_read_log(text) to anon, authenticated;

commit;

-- Old logs also go when nobody sends one: checked every hour.
do $$
begin
  create extension if not exists pg_cron;
  perform cron.schedule('serene-old-logs', '17 * * * *',
    'delete from serene_private.shared_logs where created_at < now() - interval ''3 days''');
exception when others then
  raise notice 'No hourly clean-up (%). Logs older than 3 days still cannot be read, and go when the next one is sent.', sqlerrm;
end;
$$;
