-- Checks for 20261220_quantivita_hard_link.sql. Order on a disposable cluster:
-- base_schema_fixture.sql, quantivita_hard_link_fixture.sql, 20261207 migration,
-- quantivita_shared_db.sql, quantivita_hard_link_seed_v1.sql, 20261220 migration, this file.
do $$
declare
  u uuid := '00000000-0000-0000-0000-00000000000a';
  other uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  n int;
begin
  -- v1 data conversion: linked account kept, unlinked account and its rows gone.
  if (select count(*) from quantivita_accounts) <> 1
     or not exists(select 1 from quantivita_accounts where id = 'qv_linked' and user_id = u) then
    raise exception 'accounts conversion';
  end if;
  select count(*) into n from health_daily_entries;
  if n <> 1 then raise exception 'daily conversion: % rows', n; end if;
  if (select steps from health_daily_entries where user_id = u and date = '2026-12-01') <> 9000
     or (select hrv_ms from health_daily_entries where user_id = u) <> 55.5
     or (select data ->> 'sleepMinutes' from health_daily_entries where user_id = u) <> '420' then
    raise exception 'daily values';
  end if;
  if (select count(*) from quantivita_integrations) <> 1
     or (select metadata ->> 'athleteId' from quantivita_integrations where user_id = u) <> '42' then
    raise exception 'integrations conversion';
  end if;
  if exists(select 1 from information_schema.columns
            where table_name = 'workouts' and column_name = 'quantivita_account_id') then
    raise exception 'workouts.quantivita_account_id should be gone';
  end if;

  -- Generated columns follow the schemaless payload, aliases and bad values included.
  insert into health_daily_entries(user_id, date, data) values
    (u, '2026-12-02', '{"hrv": 61, "restingHeartRate": "48", "vo2MaxMlKgMin": 51.2, "steps": "lots", "readinessScore": 80}');
  if (select hrv_ms from health_daily_entries where date = '2026-12-02') <> 61
     or (select resting_heart_bpm from health_daily_entries where date = '2026-12-02') <> 48
     or (select vo2_max from health_daily_entries where date = '2026-12-02') <> 51.2
     or (select steps from health_daily_entries where date = '2026-12-02') is not null then
    raise exception 'generated columns';
  end if;
  update health_daily_entries set data = data || '{"hrvMs": 70}' where user_id = u and date = '2026-12-02';
  if (select hrv_ms from health_daily_entries where date = '2026-12-02') <> 70 then
    raise exception 'first alias should win and follow updates';
  end if;

  -- Workout idempotency key is per user now.
  insert into auth.users values (other);
  insert into workouts(id, user_id, quantivita_workout_id) values (gen_random_uuid(), other, 'HK-1');
  begin
    insert into workouts(id, user_id, quantivita_workout_id) values (gen_random_uuid(), u, 'HK-1');
    raise exception 'duplicate (user, quantivita_workout_id) should have been rejected';
  exception when unique_violation then null;
  end;

  -- Details, merges, plans, Strava, profile, tombstones, oauth codes.
  insert into workouts(id, user_id, quantivita_workout_id, source) values (w, u, 'HK-2', 'healthkit');
  insert into quantivita_workout_details(workout_id, user_id, payload, telemetry)
    values (w, u, '{"splits": []}', '{"heartRateSamples": []}');
  insert into quantivita_workout_merges(user_id, source_workout_ids, strategy) values (u, array['HK-1', 'HK-2'], 'concatenate');
  begin
    insert into quantivita_workout_merges(user_id, source_workout_ids, strategy) values (u, array['HK-1'], 'concatenate');
    raise exception 'merge of one workout should have been rejected';
  exception when check_violation then null;
  end;
  begin
    insert into quantivita_workout_merges(user_id, source_workout_ids, strategy) values (u, array['a', 'b'], 'nope');
    raise exception 'unknown merge strategy should have been rejected';
  exception when check_violation then null;
  end;
  insert into quantivita_deleted_workouts(user_id, quantivita_workout_id) values (u, 'HK-9');
  insert into quantivita_plan_libraries(user_id, revision, library) values (u, 3, '{"plans": []}');
  insert into quantivita_profiles(user_id, profile, settings) values (u, '{"heightCm": 183}', '{"heartRate": {}}');
  insert into quantivita_strava_links(user_id, quantivita_workout_id, status, strava_activity_id) values (u, 'HK-2', 'matched', '987');
  insert into quantivita_strava_activities(user_id, strava_activity_id, detail) values (u, '987', '{}');
  insert into quantivita_oauth_codes(code_hash, user_id, client_id, redirect_uri, expires_at)
    values ('h', u, 'qv_mcp_x', 'https://claude.ai/cb', now() + interval '10 minutes');
  delete from workouts where id = w;
  if exists(select 1 from quantivita_workout_details where workout_id = w) then
    raise exception 'workout details should cascade';
  end if;

  -- Deleting the user removes every Quantivita row (account deletion = auth user deletion).
  delete from workouts where user_id = u;
  delete from auth.users where id = u;
  if exists(select 1 from quantivita_accounts where user_id = u)
     or exists(select 1 from health_daily_entries where user_id = u)
     or exists(select 1 from quantivita_integrations where user_id = u)
     or exists(select 1 from quantivita_profiles where user_id = u)
     or exists(select 1 from quantivita_plan_libraries where user_id = u)
     or exists(select 1 from quantivita_workout_merges where user_id = u)
     or exists(select 1 from quantivita_deleted_workouts where user_id = u)
     or exists(select 1 from quantivita_strava_links where user_id = u)
     or exists(select 1 from quantivita_strava_activities where user_id = u)
     or exists(select 1 from quantivita_oauth_codes where user_id = u) then
    raise exception 'user delete cascade';
  end if;
