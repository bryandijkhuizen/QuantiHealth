begin;
-- Quantivita/Progressa hard link, phase C (see docs/progressa-integration.md §10.8).
-- Applies after 20261220_quantivita_hard_link.sql. Lets the Quantivita server merge a fresh
-- Apple sign-in into an existing (email/password) Progressa account, so both apps share one
-- user. Called only by the Quantivita server with the service role.

-- True when the user owns no row in any public table with a user_id column, ignoring
-- quantivita_accounts (the legacy-id mapping that the bind step writes).
create function public.quantivita_user_is_empty(p_user_id uuid)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  t record;
  found boolean;
begin
  for t in
    select c.table_schema, c.table_name
    from information_schema.columns c
    join information_schema.tables tb
      on tb.table_schema = c.table_schema and tb.table_name = c.table_name
    where c.table_schema = 'public' and c.column_name = 'user_id'
      and tb.table_type = 'BASE TABLE' and c.table_name <> 'quantivita_accounts'
  loop
    execute format('select exists (select 1 from %I.%I where user_id = $1)', t.table_schema, t.table_name)
      into found using p_user_id;
    if found then return false; end if;
  end loop;
  return true;
end $$;

-- Moves the Apple identity of the fresh user p_from onto the existing user p_to, carries
-- the Quantivita legacy-id mapping along, and deletes p_from. All-or-nothing; refuses
-- unless p_from only has Apple identities and no data, and p_to has no Apple identity yet.
create function public.quantivita_merge_apple_user(p_from uuid, p_to uuid)
returns void language plpgsql security definer set search_path = '' as $$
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
    raise exception 'quantivita merge: source user already has data';
  end if;

  update public.quantivita_accounts set user_id = p_to where user_id = p_from;
  update auth.identities set user_id = p_to where user_id = p_from;
  update auth.users
    set raw_app_meta_data = jsonb_set(
      coalesce(raw_app_meta_data, '{}'::jsonb), '{providers}',
      (select coalesce(jsonb_agg(distinct provider), '[]'::jsonb) from auth.identities where user_id = p_to))
    where id = p_to;
  delete from auth.users where id = p_from;
end $$;

revoke all on function public.quantivita_user_is_empty(uuid) from public;
revoke all on function public.quantivita_merge_apple_user(uuid, uuid) from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.quantivita_user_is_empty(uuid) to service_role;
    grant execute on function public.quantivita_merge_apple_user(uuid, uuid) to service_role;
  end if;
end $$;
commit;
