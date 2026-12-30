-- A full profile (birth date, sex, height, Stripe id) is for its owner only. Until now several
-- select policies let anyone read nearly every profile, even without signing in.
-- Others get a name, handle and photo through public_profiles, and only when signed in.
begin;
set local lock_timeout = '5s';

drop policy if exists profiles_select_guarded on public.profiles;
drop policy if exists profiles_select_authenticated on public.profiles;
drop policy if exists profiles_select_for_discovery_or_self on public.profiles;
drop policy if exists profiles_select_public on public.profiles;
drop policy if exists profiles_select_public_or_self on public.profiles;
drop policy if exists profiles_select_own on public.profiles;
create policy profiles_select_own on public.profiles for select to authenticated using (auth.uid() = user_id);
revoke all on public.profiles from anon;

create or replace view public.public_profiles as
  select user_id,
    coalesce(nullif(trim(both from full_name), ''), 'User') as full_name,
    nullif(trim(both from avatar_path), '') as avatar_path,
    handle
  from public.profiles;
-- The view runs as its owner, so a write through it would skip the row rules of profiles.
revoke all on public.public_profiles from public, anon, authenticated;
grant select on public.public_profiles to authenticated, service_role;

-- These two feeds run as the reader and took the author's name from profiles.
do $$
declare f record; body text;
begin
  for f in select oid from pg_proc where pronamespace = 'public'::regnamespace
    and proname in ('feed_posts', 'list_feed_posts_following') and not prosecdef
  loop
    body := pg_get_functiondef(f.oid);
    execute regexp_replace(body, 'join public\.profiles pr\M', 'join public.public_profiles pr', 'g');
  end loop;

  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'profiles'
    and cmd in ('SELECT', 'ALL') and qual !~ '^\(auth\.uid\(\) = user_id\)$') then
    raise exception 'profiles still has a select policy for others';
  end if;
end $$;

commit;
