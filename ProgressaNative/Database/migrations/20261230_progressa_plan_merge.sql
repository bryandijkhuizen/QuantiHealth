begin;
-- Training plans in Progressa (docs/progressa-integration.md §10.13). Applies after
-- 20261221_quantivita_identity_merge.sql.
-- A Progressa user can now have a plan library without ever having used Quantivita. That one
-- table no longer makes linking a fresh Apple sign-in fail: both libraries are joined. Every
-- other check stays as it was. `create or replace` keeps the function's grants.
create or replace function public.quantivita_merge_apple_user(p_from uuid, p_to uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  t record;
  target_plans jsonb;
  source_plans jsonb;
  joined jsonb;
  key text;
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

  -- Taken aside before the check below; a refusal rolls this back.
  delete from public.quantivita_plan_libraries where user_id = p_to returning library into target_plans;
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

  if target_plans is not null then
    select library into source_plans from public.quantivita_plan_libraries where user_id = p_to;
    joined := target_plans;
    if source_plans is not null then
      -- Ids are unique per library, so joining the lists loses and duplicates nothing.
      foreach key in array array['plans', 'sessions', 'templates', 'proposals', 'deletedPlanIds', 'events', 'unseenIds', 'removedIds'] loop
        joined := jsonb_set(joined, array[key],
          coalesce(nullif(source_plans -> key, 'null'::jsonb), '[]'::jsonb) || coalesce(nullif(target_plans -> key, 'null'::jsonb), '[]'::jsonb));
      end loop;
      joined := jsonb_set(joined, '{revision}', to_jsonb(
        greatest(coalesce((source_plans ->> 'revision')::int, 0), coalesce((target_plans ->> 'revision')::int, 0)) + 1));
      -- Only on when the user turned it on in both.
      joined := jsonb_set(joined, '{assistantMaySchedule}', to_jsonb(
        coalesce((source_plans ->> 'assistantMaySchedule')::boolean, false) and coalesce((target_plans ->> 'assistantMaySchedule')::boolean, false)));
    end if;
    insert into public.quantivita_plan_libraries(user_id, revision, library, updated_at)
      values (p_to, coalesce((joined ->> 'revision')::int, 0), joined, now())
      on conflict (user_id) do update set revision = excluded.revision, library = excluded.library, updated_at = excluded.updated_at;
  end if;

  update auth.identities set user_id = p_to where user_id = p_from;
  update auth.users
    set raw_app_meta_data = jsonb_set(
      coalesce(raw_app_meta_data, '{}'::jsonb), '{providers}',
      (select coalesce(jsonb_agg(distinct provider), '[]'::jsonb) from auth.identities where user_id = p_to))
    where id = p_to;
  delete from auth.users where id = p_from;
end $$;
commit;
