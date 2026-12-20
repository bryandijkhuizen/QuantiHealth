begin;
-- Quantivita/Progressa hard link, phase C (see docs/progressa-integration.md §10.8).
-- Applies after 20261220_quantivita_hard_link.sql. Lets the Quantivita server merge a fresh
-- Apple sign-in into an existing (email/password) Progressa account, so both apps share one
-- user. Called only by the Quantivita server with the service role.

-- Quantivita's own rows follow the user through a merge; everything else (Progressa's data)
-- decides whether a user is "empty". Own rows: tables named quantivita_* plus
-- health_daily_entries, and rows of tables that carry quantivita_workout_id when it is set.
create function public.quantivita_owned_tables()
returns table (table_name text, has_workout_key boolean) language sql stable security definer set search_path = '' as $$
  select c.table_name::text,
         exists (select 1 from information_schema.columns k
                 where k.table_schema = 'public' and k.table_name = c.table_name
                   and k.column_name = 'quantivita_workout_id')
  from information_schema.columns c
  join information_schema.tables tb on tb.table_schema = c.table_schema and tb.table_name = c.table_name
  where c.table_schema = 'public' and c.column_name = 'user_id' and tb.table_type = 'BASE TABLE'
$$;

-- True when the user owns no Progressa data: no row in any public table with a user_id
-- column, ignoring Quantivita's own rows (see above).
create function public.quantivita_user_is_empty(p_user_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  t record;
  found boolean;
begin
  for t in select * from public.quantivita_owned_tables() loop
    continue when t.table_name like 'quantivita\_%' or t.table_name = 'health_daily_entries';
    execute format('select exists (select 1 from public.%I where user_id = $1%s)', t.table_name,
                   case when t.has_workout_key then ' and quantivita_workout_id is null' else '' end)
      into found using p_user_id;
    if found then return false; end if;
  end loop;
  return true;
end $$;

-- True when the user has any Quantivita row.
create function public.quantivita_user_has_quantivita_data(p_user_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  t record;
  found boolean;
begin
  for t in select * from public.quantivita_owned_tables() loop
    continue when t.table_name = 'quantivita_accounts';
    if t.table_name like 'quantivita\_%' or t.table_name = 'health_daily_entries' then
      execute format('select exists (select 1 from public.%I where user_id = $1)', t.table_name) into found using p_user_id;
    elsif t.has_workout_key then
      execute format('select exists (select 1 from public.%I where user_id = $1 and quantivita_workout_id is not null)', t.table_name)
        into found using p_user_id;
    else
      found := false;
    end if;
    if found then return true; end if;
  end loop;
  return false;
end $$;

-- Moves the Apple identity of the fresh user p_from onto the existing user p_to, carries
-- Quantivita's own rows (including the legacy-id mapping) along, and deletes p_from.
-- All-or-nothing; refuses unless p_from only has Apple identities and no Progressa data,
-- and p_to has no Apple identity and no Quantivita data yet.
create function public.quantivita_merge_apple_user(p_from uuid, p_to uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t record;
begin
  if p_from is null or p_to is null or p_from = p_to then
    raise exception 'quantivita merge: two different users are required';
  end if;
  perform 1 from auth.users where id in (p_from, p_to) order by id for update;
  if not exists (select 1 from auth.users where id = p_to) then
    raise exception 'quantivita merge: target user does not exist';
  end if;
  if not exists (select 1 from auth.identities where user_id = p_from and provider = 'apple') then
    raise exception 'quantivita merge: source user has no Apple identity';
  end if;
  if exists (select 1 from auth.identities where user_id = p_from and provider <> 'apple') then
    raise exception 'quantivita merge: source user has non-Apple identities';
  end if;
  if exists (select 1 from auth.identities where user_id = p_to and provider = 'apple') then
    raise exception 'quantivita merge: target user already has an Apple identity';
  end if;
  if not public.quantivita_user_is_empty(p_from) then
    raise exception 'quantivita merge: source user already has Progressa data';
  end if;
  if public.quantivita_user_has_quantivita_data(p_to) then
    raise exception 'quantivita merge: target user already has Quantivita data';
  end if;

  for t in select * from public.quantivita_owned_tables() loop
    if t.table_name like 'quantivita\_%' or t.table_name = 'health_daily_entries' then
      execute format('update public.%I set user_id = $1 where user_id = $2', t.table_name) using p_to, p_from;
    elsif t.has_workout_key then
      execute format('update public.%I set user_id = $1 where user_id = $2 and quantivita_workout_id is not null', t.table_name)
        using p_to, p_from;
    end if;
  end loop;
  update auth.identities set user_id = p_to where user_id = p_from;
  update auth.users
    set raw_app_meta_data = jsonb_set(
      coalesce(raw_app_meta_data, '{}'::jsonb), '{providers}',
      (select coalesce(jsonb_agg(distinct provider), '[]'::jsonb) from auth.identities where user_id = p_to))
    where id = p_to;
  delete from auth.users where id = p_from;
end $$;

revoke all on function public.quantivita_owned_tables() from public;
revoke all on function public.quantivita_user_is_empty(uuid) from public;
revoke all on function public.quantivita_user_has_quantivita_data(uuid) from public;
revoke all on function public.quantivita_merge_apple_user(uuid, uuid) from public;
-- Supabase's default privileges grant execute on every new public function to anon and
-- authenticated; revoking from public alone leaves those grants in place.
do $$ declare r text; begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke all on function public.quantivita_owned_tables() from %I', r);
      execute format('revoke all on function public.quantivita_user_is_empty(uuid) from %I', r);
      execute format('revoke all on function public.quantivita_user_has_quantivita_data(uuid) from %I', r);
      execute format('revoke all on function public.quantivita_merge_apple_user(uuid, uuid) from %I', r);
    end if;
  end loop;
end $$;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.quantivita_user_is_empty(uuid) to service_role;
    grant execute on function public.quantivita_merge_apple_user(uuid, uuid) to service_role;
  end if;
end $$;
commit;
