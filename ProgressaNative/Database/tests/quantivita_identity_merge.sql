-- Checks for 20261221_quantivita_identity_merge.sql. Run after tests/quantivita_hard_link.sql
-- (same order as that file's header, then the 20261221 migration, then this file).
do $$
declare
  fresh uuid := gen_random_uuid();     -- new Apple sign-in from Quantivita
  existing uuid := gen_random_uuid();  -- Progressa email/password user with data
  busy uuid := gen_random_uuid();      -- Apple user that already has data
  failed boolean;
  qw uuid := gen_random_uuid();        -- Quantivita workout imported for the fresh user
begin
  insert into auth.users(id) values (fresh), (existing), (busy);
  insert into auth.identities(user_id, provider, provider_id, identity_data) values
    (fresh, 'apple', 'sub-fresh', '{"sub": "sub-fresh"}'),
    (existing, 'email', 'e@example.com', '{}'),
    (busy, 'apple', 'sub-busy', '{"sub": "sub-busy"}');
  insert into workouts(id, user_id) values (gen_random_uuid(), existing), (gen_random_uuid(), busy);
  insert into quantivita_accounts(id, user_id) values ('qv_fresh', fresh);

  if not quantivita_user_is_empty(fresh) then raise exception 'fresh user (mapping only) is empty'; end if;
  if quantivita_user_is_empty(existing) then raise exception 'user with workouts is not empty'; end if;
  -- Quantivita's own rows (as the phase D import writes them) do not count as Progressa data.
  insert into quantivita_profiles(user_id, profile) values (fresh, '{"heightCm": 183}');
  insert into health_daily_entries(user_id, date, data) values (fresh, '2026-12-01', '{"steps": 5}');
  insert into workouts(id, user_id, quantivita_workout_id, source) values (qw, fresh, 'HK-merge', 'quantivita');
  insert into quantivita_workout_details(workout_id, user_id, payload) values (qw, fresh, '{"id": "HK-merge"}');
  if not quantivita_user_is_empty(fresh) then raise exception 'quantivita rows must not count as data'; end if;
  if not quantivita_user_has_quantivita_data(fresh) or quantivita_user_has_quantivita_data(existing) then
    raise exception 'has_quantivita_data';
  end if;

  -- Refusals leave everything untouched.
  failed := false;
  begin perform quantivita_merge_apple_user(busy, existing); exception when raise_exception then failed := true; end;
  if not failed then raise exception 'merge of a user with data must fail'; end if;
  failed := false;
  begin perform quantivita_merge_apple_user(existing, fresh); exception when raise_exception then failed := true; end;
  if not failed then raise exception 'merge of a non-Apple source must fail'; end if;
  failed := false;
  begin perform quantivita_merge_apple_user(fresh, busy); exception when raise_exception then failed := true; end;
  if not failed then raise exception 'merge into a user that has Apple must fail'; end if;
  failed := false;
  begin perform quantivita_merge_apple_user(fresh, fresh); exception when raise_exception then failed := true; end;
  if not failed then raise exception 'merge into itself must fail'; end if;
  if not exists (select 1 from auth.users where id = fresh) then raise exception 'refusal deleted user'; end if;
  -- A target that already has Quantivita data is refused too.
  insert into quantivita_profiles(user_id) values (existing);
  failed := false;
  begin perform quantivita_merge_apple_user(fresh, existing); exception when raise_exception then failed := true; end;
  if not failed then raise exception 'merge into a user with Quantivita data must fail'; end if;
  delete from quantivita_profiles where user_id = existing;

  -- The real merge.
  perform quantivita_merge_apple_user(fresh, existing);
  if exists (select 1 from auth.users where id = fresh) then raise exception 'source user should be deleted'; end if;
  if not exists (select 1 from auth.identities where user_id = existing and provider = 'apple' and provider_id = 'sub-fresh') then
    raise exception 'apple identity should move';
  end if;
  if (select user_id from quantivita_accounts where id = 'qv_fresh') <> existing then
    raise exception 'legacy mapping should move';
  end if;
  if (select user_id from workouts where id = qw) <> existing
     or (select user_id from quantivita_workout_details where workout_id = qw) <> existing
     or (select profile ->> 'heightCm' from quantivita_profiles where user_id = existing) <> '183'
     or not exists (select 1 from health_daily_entries where user_id = existing and date = '2026-12-01') then
    raise exception 'quantivita rows should move to the target user';
  end if;
  if (select count(*) from workouts where user_id = existing and quantivita_workout_id is null) <> 1 then
    raise exception 'progressa rows of the target stay as they were';
  end if;
  if (select raw_app_meta_data -> 'providers' from auth.users where id = existing) <> '["apple", "email"]'::jsonb then
    raise exception 'providers: %', (select raw_app_meta_data -> 'providers' from auth.users where id = existing);
  end if;
  if (select quantivita_account_id from quantivita_apple_account_map() where user_id = existing)
     <> 'qv_' || left(encode(sha256('sub-fresh'::bytea), 'hex'), 24) then
    raise exception 'apple map should follow the merge';
  end if;

  if has_function_privilege('authenticated', 'quantivita_merge_apple_user(uuid, uuid)', 'execute')
     or has_function_privilege('authenticated', 'quantivita_user_is_empty(uuid)', 'execute')
     or has_function_privilege('authenticated', 'quantivita_owned_tables()', 'execute')
     or has_function_privilege('authenticated', 'quantivita_user_has_quantivita_data(uuid)', 'execute')
     or has_function_privilege('anon', 'quantivita_merge_apple_user(uuid, uuid)', 'execute')
     or has_function_privilege('anon', 'quantivita_user_is_empty(uuid)', 'execute')
     or has_function_privilege('anon', 'quantivita_user_has_quantivita_data(uuid)', 'execute')
     or has_function_privilege('anon', 'quantivita_owned_tables()', 'execute') then
    raise exception 'merge functions must not be callable by authenticated';
  end if;
end $$;