end $$;

-- Apple mapping helper: same hash as accountIdForAppleSubject() in server.js
-- ('qv_' + sha256('apple-sub-123') hex, first 24 chars).
do $$
declare u uuid := gen_random_uuid(); mapped text;
begin
  insert into auth.users values (u);
  insert into auth.identities(user_id, provider, provider_id, identity_data)
    values (u, 'apple', 'apple-sub-123', '{"sub": "apple-sub-123"}'),
           (u, 'email', 'x@example.com', '{}');
  select quantivita_account_id into strict mapped from quantivita_apple_account_map() where user_id = u;
  if mapped <> 'qv_' || left(encode(sha256('apple-sub-123'::bytea), 'hex'), 24) then
    raise exception 'apple map hash: %', mapped;
  end if;
  if has_function_privilege('authenticated', 'quantivita_apple_account_map()', 'execute')
     or has_function_privilege('anon', 'quantivita_apple_account_map()', 'execute') then
    raise exception 'apple map must not be callable by authenticated';
  end if;
  if not has_function_privilege('service_role', 'quantivita_apple_account_map()', 'execute') then
    raise exception 'apple map must be callable by service_role';
  end if;
end $$;

-- RLS: a user reads only their own rows and cannot write; tokens are never readable.
insert into auth.users values ('00000000-0000-0000-0000-0000000000b1'), ('00000000-0000-0000-0000-0000000000b2');
insert into health_daily_entries(user_id, date, data) values
  ('00000000-0000-0000-0000-0000000000b1', '2026-12-03', '{"steps": 1}'),
  ('00000000-0000-0000-0000-0000000000b2', '2026-12-03', '{"steps": 2}');
insert into quantivita_integrations(user_id, provider, access_token_encrypted)
  values ('00000000-0000-0000-0000-0000000000b1', 'strava', 'secret');
grant select, insert, update, delete on all tables in schema public to authenticated;
set role authenticated;
select set_config('test.user_id', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  if (select count(*) from health_daily_entries) <> 1
     or (select steps from health_daily_entries) <> 1 then
    raise exception 'rls: own daily rows only';
  end if;
  if exists(select 1 from quantivita_integrations) then
    raise exception 'rls: integrations must not be readable';
  end if;
  begin
    insert into health_daily_entries(user_id, date, data)
      values ('00000000-0000-0000-0000-0000000000b1', '2026-12-04', '{}');
    raise exception 'rls: insert should be denied';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
